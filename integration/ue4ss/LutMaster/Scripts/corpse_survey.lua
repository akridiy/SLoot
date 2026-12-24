-- Non-mutating surrounding-body detection. Unrecognized states remain unknown.
local UEHelpers=require("UEHelpers")
local utils=require("utils")
local M={}
local function get(fn)
    local ok,x=pcall(fn)
    if ok then return x end
end
local function position(x)
    local p=get(function() return x:K2_GetActorLocation() end)
    if p and utils.finite(p.X) and utils.finite(p.Y) and utils.finite(p.Z) then return p end
end
-- The native AObj exposes IsAlive. Some blueprints also expose IsDead.
-- nil means neither method confirmed a state and must never authorize a transfer.
function M.is_dead(actor)
    if not get(function() return actor:IsValid() end) then return nil end
    local alive=get(function() return actor:IsAlive() end)
    if type(alive)=="boolean" then return not alive end
    -- Missing UE methods may resolve to non-callable TrivialObject wrappers.
    local dead=get(function() return actor.IsDead end)
    if type(dead)=="function" then
        local state=get(function() return dead(actor) end)
        if type(state)=="boolean" then return state end
    end
    return nil
end
function M.inspect(pawn,meters)
    if not utils.finite(meters) or meters<5 or meters>100 then return nil end
    local origin=position(pawn)
    if not origin then return nil end
    -- A collision overlap alone misses some ragdolls. Enumerate the proven human actor class.
    local actors=get(function() return FindAllOf("BP_AI_Human_C") end)
    if type(actors)~="table" then return nil end
    local found={bodies={},nearby=0,unknown=0,complete=true}
    local seen={}
    for i,raw in ipairs(actors) do
        if i>512 then found.complete=false;break end
        local actor=utils.unwrap_obj(raw)
        local pos=actor and position(actor)
        if pos then
            local dx,dy,dz=pos.X-origin.X,pos.Y-origin.Y,pos.Z-origin.Z
            local dist=math.sqrt(dx*dx+dy*dy+dz*dz)/100
            if dist<=meters then
                local id=get(function() return actor:GetFullName() end)
                if type(id)~="string" then
                    found.complete=false
                elseif not seen[id] then
                    seen[id]=true
                    found.nearby=found.nearby+1
                    local dead=M.is_dead(actor)
                    if dead==true then
                        found.bodies[#found.bodies+1]={actor=actor,id=id,distance=dist,dx=dx/100,dy=dy/100,dz=dz/100}
                    elseif dead==nil then
                        found.unknown=found.unknown+1
                    end
                end
            end
        else
            found.complete=false
        end
    end
    table.sort(found.bodies,function(a,b)return a.distance<b.distance end)
    return found
end
function M.report(pawn)
    local radius=require("config").loot_options.radius or 100
    local z=M.inspect(pawn,radius)
    if not z then print("[LutMasterCorpse] native actor list unavailable\n");return end
    print(string.format("[LutMasterCorpse] radius=%dm nearby=%d dead=%d unknown=%d complete=%s\n",
       radius,z.nearby,#z.bodies,z.unknown,tostring(z.complete)))
end
return M
