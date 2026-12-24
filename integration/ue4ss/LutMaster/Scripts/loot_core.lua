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

function M.capacity(limit, policy)
    local t=policy.thresholds or {70,90,100}
    assert(limit>0 and 0<t[1] and t[1]<t[2] and t[2]<t[3] and t[3]<=100)
    assert((policy.extra_overweight_kg or 0)>=0)
    return limit*t[3]/100
end

function M.accept(current,limit,kg,rate,priority,p)
    local cap=M.capacity(limit,p)
    local t=p.thresholds or {70,90,100}
    if current+kg>cap+0.000001 then
        return current+kg<=cap+(p.extra_overweight_kg or 0)+0.000001
            and rate~=nil and rate>=(p.vpk_100 or 1000)
    end
    if current>=limit*t[2]/100 then return priority end
    return current<limit*t[1]/100 or priority or (rate and rate>=(p.vpk_70 or 100))
end

local function protected(i)
    return i.quest or i.equipped or i.marked or i.protected or i.owned or i.accessible==false
end

local function make_room(inv,remaining,current,limit,item,p,priority)
    local function fits(w)
        return M.accept(w,limit,item.weight,vpk(item),priority,p)
    end
    if fits(current) then return current end
    if not p.replace_cheaper or current+item.weight<=M.capacity(limit,p) then return end
    local candidates={}
    for _,i in ipairs(inv) do
        if not protected(i) and i.weight>0 and i.value and vpk(i)<vpk(item) then
            candidates[#candidates+1]=i
        end
    end
    table.sort(candidates,function(a,b) return vpk(a)<vpk(b) end)
    local drop,cost={},0
    for _,i in ipairs(candidates) do
        cost=cost+i.value
        if cost>=item.value then return end
        drop[i]=true
        current=current-i.weight
        if fits(current) then
            for j=#inv,1,-1 do
                if drop[inv[j]] then
                    local old=table.remove(inv,j)
                    old.distance,old.accessible,old.owned,old.quest=0,true,false,false
                    remaining[#remaining+1]=old
                end
            end
            return current
        end
    end
end

-- One event per continuous Use press on the same source. Release cancels/rearms.
local function use_hold(ms)
    assert(ms>0)
    local start,source,fired
    return function(now,target,down)
        if not down or not target then start,source,fired=nil,nil,nil
        elseif not start or source~=target or now<start then start,source=now,target
        elseif not fired and now-start>=ms then fired=true; return true end
        return false
    end
end

function M.is_protected(item,radius)
    return protected(item) or not item.distance or item.distance>radius
        or item.accessible~=true or item.owned~=false or item.quest~=false
end

local function collect(state, profile, opts, confirmed)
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

    assert(({normal=true,cash=true,hybrid=true,overload=true})[mode])
    assert(buyback>=10 and buyback<=100 and commission>=0 and commission<=100)
    if wp then M.capacity(max_weight,wp) end
    local seen={}
    for _,list in ipairs({state.inventory or {},state.sources or {}}) do
        for _,i in ipairs(list) do
            assert(i.id and not seen[i.id] and i.weight>=0 and i.weight<math.huge)
            seen[i.id]=true
        end
    end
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
        assert(item.value>=0 and item.value<math.huge)
        local gear=item.category=="weapon" or item.category=="armor"
        if gear then assert(item.condition>=0 and item.condition<=100) end
        local payout=math.floor(item.value*1.0*(gear and item.condition or 100)*buyback*(100-commission)/1000000)
        local action = profile[item.category] or "ignore"
        if item.category == "ammo" and opts.equipped_ammo and opts.equipped_ammo[item.ammo_type] and action == "ignore" then
            action = "take"
        end
        if M.is_protected(item, radius) or (opts.blacklist and opts.blacklist[item.id]) then
            action = "ignore"
        elseif action~="ignore" and not (opts.whitelist and opts.whitelist[item.id]) then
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
            elseif mode=="overload" and (action=="sell" or action=="take") then
                action=max_weight and current_weight+item.weight>max_weight and "sell" or "take"
            end
        end
        if action=="sell" and (not confirmed or payout<=0) then action="ignore" end
        if action=="take" and wp then
            local priority=item.priority or (opts.whitelist and opts.whitelist[item.id])
                or (wp.priority and wp.priority[item.category]) or (wp.vpk_90 and vpk(item)>=wp.vpk_90)
            local w=make_room(staged.inventory,remaining,current_weight,max_weight,item,wp,priority)
            if w then current_weight=w else action="ignore" end
        end

        if action == "take" then
            table.insert(staged.inventory, item)
            current_weight = current_weight + (item.weight or 0)
            report.taken = report.taken + 1
        elseif action == "sell" then
            local c=payout
            assert(staged.coupons+c>staged.coupons and staged.coupons+c<=2147483647)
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

function M.collect(state,profile,opts)
    return collect(state,profile,opts,false)
end

-- Pass the current source snapshot and its stable identity on every Use input sample.
function M.use_session(profile,opts)
    local held=use_hold(opts.use_hold_ms or 1000)
    return function(now,target,down,state)
        if held(now,target,down) then return collect(state,profile,opts,true) end
    end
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
