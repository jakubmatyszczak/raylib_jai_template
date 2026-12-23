// Hot-reloaded gameplay parameters. params.txt in the working dir: one "NAME value" per line, '#' starts a comment.
// The file is checked once a second; edits apply immediately. A missing file is written with the current values.
// To expose a parameter: make it a float variable (:=) in config.jai and add it to params_init.

PARAMS_FILE :: "params.txt";

Param :: struct
{
    name: string;
    p:    *float;
    note: string;
    min:  float;
    header: string;  // section title written above it
    seen: bool;      // present in the file at the last load
}

params: [..] Param;
params_text: string;      // last file contents seen
params_check_t: float64 = -100; // GetTime of the last check

params_init :: ()
{
    add :: (name: string, p: *float, note: string, min := 0.0, header := "") { array_add(*params, .{name, p, note, min, header, false}); }
    add("STORM_GAP_MIN_DAYS", *STORM_GAP_MIN_DAYS, "calm days between storms, minimum", header = "Storm");
    add("STORM_GAP_MAX_DAYS", *STORM_GAP_MAX_DAYS, "calm days between storms, maximum");
    add("STORM_APPROACH_HOURS", *STORM_APPROACH_HOURS, "hours for the storm head to sweep the island (tail leaves at the same speed)", 0.1);
    add("STORM_ENGULF_HOURS",   *STORM_ENGULF_HOURS,   "hours the whole island stays engulfed");
    add("STORM_HIDE_LEAD_HOURS", *STORM_HIDE_LEAD_HOURS, "workers head home when the storm is this many hours away; out when it ends", header = "Workers in storms");
    add("STORM_EXPOSE_HOURS",    *STORM_EXPOSE_HOURS,    "hours caught in the storm before a worker is worn out");
    add("STORM_SLOW_HOURS",      *STORM_SLOW_HOURS,      "how long a worn-out worker stays slowed (drawn yellow)");
    add("STORM_SLOW_SPEED",      *STORM_SLOW_SPEED,      "speed of a worn-out worker, walking and working (0.5 = half)", 0.05);
    add("TREE_RESIST",           *TREE_RESIST,           "storm tiers a tree cuts on the tile behind it (then /2, /4, /8 further down)", header = "Wind shelter");
    add("ROCK_RESIST",           *ROCK_RESIST,           "same for a stone deposit");
    add("SMALL_RESIST",          *SMALL_RESIST,          "same for house, woodcutter, quarry, forager, farm");
    add("BIG_RESIST",            *BIG_RESIST,            "same for dock, storehouse, sawmill, workshop, shipwright");
    add("CAMP_RESIST",           *CAMP_RESIST,           "same for a camp (walls cut their tier, roads and fields nothing)");
    add("CALM_WIND",             *CALM_WIND,             "wind left below this share of tier 1 is harmless");
    add("WALL_HP_MARGIN",        *WALL_HP_MARGIN,        "wall hp as a multiple of the damage of the strongest storm of its tier (>1 survives)", 0.1, header = "Walls");
    add("SAPLING_CHANCE",     *SAPLING_CHANCE,     "chance an empty ground tile sprouts a sapling when a storm ends", header = "Regrowth");
    add("FERTILE_CHANCE",     *FERTILE_CHANCE,     "chance an empty ground tile turns fertile when a storm ends");
    add("SAPLING_GROW_HOURS", *SAPLING_GROW_HOURS, "hours for a sapling to become a tree", 1);
    add("FARM_GROW_HOURS",    *FARM_GROW_HOURS,    "hours for a sown field to ripen (slower in storm)", 0.1, header = "Farming");
    add("FIELD_WORK_HOURS",   *FIELD_WORK_HOURS,   "farmer hours to sow or harvest one field");
    add("FIELD_YIELD",        *FIELD_YIELD,        "food per harvest on plain ground (whole units)");
    add("FIELD_FERTILE_YIELD",*FIELD_FERTILE_YIELD,"food per harvest on fertile soil (whole units)");
    add("CROP_T1_MULT",       *CROP_T1_MULT,       "field growth speed at storm tier 1 (1 = normal)");
    add("CROP_HARDY_MULT",    *CROP_HARDY_MULT,    "field growth speed at tier 2 with Hardy crops");
}

params_write :: ()
{
    sb: String_Builder;
    append(*sb, "# Stormbound gameplay parameters. Saved edits apply in game within a second.\n");
    append(*sb, "# Delete this file to get the defaults back.\n");
    for params
    {
        if it.header print_to_builder(*sb, "\n# --- % ---\n", it.header);
        print_to_builder(*sb, "% %  # %\n", it.name, formatFloat(it.p.*, trailing_width = 2), it.note);
    }
    free(params_text);
    params_text = builder_to_string(*sb);
    write_entire_file(PARAMS_FILE, params_text);
}

// Applies "NAME value" lines. Returns false if any line wasn't understood (details go to the console).
params_apply :: (text: string) -> bool
{
    ok := true;
    for * params it.seen = false;
    for line: split(text, "\n",, allocator = temp)
    {
        s := line;
        hash := find_index_from_left(s, #char "#");
        if hash >= 0 s.count = hash;
        s = trim(s);
        if !s continue;

        name := s;
        while name.count && name[name.count - 1] != #char " " && name[name.count - 1] != #char "\t" name.count -= 1;  // up to last blank
        value := trim(slice(s, name.count, s.count - name.count));
        name = trim(name);
        v, got := string_to_float(value);

        found := false;
        for * params if it.name == name { found = true; it.seen = true; if got it.p.* = max(v, it.min); }
        if !found || !got { ok = false; print("params.txt: can't use line '%'\n", line); }
    }
    if STORM_GAP_MAX_DAYS < STORM_GAP_MIN_DAYS STORM_GAP_MAX_DAYS = STORM_GAP_MIN_DAYS;
    wall_hp_update();  // derived from WALL_HP_MARGIN
    if isl.buildings.count storm_update();  // shelter values may have changed (only once an island exists)
    return ok;
}

// Call every frame; reads the file once a second and applies it when its contents change.
params_poll :: ()
{
    now := rl.GetTime();
    if now - params_check_t < 1 return;
    first := params_check_t < 0;
    params_check_t = now;

    text, read := read_entire_file(PARAMS_FILE, log_errors = false);
    if !read { params_write(); return; }
    if text == params_text { free(text); return; }
    free(params_text);
    params_text = text;
    ok := params_apply(text);
    for params if !it.seen { params_write(); break; }  // add parameters new to the file, keeping its values
    if !ok toast("params.txt: some lines not understood (see console)");
    else if !first toast("Parameters reloaded");
}
