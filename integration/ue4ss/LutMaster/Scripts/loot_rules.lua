-- Pure rules shared by the F8 gallery, radar and transfer paths.
local opt = require("config").loot_options
local core=require("loot_core")
local picker = require("autoloot_picker")
local M = {locked={}, excluded={}, profile="raid", query="", strip=false}

local lower = {}
local alphabet = "абвгдеёжзийклмнопрстуфхцчшщъыьэюя"
local i = 1
for upper in ("АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"):gmatch("..") do
    lower[upper] = alphabet:sub(i,i+1)
    i = i+2
end
local function normalize(s)
    return (tostring(s or ""):lower():gsub("[\208\209][\128-\191]",lower)
        :gsub("×","x"):gsub("х","x"):gsub("[.,%s_%-]",""))
end

M.normalize=normalize

function M.caliber(s)
    local name=normalize(s)
    for _,v in ipairs({"762x54","762x51","762x39","545x39","556x45","9x39","9x19","9x18","12x70","45acp","12x76","338lm","127x108","gauss","rpg","m406"}) do
        if name:find(v,1,true) then return v end
    end
    if name:find("5x56",1,true) or name=="556" then return "556x45" end
    if name:find("1270",1,true) or name:find("12ga",1,true) then return "12x70" end
    if name:find("гаусс",1,true) then return "gauss" end
    if name:find("рпг",1,true) then return "rpg" end
end

-- Fallback for vanilla icons with no readable caliber label. A modded texture
-- can be explicitly mapped through weapon_calibers.
local weapons={}
for caliber,models in pairs({
    ["9x18"]="pm apb bucket ratkiller", ["9x19"]="viper integral zubr fora230 nightstalker krivenko",
    ["9x39"]="rhino grim gvintar lavina", ["45acp"]="udp m10 kora",
    ["545x39"]="aku ak74 fora dnipro s15", ["556x45"]="m16 gp37 kharod arev",
    ["762x51"]="mark m701 gp3a", ["762x54"]="pkp svdm svu threeline skp",
    ["12x70"]="obrez toz m860 spsa d12 ram2", gauss="gauss", rpg="rpg rpg7"
}) do
    for model in models:gmatch("%S+") do weapons[model]=caliber end
end
function M.weapon_caliber(path,tooltip)
    local file=path:match("([^/.]+)$") or ""
    local folder=path:lower():match("/weaponandattachments/([^/]+)/")
    local token=file:lower():match("^t_inv_w_([^_]+)")
    return M.caliber(opt.weapon_calibers[file]) or tooltip or weapons[token] or weapons[folder]
end

function M.key(row)
    if row.icon_full and row.icon_full~="" then return row.icon_full end
    if row.icon_name and row.icon_name~="" then return row.icon_name end
end

function M.excludes(row)
    local key=M.key(row)
    return opt.excluded[row.category] or opt.excluded[row.icon_name] or M.excluded[key]
        or ((next(M.excluded) or next(opt.excluded)) and not key)
end

function M.matches(row,query)
    local q=normalize(query)
    if q=="" then return false end
    for _,field in ipairs({"title","icon_name","icon_full","category_ru","category_en"}) do
        if normalize(row[field]):find(q,1,true) then return true end
    end
    local c=row.category=="ammo" and M.caliber(M.key(row))
    return c and c:find(q,1,true)~=nil or false
end

function M.stock_key(row)
    if row.category=="medkit" and not normalize(M.key(row)):find("pills") then return "medkit" end
    if row.category=="bandage" then return "bandage" end
    if row.category=="ammo" then
        local c=M.caliber(M.key(row)) or M.caliber(row.title)
        if c then return "ammo:"..c end
    end
end

function M.deficits(backpack,calibers)
    local left={}
    if not backpack or backpack.truncated then return left end
    local targets=opt.targets
    left.medkit, left.bandage=targets.medkit,targets.bandage
    for c in pairs(calibers) do left["ammo:"..c]=targets.ammo end
    for _,row in ipairs(backpack.cards) do
        local key=M.stock_key(row)
        if left[key] then left[key]=math.max(0,left[key]-(tonumber(row.count) or 1)) end
    end
    return left
end

-- Keep one running budget for the entire click. The displayed weight can lag by several frames.
function M.limit(weight)
    if not opt.limit_weight then return weight.limit end
    if opt.target_kg then return math.min(weight.limit,opt.target_kg) end
    return math.max(0,weight.limit-opt.reserve_kg)
end
function M.budget(weight,force_limit)
    if opt.smart_weight and weight and weight.limit>0 then
        local p=opt.weight_policy
        local cap=core.capacity(weight.limit,p)+(p.extra_overweight_kg or 0)
        if opt.limit_weight then cap=math.min(cap,M.limit(weight)) end
        return {free=math.max(0,math.floor((cap-weight.kg)*1000+0.00001)),
            current=weight.kg,limit=weight.limit,policy=p}
    end
    if opt.smart_weight then return {free=0,reason="unknown"} end
    if not opt.limit_weight and not force_limit then return {} end
    local free=weight and M.limit(weight)-weight.kg or 0
    return {free=math.max(0,math.floor(free*1000+0.00001)), reason=not weight and "unknown"}
end
local function grams(kg) return math.ceil(kg*1000-0.00001) end
function M.quest_priority(row) return row and (row.quest==true or row.category=="pda") end
-- A quest item can be weightless or lack a shop value. The game decides if it can be taken.
function M.reserve_quest(b,kg)
    if b.free and type(kg)=="number" and kg>0 then
        local mass=grams(kg); b.free=math.max(0,b.free-mass)
        if b.current then b.current=b.current+mass/1000 end
    end
    return true
end
function M.reserve(b,kg,row)
    if not b.free then return true end
    if not kg or not (kg>0) then b.reason="unknown"; return false end
    local mass=grams(kg)
    if mass>b.free then b.reason=b.reason or "limit"; return false end
    if b.policy then
        local rate=row and row.price and row.kg and row.kg>0 and row.price/row.kg
        local priority=row and (row.priority or b.policy.priority[row.category])
        if not core.accept(b.current,b.limit,mass/1000,rate,priority,b.policy) then
            b.reason=b.reason or "limit"
            return false
        end
        b.current=b.current+mass/1000
    end
    b.free=b.free-mass
    return true
end

-- Use the individual source stacks behind each visible card. Two identical
-- boxes on different bodies can have different prices and weights.
function M.best(rows,source,weight,include_broken)
    local budget=M.budget(weight,true)
    local result={plan={},count=0,grams=0,price=0}
    local candidates,seen,quests={},{},{}
    if budget.free<=0 then result.reason=budget.reason or "limit" end
    local total=0
    for _,row in ipairs(rows) do
        for _,part in ipairs(row.parts or {row}) do
            local id=part.source or source
            local broken=part.condition_kind=="broken" or (part.durability and part.durability<40)
            local allowed=not broken or (part.category=="weapon" and include_broken)
            local quest=M.quest_priority(part)
            if id and part.uid and not seen[part.uid] and (allowed or quest)
                and not M.locked[part.uid] and not M.excludes(part) then
                seen[part.uid]=true
                if quest then quests[#quests+1]={item=part,source=id,grams=type(part.kg)=="number" and part.kg>0 and grams(part.kg) or 0,price=part.price or 0,quest=true}
                elseif not part.price or not part.kg or part.kg<=0 then result.reason=result.reason or "unknown"
                elseif grams(part.kg)>budget.free then result.reason="limit"
                else
                    local mass=grams(part.kg)
                    candidates[#candidates+1]={item=part,source=id,grams=mass,price=part.price}
                    total=total+mass
                end
            end
        end
    end
    local function add(c)
        if c.quest then M.reserve_quest(budget,c.item.kg)
        elseif budget.policy and not M.reserve(budget,c.item.kg,c.item) then
            result.reason=budget.reason
            return
        end
        local list=result.plan[c.source] or {}
        local n=tonumber(c.item.count) or 1
        list[#list+1]={item=c.item,amount=n}
        result.plan[c.source]=list
        result.count=result.count+n
        result.grams=result.grams+c.grams
        result.price=result.price+c.price
    end
    for _,c in ipairs(quests) do add(c) end
    if total<=budget.free then
        for _,c in ipairs(candidates) do add(c) end
    else
        local node=picker.best_fit(candidates,budget.free)
        while node.entry do add(node.entry); node=node.previous end
    end
    return result
end

-- Cross-source records contain no pooled UObjects. Re-resolve the physical slot on take.
function M.record(cards,body,index)
    local copy={}
    for _,row in ipairs(cards) do
        local item={source=body.id,number=index,distance=body.distance}
        for k,v in pairs(row) do
            if type(v)=="string" or type(v)=="number" or type(v)=="boolean" then item[k]=v end
        end
        item.icon_path=(item.icon_full or ""):match("(/.+)$")
        copy[#copy+1]=item
    end
    return copy
end

-- One display row per actual type. Preserve the physical stacks for all actions.
-- Tooltip price and mass describe each entire stack, so sum (never multiply).
function M.group(items,query)
    local groups,out={},{}
    for _,item in ipairs(items or {}) do
        if query=="" or M.matches(item,query) then
            local type_key=M.key(item)
            local key=type_key and table.concat({item.category or "",type_key,item.title or "",tostring(not not item.quest)},"\31")
            local row=key and groups[key]
            if not row then
                row={parts={}}
                for k,v in pairs(item) do row[k]=v end
                row.count="0"; row.price=0; row.kg=0; row._order=#out+1
                out[#out+1]=row
                if key then groups[key]=row end
            end
            row.count=tostring((tonumber(row.count) or 0)+(tonumber(item.count) or 1))
            row.price=row.price and item.price and row.price+item.price or nil
            row.kg=row.kg and item.kg and row.kg+item.kg or nil
            row.parts[#row.parts+1]=item
        end
    end
    table.sort(out,function(a,b)
        if a.price~=b.price then
            if a.price==nil then return false end
            if b.price==nil then return true end
            return a.price>b.price
        end
        return a._order<b._order
    end)
    return out
end

function M.gallery(bodies,records,query)
    local items={}
    for _,body in ipairs(bodies) do
        for _,item in ipairs(records[body.id] or {}) do items[#items+1]=item end
    end
    return M.group(items,query)
end

-- Map aggregate selections back to live, unmodified native stacks. Quantities
-- are consumed across parts, in source order. No aggregate row reaches take().
function M.expand_local(rows,chosen)
    local items,selection={},{}
    local all=not next(chosen)
    for i,row in ipairs(rows) do
        if all or chosen[i] then
            local left=tonumber(chosen[i]) or tonumber(row.count) or 1
            for _,part in ipairs(row.parts or {row}) do
                if left<=0 then break end
                local n=math.min(left,tonumber(part.count) or 1)
                items[#items+1]=part
                if not all then selection[#items]=n end
                left=left-n
            end
        end
    end
    return items,selection
end

function M.plan(rows,chosen)
    local plan={}
    for i,row in ipairs(rows) do
        if chosen[i] then
            local left=tonumber(chosen[i]) or tonumber(row.count) or 1
            for _,part in ipairs(row.parts or {}) do
                if left<=0 then break end
                local n=math.min(left,tonumber(part.count) or 1)
                local list=plan[part.source] or {}
                list[#list+1]={item=part,amount=n}
                plan[part.source]=list
                left=left-n
            end
        end
    end
    return plan
end
return M
