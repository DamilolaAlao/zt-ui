const AppRuntime = @import("zt_ui").AppRuntime;

var runtime: AppRuntime = undefined;
var runtime_ready = false;

fn getRuntime() *AppRuntime {
    if (!runtime_ready) {
        runtime.init();
        runtime_ready = true;
    }
    return &runtime;
}

export fn initRuntime(width: f32, height: f32) void {
    var app = getRuntime();
    app.resize(width, height);
}

export fn resize(width: f32, height: f32) void {
    getRuntime().resize(width, height);
}

export fn beginFrame(dt_ms: f32) void {
    getRuntime().frame(dt_ms) catch unreachable;
}

export fn pointerMove(x: f32, y: f32) void {
    getRuntime().input.pointerMove(x, y);
}

export fn pointerButton(button: u32, down: bool) void {
    getRuntime().input.pointerButton(button, down);
}

export fn pointerWheel(delta_x: f32, delta_y: f32) void {
    getRuntime().input.pointerWheel(delta_x, delta_y);
}

export fn keyEvent(code: u32, down: bool) void {
    getRuntime().input.keyEvent(code, down);
}

var audio_event_buf: [8192]u8 = undefined;

export fn getAudioEventBufPtr() usize {
    return @intFromPtr(&audio_event_buf);
}

export fn getAudioEventBufCap() usize {
    return audio_event_buf.len;
}

export fn pushAudioEvent(len: usize) void {
    if (len > audio_event_buf.len) return;
    getRuntime().pushAudioEvent(audio_event_buf[0..len]);
}

export fn getCommandsPtr() usize {
    return @intFromPtr(getRuntime().renderer.commandsPtr());
}

export fn getCommandsLen() usize {
    return getRuntime().renderer.commandCount();
}

export fn getTextPtr() usize {
    return @intFromPtr(getRuntime().renderer.textPtr());
}

export fn getTextLen() usize {
    return getRuntime().renderer.textLen();
}

export fn getPointsPtr() usize {
    return @intFromPtr(getRuntime().renderer.pointsPtr());
}

export fn getPointsLen() usize {
    return getRuntime().renderer.pointLen();
}

// ---------------------------------------------------------------------------
// Arcade controls. The host buttons talk to the same DinoState that the
// keyboard, pointer, and autopilot already drive, so both input routes stay
// in sync without duplicating any flight logic.
// ---------------------------------------------------------------------------

fn dino() *@TypeOf(@as(AppRuntime, undefined).state.dino) {
    return &getRuntime().state.dino;
}

/// Context-sensitive primary action: launch when idle, flap while flying, and
/// start a fresh run after a crash.
export fn dinoPrimary() void {
    const state = dino();
    if (!state.running or state.dead) {
        state.resetRun();
    } else {
        state.flap(true);
    }
}

/// Always begins a fresh run, including mid-flight.
export fn dinoRetry() void {
    dino().resetRun();
}

export fn dinoToggleAutopilot() void {
    const state = dino();
    state.autopilot = !state.autopilot;
}

export fn getDinoScore() f32 {
    return if (runtime_ready) runtime.state.dino.score else 0;
}

export fn getDinoBest() f32 {
    return if (runtime_ready) runtime.state.dino.hi else 0;
}

export fn getDinoPipes() u32 {
    return if (runtime_ready) runtime.state.dino.pipes_cleared else 0;
}

export fn getDinoSpeed() f32 {
    return if (runtime_ready) runtime.state.dino.speed else 2.8;
}

export fn isDinoRunning() u32 {
    return if (runtime_ready and runtime.state.dino.running) 1 else 0;
}

export fn isDinoDead() u32 {
    return if (runtime_ready and runtime.state.dino.dead) 1 else 0;
}

export fn isDinoAutopilot() u32 {
    return if (runtime_ready and runtime.state.dino.autopilot) 1 else 0;
}
