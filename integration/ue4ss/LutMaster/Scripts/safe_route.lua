-- Safe Route module: position, anomaly scan, target waypoint, and safe detour bearing
local UEHelpers = require("UEHelpers")
local config = require("config")
local utils = require("utils")
local local_detour = require("local_detour")

local M = {}
local sequence = 0
local target_pos = nil

function M.set_target()
    utils.with_player_pawn("LutMaster", function(controller, pawn)
        local pos = pawn:K2_GetActorLocation()
        if not pos or not utils.finite(pos.X) or not utils.finite(pos.Y) or not utils.finite(pos.Z) then
            utils.notify(controller, "No valid player coordinates.", "F7 target")
            return
        end
        target_pos = { X = pos.X, Y = pos.Y, Z = pos.Z }
        print(string.format("[LutMaster] target_set x=%.3f y=%.3f z=%.3f\n", pos.X, pos.Y, pos.Z))
        utils.notify(controller, string.format("Saved current position (%.0f, %.0f). No map marker.", pos.X, pos.Y), "F7 target")
    end)
end

function M.scan()
    utils.with_player_pawn( "LutMaster", function(controller, pawn)
        local pos = pawn:K2_GetActorLocation()
        if not pos or not utils.finite(pos.X) or not utils.finite(pos.Y) or not utils.finite(pos.Z) then
            utils.notify(controller, "No valid player coordinates.", "F6 route")
            return
        end

        sequence = sequence + 1
        print(string.format("[LutMaster] position seq=%d x=%.6f y=%.6f z=%.6f\n",
            sequence, pos.X, pos.Y, pos.Z))

        local ksl = UEHelpers.GetKismetSystemLibrary()
        local actorClass = StaticFindObject("/Script/Engine.Actor")
        local outActors = {}
        local anomalies = {}
        local complete = true
        local ok_ov, hit = pcall(function()
            return ksl:SphereOverlapActors(pawn, pos, config.scan_radius_uu, {}, actorClass, {pawn}, outActors)
        end)
        if ok_ov and hit and type(outActors) == "table" then
            local checked = 0
            for _, raw in ipairs(outActors) do
                if checked >= config.max_actors then complete=false; break end
                local actor = utils.unwrap_obj(raw)
                if not actor then complete=false end
                if actor then
                    checked = checked + 1
                    local cls = tostring(actor:GetClass():GetFullName())
                    if string.find(cls, "Anomaly", 1, true) then
                        local apos = actor:K2_GetActorLocation()
                        if apos and utils.finite(apos.X) and utils.finite(apos.Y) and utils.finite(apos.Z) then
                            local dx, dy, dz = apos.X - pos.X, apos.Y - pos.Y, apos.Z - pos.Z
                            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                            table.insert(anomalies, { X = apos.X, Y = apos.Y, dist = dist, cls = cls })
                            print(string.format(
                                "[LutMaster] anomaly seq=%d dist=%.1f x=%.3f y=%.3f z=%.3f class=%s\n",
                                sequence, dist, apos.X, apos.Y, apos.Z, cls))
                        else
                            complete=false
                        end
                    end
                end
            end
        end

        if not ok_ov or type(hit) ~= "boolean" or type(outActors) ~= "table" then
            utils.notify(controller, "Anomaly scan unavailable. Route safety is unknown.", "F6 route")
            return
        end

        if target_pos then
            local plan=local_detour.plan(pos,target_pos,anomalies,config.scan_radius_uu,config.danger_radius_uu,complete and hit)
            local msgs={
                unknown="Scan incomplete. No route advice.",
                arrived="You reached the saved point.",
                outside="Saved point beyond validated scan range. No route advice.",
                blocked="Hazard detected. No clear local detour found."
            }
            local msg=msgs[plan.kind]
            if plan.kind=="direct" then
                msg=string.format("Point %.0f m away; no scanned hazard on the line. Terrain unverified.",plan.meters)
            elseif plan.kind=="detour" then
                local dx,dy=plan.point.X-pos.X,plan.point.Y-pos.Y
                local heading=(math.deg(math.atan(dy,dx))+360)%360
                msg=string.format("Local detour: %.0f m at %.0f deg (world +X). Only scanned hazards; terrain unverified.",plan.meters,heading)
            end
            print("[LutMaster] " .. msg .. "\n")
            utils.notify(controller, msg, "F6 route")
        else
            local msg = string.format("Scan #%d: %d anomalies nearby (F7 saves current position)", sequence, #anomalies)
            utils.notify(controller, msg, "F6 route")
        end
        print(string.format("[LutMaster] scan_done seq=%d anomalies=%d\n", sequence, #anomalies))
    end)
end

return M
