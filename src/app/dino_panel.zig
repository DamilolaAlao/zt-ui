const std = @import("std");
const commands = @import("../gfx/commands.zig");
const color = @import("../gfx/color.zig");
const ui_runtime = @import("../ui/ui.zig");
const dino_state = @import("dino_state.zig");

const key_space: u32 = 32;
const key_arrow_up: u32 = 38;
const key_a: u32 = 65;
const key_r: u32 = 82;

const Palette = struct {
    body: u32,
    highlight: u32,
    shade: u32,
    lip: u32,
    lip_highlight: u32,
    lip_shadow: u32,
    outline: u32,
};

const day_pipe = Palette{
    .body = color.rgba(21, 165, 121, 255),
    .highlight = color.rgba(119, 240, 194, 130),
    .shade = color.rgba(5, 92, 83, 92),
    .lip = color.rgba(255, 209, 98, 255),
    .lip_highlight = color.rgba(255, 244, 191, 218),
    .lip_shadow = color.rgba(203, 137, 52, 185),
    .outline = color.rgba(12, 91, 86, 105),
};

const night_pipe = Palette{
    .body = color.rgba(21, 133, 132, 255),
    .highlight = color.rgba(92, 219, 201, 128),
    .shade = color.rgba(6, 57, 79, 105),
    .lip = color.rgba(248, 190, 92, 255),
    .lip_highlight = color.rgba(255, 228, 160, 210),
    .lip_shadow = color.rgba(170, 105, 54, 180),
    .outline = color.rgba(14, 27, 64, 150),
};

const Cloud = struct { x: f32, y: f32, scale: f32, speed: f32 };
const clouds = [_]Cloud{
    .{ .x = 58, .y = 48, .scale = 0.78, .speed = 7.0 },
    .{ .x = 338, .y = 102, .scale = 0.48, .speed = 4.5 },
    .{ .x = 570, .y = 46, .scale = 0.62, .speed = 6.0 },
    .{ .x = 842, .y = 100, .scale = 0.92, .speed = 8.0 },
};

const Star = struct { x: f32, y: f32, size: f32, phase: f32 };
const stars = [_]Star{
    .{ .x = 42, .y = 36, .size = 2.4, .phase = 0.2 },
    .{ .x = 104, .y = 78, .size = 1.7, .phase = 1.6 },
    .{ .x = 168, .y = 28, .size = 2.1, .phase = 2.4 },
    .{ .x = 222, .y = 108, .size = 1.5, .phase = 0.8 },
    .{ .x = 286, .y = 54, .size = 2.5, .phase = 3.1 },
    .{ .x = 350, .y = 24, .size = 1.6, .phase = 4.2 },
    .{ .x = 418, .y = 86, .size = 1.8, .phase = 1.1 },
    .{ .x = 472, .y = 40, .size = 2.2, .phase = 5.2 },
    .{ .x = 538, .y = 66, .size = 1.4, .phase = 2.9 },
    .{ .x = 600, .y = 24, .size = 2.6, .phase = 0.5 },
    .{ .x = 664, .y = 92, .size = 1.8, .phase = 3.8 },
    .{ .x = 724, .y = 36, .size = 2.0, .phase = 1.9 },
    .{ .x = 870, .y = 32, .size = 1.7, .phase = 4.8 },
    .{ .x = 914, .y = 88, .size = 2.3, .phase = 2.1 },
    .{ .x = 126, .y = 144, .size = 1.4, .phase = 5.8 },
    .{ .x = 510, .y = 132, .size = 1.5, .phase = 4.4 },
};

pub fn draw(ui: *ui_runtime.UI, state: *dino_state.DinoState, rect: commands.Rect, time_s: f32) !void {
    const play = rect;
    const widget_id = ui.id("dino_playfield");
    const interaction = ui.interact(widget_id, play);

    if (ui.input.keyPressed(key_space) or ui.input.keyPressed(key_arrow_up)) {
        state.flap(false);
    }
    if (ui.input.keyPressed(key_a)) {
        state.autopilot = !state.autopilot;
    }
    if (ui.input.keyPressed(key_r)) {
        state.resetRun();
    }

    if (interaction.clicked) {
        if (!state.running or state.dead) {
            state.flap(true);
        } else {
            const world = screenToWorld(play, ui.input.mousePosition());
            state.setAim(world.y);
            state.flap(false);
        }
    }

    try drawPlayfield(ui, state, play, time_s);
}

fn screenToWorld(play: commands.Rect, screen: commands.Vec2) commands.Vec2 {
    const sx = if (play.w > 0) (screen.x - play.x) / play.w else 0;
    const sy = if (play.h > 0) (screen.y - play.y) / play.h else 0;
    return commands.Vec2.init(sx * dino_state.world_w, sy * dino_state.world_h);
}

fn worldToScreen(play: commands.Rect, x: f32, y: f32) commands.Vec2 {
    return commands.Vec2.init(
        play.x + (x / dino_state.world_w) * play.w,
        play.y + (y / dino_state.world_h) * play.h,
    );
}

fn worldRect(play: commands.Rect, x: f32, y: f32, w: f32, h: f32) commands.Rect {
    const scale_x = play.w / dino_state.world_w;
    const scale_y = play.h / dino_state.world_h;
    return commands.Rect.init(
        play.x + x * scale_x,
        play.y + y * scale_y,
        w * scale_x,
        h * scale_y,
    );
}

fn mixChannel(a: u32, b: u32, shift: u5, t: f32) u8 {
    const from: f32 = @floatFromInt((a >> shift) & 0xff);
    const to: f32 = @floatFromInt((b >> shift) & 0xff);
    return @intFromFloat(@max(0, @min(255, from + (to - from) * t + 0.5)));
}

fn mixColor(a: u32, b: u32, t: f32) u32 {
    return color.rgba(
        mixChannel(a, b, 0, t),
        mixChannel(a, b, 8, t),
        mixChannel(a, b, 16, t),
        255,
    );
}

fn skyColor(night: bool, t: f32) u32 {
    const top = if (night) color.rgba(12, 18, 57, 255) else color.rgba(43, 148, 232, 255);
    const middle = if (night) color.rgba(47, 44, 122, 255) else color.rgba(121, 218, 251, 255);
    const horizon = if (night) color.rgba(146, 91, 155, 255) else color.rgba(255, 242, 204, 255);
    if (t < 0.56) return mixColor(top, middle, t / 0.56);
    return mixColor(middle, horizon, (t - 0.56) / 0.44);
}

fn drawSky(ui: *ui_runtime.UI, play: commands.Rect, night: bool, time_s: f32) !void {
    const bands: usize = 24;
    const band_h = play.h / @as(f32, @floatFromInt(bands));
    var i: usize = 0;
    while (i < bands) : (i += 1) {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(bands - 1));
        const band = commands.Rect.init(
            play.x,
            play.y + @as(f32, @floatFromInt(i)) * band_h,
            play.w,
            band_h + 1.1,
        );
        try ui.renderer.pushRect(band, skyColor(night, t));
    }

    if (night) {
        for (stars) |star| {
            const twinkle = 0.5 + 0.5 * std.math.sin(time_s * 1.9 + star.phase);
            const alpha: u8 = @intFromFloat(90.0 + twinkle * 150.0);
            const glow = worldRect(play, star.x - star.size * 1.7, star.y - star.size * 0.6, star.size * 3.4, star.size * 1.2);
            try ui.renderer.pushRoundedRect(glow, color.rgba(255, 244, 209, 32), glow.h / 2);
            const core = worldRect(play, star.x - star.size * 0.6, star.y - star.size * 0.6, star.size * 1.2, star.size * 1.2);
            try ui.renderer.pushRoundedRect(core, color.rgba(255, 247, 222, alpha), core.h / 2);
        }

        const moon_size = play.h * 0.092;
        const moon_x = play.x + play.w * 0.795;
        const moon_y = play.y + play.h * 0.215;
        const halo = commands.Rect.init(moon_x - moon_size * 1.7, moon_y - moon_size * 1.7, moon_size * 3.4, moon_size * 3.4);
        try ui.renderer.pushRoundedRect(halo, color.rgba(173, 167, 255, 28), halo.h / 2);
        const inner_halo = commands.Rect.init(moon_x - moon_size * 1.16, moon_y - moon_size * 1.16, moon_size * 2.32, moon_size * 2.32);
        try ui.renderer.pushRoundedRect(inner_halo, color.rgba(205, 190, 255, 34), inner_halo.h / 2);
        const moon = commands.Rect.init(moon_x - moon_size / 2, moon_y - moon_size / 2, moon_size, moon_size);
        try ui.renderer.pushRoundedRect(moon, color.rgba(247, 242, 224, 242), moon.h / 2);
        // Two soft craters give the moon some character without a bitmap.
        const crater_a = commands.Rect.init(moon.x + moon.w * 0.25, moon.y + moon.h * 0.24, moon.w * 0.21, moon.h * 0.21);
        try ui.renderer.pushRoundedRect(crater_a, color.rgba(196, 185, 220, 95), crater_a.h / 2);
        const crater_b = commands.Rect.init(moon.x + moon.w * 0.57, moon.y + moon.h * 0.49, moon.w * 0.14, moon.h * 0.14);
        try ui.renderer.pushRoundedRect(crater_b, color.rgba(196, 185, 220, 75), crater_b.h / 2);
    } else {
        const sun_size = play.h * 0.148;
        const sun_x = play.x + play.w * 0.79;
        const sun_y = play.y + play.h * 0.24;
        const halo = commands.Rect.init(sun_x - sun_size * 1.2, sun_y - sun_size * 1.2, sun_size * 2.4, sun_size * 2.4);
        try ui.renderer.pushRoundedRect(halo, color.rgba(255, 247, 185, 30), halo.h / 2);
        const middle_halo = commands.Rect.init(sun_x - sun_size * 0.84, sun_y - sun_size * 0.84, sun_size * 1.68, sun_size * 1.68);
        try ui.renderer.pushRoundedRect(middle_halo, color.rgba(255, 243, 165, 50), middle_halo.h / 2);
        const sun = commands.Rect.init(sun_x - sun_size / 2, sun_y - sun_size / 2, sun_size, sun_size);
        try ui.renderer.pushRoundedRect(sun, color.rgba(255, 239, 152, 242), sun.h / 2);
        const glint = commands.Rect.init(sun.x + sun.w * 0.21, sun.y + sun.h * 0.19, sun.w * 0.25, sun.h * 0.25);
        try ui.renderer.pushRoundedRect(glint, color.rgba(255, 251, 214, 115), glint.h / 2);
    }
}

fn drawCloud(ui: *ui_runtime.UI, play: commands.Rect, x: f32, y: f32, s: f32, fill: u32) !void {
    const base = worldRect(play, x, y + 9 * s, 94 * s, 23 * s);
    try ui.renderer.pushRoundedRect(base, fill, base.h / 2);
    const puff_a = worldRect(play, x + 15 * s, y + 6 * s, 34 * s, 34 * s);
    try ui.renderer.pushRoundedRect(puff_a, fill, puff_a.h / 2);
    const puff_b = worldRect(play, x + 38 * s, y - 4 * s, 43 * s, 41 * s);
    try ui.renderer.pushRoundedRect(puff_b, fill, puff_b.h / 2);
    const puff_c = worldRect(play, x + 66 * s, y + 4 * s, 27 * s, 29 * s);
    try ui.renderer.pushRoundedRect(puff_c, fill, puff_c.h / 2);
}

fn drawClouds(ui: *ui_runtime.UI, play: commands.Rect, night: bool, time_s: f32) !void {
    const fill = if (night) color.rgba(191, 195, 255, 32) else color.rgba(255, 255, 255, 165);
    const span = dino_state.world_w + 220.0;
    for (clouds) |cloud| {
        const x = @mod(cloud.x - time_s * cloud.speed + 110.0, span) - 140.0;
        try drawCloud(ui, play, x, cloud.y, cloud.scale, fill);
    }
}

fn drawHills(ui: *ui_runtime.UI, play: commands.Rect, night: bool) !void {
    const far = if (night) color.rgba(79, 89, 164, 215) else color.rgba(137, 229, 213, 220);
    const near = if (night) color.rgba(61, 71, 142, 225) else color.rgba(107, 219, 199, 230);
    const shoulders = [_]struct { x: f32, top: f32, width: f32, fill: u32 }{
        .{ .x = -134, .top = 247, .width = 286, .fill = far },
        .{ .x = 82, .top = 266, .width = 214, .fill = near },
        .{ .x = 238, .top = 238, .width = 322, .fill = far },
        .{ .x = 500, .top = 260, .width = 232, .fill = near },
        .{ .x = 678, .top = 236, .width = 308, .fill = far },
        .{ .x = 902, .top = 258, .width = 238, .fill = near },
    };
    for (shoulders) |hill| {
        const dome = worldRect(play, hill.x, hill.top, hill.width, hill.width * 1.65);
        try ui.renderer.pushRoundedRect(dome, hill.fill, @min(dome.w, dome.h) / 2);
    }
}

fn drawGround(ui: *ui_runtime.UI, play: commands.Rect, night: bool, time_s: f32) !void {
    const ground_y = 318.0;
    const body = if (night) color.rgba(25, 85, 112, 255) else color.rgba(47, 185, 158, 255);
    const grass = if (night) color.rgba(64, 176, 158, 255) else color.rgba(148, 236, 139, 255);
    const grass_shadow = if (night) color.rgba(16, 73, 104, 160) else color.rgba(13, 129, 117, 95);
    const deep = if (night) color.rgba(8, 45, 77, 120) else color.rgba(8, 121, 119, 68);
    const dash = if (night) color.rgba(158, 234, 224, 30) else color.rgba(11, 116, 116, 64);

    try ui.renderer.pushRect(worldRect(play, 0, ground_y, dino_state.world_w, dino_state.world_h - ground_y), body);
    try ui.renderer.pushRect(worldRect(play, 0, ground_y + 16, dino_state.world_w, dino_state.world_h - ground_y - 16), deep);
    try ui.renderer.pushRect(worldRect(play, 0, ground_y, dino_state.world_w, 4.6), grass);
    try ui.renderer.pushRect(worldRect(play, 0, ground_y + 4.6, dino_state.world_w, 1.35), grass_shadow);

    // Small rolling dashes make the ground feel alive even while the dino hovers.
    var i: usize = 0;
    while (i < 17) : (i += 1) {
        const raw = @as(f32, @floatFromInt(i)) * 63.0 - time_s * 31.0;
        const x = @mod(raw + 36.0, dino_state.world_w + 72.0) - 36.0;
        const y = ground_y + 9.3 + @as(f32, @floatFromInt(i % 2)) * 4.8;
        const w: f32 = if (i % 3 == 0) 23.0 else 14.0;
        const pill = worldRect(play, x, y, w, 2.8);
        try ui.renderer.pushRoundedRect(pill, dash, pill.h / 2);
    }

    // A few lighter grass flecks add texture along the bright rim.
    try ui.renderer.pushRect(worldRect(play, 0, ground_y + 6.0, dino_state.world_w, 2.0), color.withAlpha(grass, if (night) 32 else 62));
}

fn drawPipe(ui: *ui_runtime.UI, play: commands.Rect, x: f32, y: f32, w: f32, h: f32, palette: Palette, is_top: bool) !void {
    if (h <= 0) return;
    const scale_x = play.w / dino_state.world_w;
    const scale_y = play.h / dino_state.world_h;

    try ui.renderer.pushRect(worldRect(play, x, y, w, h), palette.body);

    const stripe_x = x + w * 0.115;
    const stripe_w = w * 0.135;
    const stripe = worldRect(play, stripe_x, y, stripe_w, h);
    try ui.renderer.pushRoundedRect(stripe, palette.highlight, stripe.w / 2);
    const shade = worldRect(play, x + w * 0.72, y, w * 0.19, h);
    try ui.renderer.pushRoundedRect(shade, palette.shade, shade.w / 2);

    // Soft lip shadow and highlight: the gold cap keeps the gap readable.
    const lip_h = 19.0;
    const lip_y = if (is_top) y + h - lip_h else y - 1.0;
    const lip = worldRect(play, x - 5.5, lip_y, w + 11.0, lip_h);
    const lip_radius: f32 = @min(8.0 * @min(scale_x, 1.8), lip.h / 2);
    try ui.renderer.pushRoundedRect(lip, palette.lip, lip_radius);
    try ui.renderer.pushStrokeRoundedRect(lip, palette.outline, lip_radius, @max(1.0, 1.35 * @min(scale_x, 1.3)));

    const shine = worldRect(play, x - 0.5, lip_y + 3.4, w + 1.0, 3.5);
    try ui.renderer.pushRoundedRect(shine, palette.lip_highlight, shine.h / 2);
    const lower = worldRect(play, x + 1.5, lip_y + lip_h - 5.2, w - 3.0, 2.25);
    try ui.renderer.pushRoundedRect(lower, palette.lip_shadow, lower.h / 2);
    _ = scale_y;
}

fn drawPipes(ui: *ui_runtime.UI, state: *dino_state.DinoState, play: commands.Rect) !void {
    const palette = if (state.night) night_pipe else day_pipe;
    const ground_y = state.groundY();
    for (state.obstacles[0..state.obstacle_len]) |o| {
        const top_h = o.gap_y - o.gap_h / 2;
        const bot_y = o.gap_y + o.gap_h / 2;
        if (top_h > 0) {
            try drawPipe(ui, play, o.x, 0, o.w, top_h, palette, true);
        }
        const bot_h = ground_y - bot_y;
        if (bot_h > 0) {
            try drawPipe(ui, play, o.x, bot_y, o.w, bot_h, palette, false);
        }
    }
}

fn drawDino(ui: *ui_runtime.UI, state: *dino_state.DinoState, play: commands.Rect, time_s: f32) !void {
    const bird = state.birdRect();
    const x = bird.x;
    const y = bird.y;
    const bob = if (state.running and !state.dead) std.math.sin(time_s * 3.2) * 0.35 else std.math.sin(time_s * 2.1) * 0.55;
    const yb = y + bob;

    // Tail feathers tucked behind the body.
    const tail = worldRect(play, x - 5.0, yb + 10.0, 15.0, 10.0);
    try ui.renderer.pushRoundedRect(tail, color.rgba(255, 145, 73, 255), tail.h / 2);
    const tail_tip = worldRect(play, x - 7.0, yb + 13.0, 10.0, 6.0);
    try ui.renderer.pushRoundedRect(tail_tip, color.rgba(255, 180, 83, 255), tail_tip.h / 2);

    // A little crest peeking over the head.
    const crest_a = worldRect(play, x + 10.5, yb - 2.6, 8.0, 8.0);
    try ui.renderer.pushRoundedRect(crest_a, color.rgba(255, 151, 69, 255), crest_a.h / 2);
    const crest_b = worldRect(play, x + 17.0, yb - 3.8, 8.5, 8.5);
    try ui.renderer.pushRoundedRect(crest_b, color.rgba(255, 188, 75, 255), crest_b.h / 2);

    // Warm sun-yellow body with a shadow and a cream belly.
    const body_shadow = worldRect(play, x, yb + 2.4, 37.0, 25.6);
    try ui.renderer.pushRoundedRect(body_shadow, color.rgba(244, 171, 49, 255), body_shadow.h / 2);
    const body = worldRect(play, x + 0.4, yb + 0.9, 35.8, 23.2);
    try ui.renderer.pushRoundedRect(body, color.rgba(255, 221, 95, 255), body.h / 2);
    const belly = worldRect(play, x + 9.0, yb + 16.3, 19.0, 5.6);
    try ui.renderer.pushRoundedRect(belly, color.rgba(255, 243, 181, 180), belly.h / 2);
    const forehead = worldRect(play, x + 19.0, yb + 3.5, 11.0, 3.4);
    try ui.renderer.pushRoundedRect(forehead, color.rgba(255, 242, 154, 175), forehead.h / 2);
    const cheek = worldRect(play, x + 17.0, yb + 14.5, 5.4, 5.1);
    try ui.renderer.pushRoundedRect(cheek, color.rgba(255, 123, 106, 120), cheek.h / 2);

    // Wing pose follows the vertical speed, with a gentle idle flutter.
    const wing_pose = std.math.clamp(state.bird_vy / 8.0, -1.0, 1.0);
    const flutter = if (state.running and !state.dead) std.math.sin(time_s * 12.0) * 1.3 else std.math.sin(time_s * 3.4) * 1.1;
    const wing_dy = wing_pose * 2.4 + flutter;
    const wing = worldRect(play, x + 6.4, yb + 11.7 + wing_dy, 16.8, 10.3);
    try ui.renderer.pushRoundedRect(wing, color.rgba(255, 154, 62, 255), wing.h / 2);
    const wing_shine = worldRect(play, x + 8.8, yb + 12.8 + wing_dy, 9.6, 3.0);
    try ui.renderer.pushRoundedRect(wing_shine, color.rgba(255, 211, 132, 185), wing_shine.h / 2);

    // Expressive eye.
    const eye = worldRect(play, x + 21.8, yb + 5.2, 11.0, 11.0);
    try ui.renderer.pushRoundedRect(eye, color.rgba(255, 253, 244, 255), eye.h / 2);
    const pupil = worldRect(play, x + 27.4, yb + 8.0, 5.2, 5.5);
    try ui.renderer.pushRoundedRect(pupil, color.rgba(21, 29, 67, 255), pupil.h / 2);
    const glint = worldRect(play, x + 29.0, yb + 8.8, 1.9, 1.9);
    try ui.renderer.pushRoundedRect(glint, color.rgba(255, 255, 255, 245), glint.h / 2);

    // Two-part tangerine beak.
    const lower_beak = worldRect(play, x + 31.0, yb + 16.7, 10.2, 4.8);
    try ui.renderer.pushRoundedRect(lower_beak, color.rgba(229, 101, 53, 255), lower_beak.h / 2);
    const upper_beak = worldRect(play, x + 30.0, yb + 11.5, 14.2, 7.2);
    try ui.renderer.pushRoundedRect(upper_beak, color.rgba(255, 140, 59, 255), upper_beak.h / 2);
    const beak_highlight = worldRect(play, x + 32.2, yb + 12.7, 7.2, 2.0);
    try ui.renderer.pushRoundedRect(beak_highlight, color.rgba(255, 190, 107, 195), beak_highlight.h / 2);
}

fn drawAim(ui: *ui_runtime.UI, state: *dino_state.DinoState, play: commands.Rect) !void {
    if (!state.running or state.dead) return;
    if (state.aim_y) |aim| {
        const bird = state.birdRect();
        const glow = worldRect(play, bird.x - 11, aim - 5.5, 54, 11);
        try ui.renderer.pushRoundedRect(glow, color.rgba(255, 117, 183, 42), glow.h / 2);
        const marker = worldRect(play, bird.x - 8, aim - 3, 48, 6);
        try ui.renderer.pushRoundedRect(marker, color.rgba(255, 117, 183, 225), marker.h / 2);
        const shine = worldRect(play, bird.x - 5, aim - 1.8, 17, 1.8);
        try ui.renderer.pushRoundedRect(shine, color.rgba(255, 224, 239, 190), shine.h / 2);
    }
}

fn drawPill(ui: *ui_runtime.UI, rect: commands.Rect, fill: u32, border: u32) !void {
    const radius = rect.h / 2;
    try ui.renderer.pushRoundedRect(rect, fill, radius);
    try ui.renderer.pushStrokeRoundedRect(rect, border, radius, 1.25);
}

fn drawHud(ui: *ui_runtime.UI, state: *dino_state.DinoState, play: commands.Rect) !void {
    const compact = play.w < 520.0;
    const fill = color.rgba(16, 27, 63, 170);
    const border = color.rgba(255, 255, 255, 32);
    const cream = color.rgba(244, 247, 255, 240);
    const soft = color.rgba(191, 209, 250, 220);
    const gold = color.rgba(255, 228, 122, 255);

    var best_buf: [32]u8 = undefined;
    var score_buf: [24]u8 = undefined;
    const best_int: u32 = @intFromFloat(@max(0, state.hi));
    const score_int: u32 = @intFromFloat(@max(0, state.score));
    const best_text = try std.fmt.bufPrint(&best_buf, "BEST {d:0>5}", .{best_int});
    const score_text = try std.fmt.bufPrint(&score_buf, "{d:0>5}", .{score_int});

    const inset: f32 = if (compact) 12.0 else 20.0;
    const top: f32 = if (compact) 12.0 else 18.0;

    if (compact) {
        const best = commands.Rect.init(play.x + inset, play.y + top, 134, 34);
        try drawPill(ui, best, fill, border);
        const dot = commands.Rect.init(best.x + 12, best.y + (best.h - 8.0) / 2, 8.0, 8.0);
        try ui.renderer.pushRoundedRect(dot, color.rgba(255, 220, 106, 255), dot.h / 2);
        try ui.renderer.pushTextStyled(commands.Vec2.init(best.x + 26, best.y + 9.1), best_text, cream, 11.5, 800, 0);

        const score = commands.Rect.init(play.right() - inset - 112, play.y + top, 112, 44);
        try drawPill(ui, score, fill, border);
        try ui.renderer.pushTextStyled(commands.Vec2.init(score.right() - 14, score.y + 8.6), score_text, gold, 24, 800, 2);

        const chip = commands.Rect.init(play.x + (play.w - 120) / 2, play.y + top + 50, 120, 28);
        try drawPill(ui, chip, color.rgba(16, 27, 63, 150), border);
        const mode_dot = commands.Rect.init(chip.x + 13, chip.y + 10, 8, 8);
        const dot_color = if (state.autopilot) color.rgba(106, 242, 193, 255) else color.rgba(255, 142, 123, 255);
        try ui.renderer.pushRoundedRect(mode_dot, dot_color, mode_dot.h / 2);
        try ui.renderer.pushTextStyled(
            commands.Vec2.init(chip.x + 27, chip.y + 7.7),
            if (state.autopilot) "AUTOPILOT" else "MANUAL",
            cream,
            10.5,
            800,
            0,
        );
    } else {
        const best = commands.Rect.init(play.x + inset, play.y + top, 158, 40);
        try drawPill(ui, best, fill, border);
        const dot = commands.Rect.init(best.x + 15, best.y + (best.h - 9.0) / 2, 9.0, 9.0);
        try ui.renderer.pushRoundedRect(dot, color.rgba(255, 220, 106, 255), dot.h / 2);
        try ui.renderer.pushTextStyled(commands.Vec2.init(best.x + 33, best.y + 12.5), best_text, cream, 13, 800, 0);

        const score = commands.Rect.init(play.right() - inset - 154, play.y + top - 2, 154, 54);
        try drawPill(ui, score, fill, border);
        try ui.renderer.pushTextStyled(commands.Vec2.init(score.x + 17, score.y + 21.2), "SCORE", soft, 10.5, 800, 0);
        try ui.renderer.pushTextStyled(commands.Vec2.init(score.right() - 17, score.y + 9.8), score_text, gold, 30, 800, 2);

        const chip = commands.Rect.init(play.x + (play.w - 132) / 2, play.y + top + 1, 132, 30);
        try drawPill(ui, chip, color.rgba(16, 27, 63, 148), border);
        const mode_dot = commands.Rect.init(chip.x + 15, chip.y + 11, 8, 8);
        const dot_color = if (state.autopilot) color.rgba(106, 242, 193, 255) else color.rgba(255, 142, 123, 255);
        try ui.renderer.pushRoundedRect(mode_dot, dot_color, mode_dot.h / 2);
        try ui.renderer.pushTextStyled(
            commands.Vec2.init(chip.x + 29, chip.y + 8.2),
            if (state.autopilot) "AUTOPILOT ON" else "MANUAL FLIGHT",
            cream,
            10.5,
            800,
            0,
        );
    }
}

fn drawCard(ui: *ui_runtime.UI, state: *dino_state.DinoState, play: commands.Rect) !void {
    const idle = !state.running and !state.dead;
    const compact = play.w < 520.0;
    const card_w = @min(460.0, play.w - 32.0);
    const card_h: f32 = if (compact) 178.0 else 180.0;
    const nudge: f32 = if (compact) -2.0 else -5.0;
    const card = commands.Rect.init(
        play.x + (play.w - card_w) / 2,
        play.y + @max(14.0, (play.h - card_h) / 2 + nudge),
        card_w,
        card_h,
    );
    const radius: f32 = if (compact) 24.0 else 28.0;

    // Layered offsets read as a soft ambient shadow on the bright sky.
    const shadow_far = commands.Rect.init(card.x - 6, card.y + 5, card.w + 12, card.h + 8);
    try ui.renderer.pushRoundedRect(shadow_far, color.rgba(13, 26, 68, 30), radius + 6);
    const shadow_mid = commands.Rect.init(card.x - 3, card.y + 6, card.w + 6, card.h + 7);
    try ui.renderer.pushRoundedRect(shadow_mid, color.rgba(11, 23, 61, 48), radius + 3);
    const shadow_near = commands.Rect.init(card.x, card.y + 8, card.w, card.h);
    try ui.renderer.pushRoundedRect(shadow_near, color.rgba(8, 19, 52, 58), radius);

    try ui.renderer.pushRoundedRect(card, color.rgba(17, 27, 62, 235), radius);
    try ui.renderer.pushStrokeRoundedRect(card, color.rgba(255, 255, 255, 40), radius, 1.5);

    // Mint accent spark above the eyebrow.
    const spark = commands.Rect.init(card.x + (card.w - 34.0) / 2, card.y + 17.0, 34.0, 4.0);
    try ui.renderer.pushRoundedRect(spark, color.rgba(124, 240, 211, 225), spark.h / 2);

    const center_x = card.x + card.w / 2;
    const top_y = card.y + @as(f32, if (compact) 17.0 else 18.0);
    const mint = color.rgba(135, 244, 217, 235);
    const gold = color.rgba(255, 228, 129, 255);
    const white = color.rgba(244, 247, 255, 248);
    const muted = color.rgba(183, 199, 236, 235);

    if (idle) {
        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 14), "AGENTIC DINO", mint, if (compact) 10.5 else 11.5, 800, 1);
        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 32), "Ready to fly?", gold, if (compact) 34 else 38, 800, 1);
        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 86), "Press Space or tap the field to fly.", white, if (compact) 14.5 else 16.5, 600, 1);
        const hint = if (state.autopilot) "Autopilot is on — sit back and enjoy." else "Manual mode — Space or tap the field to flap.";
        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 116), hint, muted, if (compact) 11.5 else 12.5, 600, 1);
    } else {
        var subtitle_buf: [72]u8 = undefined;
        const score_int: u32 = @intFromFloat(@max(0, state.score));
        const best_int: u32 = @intFromFloat(@max(0, state.hi));
        const subtitle = try std.fmt.bufPrint(&subtitle_buf, "Score {d:0>5}   ·   Best {d:0>5}", .{ score_int, best_int });
        const hint = if (state.autopilot) "Autopilot is retrying — hang tight." else "Press R or tap the field to try again.";

        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 14), "FLIGHT REPORT", mint, if (compact) 10.5 else 11.5, 800, 1);
        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 32), "Nice try!", gold, if (compact) 34 else 38, 800, 1);
        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 86), subtitle, white, if (compact) 15.5 else 17.5, 650, 1);
        try ui.renderer.pushTextStyled(commands.Vec2.init(center_x, top_y + 116), hint, muted, if (compact) 11.5 else 12.5, 600, 1);
    }
}

fn drawPlayfield(ui: *ui_runtime.UI, state: *dino_state.DinoState, play: commands.Rect, time_s: f32) !void {
    try ui.renderer.pushClip(play);

    try drawSky(ui, play, state.night, time_s);
    try drawClouds(ui, play, state.night, time_s);
    try drawHills(ui, play, state.night);
    try drawGround(ui, play, state.night, time_s);
    try drawPipes(ui, state, play);
    try drawAim(ui, state, play);
    try drawDino(ui, state, play, time_s);

    if (state.running and !state.dead) {
        try drawHud(ui, state, play);
    } else {
        try drawCard(ui, state, play);
    }

    try ui.renderer.popClip();
}

test "playfield cards only name controls the field handles" {
    const gfx = @import("../gfx/renderer.zig");
    const input_mod = @import("../platform/input.zig");
    const play = commands.Rect.init(18, 90, 320, 480);

    var renderer = gfx.Renderer.init();
    var input = input_mod.InputState.init();
    input.setViewport(play);
    var ui = ui_runtime.UI.init(&renderer, &input);
    var state = dino_state.DinoState{};
    state.init();

    const Driver = struct {
        fn frame(
            renderer_ptr: *gfx.Renderer,
            ui_ptr: *ui_runtime.UI,
            input_ptr: *input_mod.InputState,
            state_ptr: *dino_state.DinoState,
            playfield: commands.Rect,
        ) !void {
            renderer_ptr.beginFrame(playfield, 0);
            ui_ptr.beginFrame(playfield, false);
            try draw(ui_ptr, state_ptr, playfield, 0);
            ui_ptr.endFrame();
            input_ptr.endFrame();
        }

        fn renderedText(renderer_ptr: *const gfx.Renderer, expected: []const u8) bool {
            for (renderer_ptr.frame.commandSlice()) |command| {
                if (command.tag != @intFromEnum(commands.CommandTag.text)) continue;
                const start: usize = command.data0;
                const len: usize = command.flags;
                if (std.mem.eql(u8, renderer_ptr.frame.text_buf[start .. start + len], expected)) return true;
            }
            return false;
        }

        fn expectText(renderer_ptr: *const gfx.Renderer, expected: []const u8, visible: bool) !void {
            try std.testing.expectEqual(visible, renderedText(renderer_ptr, expected));
        }
    };

    // Both key and pointer claims are checked against the real draw/input loop.
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try Driver.expectText(&renderer, "Autopilot is on — sit back and enjoy.", true);
    try Driver.expectText(&renderer, "Autopilot is retrying — hang tight.", false);
    input.keyEvent(key_space, true);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    input.keyEvent(key_space, false);
    try std.testing.expectEqual(true, state.running and !state.dead);

    state.resetRun();
    state.running = false;
    state.autopilot = false;
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try Driver.expectText(&renderer, "Press Space or tap the field to fly.", true);
    try Driver.expectText(&renderer, "Manual mode — Space or tap the field to flap.", true);

    const sky = commands.Vec2.init(play.x + play.w * 0.7, play.y + play.h * 0.3);
    input.pointerMove(sky.x, sky.y);
    input.pointerButton(0, true);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try std.testing.expectEqual(false, state.running); // press alone does not launch
    input.pointerButton(0, false);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try std.testing.expectEqual(true, state.running and !state.dead);
    // The first tap only launches; it does not also add a flap.
    try std.testing.expectEqual(@as(f32, 0), state.bird_vy);

    input.keyEvent(key_space, true);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    input.keyEvent(key_space, false);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try std.testing.expectEqual(true, state.running and !state.dead);
    try std.testing.expectEqual(true, state.bird_vy < 0); // negative velocity climbs
    try std.testing.expectEqual(true, state.flap_cooldown > 0);

    // While flying, releasing over the sky aims and flaps instead of restarting.
    state.aim_ttl = 0;
    state.aim_y = null;
    state.flap_cooldown = 0;
    input.pointerMove(sky.x, sky.y);
    input.pointerButton(0, true);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    input.pointerButton(0, false);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try std.testing.expectEqual(true, state.aim_y != null);
    try std.testing.expectEqual(true, state.flap_cooldown > 0);

    state.running = false;
    state.dead = true;
    state.score = 3;
    state.retry_timer = 0;
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try Driver.expectText(&renderer, "Press R or tap the field to try again.", true);
    try Driver.expectText(&renderer, "Autopilot is retrying — hang tight.", false);
    try Driver.expectText(&renderer, "Press Space or tap the field to fly.", false);

    // R revives a failed manual run; a pointer press and release does too.
    input.keyEvent(key_r, true);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    input.keyEvent(key_r, false);
    try std.testing.expectEqual(true, state.running and !state.dead and state.score == 0);

    state.running = false;
    state.dead = true;
    state.retry_timer = 0;
    input.pointerMove(sky.x, sky.y);
    input.pointerButton(0, true);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    input.pointerButton(0, false);
    try Driver.frame(&renderer, &ui, &input, &state, play);
    try std.testing.expectEqual(true, state.running and !state.dead and state.score == 0);
}
