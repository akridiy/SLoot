-- Pure autoloot picker. It never mutates inventory. The adapter supplies a snapshot.
local M={}
local function num(x,lo,hi) return type(x)=="number" and x==x and x>=lo and x<=hi end
local function integer(x) return num(x,0,10000) and x%1==0 end
local function id(x) return type(x)=="string" and #x>0 and #x<=140 end
local equip={weapon=true,armor=true}
local function is_verified(i,max_far)
    return type(i)=="table" and id(i.uid) and id(i.source) and id(i.sku)
       and i.corpse==true and i.accessible==true and i.owned==false
       and i.quest==false and i.equipped==false and i.protected==false
       and num(i.distance,0,max_far) and integer(i.quantity) and i.quantity>0
       and num(i.unit_kg,0,100) and (not equip[i.category] or num(i.condition,0,100))
end
local allowed_needs={medkit=true,bandage=true,anti_rad=true,antirad=true}
local function deficit(p,key)
    if not id(key) then return nil end
    local x=p.stock and p.stock[key]
    local t=p.targets and p.targets[key]
    if not integer(x) or not integer(t) then return nil end
    return math.max(0,t-x)
end
local function key_for(p,i)
    if i.category=="ammo" and id(i.caliber) and p.equipped_ammo and p.equipped_ammo[i.caliber]==true then return "ammo:"..i.caliber end
    if allowed_needs[i.category] then return i.category end
end
local function difference(a,b) return math.max(0,a-b) end
function M.plan(s,mode)
    if type(s)~="table" or (mode~="best" and mode~="needed") then return nil,"invalid_mode" end
    local p=s.player
    if not id(s.revision) or s.complete~=true or type(p)~="table" or not num(s.radius,5,100)
       or not num(p.current_kg,0,1000) or not num(p.max_kg,.01,1000) or type(s.items)~="table" then
        return nil,"snapshot_unverified"
    end
    local result={items={},mode=mode,revision=s.revision,total_kg=0,total_value=0}
    local free=difference(p.max_kg,p.current_kg)
    local candidates,seen,duplicate,missing={},{},{},{}
    for _,i in ipairs(s.items) do
        if type(i)=="table" and id(i.uid) then
            local k=type(i.source)=="string" and (i.source.."\0"..i.uid) or nil
            if k then if seen[k] then duplicate[k]=true else seen[k]=true end end
        end
    end
    for _,i in ipairs(s.items) do
        if is_verified(i,s.radius) and not duplicate[i.source.."\0"..i.uid] then
            local key=key_for(p,i)
            local need=deficit(p,key)
            if need and key then missing[key]=need end
            local value=num(i.unit_value,0,10000000) and i.unit_value or nil
            -- Damaged weapons and armor cannot rank as "best" at full price.
            if value and equip[i.category] then
                value=i.condition>=75 and value*i.condition/100 or nil
            end
            if (need or 0)>0 or mode=="best" and value and value/math.max(.001,i.unit_kg)>=100 and not key then
                candidates[#candidates+1]={i=i,key=key,priority=(need or 0)>0 and 1 or 0,
                    value=value or 0,score=(value or 0)/math.max(.001,i.unit_kg)}
            end
        end
    end
    table.sort(candidates,function(a,b)
        if a.priority~=b.priority then return a.priority>b.priority end
        if a.score~=b.score then return a.score>b.score end
        if a.i.distance~=b.i.distance then return a.i.distance<b.i.distance end
        if a.i.source~=b.i.source then return a.i.source<b.i.source end
        return a.i.uid<b.i.uid
    end)
    for _,c in ipairs(candidates) do
        if #result.items>=32 then break end
        local i=c.i
        local cap=i.unit_kg==0 and i.quantity or math.floor((free+1e-8)/i.unit_kg)
        local qty=math.min(i.quantity,cap)
        local want=c.key and missing[c.key] or 0
        local reason=want>0 and ("low_"..c.key) or "high_value_per_kg"
        if mode=="needed" then
            qty=math.min(qty,want)
        elseif want>0 then
            -- Best starts with the same useful deficit. It never grabs a whole stack just to fill it.
            qty=math.min(qty,want)
        elseif c.value<=0 or (c.priority>0) then
            qty=0
        end
        if qty<i.quantity and i.can_split~=true then qty=0 end
        if qty>0 then
            local kg=qty*i.unit_kg
            local amount=math.floor(qty*c.value)
            result.items[#result.items+1]={uid=i.uid,source=i.source,sku=i.sku,name=i.name,icon=i.icon,
              quantity=qty,kg=kg,value=amount,distance=i.distance,reason=reason}
            free=difference(free,kg)
            result.total_kg=result.total_kg+kg
            result.total_value=result.total_value+amount
            if c.key then missing[c.key]=difference(want,qty) end
        end
    end
    return result
end
-- Whole stacks from F8. Merge two weight-sorted lists (skip / take),
-- discarding any combination with no more value than a lighter one.
function M.best_fit(entries,capacity)
    local frontier={{grams=0,price=0}}
    for _,item in ipairs(entries) do
        local next_set={}
        local i,j=1,1
        while true do
            local skip,base=frontier[i],frontier[j]
            local weight=base and base.grams+item.grams
            if weight and weight>capacity then weight=nil end
            if not skip and not weight then break end
            local prev=next_set[#next_set]
            if skip and (not weight or skip.grams<weight
                or (skip.grams==weight and skip.price>=base.price+item.price)) then
                if not prev or skip.price>prev.price then next_set[#next_set+1]=skip end
                i=i+1
            else
                local price=base.price+item.price
                if not prev or price>prev.price then
                    next_set[#next_set+1]={grams=weight,price=price,entry=item,previous=base}
                end
                j=j+1
            end
        end
        -- Bound game-thread work for exceptionally large modded inventories.
        if #next_set>2048 then
            local thin={}
            for n=1,#next_set-1,2 do thin[#thin+1]=next_set[n] end
            thin[#thin+1]=next_set[#next_set]
            next_set=thin
        end
        frontier=next_set
    end
    return frontier[#frontier]
end

-- Before/after must be obtained from the engine by the adapter, not inferred from a missing widget.
function M.verify_transfer(expected,before,after)
    if type(expected)~="table" or type(before)~="table" or type(after)~="table" then return false end
    if not integer(expected.quantity) or expected.quantity==0 or not id(expected.uid) or not id(expected.sku) or not id(expected.source) then return false end
    for _,v in ipairs({before,after}) do
        if v.source~=expected.source or v.uid~=expected.uid or v.sku~=expected.sku
           or not integer(v.source_qty) or not integer(v.backpack_qty) or v.verified~=true then return false end
    end
    return before.source_qty-after.source_qty==expected.quantity and after.backpack_qty-before.backpack_qty==expected.quantity
end
return M
