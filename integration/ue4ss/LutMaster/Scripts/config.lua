-- LutMaster configuration (standalone UE4SS mod, zero third-party mod dependencies)
return {
    language = "en",
    modules = {
        safe_route = true,
        loot_scan = true,
    },
    scan_radius_uu = 3000.0,
    loot_radius_uu = 10000.0,
    danger_radius_uu = 800.0,
    max_actors = 50,
    confirm_on_loot = false,
    hotkeys = {
        interact = Key.F4,
        route_scan = Key.F6,
        set_target = Key.F7,
        status = Key.F8,
        boost = Key.F10,
        loot_scan = Key.F11,
    },
    loot_profile = {
        artifact = "take",
        ammo = "take",
        meds = "take",
        weapon = "sell",
        armor = "sell",
        junk = "ignore",
    },
    loot_options = {
        limit_weight = false,
        smart_weight = true,
        weight_policy = {
            thresholds={70,90,100}, vpk_70=100, vpk_100=1000,
            priority={artifact=true,medkit=true,bandage=true,ammo=true},
            extra_overweight_kg=0, replace_cheaper=true,
        },
        use_hold_ms = 1000,
        reserve_kg = 3,
        targets = {ammo=120, medkit=5, bandage=8},
        max_height_m = 2.4,
        line_of_sight = true,
        ignore_own_drops = true,
        excluded = {}, -- category or exact texture name
        ground_kg = {}, -- verified total mass by PresetItemContainerPrototypeID
        weapon_calibers = {}, -- exact weapon texture name -> caliber
        mode = "hybrid",
        radius = 100,
        buyback = 50,
        commission = 10,
        min_value = 50,
        min_condition = 35,
        disassemble = true,
    },
}
