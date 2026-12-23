// Presentation state and small UI helpers (immediate mode).

Globals :: struct
{
    cam: rl.Camera3D;
    cam_target: Vector3;        // orbit point on the ground
    cam_yaw, cam_pitch: float;  // radians; yaw 0 = looking north
    cam_dist: float;
    sw, sh: float;              // screen size
    mouse: Vector2;
    clicked: bool;              // left click not yet consumed by UI
    over_ui: bool;              // mouse is over a panel this frame
    seed: u64;
    endless: bool;
    paused: bool;
    speed := 1;                 // sim ticks per frame
    sail_frames: int;
    tool := -1;                 // building kind being placed, TOOL_CHOP, or -1 none
    chop_on: bool;              // chop tool drag sets marks to this value
    selected := -1;             // selected building index
    sel_tile := -1;             // clicked resource tile (tooltip)
    sel_deck := -1;             // selected ship deck slot (row * DECK_WIDTH + col)
    deck_hover := -1;           // deck slot under the mouse this frame
    last_island: int;           // to reset camera on new island
    show_storm: bool;
    show_wind := true;          // F2: wind flow trails + red damage regions
    build_cat: Cat = .RESOURCES; // build bar category (keys 1-4)
    storm_dark: float;          // 0..1, eased toward 1 while a storm is on (scene darkening)
    dt: float;                  // real seconds since last frame (from GetTime; GetFrameTime can report 0)
    last_time: float64;
    show_paths: bool;
    dude_tex: rl.Texture2D;     // worker billboard sprite
    cutout: rl.Shader;          // discards transparent texels so sprites don't write depth there
    dude_seed: int;             // gives each crowd sprite its own personality
    toast_msg: string;          // short status message (string literals only)
    toast_t: float;             // seconds left to show it
}
g: Globals;

toast :: (s: string) { g.toast_msg = s; g.toast_t = 2.5; }

draw_toast :: ()
{
    if g.toast_t <= 0 return;
    g.toast_t -= g.dt;
    w := cast(float) rl.MeasureText(temp_c_string(g.toast_msg), 24);
    panel(rect(g.sw / 2 - w / 2 - 12, TOP_BAR_H + 44, w + 24, 36));
    text(g.sw / 2 - w / 2, TOP_BAR_H + 50, g.toast_msg, 24, rl.YELLOW);
}

ctrl_down :: () -> bool { return rl.IsKeyDown(.KEY_LEFT_CONTROL) || rl.IsKeyDown(.KEY_RIGHT_CONTROL); }

CUTOUT_FS :: #string GLSL
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
out vec4 finalColor;
void main()
{
    vec4 c = texture(texture0, fragTexCoord) * colDiffuse * fragColor;
    if (c.a < 0.5) discard;
    finalColor = c;
}
GLSL

TOOL_CHOP :: 100;
TOP_BAR_H :: 30.0;
BUILD_BAR_H :: 56.0;
PANEL_W :: 340.0;

COL_PANEL  :: rl.Color.{30, 34, 40, 235};
COL_BUTTON :: rl.Color.{60, 68, 80, 255};
COL_HOVER  :: rl.Color.{85, 96, 112, 255};
COL_ACTIVE :: rl.Color.{50, 120, 90, 255};
COL_DIM    :: rl.Color.{140, 140, 140, 255};

RES_COLORS :: rl.Color.[
    .{150, 100, 50, 255}, .{150, 150, 150, 255}, .{230, 200, 60, 255},
    .{210, 170, 110, 255}, .{90, 140, 200, 255}, .{200, 90, 200, 255},
];

text :: (x: float, y: float, s: string, size := 20, color := rl.RAYWHITE)
{
    rl.DrawText(temp_c_string(s), xx x, xx y, xx size, color);
}

f1 :: (x: float) -> string { return tprint("%", formatFloat(x, trailing_width=1, zero_removal=.NO)); }

rect :: (x: float, y: float, w: float, h: float) -> rl.Rectangle { return .{x, y, w, h}; }

// Panel background; marks the mouse as over UI.
panel :: (r: rl.Rectangle)
{
    rl.DrawRectangleRec(r, COL_PANEL);
    if rl.CheckCollisionPointRec(g.mouse, r) g.over_ui = true;
}

button :: (r: rl.Rectangle, label: string, enabled := true, active := false, size := 18) -> bool
{
    hover := rl.CheckCollisionPointRec(g.mouse, r);
    col := ifx active then COL_ACTIVE else ifx hover && enabled then COL_HOVER else COL_BUTTON;
    rl.DrawRectangleRec(r, col);
    rl.DrawRectangleLinesEx(r, 1, rl.DARKGRAY);
    text(r.x + 6, r.y + (r.height - size) / 2, label, size, ifx enabled then rl.RAYWHITE else COL_DIM);
    if rl.CheckCollisionPointRec(g.mouse, r) g.over_ui = true;
    if hover && enabled && g.clicked
    {
        g.clicked = false;
        return true;
    }
    return false;
}

stock_text :: (s: Stock) -> string
{
    out := "";
    for s if it > 0 out = tprint("% % %", out, it, RES_NAMES[it_index]);
    return ifx out.count then out else " -";
}

new_seed :: () -> u64
{
    return cast(u64)(current_time_monotonic().low % 1000000);
}
