// Island simulation: map, storm, buildings, workers, population. No rendering or input here.

N :: MAP_SIZE * MAP_SIZE;
DX :: int.[1, -1, 0, 0];
DY :: int.[0, 0, 1, -1];

Building :: struct
{
    kind: Bld;
    x, y: int;
    alive := true;
    built: bool;
    repairing: bool;
    hp: float;
    work_left: float;   // construction/repair hours left
    priority := 1;      // 0 low, 1 normal, 2 high
    stock: Stock;       // storage contents, or output buffer
    reserved: Stock;    // stock promised to haulers
    input: Stock;
    incoming: Stock;    // deliveries on the way (input or need)
    need: Stock;        // materials missing for construction/repair
    progress: float;    // production hours done
    operators: int;
    builders: int;
    want: int;          // slots the player ordered filled
    staff: int;         // workers posted here
    depleted: bool;     // gatherer found nothing to harvest today
    demolishing: bool;  // being torn down: builders work off work_left, then stock (the refund) goes to storage
    was: Bld;           // RUBBLE: the building it used to be (progress = hours to clear it)
}

JobKind :: enum s32 { NONE; HAUL; BUILD; OPERATE; SHELTER; }  // SHELTER: b = home (-1: none reachable), stage 1 = inside

Job :: struct
{
    kind: JobKind;
    stage: int;
    b := -1;       // destination / worked building
    src := -1;     // haul source building
    r: Res;
    n: int;
    tile := -1;    // gather target tile
    timer: float;
}

Worker :: struct
{
    tile: int;
    path: [..]int;  @NoSave  // jobs restart after loading
    path_i: int;
    move: float;    // 0..1 progress toward path[path_i]
    job: Job;
    carry: int;
    carry_res: Res;
    hunger: int;
    idle: float;
    post := -1;     // building this worker is posted to (works only there), or -1
    exposed: float; // hours spent in the storm without a break
    slow: float;    // hours left of the storm slowdown
    slow_acc: float;
    // Presentation only: the crowd of sprites drawn for this worker
    crowd: [CROWD] Dude;  @NoSave
    crowd_center: Vector2;  @NoSave
    crowd_init: bool;  @NoSave
}

CROWD :: 10;
Dude :: struct
{
    pos, vel: Vector2;               // world XZ
    ang, rad: float;                 // drift phases for slot angle and radius
    spin, resp, phase: float;
    tint: u8;
    face_left: bool;
}

Island :: struct
{
    biome: Biome;
    tiles: [N]Tile;
    amount: [N]int;       // resource left on tile
    chop: [N]bool;        // trees marked for cutting (shared by all woodcutters)
    bld: [N]int;          @NoSave // building index or -1 (rebuilt from buildings on load)
    seen: [N]bool;        // fog of war: within 1 tile of a revealed tile
    intensity: [N]float;  @NoSave // strength the next/current storm has on each tile (storm_update)
    shelter: [N]float;    @NoSave // storm tiers cut on this tile by everything upwind (wind_cut)
    tier: [N]int;         @NoSave // forecast tier; only has effect while storm_on
    sapling: [N]float;    // hours a sapling has grown on this tile, 0 = none (buildable; becomes a tree at SAPLING_GROW_HOURS)
    storm_on: bool;
    storm_timer: float;   // hours until next storm, or hours left of current one
    buildings: [..]Building;
    workers: [..]Worker;
    dock_tile: int;
    ticks: int;
    days: int;
    recruit_days: int;
    forced: bool;
    grace: float;         // hours left before auto departure
    food_curve: [..]int;
    peak_pop: int;
    dist: [N]int;         @NoSave // BFS scratch
    prev: [N]int;         @NoSave
    queue: [N]int;        @NoSave
}

isl: Island;
debug_no_fog := false;  // debug: everything visible and buildable

ti :: (x: int, y: int) -> int { return y * MAP_SIZE + x; }
in_map :: (x: int, y: int) -> bool { return x >= 0 && y >= 0 && x < MAP_SIZE && y < MAP_SIZE; }
bdef :: (b: *Building) -> *BldDef { return *bld_defs[b.kind]; }
stock_sum :: (s: Stock) -> int { t := 0; for s t += it; return t; }

// Fog of war: a revealed tile (dock clearing, or stepped on by a worker) makes itself and its 8 neighbours visible.
reveal :: (i: int)
{
    x, y := i % MAP_SIZE, i / MAP_SIZE;
    for ny: y-1..y+1  for nx: x-1..x+1  if in_map(nx, ny) isl.seen[ti(nx, ny)] = true;
}
visible :: (i: int) -> bool { return debug_no_fog || isl.seen[i]; }

// ---------- Map generation ----------

island_generate :: (biome: Biome, tree_mult: float, food_mult: float, crew: int, cargo: Stock)
{
    for * isl.workers array_free(it.path);
    array_reset(*isl.buildings);
    array_reset(*isl.workers);
    array_reset(*isl.food_curve);
    isl.biome = biome;
    isl.ticks = 0; isl.days = 0; isl.recruit_days = 0;
    isl.forced = false; isl.peak_pop = crew;
    isl.storm_on = false; isl.storm_timer = storm_gap_hours();

    // Coarse random grid, bilinear sampled = cheap value noise
    NC :: MAP_SIZE / NOISE_CELL + 2;
    noise: [NC * NC]float;
    for * noise it.* = rand_float();

    density := biome.tree_density * tree_mult;
    for y: 0..MAP_SIZE-1  for x: 0..MAP_SIZE-1
    {
        i := ti(x, y);
        isl.bld[i] = -1;
        isl.sapling[i] = 0;
        isl.amount[i] = 0;
        isl.chop[i] = false;
        isl.seen[i] = false;
        if x == 0 || y == 0 || x == MAP_SIZE-1 || y == MAP_SIZE-1
        {
            isl.tiles[i] = .WATER;
            continue;
        }
        fx := cast(float) x / NOISE_CELL;
        fy := cast(float) y / NOISE_CELL;
        cx := cast(int) fx; cy := cast(int) fy;
        tx := fx - cx; ty := fy - cy;
        n0 := lerp(noise[cy * NC + cx], noise[cy * NC + cx + 1], tx);
        n1 := lerp(noise[(cy+1) * NC + cx], noise[(cy+1) * NC + cx + 1], tx);
        n := lerp(n0, n1, ty);
        north := 1.0 - cast(float) y / (MAP_SIZE - 1);
        isl.tiles[i] = .GROUND;
        if n + (north - 0.5) * 0.3 > 1.0 - density  // low noise = clearings, denser to the north
        {
            isl.tiles[i] = .TREE;
            isl.amount[i] = biome.wood_per_tree;
        }
    }

    dock_x, dock_y := MAP_SIZE / 2, MAP_SIZE - 2;
    for 1..biome.fertile_patches scatter_blob(.FERTILE, 2, 0, dock_x, dock_y);
    for 1..biome.deposit_count   scatter_blob(.STONE, 1, 20, dock_x, dock_y);
    bush_food := max(1, cast(int)(cast(float) biome.food_per_bush * food_mult));
    for 1..cast(int)(cast(float) biome.bush_count * food_mult) scatter_blob(.BUSH, 0, bush_food, dock_x, dock_y);

    // Clear area around dock
    for y: dock_y-DOCK_CLEAR_RADIUS..dock_y  for x: dock_x-DOCK_CLEAR_RADIUS..dock_x+DOCK_CLEAR_RADIUS
    {
        i := ti(x, y);
        if isl.tiles[i] != .WATER { isl.tiles[i] = .GROUND; isl.amount[i] = 0; }
        reveal(i);
    }

    isl.dock_tile = ti(dock_x, dock_y);
    d := place_building(.DOCK, dock_x, dock_y);
    finish_building(d);
    d.stock = cargo;
    for 1..crew add_worker();
    storm_update();
}

// Places a blob of tile kind at a random spot away from the dock.
scatter_blob :: (kind: Tile, radius: int, amount: int, dock_x: int, dock_y: int)
{
    cx, cy: int;
    while true
    {
        cx = rand_int(2, MAP_SIZE - 3);
        cy = rand_int(2, MAP_SIZE - 3);
        if abs(cx - dock_x) > DOCK_CLEAR_RADIUS + 2 || abs(cy - dock_y) > DOCK_CLEAR_RADIUS + 2 break;
    }
    for y: cy-radius..cy+radius  for x: cx-radius..cx+radius
    {
        if !in_map(x, y) || (x-cx)*(x-cx) + (y-cy)*(y-cy) > radius*radius continue;
        i := ti(x, y);
        if isl.tiles[i] == .WATER continue;
        isl.tiles[i] = kind;
        isl.amount[i] = amount;
    }
}

add_worker :: ()
{
    w: Worker;
    w.tile = isl.dock_tile;
    array_add(*isl.workers, w);
}

// ---------- Storm ----------

storm_strength :: () -> float
{
    return STORM_BASE_START + STORM_BASE_PER_MONTH * cast(float) month() + STORM_GROWTH_PER_DAY * island_days();
}

edge_falloff :: (y: int) -> float
{
    return lerp(1.0, STORM_MIN_FALLOFF, cast(float) y / (MAP_SIZE - 1));
}

// Wind shelter: everything standing upwind (north) lowers the storm on the tiles behind it. A source with resistance R
// cuts R tiers on the 1st tile behind, R/2 on the 2nd, R/4, R/8, then nothing. Cuts from all sources add up
// (a solid column of one kind can't pass 2R). Wind left below CALM_WIND x tier 1 is harmless.
SHELTER_REACH :: 4;

// Resistance in tiers of whatever stands on tile i (finished buildings, trees, rocks).
resist_at :: (i: int) -> float
{
    if isl.tiles[i] == .TREE  return TREE_RESIST;
    if isl.tiles[i] == .STONE return ROCK_RESIST;
    bi := isl.bld[i];
    if bi < 0 || !isl.buildings[bi].built return 0;
    return kind_resist(isl.buildings[bi].kind);
}

// Resistance a finished building of this kind gives: walls their tier, other buildings a little.
kind_resist :: (k: Bld) -> float
{
    if bld_defs[k].wall_tier > 0 return cast(float) bld_defs[k].wall_tier;
    if k == {
        case .ROAD; #through; case .FIELD; #through; case .RUBBLE; return 0;
        case .CAMP; return CAMP_RESIST;
        case .DOCK; #through; case .STOREHOUSE; #through; case .SAWMILL; #through; case .WORKSHOP; #through; case .SHIPWRIGHT;
            return BIG_RESIST;
    }
    return SMALL_RESIST;
}

// Total tiers cut from tile (x, y) by everything upwind of it.
wind_cut :: (x: int, y: int) -> float
{
    cut, k := 0.0, 1.0;
    for d: 1..SHELTER_REACH
    {
        if in_map(x, y - d) cut += resist_at(ti(x, y - d)) * k;
        k *= 0.5;
    }
    return cut;
}

// Intensity <-> continuous tier (1.0 = TIER1 threshold ...), linear between thresholds, extended past tier 3.
tier_value :: (v: float) -> float
{
    if v < TIER1 return v / TIER1;
    if v < TIER2 return 1 + (v - TIER1) / (TIER2 - TIER1);
    if v < TIER3 return 2 + (v - TIER2) / (TIER3 - TIER2);
    return 3 + (v - TIER3) / (TIER3 - TIER2);
}
tier_intensity :: (t: float) -> float
{
    if t < 1 return t * TIER1;
    if t < 2 return TIER1 + (t - 1) * (TIER2 - TIER1);
    if t < 3 return TIER2 + (t - 2) * (TIER3 - TIER2);
    return TIER3 + (t - 3) * (TIER3 - TIER2);
}

storm_update :: ()
{
    s := storm_strength();
    for y: 0..MAP_SIZE-1  for x: 0..MAP_SIZE-1
    {
        i := ti(x, y);
        isl.shelter[i] = wind_cut(x, y);  // tiers cut
        v := tier_intensity(max(0.0, tier_value(s * edge_falloff(y)) - isl.shelter[i]));
        if v < CALM_WIND * TIER1 v = 0;  // harmless breeze
        isl.intensity[i] = v;
        isl.tier[i] = ifx v >= TIER3 then 3 else ifx v >= TIER2 then 2 else ifx v >= TIER1 then 1 else 0;
    }
}

// Estimated days until the dock tile reaches tier 3.
dock_days_to_t3 :: () -> float
{
    i := isl.dock_tile;
    factor := edge_falloff(i / MAP_SIZE);
    if factor <= 0 return 999;
    need := tier_intensity(3 + isl.shelter[i]) / factor;  // raw strength that is still tier 3 after the cut
    return max(0.0, (need - storm_strength()) / STORM_GROWTH_PER_DAY);
}

storm_gap_hours :: () -> float
{
    return floor(rand_range(STORM_GAP_MIN_DAYS, STORM_GAP_MAX_DAYS) * HOURS_PER_DAY);
}

// A storm has three phases: the head sweeps north to south (STORM_APPROACH_HOURS), the whole map stays engulfed
// (STORM_ENGULF_HOURS), then the tail sweeps out the same way at the same speed.
storm_total_hours :: () -> float { return 2 * STORM_APPROACH_HOURS + STORM_ENGULF_HOURS; }

// Rows covered by the storm right now: tail <= row < head (rows from the north edge, may run past the map).
storm_band :: () -> tail: float, head: float
{
    e := storm_total_hours() - isl.storm_timer;  // hours since the storm began
    speed := MAP_SIZE / STORM_APPROACH_HOURS;
    return (e - STORM_APPROACH_HOURS - STORM_ENGULF_HOURS) * speed, e * speed;
}

in_wave :: (y: int) -> bool
{
    if !isl.storm_on return false;
    tail, head := storm_band();
    return y + 0.5 >= tail && y + 0.5 < head;
}

// Tier actually hitting a tile right now (0 outside the wave).
storm_tier :: (i: int) -> int
{
    return ifx in_wave(i / MAP_SIZE) then isl.tier[i] else 0;
}

storm_tick :: ()
{
    isl.storm_timer -= 1.0 / TICKS_PER_HOUR;
    if isl.storm_timer <= 0
    {
        isl.storm_on = !isl.storm_on;
        isl.storm_timer = ifx isl.storm_on then storm_total_hours() else storm_gap_hours();
        if !isl.storm_on storm_regrowth();
    }
    if !isl.storm_on return;
    storm_hit();
    if storm_tier(isl.dock_tile) >= 3 && !isl.forced
    {
        isl.forced = true;
        isl.grace = DEPART_GRACE_HOURS;
    }
}

// Per-tick storm effects on buildings under the wave: damage, repairs, crop loss.
storm_hit :: ()
{
    hours_under_wave := STORM_APPROACH_HOURS + STORM_ENGULF_HOURS;  // every tile is covered this long
    for * b, bi: isl.buildings
    {
        if !b.alive || !in_wave(b.y) continue;  // construction sites and teardowns are hit too
        if b.kind == .DOCK { boat_storm(b, hours_under_wave); continue; }
        i := ti(b.x, b.y);
        if b.kind == .FIELD && isl.intensity[i] > 0.001 b.progress = 0;  // any wind destroys ungathered crops: sow again
        if bdef(b).max_hp <= 0 continue;
        b.hp -= isl.intensity[i] * STORM_DMG / hours_under_wave / TICKS_PER_HOUR * mod(.STORM_DMG_MULT);
        if b.hp <= 0 { wreck_building(bi); continue; }
        if b.built && !b.repairing && !b.demolishing && b.hp < bdef(b).max_hp * REPAIR_AT  // sites are not repaired
        {
            b.repairing = true;
            b.need = bdef(b).repair_cost;
            b.work_left = REPAIR_HOURS;
        }
    }
}

// The boat lives on the dock building: dock.hp is the boat's hp (the dock itself is indestructible),
// and the dock's repair fields drive the usual haul + build repair jobs.
boat_storm :: (dock: *Building, hours_under_wave: float)
{
    if dock.hp <= 0 || storm_tier(ti(dock.x, dock.y)) <= BOAT_SAFE_TIER return;
    dock.hp = max(0.0, dock.hp - BOAT_HP * 1.1 / hours_under_wave / TICKS_PER_HOUR);  // a full pass wrecks it
    if !dock.repairing && dock.hp < BOAT_HP * REPAIR_AT
    {
        dock.repairing = true;
        dock.need = res(wood=BOAT_REPAIR_WOOD);
        dock.work_left = BOAT_REPAIR_HOURS;
    }
}

boat_hp :: () -> float { return isl.buildings[0].hp; }  // building 0 is the dock
boat_wrecked :: () -> bool { return boat_hp() <= 0; }

refused :: (i: int) -> bool
{
    t := storm_tier(i);
    return t >= 3 || t > cast(int) mod(.WORKER_TOLERANCE);
}

passable :: (i: int) -> bool
{
    t := isl.tiles[i];
    if t == .WATER || t == .TREE || t == .STONE || refused(i) return false;
    b := isl.bld[i];
    return b < 0 || bld_defs[isl.buildings[b].kind].wall_tier == 0 || !isl.buildings[b].built;  // finished walls block walking
}

is_road :: (i: int) -> bool
{
    b := isl.bld[i];
    return b >= 0 && isl.buildings[b].kind == .ROAD && isl.buildings[b].built;
}

// ---------- Pathfinding ----------

// seen_only: walk only on revealed tiles (scouts)
bfs :: (start: int, seen_only := false)
{
    for i: 0..N-1 isl.dist[i] = -1;
    isl.dist[start] = 0;
    isl.queue[0] = start;
    head, tail := 0, 1;
    while head < tail
    {
        cur := isl.queue[head];
        head += 1;
        for k: 0..3
        {
            nx, ny := cur % MAP_SIZE + DX[k], cur / MAP_SIZE + DY[k];
            if !in_map(nx, ny) continue;
            n := ti(nx, ny);
            if isl.dist[n] >= 0 || !passable(n) || (seen_only && !visible(n)) continue;
            isl.dist[n] = isl.dist[cur] + 1;
            isl.prev[n] = cur;
            isl.queue[tail] = n;
            tail += 1;
        }
    }
}

// Reachable tile to stand on for target (target itself, or a neighbour if adjacent). -1 if none.
// Adjacent by default so blocking buildings (walls) can still be built, repaired and supplied from next door.
stand_tile :: (target: int, adjacent := true) -> int
{
    if isl.dist[target] >= 0 return target;
    if !adjacent return -1;
    best := -1;
    for k: 0..3
    {
        nx, ny := target % MAP_SIZE + DX[k], target / MAP_SIZE + DY[k];
        if !in_map(nx, ny) continue;
        n := ti(nx, ny);
        if isl.dist[n] >= 0 && (best < 0 || isl.dist[n] < isl.dist[best]) best = n;
    }
    return best;
}

// Uses the last bfs (which must start at the worker's tile).
set_path :: (w: *Worker, goal: int)
{
    w.path.count = 0;
    w.path_i = 0;
    w.move = 0;
    cur := goal;
    while cur != w.tile
    {
        array_add(*w.path, cur);
        cur = isl.prev[cur];
    }
    for 0..w.path.count/2-1  // reverse
    {
        j := w.path.count - 1 - it;
        swap(*w.path[it], *w.path[j]);
    }
}

path_to_building :: (w: *Worker, b: int, seen_only := false) -> bool
{
    bfs(w.tile, seen_only);
    s := stand_tile(ti(isl.buildings[b].x, isl.buildings[b].y));
    if s < 0 return false;
    set_path(w, s);
    return true;
}

// ---------- Buildings ----------

can_place :: (kind: Bld, x: int, y: int) -> bool
{
    if !in_map(x, y) return false;
    i := ti(x, y);
    d := *bld_defs[kind];
    if kind == .DOCK || !visible(i) return false;
    if kind == .WINDBREAK && mod(.WINDBREAK) < 1 return false;
    if isl.bld[i] >= 0 return wall_upgrade(kind, i);
    t := isl.tiles[i];
    if t != .GROUND && t != .FERTILE return false;
    if kind == .QUARRY
    {
        near_stone := false;
        for k: 0..3 if in_map(x+DX[k], y+DY[k]) && isl.tiles[ti(x+DX[k], y+DY[k])] == .STONE near_stone = true;
        if !near_stone return false;
    }
    return true;
}

place_building :: (kind: Bld, x: int, y: int) -> *Building
{
    b: Building;
    b.kind = kind;
    b.x = x; b.y = y;
    b.hp = bld_defs[kind].max_hp;
    b.need = bld_defs[kind].cost;
    b.work_left = bld_defs[kind].build_hours;
    isl.bld[ti(x, y)] = isl.buildings.count;
    isl.sapling[ti(x, y)] = 0;  // building clears a sapling
    array_add(*isl.buildings, b);
    return *isl.buildings[isl.buildings.count - 1];
}

// Placing a higher-tier wall on a lower-tier wall upgrades it in place.
wall_upgrade :: (kind: Bld, i: int) -> bool
{
    old := isl.bld[i];
    return old >= 0 && bld_defs[kind].wall_tier > bld_defs[isl.buildings[old].kind].wall_tier
        && bld_defs[isl.buildings[old].kind].wall_tier > 0;
}

// Rebuilds wall bi as `kind`: pays only the cost difference; the old wall stops protecting until the new one is done.
upgrade_wall :: (bi: int, kind: Bld)
{
    b := *isl.buildings[bi];
    for * isl.workers if it.job.b == bi || it.job.src == bi release_job(it);
    old_cost := bdef(b).cost;
    b.kind = kind;
    b.built, b.repairing = false, false;
    b.hp = bdef(b).max_hp;
    b.work_left = bdef(b).build_hours;
    for bdef(b).cost b.need[it_index] = max(0, it - old_cost[it_index]);
    storm_update();
}

finish_building :: (b: *Building)
{
    b.built = true;
    b.repairing = false;
    b.hp = ifx b.kind == .DOCK then BOAT_HP else bdef(b).max_hp;
    b.work_left = 0;
    storm_update();  // its shelter applies right away
}

destroy_building :: (bi: int)
{
    b := *isl.buildings[bi];
    b.alive = false;
    isl.bld[ti(b.x, b.y)] = -1;
    for * isl.workers
    {
        if it.job.b == bi || it.job.src == bi release_job(it);
        if it.post == bi it.post = -1;
    }
    b.staff, b.want = 0, 0;
    storm_update();  // its shelter is gone
}

housing :: () -> int
{
    h := 0;
    for isl.buildings if it.alive && it.built h += bld_defs[it.kind].housing;
    return h;
}

storage_total :: (r: Res) -> int
{
    t := 0;
    for isl.buildings if it.alive && it.built && !it.demolishing && bld_defs[it.kind].role == .STORAGE t += it.stock[r];
    return t;
}

// Removes up to n from storages, returns amount taken.
storage_take :: (r: Res, n: int) -> int
{
    taken := 0;
    for * isl.buildings
    {
        if !it.alive || !it.built || it.demolishing || bld_defs[it.kind].role != .STORAGE continue;
        t := min(n - taken, it.stock[r]);
        it.stock[r] -= t;
        taken += t;
    }
    return taken;
}

has_inputs :: (b: *Building) -> bool
{
    for bdef(b).input if b.input[it_index] < it return false;
    return true;
}

can_operate :: (b: *Building) -> bool
{
    if !b.built || b.demolishing || stock_sum(b.stock) >= BUFFER_CAP return false;
    if bdef(b).role == .GATHER || bdef(b).role == .SCOUT return !b.depleted;
    if bdef(b).role == .FARM return farm_pick(b, ti(b.x, b.y)) >= 0;
    if bdef(b).role == .PROCESS return has_inputs(b) && !at_limit(b);
    return false;
}

// Industry output resource (each PROCESS building makes one).
output_res :: (b: *Building) -> Res
{
    for bdef(b).output if it > 0 return cast(Res) it_index;
    return .WOOD;
}

at_limit :: (b: *Building) -> bool
{
    r := output_res(b);
    return storage_total(r) + b.stock[r] >= run.limit[r];
}

// ---------- Jobs ----------

release_job :: (w: *Worker)
{
    j := *w.job;
    if j.kind == .HAUL
    {
        if j.stage == 0 && j.src >= 0 isl.buildings[j.src].reserved[j.r] -= j.n;
        if j.b >= 0 isl.buildings[j.b].incoming[j.r] -= j.n;
    }
    if j.kind == .BUILD   isl.buildings[j.b].builders -= 1;
    if j.kind == .OPERATE isl.buildings[j.b].operators -= 1;
    w.job = .{};
    w.path.count = 0;
    w.path_i = 0;
}

// Nearest storage (by current bfs) with unreserved stock of r; r_any ignores stock.
nearest_storage :: (r: Res, r_any := false) -> int, int
{
    best, best_d := -1, 0;
    for * isl.buildings
    {
        if !it.alive || !it.built || it.demolishing || bdef(it).role != .STORAGE continue;
        if !r_any && it.stock[r] - it.reserved[r] <= 0 continue;
        s := stand_tile(ti(it.x, it.y));
        if s < 0 continue;
        if best < 0 || isl.dist[s] < best_d { best = it_index; best_d = isl.dist[s]; }
    }
    return best, best_d;
}

PRIORITY_WEIGHT :: 100;

find_job :: (w: *Worker) -> bool
{
    bfs(w.tile);
    carry := cast(int) mod(.CARRY);

    // Return leftover carried goods first
    if w.carry > 0
    {
        s := nearest_storage(.WOOD, true);
        if s < 0 return false;
        w.job = .{kind=.HAUL, stage=1, b=s, r=w.carry_res};
        set_path(w, stand_tile(ti(isl.buildings[s].x, isl.buildings[s].y)));
        return true;
    }

    best: Job;
    best_score := -1000000;
    offer :: (j: Job, score: int) #expand
    {
        if score > `best_score { `best = j; `best_score = score; }
    }

    for * b, bi: isl.buildings
    {
        if !b.alive continue;
        s := stand_tile(ti(b.x, b.y));
        if s < 0 continue;
        base := b.priority * PRIORITY_WEIGHT - isl.dist[s];
        d := bdef(b);
        if b.demolishing { if b.builders == 0 offer(.{kind=.BUILD, b=bi}, base); continue; }

        if !b.built || b.repairing
        {
            missing := false;
            for r: 0..RES_COUNT-1
            {
                want := b.need[r] - b.incoming[r];
                if b.need[r] > 0 missing = true;
                if want <= 0 continue;
                src, sd := nearest_storage(cast(Res) r);
                if src >= 0 offer(.{kind=.HAUL, b=bi, src=src, r=cast(Res) r, n=min(carry, want, isl.buildings[src].stock[r] - isl.buildings[src].reserved[r])}, base - sd);
            }
            if !missing && b.builders == 0 && b.work_left > 0 offer(.{kind=.BUILD, b=bi}, base);
        }
        if !b.built continue;

        // Buildings with slots are worked only by posted workers
        if d.role != .STORAGE && d.role != .NONE && d.slots == 0 && b.operators == 0 && can_operate(b)
            offer(.{kind=.OPERATE, b=bi}, base);

        if d.role != .STORAGE && b.kind != .RUBBLE  for r: 0..RES_COUNT-1  // rubble salvage waits for demolition
        {
            avail := b.stock[r] - b.reserved[r];
            if avail <= 0 continue;
            dst := nearest_storage(.WOOD, true);
            if dst >= 0 offer(.{kind=.HAUL, b=dst, src=bi, r=cast(Res) r, n=min(carry, avail)}, base);
        }

        if d.role == .PROCESS  for r: 0..RES_COUNT-1
        {
            if d.input[r] == 0 || b.input[r] + b.incoming[r] >= BUFFER_CAP continue;
            src, sd := nearest_storage(cast(Res) r);
            if src >= 0 offer(.{kind=.HAUL, b=bi, src=src, r=cast(Res) r, n=min(carry, BUFFER_CAP - b.input[r] - b.incoming[r], isl.buildings[src].stock[r] - isl.buildings[src].reserved[r])}, base - sd);
        }
    }

    if best.kind == .NONE return false;
    w.job = best;
    if best.kind == .HAUL
    {
        isl.buildings[best.src].reserved[best.r] += best.n;
        isl.buildings[best.b].incoming[best.r] += best.n;
    }
    if best.kind == .BUILD   isl.buildings[best.b].builders += 1;
    if best.kind == .OPERATE isl.buildings[best.b].operators += 1;

    target := ifx best.kind == .HAUL then best.src else best.b;
    set_path(w, stand_tile(ti(isl.buildings[target].x, isl.buildings[target].y)));
    return true;
}

// ---------- Posts (worker slots) ----------

// Posted worker without a job: go work at the post if there is work there.
take_post :: (w: *Worker) -> bool
{
    b := *isl.buildings[w.post];
    if !can_operate(b) || !path_to_building(w, w.post) return false;
    w.job = .{kind=.OPERATE, b=w.post};
    b.operators += 1;
    return true;
}

unpost :: (w: *Worker)
{
    if w.post < 0 return;
    isl.buildings[w.post].staff -= 1;
    w.post = -1;
    release_job(w);
}

// Posts the unposted worker closest (by walking distance) to building bi. False if nobody can reach it.
fill_slot :: (bi: int) -> bool
{
    b := *isl.buildings[bi];
    bfs(ti(b.x, b.y));
    best := -1;
    for * isl.workers
    {
        if it.post >= 0 || isl.dist[it.tile] < 0 continue;
        if best < 0 || isl.dist[it.tile] < isl.dist[isl.workers[best].tile] best = it_index;
    }
    if best < 0 return false;
    w := *isl.workers[best];
    release_job(w);  // drops whatever it was doing; carried goods go into the post's stock
    w.post = bi;
    w.idle = 0;
    b.staff += 1;
    return true;
}

// Fills ordered slots that are still empty (nobody was free, a posted worker died, building just finished).
fill_slots :: ()
{
    for * b, bi: isl.buildings
    {
        if !b.alive || !b.built continue;
        while b.staff < b.want if !fill_slot(bi) break;
    }
}

// Puts carried goods into building b; leftovers stay in hand.
deliver :: (w: *Worker, b: *Building)
{
    r := w.carry_res;
    if !b.built || b.repairing
    {
        put := min(w.carry, b.need[r]);
        b.need[r] -= put;
        w.carry -= put;
    }
    // A built building under repair still accepts its normal goods (the dock keeps storing while the boat is fixed)
    if !b.built || w.carry == 0 return;
    if bdef(b).role == .STORAGE { b.stock[r] += w.carry; w.carry = 0; }
    else if bdef(b).role == .PROCESS && bdef(b).input[r] > 0 { b.input[r] += w.carry; w.carry = 0; }
}

// Hours until the storm head reaches row y (<= 0: it's there).
storm_eta :: (y: int) -> float
{
    speed := MAP_SIZE / STORM_APPROACH_HOURS;
    if !isl.storm_on return isl.storm_timer + (y + 0.5) / speed;
    tail, head := storm_band();
    return (y + 0.5 - head) / speed;
}

sheltered :: (w: *Worker) -> bool { return w.job.kind == .SHELTER && w.job.stage == 1 && w.job.b >= 0; }

// Storm near: drop everything and walk to the nearest home (house or dock). Stay inside until the storm ends.
// Caught outside longer than STORM_EXPOSE_HOURS: slowed for STORM_SLOW_HOURS. Returns true if the worker skips this tick.
worker_storm :: (w: *Worker) -> bool
{
    hour := 1.0 / TICKS_PER_HOUR;
    hiding := w.job.kind == .SHELTER;
    hide := ifx isl.storm_on && hiding then true else storm_eta(w.tile / MAP_SIZE) < STORM_HIDE_LEAD_HOURS;
    if hide && !hiding
    {
        release_job(w);
        bfs(w.tile);
        home, home_s := -1, -1;
        for * isl.buildings
        {
            if !it.alive || !it.built || bdef(it).housing == 0 continue;
            inside := 0;  // homes hold as many groups as their housing
            for o: isl.workers if o.job.kind == .SHELTER && o.job.b == it_index inside += 1;
            if inside >= bdef(it).housing continue;
            s := stand_tile(ti(it.x, it.y));
            if s >= 0 && (home_s < 0 || isl.dist[s] < isl.dist[home_s]) { home = it_index; home_s = s; }
        }
        w.job = .{kind = .SHELTER, b = home};
        if home >= 0 set_path(w, home_s);
    }
    if !hide && hiding release_job(w);  // storm over: back to work

    if in_wave(w.tile / MAP_SIZE) && isl.intensity[w.tile] > 0.001 && !sheltered(w)
    {
        w.exposed += hour;
        if w.exposed > STORM_EXPOSE_HOURS w.slow = STORM_SLOW_HOURS;
    }
    else w.exposed = 0;

    if w.slow <= 0 return false;
    w.slow -= hour;
    w.slow_acc += STORM_SLOW_SPEED;
    if w.slow_acc < 1 return true;
    w.slow_acc -= 1;
    return false;
}

worker_update :: (w: *Worker)
{
    if worker_storm(w) return;

    // Walking
    if w.path_i < w.path.count
    {
        next := w.path[w.path_i];
        if !passable(next) { release_job(w); return; }
        speed := WALK_TILES_PER_HOUR / TICKS_PER_HOUR;
        if is_road(w.tile) speed *= mod(.ROAD_SPEED);
        w.move += speed;
        if w.move >= 1
        {
            w.move -= 1;
            w.tile = next;
            w.path_i += 1;
            scouting := w.job.kind == .OPERATE && bld_defs[isl.buildings[w.job.b].kind].role == .SCOUT;
            if !scouting reveal(next);  // scouts reveal only their target tile
        }
        return;
    }

    j := *w.job;
    if j.kind == .NONE
    {
        w.idle -= 1.0 / TICKS_PER_HOUR;
        if w.idle > 0 return;
        ok := ifx w.post >= 0 then take_post(w) else find_job(w);
        if !ok w.idle = IDLE_RETRY_HOURS;
        return;
    }
    if j.kind == .SHELTER { j.stage = 1; return; }  // reached home (or nowhere to go): wait out the storm

    b := *isl.buildings[j.b];
    if j.kind == .HAUL
    {
        if j.stage == 0  // at source: pick up
        {
            src := *isl.buildings[j.src];
            take := min(j.n, src.stock[j.r]);
            src.stock[j.r] -= take;
            src.reserved[j.r] -= j.n;
            w.carry, w.carry_res = take, j.r;
            j.stage = 1;
            if take == 0 || !path_to_building(w, j.b) release_job(w);
        }
        else  // at destination
        {
            deliver(w, b);
            release_job(w);
        }
    }
    else if j.kind == .BUILD
    {
        b.work_left -= 1.0 / TICKS_PER_HOUR;
        if b.work_left <= 0
        {
            if b.demolishing finish_demolish(j.b); else finish_building(b);
            release_job(w);
        }
    }
    else if j.kind == .OPERATE
    {
        operate(w, b);
    }
}

operate :: (w: *Worker, b: *Building)
{
    j := *w.job;
    d := bdef(b);
    hour := 1.0 / TICKS_PER_HOUR;

    // At the building: drop carried goods (gathered output, or leftovers from before being posted); haulers take them on
    if j.stage == 0 && w.carry > 0 { b.stock[w.carry_res] += w.carry; w.carry = 0; }

    if d.role == .GATHER
    {
        if j.stage == 0  // at building: pick next tile
        {
            if !can_operate(b) { release_job(w); return; }
            bfs(w.tile);
            best, best_s := -1, -1;
            taken := false;  // some trees are left, just all claimed by other groups
            for y: b.y-d.radius..b.y+d.radius  for x: b.x-d.radius..b.x+d.radius
            {
                if !in_map(x, y) continue;
                i := ti(x, y);
                if isl.tiles[i] != d.gather || isl.amount[i] <= 0 || refused(i) continue;
                if d.gather == .TREE && !isl.chop[i] continue;
                if d.gather == .TREE && tile_taken(i) { taken = true; continue; }
                s := stand_tile(i, true);
                if s >= 0 && (best_s < 0 || isl.dist[s] < isl.dist[best_s]) { best = i; best_s = s; }
            }
            if best < 0 { if !taken b.depleted = true; release_job(w); return; }
            j.tile = best;
            j.timer = 0;
            j.stage = 1;
            set_path(w, best_s);
        }
        else if j.stage == 1  // working the tile
        {
            hours := d.work_hours;
            speed := 1.0;
            if d.gather == .TREE { hours = isl.biome.chop_hours; speed = mod(.CHOP_SPEED); }
            j.timer += hour * speed;
            if j.timer < hours return;
            take := min(cast(int) mod(.CARRY), isl.amount[j.tile]);
            isl.amount[j.tile] -= take;
            if isl.amount[j.tile] <= 0
            {
                // Felled tree or exhausted stone opens the view around it: itself and its 4 neighbours
                if isl.tiles[j.tile] == .TREE || isl.tiles[j.tile] == .STONE
                {
                    tx, ty := j.tile % MAP_SIZE, j.tile / MAP_SIZE;
                    isl.seen[j.tile] = true;
                    for k: 0..3 if in_map(tx + DX[k], ty + DY[k]) isl.seen[ti(tx + DX[k], ty + DY[k])] = true;
                }
                isl.tiles[j.tile] = .GROUND;
                isl.chop[j.tile] = false;
            }
            w.carry = take;
            for d.output if it > 0 w.carry_res = cast(Res) it_index;
            j.stage = 0;
            if !path_to_building(w, j.b) release_job(w);
        }
    }
    else if d.role == .FARM
    {
        if j.stage == 0  // pick the nearest field in range to sow (empty) or harvest (ripe)
        {
            if !can_operate(b) { release_job(w); return; }
            bfs(w.tile);
            f := farm_pick(b, w.tile, reach = true);
            if f < 0 { release_job(w); return; }
            j.tile = f;
            j.timer = 0;
            j.stage = 1;
            set_path(w, f);
        }
        else if j.stage == 1  // on the field
        {
            j.timer += hour;
            if j.timer < FIELD_WORK_HOURS return;
            j.stage = 0;
            fi := isl.bld[j.tile];
            if fi < 0 || isl.buildings[fi].kind != .FIELD return;  // field gone: pick another
            fb := *isl.buildings[fi];
            if fb.progress >= FARM_GROW_HOURS  // harvest, carry it to the farm
            {
                fb.progress = 0;
                w.carry = cast(int)(ifx isl.tiles[j.tile] == .FERTILE then FIELD_FERTILE_YIELD else FIELD_YIELD);
                w.carry_res = .FOOD;
                if !path_to_building(w, j.b) release_job(w);
            }
            else if fb.progress <= 0 fb.progress = 0.001;  // sown: grows on its own (island_hour)
        }
    }
    else if d.role == .PROCESS
    {
        if !can_operate(b) { release_job(w); return; }
        b.progress += hour;
        if b.progress < d.work_hours return;
        b.progress = 0;
        for d.input b.input[it_index] -= it;
        for d.output b.stock[it_index] += it;
        if b.kind == .SAWMILL b.stock[Res.PLANKS] += cast(int) mod(.PLANKS_PER_WOOD) - 1;
    }
    else if d.role == .SCOUT
    {
        if j.stage == 0  // at camp: rest, then head for the nearest reachable unseen tile in range
        {
            if !can_operate(b) { release_job(w); return; }
            j.timer += hour;
            if j.timer < d.work_hours return;
            j.timer = 0;
            bfs(w.tile, seen_only = true);
            best, best_s, best_d := -1, -1, 0.0;
            for y: b.y-d.radius..b.y+d.radius  for x: b.x-d.radius..b.x+d.radius
            {
                if !in_map(x, y) continue;
                i := ti(x, y);
                if isl.seen[i] || refused(i) continue;
                dd := cast(float)((x-b.x)*(x-b.x) + (y-b.y)*(y-b.y));
                if dd > cast(float)(d.radius * d.radius) continue;
                s := stand_tile(i, true);
                if s < 0 continue;
                dd += rand_float() * 6;  // jitter keeps the explored edge ragged
                if best < 0 || dd < best_d { best = i; best_s = s; best_d = dd; }
            }
            if best < 0 { b.depleted = true; release_job(w); return; }
            j.tile = best;
            j.stage = 1;
            set_path(w, best_s);
        }
        else if j.stage == 1  // reached the target: reveal just that tile and head back
        {
            isl.seen[j.tile] = true;
            j.stage = 2;
            if !path_to_building(w, j.b, seen_only = true) release_job(w);
        }
        else j.stage = 0;  // back at camp
    }
}

// Fields: progress 0 = empty (needs sowing), growing in between, >= FARM_GROW_HOURS = ripe (needs harvest).
// Nearest field within farm b's radius that needs a farmer and isn't claimed. reach: only fields reachable per the last bfs.
farm_pick :: (b: *Building, from: int, reach := false) -> int
{
    r := bdef(b).radius;
    fx, fy := from % MAP_SIZE, from / MAP_SIZE;
    best, best_d := -1, 0;
    for y: b.y-r..b.y+r  for x: b.x-r..b.x+r
    {
        if !in_map(x, y) continue;
        i := ti(x, y);
        fi := isl.bld[i];
        if fi < 0 continue;
        f := *isl.buildings[fi];
        if f.kind != .FIELD || !f.built || refused(i) continue;
        if f.progress > 0 && f.progress < FARM_GROW_HOURS continue;  // growing
        if tile_taken(i) || (reach && isl.dist[i] < 0) continue;
        dd := abs(x - fx) + abs(y - fy);
        if f.progress >= FARM_GROW_HOURS dd -= 100;  // harvest before sowing
        if best < 0 || dd < best_d { best = i; best_d = dd; }
    }
    return best;
}

// Another worker is already walking to or working this tile (one group per tree / field).
tile_taken :: (i: int) -> bool
{
    for isl.workers if it.job.kind == .OPERATE && it.job.stage == 1 && it.job.tile == i return true;
    return false;
}

crop_mult :: (tier: int) -> float
{
    if tier >= cast(int) mod(.CROP_DIE_TIER) return 0;
    if tier >= 2 return CROP_HARDY_MULT;
    if tier == 1 return CROP_T1_MULT;
    return 1;
}

// ---------- Ticks ----------

island_days :: () -> float { return cast(float) isl.ticks / (TICKS_PER_HOUR * HOURS_PER_DAY); }

island_tick :: ()
{
    for * isl.workers worker_update(it);
    isl.ticks += 1;
    storm_tick();
    if isl.ticks % TICKS_PER_HOUR == 0 island_hour();
    if isl.ticks % (TICKS_PER_HOUR * HOURS_PER_DAY) == 0 island_day();
}

// When a storm ends, empty ground may sprout a sapling or turn fertile.
storm_regrowth :: ()
{
    for i: 0..N-1
    {
        if isl.tiles[i] != .GROUND || isl.bld[i] >= 0 || isl.sapling[i] > 0 continue;
        r := rand_float();
        if r < SAPLING_CHANCE isl.sapling[i] = 0.001;
        else if r < SAPLING_CHANCE + FERTILE_CHANCE isl.tiles[i] = .FERTILE;
    }
}

// Saplings grow hourly; one that is built over or no longer on plain ground is gone. Grown ones become trees.
saplings_grow :: ()
{
    for i: 0..N-1
    {
        if isl.sapling[i] <= 0 continue;
        if isl.tiles[i] != .GROUND || isl.bld[i] >= 0 { isl.sapling[i] = 0; continue; }
        isl.sapling[i] += 1;
        if isl.sapling[i] < SAPLING_GROW_HOURS continue;
        isl.sapling[i] = 0;
        isl.tiles[i] = .TREE;
        isl.amount[i] = isl.biome.wood_per_tree;
        isl.chop[i] = false;
    }
}

island_hour :: ()
{
    saplings_grow();  // before storm_update: new trees give shelter
    storm_update();
    fill_slots();
    for * isl.buildings  // sown fields grow on their own, slower in storm
        if it.alive && it.kind == .FIELD && it.progress > 0 && it.progress < FARM_GROW_HOURS
            it.progress += crop_mult(storm_tier(ti(it.x, it.y)));
    if isl.forced isl.grace -= 1;
}

island_day :: ()
{
    isl.days += 1;

    // Eating: workers are fed in order, the rest go hungry
    fpw := mod(.FOOD_PER_WORKER);
    food := storage_total(.FOOD);
    fed := min(isl.workers.count, cast(int)(cast(float) food / fpw));
    storage_take(.FOOD, cast(int) ceil(cast(float) fed * fpw));
    i := 0;
    while i < isl.workers.count
    {
        w := *isl.workers[i];
        if i < fed w.hunger = 0; else w.hunger += 1;
        if w.hunger >= STARVE_DAYS
        {
            unpost(w);
            release_job(w);
            array_free(w.path);
            array_ordered_remove_by_index(*isl.workers, i);
            continue;
        }
        i += 1;
    }

    for * isl.buildings it.depleted = false;

    // PLACEHOLDER recruiting
    isl.recruit_days += 1;
    if isl.recruit_days >= RECRUIT_INTERVAL_DAYS
    {
        isl.recruit_days = 0;
        if storage_total(.FOOD) > RECRUIT_FOOD_MIN
            for 1..RECRUIT_AMOUNT if isl.workers.count < housing() add_worker();
    }

    array_add(*isl.food_curve, storage_total(.FOOD));
    isl.peak_pop = max(isl.peak_pop, isl.workers.count);
}

// ---------- Commands from UI ----------

cmd_place :: (kind: Bld, x: int, y: int) -> bool
{
    if !can_place(kind, x, y) return false;
    if isl.bld[ti(x, y)] >= 0 upgrade_wall(isl.bld[ti(x, y)], kind);
    else place_building(kind, x, y);
    return true;
}

// Unfinished: everything delivered so far. Finished: DEMOLISH_REFUND of the cost. Plus stored/buffered goods.
demolish_refund :: (b: *Building) -> Stock
{
    s: Stock;
    for bdef(b).cost s[it_index] = ifx b.built then cast(int)(cast(float) it * DEMOLISH_REFUND) else it - b.need[it_index];
    for * s it.* += b.stock[it_index] + b.input[it_index];
    return s;
}

wreck_fx: [..]int;  // tiles where a building was just wrecked; the UI turns them into dust bursts (not saved)

// Storm destroyed it: it becomes rubble holding RUBBLE_SALVAGE % of its build cost, cleared by demolishing
// (which takes as long as the building took to build). Anything it stored is lost.
wreck_building :: (bi: int)
{
    b := *isl.buildings[bi];
    for * isl.workers
    {
        if it.job.b == bi || it.job.src == bi release_job(it);
        if it.post == bi it.post = -1;
    }
    salvage: Stock;
    for bdef(b).cost salvage[it_index] = (ifx b.built then it else it - b.need[it_index]) * RUBBLE_SALVAGE / 100;  // site: of what was delivered; rounds down
    clear_hours := ifx b.built then bdef(b).build_hours else bdef(b).build_hours - b.work_left;  // site: time spent on it
    empty: Stock;
    b.was = b.kind;
    b.kind = .RUBBLE;
    b.built, b.repairing, b.demolishing = true, false, false;
    b.hp, b.work_left = 0, 0;
    b.progress = max(clear_hours, 0.1);  // rubble: hours to clear it
    b.stock = salvage;
    b.input, b.need, b.reserved, b.incoming = empty, empty, empty, empty;
    b.staff, b.want, b.operators, b.builders = 0, 0, 0, 0;
    array_add(*wreck_fx, ti(b.x, b.y));
    storm_update();  // its shelter is gone
}

// Teardown time: as long as the building took to build (rubble: as long as the wrecked building or site took).
demolish_hours :: (b: *Building) -> float
{
    return ifx b.kind == .RUBBLE then b.progress else bdef(b).build_hours;
}

// Order a teardown: workers and deliveries are released, and a builder works for as long as the building took
// to build (an unfinished one: as long as was already spent on it). The refund is held in stock until then.
cmd_demolish :: (bi: int)
{
    b := *isl.buildings[bi];
    if b.kind == .DOCK || b.demolishing return;
    refund := demolish_refund(b);
    hours := ifx b.built then demolish_hours(b) else bdef(b).build_hours - b.work_left;
    for * isl.workers
    {
        if it.job.b == bi || it.job.src == bi release_job(it);
        if it.post == bi { it.post = -1; }
    }
    b.staff, b.want = 0, 0;
    b.demolishing = true;
    b.repairing = false;
    b.stock = refund;
    empty: Stock;
    b.input, b.need, b.reserved, b.incoming = empty, empty, empty, empty;
    b.work_left = max(hours, 0.1);
}

finish_demolish :: (bi: int)
{
    b := *isl.buildings[bi];
    refund := b.stock;
    destroy_building(bi);

    // Refund goes straight into the nearest storage (the dock always exists)
    best, best_d := 0, -1;
    for isl.buildings
    {
        if !it.alive || !it.built || bdef(*it).role != .STORAGE continue;
        d := abs(it.x - b.x) + abs(it.y - b.y);
        if best_d < 0 || d < best_d { best = it_index; best_d = d; }
    }
    for refund isl.buildings[best].stock[it_index] += it;
}

// Player orders n slots of building bi filled: extra posted workers are released, missing ones fetched now.
cmd_set_slots :: (bi: int, n: int)
{
    b := *isl.buildings[bi];
    b.want = clamp(n, 0, bdef(b).slots);
    for * isl.workers if b.staff > b.want && it.post == bi unpost(it);
    fill_slots();
}

cmd_set_priority :: (bi: int, p: int)
{
    isl.buildings[bi].priority = clamp(p, 0, 2);
}

cmd_adjust_limit :: (r: Res, delta: int)
{
    run.limit[r] = max(0, run.limit[r] + delta);
}

cmd_mark_chop ::(x: int, y: int, on: bool)
{
    i := ti(x, y);
    if isl.tiles[i] != .TREE || !visible(i) return;
    isl.chop[i] = on;
    if on for * isl.buildings if it.depleted && bdef(it).gather == .TREE it.depleted = false;
}
