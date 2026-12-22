-- LutMaster pure Lua core: Smart Loot, Instant Cash, Smart Weight, Weight Boost
-- Zero external dependencies; mirrors verified logic from loot.py.
local M = {}

M.BOOST_MODES = {
    adrenaline = { bonus = 25, resource = "stamina", cost = 15 },
    overdrive  = { bonus = 50, resource = "health",  cost = 15 },
    anomalous  = { bonus = 100, resource = "radiation", cost = 20 },
    extreme    = { bonus = 200, resource = "health",  cost = 10, max_hp_penalty = 30 },
    paid       = { bonus = 100, resource = "coupons", cost = 0 },
}

local function deepcopy(t)
    if type(t) ~= "table" then return t end
    local copy = {}
    for k, v in pairs(t) do copy[k] = deepcopy(v) end
    return copy
end

local function vpk(item)
    local w = item.weight or 0
    if w <= 0 then return math.huge end
    return (item.value or 0) / w
end

local function weight_zone(current_w, max_w)
    if max_w <= 0 then return "over" end
    local r = current_w / max_w
    if r < 0.70 then return "normal" end
    if r < 0.90 then return "mid" end
    if r <= 1.00 then return "high" end
    return "over"
end

function M.is_protected(item, radius)
    return (item.distance or 0) > radius
        or item.accessible == false
        or item.owned == true
        or item.quest == true
        or item.equipped == true
        or item.protected == true
end

function M.collect(state, profile, opts)
    opts = opts or {}
    local radius = opts.radius or 30
    local buyback = opts.buyback or 50
    local commission = opts.commission or 0
    local mode = opts.mode or "hybrid"
    local min_value = opts.min_value or 0
    local min_vpk = opts.min_value_per_kg or 0
    local min_cond = opts.min_condition or 0
    local max_weight = opts.max_weight
    local wp = opts.weight_policy

    local staged = deepcopy(state)
    staged.inventory = staged.inventory or {}
    staged.sources = staged.sources or {}
    staged.coupons = staged.coupons or 0
    staged.parts = staged.parts or 0

    local current_weight = 0
    for _, inv in ipairs(staged.inventory) do
        current_weight = current_weight + (inv.weight or 0)
    end

    local report = { taken = 0, sold = 0, coupons = 0, saved_weight = 0, disassembled = 0, parts = 0 }
    local remaining = {}

    for _, item in ipairs(staged.sources) do
        local action = profile[item.category] or "ignore"
        if item.category == "ammo" and opts.equipped_ammo and opts.equipped_ammo[item.ammo_type] and action == "ignore" then
            action = "take"
        end
        if M.is_protected(item, radius) or (opts.blacklist and opts.blacklist[item.id]) then
            action = "ignore"
        elseif not (opts.whitelist and opts.whitelist[item.id]) then
            if (item.value or 0) < min_value or vpk(item) < min_vpk then
                action = "ignore"
            elseif (item.category == "weapon" or item.category == "armor") and (item.condition or 100) < min_cond then
                action = (opts.disassemble and item.category == "weapon") and "disassemble" or "ignore"
            end
        end

        if action ~= "ignore" then
            if mode == "normal" and action == "sell" then
                action = "ignore"
            elseif mode == "cash" then
                action = "sell"
            elseif mode == "overload" and action == "take" and max_weight and (current_weight + (item.weight or 0) > max_weight) then
                action = "sell"
            end
        end

        if action == "take" and max_weight and wp then
            local zone = weight_zone(current_weight, max_weight)
            local req = (zone == "mid" and (wp.vpk_70 or 0))
                or (zone == "high" and (wp.vpk_90 or 0))
                or (zone == "over" and (wp.vpk_100 or 0)) or 0
            local extra = wp.extra_overweight_kg or 0
            if not (opts.whitelist and opts.whitelist[item.id]) and vpk(item) < req then
                action = "ignore"
            elseif current_weight + (item.weight or 0) > max_weight + extra then
                action = "ignore"
            end
        end

        if action == "take" then
            table.insert(staged.inventory, item)
            current_weight = current_weight + (item.weight or 0)
            report.taken = report.taken + 1
        elseif action == "sell" then
            local cond = (item.category == "weapon" or item.category == "armor") and (item.condition or 100) or 100
            local c = math.floor((item.value or 0) * cond * buyback * (100 - commission) / 1000000)
            staged.coupons = staged.coupons + c
            report.sold = report.sold + 1
            report.coupons = report.coupons + c
            report.saved_weight = report.saved_weight + (item.weight or 0)
        elseif action == "disassemble" and item.category == "weapon" then
            local parts = math.max(1, math.floor(item.weight or 1))
            staged.parts = staged.parts + parts
            report.disassembled = report.disassembled + 1
            report.parts = report.parts + parts
            report.saved_weight = report.saved_weight + (item.weight or 0)
        else
            table.insert(remaining, item)
        end
    end

    staged.sources = remaining
    for k in pairs(state) do state[k] = nil end
    for k, v in pairs(staged) do state[k] = v end
    return report
end

function M.deactivate_boost(state)
    local stats = state.stats or {}
    if stats.base_max_weight then stats.max_weight = stats.base_max_weight end
    if stats.base_max_health then stats.max_health = stats.base_max_health end
    state.boost = { active = false, mode = nil }
    return state.boost
end

function M.activate_boost(state, mode, opts)
    opts = opts or {}
    local cfg = M.BOOST_MODES[mode]
    if not cfg then return { active = false, reason = "invalid_mode" } end
    state.stats = state.stats or {}
    local base_w = state.stats.base_max_weight or state.stats.max_weight or 50
    local base_hp = state.stats.base_max_health or state.stats.max_health or 100
    state.stats.base_max_weight = base_w
    state.stats.base_max_health = base_hp

    local current_w = 0
    for _, inv in ipairs(state.inventory or {}) do
        current_w = current_w + (inv.weight or 0)
    end
    local overload = math.max(0, current_w - base_w)

    state.stats.max_weight = base_w + cfg.bonus
    state.stats.max_health = math.max(1, base_hp - (cfg.max_hp_penalty or 0))
    if overload > 0 then
        if cfg.resource == "coupons" then
            local cost = math.ceil(overload * (opts.rate_per_kg or 10))
            if (state.coupons or 0) < cost then
                M.deactivate_boost(state)
                state.boost.reason = "insufficient_coupons"
                return state.boost
            end
            state.coupons = state.coupons - cost
        elseif cfg.resource == "health" then
            local hp = state.stats.health or base_hp
            if hp - cfg.cost < (opts.min_health or 20) then
                M.deactivate_boost(state)
                state.boost.reason = "critical_health"
                return state.boost
            end
            state.stats.health = math.min(state.stats.max_health, hp - cfg.cost)
        elseif cfg.resource == "stamina" then
            state.stats.stamina = math.max(0, (state.stats.stamina or 100) - cfg.cost)
        elseif cfg.resource == "radiation" then
            state.stats.radiation = (state.stats.radiation or 0) + cfg.cost
        end
    end
    state.boost = { active = true, mode = mode, overload = overload, max_weight = state.stats.max_weight }
    return state.boost
end

return M
