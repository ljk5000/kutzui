---------------------------------------------------------------------------
-- KutzUI / settings pages
-- Package overview, Profiles, and the UI features (Modules) page.
--
-- Part of KutzUI_Options. These files load only when you open /kutz, and only
-- after Menu.lua, which publishes the widget toolkit on KutzUI._opt.
-- Nothing in here runs until that window is opened.
---------------------------------------------------------------------------
local ns = _G.KutzUI
local M = ns._opt
if not M then error("KutzUI settings pages loaded before Menu.lua") end
local Kit, C = M.Kit, M.C

local function BuildModulesPage()
    local p = M.NewPage("UI features", "Switch whole parts of Kutz UI on or off. A part that is off creates nothing and leaves Blizzard's own look untouched.")
    M.pages.modules = p

    p:Columns(2)
    p:Col(1)
    p:Section("Interface features")
    for _, m in ipairs(ns.MODULES) do
        local key = m.key
        p:Check(m.name,
            function() return ns.Enabled(key) end,
            function(v) ns.SetModuleEnabled(key, v) end,
            m.desc)
    end

    p:Col(2)
    p:Section("Apply changes")
    local note = M.Text(p.frame, Kit.BODY, "LEFT", M.MUTED)
    note:SetPoint("TOPLEFT", p:X(), p:Y())
    note:SetWidth(p:W())
    note:SetWordWrap(true)
    p:Advance(34)
    local reloadBtns = p:Buttons({ { text = "Reload UI", w = 136, click = function() ReloadUI() end,
        tip = "Reloads the interface so the switches above take effect (same as typing /reload)." } })
    local reloadBtn = reloadBtns[1]
    p.refreshers[#p.refreshers + 1] = function()
        local changed = false
        for _, m in ipairs(ns.MODULES) do
            if ns.startedOn and ns.startedOn[m.key] ~= ns.Enabled(m.key) then changed = true end
        end
        note:SetText(changed and "Changes are saved. Press Reload UI to apply them." or "Nothing changed since the game started.")
        local tc = changed and C.WARNING or M.MUTED
        note:SetTextColor(tc[1], tc[2], tc[3], 1)
        if reloadBtn then
            reloadBtn:SetVariant(changed and "primary" or "default")
        end
    end
    p:Note("Addon Monitor also requires KutzUI_Monitor enabled in AddOns. Inventory is a separate addon, not a UI feature switch.", 3)
    if not ns.moduleMemory.monitor then
        p:Note("Addon Monitor is not running. Enable KutzUI_Monitor in AddOns and its feature switch, then reload.", 3)
    end

    p:Section("Memory")
    local mem = M.Text(p.frame, Kit.SMALL, "LEFT", M.GREY)
    mem:SetPoint("TOPLEFT", p:X(), p:Y())
    mem:SetWidth(p:W())
    mem:SetWordWrap(true)
    p:Advance(96)
    local lastMemUpdate
    p.refreshers[#p.refreshers + 1] = function()
        local now = GetTime()
        if not lastMemUpdate or (now - lastMemUpdate) >= 5 then
            lastMemUpdate = now
            UpdateAddOnMemoryUsage()
        end
        local lines = { string.format("Kutz UI right now: %.0f KB, plus %.0f KB for this settings window (it only loads while you use it).",
            GetAddOnMemoryUsage(M.ADDON_NAME), GetAddOnMemoryUsage("KutzUI_Options")) }
        local parts = {}
        for label, kb in pairs(ns.moduleMemory or {}) do parts[#parts + 1] = string.format("%s %.0f KB", label, kb) end
        table.sort(parts)
        if #parts > 0 then lines[#lines + 1] = "Set up at start (approximate): " .. table.concat(parts, ", ") .. "." end
        lines[#lines + 1] = "Type /kutz mem for the number after cleaning up garbage."
        mem:SetText(table.concat(lines, "\n"))
    end
end

local function BuildProfilesPage()
    local p = M.NewPage("Profiles", "Save your settings under a name, switch between setups, give a character its own, and copy your settings as text to back them up or share them.")
    M.pages.profiles = p

    local status, reloadBtn
    local loadedNeedsReload = false
    local function Say(msg, bad)
        status:SetText(msg)
        local tc = bad and C.DANGER or M.GOLD
        status:SetTextColor(tc[1], tc[2], tc[3], 1)
    end

    p:Columns(2)
    p:Col(1)
    p:Section("Your profiles")
    local w = p:W()
    local info = M.Text(p.frame, Kit.SMALL, "LEFT", M.GREY)
    info:SetPoint("TOPLEFT", p:X(), p:Y())
    info:SetWidth(w)
    info:SetWordWrap(true)
    p:Advance(46)
    p.refreshers[#p.refreshers + 1] = function()
        info:SetText("Active profile: " .. (ns.ProfileActive() or "none yet") .. "   -   this character uses: "
            .. (ns.ProfileAssigned() or "whatever is active") .. ".\nEach character gets its own profile when it first logs in; the active profile follows your changes automatically.")
    end

    local nameBox, nameHolder = M.MakeEditBox(p.frame, w - 98, { placeholder = "Profile name" })
    nameHolder:SetPoint("TOPLEFT", p:X(), p:Y())
    local saveBtn = M.Btn(p.frame, "Save as", 90, 24, function()
        local ok, res = ns.ProfileSave(nameBox:GetText())
        if ok then
            nameBox:SetText("")
            Say("Saved as '" .. res .. "' and made active.")
            p:Refresh()
        else
            Say(res, true)
        end
    end, { variant = "primary", tip = "Copies your current settings into a profile with the name typed on the left (a new one, or overwrites that name)." })
    saveBtn:SetPoint("TOPLEFT", p:X() + w - 90, p:Y())
    p:Advance(30)

    status = M.Text(p.frame, Kit.SMALL, "LEFT", M.GOLD)
    status:SetPoint("TOPLEFT", p:X(), p:Y())
    status:SetWidth(w)
    status:SetWordWrap(true)
    p:Advance(28)

    local VISIBLE = 8
    local rows, first = {}, 0                     -- first: how many profiles are scrolled past
    local confirmDelete, confirmToken = nil, 0    -- keyed by profile name, never by recycled row slot
    local listBox = CreateFrame("Frame", nil, p.frame)
    listBox:SetSize(w, VISIBLE * 28)
    listBox:SetPoint("TOPLEFT", p:X(), p:Y())

    local rowW = w - 12
    for i = 1, VISIBLE do
        local row = CreateFrame("Frame", nil, listBox)
        row.name = false                          -- the profile this row shows (none yet)
        row:SetSize(rowW, 26)
        row:SetPoint("TOPLEFT", listBox, "TOPLEFT", 0, -(i - 1) * 28)
        local bg = Kit.Fill(row, "BACKGROUND", i % 2 == 0 and C.BG_SURFACE_2 or C.BG_INPUT)
        bg:SetAllPoints()
        Kit.Border(row, C.BORDER_SUBTLE)
        row.text = M.Text(row, Kit.SMALL, "LEFT", M.WHITE)
        row.text:SetPoint("LEFT", 7, 0)
        row.text:SetWidth(rowW - 144)
        row.text:SetWordWrap(false)
        row.load = M.Btn(row, "Load", 42, 20, function()
            if not row.name then return end
            ns.ProfileLoad(row.name)
            loadedNeedsReload = true
            Say("Loaded '" .. row.name .. "'. Press Reload UI (right) to apply it.")
            p:Refresh()
        end, { tip = "Replaces your settings with this profile. Reload the UI afterwards." })
        row.load:SetPoint("RIGHT", row, "RIGHT", -92, 0)
        row.char = M.Btn(row, "Char", 42, 20, function()
            if not row.name then return end
            if ns.ProfileAssigned() == row.name then
                ns.ProfileAssign(false)                 -- false: don't make a new one for it either
                Say("This character now uses whichever profile is active.")
            else
                ns.ProfileAssign(row.name)
                Say("'" .. row.name .. "' will be loaded whenever this character logs in.")
            end
            p:Refresh()
        end, { tip = "Use this profile on this character: it is loaded when the character logs in. Click again to stop; the character then uses whichever profile is active." })
        row.char:SetPoint("RIGHT", row, "RIGHT", -48, 0)
        row.del = M.Btn(row, "Del", 42, 20, function()
            if not row.name then return end
            if confirmDelete == row.name then
                confirmDelete = nil
                ns.ProfileDelete(row.name)
                Say("Deleted.")
                p:Refresh()
            else
                confirmDelete = row.name
                confirmToken = confirmToken + 1
                local tok = confirmToken
                p:Refresh()
                C_Timer.After(3, function()
                    if confirmToken == tok then
                        confirmDelete = nil
                        p:Refresh()
                    end
                end)
            end
        end, { variant = "danger", tip = "Deletes this profile (click twice to confirm)." })
        row.del:SetPoint("RIGHT", row, "RIGHT", -3, 0)
        rows[i] = row
    end
    p:Advance(VISIBLE * 28 + 2)
    local more = M.Text(p.frame, Kit.MICRO, "LEFT", M.MUTED)
    more:SetPoint("TOPLEFT", p:X(), p:Y())
    more:SetWidth(w)
    p:Advance(16)

    local listBar = Kit.CreateScrollbar(listBox, nil, {
        width = 8, wheelTarget = listBox, readout = more,
        total = function() return #ns.ProfileNames() end,
        visible = function() return VISIBLE end,
        getOffset = function() return first end,
        setOffset = function(v) first = v; p:Refresh() end,
    })
    listBar:SetPoint("TOPRIGHT", 0, 0)
    listBar:SetPoint("BOTTOMRIGHT", 0, 0)

    p.refreshers[#p.refreshers + 1] = function()
        local names = ns.ProfileNames()
        first = math.max(0, math.min(first, #names - VISIBLE))
        listBar:SetShown(#names > VISIBLE)
        listBar:Update()
        if #names <= VISIBLE then more:SetText("") end
        for i, row in ipairs(rows) do
            local name = names[first + i]
            row.name = name or false
            row:SetShown(name ~= nil)
            if name then
                local tags = {}
                if name == ns.ProfileActive() then tags[#tags + 1] = "active" end
                if name == ns.ProfileAssigned() then tags[#tags + 1] = "char" end
                row.text:SetText(name .. (#tags > 0 and (" (" .. table.concat(tags, ", ") .. ")") or ""))
                local tc = (name == ns.ProfileActive()) and M.GOLD or M.WHITE
                row.text:SetTextColor(tc[1], tc[2], tc[3], 1)
                row.del:SetLabel(confirmDelete == name and "Sure?" or "Del")
            else
                row.del:SetLabel("Del")
            end
        end
        if reloadBtn then reloadBtn:SetVariant(loadedNeedsReload and "primary" or "default") end
    end

    p:Col(2)
    p:Section("Copy your settings as text")
    local w2 = p:W()
    p:Note("Creates one line of text for your current settings. Click in the box, press Ctrl+A then Ctrl+C, and keep it somewhere safe.", 3)
    local exportBox, exportHolder = M.MakeEditBox(p.frame, w2, { placeholder = "Click Create export text below" })
    exportHolder:SetPoint("TOPLEFT", p:X(), p:Y())
    p:Advance(30)
    p:Buttons({ { text = "Create export text", w = 176, click = function()
        local ok, text = pcall(ns.ProfileExport)
        if ok then
            exportBox:SetText(text)
            exportBox:HighlightText()
            exportBox:SetFocus()
            Say("Ready. Press Ctrl+C to copy it.")
        else
            Say("Could not create the text: " .. tostring(text), true)
        end
    end, tip = "Fills the box above with your current settings." } })

    p:Section("Bring settings in")
    p:Note("Paste an export here (Ctrl+V). It becomes a new profile; your current settings are not touched until you load it.", 3)
    local importBox, importHolder = M.MakeEditBox(p.frame, w2, { placeholder = "Paste KUTZ1:... text here" })
    importHolder:SetPoint("TOPLEFT", p:X(), p:Y())
    p:Advance(30)
    local importName, importNameHolder = M.MakeEditBox(p.frame, w2 - 150, { placeholder = "Name" })
    importNameHolder:SetPoint("TOPLEFT", p:X(), p:Y())
    importName:SetText("Imported")
    local importBtn = M.Btn(p.frame, "Import as profile", 144, 24, function()
        local settings, err = ns.ProfileParse(importBox:GetText())
        if not settings then Say(err, true); return end
        local ok, res = ns.ProfileCreate(importName:GetText(), settings)
        if ok then
            importBox:SetText("")
            Say("Imported as '" .. res .. "'. Load it from the list on the left.")
            p:Refresh()
        else
            Say(res, true)
        end
    end, { tip = "Reads the pasted text and saves it as a new profile with the name on the left." })
    importBtn:SetPoint("TOPLEFT", p:X() + w2 - 144, p:Y())
    p:Advance(34)

    p:Section("Apply")
    p:Note("Loading a profile changes your saved settings; many things only take effect after a reload.", 2)
    local rbtns = p:Buttons({ { text = "Reload UI", w = 136, click = function() ReloadUI() end,
        tip = "Reloads the interface (same as typing /reload)." } })
    reloadBtn = rbtns[1]
end

local function BuildPackagePage()
    local p = M.NewPage("KutzUI overview", "Lightweight, modular UI suite built for clarity. Pick a section from the left or jump straight to popular controls below.")
    M.pages.package = p

    p:Columns(2)
    p:Col(1)
    p:Section("Status")
    local w = p:W()
    local modSummary = M.Text(p.frame, Kit.BODY, "LEFT", M.WHITE)
    modSummary:SetPoint("TOPLEFT", p:X(), p:Y())
    modSummary:SetWidth(w)
    local profSummary = M.Text(p.frame, Kit.SMALL, "LEFT", M.GREY)
    profSummary:SetPoint("TOPLEFT", p:X(), p:Y() - 20)
    profSummary:SetWidth(w)
    local monRow = CreateFrame("Frame", nil, p.frame)
    monRow:SetSize(w, 20)
    monRow:SetPoint("TOPLEFT", p:X(), p:Y() - 40)
    local monLabel = M.Text(monRow, Kit.SMALL, "LEFT", M.GREY)
    monLabel:SetPoint("LEFT", 0, 0)
    monLabel:SetText("Addon Monitor:")
    local monBadge = Kit.CreateBadge(monRow, "OFF", M.MUTED)
    monBadge:SetPoint("LEFT", monLabel, "RIGHT", 8, 0)
    p:Advance(68)

    local monBtn
    p.refreshers[#p.refreshers + 1] = function()
        local active, total = 0, #(ns.MODULES or {})
        for i = 1, total do
            if ns.Enabled(ns.MODULES[i].key) then active = active + 1 end
        end
        local fontName = ns.CurrentFontKey and ns.CurrentFontKey() or "default"
        for _, f in ipairs(ns.FONTS or {}) do
            if f.key == fontName then fontName = f.name; break end
        end
        modSummary:SetText(string.format("%d of %d interface features active", active, total))
        profSummary:SetText("Profile: " .. (ns.ProfileActive() or "Default") .. "   |   Font: " .. fontName)
        local monOn = type(ns.MonitorOpen) == "function"
        monBadge:SetBadge(monOn and "RUNNING" or "OFF", monOn and C.SUCCESS or M.MUTED)
        if monBtn then
            monBtn:SetKitEnabled(monOn, "Enable KutzUI_Monitor in the AddOns menu and reload to use Addon Monitor.")
        end
    end

    p:Section("Quick start")
    p:Buttons({
        { text = "Unit frames", w = 128, icon = "user-round", click = function() M.ShowTab("frames") end,
          tip = "Position, scale, health/power bars and portraits." },
        { text = "Cast bars", w = 128, icon = "wand-sparkles", click = function() M.ShowTab("cast") end,
          tip = "Cast bar size, shape, textures, safe zone and interrupt shield." },
    })
    p:Buttons({
        { text = "Chat & log", w = 128, icon = "messages-square", click = function() M.ShowTab("chat") end,
          tip = "Short channel tags, timestamps, opacity and copy chat." },
        { text = "Action bars", w = 128, icon = "grid-2x2", click = function() M.ShowTab("actionbars") end,
          tip = "Bar scaling, XP bar placement, page lock and short keybinds." },
    })
    p:Buttons({
        { text = "Tooltips", w = 128, icon = "mouse-pointer-2", click = function() M.ShowTab("tooltipplace") end,
          tip = "Per-context tooltip anchors, cursor follow and gear comparison banners." },
        { text = "Minimap", w = 128, icon = "compass", click = function() M.ShowTab("minimap") end,
          tip = "Button cleanup, clock placement and world map coordinates." },
    })
    local utilBtns = p:Buttons({
        { text = "UI features", w = 128, icon = "sliders-horizontal", variant = "primary", click = function() M.ShowTab("modules") end,
          tip = "Turn individual KutzUI modules on or off." },
        { text = "Addon Monitor", w = 128, icon = "gauge", click = function() if ns.MonitorOpen then ns.MonitorOpen() end end,
          tip = "Open /kutz mon to inspect errors, taint, frame hitches and memory." },
    })
    monBtn = utilBtns[2]

    p:Col(2)
    p:Section("Included addons")
    p:Note("KutzUI  -  Core modules and profiles. Open settings anytime with /kutz (or /kutz help for all commands).", 3)
    p:Note("KutzUI - Settings  -  Loads on demand only when you open /kutz.", 2)
    p:Note("KutzUI - Addon Monitor  -  Optional error, taint, hitch and memory diagnostics (/kutz mon).", 2)
    p:Note("KutzUI - Inventory  -  Independent bag/bank recorder (/kinv) that works even with KutzUI disabled.", 2)
    p:Buttons({ { text = "Manage profiles", w = 152, icon = "save", click = function() M.ShowTab("profiles") end,
        tip = "Save, switch, export and import character profiles." } })

    p:Section("Desktop companion & updates")
    p:Note("KutzUI Companion watches SavedVariables and uploads snapshots after /reload or logout. Never paste API keys into addon settings.", 4)
    p:Note("When updating, replace only the AddOns folders and leave WTF untouched so KutzUIDB and KutzInventoryDB stay intact.", 3)
end

M.builders.modules = BuildModulesPage
M.builders.profiles = BuildProfilesPage
M.builders.package = BuildPackagePage
