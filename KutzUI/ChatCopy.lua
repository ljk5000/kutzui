---------------------------------------------------------------------------
-- KutzUI / ChatCopy        (part of the "chat" module)
--
-- A "copy chat" window: the lines of a chat window as plain text you can select and copy
-- (Ctrl+A, Ctrl+C), opened by
--   * a small "copy" button in the top-right corner of a chat window (shown while the mouse is
--     over it; switch it off on the Chat page), or
--   * /kutz copy   (the chat tab you are looking at).
--
-- HOW THE LINES ARE READ: a chat window's stored lines belong to Blizzard's secure code, so an
-- addon can't read them directly. What it CAN do is hand the window a predicate through
-- TransformMessages (Blizzard's own sanctioned call). Ours changes nothing - it only records each
-- line it is shown and answers "no change", so nothing is re-drawn. Only done when you ask.
--
-- ORDER: the window keeps its lines in a ring (the list starts in the MIDDLE once it has filled
-- up). Every chat line carries a rising line number, so the single place where the numbers drop
-- is where the list really starts, and the list is turned around that point. Lines we can't read
-- (they are "secret" in some situations) are counted and reported, not guessed.
--
-- Also here: how many lines a chat window remembers (Blizzard's default is 128).
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("chat", function()

local issecret = issecretvalue or function() return false end
local NUM = _G.NUM_CHAT_WINDOWS or 10

---------------------------------------------------------------------------
-- Plain text and ordering (no game calls: tested outside the game)
---------------------------------------------------------------------------
function ns.ChatPlainText(s)
    s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
    s = s:gsub("|cn[%w_]+:", "")
    s = s:gsub("|r", "")
    s = s:gsub("|H.-|h", "")
    s = s:gsub("|h", "")
    s = s:gsub("|T.-|t", "")
    s = s:gsub("|A.-|a", "")
    s = s:gsub("|K.-|k", "?")                 -- a sealed (Battle.net) name we can't read
    s = s:gsub("||", "|")
    s = s:gsub("\194\160", " ")
    return s
end

-- entries: { { text=, id= (line number or nil) }, ... } in the order the ring is stored.
-- Returns them oldest first, and whether the order could not be worked out.
function ns.ChatCopyOrder(entries)
    local cut, descents, prev
    for i, e in ipairs(entries) do
        if e.id then
            if prev and e.id < prev then
                descents = (descents or 0) + 1
                cut = cut or i
            end
            prev = e.id
        end
    end
    if descents == 1 then
        local out = {}
        for i = cut, #entries do out[#out + 1] = entries[i] end
        for i = 1, cut - 1 do out[#out + 1] = entries[i] end
        return out, false
    end
    return entries, descents ~= nil
end

---------------------------------------------------------------------------
-- Reading a window
---------------------------------------------------------------------------
-- returns plain text (oldest line first), number of lines, number of unreadable lines, order uncertain?
function ns.ChatCopyCapture(cf)
    if not cf or not cf.TransformMessages then return "", 0, 0, false end
    local entries, hidden = {}, 0
    -- the entry arrives as (message, r, g, b, infoID, accessID, typeID, event, eventArgs, formatter, ...)
    local function record(message, r, g, b, infoID, accessID, typeID, event, eventArgs)
        if issecret(message) or type(message) ~= "string" then
            hidden = hidden + 1
            return false
        end
        local id
        if type(eventArgs) == "table" then
            local ok, v = pcall(function() return eventArgs[11] end)
            if ok and type(v) == "number" and not issecret(v) then id = v end
        end
        entries[#entries + 1] = { text = message, id = id }
        return false                            -- "no change": nothing is rewritten or redrawn
    end
    local ok = pcall(cf.TransformMessages, cf, record, function(...) return ... end)
    if not ok then return "", 0, 0, false end
    local ordered, uncertain = ns.ChatCopyOrder(entries)
    local lines = {}
    for i, e in ipairs(ordered) do lines[i] = ns.ChatPlainText(e.text) end
    return table.concat(lines, "\n"), #lines, hidden, uncertain
end

---------------------------------------------------------------------------
-- The window (built the first time it is needed)
---------------------------------------------------------------------------
local frame

local function Build()
    local Kit = ns.Kit
    local C = Kit.C
    frame = Kit.CreateWindow({
        name = "KutzCopyChatFrame", width = 660, height = 440,
        title = "Copy chat", subtitle = "click inside or press Select all, then Ctrl+C",
        footer = true,
    })
    frame:ClearAllPoints()
    frame:SetPoint("CENTER")
    frame.box, frame.edit, frame.plain = false, false, false     -- filled in below

    frame.hint = Kit.Text(frame.body, Kit.SMALL, C.TEXT_SECONDARY, "LEFT")
    frame.hint:SetPoint("TOPLEFT", 14, -10)
    frame.hint:SetPoint("TOPRIGHT", -14, -10)
    frame.hint:SetWordWrap(false)

    -- Inset dark card around the scrollable text box
    local inset = CreateFrame("Frame", nil, frame.body)
    inset:SetPoint("TOPLEFT", 14, -30)
    inset:SetPoint("BOTTOMRIGHT", -14, 10)
    local ibg = Kit.Fill(inset, "BACKGROUND", C.BG_INPUT)
    ibg:SetAllPoints()
    Kit.Border(inset, C.BORDER_STRONG)

    local selectBtn = Kit.CreateButton(frame.footer, {
        text = "Select all", width = 108, height = 26, variant = "primary", icon = "copy",
        tooltip = "Highlights all captured lines so you can press Ctrl+C.",
        onClick = function()
            if frame.edit then frame.edit:SetFocus(); frame.edit:HighlightText() end
        end,
    })
    selectBtn:SetPoint("LEFT", 14, 0)

    local closeBtn = Kit.CreateButton(frame.footer, {
        text = "Close", width = 92, height = 26, icon = "x",
        onClick = function() frame:Hide() end,
    })
    closeBtn:SetPoint("RIGHT", -14, 0)

    -- the text: Blizzard's scrolling edit box when this client has it, else a plain box with the last lines
    local ok, box = pcall(CreateFrame, "Frame", nil, inset, "ScrollingEditBoxTemplate")
    local scrollingEdit = ok and box and type(box.GetEditBox) == "function" and box:GetEditBox() or nil
    if scrollingEdit then
        box:SetPoint("TOPLEFT", 8, -8)
        box:SetPoint("BOTTOMRIGHT", -24, 8)
        frame.box = box
        frame.edit = scrollingEdit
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
        frame.edit = eb
        frame.plain = true
    end
    local eb = frame.edit
    eb:SetAutoFocus(false)
    Kit.StyleText(eb, Kit.BODY, "")
    eb:SetTextColor(C.TEXT_PRIMARY[1], C.TEXT_PRIMARY[2], C.TEXT_PRIMARY[3])
    eb:SetScript("OnEscapePressed", function() frame:Hide() end)

    frame:Hide()
end

local function Name(cf)
    local tab = cf and _G[cf:GetName() .. "Tab"]
    local label = tab and tab.GetText and tab:GetText()
    return (type(label) == "string" and label ~= "") and label or (cf and cf:GetName()) or "chat"
end

function ns.ChatCopyOpen(cf)
    if not frame then Build() end
    if not cf then
        local sel
        if _G.FCFDock_GetSelectedWindow and _G.GENERAL_CHAT_DOCK then
            local ok, w = pcall(_G.FCFDock_GetSelectedWindow, _G.GENERAL_CHAT_DOCK)
            if ok then sel = w end
        end
        cf = sel or _G.DEFAULT_CHAT_FRAME or _G.ChatFrame1
    end
    if not cf then ns.Print("No chat window found to copy."); return 0, 0 end
    local text, lines, hidden, uncertain = ns.ChatCopyCapture(cf)
    if frame.plain then                             -- no scrolling box: keep the newest lines that fit
        local keep = {}
        for line in text:gmatch("[^\n]+") do keep[#keep + 1] = line end
        local first = math.max(1, #keep - 29)
        text = table.concat(keep, "\n", first)
    end
    local note = lines .. " line" .. (lines == 1 and "" or "s") .. " from \"" .. Name(cf) .. "\""
    if hidden > 0 then note = note .. "  -  " .. hidden .. " could not be read (the game hides some chat in certain situations)" end
    if uncertain then note = note .. "  -  the order of some lines may be off" end
    frame.title:SetText("Copy chat")
    frame.hint:SetText(note .. ".   Click in the text, press Ctrl+A then Ctrl+C.")
    if frame.box and frame.box.SetText then frame.box:SetText(text) else frame.edit:SetText(text) end
    frame:Show()
    frame.edit:SetFocus()
    frame.edit:HighlightText()
    return lines, hidden
end

ns.RegisterSlash("copy", function() ns.ChatCopyOpen() end)

---------------------------------------------------------------------------
-- The little button on each chat window (not the combat log) and the history length
---------------------------------------------------------------------------
function ns.ChatCopyButtonEnabled()
    local v = KutzUIDB and KutzUIDB.chatCopyButton
    if v == nil then return true end
    return v
end

local buttons = {}
local function MakeButton(cf)
    local Kit = ns.Kit
    local C = Kit.C
    local b = CreateFrame("Button", nil, cf)
    b:SetSize(22, 22)
    b:SetPoint("TOPRIGHT", cf, "TOPRIGHT", -2, -2)
    b:SetFrameStrata("HIGH")
    local bg = Kit.Fill(b, "BACKGROUND", C.BG_WINDOW); bg:SetAllPoints()
    Kit.Border(b, C.BORDER_STRONG)
    local hl = Kit.Fill(b, "HIGHLIGHT", C.BG_ROW_HOVER); hl:SetAllPoints()
    local icon = Kit.Icon(b, "copy", 13, C.TEXT_PRIMARY)
    icon:SetPoint("CENTER")
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOPRIGHT")
        GameTooltip:SetText("Copy chat", C.ACCENT_GOLD[1], C.ACCENT_GOLD[2], C.ACCENT_GOLD[3])
        GameTooltip:AddLine("Open the text to select and copy it with Ctrl+C.", C.TEXT_SECONDARY[1], C.TEXT_SECONDARY[2], C.TEXT_SECONDARY[3])
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function() ns.ChatCopyOpen(cf) end)
    b:SetAlpha(0)
    b:EnableMouse(false)
    b.shown = false
    return b
end

local CHAT_NAMES = {}
local chatFrames = {}
for i = 1, NUM do CHAT_NAMES[i] = "ChatFrame" .. i end

local function GetChat(i)
    local cf = chatFrames[i]
    if cf then return cf end
    cf = _G[CHAT_NAMES[i]]
    if cf then chatFrames[i] = cf end
    return cf
end

local applied = {}                                    -- chat window -> history length we set

local function ApplyHistory()
    local raw = KutzUIDB and KutzUIDB.chatHistoryLines
    local want = raw or 128
    for i = 1, NUM do
        if i ~= 2 then
            local cf = GetChat(i)
            if cf and cf.SetMaxLines and (raw ~= nil or applied[cf] ~= nil) and applied[cf] ~= want then
                if pcall(cf.SetMaxLines, cf, want) then applied[cf] = raw and want or nil end
            end
        end
    end
end

local CopyTick
local function SyncCopyTicker()
    if ns.ChatCopyButtonEnabled() then
        if not ns.Ticker.Has("chat_copy") then
            ns.Ticker.Add("chat_copy", 0.15, CopyTick)
        end
    else
        ns.Ticker.Remove("chat_copy")
        for _, b in pairs(buttons) do
            if b.shown then
                b.shown = false
                b:SetAlpha(0)
                b:EnableMouse(false)
            end
        end
    end
end

CopyTick = function()
    ApplyHistory()
    if not ns.ChatCopyButtonEnabled() then
        SyncCopyTicker()
        return
    end
    for i = 1, NUM do
        if i ~= 2 then                          -- ChatFrame2 is the combat log
            local cf = GetChat(i)
            if cf then
                if cf:IsShown() then
                    local b = buttons[cf]
                    if not b then b = MakeButton(cf); buttons[cf] = b end
                    local over = cf:IsMouseOver() or b:IsMouseOver()
                    if over ~= b.shown then
                        b.shown = over
                        b:SetAlpha(over and 0.9 or 0)
                        b:EnableMouse(over)
                    end
                elseif buttons[cf] and buttons[cf].shown then
                    buttons[cf].shown = false
                    buttons[cf]:SetAlpha(0)
                    buttons[cf]:EnableMouse(false)
                end
            end
        end
    end
end

function ns.SyncChatCopy()
    ApplyHistory()
    SyncCopyTicker()
end

function ns.RefreshChatCopy()
    ApplyHistory()
    SyncCopyTicker()
    if ns.ChatCopyButtonEnabled() then ns.Ticker.Wake("chat_copy") end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("UPDATE_CHAT_WINDOWS")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        ApplyHistory()
        SyncCopyTicker()
    else
        ApplyHistory()
    end
end)

ns.RegisterDebug(function()
    ns.Print(string.format("chat copy: button=%s, window=%s, history lines=%s",
        tostring(ns.ChatCopyButtonEnabled()), tostring(frame and (frame.plain and "plain box" or "scrolling box") or "not built yet"),
        tostring(KutzUIDB and KutzUIDB.chatHistoryLines or "Blizzard's default (128)")))
end)

end)
