// Title, loadout, travel (route + research) and end screens.

title_screen :: ()
{
    cx := g.sw / 2 - 250;
    text(cx, 200, "STORMBOUND", 60, rl.YELLOW);
    text(cx, 290, "Roguelite city builder prototype", 22);
    text(cx, 360, tprint("Seed: %   (R = new seed)", g.seed), 22);
    text(cx, 395, tprint("Mode: %   (E = toggle)", ifx g.endless then "Endless" else tprint("Survive % months", MONTHS_TO_WIN)), 22);
    text(cx, 450, "Press ENTER to start", 26, rl.GREEN);
    if rl.IsKeyPressed(.KEY_R) g.seed = new_seed();
    if rl.IsKeyPressed(.KEY_E) g.endless = !g.endless;
    if rl.IsKeyPressed(.KEY_ENTER) run_start(g.seed, g.endless);
}

end_screen :: ()
{
    cx := g.sw / 2 - 250;
    title := ifx run.won then "YOU SURVIVED THE STORM SEASON" else ifx run.stranded then "THE STORM WRECKED YOUR BOAT" else "YOUR CREW IS GONE";
    text(cx, 200, title, 40, ifx run.won then rl.GREEN else rl.RED);
    text(cx, 280, tprint("Months survived: %", f1(cast(float)(run.hours / (HOURS_PER_DAY * DAYS_PER_MONTH)))), 24);
    text(cx, 315, tprint("Islands settled: %", run.islands), 24);
    text(cx, 350, tprint("Telemetry written to %", TELEMETRY_FILE), 20, COL_DIM);
    text(cx, 410, "Press ENTER for title screen", 24, rl.GREEN);
    if rl.IsKeyPressed(.KEY_ENTER) { g.seed = new_seed(); run.phase = .TITLE; }
}

loadout_screen :: ()
{
    x, y := g.sw / 2 - 300, 120.0;
    panel(rect(x - 20, y - 20, 640, 620));
    text(x, y, "Departure loadout", 32, rl.YELLOW); y += 50;
    text(x, y, tprint("Boat: % / % units used (crew % units each, % goods per unit)", loadout_units(), boat_capacity(), crew_slot(), goods_per_unit()), 18); y += 36;

    row :: (label: string, have: int, total: int, what: int) #expand
    {
        text(`x, `y + 4, tprint("%: % / %", label, have, total), 22);
        if button(rect(`x + 330, `y, 50, 30), " -") cmd_loadout_adjust(what, -1);
        if button(rect(`x + 390, `y, 50, 30), " +") cmd_loadout_adjust(what, 1);
        `y += 40;
    }
    row("Crew", run.crew, isl.workers.count, -1);
    for r: 0..RES_COUNT-1 row(RES_NAMES[r], run.cargo[r], storage_total(cast(Res) r), r);

    lo, hi := route_extremes();
    fpw := mod(.FOOD_PER_WORKER) * run.crew;
    y += 10;
    text(x, y, tprint("Trip: % to % days. Food needed: % to %", f1(lo), f1(hi), cast(int) ceil(lo * fpw), cast(int) ceil(hi * fpw)), 20); y += 28;
    text(x, y, "Workers left behind are lost.", 18, COL_DIM); y += 40;

    if button(rect(x, y, 200, 40), "Set out", size = 22) confirm_loadout();
    if !isl.forced && button(rect(x + 220, y, 200, 40), "Stay", size = 22) cmd_cancel_departure();
}

// Route map + research pool side by side. Also shown while sailing.
travel_screen :: ()
{
    sailing := run.phase == .SAILING;
    r := *run.route;
    map_x, map_y, map_w, map_h := 40.0, 90.0, g.sw * 0.55, g.sh - 200;
    panel(rect(map_x - 20, map_y - 50, map_w + 40, map_h + 100));
    text(map_x, map_y - 40, ifx sailing then "At sea..." else "Pick a route (left to right)", 26, rl.YELLOW);

    col_w := map_w / r.layer_count;
    node_pos :: (l: int, k: int) -> rl.Rectangle #expand
    {
        h := `map_h / `r.counts[l];
        return rect(`map_x + cast(float) l * `col_w, `map_y + cast(float) k * h + h / 2 - 40, `col_w - 40, 80);
    }

    // Edges
    for l: 0..r.layer_count-2  for k: 0..r.counts[l]-1  for m: 0..r.counts[l+1]-1
    {
        if !r.nodes[l][k].next[m] continue;
        a, b := node_pos(l, k), node_pos(l + 1, m);
        on := r.chosen[l] == k && r.chosen[l+1] == m;
        rl.DrawLineEx(.{a.x + a.width, a.y + 40}, .{b.x, b.y + 40}, ifx on then 4.0 else 1.0, ifx on then rl.YELLOW else COL_DIM);
    }

    // Nodes
    for l: 0..r.layer_count-1  for k: 0..r.counts[l]-1
    {
        n := *r.nodes[l][k];
        nr := node_pos(l, k);
        label := tprint("% (% d)", NODE_NAMES[n.kind], f1(n.days * mod(.SAIL_MULT)));
        if n.kind == .ISLAND label = BIOMES[n.biome].name;
        here := sailing && run.leg == l;
        if button(nr, label, !sailing && node_selectable(l, k), r.chosen[l] == k || here) cmd_choose_node(l, k);
        if n.kind == .ISLAND
            text(nr.x + 6, nr.y + 50, tprint("trees x% food x%", f1(n.tree_mult), f1(n.food_mult)), 16);
        if n.kind == .ISLET text(nr.x + 6, nr.y + 50, tprint("+% food", ISLET_FOOD), 16);
    }

    // Research + boat status
    x, y := map_x + map_w + 60, 40.0;
    panel(rect(x - 20, y, g.sw - x, g.sh - 80));
    y += 10;
    text(x, y, "Research", 26, rl.YELLOW); y += 36;
    text(x, y, tprint("Crew %  Food %  Trip % days (needs % food)", run.crew, run.cargo[Res.FOOD], f1(route_days()), cast(int) ceil(route_days() * cast(float) run.crew * mod(.FOOD_PER_WORKER))), 20); y += 26;
    text(x, y, tprint("Budget % (crew x lab x days), queued %", f1(research_budget()), f1(queue_cost())), 20); y += 26;
    if sailing text(x, y, tprint("Leg %, % days left on leg", run.leg + 1, f1(run.leg_left)), 20, rl.GREEN);
    if run.hunger > 0 text(x + 300, y, tprint("STARVING (% days)", run.hunger), 20, rl.RED);
    y += 34;

    for t: run.pool
    {
        found, qi := array_find(run.queue, t);
        label := tprint("% - % (% left)", TECHS[t].name, cast(int) TECHS[t].cost, cast(int) tech_remaining(t));
        if run.researched[t] label = tprint("% - DONE", TECHS[t].name);
        else if found label = tprint("[%] %", qi + 1, label);
        if button(rect(x, y, 420, 32), label, !sailing && !run.researched[t], found) cmd_toggle_tech(t);
        y += 38;
    }
    y += 20;
    if !sailing && button(rect(x, y, 200, 44), "Set sail", route_complete(), size = 24) cmd_set_sail();
}
