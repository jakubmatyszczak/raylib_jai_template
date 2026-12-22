// Island screen: 3D map rendering (boxes + basic shapes), orbit camera, build bar, info panel, debug tools.
// World space: tile (x, y) covers [x, x+1] x [y, y+1] on the XZ plane, ground top at Y = 0, north = -Z.

TILE_COLORS :: rl.Color.[
    .{40, 80, 150, 255},   // water
    .{110, 150, 80, 255},  // ground
    .{70, 105, 55, 255},   // forest floor
    .{125, 125, 130, 255}, // stone
    .{140, 110, 60, 255},  // fertile
    .{100, 145, 75, 255},  // bush
];

BLD_COLORS :: rl.Color.[
    .{120, 80, 40, 255},   // dock
    .{170, 130, 80, 255},  // storehouse
    .{215, 195, 160, 255}, // house
    .{165, 150, 125, 255}, // road
    .{130, 90, 50, 255},   // woodcutter
    .{120, 120, 128, 255}, // quarry
    .{150, 120, 80, 255},  // forager
    .{110, 80, 45, 255},   // farm (soil)
    .{180, 120, 60, 255},  // sawmill
    .{70, 110, 170, 255},  // workshop
    .{170, 70, 170, 255},  // shipwright
    .{205, 195, 165, 255}, // windbreak
    .{200, 175, 120, 255}, // camp (tent canvas)
];

TIER_COLORS :: rl.Color.[.{0, 0, 0, 0}, .{240, 220, 60, 90}, .{240, 130, 40, 120}, .{220, 30, 30, 150}];

COL_WOOD  :: rl.Color.{140, 100, 60, 255};
COL_ROOF  :: rl.Color.{150, 70, 55, 255};
COL_STONE :: rl.Color.{135, 135, 140, 255};
COL_SEA   :: rl.Color.{45, 95, 160, 255};
COL_SKY   :: rl.Color.{150, 190, 220, 255};
COL_FOG   :: rl.Color.{32, 36, 46, 255};
COL_SKY_STORM :: rl.Color.{70, 80, 100, 255};

island_screen :: ()
{
    if g.last_island != run.islands
    {
        g.last_island = run.islands;
        g.selected = -1;
        g.sel_tile = -1;
        g.sel_deck = -1;
        g.tool = -1;
        g.cam_target = .{MAP_SIZE / 2.0, 0, MAP_SIZE - 6.0};
        g.cam_yaw, g.cam_pitch, g.cam_dist = 0, 0.9, 24;
    }
    if g.selected >= 0 && !isl.buildings[g.selected].alive g.selected = -1;

    camera_input();
    debug_input();
    g.deck_hover = deck_slot_at_mouse();

    rl.ClearBackground(ifx isl.storm_on then COL_SKY_STORM else COL_SKY);
    rl.BeginMode3D(g.cam);
    draw_world();
    rl.EndMode3D();

    draw_tile_tip();
    draw_deck_tip();
    draw_top_bar();
    draw_build_bar();
    if g.selected >= 0 draw_info_panel(*isl.buildings[g.selected]);
    if isl.forced
    {
        msg := tprint("STORM REACHED THE DOCK - auto departure in % h", cast(int) max(0.0, isl.grace));
        if boat_wrecked() msg = tprint("% - BOAT WRECKED: repair it or the crew is stranded", msg);
        text(g.sw / 2 - 260, TOP_BAR_H + 10, msg, 24, rl.RED);
    }
    help := "WASD/RMB pan, Q/E or MMB rotate, wheel zoom, Space pause, Tab speed, Esc cancel | F1 storm F2 shelter F3 paths F4 +res F5 +1 day F6 fog";
    panel(rect(0, g.sh - BUILD_BAR_H - 24, cast(float) rl.MeasureText(temp_c_string(help), 16) + 20, 24));
    text(10, g.sh - BUILD_BAR_H - 20, help, 16, COL_DIM);

    world_click();
}

// ---------- Camera ----------

camera_input :: ()
{
    fwd   := Vector3.{-sin(g.cam_yaw), 0, -cos(g.cam_yaw)};
    right := Vector3.{cos(g.cam_yaw), 0, -sin(g.cam_yaw)};
    t := g.cam_target;
    pan := ifx ctrl_down() then 0.0 else 0.012 * g.cam_dist;  // Ctrl+key are hotkeys, not panning
    if rl.IsKeyDown(.KEY_W) || rl.IsKeyDown(.KEY_UP)    t = t + fwd * pan;
    if rl.IsKeyDown(.KEY_S) || rl.IsKeyDown(.KEY_DOWN)  t = t - fwd * pan;
    if rl.IsKeyDown(.KEY_A) || rl.IsKeyDown(.KEY_LEFT)  t = t - right * pan;
    if rl.IsKeyDown(.KEY_D) || rl.IsKeyDown(.KEY_RIGHT) t = t + right * pan;
    if rl.IsKeyDown(.KEY_Q) g.cam_yaw -= 0.03;
    if rl.IsKeyDown(.KEY_E) g.cam_yaw += 0.03;

    d := rl.GetMouseDelta();
    if rl.IsMouseButtonDown(.RIGHT)
    {
        k := g.cam_dist * 0.83 / g.sh;  // world units per pixel at the target
        t = t - right * (d.x * k) + fwd * (d.y * k / sin(g.cam_pitch));
    }
    if rl.IsMouseButtonDown(.MIDDLE)
    {
        g.cam_yaw -= d.x * 0.008;
        g.cam_pitch = clamp(g.cam_pitch + d.y * 0.006, 0.35, 1.45);
    }
    wheel := rl.GetMouseWheelMove();
    if wheel != 0 g.cam_dist = clamp(g.cam_dist * (1 - wheel * 0.1), 6.0, 90.0);

    t.x = clamp(t.x, 0.0, cast(float) MAP_SIZE);
    t.z = clamp(t.z, 0.0, cast(float)(MAP_SIZE + 2 + deck_length()));  // reach the whole boat
    g.cam_target = t;

    cp := cos(g.cam_pitch);
    g.cam.position = .{t.x + sin(g.cam_yaw) * cp * g.cam_dist, sin(g.cam_pitch) * g.cam_dist, t.z + cos(g.cam_yaw) * cp * g.cam_dist};
    g.cam.target = t;
    g.cam.up = .{0, 1, 0};
    g.cam.fovy = 45;
    g.cam.projection = xx rl.CameraProjection.PERSPECTIVE;

    if rl.IsKeyPressed(.KEY_ESCAPE) { g.tool = -1; g.selected = -1; g.sel_tile = -1; g.sel_deck = -1; }
}

debug_input :: ()
{
    if rl.IsKeyPressed(.KEY_F1) g.show_storm = !g.show_storm;
    if rl.IsKeyPressed(.KEY_F2) g.show_shelter = !g.show_shelter;
    if rl.IsKeyPressed(.KEY_F3) g.show_paths = !g.show_paths;
    if rl.IsKeyPressed(.KEY_F4) for * isl.buildings[0].stock it.* += 50;  // building 0 is the dock
    if rl.IsKeyPressed(.KEY_F5) for 1..TICKS_PER_HOUR * HOURS_PER_DAY if run.phase == .ISLAND run_tick();
    if rl.IsKeyPressed(.KEY_F6) debug_no_fog = !debug_no_fog;
}

// Marches the mouse ray down through the scene; first tile whose content it enters wins (so trees are picked by their canopy).
mouse_tile :: () -> int, int
{
    ray := rl.GetMouseRay(g.mouse, g.cam);
    dir := ray.direction;
    if dir.y > -0.01 return -1, -1;
    PICK_TOP :: 1.6;
    p := ray.position + dir * ((PICK_TOP - ray.position.y) / dir.y);
    step := dir * (0.05 / length(dir));
    while p.y > 0
    {
        x, y := cast(int) floor(p.x), cast(int) floor(p.z);
        if in_map(x, y) && p.y <= tile_top(ti(x, y)) return x, y;
        p = p + step;
    }
    return cast(int) floor(p.x), cast(int) floor(p.z);
}

// ---------- Ship deck ----------
// The boat lies alongside the pier, east of the dock; deck rows run out to sea (+Z), columns across (+X).

DECK_Y :: 0.07;  // deck surface height

// World x, z of the deck corner (row 0, col 0).
deck_origin :: () -> float, float
{
    d := *isl.buildings[0];  // building 0 is the dock
    return cast(float) d.x + 1.2, cast(float) d.y + 1.3;
}

deck_slot_at_mouse :: () -> int
{
    ray := rl.GetMouseRay(g.mouse, g.cam);
    if ray.direction.y > -0.01 return -1;
    p := ray.position + ray.direction * ((DECK_Y - ray.position.y) / ray.direction.y);
    x0, z0 := deck_origin();
    c := cast(int) floor((p.x - x0) / DECK_TILE);
    r := cast(int) floor((p.z - z0) / DECK_TILE);
    if c < 0 || c >= DECK_WIDTH || r < 0 || r >= deck_length() return -1;
    return r * DECK_WIDTH + c;
}

// World center of a deck slot.
deck_slot_pos :: (s: int) -> float, float
{
    x0, z0 := deck_origin();
    return x0 + (cast(float)(s % DECK_WIDTH) + 0.5) * DECK_TILE, z0 + (cast(float)(s / DECK_WIDTH) + 0.5) * DECK_TILE;
}

draw_ship :: ()
{
    HULL :: rl.Color.{105, 70, 40, 255};
    PLANK :: rl.Color.{175, 135, 90, 255};
    x0, z0 := deck_origin();
    W, L := DECK_WIDTH * DECK_TILE, cast(float) deck_length() * DECK_TILE;
    hx := x0 + W / 2;
    wrecked := boat_wrecked();
    sink := ifx wrecked then -0.2 else 0.0;  // wreck sits low in the water, mast gone

    // Hull (top flush with the deck boards), tapering bow at the seaward end, low rails along the sides
    box(hx, -0.4 + sink, z0 + L / 2, W + 0.3, 0.45, L + 0.3, HULL);
    box(hx, -0.4 + sink, z0 + L + 0.5, W * 0.65, 0.45, 0.7, HULL);
    box(hx, -0.4 + sink, z0 + L + 1.0, W * 0.3, 0.45, 0.4, HULL);
    box(x0 - 0.1, 0.05 + sink, z0 + L / 2, 0.1, 0.12, L + 0.3, shade(HULL, 0.8));
    box(x0 + W + 0.1, 0.05 + sink, z0 + L / 2, 0.1, 0.12, L + 0.3, shade(HULL, 0.8));

    if boat_hp() < BOAT_HP  // health bar over the boat, like buildings
    {
        f := boat_hp() / BOAT_HP;
        box(hx, 1.4, z0 + L / 2, 1.6, 0.08, 0.08, .{90, 20, 20, 255});
        if f > 0 box(hx - 0.8 + 0.8 * f, 1.4, z0 + L / 2, 1.6 * f, 0.09, 0.09, .{80, 220, 80, 255});
    }
    if wrecked return;

    // Deck slots: plank tiles with hull showing through the gaps as grid lines
    for s: 0..deck_length() * DECK_WIDTH - 1
    {
        sx, sz := deck_slot_pos(s);
        col := shade(PLANK, ifx (s / DECK_WIDTH + s % DECK_WIDTH) % 2 then 0.9 else 1.0);
        if s == g.deck_hover col = shade(col, 1.2);
        box(sx, 0.05, sz, DECK_TILE * 0.94, DECK_Y - 0.05, DECK_TILE * 0.94, col);
    }
    if g.sel_deck >= 0
    {
        sx, sz := deck_slot_pos(g.sel_deck);
        rl.DrawCubeWires(.{sx, DECK_Y + 0.05, sz}, DECK_TILE, 0.1, DECK_TILE, rl.YELLOW);
    }

    // Mast and sail on the bow (sail grows with the Sails upgrade)
    mz := z0 + L + 0.45;
    box(hx, 0.05, mz, 0.08, 2.2, 0.08, .{90, 60, 35, 255});
    sw := (0.8 + 0.15 * run.upgrade_level[4]) * W / 2;
    box(hx, 0.7, mz, sw, 1.3, 0.04, .{238, 232, 215, 255});
}

draw_deck_tip :: ()
{
    s := g.sel_deck;
    if s < 0 return;
    if s >= deck_length() * DECK_WIDTH { g.sel_deck = -1; return; }
    sx, sz := deck_slot_pos(s);
    p := rl.GetWorldToScreen(.{sx + DECK_TILE / 2, DECK_Y, sz - DECK_TILE / 2}, g.cam);
    r := rect(p.x + 6, p.y, 230, 76);
    panel(r);
    text(r.x + 8, r.y + 6, tprint("Deck slot row % col %", s / DECK_WIDTH + 1, s % DECK_WIDTH + 1), 18, rl.YELLOW);
    text(r.x + 8, r.y + 28, "Empty", 18);
    text(r.x + 8, r.y + 50, tprint("Deck % x % (max % long)", deck_length(), DECK_WIDTH, DECK_MAX_LENGTH), 16, COL_DIM);
}

world_click :: ()
{
    if g.over_ui return;
    if g.deck_hover >= 0  // deck takes the click; no map tiles under the boat anyway
    {
        if g.clicked && g.tool < 0 { g.sel_deck = g.deck_hover; g.selected = -1; g.sel_tile = -1; }
        return;
    }
    x, y := mouse_tile();
    if !in_map(x, y) return;
    if g.tool == TOOL_CHOP
    {
        // Drag paints marks; first tile clicked decides mark or unmark
        if g.clicked g.chop_on = !isl.chop[ti(x, y)];
        if rl.IsMouseButtonDown(.LEFT) cmd_mark_chop(x, y, g.chop_on);
        return;
    }
    if g.tool >= 0
    {
        paint := g.tool == xx Bld.ROAD && rl.IsMouseButtonDown(.LEFT);
        if g.clicked || paint cmd_place(cast(Bld) g.tool, x, y);
        return;
    }
    if g.clicked
    {
        g.sel_deck = -1;
        g.selected = isl.bld[ti(x, y)];
        g.sel_tile = ifx g.selected < 0 && visible(ti(x, y)) then ti(x, y) else -1;
    }
}

// Small box next to a clicked resource tile: what it is and how much is left.
draw_tile_tip :: ()
{
    i := g.sel_tile;
    if i < 0 return;
    name, unit := "", "";
    if isl.tiles[i] ==
    {
        case .TREE;    name, unit = "Tree", "wood";
        case .STONE;   name, unit = "Stone deposit", "stone";
        case .BUSH;    name, unit = "Berry bush", "food";
        case .FERTILE; name = "Fertile soil (farms)";
        case; g.sel_tile = -1; return;  // depleted or not a resource
    }
    p := rl.GetWorldToScreen(.{cast(float)(i % MAP_SIZE) + 1, tile_top(i), cast(float)(i / MAP_SIZE)}, g.cam);
    r := rect(p.x + 6, p.y, 230, 76);
    panel(r);
    text(r.x + 8, r.y + 6, name, 18, rl.YELLOW);
    if unit.count > 0 text(r.x + 8, r.y + 28, tprint("% % left", isl.amount[i], unit), 18);
    if isl.tiles[i] == .TREE && isl.chop[i] text(r.x + 120, r.y + 28, "(marked)", 18, rl.ORANGE);
    text(r.x + 8, r.y + 50, tprint("Storm forecast: tier %", isl.tier[i]), 16, COL_DIM);
}

// ---------- 3D primitives ----------

hash :: (i: int) -> float
{
    h := cast(u64) i * 2654435761;
    h ^= h >> 15;
    h *= 73244475;
    h ^= h >> 13;
    return cast(float)(h % 1000) / 1000.0;
}

// Worker standing next to a tree and chopping it.
chopping_tree :: (w: *Worker) -> bool
{
    return w.job.kind == .OPERATE && w.job.stage == 1 && w.path_i >= w.path.count
        && bld_defs[isl.buildings[w.job.b].kind].gather == .TREE;
}

// Tile the crowd gathers on: the tree being chopped (the sim stands next to it), else the worker's tile.
crowd_tile :: (w: *Worker) -> int
{
    return ifx chopping_tree(w) then w.job.tile else w.tile;
}

CROWD_R :: 0.38;  // radius of one group's circle; k groups on a tile share a circle of CROWD_R * sqrt(k)

// Places a worker's crowd around c and gives each dude its own drift phases and responsiveness.
crowd_init :: (w: *Worker, c: Vector2)
{
    for * d: w.crowd
    {
        s := g.dude_seed;
        g.dude_seed += 8;
        d.ang   = hash(s) * TAU;
        d.rad   = hash(s + 1) * TAU;
        d.spin  = (hash(s + 2) - 0.5) * 0.8;
        d.resp  = 2.5 + 3.5 * hash(s + 3);
        d.phase = hash(s + 4) * TAU;
        d.tint  = cast(u8)(205 + 50 * hash(s + 5));
        d.pos   = c + Vector2.{cos(d.ang), sin(d.ang)} * (CROWD_R * sqrt(hash(s + 6)));
        d.vel   = .{};
    }
    w.crowd_center = c;
    w.crowd_init = true;
}

shade :: (c: rl.Color, k: float) -> rl.Color
{
    return .{cast(u8) min(255.0, c.r * k), cast(u8) min(255.0, c.g * k), cast(u8) min(255.0, c.b * k), c.a};
}

mix :: (a: rl.Color, b: rl.Color, t: float) -> rl.Color
{
    return .{cast(u8) lerp(cast(float) a.r, cast(float) b.r, t), cast(u8) lerp(cast(float) a.g, cast(float) b.g, t),
             cast(u8) lerp(cast(float) a.b, cast(float) b.b, t), 255};
}

vtx :: (p: Vector3) #expand { rl.rlVertex3f(p.x, p.y, p.z); }

// Quad centred at c spanning ±u, ±v; u×v is the facing direction (counter-clockwise front face).
quad :: (c: Vector3, u: Vector3, v: Vector3, col: rl.Color)
{
    rl.rlColor4ub(col.r, col.g, col.b, col.a);
    vtx(c - u - v); vtx(c + u - v); vtx(c + u + v); vtx(c - u + v);
}

// Box standing on (x, y, z): w along X, h up, d along Z. Faces get fixed shading (sun from the south-east), no bottom face.
box :: (x: float, y: float, z: float, w: float, h: float, d: float, col: rl.Color)
{
    hw, hh, hd := w / 2, h / 2, d / 2;
    cy := y + hh;
    rl.rlCheckRenderBatchLimit(20);
    rl.rlBegin(rl.RL_QUADS);
    quad(.{x, y + h, z}, .{hw, 0, 0}, .{0, 0, -hd}, col);
    quad(.{x, cy, z + hd}, .{hw, 0, 0},  .{0, hh, 0}, shade(col, 0.85));
    quad(.{x, cy, z - hd}, .{-hw, 0, 0}, .{0, hh, 0}, shade(col, 0.55));
    quad(.{x + hw, cy, z}, .{0, 0, -hd}, .{0, hh, 0}, shade(col, 0.75));
    quad(.{x - hw, cy, z}, .{0, 0, hd},  .{0, hh, 0}, shade(col, 0.65));
    rl.rlEnd();
}

// Gable roof: eaves at y, ridge along X at y + h.
roof :: (x: float, y: float, z: float, w: float, h: float, d: float, col: rl.Color)
{
    hw, hd := w / 2, d / 2;
    rl.rlCheckRenderBatchLimit(16);
    rl.rlBegin(rl.RL_QUADS);
    quad(.{x, y + h / 2, z + hd / 2}, .{hw, 0, 0},  .{0, h / 2, -hd / 2}, shade(col, 0.9));
    quad(.{x, y + h / 2, z - hd / 2}, .{-hw, 0, 0}, .{0, h / 2, hd / 2},  shade(col, 0.6));
    c := shade(col, 0.75);
    rl.rlColor4ub(c.r, c.g, c.b, c.a);
    vtx(Vector3.{x + hw, y, z + hd}); vtx(Vector3.{x + hw, y, z - hd}); vtx(Vector3.{x + hw, y + h, z}); vtx(Vector3.{x + hw, y + h, z});
    vtx(Vector3.{x - hw, y, z - hd}); vtx(Vector3.{x - hw, y, z + hd}); vtx(Vector3.{x - hw, y + h, z}); vtx(Vector3.{x - hw, y + h, z});
    rl.rlEnd();
}

// Flat (possibly translucent) quad over a tile.
tile_quad :: (i: int, y: float, col: rl.Color)
{
    x, z := cast(float)(i % MAP_SIZE) + 0.5, cast(float)(i / MAP_SIZE) + 0.5;
    rl.rlCheckRenderBatchLimit(4);
    rl.rlBegin(rl.RL_QUADS);
    quad(.{x, y, z}, .{0.5, 0, 0}, .{0, 0, -0.5}, col);
    rl.rlEnd();
}

// Rectangle outline on the ground, in tile units.
ground_outline :: (x0: float, z0: float, x1: float, z1: float, col: rl.Color)
{
    T :: 0.06;
    box((x0 + x1) / 2, 0, z0, x1 - x0, 0.03, T, col);
    box((x0 + x1) / 2, 0, z1, x1 - x0, 0.03, T, col);
    box(x0, 0, (z0 + z1) / 2, T, 0.03, z1 - z0, col);
    box(x1, 0, (z0 + z1) / 2, T, 0.03, z1 - z0, col);
}

// Crates stacked 2x2 per layer, one per `per` units.
draw_pile :: (x: float, y: float, z: float, s: Stock, per: int, cap: int)
{
    n := 0;
    for amount, r: s
    {
        for 1..(amount + per - 1) / per
        {
            if n >= cap return;
            box(x + cast(float)(n % 2) * 0.15, y + cast(float)(n / 4) * 0.13, z + cast(float)((n / 2) % 2) * 0.15, 0.12, 0.12, 0.12, RES_COLORS[r]);
            n += 1;
        }
    }
}

tree_h :: (i: int) -> float { return 0.9 + 0.5 * hash(i); }
rock_h :: (i: int) -> float { return 0.2 + 0.5 * min(1.0, cast(float) isl.amount[i] / 20); }

// Height of whatever stands on the tile (used for picking and overlays).
tile_top :: (i: int) -> float
{
    if !visible(i) return 0;
    b := isl.bld[i];
    if b >= 0
    {
        k := isl.buildings[b].kind;
        return ifx k == .ROAD || k == .FARM then 0.05 else 0.8;
    }
    if isl.tiles[i] ==
    {
        case .TREE;  return tree_h(i);
        case .STONE; return rock_h(i);
        case .BUSH;  return 0.35;
    }
    return 0;
}

// ---------- World ----------

draw_world :: ()
{
    time := cast(float) rl.GetTime();
    rl.DrawPlane(.{MAP_SIZE / 2.0, -0.28, MAP_SIZE / 2.0}, .{MAP_SIZE * 8.0, MAP_SIZE * 8.0}, COL_SEA);

    // Axe hits: each chopping worker jolts its tree briefly every CHOP_HIT_HOURS of chop progress
    CHOP_HIT_HOURS :: 0.2;
    // in a random horizontal direction, picked per hit
    bump := NewArray(N, Vector2,, allocator = temp);
    for * w: isl.workers if chopping_tree(w)
    {
        p := w.job.timer / CHOP_HIT_HOURS;
        hit := floor(p);
        p -= hit;
        if p >= 0.15 continue;
        a := hash(w.job.tile * 131 + cast(int) hit) * TAU;
        bump[w.job.tile] = Vector2.{cos(a), sin(a)} * sin(p / 0.15 * PI);
    }

    // Terrain and resources
    for i: 0..N-1
    {
        t := isl.tiles[i];
        if t == .WATER continue;
        cx, cz := cast(float)(i % MAP_SIZE) + 0.5, cast(float)(i / MAP_SIZE) + 0.5;
        if !visible(i)
        {
            box(cx, -0.4, cz, 1, 0.42, 1, shade(COL_FOG, 0.9 + 0.2 * hash(i)));
            continue;
        }
        box(cx, -0.4, cz, 1, 0.4, 1, shade(TILE_COLORS[t], 0.93 + 0.1 * hash(i)));
        if t ==
        {
            case .TREE;
                h := tree_h(i);
                // Random offset from tile center, up to 20% of the tile in any direction
                oa, orad := hash(i + 7) * TAU, sqrt(hash(i + 13)) * 0.2;
                ox, oz := cos(oa) * orad, sin(oa) * orad;
                leaf := ifx isl.chop[i] then rl.Color.{185, 120, 45, 255} else shade(.{40, 110, 50, 255}, 0.8 + 0.35 * hash(i + 3));
                s := bump[i] * 0.07;  // canopy sways on a hit, top more than bottom
                box(cx + ox, 0, cz + oz, 0.16, h * 0.4, 0.16, .{95, 65, 40, 255});
                box(cx + ox + s.x, h * 0.35, cz + oz + s.y, 0.75, h * 0.45, 0.75, leaf);
                box(cx + ox + s.x * 1.6, h * 0.8, cz + oz + s.y * 1.6, 0.45, h * 0.2, 0.45, shade(leaf, 1.1));
            case .STONE;
                h := rock_h(i);
                box(cx - 0.08, 0, cz - 0.06, 0.62, h, 0.6, COL_STONE);
                box(cx + 0.2, 0, cz + 0.2, 0.4, h * 0.6, 0.4, shade(COL_STONE, 0.9));
            case .BUSH;
                box(cx, 0, cz, 0.5, 0.35, 0.5, .{55, 130, 55, 255});
                BERRY :: float.[-0.12, -0.1, 0.1, -0.05, 0, 0.12, -0.08, 0.1];
                for k: 0..min(isl.amount[i], 4)-1 box(cx + BERRY[k * 2], 0.35, cz + BERRY[k * 2 + 1], 0.09, 0.07, 0.09, .{210, 40, 50, 255});
        }
    }

    for * b, bi: isl.buildings if b.alive draw_building(b, bi);

    // Workers: each is a crowd of sprites flocking around the worker's position.
    // Tinted red when hungry, some carry goods on the head.
    rl.rlDrawRenderBatchActive();
    rl.BeginShaderMode(g.cutout);
    dt := min(rl.GetFrameTime(), 0.05);
    cr, sr := cos(g.cam_yaw), sin(g.cam_yaw);
    // Groups idle on the same tile share one big circle, each taking a pie slice of it
    on_tile := NewArray(N, s32,, allocator = temp);
    slice   := NewArray(isl.workers.count, s32,, allocator = temp);
    for * w, wi: isl.workers if w.path_i >= w.path.count
    {
        t := crowd_tile(w);
        slice[wi] = on_tile[t];
        on_tile[t] += 1;
    }
    for * w, wi: isl.workers
    {
        x, z := cast(float)(crowd_tile(w) % MAP_SIZE) + 0.5, cast(float)(crowd_tile(w) / MAP_SIZE) + 0.5;
        moving := w.path_i < w.path.count;
        if moving
        {
            n := w.path[w.path_i];
            x = lerp(x, cast(float)(n % MAP_SIZE) + 0.5, w.move);
            z = lerp(z, cast(float)(n / MAP_SIZE) + 0.5, w.move);
            if g.show_paths
            {
                prev := Vector3.{x, 0.1, z};
                for k: w.path_i..w.path.count-1
                {
                    p := Vector3.{cast(float)(w.path[k] % MAP_SIZE) + 0.5, 0.1, cast(float)(w.path[k] / MAP_SIZE) + 0.5};
                    rl.DrawLine3D(prev, p, rl.WHITE);
                    prev = p;
                }
            }
        }
        c := Vector2.{x, z};
        if !w.crowd_init || length(c - w.crowd_center) > 3 crowd_init(w, c);
        // Feed-forward so the crowd keeps up at any speed; a jump (stepping onto the tree) is walked over instead
        cv := ifx dt > 0 && length(c - w.crowd_center) < 0.5 then (c - w.crowd_center) * (1 / dt) else Vector2.{};
        w.crowd_center = c;

        k := ifx moving then 1 else on_tile[crowd_tile(w)];
        j := ifx moving then 0 else slice[wi];

        for * d, di: w.crowd
        {
            // Each dude drifts around its own slot inside the group's slice of the circle and steers toward it
            ua := 0.5 + 0.42 * sin(d.ang + time * d.spin);                        // across the slice
            ur := 0.12 + 0.88 * (0.5 + 0.5 * sin(d.rad + time * d.spin * 0.7));  // area fraction, center to rim
            a  := ifx k == 1 then d.ang + time * d.spin else (cast(float) j + ua) / k * TAU;
            r  := CROWD_R * sqrt(k * ur);                                          // circle area grows with group count
            want := cv + (c + Vector2.{cos(a), sin(a)} * r - d.pos) * 2.0;

            // Personal space, also against dudes of nearby groups
            for * o: isl.workers
            {
                if !o.crowd_init || length(o.crowd_center - c) > 2.5 continue;
                for * e: o.crowd
                {
                    if e == d continue;
                    off := d.pos - e.pos;
                    dist := length(off);
                    if dist > 0.0001 && dist < 0.14 want += off * ((0.14 - dist) / dist * 10);
                }
            }
            d.vel += (want - d.vel) * min(1.0, d.resp * dt);
            d.pos += d.vel * dt;

            // Facing: velocity projected on the camera's right vector, with a dead zone so idle dudes don't flicker
            side := d.vel.x * cr - d.vel.y * sr;
            if side < -0.08 d.face_left = true;
            if side >  0.08 d.face_left = false;

            DUDE_H :: 0.3;
            speed := length(d.vel);
            y := ifx speed > 0.15 then abs(sin(time * 14 + d.phase)) * 0.035 else 0.0;
            tw, th := cast(float) g.dude_tex.width, cast(float) g.dude_tex.height;
            src := rl.Rectangle.{0, 0, ifx d.face_left then -tw else tw, th};  // negative width flips horizontally
            tint := ifx w.hunger > 0 then rl.Color.{255, 110, 110, 255} else rl.Color.{d.tint, d.tint, d.tint, 255};
            rl.DrawBillboardRec(g.cam, g.dude_tex, src, .{d.pos.x, y + DUDE_H / 2, d.pos.y}, .{DUDE_H * tw / th, DUDE_H}, tint);
            if w.carry > 0 && di % 3 == 0 box(d.pos.x, y + DUDE_H, d.pos.y, 0.1, 0.08, 0.1, RES_COLORS[w.carry_res]);
        }
    }
    rl.EndShaderMode();

    // Selection
    if g.selected >= 0
    {
        b := *isl.buildings[g.selected];
        fx, fz := cast(float) b.x, cast(float) b.y;
        rl.DrawCubeWires(.{fx + 0.5, 0.5, fz + 0.5}, 1.02, 1.0, 1.02, rl.YELLOW);
        rad := cast(float) bld_defs[b.kind].radius;
        if rad > 0 ground_outline(fx - rad, fz - rad, fx + rad + 1, fz + rad + 1, rl.YELLOW);
    }
    if g.sel_tile >= 0
    {
        h := tile_top(g.sel_tile) + 0.05;
        rl.DrawCubeWires(.{cast(float)(g.sel_tile % MAP_SIZE) + 0.5, h / 2, cast(float)(g.sel_tile / MAP_SIZE) + 0.5}, 1, h, 1, rl.YELLOW);
    }

    // Translucent pass: overlays, placement ghost, storm wave. Depth-tested but not written.
    rl.rlDrawRenderBatchActive();
    rl.rlDisableDepthMask();
    for i: 0..N-1
    {
        if isl.tiles[i] == .WATER || !visible(i) continue;
        tier := -1;
        if in_wave(i / MAP_SIZE) || g.show_storm tier = isl.tier[i];
        if tier > 0 tile_quad(i, tile_top(i) + 0.03, TIER_COLORS[tier]);
        if g.show_shelter && isl.shelter[i] > 0 tile_quad(i, tile_top(i) + 0.04, .{40, 120, 255, cast(u8)(isl.shelter[i] * 180)});
    }

    if g.tool >= 0 && !g.over_ui
    {
        x, y := mouse_tile();
        if in_map(x, y)
        {
            ok := ifx g.tool == TOOL_CHOP then isl.tiles[ti(x, y)] == .TREE && visible(ti(x, y)) else can_place(cast(Bld) g.tool, x, y);
            box(cast(float) x + 0.5, 0, cast(float) y + 0.5, 0.96, max(0.6, tile_top(ti(x, y)) + 0.05), 0.96,
                ifx ok then rl.Color.{0, 255, 0, 90} else rl.Color.{255, 0, 0, 90});
        }
    }

    if isl.storm_on
    {
        WAVE_H :: 3.0;
        front := storm_front();
        z0 := clamp(front - STORM_WAVE_ROWS / 2.0, 0.0, cast(float) MAP_SIZE);
        z1 := clamp(front + STORM_WAVE_ROWS / 2.0, 0.0, cast(float) MAP_SIZE);
        if z1 > z0
        {
            box(MAP_SIZE / 2.0, 0, (z0 + z1) / 2, MAP_SIZE, WAVE_H, z1 - z0, .{40, 50, 90, 70});
            for k: 0..399
            {
                rx := hash(k) * MAP_SIZE;
                rz := z0 + hash(k + 1000) * (z1 - z0);
                fall := time * 1.6 + hash(k + 2000);
                ry := WAVE_H * (1 - (fall - floor(fall)));
                rl.DrawLine3D(.{rx, ry, rz}, .{rx - 0.08, ry - 0.5, rz + 0.12}, .{190, 200, 235, 170});
            }
        }
    }
    rl.rlDrawRenderBatchActive();
    rl.rlEnableDepthMask();
}

draw_building :: (b: *Building, bi: int)
{
    d := bdef(b);
    cx, cz := cast(float) b.x + 0.5, cast(float) b.y + 0.5;
    col := BLD_COLORS[b.kind];

    if !b.built  // construction site: foundation, scaffold frame, walls rising with build progress
    {
        p := clamp(1 - b.work_left / d.build_hours, 0.0, 1.0);
        box(cx, 0, cz, 0.9, 0.04, 0.9, .{150, 130, 100, 255});
        if p > 0 box(cx, 0.04, cz, 0.6, 0.6 * p, 0.6, col);
        if b.kind != .ROAD rl.DrawCubeWires(.{cx, 0.35, cz}, 0.7, 0.7, 0.7, .{215, 185, 120, 255});
        return;
    }

    pile := true;
    if b.kind ==
    {
        case .DOCK;
            // Pier into the sea, boat alongside. Hull grows with Hull upgrades, sail with Sails.
            box(cx, -0.08, cast(float) b.y + 1.3, 0.8, 0.14, 2.6, .{170, 150, 120, 255});
            draw_ship();
            draw_pile(cx - 0.22, 0.06, cz - 0.3, b.stock, 10, 12);
            pile = false;
        case .STOREHOUSE;
            box(cx, 0, cz - 0.15, 0.85, 0.45, 0.6, col);
            roof(cx, 0.45, cz - 0.15, 0.93, 0.28, 0.7, .{115, 80, 50, 255});
            draw_pile(cx - 0.35, 0, cz + 0.3, b.stock, 10, 8);
            pile = false;
        case .HOUSE;
            box(cx, 0, cz, 0.6, 0.4, 0.55, col);
            roof(cx, 0.4, cz, 0.7, 0.32, 0.67, COL_ROOF);
            box(cx + 0.18, 0.45, cz - 0.12, 0.1, 0.3, 0.1, COL_STONE);
            box(cx, 0, cz + 0.28, 0.14, 0.24, 0.02, .{90, 60, 35, 255});  // door
            pile = false;
        case .ROAD;
            box(cx, 0, cz, 1, 0.03, 1, col);
            pile = false;
        case .WOODCUTTER;
            box(cx - 0.1, 0, cz - 0.1, 0.5, 0.35, 0.5, col);
            roof(cx - 0.1, 0.35, cz - 0.1, 0.58, 0.25, 0.6, .{85, 60, 40, 255});
            box(cx + 0.3, 0, cz - 0.3, 0.2, 0.12, 0.2, .{120, 85, 50, 255});  // chopping stump
        case .QUARRY;
            box(cx - 0.1, 0, cz - 0.1, 0.55, 0.28, 0.55, col);
            box(cx + 0.28, 0, cz - 0.28, 0.08, 0.95, 0.08, COL_WOOD);
            box(cx + 0.05, 0.9, cz - 0.28, 0.55, 0.06, 0.06, COL_WOOD);
            box(cx - 0.18, 0.55, cz - 0.28, 0.02, 0.35, 0.02, rl.DARKGRAY);  // rope
        case .FORAGER;
            box(cx - 0.1, 0, cz - 0.1, 0.45, 0.32, 0.45, col);
            roof(cx - 0.1, 0.32, cz - 0.1, 0.53, 0.25, 0.55, .{80, 140, 60, 255});
        case .FARM;
            box(cx, 0, cz, 0.96, 0.05, 0.96, col);
            grow := b.progress / FARM_GROW_HOURS;
            crop := mix(.{90, 165, 60, 255}, .{225, 195, 60, 255}, grow);
            for r: 0..3 box(cx - 0.33 + 0.22 * r, 0.05, cz, 0.1, 0.04 + 0.3 * grow, 0.82, crop);
        case .SAWMILL;
            box(cx - 0.08, 0, cz - 0.1, 0.62, 0.4, 0.5, col);
            roof(cx - 0.08, 0.4, cz - 0.1, 0.7, 0.25, 0.6, .{110, 70, 40, 255});
            rl.DrawCylinderEx(.{cx + 0.32, 0.3, cz - 0.13}, .{cx + 0.32, 0.3, cz - 0.1}, 0.17, 0.17, 12, .{195, 195, 205, 255});
        case .WORKSHOP;
            box(cx - 0.05, 0, cz - 0.1, 0.65, 0.45, 0.55, col);
            roof(cx - 0.05, 0.45, cz - 0.1, 0.73, 0.25, 0.65, .{50, 70, 110, 255});
            box(cx + 0.15, 0.4, cz - 0.25, 0.12, 0.5, 0.12, COL_STONE);
        case .SHIPWRIGHT;
            box(cx - 0.15, 0, cz - 0.15, 0.55, 0.45, 0.6, col);
            roof(cx - 0.15, 0.45, cz - 0.15, 0.63, 0.25, 0.7, .{110, 45, 110, 255});
            box(cx + 0.32, 0, cz - 0.15, 0.22, 0.2, 0.6, .{120, 80, 45, 255});  // hull on the slip
        case .WINDBREAK;
            box(cx, 0, cz, 1, 0.95, 0.16, col);
            box(cx - 0.45, 0, cz, 0.1, 1.05, 0.2, COL_WOOD);
            box(cx + 0.45, 0, cz, 0.1, 1.05, 0.2, COL_WOOD);
            pile = false;
        case .CAMP;
            roof(cx - 0.12, 0, cz - 0.12, 0.5, 0.38, 0.55, col);  // tent
            box(cx + 0.25, 0, cz + 0.2, 0.18, 0.04, 0.18, COL_STONE);  // fire ring
            fire := ifx b.operators > 0 then rl.Color.{255, 140, 30, 255} else rl.Color.{60, 50, 45, 255};
            box(cx + 0.25, 0.04, cz + 0.2, 0.08, 0.08, 0.08, fire);
            pile = false;
    }
    if pile draw_pile(cx + 0.28, 0, cz + 0.28, b.stock, 1, BUFFER_CAP);

    if b.repairing rl.DrawCubeWires(.{cx, 0.5, cz}, 0.96, 1.0, 0.96, rl.ORANGE);
    if d.max_hp > 0 && b.hp < d.max_hp
    {
        f := b.hp / d.max_hp;
        box(cx, 1.1, cz, 0.8, 0.06, 0.06, .{90, 20, 20, 255});
        box(cx - 0.4 + 0.4 * f, 1.1, cz, 0.8 * f, 0.07, 0.07, .{80, 220, 80, 255});
    }
}

// ---------- 2D UI ----------

draw_top_bar :: ()
{
    panel(rect(0, 0, g.sw, TOP_BAR_H));
    speed := ifx g.paused then "Paused" else tprint("%x", g.speed);
    left := ifx run.endless then "endless" else tprint("%", MONTHS_TO_WIN - month());
    storm := ifx isl.storm_on then tprint("STORM % h left", cast(int) isl.storm_timer) else tprint("Storm in % h", cast(int) isl.storm_timer);
    s := tprint("Month % Day % (months left %) | Island % | Pop %/% | Food % | Wood % Stone % Planks % Tools % Parts % | % str % dock T% ~% d to T3 | % | Seed %",
        month() + 1, day_of_month(), left, run.islands, isl.workers.count, housing(),
        storage_total(.FOOD), storage_total(.WOOD), storage_total(.STONE), storage_total(.PLANKS),
        storage_total(.TOOLS), storage_total(.PARTS),
        storm, f1(storm_strength()), isl.tier[isl.dock_tile], cast(int) dock_days_to_t3(), speed, run.seed);
    text(8, 6, s, 18);
}

draw_build_bar :: ()
{
    y := g.sh - BUILD_BAR_H;
    panel(rect(0, y, g.sw, BUILD_BAR_H));
    x := 6.0;
    for k: 1..BLD_COUNT-1
    {
        kind := cast(Bld) k;
        if kind == .WINDBREAK && mod(.WINDBREAK) < 1 continue;
        r := rect(x, y + 6, 112, BUILD_BAR_H - 12);
        if button(r, bld_defs[k].name, active = g.tool == k) { g.tool = ifx g.tool == k then -1 else k; g.selected = -1; }
        if rl.CheckCollisionPointRec(g.mouse, r) text(r.x, y - 44, tprint("Cost:%", stock_text(bld_defs[k].cost)), 18, rl.YELLOW);
        x += 116;
    }
    r := rect(x + 12, y + 6, 124, BUILD_BAR_H - 12);
    if button(r, "Mark trees", active = g.tool == TOOL_CHOP) { g.tool = ifx g.tool == TOOL_CHOP then -1 else TOOL_CHOP; g.selected = -1; }
    if rl.CheckCollisionPointRec(g.mouse, r) text(r.x - 200, y - 44, "Drag over trees to mark/unmark for all woodcutters", 18, rl.YELLOW);
}

draw_info_panel :: (b: *Building)
{
    d := *bld_defs[b.kind];
    x, y := g.sw - PANEL_W, TOP_BAR_H;
    panel(rect(x, y, PANEL_W, g.sh - TOP_BAR_H - BUILD_BAR_H));
    x += 10; y += 10;
    line :: (s: string, color := rl.RAYWHITE) #expand { text(`x, `y, s, 18, color); `y += 22; }

    line(d.name, rl.YELLOW);
    status := "Idle";
    if !b.built status = "Under construction";
    else if b.repairing status = "Needs repair";
    else if b.operators > 0 status = "Working";
    else if d.role == .PROCESS && at_limit(b) status = "Limit reached";
    else if b.depleted status = ifx d.role == .SCOUT then "Area fully scouted" else ifx d.gather == .TREE then "No marked trees in range" else "No resources in range";
    if refused(ti(b.x, b.y)) status = "Storm: workers refuse";
    line(tprint("Status: %", status));
    line(tprint("Storm tier: % (forecast), now %", isl.tier[ti(b.x, b.y)], storm_tier(ti(b.x, b.y))));
    if d.max_hp > 0 line(tprint("HP: %/%", cast(int) b.hp, cast(int) d.max_hp));
    if !b.built || b.repairing line(tprint("Missing:%", stock_text(b.need)));
    if d.role == .STORAGE line(tprint("Stored:%", stock_text(b.stock)));
    else if b.kind != .ROAD line(tprint("Output:%", stock_text(b.stock)));
    if d.role == .PROCESS
    {
        line(tprint("Input:%", stock_text(b.input)));
        r := output_res(b);
        line(tprint("Stop at % % (all buildings)", run.limit[r], RES_NAMES[r]));
        if button(rect(x, y, 50, 28), " -") cmd_adjust_limit(r, -PRODUCE_LIMIT_STEP);
        if button(rect(x + 55, y, 50, 28), " +") cmd_adjust_limit(r, PRODUCE_LIMIT_STEP);
        y += 34;
    }
    if d.housing > 0 line(tprint("Housing: %", d.housing));

    if d.slots > 0
    {
        // Click an empty slot to order it filled (closest free group comes), a filled one to release it and those after it
        y += 6;
        line(tprint("Workers: % posted, % ordered", b.staff, b.want));
        for k: 0..d.slots-1
        {
            label := ifx k < b.staff then "Posted" else ifx k < b.want then "Waiting" else "Empty";
            if button(rect(x + k * 100, y, 96, 28), label, active = k < b.want, size = 16)
                cmd_set_slots(g.selected, ifx k < b.want then k else k + 1);
        }
        y += 36;
    }

    if b.kind != .DOCK && b.kind != .ROAD
    {
        y += 6;
        line("Priority:");
        names :: string.["Low", "Normal", "High"];
        for p: 0..2 if button(rect(x + p * 105, y, 100, 28), names[p], active = b.priority == p) cmd_set_priority(g.selected, p);
        y += 36;
    }
    if b.kind != .DOCK
    {
        if button(rect(x, y, PANEL_W - 20, 28), tprint("Demolish (get back:%)", stock_text(demolish_refund(b))), size = 16) { cmd_demolish(g.selected); g.selected = -1; return; }
        y += 36;
    }
    if b.kind == .DOCK draw_dock_panel(x, y);
}

draw_dock_panel :: (x: float, y_start: float)
{
    y := y_start + 10;
    text(x, y, "Boat", 20, rl.YELLOW); y += 26;
    text(x, y, tprint("Capacity % units, crew slot %", boat_capacity(), crew_slot()), 16); y += 20;
    text(x, y, tprint("% goods/unit, lab %, sail x%", goods_per_unit(), f1(mod(.LAB_RATE)), f1(mod(.SAIL_MULT))), 16); y += 20;
    text(x, y, tprint("Deck % x % (max % long)", deck_length(), DECK_WIDTH, DECK_MAX_LENGTH), 16); y += 28;
    for u: 0..UPGRADES.count-1
    {
        cost := upgrade_cost(u);
        maxed := upgrade_maxed(u);
        label := ifx maxed then tprint("% (max)", UPGRADES[u].name) else tprint("% (lvl %)", UPGRADES[u].name, run.upgrade_level[u]);
        if button(rect(x, y, PANEL_W - 20, 26), label, can_afford(cost) && !maxed, size = 16) cmd_buy_upgrade(u);
        y += 28;
        text(x + 8, y, tprint("Cost:%", stock_text(cost)), 14, COL_DIM);
        y += 20;
    }
    y += 10;
    if boat_wrecked() text(x, y, "Boat WRECKED - repair it to depart", 18, rl.RED);
    else text(x, y, tprint("Boat hull: %/%  (safe up to storm tier %)", cast(int) boat_hp(), cast(int) BOAT_HP, BOAT_SAFE_TIER), 16,
              ifx boat_hp() < BOAT_HP then rl.ORANGE else rl.RAYWHITE);
    y += 26;
    if button(rect(x, y, PANEL_W - 20, 36), "DEPART", !boat_wrecked(), size = 22) begin_departure();
}
