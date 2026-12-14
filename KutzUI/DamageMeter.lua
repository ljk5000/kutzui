---------------------------------------------------------------------------
-- KutzUI / DamageMeter        (module "damagemeter")
--
-- Blizzard's own damage meter (a window of damage / healing / ... per player) next to your combat
-- log, and a way to go between them. Nothing about the meter is re-drawn here:
--   * its text already uses your font (the game-wide font module restyles NumberFontNormal and
--     GameFontNormalMed1, the font objects it is built from);
--   * its size, bar height, transparency, text size, class colours and "when to show" are Blizzard's
--     own Edit Mode settings (Esc > Edit Mode > Damage Meter), and so is where it sits;
--   * what this adds is the on switch (the game option damageMeterEnabled), and the SWAP:
--
--        what to show:   both  |  combat log only  |  damage meter only
--
--     with a small "Meter" / "Log" button in the corner of the combat log window (while the mouse is
--     over it) and  /kutz meter [log|meter|both].
--
-- Hiding is alpha + mouse only, re-applied by a slow poller (no hooks). The combat log is only ever
-- hidden while the meter is really on and available, so you can't end up with neither.
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("damagemeter", function()

local CVAR = "damageMeterEnabled"

ns.DM_MODES = {
    { key = "both",  name = "Both: combat log and damage meter" },
    { key = "log",   name = "Combat log only" },
    { key = "meter", name = "Damage meter only" },
}

function ns.DMMode()
    return (KutzUIDB and KutzUIDB.dmMode) or "both"
end

local SyncHover

function ns.SetDMMode(mode)
    if KutzUIDB then KutzUIDB.dmMode = (mode ~= "both") and mode or nil end
    ns.Ticker.Wake("damagemeter")
end

function ns.DMEnabled()
    return GetCVarBool and GetCVarBool(CVAR) and true or false
end

-- Blizzard's meter is its own addon (Blizzard_DamageMeter). On some clients it is not loaded until
-- something asks for it, so when the meter is switched on and its frame doesn't exist, ask once.
-- ns.dmLoadResult keeps what the game answered, so the menu and /kutz debug can say why if it fails.
ns.dmLoadResult = nil

function ns.DMCodeLoaded()
    return type(_G.DamageMeter) == "table"
end

function ns.DMLoadCode()
    local api = _G.C_AddOns
    if not (api and api.LoadAddOn) then
        ns.dmLoadResult = { ok = false, reason = "this game version cannot load addons on request" }
        return false
    end
    local ok, loaded, reason = pcall(api.LoadAddOn, "Blizzard_DamageMeter")
    ns.dmLoadResult = { ok = ok and loaded and true or false, reason = (ok and reason) or (not ok and tostring(loaded)) or nil }
    return ns.dmLoadResult.ok
end

function ns.SetDMEnabled(on)
    SetCVar(CVAR, on and "1" or "0")
    if on and not ns.DMCodeLoaded() then ns.DMLoadCode() end
    ns.Ticker.Wake("damagemeter")
    if SyncHover then SyncHover() end
end

-- true, or false + the game's reason (for example "not available in this game mode")
function ns.DMAvailable()
    if not (_G.C_DamageMeter and _G.C_DamageMeter.IsDamageMeterAvailable) then return false, "this game version has no damage meter" end
    local ok, available, reason = pcall(_G.C_DamageMeter.IsDamageMeterAvailable)
    if not ok then return false, "could not ask the game" end
    return available and true or false, reason
end

function ns.DMButtonEnabled()
    local v = KutzUIDB and KutzUIDB.dmButton
    if v == nil then return true end
    return v
end

-- The combat log is hidden only while the meter can actually be seen.
function ns.CombatLogSwapped()
    return ns.DMMode() == "meter" and ns.DMEnabled() and (ns.DMAvailable())
end

local function MeterHidden()
    return ns.DMMode() == "log"
end

---------------------------------------------------------------------------
-- Applying it
---------------------------------------------------------------------------
local function ApplyMeter()
    local meter = _G.DamageMeter
    if type(meter) ~= "table" then return end
    local hide = MeterHidden()
    ns.SetFrameHidden(meter, hide)
    if meter.GetWindowDataList then
        local ok, list = pcall(meter.GetWindowDataList, meter)
        if ok and type(list) == "table" then
            for _, data in pairs(list) do
                if type(data) == "table" then ns.SetFrameHidden(data.sessionWindow, hide) end
            end
        end
    end
end

local hiddenLog = false                      -- have WE hidden the combat log?
local QB_NAMES = {
    "CombatLogQuickButtonFrameButton1",
    "CombatLogQuickButtonFrameButton2",
    "CombatLogQuickButtonFrameButton3",
    "CombatLogQuickButtonFrameButton4",
    "CombatLogQuickButtonFrameButton5",
    "CombatLogQuickButtonFrameButton6",
}
local qbCache = {}
local qbExtraCache

local function ApplyLog()
    local cl = _G.ChatFrame2
    if not cl then return end
    -- hidden while the meter OR KutzUI's own log (KutzLog.lua) is in its place
    local swapped = ns.CombatLogSwapped() or (ns.KutzLogActive and ns.KutzLogActive())
    if swapped then
        if cl:GetAlpha() ~= 0 then cl:SetAlpha(0) end
        if cl:IsMouseEnabled() then cl:EnableMouse(false) end
        hiddenLog = true
    elseif hiddenLog then                    -- give it back exactly as the combat log module styles it
        cl:SetAlpha((ns.CombatLogTextAlpha and ns.CombatLogTextAlpha()) or 1)
        cl:EnableMouse(true)
        hiddenLog = false
    end
    -- its filter buttons (children of a protected bar; out of combat only for the mouse)
    if not InCombatLockdown() then
        for i = 1, 6 do
            local b = qbCache[i] or _G[QB_NAMES[i]]
            if b then
                qbCache[i] = b
                ns.SetFrameHidden(b, swapped)
            end
        end
        qbExtraCache = qbExtraCache or _G.CombatLogQuickButtonFrame_CustomAdditionalFilterButton
        if qbExtraCache then ns.SetFrameHidden(qbExtraCache, swapped) end
    end
end

local loadTried = false

local function Tick()
    if not loadTried and ns.DMEnabled() and not ns.DMCodeLoaded() then
        loadTried = true                         -- the game option was already on: make sure its code is there
        ns.DMLoadCode()
    end
    ApplyMeter()
    ApplyLog()
    if SyncHover then SyncHover() end
end

---------------------------------------------------------------------------
-- The little switch button in the corner of the combat log window
---------------------------------------------------------------------------
local button
local function MakeButton()
    local Kit = ns.Kit
    local C = Kit.C
    button = CreateFrame("Button", "KutzMeterSwapButton", UIParent)
    button:SetSize(60, 20)
    button:SetFrameStrata("HIGH")
    local bg = Kit.Fill(button, "BACKGROUND", C.BG_WINDOW)
    bg:SetAllPoints()
    Kit.Border(button, C.BORDER_STRONG)
    local hl = Kit.Fill(button, "HIGHLIGHT", C.BG_ROW_HOVER)
    hl:SetAllPoints()
    button.icon = Kit.Icon(button, "chart-no-axes-combined", 12, C.ACCENT_GOLD)
    button.icon:SetPoint("LEFT", 5, 0)
    button.text = Kit.Text(button, Kit.MICRO, C.TEXT_PRIMARY, "LEFT")
    button.text:SetPoint("LEFT", button.icon, "RIGHT", 4, 0)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOPRIGHT")
        local toLog = ns.DMMode() == "meter"
        GameTooltip:SetText(toLog and "Switch to Combat Log" or "Switch to Damage Meter", C.ACCENT_GOLD[1], C.ACCENT_GOLD[2], C.ACCENT_GOLD[3])
        GameTooltip:AddLine("Click or type /kutz meter to toggle.", C.TEXT_SECONDARY[1], C.TEXT_SECONDARY[2], C.TEXT_SECONDARY[3])
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    button:SetScript("OnClick", function() ns.DMSwap() end)
    button:SetAlpha(0)
    button:EnableMouse(false)
    button.shown = false
    return button
end

-- one click: log <-> meter (from "both" it goes to the meter)
function ns.DMSwap(target)
    if not target then
        target = (ns.DMMode() == "meter") and "log" or "meter"
    end
    if target == "meter" and not (ns.DMEnabled() and ns.DMAvailable()) then
        ns.Print("The damage meter is not on. Turn it on in /kutz > Damage meter (or in Blizzard's options under Gameplay).")
        return
    end
    ns.SetDMMode(target)
    Tick()
end

ns.RegisterSlash("meter", function(arg)
    if arg == "log" or arg == "meter" or arg == "both" then
        if arg == "both" then ns.SetDMMode("both"); Tick() else ns.DMSwap(arg) end
    else
        ns.DMSwap()
    end
    ns.Print("showing: " .. ns.DMMode())
end)

local function HoverTick()
    local cl = _G.ChatFrame2
    local want = ns.DMButtonEnabled() and cl and cl:IsShown() and ns.DMEnabled() and (ns.DMAvailable())
    if not want then
        if button and button.shown then button.shown = false; button:SetAlpha(0); button:EnableMouse(false) end
        return
    end
    if not button then
        MakeButton()
        button:SetPoint("TOPRIGHT", cl, "TOPRIGHT", -2, -2)
    end
    local toLog = ns.DMMode() == "meter"
    local label = toLog and "Log" or "Meter"
    if button.lastLabel ~= label then
        button.lastLabel = label
        button.text:SetText(label)
        if button.icon then ns.Kit.SetIcon(button.icon, toLog and "scroll-text" or "chart-no-axes-combined") end
    end
    local over = cl:IsMouseOver() or button:IsMouseOver()
    if over ~= button.shown then
        button.shown = over
        button:SetAlpha(over and 0.9 or 0)
        button:EnableMouse(over)
    end
end

SyncHover = function()
    if ns.DMButtonEnabled() and ns.DMEnabled() then
        ns.Ticker.Add("damagemeter_hover", 0.1, HoverTick)
    else
        ns.Ticker.Remove("damagemeter_hover")
        if button and button.shown then button.shown = false; button:SetAlpha(0); button:EnableMouse(false) end
    end
end

ns.Ticker.Add("damagemeter", 0.5, Tick)
SyncHover()

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("CVAR_UPDATE")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(_, event, arg1)
    if event == "CVAR_UPDATE" and type(arg1) == "string" and arg1:lower() ~= CVAR:lower() then return end
    if event == "ADDON_LOADED" and arg1 ~= "Blizzard_DamageMeter" then return end
    Tick()
end)

ns.RegisterDebug(function()
    local meter = _G.DamageMeter
    local available, reason = ns.DMAvailable()
    local r = ns.dmLoadResult
    ns.Print(string.format("damage meter: frame=%s cvar=%s available=%s%s | showing=%s | combat log hidden by swap=%s | asked the game to load it: %s",
        tostring(type(meter) == "table"), tostring(ns.DMEnabled()), tostring(available),
        (type(reason) == "string" and reason ~= "") and (" (" .. reason .. ")") or "",
        ns.DMMode(), tostring(ns.CombatLogSwapped() and true or false),
        r and ((r.ok and "yes, loaded" or "no") .. (r.reason and (" (" .. tostring(r.reason) .. ")") or "")) or "not needed yet"))
end)

end)
