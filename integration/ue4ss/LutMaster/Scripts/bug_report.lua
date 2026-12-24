-- Minimal local diagnostics. No network, shell execution, raw crash dumps or personal data.
local M={}
local pack=table.pack or function(...) return {n=select("#",...),...} end
local unpack_values=table.unpack or unpack
local src=(debug and debug.getinfo and debug.getinfo(1,"S").source or ""):gsub("\\","/")
local dir=src:match("^@(.+)/[Ss]cripts/[^/]+$")
local cfg,seq,events,pending=nil,0,{},{}
local function esc(s)
    return (tostring(s):gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub('"',"&quot;"):gsub("'","&#39;"))
end
local function write(name,data)
    if not dir then return false end
    local ok,result=pcall(function()
        local f=io.open(dir.."/"..name,"wb")
        if not f then return false end
        local wrote=f:write(data)
        local closed=f:close()
        return wrote~=nil and closed~=nil
    end)
    return ok and result or false
end
local function read(name)
    if not dir then return nil end
    local ok,result=pcall(function()
        local f=io.open(dir.."/"..name,"rb")
        if not f then return nil end
        local data=f:read(12001)
        f:close()
        if data and #data<=12000 then return data end
    end)
    return ok and result or nil
end
local function safe_label(label)
    -- Accept only internal operation labels, never arbitrary player/user text.
    if type(label)=="string" and #label<=64 and label:match("^[%w_%. %-]+$") then return label end
    return "mod-action"
end
local function error_signature(err)
    -- Do not store raw Lua errors, paths, player names, saves or other mod data.
    local text=type(err)=="string" and err or ""
    local file,line=text:match("([%w_%-]+%.lua):(%d+):")
    if file and #file<=48 and #line<=6 then return "lua-error "..file..":"..line end
    return "lua-error"
end
local function now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end
local function snapshot()
    local lines={"Mod: "..cfg.mod,"Version: "..cfg.version,"Schema: 1","Updated UTC: "..now()}
    for _,line in ipairs(events) do lines[#lines+1]=line end
    for _,record in pairs(pending) do lines[#lines+1]="IN_PROGRESS "..record.label end
    return table.concat(lines,"\n")
end
local function html(report,crash)
    local title=crash and "Possible interrupted mod operation / Возможное аварийное завершение" or "Bug report / Отчёт об ошибке"
    return '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'..esc(cfg.mod)..' Bug Report</title><style>body{background:#17191b;color:#eee;font:16px system-ui;max-width:760px;margin:40px auto;padding:24px}textarea,input,button{box-sizing:border-box;font:inherit;width:100%;margin:12px 0;padding:12px}textarea{background:#27292b;color:#eee;border:1px solid #888}button{background:#b89552;color:#111;cursor:pointer;border:none;font-weight:bold}label{display:block}input[type=checkbox]{width:auto;margin-right:8px}a{color:#e2bf80}</style><h1>'..esc(cfg.mod)..' / Bug Report</h1><h2>'..esc(title)..'</h2><p>Only technical operation labels and error locations are collected; review before submitting. Nothing is sent automatically.</p><p>Собираются только технические этапы и места ошибок. Просмотрите отчёт. Без согласия ничего не отправляется. Сервер может хранить обычные журналы доступа.</p><form action="'..esc(cfg.endpoint)..'" method="post"><label>Diagnostic report / Диагностика<textarea name="report" maxlength="12000" rows="12" required>'..esc(report)..'</textarea></label><label>What happened? / Что произошло? (optional)<textarea name="comment" maxlength="1500" rows="4" placeholder="Например: после нажатия кнопки / After clicking a button"></textarea></label><label><input type="checkbox" name="consent" value="yes" required> I reviewed and agree to send this report / Я проверил текст и согласен отправить отчёт.</label><button type="submit">Send bug report / Отправить баг-репорт</button></form><p>No save files, credentials, hardware identifiers or full crash dumps are included. / Сохранения, пароли и дампы не отправляются.</p>'
end
local function save()
    if not cfg or not dir then return end
    local data=snapshot()
    write("BugReport.html",html(data,false))
    -- Persist interrupted operations separately. Never infer a crash from normal exit.
    if next(pending) then write("bug-report-pending.txt",data)
    else write("bug-report-pending.txt","") end
end
local function add(line)
    events[#events+1]=line
    if #events>30 then table.remove(events,1) end
end
function M.init(mod,version,endpoint)
    if cfg then return end
    cfg={mod=mod,version=version,endpoint=endpoint}
    if not dir then return end
    local prev=read("bug-report-pending.txt")
    if prev and prev:find("\nIN_PROGRESS ",1,true) and prev:find("Mod: "..mod,1,true)==1 then
        -- Retain one prior interrupted report, even after the next clean action.
        if write("BugReport-Crash.html",html(prev,true)) then
            print("["..mod.."] Possible interrupted action. Review Mods/"..(mod=="SLoot" and "LutMaster" or mod).."/BugReport-Crash.html before sending.\n")
        else
            -- Do not overwrite the pending evidence when the crash HTML cannot be saved.
            cfg=nil; return
        end
    end
    add(now().." startup")
    save()
end
function M.begin(label)
    if not cfg then return nil end
    seq=seq+1
    local name=safe_label(label)
    pending[seq]={label=name}
    add(now().." BEGIN "..name)
    save()
    return seq
end
function M.finish(token,ok,err)
    if not token or not pending[token] then return end
    local name=pending[token].label
    pending[token]=nil
    add(now().." "..(ok and "END " or "ERROR ")..name..(ok and "" or " "..error_signature(err)))
    save()
end
function M.error(label,err)
    if not cfg then return end
    add(now().." ERROR "..safe_label(label).." "..error_signature(err))
    save()
end
function M.wrap(label,fn,...)
    local token=M.begin(label)
    local result=pack(pcall(fn,...))
    M.finish(token,result[1],result[2])
    if not result[1] then error(result[2],0) end
    return unpack_values(result,2,result.n)
end
function M.info()
    save()
    return "Review BugReport.html (or BugReport-Crash.html) in the mod folder; send only after reviewing. / Откройте BugReport.html или BugReport-Crash.html в папке мода."
end
return M
