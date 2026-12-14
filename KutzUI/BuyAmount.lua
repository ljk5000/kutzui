---------------------------------------------------------------------------
-- KutzUI / BuyAmount          (part of module "convenience")
--
-- Shift-click an item at a vendor and Blizzard opens a small "how many?" popup with arrows; you can
-- only type into it blind, and it stops at one stack. This puts a real box in its place:
--
--   [ Buy how many?                      ]
--   [ Coarse Thread                      ]
--   [ [ 100      ]   max 2000            ]
--   [ Total: 1g 0s 0c                    ]
--   [      ( Buy )   ( Cancel )          ]
--
-- Type any number (more than a stack is fine), Enter buys, Escape closes. The amount is rounded down
-- to what the vendor sells per purchase (items sold in bundles of 5 buy 5 at a time), to what you can
-- afford, and to what the vendor has left. It is bought one stack at a time with the same game call
-- Blizzard's popup makes (BuyMerchantItem), a quarter second apart, and stops if the vendor window
-- closes or the game reports an error (bags full, ...).
--
-- Items that cost something other than gold (badges, tokens, other items) are left to Blizzard's own
-- popup, which asks you to confirm those. Nothing of Blizzard's is hooked: a light watcher sees the
-- popup open for a vendor item, closes it, and opens ours in the same spot.
-- Switch: "Type the amount when buying" on the Convenience page (cvBuyBox, on by default).
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("convenience", function()

local BUY_GAP = 0.25          -- seconds between purchases
local MAX_TYPED = 99999

local function On() return ns.CVOption("cvBuyBox") and true or false end

local Kit = ns.Kit
local C = Kit.C

local function Coins(copper)
    if GetCoinTextureString then
        local ok, s = pcall(GetCoinTextureString, copper)
        if ok and s then return s end
    end
    return Kit.FormatMoney(copper)
end

local function ItemInfo(index)
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local ok, info = pcall(C_MerchantFrame.GetItemInfo, index)
        if ok and type(info) == "table" then return info end
    end
    if GetMerchantItemInfo then
        local name, _, price, stackCount, numAvailable, _, _, extendedCost = GetMerchantItemInfo(index)
        if name then
            return { name = name, price = price, stackCount = stackCount, numAvailable = numAvailable, hasExtendedCost = extendedCost }
        end
    end
end

---------------------------------------------------------------------------
-- What can be bought: per purchase (bundle), most at once, most in total
---------------------------------------------------------------------------
local function Limits(index)
    local info = ItemInfo(index)
    if not info then return nil end
    local bundle = math.max(1, info.stackCount or 1)
    local perItem = (info.price or 0) / bundle
    local most = MAX_TYPED
    if perItem > 0 then most = math.floor(GetMoney() / perItem) end
    if info.numAvailable and info.numAvailable >= 0 then most = math.min(most, info.numAvailable * bundle) end
    most = most - most % bundle
    local chunk = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(index)) or bundle
    chunk = math.max(bundle, chunk - chunk % bundle)
    return { name = info.name, bundle = bundle, perItem = perItem, most = most, chunk = chunk, extended = info.hasExtendedCost }
end

---------------------------------------------------------------------------
-- Buying, one stack at a time
---------------------------------------------------------------------------
local queue = { index = nil, left = 0, chunk = 1, bought = 0, name = nil }
local buyer = CreateFrame("Frame")
buyer:Hide()

local function StopBuying(why)
    if queue.index and queue.bought > 0 then
        ns.Print(string.format("bought %d x %s%s", queue.bought, queue.name or "item", why and (" (" .. why .. ")") or ""))
    elseif why then
        ns.Print("buying stopped: " .. why)
    end
    queue.index, queue.left, queue.bought = nil, 0, 0
    buyer:Hide()
end

local wait = 0
buyer:SetScript("OnUpdate", function(_, elapsed)
    wait = wait - elapsed
    if wait > 0 then return end
    wait = BUY_GAP
    if not (queue.index and MerchantFrame and MerchantFrame:IsShown()) then StopBuying(queue.left > 0 and "vendor closed" or nil); return end
    if queue.left <= 0 then StopBuying(); return end
    local n = math.min(queue.chunk, queue.left)
    local ok = pcall(BuyMerchantItem, queue.index, n)
    if not ok then StopBuying("the game refused"); return end
    queue.left, queue.bought = queue.left - n, queue.bought + n
end)

buyer:RegisterEvent("UI_ERROR_MESSAGE")
buyer:RegisterEvent("MERCHANT_CLOSED")
buyer:SetScript("OnEvent", function(_, event, _, msg)
    if not queue.index then return end
    if event == "MERCHANT_CLOSED" then StopBuying(queue.left > 0 and "vendor closed" or nil)
    else StopBuying(type(msg) == "string" and msg or "error") end
end)

local function Buy(index, amount)
    local lim = Limits(index)
    if not lim then return end
    amount = math.min(amount, lim.most)
    amount = amount - amount % lim.bundle
    if amount <= 0 then ns.Print("nothing bought: you can't afford any, or the vendor has none left."); return end
    queue.index, queue.left, queue.chunk, queue.bought, queue.name = index, amount, lim.chunk, 0, lim.name
    wait = 0
    buyer:Show()
end

---------------------------------------------------------------------------
-- The box (built lazily on first Open() so nothing is allocated at login)
---------------------------------------------------------------------------
local box, edit, buyBtn, stackBtn, maxBtn

local function Typed()
    local n = tonumber(edit and edit:GetText()) or 0
    return math.max(0, math.floor(n))
end

local function Refresh()
    if not box then return end
    local lim = box.index and Limits(box.index)
    if not lim then box:Hide(); return end
    local typed = Typed()
    local n = math.min(typed, lim.most)
    n = n - n % lim.bundle
    box.max:SetFormattedText("max %d", lim.most)
    if typed == 0 then
        box.total:SetText("Total: -")
    else
        local extra = (n ~= typed) and string.format(" (%d)", n) or ""
        box.total:SetText("Total: " .. Coins(math.floor(n * lim.perItem + 0.5)) .. extra)
    end
    buyBtn:SetKitEnabled(n > 0, "Enter a quantity above 0.")
    if stackBtn then stackBtn:SetKitEnabled(lim.most > 0 and typed < lim.most) end
    if maxBtn then maxBtn:SetKitEnabled(lim.most > 0 and typed ~= lim.most) end
end

local function Close()
    if edit then edit:ClearFocus() end
    if box then box:Hide() end
end

local function Confirm()
    local index, n = box and box.index, Typed()
    Close()
    if index and n > 0 then Buy(index, n) end
end

local function EnsureBox()
    if box then return box end
    box = CreateFrame("Frame", "KutzBuyAmountFrame", UIParent)
    box:SetSize(256, 158)
    box:SetFrameStrata("DIALOG")
    box:SetClampedToScreen(true)
    box:EnableMouse(true)
    box:Hide()
    Kit.RegisterEsc(box)

    local bg = Kit.Fill(box, "BACKGROUND", C.BG_WINDOW)
    bg:SetAllPoints()
    Kit.Border(box, C.BORDER_STRONG)
    local accent = Kit.Fill(box, "ARTWORK", C.ACCENT_GOLD)
    accent:SetPoint("TOPLEFT", 1, -1); accent:SetPoint("TOPRIGHT", -1, -1); accent:SetHeight(2)

    box.title = Kit.Text(box, Kit.HEADING, C.ACCENT_GOLD, "LEFT")
    box.title:SetPoint("TOPLEFT", 14, -11)
    box.title:SetText("Buy how many?")

    box.item = Kit.Text(box, Kit.SMALL, C.TEXT_PRIMARY, "LEFT")
    box.item:SetPoint("TOPLEFT", 14, -29)
    box.item:SetWidth(228)
    box.item:SetWordWrap(false)

    -- Input holder in Kit dark-input chrome
    local holder = CreateFrame("Frame", nil, box)
    holder:SetSize(96, 24)
    holder:SetPoint("TOPLEFT", 14, -49)
    local hbg = Kit.Fill(holder, "BACKGROUND", C.BG_INPUT)
    hbg:SetAllPoints()
    local hborder = Kit.Border(holder, C.BORDER_STRONG)

    edit = CreateFrame("EditBox", "KutzBuyAmountEdit", holder)
    edit:SetPoint("TOPLEFT", 6, 0)
    edit:SetPoint("BOTTOMRIGHT", -6, 0)
    edit:SetAutoFocus(false)
    edit:SetNumeric(true)
    edit:SetMaxLetters(5)
    edit:SetJustifyH("CENTER")
    Kit.StyleText(edit, Kit.HEADING, "")
    edit:SetTextColor(C.ACCENT_GOLD[1], C.ACCENT_GOLD[2], C.ACCENT_GOLD[3])
    edit:SetScript("OnEditFocusGained", function() Kit.SetBorderColor(hborder, C.BORDER_ACCENT) end)
    edit:SetScript("OnEditFocusLost", function() Kit.SetBorderColor(hborder, C.BORDER_STRONG) end)
    box.edit = edit

    box.max = Kit.Text(box, Kit.SMALL, C.TEXT_MUTED, "LEFT")
    box.max:SetPoint("LEFT", holder, "RIGHT", 10, 0)
    box.max:SetWidth(122)
    box.max:SetWordWrap(false)

    -- Quick quantity helpers: +1 Stack & Max
    stackBtn = Kit.CreateButton(box, {
        text = "+1 Stack", width = 110, height = 22, size = Kit.SMALL,
        tooltip = "Adds one full vendor stack to the current quantity.",
        onClick = function()
            local lim = box.index and Limits(box.index)
            if not lim then return end
            local nextN = math.min(lim.most, Typed() + lim.chunk)
            edit:SetText(tostring(nextN))
            Refresh()
        end,
    })
    stackBtn:SetPoint("TOPLEFT", 14, -79)

    maxBtn = Kit.CreateButton(box, {
        text = "Max", width = 110, height = 22, size = Kit.SMALL,
        tooltip = "Sets the maximum amount you can afford / the vendor has in stock.",
        onClick = function()
            local lim = box.index and Limits(box.index)
            if not lim then return end
            edit:SetText(tostring(lim.most))
            Refresh()
        end,
    })
    maxBtn:SetPoint("LEFT", stackBtn, "RIGHT", 8, 0)

    box.total = Kit.Text(box, Kit.SMALL, C.TEXT_SECONDARY, "LEFT")
    box.total:SetPoint("TOPLEFT", 14, -107)
    box.total:SetWidth(228)
    box.total:SetWordWrap(false)

    buyBtn = Kit.CreateButton(box, {
        text = "Buy", width = 110, height = 24, variant = "primary", icon = "coins",
        onClick = Confirm,
    })
    buyBtn:SetPoint("BOTTOMLEFT", 14, 12)

    local cancelBtn = Kit.CreateButton(box, {
        text = "Cancel", width = 110, height = 24, variant = "ghost", icon = "x",
        onClick = Close,
    })
    cancelBtn:SetPoint("BOTTOMRIGHT", -14, 12)

    edit:SetScript("OnTextChanged", Refresh)
    edit:SetScript("OnEnterPressed", Confirm)
    edit:SetScript("OnEscapePressed", Close)
    box:SetScript("OnHide", function(self) self.index = nil; edit:ClearFocus() end)
    return box
end

local function Open(index, owner)
    local lim = Limits(index)
    if not lim then return end
    EnsureBox()
    box.index = index
    box.item:SetText(lim.name or "")
    box:ClearAllPoints()
    box:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 0)
    box:Show()
    edit:SetText(tostring(lim.bundle))
    edit:SetFocus()
    edit:HighlightText()           -- typing replaces it
    Refresh()
end
ns.BuyAmountOpen = Open            -- for the offline tests

---------------------------------------------------------------------------
-- Watching for Blizzard's popup on a vendor item (a cheap check, only while a vendor is open)
---------------------------------------------------------------------------
local function MerchantOwner(owner)
    if type(owner) ~= "table" or not owner.GetName then return nil end
    local name = owner:GetName()
    if type(name) ~= "string" or not name:match("^MerchantItem%d+ItemButton$") then return nil end
    if MerchantFrame and MerchantFrame.selectedTab and MerchantFrame.selectedTab ~= 1 then return nil end
    local index = owner.GetID and owner:GetID()
    if type(index) == "number" and index > 0 then return index end
end

local watchAcc = 0
local watch = CreateFrame("Frame")
watch:Hide()
watch:SetScript("OnUpdate", function(_, elapsed)
    watchAcc = watchAcc + elapsed
    if watchAcc < 0.05 then return end
    watchAcc = 0
    local split = _G.StackSplitFrame
    if not (On() and split and split:IsShown()) then return end
    local owner = split.owner
    local index = MerchantOwner(owner)
    if not index then return end
    local lim = Limits(index)
    if not lim or lim.extended then return end              -- paid in tokens / items: Blizzard's popup confirms those
    split:Hide()
    Open(index, owner)
end)
watch:RegisterEvent("MERCHANT_SHOW")
watch:RegisterEvent("MERCHANT_CLOSED")
watch:SetScript("OnEvent", function(self, event)
    if event == "MERCHANT_SHOW" then
        watchAcc = 0
        self:Show()
    else
        self:Hide()
        if box then box:Hide() end
    end
end)

ns.RegisterDebug(function()
    ns.Print(string.format("buy amount: on=%s, box %s, buying %s",
        tostring(On()), (box and box:IsShown()) and "open" or "closed", queue.index and (queue.left .. " more") or "nothing"))
end)

end)
