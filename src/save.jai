// Save / load: a text file of "path value" lines written by walking `run` and `isl` with type info.
// Loading looks every field up by its path, so it survives most code changes:
//   - new fields keep their defaults, removed fields are ignored, field order doesn't matter;
//   - enums are stored by name, so adding/reordering enum values is fine (unknown names load as invalid, see save_fixup);
//   - array sizes may change (extra entries dropped, missing ones default).
// After loading, save_fixup() drops anything invalid (bad building kinds or positions, dangling references)
// and resets transient job state, so workers simply pick their work again.
// Fields marked @NoSave are scratch or presentation data and are rebuilt instead.
//
// Format: scalar arrays go on one line ("path count v0 v1 ..."), other arrays as "path.count N" plus
// "path.<i>.<field> ..." lines. Strings are quoted with \n \" \\ escapes.

#import "Hash_Table";

SAVE_FILE   :: "save.txt";
SAVE_HEADER :: "# Stormbound save v2";

save_game :: () -> bool
{
    sb: String_Builder;
    append(*sb, SAVE_HEADER);
    append(*sb, "\n");
    save_value(*sb, "run", *run, type_info(Run));
    save_value(*sb, "isl", *isl, type_info(Island));
    return write_entire_file(SAVE_FILE, *sb);
}

load_game :: () -> bool
{
    data, ok := read_entire_file(SAVE_FILE, log_errors = false);
    if !ok return false;
    if !begins_with(data, SAVE_HEADER) { free(data); return false; }  // old binary format or not a save

    // path -> rest of the line (views into data, which stays alive while loading)
    lines: Table(string, string);
    defer deinit(*lines);
    for line: split(data, "\n",, allocator = temp)
    {
        s := trim_right(line, "\r");
        if !s || s[0] == #char "#" continue;
        sp := find_index_from_left(s, #char " ");
        if sp < 0 continue;
        table_set(*lines, slice(s, 0, sp), slice(s, sp + 1, s.count - sp - 1));
    }

    run = .{};
    reset_island();
    load_value(*lines, "run", *run, type_info(Run));
    load_value(*lines, "isl", *isl, type_info(Island));
    free(data);
    save_fixup();
    return run.phase != .TITLE;  // nothing usable (or fixup gave up)
}

delete_save :: () { file_delete(SAVE_FILE); }

// Empty island with fresh arrays (the struct copy would otherwise share array memory).
reset_island :: ()
{
    no_b: [..]Building; no_w: [..]Worker; no_i: [..]int;
    isl = .{};
    isl.buildings, isl.workers, isl.food_curve = no_b, no_w, no_i;
}

// After loading: keep what is valid, drop what isn't, and restart transient state (jobs, reservations).
save_fixup :: ()
{
    // Enum values that didn't load (unknown names come in as -1, i.e. out of range)
    enum_ok :: (v: $T) -> bool { n := cast(s64) v; return n >= 0 && n < enum_highest_value(T) + 1; }
    if !enum_ok(run.phase) run.phase = .TITLE;
    for * layer: run.route.nodes for * layer.* if !enum_ok(it.kind) it.kind = .SEA;
    for * isl.tiles if !enum_ok(it.*) it.* = .GROUND;
    for * isl.workers if !enum_ok(it.carry_res) it.carry = 0;

    empty: Stock;
    for i: 0..N-1 isl.bld[i] = -1;
    for * b, bi: isl.buildings
    {
        if !enum_ok(b.kind) b.alive = false;  // building type no longer exists
        if !in_map(b.x, b.y) b.alive = false;
        if !b.alive continue;
        if isl.bld[ti(b.x, b.y)] >= 0 { b.alive = false; continue; }  // two buildings on one tile: keep the first
        isl.bld[ti(b.x, b.y)] = bi;
        b.reserved, b.incoming = empty, empty;
        b.operators, b.builders, b.staff = 0, 0, 0;
        b.want = clamp(b.want, 0, bdef(b).slots);
        if b.kind == .RUBBLE && !enum_ok(b.was) b.was = .HOUSE;
    }
    if run.phase != .ISLAND return;  // the island only matters while on it
    if isl.buildings.count == 0 || isl.buildings[0].kind != .DOCK || !isl.buildings[0].alive { run.phase = .TITLE; return; }
    isl.dock_tile = ti(isl.buildings[0].x, isl.buildings[0].y);

    for * w: isl.workers
    {
        if w.tile < 0 || w.tile >= N w.tile = isl.dock_tile;
        w.job = .{};
        w.path.count, w.path_i, w.move, w.idle = 0, 0, 0, 0;
        w.crowd_init = false;

        if w.post >= isl.buildings.count || (w.post >= 0 && !isl.buildings[w.post].alive) w.post = -1;
        if w.post >= 0
        {
            p := *isl.buildings[w.post];
            if p.staff >= bdef(p).slots w.post = -1;
            else p.staff += 1;
        }
    }
    storm_update();
}

// ---------- Writing ----------

has_note :: (notes: [] string, n: string) -> bool { for notes if it == n return true; return false; }

is_scalar :: (t: *Type_Info) -> bool
{
    if t.type == .VARIANT return is_scalar((cast(*Type_Info_Variant) t).variant_of);
    return t.type == .INTEGER || t.type == .FLOAT || t.type == .BOOL || t.type == .ENUM;
}

save_scalar :: (sb: *String_Builder, p: *void, t: *Type_Info)
{
    if t.type == {
        case .VARIANT; save_scalar(sb, p, (cast(*Type_Info_Variant) t).variant_of);
        case .BOOL;    append(sb, ifx (cast(*bool) p).* then "1" else "0");
        case .INTEGER; print_to_builder(sb, "%", read_int(p, t));
        case .FLOAT;
            v := ifx t.runtime_size == 8 then (cast(*float64) p).* else cast(float64)(cast(*float32) p).*;
            append(sb, trim(tprint("%", formatFloat(v, trailing_width = 9, zero_removal = .YES))));  // no padding: values are space-separated
        case .ENUM;
            e := cast(*Type_Info_Enum) t;
            v := read_int(p, e.internal_type);
            for e.values if it == v { append(sb, e.names[it_index]); return; }
            print_to_builder(sb, "%", v);
    }
}

read_int :: (p: *void, t: *Type_Info) -> s64
{
    signed := (cast(*Type_Info_Integer) t).signed;
    if t.runtime_size == {
        case 1; return ifx signed then cast(s64)(cast(*s8) p).*  else cast(s64)(cast(*u8) p).*;
        case 2; return ifx signed then cast(s64)(cast(*s16) p).* else cast(s64)(cast(*u16) p).*;
        case 4; return ifx signed then cast(s64)(cast(*s32) p).* else cast(s64)(cast(*u32) p).*;
    }
    return (cast(*s64) p).*;  // u64 keeps its bits
}

save_value :: (sb: *String_Builder, path: string, p: *void, t: *Type_Info)
{
    if is_scalar(t)
    {
        print_to_builder(sb, "% ", path);
        save_scalar(sb, p, t);
        append(sb, "\n");
        return;
    }
    if t.type == {
        case .STRING;
            s := (cast(*string) p).*;
            print_to_builder(sb, "% \"", path);
            for 0..s.count-1
            {
                c := s[it];
                if c == #char "\n" append(sb, "\\n");
                else if c == #char "\"" append(sb, "\\\"");
                else if c == #char "\\" append(sb, "\\\\");
                else if c != #char "\r" append(sb, c);
            }
            append(sb, "\"\n");
        case .STRUCT;
            st := cast(*Type_Info_Struct) t;
            for m: st.members
            {
                if m.flags & .CONSTANT || has_note(m.notes, "NoSave") continue;
                save_value(sb, tprint("%.%", path, m.name), p + m.offset_in_bytes, m.type);
            }
        case .ARRAY;
            a := cast(*Type_Info_Array) t;
            count, data := array_parts(p, a);
            et := a.element_type;
            if is_scalar(et)
            {
                print_to_builder(sb, "% %", path, count);
                for 0..count-1 { append(sb, " "); save_scalar(sb, data + it * et.runtime_size, et); }
                append(sb, "\n");
            }
            else
            {
                print_to_builder(sb, "%.count %\n", path, count);
                for 0..count-1 save_value(sb, tprint("%.%", path, it), data + it * et.runtime_size, et);
            }
        // pointers, procedures etc. are not saved
    }
}

array_parts :: (p: *void, a: *Type_Info_Array) -> count: s64, data: *u8
{
    if a.array_type == .FIXED return a.array_count, cast(*u8) p;
    view := cast(*Array_View_64) p;  // views and resizable arrays both start with count, data
    return view.count, view.data;
}

// ---------- Reading ----------

load_value :: (lines: *Table(string, string), path: string, p: *void, t: *Type_Info)
{
    if is_scalar(t)
    {
        found, v := table_find(lines, path);
        if found load_scalar(v, p, t);
        return;
    }
    if t.type == {
        case .STRING;
            found, v := table_find(lines, path);
            if found { sp := cast(*string) p; sp.* = unescape(v); }
        case .STRUCT;
            st := cast(*Type_Info_Struct) t;
            for m: st.members
            {
                if m.flags & .CONSTANT || has_note(m.notes, "NoSave") continue;
                load_value(lines, tprint("%.%", path, m.name), p + m.offset_in_bytes, m.type);
            }
        case .ARRAY;
            a := cast(*Type_Info_Array) t;
            et := a.element_type;
            if is_scalar(et)
            {
                found, v := table_find(lines, path);
                if !found return;
                words: [..] string;
                words.allocator = temp;
                for split(v, " ",, allocator = temp) if it array_add(*words, it);  // tolerate extra spaces
                if !words.count return;
                n, ok := parse_int(words[0]);
                if !ok return;
                n = clamp(n, 0, words.count - 1);
                count, data := array_size(p, a, n);
                for 0..count-1 load_scalar(words[it + 1], data + it * et.runtime_size, et);
            }
            else
            {
                found, v := table_find(lines, tprint("%.count", path));
                if !found return;
                n, ok := parse_int(v);
                if !ok || n < 0 return;
                count, data := array_size(p, a, n);
                for 0..count-1 load_value(lines, tprint("%.%", path, it), data + it * et.runtime_size, et);
            }
    }
}

// Makes the array hold n elements (fixed arrays keep their size), default-initialized; returns how many to read.
array_size :: (p: *void, a: *Type_Info_Array, n: s64) -> count: s64, data: *u8
{
    et := a.element_type;
    if a.array_type == .FIXED return min(n, a.array_count), cast(*u8) p;
    if a.array_type == .VIEW return 0, null;  // not used in saved state
    r := cast(*Resizable_Array) p;
    r.data = alloc(n * et.runtime_size);
    r.count, r.allocated, r.allocator = n, n, context.allocator;
    for 0..n-1 init_value(cast(*u8) r.data + it * et.runtime_size, et);
    return n, r.data;
}

init_value :: (p: *void, t: *Type_Info)
{
    memset(p, 0, t.runtime_size);
    if t.type == .STRUCT
    {
        st := cast(*Type_Info_Struct) t;
        if st.initializer st.initializer(p);
    }
}

load_scalar :: (s: string, p: *void, t: *Type_Info)
{
    if t.type == {
        case .VARIANT; load_scalar(s, p, (cast(*Type_Info_Variant) t).variant_of);
        case .BOOL;    bp := cast(*bool) p; bp.* = s == "1";
        case .INTEGER; v, ok := parse_int(s); if ok write_int(p, t, v);
        case .FLOAT;
            v, ok := string_to_float64(s);
            if !ok return;
            if t.runtime_size == 8 { fp := cast(*float64) p; fp.* = v; } else { fp := cast(*float32) p; fp.* = cast(float32) v; }
        case .ENUM;
            e := cast(*Type_Info_Enum) t;
            for e.names if it == s { write_int(p, e.internal_type, e.values[it_index]); return; }
            v, ok := parse_int(s);  // saved as a number (value had no name)
            if ok write_int(p, e.internal_type, v);
            else write_int(p, e.internal_type, -1);  // unknown name (removed/renamed value): invalid, save_fixup decides
    }
}

write_int :: (p: *void, t: *Type_Info, v: s64)
{
    if t.runtime_size == {
        case 1; (cast(*u8)  p).* = cast,no_check(u8)  v;
        case 2; (cast(*u16) p).* = cast,no_check(u16) v;
        case 4; (cast(*u32) p).* = cast,no_check(u32) v;
        case;   (cast(*s64) p).* = v;
    }
}

// Decimal integer with optional '-'; values past s64 wrap, so u64 round-trips through its bits.
parse_int :: (s: string) -> s64, bool
{
    if !s return 0, false;
    neg := s[0] == #char "-";
    v: u64;
    for i: (ifx neg then 1 else 0)..s.count-1
    {
        c := s[i];
        if c < #char "0" || c > #char "9" return 0, false;
        v = v * 10 + cast(u64)(c - #char "0");
    }
    r := cast,no_check(s64) v;
    return ifx neg then -r else r, true;
}

unescape :: (s: string) -> string
{
    if s.count < 2 || s[0] != #char "\"" return copy_string(s);
    sb: String_Builder;
    i := 1;
    while i < s.count - 1
    {
        c := s[i];
        if c == #char "\\" && i + 1 < s.count - 1
        {
            i += 1;
            c = ifx s[i] == #char "n" then #char "\n" else s[i];
        }
        append(*sb, c);
        i += 1;
    }
    return builder_to_string(*sb);
}
