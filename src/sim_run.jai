// Run simulation: global clock, modifiers, boat, departure, route map, research, travel, win/loss.

Phase :: enum s32 { TITLE; ISLAND; LOADOUT; PLAN; SAILING; END; }
NodeKind :: enum s32 { SEA; CURRENT; ISLET; ISLAND; }
NODE_NAMES :: string.["Open sea", "Current", "Islet", "Island"];
MAX_NODES :: 4;

Node :: struct
{
    kind: NodeKind;
    days: float;
    next: [MAX_NODES]bool;   // edges to next layer
    biome: int;              // destination preview
    tree_mult: float;
    food_mult: float;
}

Route :: struct
{
    layer_count: int;        // last layer = destination islands
    counts: [ROUTE_MAX_LAYERS]int;
    nodes: [ROUTE_MAX_LAYERS][MAX_NODES]Node;
    chosen: [ROUTE_MAX_LAYERS]int;
}

Run :: struct
{
    phase: Phase;
    seed: u64;
    rng: u64;
    endless: bool;
    hours: float64;          // global clock: island + travel
    mods: [MOD_COUNT]float;
    upgrade_level: [UPGRADES.count]int;
    limit: Stock;            // industry stops when stored output reaches this
    researched: [TECHS.count]bool;
    progress: [TECHS.count]float;
    pool: [..]int;
    queue: [..]int;
    crew: int;               // boat contents while departing/travelling
    cargo: Stock;
    hunger: int;
    route: Route;
    leg: int;
    leg_left: float;
    islands: int;
    won: bool;
    stranded: bool;          // lost because the boat was wrecked when forced to leave
    log: string;             // telemetry csv
}

run: Run;

TELEMETRY_FILE :: "telemetry.csv";

// ---------- RNG (xorshift, one per run) ----------

rand_u64 :: () -> u64
{
    x := run.rng;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    run.rng = x;
    return x;
}
rand_int   :: (lo: int, hi: int) -> int { return lo + cast(int)(rand_u64() % cast(u64)(hi - lo + 1)); }
rand_float :: () -> float { return cast(float)(rand_u64() % 1000000) / 1000000.0; }
rand_range :: (lo: float, hi: float) -> float { return lo + (hi - lo) * rand_float(); }

// ---------- Helpers ----------

mod :: (m: Mod) -> float { return run.mods[m]; }
apply_mod :: (m: Mod, add: float, mul: float) { run.mods[m] = (run.mods[m] + add) * mul; }

month :: () -> int { return cast(int)(run.hours / (HOURS_PER_DAY * DAYS_PER_MONTH)); }
day_of_month :: () -> int { return cast(int)(run.hours / HOURS_PER_DAY) % DAYS_PER_MONTH + 1; }

crew_slot :: () -> int { return max(1, cast(int) mod(.CREW_SLOT)); }
goods_per_unit :: () -> int { return cast(int) mod(.GOODS_PER_UNIT); }
boat_capacity :: () -> int { return cast(int) mod(.BOAT_CAPACITY); }

// ---------- Run flow ----------

run_start :: (seed: u64, endless: bool)
{
    array_free(run.pool);
    array_free(run.queue);
    free(run.log);
    run = .{};
    run.seed = seed;
    run.rng = seed * 2654435761 + 1;
    run.endless = endless;
    run.islands = 1;
    for * run.limit it.* = PRODUCE_LIMIT;
    run.log = sprint("seed %\nisland,days,peak_pop,dock_tier,crew,wood,stone,food,planks,tools,parts,food_curve", seed);
    mod_defaults(*run.mods);
    island_generate(BIOMES[0], 1, 1, START_CREW, res(wood=START_WOOD, food=START_FOOD));
    run.phase = .ISLAND;
}

run_tick :: ()
{
    island_tick();
    run.hours += 1.0 / TICKS_PER_HOUR;
    check_end(isl.workers.count);
    if run.phase == .ISLAND && isl.forced && isl.grace <= 0
    {
        if boat_wrecked() { run.won = false; run.stranded = true; run.phase = .END; return; }
        begin_departure();
        confirm_loadout();
    }
}

check_end :: (crew: int)
{
    if crew <= 0 { run.won = false; run.phase = .END; }
    else if !run.endless && month() >= MONTHS_TO_WIN { run.won = true; run.phase = .END; }
}

// ---------- Boat upgrades ----------

upgrade_cost :: (u: int) -> Stock
{
    c := UPGRADES[u].cost;
    mult := cast(float)(run.upgrade_level[u] + 1);
    if UPGRADES[u].mod == .BOAT_CAPACITY mult *= mod(.HULL_COST_MULT);
    for * c it.* = cast(int) ceil(cast(float) it.* * mult);
    return c;
}

can_afford :: (cost: Stock) -> bool
{
    for cost if storage_total(cast(Res) it_index) < it return false;
    return true;
}

HULL_UPGRADE :: 0;  // index in UPGRADES that lengthens the deck

deck_length :: () -> int
{
    return min(DECK_MAX_LENGTH, DECK_START_LENGTH + DECK_LENGTH_STEP * run.upgrade_level[HULL_UPGRADE]);
}

upgrade_maxed :: (u: int) -> bool { return u == HULL_UPGRADE && deck_length() >= DECK_MAX_LENGTH; }

cmd_buy_upgrade :: (u: int)
{
    cost := upgrade_cost(u);
    if upgrade_maxed(u) || !can_afford(cost) return;
    for cost storage_take(cast(Res) it_index, it);
    apply_mod(UPGRADES[u].mod, UPGRADES[u].add, UPGRADES[u].mul);
    run.upgrade_level[u] += 1;
}

// ---------- Departure & loadout ----------

begin_departure :: ()
{
    route_generate();
    pool_generate();
    auto_loadout();
    run.phase = .LOADOUT;
}

loadout_units :: () -> int
{
    u := run.crew * crew_slot();
    for run.cargo u += (it + goods_per_unit() - 1) / goods_per_unit();
    return u;
}

// Most crew that still fits food for the longest route, then food, then most valuable goods.
auto_loadout :: ()
{
    _, hi := route_extremes();
    run.cargo = res();
    run.crew = min(isl.workers.count, boat_capacity() / crew_slot());
    while run.crew > 1
    {
        need := cast(int) ceil(hi * cast(float) run.crew * mod(.FOOD_PER_WORKER));
        run.cargo[Res.FOOD] = min(storage_total(.FOOD), need);
        if loadout_units() <= boat_capacity() break;
        run.crew -= 1;
    }
    run.cargo = res();
    ORDER :: Res.[.FOOD, .PARTS, .TOOLS, .PLANKS, .STONE, .WOOD];
    for r: ORDER
    {
        free_units := boat_capacity() - loadout_units();
        run.cargo[r] = min(storage_total(r), free_units * goods_per_unit());
    }
}

// what < 0 adjusts crew, otherwise resource index. delta is in boat units.
cmd_loadout_adjust :: (what: int, delta: int)
{
    if what < 0
    {
        n := clamp(run.crew + delta, 0, isl.workers.count);
        old := run.crew;
        run.crew = n;
        if loadout_units() > boat_capacity() run.crew = old;
        return;
    }
    old := run.cargo[what];
    run.cargo[what] = clamp(old + delta * goods_per_unit(), 0, storage_total(cast(Res) what));
    if loadout_units() > boat_capacity() run.cargo[what] = old;
}

cmd_cancel_departure :: () { if !isl.forced || isl.grace > 0 run.phase = .ISLAND; }

confirm_loadout :: ()
{
    line := tprint("%,%,%,%,%", run.islands, isl.days, isl.peak_pop, isl.tier[isl.dock_tile], run.crew);
    for run.cargo line = tprint("%,%", line, it);
    line = tprint("%,", line);
    for isl.food_curve line = tprint("% %", line, it);
    old := run.log;
    run.log = sprint("%\n%", old, line);
    free(old);
    write_entire_file(TELEMETRY_FILE, run.log);

    run.hunger = 0;
    run.phase = .PLAN;
    check_end(run.crew);
}

// ---------- Route map ----------

route_generate :: ()
{
    r := *run.route;
    r.layer_count = rand_int(ROUTE_MIN_LAYERS, ROUTE_MAX_LAYERS);
    harsh_chance := cast(float) month() / MONTHS_TO_WIN;
    for l: 0..r.layer_count-1
    {
        last := l == r.layer_count - 1;
        r.counts[l] = ifx last then rand_int(2, 3) else rand_int(2, MAX_NODES);
        r.chosen[l] = -1;
        for k: 0..r.counts[l]-1
        {
            n := *r.nodes[l][k];
            n.* = .{};
            if last
            {
                n.kind = .ISLAND;
                n.biome = ifx rand_float() < harsh_chance then 1 else 0;
                n.tree_mult = rand_range(0.8, 1.2);
                n.food_mult = rand_range(0.7, 1.3);
                continue;
            }
            roll := rand_int(0, 3);
            n.kind = ifx roll == 0 then .CURRENT else ifx roll == 1 then .ISLET else .SEA;
            n.days = ifx n.kind == .CURRENT then CURRENT_DAYS else ifx n.kind == .ISLET then ISLET_DAYS else SEA_DAYS;
        }
    }
    // Edges: proportional link + random neighbour, then make sure every node is reachable.
    for l: 0..r.layer_count-2
    {
        c, cn := r.counts[l], r.counts[l+1];
        for k: 0..c-1
        {
            t := k * (cn - 1) / max(1, c - 1);
            r.nodes[l][k].next[t] = true;
            side := t + rand_int(-1, 1);
            if side >= 0 && side < cn r.nodes[l][k].next[side] = true;
        }
        for m: 0..cn-1
        {
            linked := false;
            for k: 0..c-1 if r.nodes[l][k].next[m] linked = true;
            if !linked r.nodes[l][m * (c - 1) / max(1, cn - 1)].next[m] = true;
        }
    }
}

route_complete :: () -> bool { return run.route.chosen[run.route.layer_count - 1] >= 0; }

route_days :: () -> float
{
    r := *run.route;
    d := 0.0;
    for l: 0..r.layer_count-2 if r.chosen[l] >= 0 d += r.nodes[l][r.chosen[l]].days;
    return d * mod(.SAIL_MULT);
}

// Shortest and longest possible trip in days.
route_extremes :: () -> float, float
{
    r := *run.route;
    lo, hi: [MAX_NODES]float;   // best from each node of the layer below
    for < l: 0..r.layer_count-2
    {
        nlo, nhi: [MAX_NODES]float;
        for k: 0..r.counts[l]-1
        {
            n := *r.nodes[l][k];
            nlo[k], nhi[k] = 1000, 0;
            for m: 0..r.counts[l+1]-1 if n.next[m]
            {
                nlo[k] = min(nlo[k], n.days + lo[m]);
                nhi[k] = max(nhi[k], n.days + hi[m]);
            }
        }
        lo, hi = nlo, nhi;
    }
    mn, mx := 1000.0, 0.0;
    for k: 0..r.counts[0]-1 { mn = min(mn, lo[k]); mx = max(mx, hi[k]); }
    return mn * mod(.SAIL_MULT), mx * mod(.SAIL_MULT);
}

node_selectable :: (l: int, k: int) -> bool
{
    r := *run.route;
    if l == 0 return true;
    p := r.chosen[l-1];
    return p >= 0 && r.nodes[l-1][p].next[k];
}

cmd_choose_node :: (l: int, k: int)
{
    if !node_selectable(l, k) return;
    run.route.chosen[l] = k;
    for l+1..run.route.layer_count-1 run.route.chosen[it] = -1;
    if queue_cost() > research_budget() array_reset(*run.queue);
}

// ---------- Research ----------

pool_generate :: ()
{
    array_reset(*run.pool);
    array_reset(*run.queue);
    for TECHS if !run.researched[it_index] array_add(*run.pool, it_index);
    for < i: 1..run.pool.count-1 swap(*run.pool[i], *run.pool[rand_int(0, i)]);
    if run.pool.count > POOL_SIZE run.pool.count = POOL_SIZE;
}

tech_remaining :: (t: int) -> float { return TECHS[t].cost - run.progress[t]; }

research_budget :: () -> float { return cast(float) run.crew * mod(.LAB_RATE) * route_days(); }

queue_cost :: () -> float
{
    c := 0.0;
    for run.queue c += tech_remaining(it);
    return c;
}

cmd_toggle_tech :: (t: int)
{
    found, i := array_find(run.queue, t);
    if found { array_ordered_remove_by_index(*run.queue, i); return; }
    if queue_cost() + tech_remaining(t) <= research_budget() array_add(*run.queue, t);
}

// ---------- Travel ----------

cmd_set_sail :: ()
{
    if !route_complete() return;
    run.leg = 0;
    enter_leg();
    run.phase = .SAILING;
}

enter_leg :: ()
{
    n := *run.route.nodes[run.leg][run.route.chosen[run.leg]];
    run.leg_left = n.days * mod(.SAIL_MULT);
    if n.kind == .ISLET run.cargo[Res.FOOD] += ISLET_FOOD;
}

// One day (or the remaining fraction of a leg) at sea.
sail_step :: ()
{
    step := min(1.0, run.leg_left);

    // Eat
    need := cast(float) run.crew * mod(.FOOD_PER_WORKER) * step;
    if cast(float) run.cargo[Res.FOOD] >= need
    {
        run.cargo[Res.FOOD] -= cast(int) ceil(need);
        run.cargo[Res.FOOD] = max(0, run.cargo[Res.FOOD]);
        run.hunger = 0;
    }
    else
    {
        fed := cast(int)(cast(float) run.cargo[Res.FOOD] / (mod(.FOOD_PER_WORKER) * step));
        run.cargo[Res.FOOD] = 0;
        run.hunger += 1;
        if run.hunger >= STARVE_DAYS run.crew = fed;
    }

    // Research queued techs in order
    points := cast(float) run.crew * mod(.LAB_RATE) * step;
    while points > 0 && run.queue.count > 0
    {
        t := run.queue[0];
        use := min(points, tech_remaining(t));
        run.progress[t] += use;
        points -= use;
        if tech_remaining(t) <= 0.001
        {
            run.researched[t] = true;
            apply_mod(TECHS[t].mod, TECHS[t].add, TECHS[t].mul);
            array_ordered_remove_by_index(*run.queue, 0);
        }
    }

    run.hours += HOURS_PER_DAY * step;
    run.leg_left -= step;
    if run.leg_left <= 0.001
    {
        run.leg += 1;
        if run.leg == run.route.layer_count - 1 arrive();
        else enter_leg();
    }
    check_end(run.crew);
}

arrive :: ()
{
    n := *run.route.nodes[run.leg][run.route.chosen[run.leg]];
    island_generate(BIOMES[n.biome], n.tree_mult, n.food_mult, run.crew, run.cargo);
    for * isl.workers it.hunger = run.hunger;  // hunger carries over from sea
    run.islands += 1;
    run.phase = .ISLAND;
}
