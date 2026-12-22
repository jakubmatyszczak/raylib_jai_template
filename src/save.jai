// Save / load: raw dump of `run` and `isl`, followed by the contents of their dynamic arrays and strings.
// The header holds struct sizes, so a save from an older build (changed structs) is rejected instead of misread.

SAVE_FILE  :: "save.bin";
SAVE_MAGIC :: 0x31425453;  // "STB1"

Save_Header :: struct
{
    magic: u32;
    run_size, isl_size, worker_size, bld_size: s32;
}

save_header :: () -> Save_Header
{
    return .{SAVE_MAGIC, size_of(Run), size_of(Island), size_of(Worker), size_of(Building)};
}

save_game :: () -> bool
{
    sb: String_Builder;
    put :: (p: *void, n: int) #expand { append(*`sb, cast(*u8) p, n); }
    put_bytes :: (data: *void, count: int, elem: int) #expand { c := count; put(*c, 8); put(data, c * elem); }

    h := save_header();
    put(*h, size_of(Save_Header));
    put(*run, size_of(Run));
    put_bytes(run.pool.data, run.pool.count, size_of(int));
    put_bytes(run.queue.data, run.queue.count, size_of(int));
    put_bytes(run.log.data, run.log.count, 1);
    put(*isl, size_of(Island));
    put_bytes(isl.buildings.data, isl.buildings.count, size_of(Building));
    put_bytes(isl.workers.data, isl.workers.count, size_of(Worker));
    put_bytes(isl.food_curve.data, isl.food_curve.count, size_of(int));
    for isl.workers put_bytes(it.path.data, it.path.count, size_of(int));
    return write_entire_file(SAVE_FILE, *sb);
}

Save_Reader :: struct
{
    data: string;
    pos: int;
    ok := true;
}

get :: (r: *Save_Reader, p: *void, n: int)
{
    if !r.ok || n < 0 || r.pos + n > r.data.count { r.ok = false; return; }
    memcpy(p, r.data.data + r.pos, n);
    r.pos += n;
}

// Replaces the stale pointer left by the raw struct copy with a fresh array.
get_array :: (r: *Save_Reader, a: *[..] $T)
{
    empty: [..]T;
    a.* = empty;
    c: int;
    get(r, *c, 8);
    if !r.ok || c < 0 || c * size_of(T) > r.data.count - r.pos { r.ok = false; return; }
    array_resize(a, c, initialize = false);
    get(r, a.data, c * size_of(T));
}

// Loads SAVE_FILE into run/isl. Meant for startup (current state is empty); on failure state is reset to the title screen.
load_game :: () -> bool
{
    data, ok := read_entire_file(SAVE_FILE, log_errors = false);
    if !ok return false;
    defer free(data);
    r := Save_Reader.{data = data};

    h, want: Save_Header;
    want = save_header();
    get(*r, *h, size_of(Save_Header));
    if !r.ok || h.magic != want.magic || h.run_size != want.run_size || h.isl_size != want.isl_size
        || h.worker_size != want.worker_size || h.bld_size != want.bld_size return false;

    get(*r, *run, size_of(Run));
    get_array(*r, *run.pool);
    get_array(*r, *run.queue);
    log: [..]u8;
    get_array(*r, *log);
    run.log.data, run.log.count = log.data, log.count;
    get(*r, *isl, size_of(Island));
    get_array(*r, *isl.buildings);
    get_array(*r, *isl.workers);
    get_array(*r, *isl.food_curve);
    if r.ok for * isl.workers get_array(*r, *it.path);

    if !r.ok
    {
        // Drop (don't free) whatever stale pointers the raw copies left behind
        run = .{};
        no_b: [..]Building; no_w: [..]Worker; no_i: [..]int;
        isl.buildings, isl.workers, isl.food_curve = no_b, no_w, no_i;
        return false;
    }
    // Strings pointing into the executable may move between launches: re-link the biome name
    isl.biome.name = "";
    for BIOMES if it.chop_hours == isl.biome.chop_hours && it.wood_per_tree == isl.biome.wood_per_tree isl.biome.name = it.name;
    return true;
}

delete_save :: () { file_delete(SAVE_FILE); }
