-- Deliberate user-confirmed backpack drop. Never change money or destroy models.
local native=require("native_inventory")
local rules=require("loot_rules")
local opt=require("config").loot_options
local M={}
local function read(f) local ok,value=pcall(f);if ok then return value end end
local function valid(o) return read(function()return o:IsValid()end)==true end
local function count(r) return tonumber(r.count) or 1 end
local function token(r) return (rules.key(r) or "").."|"..count(r).."|"..tostring(r.condition_kind) end
local function safe(r)
    return r.uid and rules.key(r) and r.category~="unknown" and r.category~="pda" and not r.quest
        and not rules.excludes(r) and not native.protected(r.widget) and native.live(r)
        and read(function() return r.widget.SlotState.Quest:IsVisible() end)==false
end
local function snapshot(inv)
    if not native.normal_backpack(inv) then return end
    local bag=native.backpack(inv)
    if not bag or bag.truncated then return end
    local ids,rows={},{}
    for _,r in ipairs(bag.cards) do
        if not r.uid or ids[r.uid] or not rules.key(r) then return end
        ids[r.uid]=token(r);rows[r.uid]=r
    end
    return ids,rows,bag.cards
end
local function same(a,b)
    if not a or not b then return false end
    for k,v in pairs(a) do if b[k]~=v then return false end end
    for k,v in pairs(b) do if a[k]~=v then return false end end
    return true
end
-- All weapon calibers must be recognized before an incompatible-ammo decision.
local function calibers(inv,cards)
    local set=native.calibers(inv)
    local complete=true
    for _,key in ipairs({"MainHand","SecondHand","Pistol"}) do
        local slot=read(function()return inv.EquipmentWidget[key]end)
        local brush=read(function()return slot.ItemImage.ImageObj.Brush.ResourceObject end)
        if valid(brush) and read(function()return slot:IsVisible()end)==true then
            local path=read(function()return brush:GetFullName()end) or ""
            local c=rules.weapon_caliber(path)
            if c then set[c]=true else complete=false end
        end
    end
    for _,r in ipairs(cards) do if r.category=="weapon" then
        local c=rules.weapon_caliber(r.icon_full or "",r.caliber)
        if c then set[c]=true else complete=false end
    end end
    return set,complete and next(set)~=nil
end
function M.plan(inv,mode)
    local ids,rows,cards=snapshot(inv);if not ids then return end
    local guns,known=calibers(inv,cards)
    local totals={medkit=0,bandage=0}
    for _,r in ipairs(cards) do local k=rules.stock_key(r);if totals[k]~=nil then totals[k]=totals[k]+count(r) end end
    local items,n={},0
    for _,r in ipairs(cards) do if safe(r) then
        local broken=r.category=="weapon" and r.condition_kind=="broken"
        local caliber=r.category=="ammo" and rules.caliber(rules.key(r))
        local ammo=known and caliber and not guns[caliber]
        local stock=rules.stock_key(r)
        local excess=totals[stock]~=nil and totals[stock]-count(r)>=(opt.targets[stock] or 0)
        if (mode=="junk" and (broken or ammo or excess)) or (mode=="broken" and broken)
            or (mode=="ammo" and ammo) or (mode=="surplus" and excess) then
            items[#items+1]={uid=r.uid,count=count(r),token=ids[r.uid],key=rules.key(r),condition=r.condition_kind};n=n+count(r)
            if excess then totals[stock]=totals[stock]-count(r) end
        end
    end end
    return {mode=mode,ids=ids,items=items,n=n}
end
function M.matches(a,b)
    if not a or not b or a.mode~=b.mode or not same(a.ids,b.ids) or #a.items~=#b.items then return false end
    for i,x in ipairs(a.items) do if x.uid~=b.items[i].uid or x.token~=b.items[i].token then return false end end
    return true
end
-- Native inventory drop entry point (InventoryNew:UIInventoryDropItem, zero args).
-- Request one slot, wait for the real grid to lose exactly that UID, then continue.
local function body_qty(inv,item)
    local bag=native.loot(inv)
    if not bag or bag.truncated then return end
    local n=0
    for _,r in ipairs(bag.cards) do if rules.key(r)==item.key and r.condition_kind==item.condition then n=n+count(r) end end
    return n
end
function M.run(ticket,inv,current,done,transfer)
    local index,moved,finished=1,0,false
    local function finish(reason) if not finished then finished=true;print("[LutMasterDrop] "..reason.." moved="..moved.."\n");done(moved,reason) end end
    local function later(fn) ExecuteWithDelay(150,function()ExecuteInGameThread(function()if not finished then if current() then fn() else finish("closed") end end end)end)end
    local function next_item()
        if not current() then return end
        local item=ticket.items[index];if not item then finish("updated");return end
        local ids,rows=snapshot(inv);local r=rows and rows[item.uid]
        if not same(ids,ticket.ids) or not r or not safe(r) or token(r)~=item.token then finish("changed");return end
        local before=transfer and body_qty(inv,item)
        if transfer and before==nil then finish("blocked");return end
        local slot=r.widget
        local ok=pcall(function()
            inv.HoveredItem=slot;inv.CurrClickedItem=slot;inv.CurrSelectedItem=slot;inv.CurrGamepadSelectedItem=slot
            if native.uid(inv.HoveredItem)~=item.uid then error("selection changed") end
            if transfer then inv:LootTakeItemAction() else inv:UIInventoryDropItem() end
        end)
        -- Do not keep a recycled slot pointer or restore stale original selections.
        for _,k in ipairs({"HoveredItem","CurrClickedItem","CurrSelectedItem","CurrGamepadSelectedItem"}) do pcall(function()inv[k]=nil end) end
        if not ok then finish("blocked");return end
        local checks,stable=0,0
        local function verify()
            checks=checks+1
            local now=snapshot(inv)
            if not now then finish("dialog_or_closed");return end
            local remains=now[item.uid];now[item.uid]=nil
            local expected={} for k,v in pairs(ticket.ids) do if k~=item.uid then expected[k]=v end end
            if not same(now,expected) or (remains and remains~=item.token) then finish("uncertain");return end
            local confirmed=not remains
            if transfer then confirmed=confirmed and body_qty(inv,item)==before+item.count end
            stable=confirmed and stable+1 or 0
            if stable>=2 then
                ticket.ids=expected;moved=moved+item.count;index=index+1;later(next_item)
            elseif checks>=8 then finish("unconfirmed") else later(verify) end
        end
        later(verify)
    end
    next_item()
end
return M
