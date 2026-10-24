const std = @import("std");
const Io = std.Io;
const flate = std.compress.flate;

pub const default_port: u16 = 8080;
pub const default_host: []const u8 = "127.0.0.1";
pub const web_root = "web";
pub const health_check_path = "healthz";
/// Compressed during startup so the first document load never pays the cost.
pub const warm_assets = [_][]const u8{"app.wasm"};
const request_buffer_size = 8 * 1024;
const stream_buffer_size = 4 * 1024;
const header_buffer_size = 2 * 1024;
const max_compress_bytes = 8 * 1024 * 1024;
const max_cached_assets = 32;

pub const RequestTargetError = error{
    InvalidPath,
    PathTooLong,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const gpa = init.gpa;

    const args = try init.minimal.args.toSlice(arena);
    const port = try resolvePort(args, init.environ_map);
    const host = init.environ_map.get("ZT_UI_HOST") orelse default_host;

    var address = try Io.net.IpAddress.parse(host, port);
    var server = try address.listen(io, .{ .reuse_address = true });
    defer server.deinit(io);

    var web_dir = try Io.Dir.cwd().openDir(io, web_root, .{});
    defer web_dir.close(io);

    var cache = AssetCache.init(gpa);
    defer cache.deinit();
    for (warm_assets) |name| cache.warm(io, web_dir, name);

    std.log.info("serving {s} on http://{s}:{d} (gzip + etag)", .{ web_root, host, port });

    while (true) {
        const stream = try server.accept(io);
        defer stream.close(io);

        serveConnection(io, stream, web_dir, &cache) catch |err| {
            std.log.err("request failed: {s}", .{@errorName(err)});
        };
    }
}

fn resolvePort(args: []const []const u8, environ: *const std.process.Environ.Map) !u16 {
    if (args.len >= 2) return parsePortValue(args[1]);
    if (environ.get("ZT_UI_PORT")) |value| return parsePortValue(value);
    return default_port;
}

fn parsePortValue(raw: []const u8) !u16 {
    const port = try std.fmt.parseInt(u16, raw, 10);
    if (port == 0) return error.InvalidPort;
    return port;
}

fn serveConnection(io: Io, stream: Io.net.Stream, web_dir: Io.Dir, cache: *AssetCache) !void {
    var request_buf: [request_buffer_size]u8 = undefined;
    const request = readRequest(io, stream, &request_buf) catch |err| switch (err) {
        error.RequestTooLarge => return writeTextResponse(io, stream, "431 Request Header Fields Too Large", "Request headers exceeded the supported size.\n"),
        else => return err,
    };
    if (request.len == 0) return;

    const line_end = std.mem.indexOf(u8, request, "\r\n") orelse
        std.mem.indexOfScalar(u8, request, '\n') orelse
        return writeTextResponse(io, stream, "400 Bad Request", "Malformed request line.\n");
    const line = request[0..line_end];

    var parts = std.mem.tokenizeScalar(u8, line, ' ');
    const method = parts.next() orelse
        return writeTextResponse(io, stream, "400 Bad Request", "Missing request method.\n");
    const target = parts.next() orelse
        return writeTextResponse(io, stream, "400 Bad Request", "Missing request target.\n");

    const is_get = std.mem.eql(u8, method, "GET");
    const is_head = std.mem.eql(u8, method, "HEAD");
    if (!is_get and !is_head) {
        return writeTextResponse(io, stream, "405 Method Not Allowed", "Only GET and HEAD are supported.\n");
    }

    var normalized_buf: [std.fs.max_path_bytes]u8 = undefined;
    const normalized = normalizeRequestTarget(target, &normalized_buf) catch {
        return writeTextResponse(io, stream, "400 Bad Request", "Invalid request target.\n");
    };

    std.log.info("{s} /{s}", .{ method, normalized });

    if (std.mem.eql(u8, normalized, health_check_path)) {
        return writeTextResponse(io, stream, "200 OK", "ok\n");
    }

    var file = web_dir.openFile(io, normalized, .{}) catch |err| switch (err) {
        error.FileNotFound => return writeTextResponse(io, stream, "404 Not Found", "Resource not found.\n"),
        else => return err,
    };
    defer file.close(io);

    const file_stat = try file.stat(io);
    const content_type = contentTypeForPath(normalized);

    const wants_gzip = isCompressiblePath(normalized) and
        acceptsGzip(headerValue(request, "accept-encoding") orelse "");
    const compressed: ?[]const u8 = if (wants_gzip) blk: {
        const bytes = cache.gzipFor(
            io,
            web_dir,
            normalized,
            file_stat.mtime.toNanoseconds(),
            file_stat.size,
        ) catch break :blk null;
        // Tiny files can grow once the gzip header is added; identity wins there.
        if (!preferCompressed(bytes.len, file_stat.size)) break :blk null;
        break :blk bytes;
    } else null;

    var etag_buf: [64]u8 = undefined;
    const etag = try makeEtag(&etag_buf, file_stat.mtime.toNanoseconds(), file_stat.size, compressed != null);

    if (headerValue(request, "if-none-match")) |if_none_match| {
        if (etagMatches(if_none_match, etag)) {
            try writeResponseHead(io, stream, .{
                .status = "304 Not Modified",
                .etag = etag,
                .content_encoding = if (compressed != null) "gzip" else null,
            });
            return;
        }
    }

    if (compressed) |bytes| {
        try writeResponseHead(io, stream, .{
            .status = "200 OK",
            .content_type = content_type,
            .content_length = bytes.len,
            .content_encoding = "gzip",
            .etag = etag,
        });
        if (is_head) return;

        var out_buf: [stream_buffer_size]u8 = undefined;
        var out = stream.writer(io, &out_buf);
        try out.interface.writeAll(bytes);
        try out.interface.flush();
        return;
    }

    try writeResponseHead(io, stream, .{
        .status = "200 OK",
        .content_type = content_type,
        .content_length = file_stat.size,
        .etag = etag,
    });
    if (is_head) return;

    var file_buf: [stream_buffer_size]u8 = undefined;
    var file_reader = file.readerStreaming(io, &file_buf);
    var out_buf: [stream_buffer_size]u8 = undefined;
    var out = stream.writer(io, &out_buf);
    _ = try file_reader.interface.streamRemaining(&out.interface);
    try out.interface.flush();
}

fn readRequest(io: Io, stream: Io.net.Stream, buffer: []u8) ![]const u8 {
    var stream_buf: [512]u8 = undefined;
    var reader = stream.reader(io, &stream_buf);
    var used: usize = 0;

    while (used < buffer.len) {
        const available = reader.interface.peekGreedy(1) catch |err| switch (err) {
            error.EndOfStream => break,
            error.ReadFailed => return reader.err orelse error.Unexpected,
        };
        const take_n = @min(available.len, buffer.len - used);
        @memcpy(buffer[used..][0..take_n], available[0..take_n]);
        used += take_n;
        reader.interface.toss(take_n);

        if (std.mem.indexOf(u8, buffer[0..used], "\r\n\r\n") != null or
            std.mem.indexOf(u8, buffer[0..used], "\n\n") != null)
        {
            break;
        }
    }

    if (used == buffer.len and
        std.mem.indexOf(u8, buffer, "\r\n\r\n") == null and
        std.mem.indexOf(u8, buffer, "\n\n") == null)
    {
        return error.RequestTooLarge;
    }

    return buffer[0..used];
}

const ResponseHead = struct {
    status: []const u8,
    content_type: ?[]const u8 = null,
    content_length: ?u64 = null,
    content_encoding: ?[]const u8 = null,
    etag: ?[]const u8 = null,
};

fn writeResponseHead(io: Io, stream: Io.net.Stream, response: ResponseHead) !void {
    var header_buf: [header_buffer_size]u8 = undefined;
    var head = Io.Writer.fixed(&header_buf);

    try head.print("HTTP/1.1 {s}\r\n", .{response.status});
    if (response.content_type) |value| try head.print("Content-Type: {s}\r\n", .{value});
    if (response.content_length) |value| try head.print("Content-Length: {d}\r\n", .{value});
    if (response.content_encoding) |value| try head.print("Content-Encoding: {s}\r\n", .{value});
    if (response.etag) |value| try head.print("ETag: {s}\r\n", .{value});
    try head.writeAll(
        "Cache-Control: no-cache\r\n" ++
            "Vary: Accept-Encoding\r\n" ++
            "X-Content-Type-Options: nosniff\r\n" ++
            "Referrer-Policy: no-referrer\r\n" ++
            "X-Frame-Options: DENY\r\n" ++
            "Content-Security-Policy: default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'; connect-src 'self'; img-src 'self' data:; font-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\n" ++
            "Connection: close\r\n\r\n",
    );

    var out_buf: [512]u8 = undefined;
    var out = stream.writer(io, &out_buf);
    try out.interface.writeAll(head.buffered());
    try out.interface.flush();
}

fn writeTextResponse(io: Io, stream: Io.net.Stream, status: []const u8, body: []const u8) !void {
    try writeResponseHead(io, stream, .{
        .status = status,
        .content_type = "text/plain; charset=utf-8",
        .content_length = body.len,
    });
    var out_buf: [256]u8 = undefined;
    var out = stream.writer(io, &out_buf);
    try out.interface.writeAll(body);
    try out.interface.flush();
}

/// Case-insensitive request header lookup. Returns the first matching value with
/// surrounding whitespace trimmed, or null when the header is absent.
pub fn headerValue(request: []const u8, name: []const u8) ?[]const u8 {
    const first_end = std.mem.indexOfScalar(u8, request, '\n') orelse return null;
    var index = first_end + 1;

    while (index < request.len) {
        const remaining = request[index..];
        const line_end = std.mem.indexOfScalar(u8, remaining, '\n') orelse remaining.len;
        var header_line = remaining[0..line_end];
        if (header_line.len > 0 and header_line[header_line.len - 1] == '\r') {
            header_line = header_line[0 .. header_line.len - 1];
        }
        if (header_line.len == 0) return null;

        if (std.mem.indexOfScalar(u8, header_line, ':')) |colon| {
            const key = std.mem.trim(u8, header_line[0..colon], " \t");
            if (std.ascii.eqlIgnoreCase(key, name)) {
                return std.mem.trim(u8, header_line[colon + 1 ..], " \t");
            }
        }

        index += line_end + 1;
    }

    return null;
}

/// True when the client advertises gzip (or `*`) with a non-zero quality value.
pub fn acceptsGzip(header_value: []const u8) bool {
    var entries = std.mem.splitScalar(u8, header_value, ',');
    while (entries.next()) |raw_entry| {
        const entry = std.mem.trim(u8, raw_entry, " \t");
        if (entry.len == 0) continue;

        const separator = std.mem.indexOfScalar(u8, entry, ';') orelse entry.len;
        const coding = std.mem.trim(u8, entry[0..separator], " \t");
        if (!std.ascii.eqlIgnoreCase(coding, "gzip") and !std.mem.eql(u8, coding, "*")) continue;

        var rejected = false;
        var params = std.mem.splitScalar(u8, entry[separator..], ';');
        while (params.next()) |raw_param| {
            const param = std.mem.trim(u8, raw_param, " \t");
            if (std.ascii.startsWithIgnoreCase(param, "q=")) {
                const quality = std.mem.trim(u8, param[2..], " \t");
                if (std.fmt.parseFloat(f32, quality)) |value| {
                    if (value <= 0) rejected = true;
                } else |_| {}
            }
        }
        if (!rejected) return true;
    }

    return false;
}

/// True when the entity tag matches, accepting `*`, weak (`W/`) validators and
/// comma separated lists.
pub fn etagMatches(if_none_match: []const u8, etag: []const u8) bool {
    var entries = std.mem.splitScalar(u8, if_none_match, ',');
    while (entries.next()) |raw_entry| {
        var candidate = std.mem.trim(u8, raw_entry, " \t");
        if (std.mem.eql(u8, candidate, "*")) return true;
        if (std.mem.startsWith(u8, candidate, "W/")) candidate = candidate[2..];
        if (std.mem.eql(u8, candidate, etag)) return true;
    }
    return false;
}

pub fn makeEtag(buffer: []u8, mtime_ns: i96, size: u64, gzip: bool) ![]const u8 {
    return std.fmt.bufPrint(buffer, "\"{d}-{d}{s}\"", .{
        mtime_ns,
        size,
        if (gzip) "-gz" else "",
    });
}

/// A compressed variant is only worth sending when it is strictly smaller than
/// the identity encoding.
pub fn preferCompressed(compressed_len: usize, identity_len: u64) bool {
    return compressed_len < identity_len;
}

/// Content that gzip reliably shrinks. Already-compressed formats stay identity.
pub fn isCompressiblePath(path: []const u8) bool {
    const extension = std.fs.path.extension(path);
    const compressible = [_][]const u8{ ".html", ".css", ".js", ".mjs", ".json", ".svg", ".wasm", ".map", ".txt" };
    for (compressible) |candidate| {
        if (std.ascii.eqlIgnoreCase(extension, candidate)) return true;
    }
    return false;
}

pub fn normalizeRequestTarget(raw_target: []const u8, buffer: []u8) RequestTargetError![]const u8 {
    const trimmed = raw_target[0 .. std.mem.indexOfAny(u8, raw_target, "?#") orelse raw_target.len];
    const ends_with_slash = trimmed.len == 0 or trimmed[trimmed.len - 1] == '/';

    var out_len: usize = 0;
    var segments = std.mem.splitScalar(u8, trimmed, '/');
    while (segments.next()) |segment| {
        if (segment.len == 0 or std.mem.eql(u8, segment, ".")) continue;
        if (std.mem.eql(u8, segment, "..")) return error.InvalidPath;
        if (std.mem.indexOfScalar(u8, segment, '\\') != null) return error.InvalidPath;

        if (out_len != 0) {
            if (out_len + 1 > buffer.len) return error.PathTooLong;
            buffer[out_len] = '/';
            out_len += 1;
        }
        if (out_len + segment.len > buffer.len) return error.PathTooLong;
        @memcpy(buffer[out_len .. out_len + segment.len], segment);
        out_len += segment.len;
    }

    if (out_len == 0 or ends_with_slash) {
        const suffix = if (out_len == 0) "index.html" else "/index.html";
        if (out_len + suffix.len > buffer.len) return error.PathTooLong;
        @memcpy(buffer[out_len .. out_len + suffix.len], suffix);
        out_len += suffix.len;
    }

    return buffer[0..out_len];
}

pub fn contentTypeForPath(path: []const u8) []const u8 {
    const extension = std.fs.path.extension(path);
    if (std.mem.eql(u8, extension, ".html")) return "text/html; charset=utf-8";
    if (std.mem.eql(u8, extension, ".css")) return "text/css; charset=utf-8";
    if (std.mem.eql(u8, extension, ".js")) return "text/javascript; charset=utf-8";
    if (std.mem.eql(u8, extension, ".json")) return "application/json; charset=utf-8";
    if (std.mem.eql(u8, extension, ".svg")) return "image/svg+xml";
    if (std.mem.eql(u8, extension, ".wasm")) return "application/wasm";
    return "application/octet-stream";
}

pub fn gzipAlloc(gpa: std.mem.Allocator, data: []const u8) ![]u8 {
    var out = try Io.Writer.Allocating.initCapacity(gpa, data.len / 3 + 256);
    errdefer out.deinit();

    var window: [flate.max_window_len]u8 = undefined;
    var compressor = try flate.Compress.init(&out.writer, &window, .gzip, .default);
    try compressor.writer.writeAll(data);
    try compressor.finish();

    return out.toOwnedSlice();
}

const CachedAsset = struct {
    name: []u8,
    mtime_ns: i96,
    size: u64,
    gzip: []u8,
};

/// Bounded in-memory cache of gzip-compressed assets, keyed by path plus mtime
/// and size so editing a file during development invalidates its entry.
pub const AssetCache = struct {
    gpa: std.mem.Allocator,
    items: std.ArrayList(CachedAsset) = .empty,

    pub fn init(gpa: std.mem.Allocator) AssetCache {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *AssetCache) void {
        for (self.items.items) |item| {
            self.gpa.free(item.name);
            self.gpa.free(item.gzip);
        }
        self.items.deinit(self.gpa);
    }

    pub fn find(self: *AssetCache, name: []const u8, mtime_ns: i96, size: u64) ?[]const u8 {
        for (self.items.items) |item| {
            if (item.size == size and item.mtime_ns == mtime_ns and std.mem.eql(u8, item.name, name)) {
                return item.gzip;
            }
        }
        return null;
    }

    pub fn gzipFor(
        self: *AssetCache,
        io: Io,
        dir: Io.Dir,
        name: []const u8,
        mtime_ns: i96,
        size: u64,
    ) ![]const u8 {
        if (self.find(name, mtime_ns, size)) |cached| return cached;

        const raw = try dir.readFileAlloc(io, name, self.gpa, .limited(max_compress_bytes));
        defer self.gpa.free(raw);

        const compressed = try gzipAlloc(self.gpa, raw);
        errdefer self.gpa.free(compressed);
        try self.store(name, mtime_ns, size, compressed);
        return compressed;
    }

    pub fn store(self: *AssetCache, name: []const u8, mtime_ns: i96, size: u64, compressed: []u8) !void {
        var index: usize = 0;
        while (index < self.items.items.len) {
            if (std.mem.eql(u8, self.items.items[index].name, name)) {
                const stale = self.items.swapRemove(index);
                self.gpa.free(stale.name);
                self.gpa.free(stale.gzip);
            } else {
                index += 1;
            }
        }

        if (self.items.items.len >= max_cached_assets) {
            const evicted = self.items.swapRemove(0);
            self.gpa.free(evicted.name);
            self.gpa.free(evicted.gzip);
        }

        const owned_name = try self.gpa.dupe(u8, name);
        errdefer self.gpa.free(owned_name);
        try self.items.append(self.gpa, .{
            .name = owned_name,
            .mtime_ns = mtime_ns,
            .size = size,
            .gzip = compressed,
        });
    }

    /// Best effort startup warmup: missing assets and compression failures are
    /// ignored so the server always starts.
    pub fn warm(self: *AssetCache, io: Io, dir: Io.Dir, name: []const u8) void {
        const file = dir.openFile(io, name, .{}) catch return;
        defer file.close(io);
        const file_stat = file.stat(io) catch return;
        const compressed = self.gzipFor(
            io,
            dir,
            name,
            file_stat.mtime.toNanoseconds(),
            file_stat.size,
        ) catch return;
        std.log.info("precompressed {s}: {d} -> {d} bytes", .{ name, file_stat.size, compressed.len });
    }
};

test "normalize request target defaults root to index" {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const normalized = try normalizeRequestTarget("/", &buf);
    try std.testing.expectEqualStrings("index.html", normalized);
}

test "normalize request target keeps health check path stable" {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const normalized = try normalizeRequestTarget("/healthz", &buf);
    try std.testing.expectEqualStrings(health_check_path, normalized);
}

test "normalize request target strips query and keeps nested files" {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const normalized = try normalizeRequestTarget("/assets/app.js?v=1", &buf);
    try std.testing.expectEqualStrings("assets/app.js", normalized);
}

test "normalize request target maps directory targets to index" {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const normalized = try normalizeRequestTarget("/docs/", &buf);
    try std.testing.expectEqualStrings("docs/index.html", normalized);
}

test "normalize request target rejects traversal" {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    try std.testing.expectError(error.InvalidPath, normalizeRequestTarget("/../secret.txt", &buf));
}

test "content type covers wasm and javascript" {
    try std.testing.expectEqualStrings("application/wasm", contentTypeForPath("app.wasm"));
    try std.testing.expectEqualStrings("text/javascript; charset=utf-8", contentTypeForPath("boot.js"));
}

test "parse port value rejects zero" {
    try std.testing.expectError(error.InvalidPort, parsePortValue("0"));
}

test "parse port value accepts valid port" {
    try std.testing.expectEqual(@as(u16, 8080), try parsePortValue("8080"));
}

test "header lookup is case insensitive and trims whitespace" {
    const request =
        "GET /app.wasm HTTP/1.1\r\n" ++
        "Host: 127.0.0.1:8080\r\n" ++
        "Accept-Encoding:   br, gzip;q=0.8 \r\n" ++
        "If-None-Match: \"42-7\"\r\n" ++
        "\r\n";

    try std.testing.expectEqualStrings("br, gzip;q=0.8", headerValue(request, "accept-encoding").?);
    try std.testing.expectEqualStrings("\"42-7\"", headerValue(request, "if-none-match").?);
    try std.testing.expect(headerValue(request, "accept-language") == null);
}

test "accept-encoding decides gzip eligibility" {
    try std.testing.expect(acceptsGzip("gzip"));
    try std.testing.expect(acceptsGzip("GZIP"));
    try std.testing.expect(acceptsGzip("br, deflate, gzip;q=0.8"));
    try std.testing.expect(acceptsGzip("*"));
    try std.testing.expect(!acceptsGzip(""));
    try std.testing.expect(!acceptsGzip("br, deflate"));
    try std.testing.expect(!acceptsGzip("gzip;q=0"));
    try std.testing.expect(!acceptsGzip("gzip; q=0.000, br"));
}

test "entity tag matching accepts wildcard, weak and list forms" {
    const etag = "\"1700-42-gz\"";
    try std.testing.expect(etagMatches(etag, etag));
    try std.testing.expect(etagMatches("*", etag));
    try std.testing.expect(etagMatches("W/\"1700-42-gz\"", etag));
    try std.testing.expect(etagMatches("\"other\", \"1700-42-gz\"", etag));
    try std.testing.expect(!etagMatches("\"1700-42\"", etag));
    try std.testing.expect(!etagMatches("", etag));
}

test "etag distinguishes encoded variants" {
    var identity_buf: [64]u8 = undefined;
    var gzip_buf: [64]u8 = undefined;
    const identity = try makeEtag(&identity_buf, 1_700_000_000, 42, false);
    const compressed = try makeEtag(&gzip_buf, 1_700_000_000, 42, true);

    try std.testing.expectEqualStrings("\"1700000000-42\"", identity);
    try std.testing.expectEqualStrings("\"1700000000-42-gz\"", compressed);
    try std.testing.expect(!std.mem.eql(u8, identity, compressed));
}

test "compressed variants are only preferred when smaller" {
    try std.testing.expect(preferCompressed(300, 1000));
    try std.testing.expect(!preferCompressed(1000, 1000));
    try std.testing.expect(!preferCompressed(40, 20));
}

test "compressible paths cover text assets but not images" {
    try std.testing.expect(isCompressiblePath("app.wasm"));
    try std.testing.expect(isCompressiblePath("main.js"));
    try std.testing.expect(isCompressiblePath("styles.css"));
    try std.testing.expect(isCompressiblePath("nested/docs/index.html"));
    try std.testing.expect(!isCompressiblePath("logo.png"));
    try std.testing.expect(!isCompressiblePath("font.woff2"));
}

test "gzip compresses and round-trips through the std decompressor" {
    const gpa = std.testing.allocator;

    var input_buf: [4096]u8 = undefined;
    var input_len: usize = 0;
    const chunk = "zt-ui frame arena: rect, text, points. ";
    while (input_len < input_buf.len) {
        const take = @min(chunk.len, input_buf.len - input_len);
        @memcpy(input_buf[input_len..][0..take], chunk[0..take]);
        input_len += take;
    }
    const input = input_buf[0..input_len];

    const compressed = try gzipAlloc(gpa, input);
    defer gpa.free(compressed);

    try std.testing.expect(compressed.len > 18);
    try std.testing.expect(compressed.len < input.len);
    try std.testing.expectEqual(@as(u8, 0x1f), compressed[0]);
    try std.testing.expectEqual(@as(u8, 0x8b), compressed[1]);

    var compressed_reader = Io.Reader.fixed(compressed);
    var window: [flate.max_window_len]u8 = undefined;
    var decompressor = flate.Decompress.init(&compressed_reader, .gzip, &window);

    var output_buf: [8192]u8 = undefined;
    var output = Io.Writer.fixed(&output_buf);
    _ = try decompressor.reader.streamRemaining(&output);

    try std.testing.expectEqualStrings(input, output.buffered());
}

test "asset cache reuses entries for unchanged files and invalidates on change" {
    const gpa = std.testing.allocator;

    var cache = AssetCache.init(gpa);
    defer cache.deinit();

    try std.testing.expect(cache.find("main.js", 1_000, 100) == null);

    const payload = try gpa.dupe(u8, "compressed");
    try cache.store("main.js", 1_000, 100, payload);

    try std.testing.expectEqualStrings("compressed", cache.find("main.js", 1_000, 100).?);
    try std.testing.expect(cache.find("main.js", 2_000, 100) == null);
    try std.testing.expect(cache.find("main.js", 1_000, 200) == null);
    try std.testing.expect(cache.find("other.js", 1_000, 100) == null);
}

test "asset cache replaces stale entries for the same path" {
    const gpa = std.testing.allocator;

    var cache = AssetCache.init(gpa);
    defer cache.deinit();

    try cache.store("main.js", 1_000, 100, try gpa.dupe(u8, "old"));
    try cache.store("main.js", 2_000, 100, try gpa.dupe(u8, "new"));

    try std.testing.expectEqualStrings("new", cache.find("main.js", 2_000, 100).?);
    try std.testing.expect(cache.find("main.js", 1_000, 100) == null);
    try std.testing.expectEqual(@as(usize, 1), cache.items.items.len);
}
