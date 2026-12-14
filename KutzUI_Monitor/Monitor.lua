---------------------------------------------------------------------------
-- KutzUI / Monitor              (module "monitor")
--
-- Watches EVERY addon that is running, not just this one, and tells you what is worth fixing.
-- Open the report with  /kutz mon   (menu: Modules page switches the whole thing on or off).
--
--   Lua errors     every error, whichever addon it came from, counted per distinct message
--                  (the addon is found from the file path in the message or the stack). Blizzard's own
--                  error window still shows exactly as before; this only listens.
--   Blocked        "an addon tried a protected action" (taint) events: ADDON_ACTION_BLOCKED / FORBIDDEN.
--   Frame time     how long each frame took, as a histogram, and every hitch of 100 ms or more
--                  (with whether you were in combat and, if CPU profiling is on, the busiest addon).
--   Memory         per addon right now, and how fast each one is growing (a leak shows as steady
--                  growth of what is left after garbage collection), from the log Core.lua already keeps.
--   CPU            per addon, in ms of work per second. The game only measures this while its script
--                  profiling switch is on:  /kutz mon cpu on  then /reload  (it slows the game a little,
--                  so switch it off again when you are done:  /kutz mon cpu off).
--
-- The report starts with a ranked "refactor candidates" list, then one row per addon, then the details.
-- Everything is kept in KutzUIDB.monitor, so the saved file after logging out holds the last session
-- plus short summaries of the five before it. The same moment writes KutzUIDB.monitor.findings,
-- a short ranked copy (errors, blocked actions, memory growth) of plain strings and numbers.
-- Opening this report writes that copy too.
--
--   /kutz mon              open the report window      /kutz mon print   the top of it in chat
--   /kutz mon reset        start counting again        /kutz mon alert on|off   a chat line for a NEW error
--   /kutz mon cpu on|off   the game's CPU profiling (needs /reload)
--
-- Cost: nothing runs per error except a counter; one tiny function per frame (the frame-time counter);
-- a 10 second tick that does real work only while CPU profiling is on.
---------------------------------------------------------------------------
local ns = _G.KutzUI

ns.Module("monitor", function()

local Report                                -- defined below; the logout handler calls it

local issecret = issecretvalue or function() return false end
local function Plain(v) return v ~= nil and not issecret(v) end

local HITCH            = 0.100      -- seconds: a frame this long or longer is listed as a hitch
local MAX_ERRORS       = 60         -- distinct error messages kept (the counts stay exact beyond that)
local MAX_HITCHES      = 40
local MAX_HISTORY      = 5
local TICK             = 10         -- seconds between CPU samples
local CPU_HEAVY_AVG    = 3          -- ms of work per second, averaged: worth a look
local CPU_HEAVY_PEAK   = 30         -- ms per second over one 10 s window
local LEAK_KB_PER_HOUR = 500
local BIG_ADDON_KB     = 50 * 1024

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
local function Fresh()
    return {
        t0 = time(), tEnd = time(),
        errTotal = 0, errOverflow = 0, errors = {}, errByAddon = {},
        taintTotal = 0, taint = {},
        frames = 0, frameSum = 0, hist = { 0, 0, 0, 0, 0, 0, 0 },
        hitchN = 0, hitchCombat = 0, worst = 0, hitches = {},
        cpu = {}, cpuT0 = nil,
    }
end

local function Top(map, n)                          -- { {name, value}, ... } biggest first
    local list = {}
    for k, v in pairs(map) do list[#list + 1] = { k, v } end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    while #list > n do table.remove(list) end
    return list
end

local function Summarize(c)
    local errs = {}
    for _, e in ipairs(Top(c.errByAddon or {}, 3)) do errs[#errs + 1] = e[1] .. " x" .. e[2] end
    local cpuAvg = {}
    local span = (c.cpuLastT and c.cpuT0) and (c.cpuLastT - c.cpuT0) or 0
    if span > 0 then
        for name, r in pairs(c.cpu or {}) do cpuAvg[name] = (r.total - (r.base or r.total)) / span end
    end
    local cpu = {}
    for _, e in ipairs(Top(cpuAvg, 3)) do cpu[#cpu + 1] = string.format("%s %.1f ms/s", e[1], e[2]) end
    return {
        t0 = c.t0, minutes = math.floor(((c.tEnd or c.t0) - c.t0) / 60),
        errors = c.errTotal or 0, errAddons = table.concat(errs, ", "),
        blocked = c.taintTotal or 0,
        hitches = c.hitchN or 0, worstMs = math.floor((c.worst or 0) * 1000 + 0.5),
        fps = (c.frameSum or 0) > 0 and math.floor(c.frames / c.frameSum + 0.5) or 0,
        cpuTop = table.concat(cpu, ", "),
    }
end

KutzUIDB.monitor = type(KutzUIDB.monitor) == "table" and KutzUIDB.monitor or {}
local store = KutzUIDB.monitor
store.history = type(store.history) == "table" and store.history or {}
if type(store.cur) == "table" and store.cur.t0 then          -- the session before this one
    local ok, s = pcall(Summarize, store.cur)
    if ok then
        table.insert(store.history, s)
        while #store.history > MAX_HISTORY do table.remove(store.history, 1) end
    end
end
local cur = Fresh()
store.cur = cur

---------------------------------------------------------------------------
-- Errors
---------------------------------------------------------------------------
local ADDON_PATH = "[Ii]nterface[\\/][Aa]dd[Oo]ns[\\/]([^\\/]+)[\\/]"
local lastAlert = 0

local function Classify(msg, stack)
    -- the addon named in the message; if the message points into Blizzard's code, the first real addon in the stack
    local first = msg:match(ADDON_PATH)
    if first and not first:find("^Blizzard_") then return first, false end
    for name in (stack or ""):gmatch(ADDON_PATH) do
        if not name:find("^Blizzard_") then return name, true end    -- true: "through Blizzard code"
    end
    if first then return first, false end
    if msg:find("[Ff]rame[Xx][Mm][Ll]") or msg:find("SharedXML") then return "Blizzard UI", false end
    return "(unknown)", false
end

local function Normalize(msg)
    msg = msg:gsub("0x%x+", "0x?")                  -- addresses differ between otherwise identical errors
    if #msg > 300 then msg = msg:sub(1, 300) end
    return msg
end

local function Record(msg)
    local c = cur
    c.errTotal = c.errTotal + 1
    local text = (type(msg) == "string" and not issecret(msg)) and msg or "(message hidden by the game)"
    local stack = ""
    if _G.debugstack then
        local ok, s = pcall(_G.debugstack, 2, 14, 0)
        if ok and type(s) == "string" then
            -- leave out our own frames so the monitor never blames itself
            s = s:gsub("[^\n]*Monitor%.lua[^\n]*\n?", "")
            stack = s
        end
    end
    local addon, via = Classify(text, stack)
    c.errByAddon[addon] = (c.errByAddon[addon] or 0) + 1

    local sig = addon .. "|" .. Normalize(text)
    local rec = c.errors[sig]
    if not rec then
        local n = 0
        for _ in pairs(c.errors) do n = n + 1 end
        if n >= MAX_ERRORS then c.errOverflow = c.errOverflow + 1 return end
        rec = { addon = addon, via = via, msg = text:sub(1, 400), stack = stack:sub(1, 800),
                count = 0, first = time() }
        c.errors[sig] = rec
        if KutzUIDB.monAlert ~= false and GetTime() - lastAlert > 10 then
            lastAlert = GetTime()
            print("|cffff6666KutzUI monitor:|r new error in |cffffd24d" .. addon .. "|r: "
                .. text:sub(1, 90):gsub("|", "||") .. "   (/kutz mon)")
        end
    end
    rec.count = rec.count + 1
    rec.last = time()
    rec.combat = InCombatLockdown() and true or false
end

-- Keep every wrapped error handler in a stack (oldest at [1], newest at [#chain]).
-- If another addon (e.g. BugGrabber) wraps our Handler and later InstallHandler()
-- wraps it again, a re-entrant call back into Handler steps down the chain instead
-- of dropping Blizzard's original handler.
local chain = {}
local seen = {}
local depth = 0
local function Handler(msg)
    if depth == 0 then
        pcall(Record, msg)
        local n = #chain
        if n == 0 then return end
        depth = n
        local ok, ret = pcall(chain[n], msg)
        depth = 0
        if ok then return ret end
        return
    end
    local nextIdx = depth - 1
    if nextIdx < 1 then return end                  -- already at the bottom of the chain: do not loop
    local prevDepth = depth
    depth = nextIdx
    local ok, ret = pcall(chain[nextIdx], msg)
    depth = prevDepth
    if ok then return ret end
end

local function InstallHandler()
    if not (_G.geterrorhandler and _G.seterrorhandler) then return end
    local now = geterrorhandler()
    if now == Handler then return end
    if type(now) == "function" and not seen[now] then
        seen[now] = true
        chain[#chain + 1] = now
    end
    seterrorhandler(Handler)
end
InstallHandler()

---------------------------------------------------------------------------
-- Blocked / tainted actions
---------------------------------------------------------------------------
local function RecordTaint(event, addon, fn)
    addon = Plain(addon) and tostring(addon) or "?"
    fn = Plain(fn) and tostring(fn) or "?"
    local kind = event == "ADDON_ACTION_FORBIDDEN" and "forbidden" or "blocked"
    local key = kind .. "|" .. addon .. "|" .. fn
    local rec = cur.taint[key]
    if not rec then
        local n = 0
        for _ in pairs(cur.taint) do n = n + 1 end
        if n >= MAX_ERRORS then return end
        rec = { addon = addon, fn = fn, kind = kind, count = 0, first = time() }
        cur.taint[key] = rec
    end
    rec.count = rec.count + 1
    rec.last = time()
    cur.taintTotal = cur.taintTotal + 1
end

---------------------------------------------------------------------------
-- Which addons exist and are loaded
---------------------------------------------------------------------------
local function Call(fn, ...) if fn then return fn(...) end end
local function NumAddOns() return Call((C_AddOns and C_AddOns.GetNumAddOns) or _G.GetNumAddOns) or 0 end
local function AddOnName(i)
    local n = Call((C_AddOns and C_AddOns.GetAddOnInfo) or _G.GetAddOnInfo, i)
    if type(n) == "table" then n = n.name end
    return type(n) == "string" and n or nil
end
local function IsLoaded(i) return Call((C_AddOns and C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded, i) and true or false end

local function LoadedNames()
    local list = {}
    for i = 1, NumAddOns() do
        local n = AddOnName(i)
        if n and IsLoaded(i) then list[#list + 1] = n end
    end
    return list
end

---------------------------------------------------------------------------
-- CPU (only while the game's script profiling is on)
---------------------------------------------------------------------------
local function ProfilingOn() return _G.GetCVar and GetCVar("scriptProfile") == "1" end
local cpuPrev, lastTop = {}, nil

local function SampleCPU()
    if not ProfilingOn() then return end
    local upd = (C_AddOns and C_AddOns.UpdateAddOnCPUUsage) or _G.UpdateAddOnCPUUsage
    local get = (C_AddOns and C_AddOns.GetAddOnCPUUsage) or _G.GetAddOnCPUUsage
    if not (upd and get) then return end
    upd()
    local now = GetTime()
    local dt = cur.cpuLastT and (now - cur.cpuLastT) or nil
    cur.cpuT0 = cur.cpuT0 or now
    cur.cpuLastT = now
    local topName, topRate = nil, 0
    for _, name in ipairs(LoadedNames()) do
        local ok, total = pcall(get, name)
        if ok and type(total) == "number" then
            local rec = cur.cpu[name]
            if not rec then rec = { base = total, total = total, peak = 0, last = 0 }; cur.cpu[name] = rec end
            local prev = cpuPrev[name]
            cpuPrev[name] = total
            rec.total = total
            if prev and dt and dt > 0 and total >= prev then
                local rate = (total - prev) / dt
                rec.last = rate
                if rate > rec.peak then rec.peak = rate end
                if rate > topRate then topName, topRate = name, rate end
            end
        end
    end
    lastTop = (topRate >= 0.5) and topName or nil
end

---------------------------------------------------------------------------
-- Frame time
---------------------------------------------------------------------------
local skip = 3                                      -- frames to ignore after a loading screen
local frameWatcher = CreateFrame("Frame")
frameWatcher:SetScript("OnUpdate", function(_, e)
    if skip > 0 then skip = skip - 1 return end
    if e > 5 then return end                        -- the game was paused / minimised, not slow
    local c = cur
    c.frames = c.frames + 1
    c.frameSum = c.frameSum + e
    local h = c.hist
    if     e < 0.0084 then h[1] = h[1] + 1
    elseif e < 0.0167 then h[2] = h[2] + 1
    elseif e < 0.0334 then h[3] = h[3] + 1
    elseif e < 0.0500 then h[4] = h[4] + 1
    elseif e < HITCH  then h[5] = h[5] + 1
    elseif e < 0.250  then h[6] = h[6] + 1
    else                   h[7] = h[7] + 1 end
    if e >= HITCH then
        local combat = InCombatLockdown() and true or false
        c.hitchN = c.hitchN + 1
        if combat then c.hitchCombat = c.hitchCombat + 1 end
        if e > c.worst then c.worst = e end
        local list = c.hitches
        list[#list + 1] = { t = time(), ms = math.floor(e * 1000 + 0.5), combat = combat, suspect = lastTop }
        if #list > MAX_HITCHES then table.remove(list, 1) end
    end
end)

---------------------------------------------------------------------------
-- Events and the 10 second tick
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_ACTION_BLOCKED")
ev:RegisterEvent("ADDON_ACTION_FORBIDDEN")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("LOADING_SCREEN_DISABLED")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:SetScript("OnEvent", function(_, event, a1, a2)
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        pcall(RecordTaint, event, a1, a2)
    elseif event == "PLAYER_LOGOUT" then
        cur.tEnd = time()
        local ok, err = pcall(Report)         -- ranked findings into KutzUIDB.monitor.findings, for the export
        if not ok then print("|cff33ff99KutzUI:|r monitor snapshot was not saved: " .. tostring(err)) end
    else
        skip = 3
        InstallHandler()                            -- an addon that loaded later may have replaced the handler
    end
end)

local function Tick()
    cur.tEnd = time()
    if ProfilingOn() then pcall(SampleCPU) end
    InstallHandler()
    C_Timer.After(TICK, Tick)
end
C_Timer.After(TICK, Tick)
C_Timer.After(20, function() if not InCombatLockdown() and ns.MemSnapshot then pcall(ns.MemSnapshot, "monitor") end end)

---------------------------------------------------------------------------
-- The report
---------------------------------------------------------------------------
local function Clock(t) return (t and _G.date) and date("%H:%M:%S", t) or "?" end
local function Dur(sec)
    sec = math.max(0, math.floor(sec))
    if sec >= 3600 then return string.format("%dh %02dm", math.floor(sec / 3600), math.floor((sec % 3600) / 60)) end
    return string.format("%dm %02ds", math.floor(sec / 60), sec % 60)
end
local function KB(kb)
    if not kb then return "-" end
    if kb >= 1024 then return string.format("%.1f MB", kb / 1024) end
    return string.format("%.0f KB", kb)
end
local function OneLine(s) return (tostring(s):gsub("[\r\n]+", " ")) end

-- KB per hour each addon is growing by, or nil if too little data.
-- An addon's memory includes garbage the collector has not freed yet, so a busy addon zigzags: up by several MB,
-- back down after a collection, up again. A straight line through every note follows wherever the session happened
-- to end in that zigzag (KutzInventory, holding a steady 32 MB, read +850 KB an hour that way). So growth compares
-- floors instead: the lowest note in the session's second half against the lowest in its first half, which is what
-- the addon still holds after a collection. A real leak raises the floor; garbage only raises the peaks.
-- Each half needs a few notes (one every 5 minutes) to catch a low point, hence MIN_GROWTH_SPAN.
local MIN_GROWTH_SPAN = 2400
local function Growth()
    local log, pts = KutzUIDB.memLog, {}
    if type(log) ~= "table" then return nil end
    for _, s in ipairs(log) do if (s.t or 0) >= cur.t0 and type(s.a) == "table" then pts[#pts + 1] = s end end
    if #pts < 2 then return nil end
    local first, span = pts[1].t, pts[#pts].t - pts[1].t
    if span < MIN_GROWTH_SPAN then return nil end
    local mid, out = first + span / 2, {}
    for name in pairs(pts[#pts].a) do
        local early, late
        for _, s in ipairs(pts) do
            local y = s.a[name]
            if type(y) == "number" then
                if s.t <= mid then
                    if not early or y < early then early = y end
                elseif not late or y < late then
                    late = y
                end
            end
        end
        if early and late then out[name] = (late - early) / (span / 2 / 3600) end
    end
    return out, span
end

function Report()
    local lines = {}
    local function L(s) lines[#lines + 1] = s or "" end

    -- gather everything once
    local mem = {}
    if ns.AddonMemory then
        local ok, list = pcall(ns.AddonMemory)
        if ok and type(list) == "table" then for _, e in ipairs(list) do mem[e.name] = e.kb end end
    end
    local growth, growSpan = Growth()
    local profiling = ProfilingOn()
    local cpuSpan = (cur.cpuLastT and cur.cpuT0) and (cur.cpuLastT - cur.cpuT0) or 0
    local rows, loaded = {}, LoadedNames()
    local function Row(name)
        local r = rows[name]
        if not r then r = { name = name, err = 0, taint = 0 }; rows[name] = r end
        return r
    end
    for _, n in ipairs(loaded) do Row(n) end
    for name, n in pairs(cur.errByAddon) do Row(name).err = n end
    for _, t in pairs(cur.taint) do Row(t.addon).taint = Row(t.addon).taint + t.count end
    for name, kb in pairs(mem) do Row(name).kb = kb end
    if growth then for name, g in pairs(growth) do Row(name).grow = g end end
    if profiling and cpuSpan > 0 then
        for name, c in pairs(cur.cpu) do
            local r = Row(name)
            r.cpuAvg, r.cpuPeak = (c.total - c.base) / cpuSpan, c.peak
        end
    end

    -- refactor candidates
    local cand = {}
    local function Add(score, tag, text, addon) cand[#cand + 1] = { score = score, tag = tag, text = text, addon = addon } end
    for _, r in pairs(rows) do
        if r.err > 0 then
            local worst
            for _, e in pairs(cur.errors) do
                if e.addon == r.name and (not worst or e.count > worst.count) then worst = e end
            end
            Add(1000 + math.min(r.err, 900), "ERRORS",
                string.format("%s: %d error%s%s", r.name, r.err, r.err == 1 and "" or "s",
                    worst and ("  - most often: " .. OneLine(worst.msg):sub(1, 110)) or ""), r.name)
        end
        if r.taint > 0 then
            Add(800 + math.min(r.taint, 100), "BLOCKED", string.format("%s: %d blocked / forbidden action%s (taint)", r.name, r.taint, r.taint == 1 and "" or "s"), r.name)
        end
        if r.cpuAvg and (r.cpuAvg >= CPU_HEAVY_AVG or (r.cpuPeak or 0) >= CPU_HEAVY_PEAK) then
            Add(600 + r.cpuAvg, "CPU", string.format("%s: %.1f ms/s on average, %.1f ms/s at its worst 10 s", r.name, r.cpuAvg, r.cpuPeak or 0), r.name)
        end
        if r.grow and r.grow >= LEAK_KB_PER_HOUR then
            Add(500 + math.min(r.grow / 100, 99), "MEMORY GROWTH", string.format("%s: growing about %s per hour (now %s) - possible leak", r.name, KB(r.grow), KB(r.kb)), r.name)
        end
        if r.kb and r.kb >= BIG_ADDON_KB then
            Add(300 + r.kb / 10240, "BIG", string.format("%s: %s of memory", r.name, KB(r.kb)), r.name)
        end
    end
    if cur.hitchN >= 5 then
        local by = {}
        for _, h in ipairs(cur.hitches) do if h.suspect then by[h.suspect] = (by[h.suspect] or 0) + 1 end end
        local top = Top(by, 1)[1]
        Add(400 + math.min(cur.hitchN, 99), "HITCHES", string.format("%d frames of %d ms or more (worst %d ms), %d in combat%s",
            cur.hitchN, HITCH * 1000, math.floor(cur.worst * 1000 + 0.5), cur.hitchCombat,
            top and (", busiest addon at those moments: " .. top[1]) or (profiling and "" or "  (turn CPU profiling on to see who)")),
            top and top[1] or nil)
    end
    for label, err in pairs(ns.moduleErrors or {}) do
        Add(1500, "KUTZUI MODULE FAILED", label .. ": " .. OneLine(err):sub(1, 140), label)
    end
    table.sort(cand, function(a, b) return a.score > b.score end)

    -- header
    local version = select(1, GetBuildInfo and GetBuildInfo() or "?")
    L("KUTZUI MONITOR - every loaded addon")
    L(string.format("Session started %s, %s so far.   Game %s.   %d addons loaded.", Clock(cur.t0), Dur(time() - cur.t0), tostring(version), #loaded))
    L("CPU profiling: " .. (profiling and "ON" or "OFF   (to measure CPU: /kutz mon cpu on, then /reload)"))
    L()

    L("== REFACTOR CANDIDATES (worst first) ==")
    if #cand == 0 then L("  nothing found yet - no errors, no blocked actions, nothing heavy.") end
    for i, c in ipairs(cand) do
        if i > 15 then L("  ... and " .. (#cand - 15) .. " more") break end
        L(string.format("%2d. [%s] %s", i, c.tag, c.text))
    end
    L()

    -- one row per addon
    L("== ALL ADDONS ==   (sorted: errors, then blocked, then CPU, then memory)")
    L(string.format("%-30s %6s %7s %10s %12s %9s %9s", "Addon", "Errors", "Blocked", "Memory", "Growth/hour", "CPU avg", "CPU peak"))
    local list = {}
    for _, r in pairs(rows) do list[#list + 1] = r end
    table.sort(list, function(a, b)
        if a.err ~= b.err then return a.err > b.err end
        if a.taint ~= b.taint then return a.taint > b.taint end
        if (a.cpuAvg or 0) ~= (b.cpuAvg or 0) then return (a.cpuAvg or 0) > (b.cpuAvg or 0) end
        return (a.kb or 0) > (b.kb or 0)
    end)
    for _, r in ipairs(list) do
        L(string.format("%-30s %6d %7d %10s %12s %9s %9s", r.name:sub(1, 30), r.err, r.taint, KB(r.kb),
            r.grow and (KB(r.grow)) or "-",
            r.cpuAvg and string.format("%.2f", r.cpuAvg) or "-", r.cpuPeak and string.format("%.1f", r.cpuPeak) or "-"))
    end
    if not growth then L("  (memory growth needs about 40 minutes of notes; one is taken every 5 minutes)") end
    if profiling then L("  CPU is in ms of work per second; 1 ms/s is about 0.1% of one core. Averaged over " .. Dur(cpuSpan) .. ".") end
    L()

    -- errors in detail
    L("== LUA ERRORS ==   " .. cur.errTotal .. " in total" .. (cur.errOverflow > 0 and (", " .. cur.errOverflow .. " more not listed (too many different ones)") or ""))
    local errs = {}
    for _, e in pairs(cur.errors) do errs[#errs + 1] = e end
    table.sort(errs, function(a, b) return a.count > b.count end)
    if #errs == 0 then L("  none") end
    for _, e in ipairs(errs) do
        L(string.format("  %dx  [%s]%s  first %s, last %s%s", e.count, e.addon, e.via and " (through Blizzard code)" or "", Clock(e.first), Clock(e.last), e.combat and ", in combat" or ""))
        L("      " .. OneLine(e.msg))
        if e.stack and e.stack ~= "" then
            local n = 0
            for line in e.stack:gmatch("[^\n]+") do
                n = n + 1
                if n > 5 then L("      ...") break end
                L("      at " .. line)
            end
        end
    end
    L()

    -- taint
    L("== BLOCKED / FORBIDDEN ACTIONS (taint) ==   " .. cur.taintTotal .. " in total")
    local ts = {}
    for _, t in pairs(cur.taint) do ts[#ts + 1] = t end
    table.sort(ts, function(a, b) return a.count > b.count end)
    if #ts == 0 then L("  none") end
    for _, t in ipairs(ts) do L(string.format("  %dx  [%s] %s  %s", t.count, t.addon, t.kind, t.fn)) end
    L()

    -- frame time
    L("== FRAME TIME ==")
    if cur.frameSum > 0 then
        local names = { "under 8 ms", "8-17 ms", "17-33 ms", "33-50 ms", "50-100 ms", "100-250 ms", "250 ms+" }
        L(string.format("  %d frames, %d fps on average.", cur.frames, math.floor(cur.frames / cur.frameSum + 0.5)))
        for i = 1, 7 do
            L(string.format("  %-11s %5.1f%%  (%d)", names[i], 100 * cur.hist[i] / cur.frames, cur.hist[i]))
        end
        L(string.format("  hitches (%d ms or more): %d, %d of them in combat, worst %d ms", HITCH * 1000, cur.hitchN, cur.hitchCombat, math.floor(cur.worst * 1000 + 0.5)))
        for i = math.max(1, #cur.hitches - 11), #cur.hitches do
            local h = cur.hitches[i]
            L(string.format("    %s  %4d ms  %s%s", Clock(h.t), h.ms, h.combat and "combat" or "      ", h.suspect and ("  busiest addon: " .. h.suspect) or ""))
        end
    else
        L("  no frames counted yet")
    end
    L()

    -- KutzUI itself
    L("== KUTZUI MODULES ==   (memory allocated while each started, approximate)")
    local km = {}
    for label, kb in pairs(ns.moduleMemory or {}) do km[#km + 1] = { label, kb } end
    table.sort(km, function(a, b) return a[2] > b[2] end)
    for _, e in ipairs(km) do L(string.format("  %-22s %s", e[1], KB(e[2]))) end
    L()

    -- earlier sessions
    L("== EARLIER SESSIONS ==")
    if #store.history == 0 then L("  none saved yet") end
    for i = #store.history, 1, -1 do
        local s = store.history[i]
        L(string.format("  %s  %d min  %d fps  errors %d%s  blocked %d  hitches %d (worst %d ms)%s",
            _G.date and date("%Y-%m-%d %H:%M", s.t0 or 0) or "?", s.minutes or 0, s.fps or 0, s.errors or 0,
            (s.errAddons and s.errAddons ~= "") and (" (" .. s.errAddons .. ")") or "",
            s.blocked or 0, s.hitches or 0, s.worstMs or 0,
            (s.cpuTop and s.cpuTop ~= "") and ("  CPU: " .. s.cpuTop) or ""))
    end

    -- Ranked copy kept in the saved file. Plain strings and numbers only, so a hidden
    -- value can never land there.
    local findings = {}
    for i, c in ipairs(cand) do
        if i > 15 then break end
        findings[i] = { rank = i, tag = c.tag, score = c.score, addon = c.addon, text = c.text }
    end
    local errList = {}
    for _, e in ipairs(errs) do
        errList[#errList + 1] = {
            addon = e.addon, count = e.count, message = OneLine(e.msg),
            throughBlizzard = e.via and true or false,
            first = e.first, last = e.last, inCombat = e.combat and true or false,
            stack = (e.stack and e.stack ~= "") and OneLine(e.stack):sub(1, 400) or nil,
        }
    end
    local blockedList = {}
    for _, t in ipairs(ts) do
        blockedList[#blockedList + 1] = { addon = t.addon, kind = t.kind, fn = t.fn, count = t.count }
    end
    local growthList = {}
    for _, r in pairs(rows) do
        if type(r.grow) == "number" then
            growthList[#growthList + 1] = {
                addon = r.name, kbPerHour = math.floor(r.grow + 0.5),
                kb = type(r.kb) == "number" and math.floor(r.kb + 0.5) or nil,
            }
        end
    end
    table.sort(growthList, function(a, b) return a.kbPerHour > b.kbPerHour end)
    while #growthList > 15 do table.remove(growthList) end
    local hist = {}
    for i, s in ipairs(store.history) do
        hist[i] = {
            started = s.t0, minutes = s.minutes or 0, fps = s.fps or 0, errors = s.errors or 0,
            errorAddons = s.errAddons or "", blocked = s.blocked or 0, hitches = s.hitches or 0,
            worstMs = s.worstMs or 0, cpuTop = s.cpuTop or "",
        }
    end
    local game = version
    if type(game) ~= "string" or game == "?" or not Plain(game) then game = nil end
    store.findings = {
        updated = time(), game = game,
        session = {
            started = cur.t0, ended = cur.tEnd or time(),
            minutes = math.floor(((cur.tEnd or cur.t0) - (cur.t0 or 0)) / 60),
            fps = (cur.frameSum or 0) > 0 and math.floor(cur.frames / cur.frameSum + 0.5) or 0,
            errors = cur.errTotal or 0, errorsOmitted = cur.errOverflow or 0,
            blocked = cur.taintTotal or 0, hitches = cur.hitchN or 0,
            hitchesInCombat = cur.hitchCombat or 0,
            worstMs = math.floor((cur.worst or 0) * 1000 + 0.5),
            addonsLoaded = #loaded, cpuProfiling = profiling and true or false,
        },
        findings = findings, errors = errList, blocked = blockedList,
        memoryGrowth = growthList, history = hist,
    }
    local topRamName, topRamKb = "-", 0
    for name, kb in pairs(mem) do
        if type(kb) == "number" and kb > topRamKb then topRamName, topRamKb = name, kb end
    end
    local snap = {
        loaded = #loaded, profiling = profiling, cpuSpan = cpuSpan,
        rows = list, cand = cand, errs = errs, taints = ts,
        topRamName = topRamName, topRamKb = topRamKb,
        avgFps = (cur.frameSum or 0) > 0 and math.floor(cur.frames / cur.frameSum + 0.5) or nil,
        worstMs = math.floor((cur.worst or 0) * 1000 + 0.5),
    }
    return table.concat(lines, "\n"), cand, snap
end

---------------------------------------------------------------------------
-- The window (redesigned with ns.Kit: KPI strip, CPU toggle, 4 tabs)
---------------------------------------------------------------------------
local frame

local function TagLook(tag, C)
    if tag == "ERRORS" or tag == "KUTZUI MODULE FAILED" then return "ERRORS", C.DANGER end
    if tag == "BLOCKED" then return "BLOCKED", C.WARNING end
    if tag == "CPU" then return "CPU", C.ACCENT_GOLD end
    if tag == "MEMORY GROWTH" then return "MEMORY", C.WARNING end
    if tag == "BIG" then return "BIG", C.INFO end
    if tag == "HITCHES" then return "HITCHES", C.WARNING end
    return tostring(tag or "INFO"), C.TEXT_SECONDARY
end

local function BuildKpiCard(parent, Kit, C, x, width, label)
    local card = CreateFrame("Frame", nil, parent)
    card:SetSize(width, 58)
    card:SetPoint("TOPLEFT", x, -10)
    local bg = Kit.Fill(card, "BACKGROUND", C.BG_SURFACE)
    bg:SetAllPoints()
    Kit.Border(card, C.BORDER_SUBTLE)
    local lbl = Kit.Text(card, Kit.MICRO, C.TEXT_MUTED, "LEFT")
    lbl:SetPoint("TOPLEFT", 10, -8)
    lbl:SetText(label)
    local val = Kit.Text(card, 16, C.TEXT_PRIMARY, "LEFT")
    val:SetPoint("TOPLEFT", 10, -22)
    val:SetWidth(width - 16)
    val:SetWordWrap(false)
    local sub = Kit.Text(card, Kit.MICRO, C.TEXT_SECONDARY, "LEFT")
    sub:SetPoint("BOTTOMLEFT", 10, 6)
    sub:SetWidth(width - 16)
    sub:SetWordWrap(false)
    card.val, card.sub = val, sub
    return card
end

local function BuildOverviewTab(parent, Kit, C)
    local pane = CreateFrame("Frame", nil, parent)
    pane:SetAllPoints()
    local card = Kit.CreateCard(pane, { title = "Ranked findings", count = 0 })
    card:SetPoint("TOPLEFT", 0, 0)
    card:SetPoint("BOTTOMRIGHT", 0, 34)
    pane.card = card

    local VISIBLE, ROW_H = 10, 30
    local rows, data, offset = {}, {}, 0
    local listHost = CreateFrame("Frame", nil, card)
    listHost:SetPoint("TOPLEFT", 10, -card.top)
    listHost:SetPoint("BOTTOMRIGHT", -18, 8)

    local empty = Kit.Text(listHost, Kit.BODY, C.SUCCESS, "CENTER")
    empty:SetPoint("CENTER", 0, 0)
    empty:SetText("All clear - no errors, no blocked actions, nothing heavy yet.")

    for i = 1, VISIBLE do
        local r = CreateFrame("Frame", nil, listHost)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
        r:SetPoint("RIGHT", 0, 0)
        if i % 2 == 0 then
            local z = Kit.Fill(r, "BACKGROUND", C.BG_ROW_ALT)
            z:SetAllPoints()
        end
        r.badge = Kit.CreateBadge(r, "INFO", C.INFO)
        r.badge:SetPoint("LEFT", 4, 0)
        r.text = Kit.Text(r, Kit.BODY, C.TEXT_PRIMARY, "LEFT")
        r.text:SetPoint("LEFT", 86, 0)
        r.text:SetPoint("RIGHT", -6, 0)
        r.text:SetWordWrap(false)
        r.kitTip = false
        r:EnableMouse(true)
        r:SetScript("OnEnter", Kit.ShowTip)
        r:SetScript("OnLeave", Kit.HideTip)
        r:Hide()
        rows[i] = r
    end

    local bar
    local function Render()
        local n = #data
        offset = math.max(0, math.min(offset, n - VISIBLE))
        empty:SetShown(n == 0)
        for i = 1, VISIBLE do
            local r, item = rows[i], data[offset + i]
            if item then
                local label, color = TagLook(item.tag, C)
                r.badge:SetBadge(label, color)
                r.text:SetText(item.text)
                r.kitTip = "[" .. label .. "] " .. item.text
                r:Show()
            else
                r.kitTip = false
                r:Hide()
            end
        end
        bar:SetShown(n > VISIBLE)
        bar:Update()
    end

    bar = Kit.CreateScrollbar(card, nil, {
        width = 8, wheelTarget = listHost,
        total = function() return #data end,
        visible = function() return VISIBLE end,
        getOffset = function() return offset end,
        setOffset = function(v) offset = v; Render() end,
    })
    bar:SetPoint("TOPRIGHT", -6, -card.top)
    bar:SetPoint("BOTTOMRIGHT", -6, 8)

    local summary = Kit.Text(pane, Kit.SMALL, C.TEXT_SECONDARY, "LEFT")
    summary:SetPoint("BOTTOMLEFT", 4, 8)
    summary:SetPoint("BOTTOMRIGHT", -4, 8)
    summary:SetWordWrap(false)

    function pane.Update(snap)
        data = snap.cand or {}
        offset = 0
        card:SetCount(#data)
        Render()
        local h = cur.hist or {}
        local smooth = cur.frames > 0 and (100 * ((h[1] or 0) + (h[2] or 0)) / cur.frames) or 0
        summary:SetText(string.format("Session %s  |  %d addons loaded  |  %d frames (%.1f%% under 17 ms)  |  worst frame %d ms",
            Dur(time() - cur.t0), snap.loaded or 0, cur.frames or 0, smooth, snap.worstMs or 0))
    end
    return pane
end

local function BuildAddonsTab(parent, Kit, C)
    local pane = CreateFrame("Frame", nil, parent)
    pane:SetAllPoints()
    local readout = Kit.Text(pane, Kit.SMALL, C.TEXT_MUTED, "RIGHT")
    readout:SetPoint("BOTTOMRIGHT", -4, 4)
    local hint = Kit.Text(pane, Kit.SMALL, C.TEXT_MUTED, "LEFT")
    hint:SetPoint("BOTTOMLEFT", 4, 4)
    hint:SetText("Click any column header to sort. Memory growth needs ~40 min of session notes.")

    local cols = {
        { key = "name",    title = "Addon",     width = 250, align = "LEFT" },
        { key = "err",     title = "Errors",    width = 72,  align = "RIGHT",
          color = function(r) local c = (r.err or 0) > 0 and C.DANGER or C.TEXT_MUTED; return c[1], c[2], c[3] end },
        { key = "taint",   title = "Blocked",   width = 80,  align = "RIGHT",
          color = function(r) local c = (r.taint or 0) > 0 and C.WARNING or C.TEXT_MUTED; return c[1], c[2], c[3] end },
        { key = "kb",      title = "Memory",    width = 104, align = "RIGHT",
          text = function(r) return KB(r.kb) end,
          color = function(r) local c = (r.kb or 0) >= BIG_ADDON_KB and C.INFO or C.TEXT_PRIMARY; return c[1], c[2], c[3] end },
        { key = "grow",    title = "Growth/hr", width = 108, align = "RIGHT",
          text = function(r) return r.grow and KB(r.grow) or "-" end,
          color = function(r) local c = (r.grow or 0) >= LEAK_KB_PER_HOUR and C.WARNING or C.TEXT_SECONDARY; return c[1], c[2], c[3] end },
        { key = "cpuAvg",  title = "CPU avg",   width = 100, align = "RIGHT",
          text = function(r) return r.cpuAvg and string.format("%.2f ms/s", r.cpuAvg) or "-" end,
          color = function(r) local c = (r.cpuAvg or 0) >= CPU_HEAVY_AVG and C.ACCENT_GOLD or C.TEXT_SECONDARY; return c[1], c[2], c[3] end },
        { key = "cpuPeak", title = "CPU peak",  width = 100, align = "RIGHT",
          text = function(r) return r.cpuPeak and string.format("%.1f ms/s", r.cpuPeak) or "-" end,
          color = function(r) local c = (r.cpuPeak or 0) >= CPU_HEAVY_PEAK and C.WARNING or C.TEXT_SECONDARY; return c[1], c[2], c[3] end },
    }
    local tbl = Kit.CreateSortableTable(pane, cols, {
        width = 848, height = 342, rowHeight = 22,
        sortKey = "kb", sortDesc = true, tiebreak = "name",
        readout = readout, emptyText = "No addons measured yet.",
    })
    tbl:SetPoint("TOPLEFT", 0, 0)
    function pane.Update(snap)
        tbl:SetData(snap.rows or {})
    end
    return pane
end

local function BuildErrorsTab(parent, Kit, C)
    local pane = CreateFrame("Frame", nil, parent)
    pane:SetAllPoints()
    local card = Kit.CreateCard(pane, { title = "Lua errors & blocked actions", count = 0 })
    card:SetPoint("TOPLEFT", 0, 0)
    card:SetPoint("BOTTOMRIGHT", 0, 0)

    local VISIBLE, ROW_H = 8, 38
    local rows, entries, offset = {}, {}, 0
    local listHost = CreateFrame("Frame", nil, card)
    listHost:SetPoint("TOPLEFT", 10, -card.top)
    listHost:SetPoint("BOTTOMRIGHT", -18, 8)

    local empty = Kit.Text(listHost, Kit.BODY, C.SUCCESS, "CENTER")
    empty:SetPoint("CENTER", 0, 0)
    empty:SetText("No Lua errors or blocked actions recorded this session.")

    for i = 1, VISIBLE do
        local r = CreateFrame("Frame", nil, listHost)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
        r:SetPoint("RIGHT", 0, 0)
        if i % 2 == 0 then
            local z = Kit.Fill(r, "BACKGROUND", C.BG_ROW_ALT)
            z:SetAllPoints()
        end
        r.badge = Kit.CreateBadge(r, "ERROR", C.DANGER)
        r.badge:SetPoint("TOPLEFT", 4, -5)
        r.head = Kit.Text(r, Kit.SMALL, C.ACCENT_GOLD, "LEFT")
        r.head:SetPoint("TOPLEFT", 82, -5)
        r.head:SetPoint("RIGHT", -6, 0)
        r.head:SetWordWrap(false)
        r.detail = Kit.Text(r, Kit.SMALL, C.TEXT_PRIMARY, "LEFT")
        r.detail:SetPoint("BOTTOMLEFT", 82, 5)
        r.detail:SetPoint("RIGHT", -6, 0)
        r.detail:SetWordWrap(false)
        r.kitTip, r.kitTipTitle = false, false
        r:EnableMouse(true)
        r:SetScript("OnEnter", Kit.ShowTip)
        r:SetScript("OnLeave", Kit.HideTip)
        r:Hide()
        rows[i] = r
    end

    local bar
    local function Render()
        local n = #entries
        offset = math.max(0, math.min(offset, n - VISIBLE))
        empty:SetShown(n == 0)
        for i = 1, VISIBLE do
            local r, item = rows[i], entries[offset + i]
            if item then
                r.badge:SetBadge(item.badge, item.color)
                r.head:SetText(item.head)
                r.detail:SetText(item.detail)
                r.kitTipTitle = item.head
                r.kitTip = item.tip
                r:Show()
            else
                r.kitTip, r.kitTipTitle = false, false
                r:Hide()
            end
        end
        bar:SetShown(n > VISIBLE)
        bar:Update()
    end

    bar = Kit.CreateScrollbar(card, nil, {
        width = 8, wheelTarget = listHost,
        total = function() return #entries end,
        visible = function() return VISIBLE end,
        getOffset = function() return offset end,
        setOffset = function(v) offset = v; Render() end,
    })
    bar:SetPoint("TOPRIGHT", -6, -card.top)
    bar:SetPoint("BOTTOMRIGHT", -6, 8)

    function pane.Update(snap)
        entries = {}
        for _, e in ipairs(snap.errs or {}) do
            local head = string.format("%dx  %s%s  (%s - %s%s)", e.count, e.addon,
                e.via and " via Blizzard" or "", Clock(e.first), Clock(e.last), e.combat and ", combat" or "")
            local msg = OneLine(e.msg)
            local tip = msg
            if e.stack and e.stack ~= "" then tip = tip .. "\n\n" .. e.stack:sub(1, 320) end
            entries[#entries + 1] = { badge = "ERROR", color = C.DANGER, head = head, detail = msg, tip = tip }
        end
        for _, t in ipairs(snap.taints or {}) do
            local head = string.format("%dx  %s  (%s)", t.count, t.addon, t.kind)
            entries[#entries + 1] = { badge = "BLOCKED", color = C.WARNING, head = head, detail = t.fn,
                tip = string.format("%s action: %s (first %s, last %s)", t.kind, t.fn, Clock(t.first), Clock(t.last)) }
        end
        offset = 0
        card:SetCount(#entries)
        Render()
    end
    return pane
end

local function BuildCopyTab(parent, Kit, C, win)
    local pane = CreateFrame("Frame", nil, parent)
    pane:SetAllPoints()

    local hint = Kit.Text(pane, Kit.SMALL, C.TEXT_SECONDARY, "LEFT")
    hint:SetPoint("TOPLEFT", 2, -2)
    hint:SetText("Full plain-text report. Click inside or press Select all, then Ctrl+C to copy.")

    local selectBtn = Kit.CreateButton(pane, {
        text = "Select all", width = 104, height = 22, icon = "copy",
        tooltip = "Selects the full report text so you can copy it with Ctrl+C.",
        onClick = function()
            if win.edit then win.edit:SetFocus(); win.edit:HighlightText() end
        end,
    })
    selectBtn:SetPoint("TOPRIGHT", 0, 0)

    local inset = CreateFrame("Frame", nil, pane)
    inset:SetPoint("TOPLEFT", 0, -28)
    inset:SetPoint("BOTTOMRIGHT", 0, 0)
    local ibg = Kit.Fill(inset, "BACKGROUND", C.BG_INPUT)
    ibg:SetAllPoints()
    Kit.Border(inset, C.BORDER_SUBTLE)

    local ok, box = pcall(CreateFrame, "Frame", nil, inset, "ScrollingEditBoxTemplate")
    local scrollingEdit = ok and box and type(box.GetEditBox) == "function" and box:GetEditBox() or nil
    if scrollingEdit then
        box:SetPoint("TOPLEFT", 8, -8)
        box:SetPoint("BOTTOMRIGHT", -24, 8)
        win.box = box
        win.edit = scrollingEdit
        local okBar, bar = pcall(CreateFrame, "EventFrame", nil, inset, "MinimalScrollBar")
        if okBar and bar and _G.ScrollUtil and box.ScrollBox then
            bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 6, 0)
            bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 6, 0)
            pcall(_G.ScrollUtil.RegisterScrollBoxWithScrollBar, box.ScrollBox, bar)
        end
    else
        local eb = CreateFrame("EditBox", nil, inset)
        eb:SetMultiLine(true)
        eb:SetPoint("TOPLEFT", 8, -8)
        eb:SetPoint("BOTTOMRIGHT", -8, 8)
        win.edit = eb
        win.plain = true
    end
    local eb = win.edit
    eb:SetAutoFocus(false)
    Kit.StyleText(eb, Kit.BODY, "")
    eb:SetTextColor(C.TEXT_PRIMARY[1], C.TEXT_PRIMARY[2], C.TEXT_PRIMARY[3])
    eb:SetScript("OnEscapePressed", function() win:Hide() end)
    return pane
end

local function Build()
    local Kit = ns.Kit
    local C = Kit.C
    frame = Kit.CreateWindow({
        name = "KutzMonitorFrame", width = 880, height = 580,
        title = "Addon Monitor", subtitle = "errors, taint, frame hitches and memory across every addon",
        footer = true,
    })
    frame:ClearAllPoints()
    frame:SetPoint("CENTER")
    frame.box, frame.edit, frame.plain = false, false, false

    -- Top KPI strip (5 cards + CPU profiling toggle)
    local kpiW, kpiGap = 128, 8
    frame.kpiErr   = BuildKpiCard(frame.body, Kit, C, 16,                     kpiW, "ERRORS")
    frame.kpiTaint = BuildKpiCard(frame.body, Kit, C, 16 + (kpiW + kpiGap),   kpiW, "BLOCKED")
    frame.kpiFps   = BuildKpiCard(frame.body, Kit, C, 16 + 2*(kpiW + kpiGap), kpiW, "AVG FPS")
    frame.kpiHitch = BuildKpiCard(frame.body, Kit, C, 16 + 3*(kpiW + kpiGap), kpiW, "HITCHES >=100MS")
    frame.kpiRam   = BuildKpiCard(frame.body, Kit, C, 16 + 4*(kpiW + kpiGap), kpiW, "TOP RAM")

    local cpuWanted = ProfilingOn()
    local cpuDirty = false
    local cpuBtn
    local cpuHint = Kit.Text(frame.body, Kit.MICRO, C.TEXT_MUTED, "CENTER")
    cpuHint:SetPoint("TOPRIGHT", -16, -46)
    cpuHint:SetWidth(172)
    cpuHint:SetWordWrap(true)

    local function SyncCpuUi()
        cpuBtn:SetLabel("CPU Profiling: " .. (cpuWanted and "ON" or "OFF"))
        cpuBtn:SetVariant(cpuWanted and "primary" or "default")
        if cpuDirty then
            cpuHint:SetText("Saved - /reload to apply")
            cpuHint:SetTextColor(C.WARNING[1], C.WARNING[2], C.WARNING[3], 1)
        else
            cpuHint:SetText(cpuWanted and "Measuring CPU (click to stop)" or "Click to enable (needs /reload)")
            cpuHint:SetTextColor(C.TEXT_MUTED[1], C.TEXT_MUTED[2], C.TEXT_MUTED[3], 1)
        end
    end
    cpuBtn = Kit.CreateButton(frame.body, {
        text = "CPU Profiling: OFF", width = 172, height = 30, icon = "gauge",
        tooltip = "Toggles the game's scriptProfile CVar so Addon Monitor can measure per-addon CPU ms/s. Takes effect after /reload.",
        onClick = function()
            cpuWanted = not cpuWanted
            cpuDirty = true
            pcall(SetCVar, "scriptProfile", cpuWanted and "1" or "0")
            SyncCpuUi()
        end,
    })
    cpuBtn:SetPoint("TOPRIGHT", -16, -12)
    frame.syncCpu = function()
        if not cpuDirty then cpuWanted = ProfilingOn() end
        SyncCpuUi()
    end

    -- 4 Tabs
    local tabHost = CreateFrame("Frame", nil, frame.body)
    tabHost:SetPoint("TOPLEFT", 16, -116)
    tabHost:SetPoint("BOTTOMRIGHT", -16, 10)

    local panes = {
        overview = BuildOverviewTab(tabHost, Kit, C),
        addons   = BuildAddonsTab(tabHost, Kit, C),
        errors   = BuildErrorsTab(tabHost, Kit, C),
        copy     = BuildCopyTab(tabHost, Kit, C, frame),
    }
    frame.panes = panes

    local tabBar = Kit.CreateTabBar(frame.body, {
        height = 28,
        items = {
            { key = "overview", label = "Overview",       icon = "triangle-alert" },
            { key = "addons",   label = "Addons",         icon = "gauge" },
            { key = "errors",   label = "Errors & Taint", icon = "info" },
            { key = "copy",     label = "Copy Report",    icon = "copy" },
        },
        onSelect = function(key)
            for k, p in pairs(panes) do p:SetShown(k == key) end
        end,
    })
    tabBar:SetPoint("TOPLEFT", 16, -78)
    tabBar:SetPoint("TOPRIGHT", -16, -78)
    frame.tabBar = tabBar
    tabBar:Select("overview")

    -- Footer controls
    local refreshBtn = Kit.CreateButton(frame.footer, {
        text = "Refresh", width = 98, height = 26, icon = "refresh-cw", variant = "primary",
        tooltip = "Re-reads memory, errors, hitches and CPU stats right now.",
        onClick = function() ns.MonitorOpen() end,
    })
    refreshBtn:SetPoint("LEFT", 14, 0)

    local resetBtn = Kit.CreateButton(frame.footer, {
        text = "Reset counts", width = 122, height = 26, icon = "trash-2", variant = "danger",
        tooltip = "Clears this session's error, taint, hitch and CPU counters.",
        onClick = function()
            cur = Fresh(); store.cur = cur; cpuPrev = {}
            ns.MonitorOpen()
        end,
    })
    resetBtn:SetPoint("LEFT", refreshBtn, "RIGHT", 8, 0)

    local copyBtn = Kit.CreateButton(frame.footer, {
        text = "Select all", width = 104, height = 26, icon = "copy",
        tooltip = "Switches to Copy Report and selects the whole report for Ctrl+C.",
        onClick = function()
            tabBar:Select("copy")
            if frame.edit then frame.edit:SetFocus(); frame.edit:HighlightText() end
        end,
    })
    copyBtn:SetPoint("LEFT", resetBtn, "RIGHT", 8, 0)

    local closeBtn = Kit.CreateButton(frame.footer, {
        text = "Close", width = 90, height = 26, icon = "x",
        onClick = function() frame:Hide() end,
    })
    closeBtn:SetPoint("RIGHT", -14, 0)

    frame:Hide()
end

function ns.MonitorOpen()
    if not frame then Build() end
    local Kit = ns.Kit
    local C = Kit.C
    local text, _, snap = Report()

    -- KPI values
    local errC = cur.errTotal > 0 and C.DANGER or C.SUCCESS
    frame.kpiErr.val:SetText(tostring(cur.errTotal))
    frame.kpiErr.val:SetTextColor(errC[1], errC[2], errC[3], 1)
    frame.kpiErr.sub:SetText(cur.errTotal == 0 and "clean" or "Lua errors")

    local taintC = cur.taintTotal > 0 and C.WARNING or C.SUCCESS
    frame.kpiTaint.val:SetText(tostring(cur.taintTotal))
    frame.kpiTaint.val:SetTextColor(taintC[1], taintC[2], taintC[3], 1)
    frame.kpiTaint.sub:SetText(cur.taintTotal == 0 and "clean" or "taint events")

    local fps = snap.avgFps
    local fpsC = (not fps and C.TEXT_MUTED) or (fps >= 60 and C.SUCCESS) or (fps >= 30 and C.WARNING) or C.DANGER
    frame.kpiFps.val:SetText(fps and tostring(fps) or "--")
    frame.kpiFps.val:SetTextColor(fpsC[1], fpsC[2], fpsC[3], 1)
    frame.kpiFps.sub:SetText(cur.frames > 0 and (Kit.FormatCompact(cur.frames) .. " frames") or "sampling...")

    local hitchC = cur.hitchN >= 5 and C.WARNING or (cur.hitchN > 0 and C.ACCENT_GOLD or C.SUCCESS)
    frame.kpiHitch.val:SetText(tostring(cur.hitchN))
    frame.kpiHitch.val:SetTextColor(hitchC[1], hitchC[2], hitchC[3], 1)
    frame.kpiHitch.sub:SetText(snap.worstMs > 0 and ("worst " .. snap.worstMs .. " ms") or "no hitches")

    frame.kpiRam.val:SetText(snap.topRamKb > 0 and KB(snap.topRamKb) or "-")
    frame.kpiRam.val:SetTextColor(C.INFO[1], C.INFO[2], C.INFO[3], 1)
    frame.kpiRam.sub:SetText(snap.topRamName or "-")

    frame.syncCpu()
    frame.panes.overview.Update(snap)
    frame.panes.addons.Update(snap)
    frame.panes.errors.Update(snap)

    if frame.plain then                              -- no scrolling box: only the top of the report fits
        local keep, n = {}, 0
        for line in text:gmatch("[^\n]+") do
            n = n + 1
            if n > 32 then break end
            keep[#keep + 1] = line
        end
        text = table.concat(keep, "\n")
    end
    if frame.box and frame.box.SetText then frame.box:SetText(text) else frame.edit:SetText(text) end
    frame:Show()
end

---------------------------------------------------------------------------
-- /kutz mon
---------------------------------------------------------------------------
ns.RegisterSlash("mon", function(arg)
    local cmd, rest = strsplit(" ", strtrim(arg or ""), 2)
    cmd = cmd or ""
    if cmd == "" or cmd == "open" or cmd == "report" then
        ns.MonitorOpen()
    elseif cmd == "print" then
        local _, cand = Report()
        if #cand == 0 then ns.Print("monitor: nothing to fix yet (no errors, nothing blocked, nothing heavy).") end
        for i = 1, math.min(#cand, 6) do ns.Print(string.format("monitor %d. [%s] %s", i, cand[i].tag, cand[i].text)) end
        ns.Print("monitor: /kutz mon for the full report")
    elseif cmd == "reset" then
        cur = Fresh(); store.cur = cur; cpuPrev = {}
        ns.Print("monitor: counts reset.")
    elseif cmd == "alert" then
        local on = rest ~= "off"
        if on then KutzUIDB.monAlert = nil else KutzUIDB.monAlert = false end
        ns.Print("monitor: a chat line for each new error is " .. (on and "ON" or "OFF") .. ".")
    elseif cmd == "cpu" then
        if rest == "on" then
            SetCVar("scriptProfile", "1")
            ns.Print("monitor: CPU profiling will be ON after /reload. It slows the game a little - switch it off with /kutz mon cpu off when you are done.")
        elseif rest == "off" then
            SetCVar("scriptProfile", "0")
            ns.Print("monitor: CPU profiling will be OFF after /reload.")
        else
            ns.Print("monitor: CPU profiling is " .. (ProfilingOn() and "ON" or "OFF") .. ".  /kutz mon cpu on | off  (then /reload)")
        end
    else
        ns.Kit.PrintHelp("/kutz mon", {
            { "/kutz mon", "open the Addon Monitor window" },
            { "/kutz mon print", "print the top findings in chat" },
            { "/kutz mon reset", "reset session counters" },
            { "/kutz mon alert on|off", "toggle chat alerts for new errors" },
            { "/kutz mon cpu on|off", "toggle CPU profiling (requires /reload)" },
        })
    end
end)

end)
