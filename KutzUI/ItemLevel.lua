---------------------------------------------------------------------------
-- KutzUI / ItemLevel        (module "itemlevel")
--
-- The item level written on the item itself:
--   * on every slot of the character sheet (head, neck, ... weapons)
--   * on weapons and armour in your bags
-- in a small number at the top of the icon, coloured by the item's quality (or plain white).
-- Each part has its own switch (menu: Tooltip and bags page).
--
-- Nothing of Blizzard's is hooked or changed: the numbers are our own text, in a small
-- frame we put on top of each item button, filled in by a slow check (a few times a second)
-- that only runs while the character sheet or a bag is open.
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("itemlevel", function()

local DEFAULTS = {
    ilChar  = true,       -- on the character sheet
    ilBags  = true,       -- on weapons and armour in the bags
    ilColor = true,       -- coloured by quality (off: white)
}

function ns.ILOption(name)
    local v = KutzUIDB and KutzUIDB[name]
    if v == nil then return DEFAULTS[name] end
    return v
end

local dirtyChar, dirtyBags = true, true
local wasCharOpen, wasBagOpen = false, false

function ns.SetILOption(name, value)
    if KutzUIDB then KutzUIDB[name] = value end
    dirtyChar, dirtyBags = true, true
    ns.Ticker.Wake("itemlevel")
end

function ns.ResetILSettings()
    if not KutzUIDB then return end
    for name in pairs(DEFAULTS) do KutzUIDB[name] = nil end
    dirtyChar, dirtyBags = true, true
    ns.Ticker.Wake("itemlevel")
end

local issecret = issecretvalue or function() return false end

local SLOT_NAMES = { "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet",
                     "Finger0", "Finger1", "Trinket0", "Trinket1", "MainHand", "SecondaryHand" }
local SLOT_GLOBALS = {}
local slotCache = {}
for i = 1, #SLOT_NAMES do SLOT_GLOBALS[i] = "Character" .. SLOT_NAMES[i] .. "Slot" end

local BAG_GLOBALS = {}
for i = 1, 13 do BAG_GLOBALS[i] = "ContainerFrame" .. i end

local labels = setmetatable({}, { __mode = "k" })      -- item button -> { holder =, text =, link =, shown = }

ns.ILLabels = labels                                -- for the offline tests

local function Build(button)
    local holder = CreateFrame("Frame", nil, button)
    holder:SetAllPoints(button)
    holder:SetFrameLevel(button:GetFrameLevel() + 8)
    holder:EnableMouse(false)
    local text = holder:CreateFontString(nil, "OVERLAY")
    text:SetPoint("TOP", holder, "TOP", 0, -2)
    ns.StyleText(text, 12)
    local entry = { holder = holder, text = text }
    labels[button] = entry
    return entry
end

-- the number and its colour for an item link, or nil
local function LevelOf(link)
    if type(link) ~= "string" or issecret(link) or not (_G.C_Item and C_Item.GetDetailedItemLevelInfo) then return nil end
    local level = C_Item.GetDetailedItemLevelInfo(link)
    if type(level) ~= "number" or issecret(level) or level < 2 then return nil end
    local r, g, b = 1, 1, 1
    if ns.ILOption("ilColor") and C_Item.GetItemQualityByID and _G.GetItemQualityColor then
        local quality = C_Item.GetItemQualityByID(link)
        if type(quality) == "number" and not issecret(quality) then
            r, g, b = GetItemQualityColor(quality)
        end
    end
    return level, r or 1, g or 1, b or 1
end

-- put the number for `link` on `button` (link nil: clear it)
local function Show(button, link)
    local entry = labels[button]
    if not link then
        if entry and entry.shown then entry.holder:Hide(); entry.shown = false end
        return
    end
    entry = entry or Build(button)
    local color = ns.ILOption("ilColor")
    if entry.link ~= link or entry.color ~= color then
        entry.link, entry.color = link, color
        local level, r, g, b = LevelOf(link)
        if level then
            entry.text:SetText(level)
            entry.text:SetTextColor(r, g, b)
            entry.has = true
        else
            entry.has = false
        end
    end
    if entry.has then
        if not entry.shown then entry.holder:Show(); entry.shown = true end
    elseif entry.shown then
        entry.holder:Hide(); entry.shown = false
    end
end

---------------------------------------------------------------------------
-- Character sheet
---------------------------------------------------------------------------
local function IsCharOpen()
    local sheet = _G.CharacterFrame
    return (sheet and sheet:IsShown()) and true or false
end

local function DoCharacter(on, charOpen)
    local active = on and charOpen
    for i = 1, #SLOT_GLOBALS do
        local button = slotCache[i]
        if not button then
            button = _G[SLOT_GLOBALS[i]]
            if button then slotCache[i] = button end
        end
        if button then
            if active and button:IsVisible() then
                Show(button, GetInventoryItemLink("player", button:GetID()))
            else
                Show(button, nil)
            end
        end
    end
end

---------------------------------------------------------------------------
-- Bags
---------------------------------------------------------------------------
local bagButtons = {}                                  -- buttons we have written on (to clear them later)
local seen = {}

local function AnyBagOpen()
    local cb = _G.ContainerFrameCombinedBags
    if cb and cb:IsShown() then return true end
    for i = 1, 13 do
        local f = _G[BAG_GLOBALS[i]]
        if f and f:IsShown() then return true end
    end
    return false
end

local function GearLink(button)
    if not (_G.C_Container and C_Container.GetContainerItemInfo and button.GetBagID) then return nil end
    local info = C_Container.GetContainerItemInfo(button:GetBagID(), button:GetID())
    local link = info and info.hyperlink
    if type(link) ~= "string" or issecret(link) then return nil end
    if _G.C_Item and C_Item.GetItemInfoInstant then
        local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(link)
        if classID ~= 2 and classID ~= 4 then return nil end          -- weapons and armour only
    end
    return link
end

local function ScanContainer(frame)
    if frame and frame:IsShown() and frame.EnumerateValidItems then
        for _, button in frame:EnumerateValidItems() do
            seen[button] = true
            bagButtons[button] = true
            Show(button, GearLink(button))
        end
    end
end

local function DoBags(on)
    wipe(seen)
    if on then
        ScanContainer(_G.ContainerFrameCombinedBags)
        for i = 1, 13 do
            ScanContainer(_G[BAG_GLOBALS[i]])
        end
    end
    for button in pairs(bagButtons) do
        if not seen[button] then
            Show(button, nil)
            bagButtons[button] = nil
        end
    end
end

local function Watch()
    local charOpen = IsCharOpen()
    if charOpen ~= wasCharOpen then
        wasCharOpen = charOpen
        dirtyChar = true
    end
    if dirtyChar and (charOpen or next(labels) ~= nil) then
        dirtyChar = false
        DoCharacter(ns.ILOption("ilChar"), charOpen)
    end

    local bagOpen = AnyBagOpen()
    if bagOpen ~= wasBagOpen then
        wasBagOpen = bagOpen
        dirtyBags = true
    end
    if dirtyBags and (bagOpen or next(bagButtons) ~= nil) then
        dirtyBags = false
        DoBags(ns.ILOption("ilBags"))
    end
end

local function ForceTick()
    dirtyChar, dirtyBags = true, true
    local charOpen = IsCharOpen()
    wasCharOpen = charOpen
    DoCharacter(ns.ILOption("ilChar"), charOpen)
    dirtyChar = false
    wasBagOpen = AnyBagOpen()
    DoBags(ns.ILOption("ilBags"))
    dirtyBags = false
end
ns.ILTick = ForceTick

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("BAG_UPDATE_DELAYED")
ev:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ev:RegisterEvent("ITEM_DATA_LOAD_RESULT")
ev:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
ev:SetScript("OnEvent", function(_, event)
    if event == "BAG_UPDATE_DELAYED" then
        dirtyBags = true
    elseif event == "PLAYER_EQUIPMENT_CHANGED" or event == "UNIT_INVENTORY_CHANGED" then
        dirtyChar = true
    else
        dirtyChar, dirtyBags = true, true
    end
    if (dirtyBags and AnyBagOpen()) or (dirtyChar and IsCharOpen()) then
        Watch()
    end
end)

ns.Ticker.Add("itemlevel", 0.5, Watch)

ns.RegisterDebug(function()
    local n = 0
    for _ in pairs(labels) do n = n + 1 end
    ns.Print(string.format("item level: character=%s bags=%s colour=%s | %d item buttons have a number frame", tostring(ns.ILOption("ilChar")),
        tostring(ns.ILOption("ilBags")), tostring(ns.ILOption("ilColor")), n))
end)

end)
