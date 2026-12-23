#import "Basic";
#import "Math";
#import "File";
#import "String";
rl :: #import "raylib";

#load "src/config.jai";
#load "src/sim_island.jai";
#load "src/sim_run.jai";
#load "src/global.jai";
#load "src/ui_island.jai";
#load "src/ui_screens.jai";
#load "src/save.jai";
#load "src/params.jai";

main :: ()
{
    rl.SetConfigFlags(xx rl.ConfigFlags.WINDOW_RESIZABLE);
    rl.InitWindow(1600, 900, "Stormbound");
    rl.SetExitKey(0);
    rl.SetTargetFPS(60);
    g.dude_tex = rl.LoadTexture("res/dude.png");
    g.cutout = rl.LoadShaderFromMemory(null, CUTOUT_FS);
    bld_defs_init();
    params_init();
    params_poll();  // loads params.txt (or writes it with defaults)
    g.seed = new_seed();
    if load_game() toast("Save loaded (Ctrl+R deletes it)");

    while !rl.WindowShouldClose()
    {
        now := rl.GetTime();
        g.dt = cast(float) clamp(now - g.last_time, 0.0, 0.1);
        g.last_time = now;
        params_poll();
        g.sw = xx rl.GetScreenWidth();
        g.sh = xx rl.GetScreenHeight();
        g.mouse = rl.GetMousePosition();
        g.clicked = rl.IsMouseButtonPressed(.LEFT);
        g.over_ui = false;

        if ctrl_down() && rl.IsKeyPressed(.KEY_S)
        {
            if run.phase == .TITLE || run.phase == .END toast("Nothing to save");
            else toast(ifx save_game() then "Game saved" else "Save failed");
        }
        if ctrl_down() && rl.IsKeyPressed(.KEY_R)
        {
            delete_save();
            g.seed = new_seed();
            run.phase = .TITLE;
            toast("Save deleted");
        }

        if rl.IsKeyPressed(.KEY_SPACE) g.paused = !g.paused;
        if rl.IsKeyPressed(.KEY_TAB) g.speed = ifx g.speed >= 4 then 1 else g.speed * 2;

        // Fixed timestep: speed = sim ticks per frame
        if run.phase == .ISLAND && !g.paused
            for 1..g.speed if run.phase == .ISLAND run_tick();
        if run.phase == .SAILING && !g.paused
        {
            g.sail_frames += g.speed;
            if g.sail_frames >= DAY_STEP_FRAMES { g.sail_frames = 0; sail_step(); }
        }

        rl.BeginDrawing();
        rl.ClearBackground(.{20, 24, 30, 255});
        if run.phase ==
        {
            case .TITLE;   title_screen();
            case .ISLAND;  island_screen();
            case .LOADOUT; loadout_screen();
            case .PLAN;    #through;
            case .SAILING; travel_screen();
            case .END;     end_screen();
        }
        draw_toast();        rl.EndDrawing();
        reset_temporary_storage();
    }
    rl.CloseWindow();
}

