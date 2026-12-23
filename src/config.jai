// All tunable numbers and content data. Times are in hours unless named *_DAYS.

// Time
TICKS_PER_HOUR   :: 600;   // 1x speed = 1 tick per frame
HOURS_PER_DAY    :: 24;
DAYS_PER_MONTH   :: 30;
MONTHS_TO_WIN    :: 12;
DAY_STEP_FRAMES  :: 40;   // frames per day step while sailing at 1x

// Map
MAP_SIZE         :: 48;
TILE_PX          :: 32;
DOCK_CLEAR_RADIUS:: 4;
NOISE_CELL       :: 6;    // tree cluster size in tiles

// Start / population
START_CREW       :: 8;
START_FOOD       :: 40;
START_WOOD       :: 30;
STARVE_DAYS      :: 3;
RECRUIT_INTERVAL_DAYS :: 5;   // PLACEHOLDER recruiting
RECRUIT_AMOUNT   :: 2;
RECRUIT_FOOD_MIN :: 20;

// Workers
WALK_TILES_PER_HOUR :: 12.0;
IDLE_RETRY_HOURS :: 0.5;
BUFFER_CAP       :: 6;    // max units in building input/output buffers

// Storm
STORM_BASE_START :: 0.8;
STORM_BASE_PER_MONTH :: 0.05;
STORM_GROWTH_PER_DAY :: 0.03;
STORM_MIN_FALLOFF:: 0.3;
// Hot-reloaded from params.txt (see params.jai): these are the defaults written when the file is missing.
STORM_GAP_MIN_DAYS := 3.0;  // calm days between storms (random in range)
STORM_GAP_MAX_DAYS := 7.0;
STORM_APPROACH_HOURS := 8.0; // hours for the storm head to sweep the island north to south (tail leaves at the same speed)
STORM_ENGULF_HOURS   := 4.0; // hours the whole island stays engulfed between head and tail
// Wind shelter resistances in storm tiers (params.txt), see wind_cut
TREE_RESIST      := 0.25;
ROCK_RESIST      := 0.25;
SMALL_RESIST     := 0.25;  // house, woodcutter, quarry, forager, farm
BIG_RESIST       := 0.5;   // dock, storehouse, sawmill, workshop, shipwright
CAMP_RESIST      := 0.1;
CALM_WIND        := 0.1;   // wind below this share of tier 1 is harmless
TIER1            :: 1.0;
TIER2            :: 1.6;
TIER3            :: 2.5;
CROP_T1_MULT     := 0.5;   // field growth speed at storm tier 1 (params.txt)
CROP_HARDY_MULT  := 0.3;   // field growth speed at tier 2 with Hardy crops (params.txt)
STORM_DMG        :: 1000.0;  // hp lost per wave pass at intensity 1 (scales with tile intensity)
REPAIR_AT        :: 0.6;   // repair when hp below this fraction
REPAIR_HOURS     :: 2.0;
DEPART_GRACE_HOURS :: 24.0;

// Regrowth after each storm (params.txt)
SAPLING_CHANCE     := 0.03;  // chance an empty ground tile sprouts a sapling when a storm ends
FERTILE_CHANCE     := 0.01;  // chance an empty ground tile turns fertile when a storm ends
SAPLING_GROW_HOURS := 72.0;  // hours for a sapling to become a tree

// Workers in storms (params.txt)
STORM_HIDE_LEAD_HOURS := 2.0;  // workers head home when the storm is this close to them; out again when it ends
STORM_EXPOSE_HOURS    := 1.0;  // hours caught in the storm before a worker is worn out
STORM_SLOW_HOURS      := 48.0; // how long a worn-out worker stays slowed
STORM_SLOW_SPEED      := 0.5;  // speed of a worn-out worker (walking and working)

// Production
// Farm / field timing and yields are hot-reloaded from params.txt; these are the defaults.
FARM_GROW_HOURS  := 12.0;  // a sown field ripens after this many hours (slower in storm)
FIELD_YIELD      := 4.0;   // food per harvest on plain ground (whole units)
FIELD_FERTILE_YIELD := 6.0; // ...and on fertile soil
FIELD_WORK_HOURS := 1.0;  // farmer time to sow or harvest one field
FARM_RADIUS      :: 1;     // a farm tends fields within this many tiles (1 = the 3x3 around it)
PRODUCE_LIMIT    :: 20;   // default stock limit for industry outputs
PRODUCE_LIMIT_STEP :: 5;
DEMOLISH_REFUND  :: 0.6;  // share of build cost returned when demolishing a finished building
RUBBLE_SALVAGE   :: 10;   // percent of build cost left in the rubble of a building the storm destroys (rounded down)

// Boat
BOAT_CAPACITY    :: 40;
CREW_SLOT_SIZE   :: 3;
GOODS_PER_UNIT   :: 5;
LAB_RATE         :: 1.0;   // research per crew per day

// Boat vs storm: unharmed up to BOAT_SAFE_TIER; one full wave pass above it wrecks the boat.
// Wrecked boat blocks departure until repaired (haulers bring the cost, then builders work the hours).
BOAT_HP           :: 100.0;
BOAT_SAFE_TIER    :: 1;
BOAT_REPAIR_WOOD  :: 25;
BOAT_REPAIR_HOURS :: 6.0;

// Ship deck: grid of build slots, DECK_WIDTH across the beam, length along the boat.
// Each hull upgrade level adds DECK_LENGTH_STEP rows (3x3 -> 4x3 -> 5x3 ...).
DECK_WIDTH        :: 3;
DECK_START_LENGTH :: 3;
DECK_LENGTH_STEP  :: 1;
DECK_MAX_LENGTH   :: 10;
DECK_TILE         :: 1.0;  // world size of one deck tile

// Travel
POOL_SIZE        :: 6;
ROUTE_MIN_LAYERS :: 3;
ROUTE_MAX_LAYERS :: 5;
SEA_DAYS         :: 1.0;
CURRENT_DAYS     :: 0.5;
ISLET_DAYS       :: 2.0;
ISLET_FOOD       :: 10;

Res :: enum s32 { WOOD; STONE; FOOD; PLANKS; TOOLS; PARTS; }
RES_COUNT :: 6;
RES_NAMES :: string.["Wood", "Stone", "Food", "Planks", "Tools", "Parts"];
Stock :: [RES_COUNT]int;

res :: (wood := 0, stone := 0, food := 0, planks := 0, tools := 0, parts := 0) -> Stock
{
    s: Stock;
    s[Res.WOOD] = wood; s[Res.STONE] = stone; s[Res.FOOD] = food;
    s[Res.PLANKS] = planks; s[Res.TOOLS] = tools; s[Res.PARTS] = parts;
    return s;
}

Tile :: enum u8 { WATER; GROUND; TREE; STONE; FERTILE; BUSH; }

// Run-wide modifiers. Techs and boat upgrades change these.
Mod :: enum s32 {
    WORKER_TOLERANCE; STORM_DMG_MULT; CROP_DIE_TIER; CHOP_SPEED; CARRY; ROAD_SPEED;
    FOOD_PER_WORKER; HULL_COST_MULT; CREW_SLOT; LAB_RATE; PLANKS_PER_WOOD; WINDBREAK;
    BOAT_CAPACITY; GOODS_PER_UNIT; SAIL_MULT;
}
MOD_COUNT :: 15;

mod_defaults :: (m: *[MOD_COUNT]float)
{
    m.*[Mod.WORKER_TOLERANCE] = 1;
    m.*[Mod.STORM_DMG_MULT]   = 1;
    m.*[Mod.CROP_DIE_TIER]    = 2;
    m.*[Mod.CHOP_SPEED]       = 1;
    m.*[Mod.CARRY]            = 2;
    m.*[Mod.ROAD_SPEED]       = 2;
    m.*[Mod.FOOD_PER_WORKER]  = 1;
    m.*[Mod.HULL_COST_MULT]   = 1;
    m.*[Mod.CREW_SLOT]        = CREW_SLOT_SIZE;
    m.*[Mod.LAB_RATE]         = LAB_RATE;
    m.*[Mod.PLANKS_PER_WOOD]  = 1;
    m.*[Mod.WINDBREAK]        = 0;
    m.*[Mod.BOAT_CAPACITY]    = BOAT_CAPACITY;
    m.*[Mod.GOODS_PER_UNIT]   = GOODS_PER_UNIT;
    m.*[Mod.SAIL_MULT]        = 1;
}

// Buildings
Bld :: enum s32 { DOCK; STOREHOUSE; HOUSE; ROAD; WOODCUTTER; QUARRY; FORAGER; FARM; SAWMILL; WORKSHOP; SHIPWRIGHT; WINDBREAK; CAMP; WALL; RAMPART; FIELD; RUBBLE; }
BLD_COUNT :: 17;

// Wall-class buildings (wall_tier > 0): block walking, and shelter the tiles behind them (south) like any structure
// (see wind_cut): a tier T wall cuts T tiers on the 1st tile behind, then T/2, T/4, T/8.
// Walls take storm damage like any building, but have WALL_HP_MARGIN x the hp a full pass at the top of their tier
// takes, so they survive storms up to their tier and then need repairs. Placing a higher tier on a wall upgrades it in place.
WALL_MAX_TIER :: 3;
WALL_HP_MARGIN := 1.33;  // wall hp = this x the damage of the strongest storm of its own tier: survives, but needs repairs

// Build menu: categories in the order the player should tackle them, and buildings within each in suggested build order.
Cat :: enum s32 { ROADS; RESOURCES; SHELTER; INDUSTRY; }
CAT_NAMES :: string.["Roads", "Resources", "Shelter", "Industry"];
BUILD_MENU :: Bld.[
    .ROAD, .STOREHOUSE,
    .CAMP, .FORAGER, .WOODCUTTER, .QUARRY, .FARM, .FIELD,
    .HOUSE, .WALL, .WINDBREAK, .RAMPART,
    .SAWMILL, .WORKSHOP, .SHIPWRIGHT,
];
bld_cat :: (k: Bld) -> Cat
{
    if k == {
        case .ROAD; #through; case .STOREHOUSE;                         return .ROADS;
        case .HOUSE; #through; case .WALL; #through; case .WINDBREAK; #through; case .RAMPART; return .SHELTER;
        case .SAWMILL; #through; case .WORKSHOP; #through; case .SHIPWRIGHT; return .INDUSTRY;
    }
    return .RESOURCES;
}

Role :: enum s32 { NONE; STORAGE; GATHER; FARM; PROCESS; SCOUT; }

CAMP_SCOUT_HOURS :: 2.0;  // operator reveals one unseen tile in range this often
CAMP_RADIUS      :: 10;

BldDef :: struct
{
    name: string;
    role: Role;
    cost: Stock;
    build_hours: float = 4;
    max_hp: float = 100;      // 0 = indestructible
    input: Stock;             // per production cycle
    output: Stock;
    work_hours: float;
    gather: Tile;             // tile harvested by GATHER role
    radius: int;
    slots: int;               // worker posts the player can order filled
    housing: int;
    wall_tier: int;           // wall-class protection level, 0 = not a wall
    repair_cost: Stock;
}

bld_defs: [BLD_COUNT]BldDef;

bld_defs_init :: ()
{
    d := *bld_defs;
    d.*[Bld.DOCK]       = .{name="Dock",       role=.STORAGE, max_hp=0, housing=8};
    d.*[Bld.STOREHOUSE] = .{name="Storehouse", role=.STORAGE, cost=res(wood=15), repair_cost=res(wood=3)};
    d.*[Bld.HOUSE]      = .{name="House",      cost=res(wood=10), housing=1, repair_cost=res(wood=2)};
    d.*[Bld.ROAD]       = .{name="Road",       cost=res(stone=1), build_hours=0.5, max_hp=0};
    d.*[Bld.WOODCUTTER] = .{name="Woodcutter", role=.GATHER, cost=res(wood=8), gather=.TREE, radius=7, slots=3, output=res(wood=1), repair_cost=res(wood=2)};
    d.*[Bld.QUARRY]     = .{name="Quarry",     role=.GATHER, cost=res(wood=10), gather=.STONE, radius=2, slots=2, work_hours=3, output=res(stone=1), repair_cost=res(wood=2)};
    d.*[Bld.FORAGER]    = .{name="Forager",    role=.GATHER, cost=res(wood=6), gather=.BUSH, radius=7, slots=2, work_hours=1, output=res(food=1), repair_cost=res(wood=2)};
    d.*[Bld.FARM]       = .{name="Farm",       role=.FARM, cost=res(wood=12), radius=FARM_RADIUS, slots=2, output=res(food=1), repair_cost=res(wood=3)};
    d.*[Bld.FIELD]      = .{name="Field",      cost=res(wood=1), build_hours=0.5, repair_cost=res(wood=1)};  // sown, grown and harvested by a farm in range
    d.*[Bld.RUBBLE]     = .{name="Rubble",     max_hp=0};  // left by storm-destroyed buildings; demolish to clear and salvage
    d.*[Bld.SAWMILL]    = .{name="Sawmill",    role=.PROCESS, cost=res(wood=15, stone=5), slots=1, input=res(wood=1), output=res(planks=1), work_hours=2, repair_cost=res(wood=3)};
    d.*[Bld.WORKSHOP]   = .{name="Workshop",   role=.PROCESS, cost=res(wood=15, stone=10), slots=1, input=res(wood=1, stone=1), output=res(tools=1), work_hours=3, repair_cost=res(stone=3)};
    d.*[Bld.SHIPWRIGHT] = .{name="Shipwright", role=.PROCESS, cost=res(wood=20, stone=10, planks=10), slots=1, input=res(planks=2, tools=1), output=res(parts=1), work_hours=4, repair_cost=res(planks=3)};
    d.*[Bld.WALL]       = .{name="Wall",       wall_tier=1, cost=res(wood=20), build_hours=1, max_hp=120, repair_cost=res(wood=4)};
    d.*[Bld.WINDBREAK]  = .{name="Windbreak",  wall_tier=2, cost=res(stone=4, planks=8), build_hours=2, max_hp=160, repair_cost=res(planks=2)};
    d.*[Bld.RAMPART]    = .{name="Rampart",    wall_tier=3, cost=res(stone=12, planks=6, tools=2), build_hours=3, max_hp=250, repair_cost=res(stone=3)};
    d.*[Bld.CAMP]       = .{name="Camp",       role=.SCOUT, cost=res(wood=3), build_hours=1, slots=2, max_hp=40, work_hours=CAMP_SCOUT_HOURS, radius=CAMP_RADIUS, repair_cost=res(wood=1)};
    // Wall hp from storm damage: a full pass at the top of tier T (= start of tier T+1) does tier_intensity(T+1) * STORM_DMG
    wall_hp_update();
}

// Recomputed when params.txt changes. Existing walls keep their hp share of the new maximum.
wall_hp_update :: ()
{
    for * d, k: bld_defs if d.wall_tier > 0
    {
        old := d.max_hp;
        d.max_hp = WALL_HP_MARGIN * tier_intensity(cast(float)(d.wall_tier + 1)) * STORM_DMG;
        if old > 0 && old != d.max_hp for * isl.buildings if it.kind == cast(Bld) k it.hp *= d.max_hp / old;
    }
}

// Biomes: island generation parameters
Biome :: struct
{
    name: string;
    chop_hours: float;
    wood_per_tree: int;
    tree_density: float;
    bush_count: int;
    food_per_bush: int;
    fertile_patches: int;
    deposit_count: int;
}
BIOMES :: Biome.[
    .{"Mild",  2.0, 4, 0.70, 30, 6, 4, 5},
    .{"Harsh", 3.5, 3, 0.60, 15, 4, 2, 3},
];

// Research
Tech :: struct
{
    name: string;
    cost: float;
    mod: Mod;
    add: float;
    mul: float = 1;
}
TECHS :: Tech.[
    .{"Windbreak",          30, .WINDBREAK,        1, 1},
    .{"Storm gear",         40, .WORKER_TOLERANCE, 1, 1},
    .{"Reinforced bldgs",   30, .STORM_DMG_MULT,   0, 0.5},
    .{"Hardy crops",        25, .CROP_DIE_TIER,    1, 1},
    .{"Efficient axes",     20, .CHOP_SPEED,       0, 1.5},
    .{"Better carts",       25, .CARRY,            1, 1},
    .{"Paved roads",        20, .ROAD_SPEED,       1, 1},
    .{"Preserved food",     30, .FOOD_PER_WORKER,  0, 0.75},
    .{"Hull blueprint",     20, .HULL_COST_MULT,   0, 0.5},
    .{"Compact quarters",   35, .CREW_SLOT,       -1, 1},
    .{"Field lab",          25, .LAB_RATE,         0, 1.25},
    .{"Efficient sawmill",  20, .PLANKS_PER_WOOD,  1, 1},
];

// Boat upgrades (bought at dock). Cost scales with level.
Upgrade :: struct
{
    name: string;
    cost: Stock;
    mod: Mod;
    add: float;
    mul: float = 1;
}
UPGRADES :: Upgrade.[
    .{"Lengthen hull",     .[10, 0, 0, 5, 0, 2], .BOAT_CAPACITY,  10, 1},  // also +1 deck row, see deck_length()
    .{"Quarters -1 slot",  .[ 0, 0, 0, 5, 2, 2], .CREW_SLOT,      -1, 1},
    .{"Hold +2 goods/unit",.[ 0, 5, 0, 5, 0, 2], .GOODS_PER_UNIT,  2, 1},
    .{"Lab +0.5 rate",     .[ 0, 0, 0, 0, 3, 2], .LAB_RATE,      0.5, 1},
    .{"Sails -15% days",   .[ 0, 0, 0, 8, 0, 2], .SAIL_MULT,       0, 0.85},
];
