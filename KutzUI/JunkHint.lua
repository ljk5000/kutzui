---------------------------------------------------------------------------
-- KutzUI / JunkHint        (module "junkhint")
--
-- When every bag slot is taken, the 5 stacks that would fetch the least from a vendor get a red
-- border so you know what to delete first. Nothing is highlighted while there is a free slot.
-- Items with no vendor price (quest items and the like) are never picked.
--
-- Same approach as ItemLevel: our own frame on top of each item button, filled in by a slow check
-- (a few times a second) that only runs while a bag is open. Nothing of Blizzard's is hooked.
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("junkhint", function()

local DEFAULTS = {
    jhCount = 5,          -- how many stacks to mark
}

function ns.JHOption(name)
    local v = KutzUIDB and KutzUIDB[name]
    if v == nil then return DEFAULTS[name] end
    return v
end

local dirty = true
local wasOpen = false

function ns.SetJHOption(name, value)
    if KutzUIDB then KutzUIDB[name] = value end
    dirty = true
    ns.Ticker.Wake("junkhint")
end

function ns.ResetJHSettings()
    if not KutzUIDB then return end
    for name in pairs(DEFAULTS) do KutzUIDB[name] = nil end
    dirty = true
    ns.Ticker.Wake("junkhint")
end

local issecret = issecretvalue or function() return false end

local BAG_GLOBALS = {}
for i = 1, 13 do BAG_GLOBALS[i] = "ContainerFrame" .. i end

local priceCache = {}     -- link -> vendor unit price (cached when > 0)

local marks = setmetatable({}, { __mode = "k" })       -- item button -> { holder =, shown = }
ns.JHMarks = marks

local function Build(button)
    local holder = CreateFrame("Frame", nil, button)
    holder:SetAllPoints(button)
    holder:SetFrameLevel(button:GetFrameLevel() + 9)
    holder:EnableMouse(false)
    local function Edge(p1, p2, w, h)
        local t = holder:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(0.95, 0.25, 0.25, 0.95)
        t:SetPoint(p1, holder, p1, 0, 0)
        t:SetPoint(p2, holder, p2, 0, 0)
        if w then t:SetWidth(w) end
        if h then t:SetHeight(h) end
    end
    Edge("TOPLEFT", "TOPRIGHT", nil, 2)
    Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 2)
    Edge("TOPLEFT", "BOTTOMLEFT", 2, nil)
    Edge("TOPRIGHT", "BOTTOMRIGHT", 2, nil)

    -- Tiny bottom-right corner "$" tag so junk markers don't rely on red colour alone
    local tagBg = holder:CreateTexture(nil, "OVERLAY", nil, 1)
    tagBg:SetSize(12, 12)
    tagBg:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -1, 1)
    tagBg:SetColorTexture(0.045, 0.05, 0.07, 0.90)
    local tag = holder:CreateFontString(nil, "OVERLAY", nil, 2)
    ns.StyleText(tag, 9, "OUTLINE")
    tag:SetPoint("CENTER", tagBg, "CENTER", 0, 0)
    tag:SetTextColor(1.00, 0.82, 0.00, 1)
    tag:SetText("$")

    local entry = { holder = holder, shown = false }
    marks[button] = entry
    return entry
end

local function SetMark(button, on)
    local entry = marks[button]
    if not on then
        if entry and entry.shown then entry.holder:Hide(); entry.shown = false end
        return
    end
    entry = entry or Build(button)
    if not entry.shown then entry.holder:Show(); entry.shown = true end
end

-- true when no normal bag has a free slot (specialty bags like quiver/soul/herb/reagent have bagType ~= 0)
local function BagsFull()
    if not (_G.C_Container and C_Container.GetContainerNumFreeSlots) then return false end
    local last = (_G.NUM_BAG_SLOTS or 4) + (_G.NUM_REAGENTBAG_SLOTS or 1)
    for bag = 0, last do
        local free, bagType = C_Container.GetContainerNumFreeSlots(bag)
        if type(free) == "number" and not issecret(free) and free > 0 then
            if bagType == nil or (not issecret(bagType) and bagType == 0) then
                return false
            end
        end
    end
    return true
end

-- what the whole stack in bag/slot sells for, or nil when it can't be sold / isn't known yet
local function StackValue(bag, slot)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if type(info) ~= "table" then return nil end
    local link, count, noValue = info.hyperlink, info.stackCount, info.hasNoValue
    if issecret(link) or issecret(count) or issecret(noValue) then return nil end
    if type(link) ~= "string" or noValue then return nil end
    local price = priceCache[link]
    if price == nil then
        if _G.C_Item and C_Item.GetItemInfo then
            price = select(11, C_Item.GetItemInfo(link))
        elseif _G.GetItemInfo then
            price = select(11, GetItemInfo(link))
        end
        if type(price) == "number" and not issecret(price) and price > 0 then
            priceCache[link] = price
        else
            return nil
        end
    end
    return price * (type(count) == "number" and count or 1)
end

local picked = {}
local list = {}
local pool = {}
local function SortCheapest(a, b)
    if a.value ~= b.value then return a.value < b.value end
    return a.key < b.key
end

-- set of (bag * 100 + slot) keys of the cheapest stacks (empty while there is a free slot)
local function ComputeCheapest()
    wipe(picked)
    if not BagsFull() then return picked end
    local count = 0
    local last = (_G.NUM_BAG_SLOTS or 4) + (_G.NUM_REAGENTBAG_SLOTS or 1)
    for bag = 0, last do
        local n = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, n do
            local value = StackValue(bag, slot)
            if value then
                count = count + 1
                local entry = pool[count]
                if not entry then entry = {}; pool[count] = entry end
                entry.key = bag * 100 + slot
                entry.value = value
                list[count] = entry
            end
        end
    end
    for i = count + 1, #list do list[i] = nil end
    table.sort(list, SortCheapest)
    local limit = math.min(ns.JHOption("jhCount"), count)
    for i = 1, limit do picked[list[i].key] = true end
    return picked
end

local bagButtons = {}                                  -- buttons we have marked (to clear them later)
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

local function ApplyContainer(frame)
    if frame and frame:IsShown() and frame.EnumerateValidItems then
        for _, button in frame:EnumerateValidItems() do
            local bag = button.GetBagID and button:GetBagID()
            local on = (bag ~= nil and picked[bag * 100 + button:GetID()]) and true or false
            if on then seen[button] = true; bagButtons[button] = true end
            SetMark(button, on)
        end
    end
end

local function RunScan(anyOpen)
    dirty = false
    if anyOpen then
        ComputeCheapest()
    else
        wipe(picked)
    end
    wipe(seen)
    if anyOpen then
        ApplyContainer(_G.ContainerFrameCombinedBags)
        for i = 1, 13 do
            ApplyContainer(_G[BAG_GLOBALS[i]])
        end
    end
    for button in pairs(bagButtons) do
        if not seen[button] then
            SetMark(button, false)
            bagButtons[button] = nil
        end
    end
end

local function Watch()
    local anyOpen = AnyBagOpen()
    if anyOpen ~= wasOpen then
        wasOpen = anyOpen
        dirty = true
    end
    if dirty and (anyOpen or next(bagButtons) ~= nil) then
        RunScan(anyOpen)
    end
end

local function ForceTick()
    local anyOpen = AnyBagOpen()
    wasOpen = anyOpen
    RunScan(anyOpen)
end
ns.JHTick = ForceTick

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("BAG_UPDATE_DELAYED")
ev:RegisterEvent("ITEM_DATA_LOAD_RESULT")
ev:SetScript("OnEvent", function()
    dirty = true
    if AnyBagOpen() then
        wasOpen = true
        RunScan(true)
    end
end)

ns.Ticker.Add("junkhint", 0.5, Watch)

ns.RegisterDebug(function()
    local n = 0
    for _, e in pairs(marks) do if e.shown then n = n + 1 end end
    ns.Print(string.format("junk hint: bags full=%s, marking %d (limit %s)", tostring(BagsFull()), n, tostring(ns.JHOption("jhCount"))))
end)

end)
