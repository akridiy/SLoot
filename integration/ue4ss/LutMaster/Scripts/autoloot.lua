-- LutMaster real native autoloot engine (zero third-party mod dependencies).
-- Uses confirmed Stalker 2 methods: SetInteractionTarget, OpenLootMenu, CloseLootMenu,
-- InventoryWidgetTakeAllItems, LootTakeAllHoldStarted/Released, LootTakeItemAction, UIInventoryTakeItem.
local config = require("config")
local corpses = require("corpse_survey")
local native_inventory = require("native_inventory")
local unwrap = require("utils").unwrap_obj
local M = {}
local function try(fn)
    local ok, val = pcall(fn)
    if ok then return val end
    return nil
end

local function valid(obj)
    return obj ~= nil and try(function() return obj:IsValid() end) == true
end

local function cls(obj)
    return valid(obj) and try(function() return obj:GetClass():GetFName():ToString() end)
end

local function active_inv(controller)
    local list = try(function() return FindAllOf("W_Inventory_C") end) or {}
    for _, w in ipairs(list) do
        if cls(w) == "W_Inventory_C" and try(function() return w:IsVisible() end) == true then
            local owner = try(function() return w:GetOwningPlayer() end)
            if not valid(owner) or not valid(controller)
               or tostring(try(function() return owner:GetFullName() end)) == tostring(try(function() return controller:GetFullName() end)) then
                local grid = try(function() return w.InventoryWidget end)
                if valid(grid) and try(function() return grid:IsVisible() end) == true then
                    return w
                end
            end
        end
    end
    return nil
end

local function get_container_interaction(body)
    if not valid(body.actor) then return nil end
    local ic_class = StaticFindObject("/Script/Stalker2.ItemContainerInteractionComponent")
    if valid(ic_class) then
        local ic = try(function() return body.actor:GetComponentByClass(ic_class) end)
        if valid(ic) then return ic end
    end
    local compClass = StaticFindObject("/Script/Engine.ActorComponent")
    local comps = try(function() return body.actor:K2_GetComponentsByClass(compClass) end)
    if type(comps) == "table" then
        for _, raw in ipairs(comps) do
            local c = unwrap(raw)
            if c then
                local cname = tostring(try(function() return c:GetClass():GetFullName() end))
                if cname:find("ItemContainerInteractionComponent", 1, true) then
                    return c
                end
            end
        end
    end
    return nil
end

local function interaction_type_for(ic)
    local cname = tostring(cls(ic) or "")
    if cname:find("Hold", 1, true) then return 1 end -- EInteractionType::Hold
    return 4 -- EInteractionType::SingleClick
end

local function trigger_interact(controller, actor, ic)
    if not valid(controller) or not valid(actor) then
        return false, "invalid_target"
    end
    return pcall(function()
        return controller:OnInteractTriggered(actor, interaction_type_for(ic), 0)
    end)
end

local opt=config.loot_options
local rules=require("loot_rules")
-- Loot range is a sphere, including rooms above and below the player.
-- Recheck positions before each interaction because queued actors can move.
local function reachable(pawn,actor,radius)
    if not valid(actor) or not valid(pawn) then return false,"invalid" end
    local within=try(function()
        local a,b=pawn:K2_GetActorLocation(),actor:K2_GetActorLocation()
        local x,y,z=a.X-b.X,a.Y-b.Y,a.Z-b.Z
        return x*x+y*y+z*z <= (radius*100)^2
    end)
    if within then return true,"ok" end
    return false,within==false and "distance" or "unknown"
end
M.reachable=reachable

local own_drops={}
local function own(pawn,actor,id)
    if not opt.ignore_own_drops then return false end
    if own_drops[id] then return true end
    local owner=unwrap(try(function() return actor:GetOwner() end))
    local instigator=unwrap(try(function() return actor:GetInstigator() end))
    local name=try(function() return pawn:GetFullName() end)
    return name and ((owner and try(function() return owner:GetFullName() end)==name)
        or (instigator and try(function() return instigator:GetFullName() end)==name))
end

-- Some spawned containers have no instigator. Mark only newly created, close
-- containers after a player drop, never the existing objects under the player's feet.
function M.watch_drops()
    if not opt.ignore_own_drops or type(RegisterHook)~="function" then return end
    local function on_drop(ctx)
        local inv=unwrap(ctx)
        local pc=inv and try(function() return inv:GetOwningPlayer() end)
        local pawn=pc and unwrap(try(function() return pc.Pawn end))
        if not pawn then return end
        local function nearby()
            local ids={}
            local pos=try(function() return pawn:K2_GetActorLocation() end)
            if not pos then return ids end
            for _,raw in ipairs(try(function() return FindAllOf("ItemContainerInteractionComponent") end) or {}) do
                local ic=unwrap(raw)
                local a=ic and unwrap(try(function() return ic:GetOwner() end))
                if a and cls(a)=="BP_StaticItemContainer_C" then
                    local id=try(function()
                        local p=a:K2_GetActorLocation()
                        if (p.X-pos.X)^2+(p.Y-pos.Y)^2+(p.Z-pos.Z)^2<350^2 then return a:GetFullName() end
                    end)
                    if id then ids[id]=true end
                end
            end
            return ids
        end
        local before=nearby()
        ExecuteWithDelay(300,function() ExecuteInGameThread(function()
            if valid(pawn) then
                for id in pairs(nearby()) do if not before[id] then own_drops[id]=true end end
            end
        end) end)
    end
    for _,event in ipairs({"UIInventoryDropItem","OnDropToEmptyPlace","OnDropItemHoldTriggered"}) do
        pcall(RegisterHook,"/Script/Stalker2.InventoryNew:"..event,on_drop)
    end
end

-- Opening the inventory can clear all three interaction pointers. Remember
-- only a body opened by this session, tied to the exact pawn, window and grid.
local opened_body
function M.clear_source() opened_body=nil end
local function loot_grid_id(inv,opening)
    if not valid(inv) then return nil end
    return try(function()
        if not inv:IsVisible() then return nil end
        local grid=inv.LootGridWidget
        -- A loot grid may still be collapsed on the inventory's first frame.
        if not valid(grid) then return nil end
        if not opening and not grid:IsVisible() and not inv.LootOverlay:IsVisible() then return nil end
        return inv:GetFullName().."|"..grid:GetFullName()
    end)
end
local function binding(pawn,inv,opening)
    local grid=loot_grid_id(inv,opening)
    return grid and try(function() return pawn:GetFullName().."|"..grid end)
end
local function bind(pawn,inv,body)
    local key=binding(pawn,inv,true)
    opened_body=key and {key=key,actor=body.actor,id=body.id} or nil
end

local function open_body_menu(controller, pawn, body)
    if not reachable(pawn,body.actor,100) then return false end
    local ic = get_container_interaction(body)
    if not valid(ic) then
        print("[LutMasterAutoLoot] missing ItemContainerInteractionComponent on " .. tostring(body.id) .. "\n")
        return false
    end
    local old_delay = try(function() return pawn.ObjectInteractDelay end)
    pcall(function() pawn.ObjectInteractDelay = 0.0 end)
    pcall(function() pawn:EnableInteractions() end)
    M.clear_source()
    local ok, response = pcall(function() return pawn:SetInteractionTarget(ic) end)
    local set_ok = ok and response ~= false
    local opened_ok = set_ok
    if set_ok then
        ok, response = pcall(function() return pawn:OpenLootMenu() end)
        if not ok then ok, response = trigger_interact(controller, body.actor, ic) end
        opened_ok = ok and response ~= false
    end
    if old_delay ~= nil then
        pcall(function() pawn.ObjectInteractDelay = old_delay end)
    end
    print(string.format("[LutMasterAutoLoot] open_body dist=%.1fm set=%s open=%s id=%s\n",
        body.distance or 0, tostring(set_ok), tostring(opened_ok), tostring(body.id)))
    return set_ok and opened_ok
end

local function poll_for_inventory(controller, attempts_left, on_ready, on_fail)
    local inv = active_inv(controller)
    if inv then
        on_ready(inv)
        return
    end
    if attempts_left <= 0 then
        on_fail()
        return
    end
    ExecuteWithDelay(50, function()
        ExecuteInGameThread(function()
            poll_for_inventory(controller, attempts_left - 1, on_ready, on_fail)
        end)
    end)
end

function M.find_nearby_bodies(pawn, radius_m, controller)
    local r = radius_m or (config.loot_radius_uu and (config.loot_radius_uu / 100)) or 100
    if r < 5 then r = 5 elseif r > 100 then r = 100 end
    local res = corpses.inspect(pawn, r)
    if not res then return {}, 0, 0 end
    return res.bodies or {},res.nearby or 0,res.unknown or 0
end

-- The panel only needs the player's inventory. A nearby loot source is optional.
function M.open_nearby_loot(controller, pawn, radius_m, on_ready, on_empty)
    local existing = active_inv(controller)
    if existing then
        on_ready(existing, {})
        return true
    end
    local ok_can, can_inv = pcall(function() return pawn:CanUseInventory() end)
    if ok_can and can_inv == false then
        print("[LutMasterAutoLoot] inventory locked\n")
        if on_empty then on_empty("locked") end
        return false
    end
    local bodies = M.find_nearby_bodies(pawn, radius_m, controller)
    local with_body
    for i,body in ipairs(bodies) do
        if open_body_menu(controller,pawn,body) then
            with_body=true
            bodies[1],bodies[i]=body,bodies[1]
            break
        end
    end
    local function failed()
        if on_empty then on_empty("timeout") end
    end
    local function backpack()
        if not valid(pawn) or not valid(controller) then failed();return false end
        M.clear_source()
        local ok, result = pcall(function() return pawn:StartUseBackpack() end)
        if not ok or result == false then
            if on_empty then on_empty("unavailable") end
            return false
        end
        poll_for_inventory(controller,40,function(inv)
            print("[LutMasterAutoLoot] inventory ready via backpack\n")
            on_ready(inv,{})
        end,failed)
        return true
    end
    if not with_body then return backpack() end
    -- OpenLootMenu can accept a target without actually presenting a window.
    poll_for_inventory(controller, 12, function(inv)
        print("[LutMasterAutoLoot] inventory ready via loot\n")
        bind(pawn,inv,bodies[1])
        on_ready(inv,bodies)
    end,backpack)
    return true
end

function M.take_all_current(inv)
    if not valid(inv) then return 0, "no_inv" end
    local before = native_inventory.loot_count(inv)
    if before == 0 then return 0, "empty" end
    local ok1 = pcall(function() inv:InventoryWidgetTakeAllItems() end)
    local snapshot = native_inventory.loot(inv)
    if not snapshot then return 0,"closed" end
    local after = snapshot.shown
    if after >= before then
        pcall(function() inv:LootTakeAllHoldStarted() end)
        pcall(function() inv:LootTakeAllHoldReleased() end)
        snapshot = native_inventory.loot(inv)
        if not snapshot then return 0,"closed" end
        after = snapshot.shown
    end
    local moved = math.max(0, before - after)
    print(string.format("[LutMasterAutoLoot] take_all_current ok=%s before=%d after=%d moved=%d\n",
        tostring(ok1), before, after, moved))
    return moved, moved > 0 and "ok" or "no_change"
end

function M.ground_mass(it)
    local preset=try(function() return it.ic.PresetItemContainerPrototypeID end)
    if type(preset)=="number" and preset>0 then return opt.ground_kg[preset] end
end

local function guarded()
    return opt.smart_weight or opt.limit_weight or next(opt.excluded) or next(rules.excluded)
end

local function take(inv,row,amount,budget)
    local slot=row.widget
    if rules.excludes(row) or not valid(slot) or try(function() return slot:IsVisible() end)~=true
        or row.uid~=native_inventory.uid(slot) then return false end
    local total=tonumber(row.count) or 1
    if amount<1 or amount>total then return false end
    if budget.free then
        native_inventory.describe(inv,row)
        local quest=budget.best and budget.quest_ids and budget.quest_ids[row.uid] and rules.quest_priority(row)
        if budget.best and (not row.uid or rules.locked[row.uid] or (not quest and (rules.quest_priority(row) or not row.price
            or row.price~=budget.prices[row.uid]))) then return false end
        if quest then rules.reserve_quest(budget,row.kg and row.kg*amount/total)
        elseif not rules.reserve(budget,row.kg and row.kg*amount/total,row) then return false end
    end
    if amount<total then
        if native_inventory.action(inv,row,"take",amount) then return true end
        budget.reason=budget.reason or "split"
        return false
    end
    local old_hover=try(function() return inv.HoveredItem end)
    local ok=pcall(function()
        inv.HoveredItem=slot
        if inv.HoveredItem:GetFullName()~=row.id or row.uid~=native_inventory.uid(slot) then error("slot changed") end
        inv:LootTakeItemAction()
    end)
    pcall(function() inv.HoveredItem=valid(old_hover) and old_hover or nil end)
    return ok
end

local function same_item(a,b)
    if rules.key(a)~=rules.key(b) or a.count~=b.count then return false end
    if a.uid then return b.uid==a.uid end
    return a.id==b.id and not b.uid
end
local function resolve(snap,item)
    if not snap then return end
    for _,row in ipairs(snap.cards) do
        if same_item(item,row) then return row end
    end
end

-- Incoming first. Never send the outgoing command until both grids confirm receipt.
function M.swap_selected(inv,item,current,done)
    local policy=opt.weight_policy
    if not opt.smart_weight or not policy.replace_cheaper or not item or not item.uid
        or item.parts or (tonumber(item.count) or 1)~=1 or not current() then return false end
    local function read(grid)
        if not grid or grid.truncated or grid.shown~=#grid.cards then return end
        local map={}
        for _,r in ipairs(grid.cards) do
            if not r.uid or map[r.uid] then return end
            map[r.uid]=r
        end
        return map
    end
    local function safe(r)
        return r and native_inventory.live(r) and not r.quest and not rules.excludes(r)
            and try(function() return r.widget.SlotState.Quest:IsVisible() end)==false
            and not native_inventory.protected(r.widget) and rules.key(r)
            and (tonumber(r.count) or 1)==1
    end
    local function priced(r)
        if not safe(r) then return false end
        native_inventory.describe(inv,r)
        return r.kg and r.kg>0 and r.price and r.price>0
    end
    local bag,source=read(native_inventory.backpack(inv)),read(native_inventory.loot(inv))
    local weight=native_inventory.weight(inv)
    if not weight or not bag or not source or bag[item.uid] then return false end
    local incoming=source[item.uid]
    if not priced(incoming) or not same_item(item,incoming)
        or incoming.kg*1000<=rules.budget(weight).free+0.001 then return false end
    local old
    for uid,r in pairs(bag) do
        if not source[uid] and not policy.priority[r.category] and priced(r)
            and r.price<incoming.price and r.price/r.kg<incoming.price/incoming.kg
            and (not old or r.price<old.price) and weight.kg>=r.kg
            and rules.reserve(rules.budget({kg=weight.kg-r.kg,limit=weight.limit}),incoming.kg,incoming) then
            old=r
        end
    end
    if not old or not current() or not safe(incoming) then return false end
    local function identity(r) return {uid=r.uid,icon_full=r.icon_full,icon_name=r.icon_name,count=r.count,price=r.price,kg=r.kg} end
    local a,b=identity(incoming),identity(old)
    local function check(sent,n)
        if not current() then done("source"); return end
        local pack,loot=read(native_inventory.backpack(inv)),read(native_inventory.loot(inv))
        local function matches(r,id) return r and same_item(id,r) end
        if pack and loot and matches(pack[a.uid],a) and not loot[a.uid] then
            if sent then
                if not pack[b.uid] and matches(loot[b.uid],b) then done("ok"); return end
            elseif matches(pack[b.uid],b) and not loot[b.uid] then
                local r=pack[b.uid]
                if not priced(r) or r.price~=b.price or r.kg~=b.kg or not current()
                    or not take(inv,r,1,{}) then done("partial"); return end
                sent,n=true,0
            end
        end
        if n>=8 then done(sent and "partial" or "unconfirmed"); return end
        ExecuteWithDelay(80,function() ExecuteInGameThread(function() check(sent,n+1) end) end)
    end
    if not take(inv,incoming,1,{}) then return false end
    ExecuteWithDelay(80,function() ExecuteInGameThread(function() check(false,1) end) end)
    return true
end

function M.take_selected(inv,gallery,chosen_slots,budget)
    if not valid(inv) then return 0,"no_inv" end
    budget=budget or rules.budget(native_inventory.weight(inv))
    local all=not next(chosen_slots)
    if all and not guarded() then return M.take_all_current(inv) end
    local before=native_inventory.loot(inv)
    if not before or before.shown==0 then return 0,"empty" end
    local sent=0
    local order={}
    if budget.best then for i,item in ipairs(gallery) do if rules.quest_priority(item) then order[#order+1]=i end end end
    for i,item in ipairs(gallery) do if not budget.best or not rules.quest_priority(item) then order[#order+1]=i end end
    for _,i in ipairs(order) do local item=gallery[i]
        if all or chosen_slots[i] then
            local row=resolve(before,item)
            if sent>0 and (not row or not native_inventory.live(row)) then row=resolve(native_inventory.loot(inv),item) end
            if row and take(inv,row,tonumber(chosen_slots[i]) or tonumber(row.count) or 1,budget) then
                sent=sent+1
            end
        end
    end
    local after=native_inventory.loot(inv)
    if not after then return 0,"closed" end
    local moved=0
    for _,item in ipairs(before.cards) do
        if not resolve(after,item) then moved=moved+1 end
    end
    return math.min(sent,moved),budget.reason
end

local function interacted_actor(pawn)
    local actor = unwrap(try(function() return pawn:GetInteractedActor() end))
    if actor then return actor end
    local component = unwrap(try(function() return pawn.GetInteractedComponent and pawn:GetInteractedComponent() end))
    if component then return unwrap(try(function() return component:GetOwner() end)) end
end

function M.current_body(pawn,inv)
    local actor = interacted_actor(pawn)
    if not actor then
        local target = unwrap(try(function() return pawn:GetInteractionTarget() end))
        actor = target and unwrap(try(function() return target:GetOwner() end))
    end
    if not actor and opened_body and opened_body.key==binding(pawn,inv) then
        local saved=opened_body.actor
        if valid(saved) and try(function() return saved:GetFullName() end)==opened_body.id then actor=saved end
    end
    if not actor or corpses.is_dead(actor)~=true then return nil end
    local id = try(function() return actor:GetFullName() end)
    if id then return {actor=actor, id=id} end
end

-- SetInteractionTarget alone can dismiss W_Inventory_C on the following frame.
-- Open the requested source in the same game tick and wait for its own grid.
local function grid_signature(inv)
    local snap=inv and native_inventory.loot(inv)
    if not snap then return nil end
    local ids={}
    for _,item in ipairs(snap.cards) do
        ids[#ids+1]=tostring(item.uid or rules.key(item) or "?")..":"..tostring(item.count or 1)
    end
    table.sort(ids)
    return table.concat(ids,"|")
end
local function switch_body(controller, pawn, body, current, ready)
    if not current() then return end
    local previous=grid_signature(active_inv(controller))
    if not valid(body.actor) or corpses.is_dead(body.actor)~=true
        or not open_body_menu(controller,pawn,body) then
        ready(nil)
        return
    end
    local function check(n)
        if not current() then return end
        local inv = active_inv(controller)
        local actor = interacted_actor(pawn)
        local id = actor and try(function() return actor:GetFullName() end)
        local signature=grid_signature(inv)
        if signature and (id==body.id or (not actor and signature~=previous)) then
            bind(pawn,inv,body)
            ready(inv)
            return
        end
        -- A successful OpenLootMenu can leave the backpack visible without opening
        -- the requested body's loot. Try the native interact event once, then
        -- still require the same owner/grid confirmation before exposing items.
        if n == 4 and reachable(pawn,body.actor,100)
            and corpses.is_dead(body.actor)==true then
            local ic=get_container_interaction(body)
            if valid(ic) then
                local ok,result=trigger_interact(controller,body.actor,ic)
                print(string.format("[LutMasterAutoLoot] switch fallback interact=%s\n",tostring(ok and result~=false)))
            end
        end
        if n >= 14 then
            print(string.format("[LutMasterAutoLoot] switch timeout visible=%s owner=%s\n",
                tostring(inv~=nil),tostring(id==body.id)))
            ready(nil)
            return
        end
        if not inv and n == 2 then open_body_menu(controller,pawn,body) end
        ExecuteWithDelay(65,function() ExecuteInGameThread(function() check(n+1) end) end)
    end
    ExecuteWithDelay(100,function() ExecuteInGameThread(function() check(1) end) end)
end

M.select_body=switch_body

-- One recovery per action, only while the initiating panel is still active.
function M.restore_if_closed(controller,pawn,body,current,done)
    if not current() then return end
    if not body or body.stash or active_inv(controller) then done(); return end
    switch_body(controller,pawn,body,current,done)
end

local function is_yellow_or_better(row)
    local k = row.condition_kind or (row.broken and "broken" or "good")
    if k == "broken" then return false end
    if row.durability ~= nil and row.durability < 40 then return false end
    return true
end

local function category_match(row,mode,rad)
    local cat=row.category
    if mode=="needed" then
        return cat=="medkit" or cat=="bandage" or cat=="energy" or cat=="ammo"
            or ((rad or 0)>0 and (cat=="antirad" or cat=="vodka"))
    end
    if mode=="weapons_all" then return cat=="weapon" end
    if mode=="weapons_intact" then return cat=="weapon" and is_yellow_or_better(row) end
    if mode=="artifacts" then return cat=="artifact" end
    if mode=="valuable" then
        if cat=="artifact" or cat=="attachment" or cat=="detector" or cat=="pda" then return true end
        if cat=="weapon" or cat=="armor" then
            return is_yellow_or_better(row) and not (not row.durability and (row.icon_full or ""):lower():find("t_inv_pm",1,true))
        end
    end
    return false
end

function M.stash(pawn)
    local actor=interacted_actor(pawn)
    local name=actor and cls(actor)
    if name=="BP_PlayerStash_C" or name=="PlayerStash" then
        return {actor=actor,id=try(function() return actor:GetFullName() end),stash=true}
    end
end

function M.prepare(inv,mode,pawn)
    local batch=rules.budget(native_inventory.weight(inv),mode=="best")
    if mode=="best" then batch.best=true; batch.prices={}; batch.quest_ids={} end
    batch.rad=tonumber(try(function() return pawn:GetRadiation() end)) or 0
    if mode=="raid" then
        batch.left=rules.deficits(native_inventory.backpack(inv),native_inventory.calibers(inv))
    end
    return batch
end

function M.wanted(row,mode,batch)
    if rules.excludes(row) then return false end
    if mode=="all" then return true end
    if mode=="search" then return rules.matches(row,rules.query) end
    if mode=="raid" then return (batch.left[rules.stock_key(row)] or 0)>0 end
    if mode=="unload" then return row.category=="weapon" end
    return category_match(row,mode,batch and batch.rad)
end

local function process(inv,body,mode,batch)
    if mode=="all" and not guarded() then return M.take_all_current(inv) end
    local snap=native_inventory.loot(inv)
    if not snap or mode=="scan" then return 0 end
    local chosen={}
    for i,row in ipairs(snap.cards) do
        if mode=="search" then native_inventory.describe(inv,row) end
        if mode=="selected" or batch.best then
            for _,p in ipairs(batch.plan[body.id] or {}) do
                if same_item(p.item,row) then
                    chosen[i]=p.amount
                    if batch.best and row.uid then
                        batch.prices[row.uid]=p.item.price
                        if rules.quest_priority(p.item) then batch.quest_ids[row.uid]=true end
                    end
                    break
                end
            end
        elseif M.wanted(row,mode,batch) then
            if mode=="raid" then
                local key=rules.stock_key(row)
                local n=math.min(tonumber(row.count) or 1,batch.left[key])
                chosen[i]=n
                batch.left[key]=batch.left[key]-n
            elseif mode=="unload" then
                if batch.free then
                    batch.reason="unknown"
                else
                    local live=resolve(native_inventory.loot(inv),row)
                    if live and native_inventory.action(inv,live,"unload") then batch.actions=(batch.actions or 0)+1 end
                    if rules.strip then
                        live=resolve(native_inventory.loot(inv),row)
                        if live and native_inventory.action(inv,live,"strip") then batch.actions=(batch.actions or 0)+1 end
                    end
                end
            else chosen[i]=true end
        end
    end
    if not next(chosen) then return 0 end
    return M.take_selected(inv,snap.cards,chosen,batch)
end

-- All collection modes use the same source checks, cancellation and return path.
function M.collect_bodies(controller, pawn, radius_m, mode, original, current, done, plan, single)
    local batch=M.prepare(active_inv(controller),mode,pawn)
    batch.plan=plan
    local bodies = M.find_nearby_bodies(pawn,radius_m,controller)
    if original and original.stash then
        local stash=M.stash(pawn)
        bodies=stash and stash.id==original.id and reachable(pawn,stash.actor,radius_m)
            and (mode=="raid" or mode=="scan" or mode=="selected") and {stash} or {}
    end
    if single and not (original and original.stash) then
        local selected={}
        for _,b in ipairs(bodies) do if original and b.id==original.id then selected={b}; break end end
        bodies=selected
    end
    if mode=="selected" or batch.best then
        local targets={}
        for _,b in ipairs(bodies) do if plan[b.id] then targets[#targets+1]=b end end
        bodies=targets
    end
    local records={}
    local processed, moved = 0, 0
    local function finish()
        if not current() then return end
        print(string.format("[LutMasterAutoLoot] batch mode=%s bodies=%d/%d moved=%d visible=%s\n",
            mode,processed,#bodies,moved,tostring(active_inv(controller)~=nil)))
        done(processed,moved,#bodies,batch,records)
    end
    if #bodies==0 then finish(); return end
    local first
    for i,body in ipairs(bodies) do
        if original and body.id==original.id then
            bodies[1],bodies[i]=body,bodies[1]
            first=body
            break
        end
    end
    local anchor=original or bodies[1]
    local function restore()
        if not current() then return end
        if anchor.stash then finish(); return end
        local shown=M.current_body(pawn,active_inv(controller))
        if active_inv(controller) and shown and shown.id==anchor.id then
            finish()
        else
            switch_body(controller,pawn,anchor,current,finish)
        end
    end
    local function step(i)
        if not current() then return end
        if i>#bodies then restore(); return end
        local body=bodies[i]
        local function collect(inv)
            if not current() then return end
            if not inv or not reachable(pawn,body.actor,radius_m) then
                -- Skip a rejected body without running a transfer against the previous grid.
                if i<#bodies and active_inv(controller) then
                    ExecuteWithDelay(40,function() ExecuteInGameThread(function() step(i+1) end) end)
                else restore() end
                return
            end
            local count=process(inv,body,mode,batch)
            moved=moved+count
            processed=processed+1
            ExecuteWithDelay(80,function() ExecuteInGameThread(function()
                if not current() then return end
                local live=active_inv(controller)
                local source=M.stash(pawn) or M.current_body(pawn,live)
                local snap=live and source and source.id==body.id and native_inventory.loot(live)
                if snap then
                    for _,row in ipairs(snap.cards) do native_inventory.describe(live,row) end
                    records[body.id]=rules.record(snap.cards,body,i)
                end
                step(i+1)
            end) end)
        end
        local inv=active_inv(controller)
        local actor=inv and interacted_actor(pawn)
        local matches=not actor or try(function() return actor:GetFullName() end)==body.id
        if i==1 and first and matches and inv and native_inventory.loot(inv) then collect(inv)
        elseif body.stash then collect(nil)
        else switch_body(controller,pawn,body,current,collect) end
    end
    step(1)
end

local function read_player_slots(inv)
    if not valid(inv) then return {}, false end
    local grid = try(function() return inv.InventoryWidget end)
    if not valid(grid) then return {}, false end
    local widgets = try(function() return grid.Widgets end)
        or try(function() return grid.GridWidget.Widgets end)
    if not widgets then return {}, false end
    local slots, seen, visited = {}, {}, 0
    local ok = pcall(function()
        widgets:ForEach(function(_, entry)
            visited = visited + 1
            if visited > 2048 then return true end
            local slot = unwrap(entry)
            if not valid(slot) then return end
            local id = try(function() return slot:GetFullName() end)
            if type(id) ~= "string" or seen[id] then return end
            if try(function() return slot:IsVisible() end) ~= true then return end
            local brush = try(function() return slot.ItemImage.ImageObj.Brush end)
            local icon = brush and try(function() return brush.ResourceObject end)
            if not valid(icon) then return end
            seen[id] = true
            slots[#slots + 1] = slot
        end)
    end)
    return slots, ok and visited <= 2048
end

-- Disabled per user request: never mutate player HP/bleeding/radiation automatically.
function M.auto_apply_meds()
    return { used_count = 0, disabled = true }
end

local function read_slot_qty(slot)
    local widget = try(function() return slot.StackAmount end)
    if not valid(widget) or try(function() return widget:IsVisible() end) ~= true then return 1 end
    local parent = try(function() return widget:GetParent() end)
    if valid(parent) and try(function() return parent:IsVisible() end) ~= true then return 1 end
    local raw = try(function() return widget:GetText():ToString() end)
    local num = type(raw) == "string" and tonumber(raw:match("^%s*(%d+)%s*$"))
    if not num or num <= 0 or num >= 9999 then return 1 end
    return num
end

local function read_slots_qty(slots)
    local total = 0
    for _, slot in ipairs(slots) do
        total = total + read_slot_qty(slot)
    end
    return total
end

-- The grid can recycle every slot during LootTakeItemAction. Carry only
-- scalar progress between ticks and resolve the next slot from a fresh grid.
function M.dump_inventory_to_body(inv, on_done, is_current)
    local grid_id=loot_grid_id(inv)
    if not grid_id or not native_inventory.loot(inv) then
        if on_done then on_done(0,"loot_closed") end
        return 0,"loot_closed"
    end
    local skipped={}
    local attempts,moved=0,0
    local max_attempts,previous
    local function finish(reason)
        print(string.format("[LutMasterDump] done=%s commands=%d moved=%d\n",reason,attempts,moved))
        if on_done then on_done(moved,reason) end
    end
    local step
    local function later(ms)
        ExecuteWithDelay(ms,function() ExecuteInGameThread(step) end)
    end
    step=function()
        if is_current and not is_current() then return end
        if grid_id~=loot_grid_id(inv) then
            finish("closed")
            return
        end
        local slots,complete=read_player_slots(inv)
        if not complete then finish("unreadable"); return end
        local qty=read_slots_qty(slots)
        if not max_attempts then
            -- Bound retries even if the native UI reports inconsistent counts.
            max_attempts=qty+#slots
            print(string.format("[LutMasterDump] start slots=%d quantity=%d\n",#slots,qty))
        end
        if previous then
            local delta=previous.qty-qty
            if delta<0 then finish("reversed"); return end
            if delta>0 then
                moved=moved+delta
            elseif previous.checks<2 then
                previous.checks=previous.checks+1
                later(65)
                return
            else
                -- A rejected command must not be sent again to the same item.
                skipped[previous.id]=true
            end
        end
        if #slots==0 or attempts>=max_attempts then
            finish(moved>0 and "ok" or "empty")
            return
        end
        for _,slot in ipairs(slots) do
            local id=native_inventory.uid(slot) or try(function() return slot:GetFullName() end)
            if id and not skipped[id] and not native_inventory.protected(slot) then
                previous={id=id,qty=qty,checks=0}
                attempts=attempts+1
                local ok=try(function()
                    inv.HoveredItem=slot
                    local hover=inv.HoveredItem
                    if not valid(hover) or hover:GetFullName()~=slot:GetFullName() then return false end
                    inv:LootTakeItemAction()
                    return true
                end)
                -- Neither slot nor the previous HoveredItem is safe after the call.
                if valid(inv) then pcall(function() inv.HoveredItem=nil end) end
                if not ok then finish("rejected"); return end
                later(50)
                return
            end
        end
        finish(moved>0 and "ok" or attempts>0 and "no_change" or "empty")
    end
    step()
    return 0,"started"
end

-- Find nearby non-corpse loot (loose ground items, weapons, crates, backpacks; stashes excluded).
local NON_LOOT_WORDS = {
    "door", "gate", "ladder", "bed_", "_bed", "chair", "bench", "campfire", "bonfire",
    "radio_", "_radio", "switch", "button", "lever", "valve", "npc", "trader", "vendor",
    "dialog", "sleep", "elevator", "lift", "toilet", "guitar",
    "stash", "cache", "secret", "trap", "pda",
}
local WEAPON_AMMO_WORDS = {
    "weapon", "gun", "rifle", "pistol", "shotgun", "smg", "wpn", "_ak", "m870", "pm_",
}
local function short_actor_name(id)
    if type(id) ~= "string" then return "" end
    return id:match("([^.:/]+)$") or id
end
local function has_any_word(low, list)
    for _, kw in ipairs(list) do
        if low:find(kw, 1, true) then return true end
    end
    return false
end

local function ground_asset(actor)
    local paths,seen={},{}
    local function add(component)
        if not valid(component) then return end
        for _,field in ipairs({"StaticMesh","SkeletalMesh"}) do
            local asset=try(function()return component[field] end)
            local path=valid(asset) and try(function()return asset:GetFullName()end)
            if path and not seen[path] then paths[#paths+1]=path;seen[path]=true end
        end
    end
    for _,class in ipairs({"StaticMeshComponent","SkeletalMeshComponent"}) do
        local c=try(function()return StaticFindObject("/Script/Engine."..class)end)
        if valid(c) then
            add(try(function()return actor:GetComponentByClass(c)end))
            local all=try(function()return actor:K2_GetComponentsByClass(c)end)
            if type(all)=="table" then for _,raw in ipairs(all) do add(unwrap(raw)) end end
        end
    end
    return table.concat(paths," "):lower()
end

-- Classify only visible assets; a mixed or unknown container stays in All.
local function ground_category(low,asset)
    local function classify(value)
        -- Loose artifacts use SingleClickComponent and often have no mesh path.
        if value:find("bp_%a?art[ie]fact%w*_c") or has_any_word(value,{"/artifacts/","/artefacts/"}) then
            return "artifact"
        end
        if has_any_word(value,{"/weapons/","/weapon/","/attachments/","/standard/weapons/"}) then return "weapon" end
        if has_any_word(value,{"/ammo/","/ammunition/","ammo_","_ammo","bullet","cartridge","shell"}) then return "ammo" end
        if has_any_word(value,{"/food/","/medicine/","/meds/","medkit","med_kit","bandage","antirad","anti_rad","bread","sausage","water","vodka","beer","energy_drink","energydrink","nonstop","canned","conserv","healthbox"}) then return "supplies" end
        if has_any_word(value,WEAPON_AMMO_WORDS) then return "weapon" end
    end
    local found={}
    for path in asset:gmatch("/[^%s]+") do
        if has_any_word(path,{"/quest/","/questitems/","/quest_items/"}) then found.quest=true end
        local c=classify(path); if c then found[c]=true end
    end
    local c=classify(low); if c then found[c]=true end
    local one,n=nil,0
    for k in pairs(found) do one=k;n=n+1 end
    return n==1 and one~="quest" and one or nil
end
M.ground_category=ground_category
function M.find_ground_weapons(pawn, radius_m, ammo_only, controller, manual_request)
    if not valid(pawn) then return {} end
    local me = try(function() return pawn:K2_GetActorLocation() end)
    if not me or type(me.X) ~= "number" then return {} end
    local max_m = math.max(5, math.min(radius_m or 100, 100))
    local results, seen = {}, {}
    local rej = { npc = 0, attach = 0, nonloot = 0, allow = 0, ammo = 0, dist = 0 }
    local comp_classes = {
        { name = "ItemContainerInteractionComponent", kind = "container" },
        { name = "ItemContainerHoldComponent",        kind = "container" },
        { name = "HoldComponent",                     kind = "pickup" },
        { name = "SingleClickComponent",              kind = "pickup" },
    }
    local comp_counts = {}
    local pickup_allow = {
        "weapon", "gun", "rifle", "pistol", "shotgun", "smg", "wpn",
        "ammo", "bullet", "shell", "grenade", "med", "health", "bandage",
        "antirad", "food", "bread", "sausage", "canned", "conserv", "nonstop", "water", "vodka", "beer",
        "energy", "artifact", "artefact", "detector", "item", "pickup",
        "loot", "box", "crate", "bag", "backpack", "case", "chest", "container",
    }
    local near_diag,near_seen = {},{}
    local function record_near(actor, comp_name, kind, dist, reason)
        if #near_diag >= 16 or dist > 8.0 then return end
        local ac = cls(actor) or "?"
        local id = try(function() return actor:GetFullName() end) or ""
        local key=id..":"..tostring(reason)
        if near_seen[key] then return end
        near_seen[key]=true
        near_diag[#near_diag + 1] = string.format("%s/%s@%.1fm[%s:%s]", short_actor_name(id), ac, dist, comp_name, reason)
    end
    local function consider_actor(actor, ic, kind, comp_name)
        if not valid(actor) or not valid(ic) then return end
        local ac = cls(actor) or ""
        if ac == "BP_AI_Human_C" or ac == "BP_Stalker2Character_C" or ac == "BP_PlayerStash_C" or ac == "PlayerStash" then
            rej.npc = rej.npc + 1
            return
        end
        local pos = try(function() return actor:K2_GetActorLocation() end)
        local dist = 999
        if pos and type(pos.X) == "number" then
            local dx = (pos.X - me.X) / 100.0
            local dy = (pos.Y - me.Y) / 100.0
            local dz = (pos.Z - me.Z) / 100.0
            dist = math.sqrt(dx*dx + dy*dy + dz*dz)
        end
        if valid(try(function() return actor:GetAttachParentActor() end)) then
            rej.attach = rej.attach + 1
            record_near(actor, comp_name, kind, dist, "attach")
            return
        end
        local id = try(function() return actor:GetFullName() end)
        if type(id) ~= "string" or seen[id] then return end
        -- Match against class + short actor name ONLY, never the full "/Game/_Stalker_2/..." map path
        -- (previously "talk" matched "stalker" and rejected 100% of world items!).
        local low = (short_actor_name(id) .. " " .. ac):lower()
        if has_any_word(low, NON_LOOT_WORDS) then
            rej.nonloot = rej.nonloot + 1
            record_near(actor, comp_name, kind, dist, "nonloot")
            return
        end
        if kind == "pickup" and not has_any_word(low, pickup_allow) then
            rej.allow = rej.allow + 1
            record_near(actor, comp_name, kind, dist, "allow")
            return
        end
        -- Direct interaction cannot filter a mixed container's contents.
        local asset=kind=="container" and ground_asset(actor) or ""
        local category=ground_category(low,asset)
        if kind=="pickup" and not category then asset=ground_asset(actor); category=ground_category(low,asset) end
        local ammo = has_any_word(low.." "..asset, {"ammo", "bullet", "shell","cartridge","ammunition"})
        local strict=type(ammo_only)=="string" and ammo_only~="all"
        if (strict and category~=ammo_only) or (ammo_only==true and not ammo and (kind == "container" or not has_any_word(low, WEAPON_AMMO_WORDS))) then
            rej.ammo = rej.ammo + 1
            record_near(actor, comp_name, kind, dist, "ammo")
            return
        end
        if not pos or type(pos.X) ~= "number" then return end
        local rejected
        if not (dist<=max_m) then rejected="distance"
        elseif not manual_request and own(pawn,actor,id) then rejected="own_drop" end
        if not rejected then
            seen[id] = true
            results[#results + 1] = { actor = actor, ic = ic, id = id, distance = dist, class_name = ac, kind = kind, ammo=ammo, category=category, asset=asset, unload = ammo_only==true and not ammo }
        else
            rej.dist = rej.dist + 1
            record_near(actor,comp_name,kind,dist,tostring(rejected)..":"..(category or "unknown")..":"..(asset or ""):sub(1,100))
        end
    end
    for _, entry in ipairs(comp_classes) do
        local list = try(function() return FindAllOf(entry.name) end)
        comp_counts[#comp_counts + 1] = string.format("%s=%d", entry.name, type(list) == "table" and #list or -1)
        if type(list) == "table" then
            for _, raw in ipairs(list) do
                local ic = unwrap(raw)
                if valid(ic) then
                    local owner = try(function() return ic:GetOwner() end)
                    consider_actor(owner, ic, entry.kind, entry.name)
                end
            end
        end
    end
    print("[LutMasterGroundScan] " .. table.concat(comp_counts, " ") .. "\n")
    if #near_diag > 0 then
        print("[LutMasterGroundNear] " .. table.concat(near_diag, " | ") .. "\n")
    end
    local cur_t = try(function() return pawn:GetInteractionTarget() end)
    if valid(cur_t) then
        local t_ow = try(function() return cur_t:GetOwner() end)
        print(string.format("[LutMasterGroundTarget] comp=%s owner=%s name=%s\n",
            tostring(cls(cur_t)), tostring(cls(t_ow)),
            short_actor_name(valid(t_ow) and (try(function() return t_ow:GetFullName() end) or "") or "")))
    end
    -- Artifact inspection can close the backpack. Finish loose items first.
    table.sort(results, function(a,b)
        if manual_request and (a.category=="artifact")~=(b.category=="artifact") then
            return b.category=="artifact"
        end
        return a.distance<b.distance
    end)
    for i_r = 1, math.min(#results, 5) do
        local r = results[i_r]
        if (r.distance or 999) <= 4.5 then
            print(string.format("[LutMasterGroundItem] #%d kind=%s dist=%.1fm cls=%s name=%s ammo=%s asset=%s\n",
                i_r, r.kind, r.distance or 0, r.class_name, short_actor_name(r.id),tostring(r.ammo),(r.asset or ""):sub(1,180)))
        end
    end
    if #results == 0 then
        local sample, seen_cls = {}, {}
        sample[#sample + 1] = string.format("rej(npc=%d att=%d nl=%d allow=%d ammo=%d dist=%d)",
            rej.npc, rej.attach, rej.nonloot, rej.allow, rej.ammo, rej.dist)
        local all_ic = try(function() return FindAllOf("ItemContainerInteractionComponent") end)
        if type(all_ic) == "table" then
            local shown_ex = 0
            for _, raw in ipairs(all_ic) do
                local ic = unwrap(raw)
                local ow = valid(ic) and try(function() return ic:GetOwner() end)
                local oc = valid(ow) and (cls(ow) or "?") or "nil"
                if oc ~= "BP_AI_Human_C" and not seen_cls[oc] then
                    seen_cls[oc] = true
                    sample[#sample + 1] = "ic:" .. oc
                end
                if oc ~= "BP_AI_Human_C" and shown_ex < 3 then
                    shown_ex = shown_ex + 1
                    local pos = try(function() return ow:K2_GetActorLocation() end)
                    local d = -1
                    if pos and type(pos.X) == "number" then
                        local dx, dy, dz = (pos.X - me.X)/100, (pos.Y - me.Y)/100, (pos.Z - me.Z)/100
                        d = math.sqrt(dx*dx + dy*dy + dz*dz)
                    end
                    sample[#sample + 1] = string.format("ex=%s(%.0fm)", oc, d)
                end
            end
        end
        print("[LutMasterGroundDiag] " .. table.concat(sample, " ") .. "\n")
    end
    return results
end

local function backpack_qty(inv)
    local slots, complete = read_player_slots(inv)
    if complete then return read_slots_qty(slots) end
end

-- Grid layout and the game's inventory data can arrive on different frames.
local function redraw_backpack(inv)
    local grid = try(function() return inv.InventoryWidget end)
    if valid(grid) then
        pcall(function() grid:InvalidateLayoutAndVolatility() end)
        pcall(function() grid:ForceLayoutPrepass() end)
    end
end

-- Speed up only the running player montage. Seeking or stopping it can
-- skip the inventory notify. No animation asset or global time scale changes.
local function fast_artifact_montage(pawn,previous)
    local mesh=pawn.Mesh
    if not valid(mesh) then return end
    local anim=mesh:GetAnimInstance()
    if not valid(anim) then return end
    local montage=anim:GetCurrentActiveMontage()
    if not valid(montage) then return end
    local name=montage:GetFullName():lower()
    if not name:find("/interactables/artifactpickup/mg_fp_player_",1,true)
        and not name:find("/inspectartifact/mg_fp_",1,true) then return end
    if name~=previous then
        anim:Montage_SetPlayRate(montage,100.0)
        print("[LutMasterArtifact] fast "..name.."\n")
    end
    return name
end

local function collect_ground_pass(controller, pawn, radius_m, ammo_only, on_done, is_current, source, manual_all, seen)
    local inv = active_inv(controller)
    if not inv then on_done(0, 0, nil, "closed"); return end
    local items={}
    for _,it in ipairs(M.find_ground_weapons(pawn, radius_m, ammo_only, controller, manual_all)) do
        if not seen[it.id] then seen[it.id]=true; items[#items+1]=it end
    end
    if #items == 0 then on_done(0, 0, nil, "empty"); return end

    local budget=rules.budget(native_inventory.weight(inv))
    local before = backpack_qty(inv)
    local original = source or M.current_body(pawn,inv)
    local saved = unwrap(try(function() return pawn:GetInteractionTarget() end))
    local saved_id = saved and try(function() return saved:GetFullName() end)
    local sent, switched, requested = 0, nil, {}
    local artifact_started=false
    local function restore_target()
        if not switched or not valid(pawn) then return end
        local target = unwrap(try(function() return pawn:GetInteractionTarget() end))
        -- A later action may already own the interaction target.
        if target and try(function() return target:GetFullName() end) ~= switched then return end
        switched = nil
        if valid(saved) then
            pcall(function() pawn:SetInteractionTarget(saved) end)
        else
            pcall(function() pawn:ResetInteractionTarget() end)
        end
    end
    local function current()
        return valid(controller) and valid(pawn) and (not is_current or is_current())
    end
    local function later(ms, fn)
        ExecuteWithDelay(ms, function() ExecuteInGameThread(fn) end)
    end
    local waits = {60, 100, 120, 200, 300, 360}
    local last_drawn, recovering
    local refresh = "none"
    local function target_disappeared()
        local remaining = {}
        for _,it in ipairs(M.find_ground_weapons(pawn, radius_m, ammo_only, controller, manual_all)) do
            remaining[it.id] = true
        end
        for id in pairs(requested) do
            if not remaining[id] then return true end
        end
        return false
    end
    local function verify(n)
        if not current() then return end
        local live = active_inv(controller)
        if not live and original and not recovering and n>=2 then
            recovering=true
            M.restore_if_closed(controller,pawn,original,current,function() verify(n) end)
            return
        end
        local after = live and backpack_qty(live)
        local delta = before and after and after - before
        local increased = delta and delta > 0
        -- Layout invalidation alone leaves stale slot data in an open loot menu.
        -- Only rebuild if an accepted target actually disappeared from the world.
        if live and not increased and n==3 and target_disappeared() then
            local ok, response = pcall(function() return live:SortInventory() end)
            refresh = ok and response~=false and "sort" or "sort_failed"
        end
        if live and not increased and n==5 and refresh~="none" and original and not recovering then
            local body = M.current_body(pawn,live)
            if body and body.id==original.id then
                -- Rebind only the same source. Never close the window or retry a pickup.
                refresh = refresh.."+source"
                recovering=true
                switch_body(controller,pawn,original,current,function()
                    later(80,function() verify(n+1) end)
                end)
                return
            end
        end
        if live and (n == 1 or after ~= last_drawn or not waits[n]) then
            redraw_backpack(live)
            last_drawn = after
        end
        -- Let the final interaction in a batch reach the grid too.
        if waits[n] and (not increased or (sent > 1 and n < 3)) then
            later(waits[n], function() verify(n + 1) end)
            return
        end
        print(string.format("[LutMasterGround] found=%d sent=%d backpack=%s->%s checks=%d refresh=%s\n",
            #items, sent, tostring(before), tostring(after), n, refresh))
        on_done(#items, sent, delta, increased and "updated" or "unconfirmed")
    end
    local function step(i,retry)
        if not current() then restore_target(); return end
        -- Native artifact interaction can dismiss the backpack. Only continue
        -- the player's explicit artifact queue, still bound to the same session.
        local it=items[i]
        local artifact=it and manual_all and it.category=="artifact"
        local visible=valid(inv) and try(function() return inv:IsVisible() end)==true
        if not visible and artifact_started then
            while it and it.category~="artifact" do i=i+1;it=items[i] end
            artifact=it~=nil
            if not it then
                restore_target()
                on_done(#items,sent,nil,"closed")
                return
            end
        elseif it and not visible then
            restore_target()
            if sent>0 then verify(1) else on_done(#items, 0, nil, "closed") end
            return
        end
        if i > #items then
            restore_target()
            if sent == 0 then on_done(#items, 0, nil, budget.reason or "skipped") else verify(1) end
            return
        end
        -- Never take from the open corpse grid while interacting with a world item.
        if next(rules.excluded) or next(opt.excluded) then budget.reason="excluded" end
        local live=valid(it.actor) and valid(it.ic)
        local mass=live and not manual_all and M.ground_mass(it)
        local accessible,why=false,"invalid"
        if live then accessible,why=reachable(pawn,it.actor,radius_m) end
        if artifact and live and valid(try(function() return it.actor:GetAttachParentActor() end)) then
            accessible,why=false,"attached"
        end
        if accessible
           and (manual_all or not own(pawn,it.actor,it.id)) and not next(rules.excluded) and not next(opt.excluded)
           and (artifact or not saved_id or try(function() return it.ic:GetFullName() end) ~= saved_id)
           and (manual_all or rules.reserve(budget,mass)) then
            local old_delay = try(function() return pawn.ObjectInteractDelay end)
            if old_delay ~= nil then pcall(function() pawn.ObjectInteractDelay = 0.0 end) end
            pcall(function() pawn:EnableInteractions() end)
            local set, result = pcall(function() return pawn:SetInteractionTarget(it.ic) end)
            why="target"
            if set and result ~= false then
                switched = try(function() return it.ic:GetFullName() end)
                local ok, response
                if it.unload then
                    ok, response = pcall(function() return pawn:UnloadWeapon() end)
                    if not ok then ok, response = pcall(function() return controller:OnSecondaryInteractTriggered() end) end
                else
                    ok, response = trigger_interact(controller, it.actor, it.ic)
                end
                if ok and response ~= false then
                    sent = sent + 1
                    requested[it.id] = true
                    if artifact then artifact_started=true end
                    why="sent"
                else
                    why=ok and "rejected" or "error"
                end
            end
            if old_delay ~= nil then pcall(function() pawn.ObjectInteractDelay = old_delay end) end
        end
        -- Explicit manual ground collection is handled by the game's own pickup
        -- capacity. Smart-weight limits are still enforced for automatic loot.
        if artifact then
            print(string.format("[LutMasterArtifact] %d/%d %s result=%s visible=%s retry=%d\n",
                i,#items,it.class_name,why,tostring(visible),retry or 0))
            if requested[it.id] then
                -- Artifact inspection attaches the actor to the player. Sending
                -- another interaction during that animation drops the command.
                local checks,playing=0,nil
                local function wait_for_release()
                    if not current() then restore_target();return end
                    playing=try(function() return fast_artifact_montage(pawn,playing) end)
                    local inspecting=try(function() return pawn:IsInspectingArtifact() end)==true
                    local held=valid(it.actor) and valid(try(function() return it.actor:GetAttachParentActor() end))
                    if checks<6 or ((held or inspecting or playing) and checks<58) then
                        checks=checks+1
                        later(checks<=6 and 25 or 90,wait_for_release)
                    else
                        later(140,function() step(i+1) end)
                    end
                end
                wait_for_release()
                return
            elseif (retry or 0)<2 and (why=="target" or why=="rejected") then
                -- Retry only an unsent or explicitly rejected command, never
                -- an accepted interaction waiting for the inventory to refresh.
                later(300,function() step(i,(retry or 0)+1) end)
                return
            end
        end
        later(35, function() step(i+1) end)
    end
    step(1)
end

function M.collect_ground_weapons(controller,pawn,radius_m,mode,on_done,is_current,source,manual_all)
    local seen,found,sent,delta,passes={},0,0,0,0
    local function run()
        if is_current and not is_current() then return end
        passes=passes+1
        collect_ground_pass(controller,pawn,radius_m,mode,function(n,commands,change,state)
            if is_current and not is_current() then return end
            found=found+n; sent=sent+commands; delta=delta+(change or 0)
            -- A successful pickup can expose a newly created actor. Only rescan
            -- after verified progress, never retry the same ID, cap at four passes.
            if manual_all and commands>0 and change and change>0 and passes<4 then
                ExecuteWithDelay(180,function() ExecuteInGameThread(run) end); return
            end
            print(string.format("[LutMasterGroundBatch] passes=%d found=%d sent=%d delta=%d\n",passes,found,sent,delta))
            on_done(found,sent,delta>0 and delta or change,delta>0 and "updated" or state)
        end,is_current,source,manual_all,seen)
    end
    run()
end

return M
