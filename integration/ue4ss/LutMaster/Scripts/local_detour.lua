-- Local geometric advice: obstacles outside the scan and game terrain remain unknown.
local M = {}
local function d(a,b)
    return math.sqrt((a.X-b.X)^2+(a.Y-b.Y)^2)
end
local function near(p,a,b)
    local x,y=b.X-a.X,b.Y-a.Y
    local sq=x*x+y*y
    if sq==0 then return d(p,a) end
    local t=math.max(0,math.min(1,((p.X-a.X)*x+(p.Y-a.Y)*y)/sq))
    return d(p,{X=a.X+t*x,Y=a.Y+t*y})
end
function M.plan(pos,goal,anomalies,radius,clearance,complete)
    if not complete or radius<=clearance or clearance<=0 then return {kind="unknown"} end
    local length=d(pos,goal)
    if length<100 then return {kind="arrived"} end
    local function inside(p)
        return d(p,pos)<=radius-clearance
    end
    if not inside(goal) then return {kind="outside"} end
    local function clear(a,b)
        for _,h in ipairs(anomalies) do
            if near(h,a,b)<clearance then return false end
        end
        return true
    end
    if clear(pos,goal) then return {kind="direct",meters=length/100} end
    local best,min
    local dx,dy=(goal.X-pos.X)/length,(goal.Y-pos.Y)/length
    for _,fraction in ipairs({.25,.5,.75}) do
        for _,side in ipairs({-1,1}) do
            for _,scale in ipairs({1,1.5,2,2.5,3}) do
                local off=side*scale*clearance
                local p={X=pos.X+dx*length*fraction-dy*off,Y=pos.Y+dy*length*fraction+dx*off}
                if inside(p) and clear(pos,p) and clear(p,goal) then
                    local score=d(pos,p)+d(p,goal)
                    if not min or score<min then
                        min=score;best={kind="detour",meters=d(pos,p)/100,offset=math.abs(off)/100,side=side,total=score/100,point=p}
                    end
                end
            end
        end
    end
    return best or {kind="blocked"}
end
return M
