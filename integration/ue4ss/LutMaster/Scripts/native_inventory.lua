local rules=require("loot_rules")
local unwrap=require("utils").unwrap_obj
local M = {}
local function value(fn)
    local ok, x = pcall(fn)
    if ok then return x end
end
local function valid(x)
    return x ~= nil and value(function() return x:IsValid() end)==true
end
local function visible(x)
    return valid(x) and value(function() return x:IsVisible() end)==true
end
local CATEGORY_RULES = {
    { "artifact",  "artifact",   "Артефакт", "Artifact" },
    { "art_",      "artifact",   "Артефакт", "Artifact" },
    { "_art",      "artifact",   "Артефакт", "Artifact" },
    { "antirad",   "antirad",    "Антирад", "Anti-rad" },
    { "healthbox", "medkit",     "Аптечка", "Medkit" },
    { "medkit",    "medkit",     "Аптечка", "Medkit" },
    { "pills",     "medkit",     "Таблетки", "Pills" },
    { "bandage",   "bandage",    "Бинт", "Bandage" },
    { "vodka",     "vodka",      "Водка", "Vodka" },
    { "beer",      "drink",      "Пиво", "Beer" },
    { "energy",    "energy",     "Энергетик", "Energy drink" },
    { "nonstop",   "energy",     "Энергетик", "Energy drink" },
    { "water",     "drink",      "Вода", "Water" },
    { "bread",     "food",       "Еда", "Food" },
    { "sausage",   "food",       "Еда", "Food" },
    { "canned",    "food",       "Еда", "Food" },
    { "conserv",   "food",       "Еда", "Food" },
    { "food",      "food",       "Еда", "Food" },
    { "ammo",      "ammo",       "Патроны", "Ammo" },
    { "bullet",    "ammo",       "Патроны", "Ammo" },
    { "grenade",   "grenade",    "Граната", "Grenade" },
    { "scope",     "attachment", "Обвес", "Attachment" },
    { "silen",     "attachment", "Обвес", "Attachment" },
    { "suppress",  "attachment", "Обвес", "Attachment" },
    { "_mag",      "attachment", "Магазин", "Magazine" },
    { "mag_",      "attachment", "Магазин", "Magazine" },
    { "armor",     "armor",      "Броня", "Armor" },
    { "suit",      "armor",      "Броня", "Armor" },
    { "helmet",    "armor",      "Шлем", "Helmet" },
    { "detector",  "detector",   "Детектор", "Detector" },
    { "weapon",    "weapon",     "Оружие", "Weapon" },
    { "gun",       "weapon",     "Оружие", "Weapon" },
    { "shotgun",   "weapon",     "Оружие", "Weapon" },
    { "rifle",     "weapon",     "Оружие", "Weapon" },
    { "pistol",    "weapon",     "Оружие", "Weapon" },
    { "smg",       "weapon",     "Оружие", "Weapon" },
    { "pda",       "pda",        "ПДА", "PDA" },
}
local function get_mid_texture(icon)
    if not valid(icon) then return nil end
    local icls = value(function() return icon:GetClass():GetFName():ToString() end)
    if icls == "Texture2D" then return icon end
    if icls == "MaterialInstanceDynamic" then
        for _, param in ipairs({"Texture", "Icon", "ItemIcon", "BaseColor", "MainTexture", "IconTexture"}) do
            local tex = value(function() return icon:K2_GetTextureParameterValue(FName(param)) end)
            if valid(tex) then return tex end
        end
    end
    return nil
end
local function is_slot_broken(slot, cat)
    -- Confirmed Stalker 2 field on W_CustomGridSlot_C: slot.Broken (and slot.SlotState).
    local broken_w = value(function() return slot.Broken end)
    if valid(broken_w) then
        local vis = visible(broken_w)
        if vis then
            local kind = "damaged"
            local col = value(function() return broken_w.ColorAndOpacity end)
            local r = col and tonumber(col.R) or -1
            local g = col and tonumber(col.G) or -1
            local b = col and tonumber(col.B) or -1
            if r > 0.55 and g < 0.30 then
                kind = "broken"
            end
            return true, kind
        end
    elseif broken_w == true then
        return true, "broken"
    end
    for _, field in ipairs({"BrokenIcon", "DurabilityIcon", "DurabilityIndicator", "WarningIcon", "DamagedIcon", "Durability", "Condition", "BrokenImage", "DurabilityImage", "ConditionIcon", "bIsBroken", "bBroken", "BrokenState", "ItemCondition", "DurabilityValue"}) do
        local w = value(function() return slot[field] end)
        if w == true then
            return true, "broken"
        elseif type(w) == "number" then
            if (w <= 1 and w < 0.40) or (w > 1 and w < 40) then return true, "broken" end
            if (w <= 1 and w < 0.75) or (w > 1 and w < 75) then return true, "damaged" end
        elseif visible(w) then
            return true, "damaged"
        end
    end
    return false, (cat == "weapon" or cat == "armor") and "good" or nil
end
function M.classify(tex_full, tex_name)
    local s = (tostring(tex_full or "") .. " " .. tostring(tex_name or "")):lower()
    if s == "" then return "unknown", "Предмет", "Item" end
    for _, rule in ipairs(CATEGORY_RULES) do
        if s:find(rule[1], 1, true) then
            return rule[2], rule[3], rule[4]
        end
    end
    return "unknown", "Предмет", "Item"
end
local function read_durability(slot)
    local d = value(function() return slot.Durability end)
    if type(d) == "number" then return d <= 1 and math.floor(d * 100) or math.floor(d) end
    return nil
end
local function text(x)
    if not valid(x) then return nil end
    local s=value(function() return x:GetText():ToString() end)
    if type(s)=="string" then return s end
end
local function caption(field)
    return text(value(function() return field.CommonTextObj end))
        or text(value(function() return field.CommonTextBlockObj end)) or text(field)
end
-- The native tooltip shows the price of the displayed stack. Never multiply
-- it by the stack count a second time. Reject ranges and comparison strings.
local function price(field)
    if not valid(field) or value(function() return field:IsVisible() end)==false then return nil end
    local s=caption(field)
    if not s then return nil end
    s=s:gsub("\194\160"," "):gsub("\226\128\175"," "):gsub("\226\128\137"," ")
    local digits=s:match("^[^%d+%-]*([%d][%d%s.,]*%d)[^%d+%-]*$") or s:match("^[^%d+%-]*(%d)[^%d+%-]*$")
    if not digits then return nil end
    if digits:find("%D") then
        local first,rest=digits:match("^(%d%d?%d?)(%D.*)$")
        if not first or rest:gsub("[ .,]%d%d%d","")~="" then return nil end
    end
    local n=tonumber((digits:gsub("%D","")))
    if n and n>0 and n<=1000000000 then return n end
end
local function read_kg(field)
    if not valid(field) then return nil end
    local s=caption(field)
    if not s then return nil end
    local rem=s:gsub("\194\160"," "):gsub("\226\128\175"," ")
    local n=rem:match("^[^%d.,+-]*(%d+[.,]%d+)%s*[^%d.,+-]*$") or rem:match("^[^%d.,+-]*(%d+)%s*[^%d.,+-]*$")
    if not n then return nil end
    local k=tonumber((n:gsub(",",".")))
    return k and k <= 1000000 and k or nil
end
local function kg(field) return value(function() return read_kg(field) end) end
function M.weight(inv)
    if not visible(inv) then return nil end
    local grid=value(function() return inv.InventoryWidget end)
    if not visible(grid) then return nil end
    local bar=value(function() return grid.WeightBar end)
    if not visible(bar) then return nil end
    local current=kg(value(function()return bar.CurrentWeightText end))
    local limit=kg(value(function()return bar.MaxWeightText end))
    if current==nil or not limit or limit<=0 then return nil end
    local r=current/limit
    local band=r<.70 and "normal" or r<.90 and "mid" or r<=1 and "high" or "over"
    return {kg=current,limit=limit,pct=100*r,band=band}
end
-- Read-only physical ID for this game's ItemSlotBaseWidget layout (SlotIndex at 0x2E0).
local registered=false
function M.uid(slot)
    if not valid(slot) then return end
    if not registered and type(RegisterCustomProperty)=="function" and PropertyTypes then
        registered=true
        pcall(RegisterCustomProperty,{Name="LutMasterUID",Type=PropertyTypes.IntProperty,
            BelongsToClass="/Script/Stalker2.ItemSlotBaseWidget",OffsetInternal=0x2D0})
    end
    local id=value(function() return slot.LutMasterUID end)
    if type(id)=="number" and (id>0 or id < -16) then return id end
end

function M.live(row)
    local slot=row.widget
    return row.uid and visible(slot) and M.uid(slot)==row.uid
        and value(function() return slot:GetFullName()==row.id end)
end

local function quest_item(slot)
    local state=value(function() return slot.SlotState end)
    if not state or (value(function() return state.IsValid end) and not valid(state)) then return false end
    return visible(value(function() return state.Quest end))
end

function M.protected(slot)
    if quest_item(slot) then return true end
    if next(rules.locked) then
        local uid=M.uid(slot)
        return not uid or rules.locked[uid]
    end
    return false
end

local function same(a,b)
    return valid(a) and valid(b) and value(function() return a:GetFullName()==b:GetFullName() end)
end
local function with_slot(inv,slot,fields,fn)
    local old={}
    for _,k in ipairs(fields) do old[k]=value(function() return inv[k] end) end
    local result=value(function()
        inv.HoveredItem=slot
        if same(inv.HoveredItem,slot) then return fn() end
    end)
    for _,k in ipairs(fields) do
        pcall(function()
            local v=old[k]
            if type(v)=="number" or valid(v) then inv[k]=v else inv[k]=nil end
        end)
    end
    return result
end

function M.describe(inv,row,selected)
    row.kg,row.price=nil,nil
    local slot=row.widget
    local tip=value(function() return inv.ItemTooltip end)
    local vis=value(function() return tip:GetVisibility() end)
    if not visible(slot) then return end
    if vis~=1 and vis~=2 then
        if visible(tip) and same(inv.HoveredItem,slot) and (value(function() return slot:IsHovered() end)==true or selected and same(inv.CurrClickedItem,slot))
            and row.uid==M.uid(slot) then
            row.title,row.kg,row.price=caption(tip.HeaderText),kg(tip.Weight),price(value(function()return tip.Price end))
            row.caliber=rules.caliber(caption(tip.CaliberText)) or rules.caliber(caption(tip.AmmoName))
        end
        return
    end
    local cmp=value(function() return inv.ItemCompareWidget end)
    local cv=value(function() return cmp:GetVisibility() end)
    local info=with_slot(inv,slot,{"HoveredItem","EquipmentSlotToCompare","CurrentCompareSlot","CurrentCompareItemSlotType"},function()
        inv:ShowTooltip()
        if not same(inv.ItemTooltip,tip) or not same(inv.HoveredItem,slot) or not visible(tip)
            or row.uid~=M.uid(slot) then return end
        return {title=caption(tip.HeaderText),kg=kg(tip.Weight),price=price(value(function() return tip.Price end)),
            caliber=rules.caliber(caption(tip.CaliberText)) or rules.caliber(caption(tip.AmmoName))}
    end)
    if cv then pcall(function() cmp:SetVisibility(cv) end) end
    if not pcall(function() tip:SetVisibility(vis) end) or not info then return end
    row.title,row.kg,row.caliber,row.price=info.title,info.kg,info.caliber,info.price
end

function M.calibers(inv)
    local result={}
    for _,key in ipairs({"MainHand","SecondHand","Pistol"}) do
        local slot=value(function() return inv.EquipmentWidget[key] end)
        local tex=get_mid_texture(value(function() return slot.ItemImage.ImageObj.Brush.ResourceObject end))
        if visible(slot) and tex then
            local row={widget=slot,uid=M.uid(slot)}
            M.describe(inv,row)
            local path=value(function() return tex:GetFullName() end) or ""
            local caliber=rules.weapon_caliber(path,row.caliber)
            if caliber then result[caliber]=true end
        end
    end
    return result
end

local actions={
    unload={"Разрядить","Разрядить оружие","Извлечь патроны","Unload","Unload ammo","Unload weapon"},
    strip={"Снять все обвесы","Снять все модули","Снять обвесы","Detach all attachments","Detach all"},
    take={"Взять","Забрать","Take"},
    all={"Взять всё","Забрать всё","Взять все","Забрать все","Take all"}
}
local function action_name(s)
    if not s then return end
    s=s:gsub("^%s+",""):gsub("%s+$","")
    for key,names in pairs(actions) do
        for _,name in ipairs(names) do
            if rules.normalize(s)==rules.normalize(name) then return key end
        end
    end
end

local function split(inv,amount,total)
    for _,field in ipairs({"StackSplitContextual","StackSplit"}) do
        local dialog=value(function() return inv[field] end)
        if visible(dialog) then
            local ok=value(function()
                local slider=dialog.Slider_ItemSplit
                local min,max=slider:GetMinValue(),slider:GetMaxValue()
                local v=amount
                if max==1 and min==0 then v=(amount-1)/(total-1)
                elseif max~=total or min>amount then return end
                slider:SetValue(v)
                dialog:OnSplitValueChanged(v)
                local text=caption(dialog.TextBlock_AmountToDrop) or caption(dialog.SplitTextTest)
                if tonumber((text or ""):match("^%s*(%d+)"))~=amount then return end
                dialog:OnSplitButtonClicked()
                return true
            end)
            if not ok then pcall(function() dialog:OnCancelButtonClicked() end) end
            return ok
        end
    end
end

-- Only dispatch commands offered for this exact loot slot by the game.
function M.action(inv,row,kind,amount)
    local slot=row.widget
    if not visible(slot) or not row.uid or row.uid~=M.uid(slot) then return false end
    for _,k in ipairs({"RightClickMenuWidget","StackSplitContextual","StackSplit"}) do
        if visible(value(function() return inv[k] end)) then return false end
    end
    local ok=with_slot(inv,slot,{"HoveredItem","CurrClickedItem","CurrSelectedItem","CurrGamepadSelectedItem"},function()
        inv.CurrClickedItem,inv.CurrSelectedItem,inv.CurrGamepadSelectedItem=slot,slot,slot
        inv:OnGamepadContextMenu()
        local menu=inv.RightClickMenuWidget
        if not visible(menu) or not same(inv.CurrClickedItem,slot) or not same(inv.HoveredItem,slot) then return end
        local found={}
        for i=0,menu.Menu:GetChildrenCount()-1 do
            local entry=menu.Menu:GetChildAt(i)
            local key=action_name(caption(entry.Label))
            if key and visible(entry) and entry.ButtonClick:GetIsEnabled() then found[key]=entry end
        end
        if not found[kind] or row.uid~=M.uid(slot) then return end
        if kind=="take" and not found.all then return end
        found[kind]:OnButtonClick()
        if kind=="take" then return split(inv,amount,tonumber(row.count)) end
        return true
    end)
    if visible(value(function() return inv.RightClickMenuWidget end)) then pcall(function() inv:HideRightClickMenu() end) end
    return ok==true
end

local function grid_snapshot(grid)
    if not valid(grid) then return end
    local widgets=value(function() return grid.Widgets end) or value(function() return grid.GridWidget.Widgets end)
    if not widgets then return nil,"unreadable" end
    local shown, visited, truncated=0,0,false
    local seen,cards={},{}
    local ok=pcall(function()
        widgets:ForEach(function(_,entry)
            visited=visited+1
            if visited>2048 then truncated=true; return true end
            local slot=unwrap(entry)
            if not visible(slot) then return end
            local brush=value(function()return slot.ItemImage.ImageObj.Brush end)
            local icon=value(function()return brush.ResourceObject end)
            if not valid(icon) then return end
            local id=value(function()return slot:GetFullName()end)
            if type(id)~="string" or seen[id] then return end
            seen[id]=true
            local icon_class=value(function()return icon:GetClass():GetFName():ToString()end)
            if icon_class=="MaterialInstanceConstant" then return end
            shown=shown+1
            local widget=value(function()return slot.StackAmount end)
            local parent=visible(widget) and value(function() return widget:GetParent() end)
            local raw=visible(widget) and (not valid(parent) or visible(parent)) and text(widget)
            local count=type(raw)=="string" and raw:match("^%s*(%d+)%s*$") or nil
            local n=tonumber(count)
            if not n or n<=0 or n>=9999 then count=nil end
            local real_tex=get_mid_texture(icon)
            local tex_full=real_tex and value(function()return tostring(real_tex:GetFullName())end) or ""
            local tex_name=tex_full:match("([^/.]+)$") or ""
            local cat,cat_ru,cat_en=M.classify(tex_full,tex_name)
            local broken, cond_kind=is_slot_broken(slot, cat)
            cards[#cards+1]={
                widget=slot, id=id, uid=M.uid(slot), brush=brush, texture=icon,
                quest=quest_item(slot),
                real_tex=real_tex, icon_class=icon_class, icon_name=tex_name, icon_full=tex_full,
                category=cat, category_ru=cat_ru, category_en=cat_en, durability=read_durability(slot), broken=broken,
                condition_kind=cond_kind, size=value(function() return brush.ImageSize end), count=count
            }
        end)
    end)
    if not ok then return nil,"unreadable" end
    return {shown=shown,truncated=truncated,cards=cards}
end

-- Only the engine may settle a sale. No ModifyMoney fallback or retry.
local function cart(grid,allow_sale)
    if not visible(grid) then return end
    local widgets=grid.Widgets or grid.GridWidget.Widgets
    local ids,seen={},{}
    local blocked=false
    widgets:ForEach(function(_,entry)
        local slot=unwrap(entry)
        if not slot then blocked=true; return end
        local state=slot:IsVisible()
        if state==false then return end
        if state~=true or not allow_sale then blocked=true; return end
        local uid=M.uid(slot)
        local quest=slot.SlotState.Quest
        if not uid or seen[uid] or rules.locked[uid] or not valid(quest)
            or quest:IsVisible()~=false then blocked=true; return end
        seen[uid]=true
        local count=visible(slot.StackAmount) and text(slot.StackAmount) or ""
        ids[#ids+1]=tostring(uid).."="..count
    end)
    if blocked then return end
    table.sort(ids)
    return table.concat(ids,",")
end

function M.trade_snapshot(view,controller)
    return value(function()
        if not visible(view) or not same(view:GetOwningPlayer(),controller)
            or cart(view.BuyGridWidget,false)~="" then return end
        local ids=cart(view.SellGridWidget,true)
        local money=controller.Pawn:GetMoney()
        if not ids or type(money)~="number" or money<0 then return end
        if ids=="" then return {ids=ids,money=money} end
        local label=caption(view.TradeResultMoney)
        if not label or label:find("−",1,true) or label:find("-",1,true) then return end
        local amount=label:gsub(string.char(194,160),""):gsub(string.char(226,128,175),""):gsub("%s",""):match("^%+?(%d+)$")
        amount=tonumber(amount)
        if not amount or amount<=0 or amount+money>2147483647 then return end
        return {ids=ids,money=money,amount=amount}
    end)
end

function M.hold_trade(controller,view,elapsed,threshold,finish)
    local before=M.trade_snapshot(view,controller)
    local last=elapsed()
    if not before or not before.amount or not last or last<0 or last>=threshold then finish("cancel"); return end
    local function later(fn,ms)
        ExecuteWithDelay(ms or 60,function() ExecuteInGameThread(fn) end)
    end
    local function verify(n)
        local after=M.trade_snapshot(view,controller)
        if after and after.ids=="" and after.money==before.money+before.amount then
            finish("paid",before.amount)
        elseif n<15 then later(function() verify(n+1) end)
        else finish("unconfirmed") end
    end
    local ticks=0
    local function poll()
        ticks=ticks+1
        local ms=elapsed()
        if not ms or ms<=0 or ms<last or ticks>math.ceil(threshold/60)+20 then finish("cancel"); return end
        last=ms
        local now=M.trade_snapshot(view,controller)
        if not now or now.ids~=before.ids or now.amount~=before.amount or now.money~=before.money then
            finish("cancel"); return
        end
        if ms<threshold then later(poll,math.min(60,math.ceil(threshold-ms))); return end
        if not pcall(function() view:OnConfirmTrade() end) then finish("unconfirmed"); return end
        later(function() verify(1) end)
    end
    later(poll)
end

function M.normal_backpack(inv,allow_menu)
    if not visible(inv) or not visible(value(function() return inv.InventoryWidget end)) then return false end
    -- The player's inventory is independent from a visible corpse/stash grid.
    -- Sale snapshots verify both grids, so the selected backpack slot is the
    -- only item that can change.
    for _,k in ipairs({"RightClickMenuWidget","StackSplitContextual","StackSplit"}) do
        if not (allow_menu and k=="RightClickMenuWidget") and visible(value(function()return inv[k] end)) then return false end
    end
    return true
end
function M.backpack(inv)
    return grid_snapshot(value(function() return inv.InventoryWidget end))
end

function M.loot(inv)
    if not visible(inv) then return nil,"closed" end
    local overlay=value(function()return inv.LootOverlay end)
    local grid=value(function()return inv.LootGridWidget end)
    -- Allow reading slots while panel visually hides LootOverlay (keeps LootGridWidget alive).
    if not valid(overlay) or not valid(grid) then return nil,"closed" end
    if not visible(overlay) and not visible(grid) then return nil,"closed" end
    return grid_snapshot(grid)
end
function M.loot_count(inv)
    local snap=M.loot(inv)
    if not snap then return 0 end
    return snap.shown or 0
end
return M
