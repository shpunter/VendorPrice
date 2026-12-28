-- The window docked to the right of the auction house: buttons on top, the list
-- under them (List.lua). A category picked in the auction house is scanned by
-- itself, "Scan" does it again, "Buy all" buys the cheap auctions listed, one per click.
-- It is closed whenever the auction house opens; the "Auction Magic" button on the
-- auction house, or Ctrl+Enter, opens it.

local _, ns = ...
local Looks, Buyer, Auto, Scan, ui = ns.Looks, ns.Buyer, ns.Auto, ns.Scan, ns.ui

local WIDTH, TOP_HEIGHT = 844, 78
local MIN_SCALE = 0.7     -- the window shrinks no further than this to fit the screen

local rebuildPending = false
local changed = {}        -- items bought or looked up to buy, by item key

---------------------------------------------------------------------------
-- updating

-- the "Buy all" button, and every row's Buy button, follow the buyer
function ns.UpdateBuyButton()
    local buyButton = ui.buyButton
    if not buyButton then return end
    ns.UpdateNextLine()
    local s = Buyer.state
    if s == "idle" then
        Buyer.rowID = nil
        C_Timer.After(0, Auto.Kick)         -- lookups that waited for the buying to end
    end
    ui.list.ScrollBox:ForEachFrame(ns.UpdateRowButton)
    if Buyer.Waiting() then s = "pricing" end
    if s == "idle" then
        buyButton:SetText("Buy all")
        buyButton:SetEnabled(#ui.rows > 0)
    elseif s == "scan" then
        buyButton:SetText(string.format("Finding... %d", #Buyer.queue))
        buyButton:SetEnabled(true)          -- right-click stops
    elseif s == "ready" then
        buyButton:SetText(string.format("Buy next (%d)", #Buyer.queue))
        buyButton:SetEnabled(true)
    elseif s == "pricing" then
        buyButton:SetText("Checking price...")
        buyButton:SetEnabled(true)          -- right-click stops
    elseif s == "confirm" then
        buyButton:SetText("Confirm buy")
        buyButton:SetEnabled(true)
    end
end

local function PurchaseText(entry)
    local what = entry.name or ("item:" .. entry.itemID)
    if entry.quantity and entry.quantity > 1 then what = what .. " x" .. entry.quantity end
    if entry.recipeID then return string.format("%s, cost %s", what, ns.Money(entry.price)) end
    return string.format("%s, cost %s, %s %s", what, ns.Money(entry.price), ns.ProfitName():lower(), ns.Money(entry.profit))
end

-- Is buying the next step, not scanning? Not once another category that can be
-- scanned is picked.
function ns.ReadyToBuy()
    local cat = Scan.Active()
    return #ui.rows > 0 and not (cat and not Scan.IsCurrent(cat))
end

-- the line under the title: the next purchase, or what Ctrl+Enter does now;
-- and what was spent
function ns.UpdateNextLine()
    if not ui.nextLine then return end
    local entry, s, text = Buyer.queue[1], Buyer.state, nil
    if s == "scan" then
        text = string.format("Looking up prices to buy, %d left", #Buyer.keys + 1)
    elseif s ~= "idle" and entry then
        local label = Buyer.Waiting() and "Buying... then: " or s == "pricing" and "Checking price: "
            or s == "confirm" and "Price went up: " or "Next: "
        text = string.format("%s%s (%d left)", label, PurchaseText(entry), #Buyer.queue)
    elseif Scan.Running() then
        text = "Scanning " .. Scan.current.name
    elseif ns.ListPending() then
        local left = Auto.Left()
        text = left > 0 and string.format("Checking prices, %d left", left) or "Checking prices..."
    elseif ns.ReadyToBuy() then
        text = "Ctrl+Enter: buy everything listed, one press each"
    else
        local cat, why = Scan.Active()
        text = cat and "Ctrl+Enter: scan " .. cat.name or why
    end
    ui.nextLine:SetText(text)
    if AuctionMagicLimit or Buyer.visitSpent > 0 then
        ui.status:SetText("Spent " .. ns.Money(Buyer.visitSpent))
    else
        ui.status:SetText("")
    end
end

-- "Scan" is for the category picked now, and greyed out if that can't be scanned
local function UpdateScanButton()
    local scan = ui.scanButton
    local cat, why = Scan.Active()
    local running = Scan.Running()
    scan:SetText(running and "Stop" or cat and Scan.IsCurrent(cat) and "Rescan" or "Scan")
    scan:SetEnabled(running or cat ~= nil)
    scan.disableTooltipTitle = why       -- KeyboardNavigator says this too
end

function ns.UpdateStatus()
    if not ui.list then return end
    ns.UpdateBuyButton()
    ns.UpdateListTitle()
    UpdateScanButton()
end

function ns.Rebuild()
    if not (ui.frame and ui.frame:IsShown()) then return end
    -- not while items are looked up to buy, so that is one redraw, not many
    if Buyer.state == "scan" then return ns.RebuildSoon() end
    ns.FillList(changed)
    wipe(changed)
    Auto.Kick()
    ns.UpdateStatus()
end

-- an item was bought, or looked up to buy: its rows need updating
function ns.ItemChanged(keyID)
    changed[keyID] = true
    ns.RebuildSoon()
end

function ns.RebuildSoon()
    if rebuildPending then return end
    rebuildPending = true
    C_Timer.After(0.2, function()
        rebuildPending = false
        ns.Rebuild()
    end)
end

---------------------------------------------------------------------------
-- building

-- the plain dark look of the window
local function Dress(frame)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    frame:SetBackdropColor(0.06, 0.06, 0.07, 0.95)
    frame:SetBackdropBorderColor(0.5, 0.5, 0.5)
end

local function ShowBuyAllTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Buy all")
    GameTooltip:AddLine("Buys everything listed, one purchase per click or key press. The line above says what is next. Right-click stops.", 1, 1, 1, true)
    GameTooltip:Show()
end

local function BuildBuyButton(window)
    local buyButton = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    buyButton:SetSize(120, 22)
    buyButton:SetPoint("TOPRIGHT", window, "TOPRIGHT", -6, 22 - TOP_HEIGHT + 4)
    buyButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    buyButton:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            if Buyer.state ~= "idle" then Buyer.Stop() end
        elseif Buyer.state == "idle" then
            Buyer.StartAll()
        elseif Buyer.state == "ready" or Buyer.state == "confirm" then
            Buyer.Next()
        end
    end)
    buyButton:SetScript("OnEnter", ShowBuyAllTooltip)
    buyButton:SetScript("OnLeave", GameTooltip_Hide)
    ui.buyButton = buyButton
end

local function BuildScanButton(window)
    local scan = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    scan:SetSize(80, 22)
    scan:SetPoint("RIGHT", ui.buyButton, "LEFT", -4, 0)
    scan:SetMotionScriptsWhileDisabled(true)     -- the tooltip says why it is greyed out
    scan:SetScript("OnClick", function()
        if Scan.Running() then Scan.Stop() else Scan.Start() end
    end)
    scan:SetScript("OnEnter", function(self)
        local cat, why = Scan.Active()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(Scan.Running() and "Stop scanning" or cat and "Scan " .. cat.name or "Scan")
        GameTooltip:AddLine(why or "Scans the category picked in the auction house again. Picking one scans it by itself. Buying or searching stops it.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    scan:SetScript("OnLeave", GameTooltip_Hide)
    ui.scanButton = scan
end

-- "1g 20s", "50s" or "2" (gold) in copper; nil for no limit, false if unclear
local function ParseLimit(text)
    text = text:lower():gsub("%s", "")
    if text == "" or text == "none" then return nil end
    local copper = tonumber(text) and tonumber(text) * 10000
    if not copper then
        copper = 0
        local rest = text:gsub("(%d+%.?%d*)([gsc])", function(n, unit)
            copper = copper + (tonumber(n) or 0) * (unit == "g" and 10000 or unit == "s" and 100 or 1)
            return ""
        end)
        if rest ~= "" then return false end
    end
    copper = math.floor(copper + 0.5)
    if copper < 0 then return false end
    return copper > 0 and copper or nil
end

local function LimitText()
    local limit = AuctionMagicLimit
    if not limit then return "none" end
    local parts = {}
    local gold, silver, copper = math.floor(limit / 10000), math.floor(limit / 100) % 100, limit % 100
    if gold > 0 then parts[#parts + 1] = gold .. "g" end
    if silver > 0 then parts[#parts + 1] = silver .. "s" end
    if copper > 0 then parts[#parts + 1] = copper .. "c" end
    return table.concat(parts, " ")
end

local function BuildLimitBox(window)
    local box = CreateFrame("EditBox", nil, window, "InputBoxTemplate")
    box:SetSize(76, 20)
    box:SetPoint("RIGHT", ui.scanButton, "LEFT", -8, 0)
    box:SetAutoFocus(false)
    box:SetMaxLetters(16)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self)
        self:SetText(LimitText())
        self:ClearFocus()
    end)
    box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:SetScript("OnEditFocusLost", function(self)
        self:HighlightText(0, 0)
        local limit = ParseLimit(self:GetText())
        if limit == false then
            ns.Warn("type the spending limit like 1g 20s, or leave it empty for none.")
        else
            AuctionMagicLimit = limit
        end
        self:SetText(LimitText())
        ns.UpdateBuyButton()
    end)
    box:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Spending limit")
        GameTooltip:AddLine("The most this window may spend in one visit to the auction house, such as 1g 20s. A plain number is gold. Empty: no limit.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    box:SetScript("OnLeave", GameTooltip_Hide)
    ui.limitBox = box
    local label = window:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("RIGHT", box, "LEFT", -8, 0)
    label:SetText("Limit")
    ui.limitLabel = label
end

-- the button of the profit in use is lit, the other one dimmed
local function ShowSort()
    local byDisenchant = ns.ByDisenchant()
    ui.title:SetText(byDisenchant and "Auction Magic: worth disenchanting" or "Auction Magic: vendor pays more")
    for sort, button in pairs(ui.sortButtons) do
        local active = (sort == "disenchant") == byDisenchant
        if active then button:LockHighlight() else button:UnlockHighlight() end
        button:SetAlpha(active and 1 or 0.55)
    end
end

-- What is worth buying changed (`apply` changes it): what was scanned is kept, only
-- its prices are looked up again.
local function Relist(apply)
    if Buyer.state ~= "idle" then Buyer.Reset() end
    Auto.Cancel()
    Looks.Clear()                        -- they hold only the auctions worth buying before
    wipe(ui.wantQty)
    apply()
    ns.SortChanged()
    ns.RefreshMarks()
    ns.Rebuild()
end

-- lists by "vendor" profit or by average "disenchant" profit
local function SetSort(sort)
    if (sort == "disenchant") == ns.ByDisenchant() then return end   -- in use already
    Relist(function()
        AuctionMagicSort = sort
        ShowSort()
    end)
end

-- the least profit in the boxes; all empty for none
local function ShowMinProfit()
    local min = AuctionMagicMinProfit
    local coins = min and { math.floor(min / 10000), math.floor(min / 100) % 100, min % 100 } or {}
    for i, box in ipairs(ui.profitBoxes) do
        box:SetText((coins[i] or 0) > 0 and tostring(coins[i]) or "")
        box:SetCursorPosition(0)
    end
end

-- takes the least profit from the boxes, once none of them is being typed in
local function TakeMinProfit()
    local min = 0
    for i, box in ipairs(ui.profitBoxes) do
        if box:HasFocus() then return end
        min = min + (tonumber(box:GetText()) or 0) * (i == 1 and 10000 or i == 2 and 100 or 1)
    end
    min = min > 0 and min or nil
    if min ~= AuctionMagicMinProfit then
        Relist(function() AuctionMagicMinProfit = min end)
    end
    ShowMinProfit()
end

-- "Min profit" and a box each for gold, silver and copper, left of the sort buttons
local function BuildMinProfit(window)
    local label = window:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", window, "TOPLEFT", 12, 15 - TOP_HEIGHT)
    label:SetText("Min profit")
    local boxes, last = ui.profitBoxes, label
    for i, coin in ipairs({ "Gold", "Silver", "Copper" }) do
        local box = CreateFrame("EditBox", nil, window, "InputBoxTemplate")
        box:SetSize(i == 1 and 40 or 24, 20)
        box:SetPoint("LEFT", last, "RIGHT", 10, 0)
        box:SetAutoFocus(false)
        box:SetNumeric(true)
        box:SetMaxLetters(i == 1 and 5 or 2)
        box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
        box:SetScript("OnEscapePressed", function(self)
            ShowMinProfit()
            self:ClearFocus()
        end)
        box:SetScript("OnTabPressed", function()
            boxes[IsShiftKeyDown() and (i + 1) % 3 + 1 or i % 3 + 1]:SetFocus()
        end)
        box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
        box:SetScript("OnEditFocusLost", function(self)
            self:HighlightText(0, 0)
            C_Timer.After(0, TakeMinProfit)      -- by then the next box has the focus, if any
        end)
        box:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Least profit: " .. coin:lower())
            GameTooltip:AddLine("Lists and buys only what brings at least this much profit each. Enter applies it, Tab goes to the next coin. All empty: any profit.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        box:SetScript("OnLeave", GameTooltip_Hide)
        boxes[i] = box
        local icon = window:CreateTexture(nil, "OVERLAY")
        icon:SetSize(12, 12)
        icon:SetPoint("LEFT", box, "RIGHT", 2, 0)
        icon:SetTexture("Interface\\MoneyFrame\\UI-" .. coin .. "Icon")
        last = icon
    end
end

local function BuildSortButton(window, sort, text, hint)
    local button = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    button:SetSize(88, 22)
    button:SetText(text)
    button:SetScript("OnClick", function() SetSort(sort) end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(text)
        GameTooltip:AddLine(hint, 1, 1, 1, true)
        GameTooltip:AddLine("Buy and Buy all follow this too.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", GameTooltip_Hide)
    ui.sortButtons[sort] = button
    return button
end

local function BuildSortButtons(window)
    local disenchant = BuildSortButton(window, "disenchant", "Disenchant",
        "Lists items whose materials, once disenchanted, sell for more on average than the item's auction price. Highest return on the price first.")
    disenchant:SetPoint("RIGHT", ui.limitLabel, "LEFT", -12, 0)
    local vendor = BuildSortButton(window, "vendor", "Vendor",
        "Lists items a vendor pays more for than their auction price. Highest return on the price first.")
    vendor:SetPoint("RIGHT", disenchant, "LEFT", -2, 0)
end

-- opens the lists of what you put up for auction and what you bought (Sell\Posted.lua)
local function BuildPostedButton(window)
    local posted = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    posted:SetSize(70, 20)
    posted:SetPoint("TOPLEFT", 6, -5)
    posted:SetText("Posted")
    posted:SetScript("OnClick", function() ns.TogglePosted() end)
    posted:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Posted")
        GameTooltip:AddLine("Lists the items you put up for auction and, in a second tab, those you bought, or closes the list. /amposted does too, anywhere.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    posted:SetScript("OnLeave", GameTooltip_Hide)
    ui.postedButton = posted
end

-- on the auction house's title bar: opens the window, or closes it
local function BuildToggleButton(window, house)
    local toggle = CreateFrame("Button", nil, house, "UIPanelButtonTemplate")
    toggle:SetSize(100, 20)
    toggle:SetPoint("TOPRIGHT", house, "TOPRIGHT", -28, -1)
    toggle:SetFrameLevel(house:GetFrameLevel() + 600)     -- over the title bar
    toggle:SetText("Auction Magic")
    toggle:SetScript("OnClick", function() window:SetShown(not window:IsShown()) end)
    toggle:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Auction Magic")
        GameTooltip:AddLine("Opens or closes the window that scans for auctions worth buying. Ctrl+Enter opens it too.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    toggle:SetScript("OnLeave", GameTooltip_Hide)
    ui.toggleButton = toggle
end

local function BuildStatus(window)
    local nextLine = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nextLine:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -30)
    nextLine:SetJustifyH("LEFT")
    nextLine:SetWordWrap(false)
    ui.nextLine = nextLine
    local status = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("TOPRIGHT", window, "TOPRIGHT", -12, -30)
    status:SetJustifyH("RIGHT")
    status:SetWordWrap(false)
    nextLine:SetPoint("TOPRIGHT", status, "TOPLEFT", -8, 0)
    ui.status = status
end

---------------------------------------------------------------------------
-- events

local function ItemResults(itemKey)
    if not Buyer.OnItemResults(itemKey) then Auto.SeenItem(itemKey) end
end

local function CommodityResults(itemID)
    if not Buyer.OnCommodityResults(itemID) then Auto.SeenCommodity(itemID) end
end

local AUCTION_EVENTS = {
    AUCTION_HOUSE_CLOSED = function()
        Buyer.Closed()
        Looks.Clear()
        ns.Disenchant.Clear()
        Auto.Cancel()
        wipe(Auto.later)
        Scan.Reset()
    end,
    AUCTION_HOUSE_THROTTLED_SYSTEM_READY = function()
        Buyer.OnThrottleReady()
        Scan.OnThrottleReady()
        Auto.OnThrottleReady()
        ns.Sweep.Step()
    end,
    ITEM_SEARCH_RESULTS_UPDATED = ItemResults,
    ITEM_SEARCH_RESULTS_ADDED = ItemResults,
    COMMODITY_SEARCH_RESULTS_UPDATED = CommodityResults,
    COMMODITY_SEARCH_RESULTS_ADDED = CommodityResults,
    COMMODITY_PRICE_UPDATED = function(_, totalPrice)   -- unitPrice, totalPrice
        Buyer.OnCommodityPrice(totalPrice)
    end,
    COMMODITY_PRICE_UNAVAILABLE = Buyer.OnPriceUnavailable,
    COMMODITY_PURCHASE_SUCCEEDED = Buyer.OnPurchaseSucceeded,
    COMMODITY_PURCHASE_FAILED = Buyer.OnPurchaseFailed,
    AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED = Buyer.QuoteDropped,
}

local function ListenToAuctionHouse(window)
    local events = CreateFrame("Frame", nil, window)
    for event in pairs(AUCTION_EVENTS) do
        pcall(events.RegisterEvent, events, event)   -- skip events this client lacks
    end
    events:SetScript("OnEvent", function(_, event, ...)
        AUCTION_EVENTS[event](...)
    end)

    -- browse results: a new search has all of them, another page adds some
    window:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    window:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    window:SetScript("OnEvent", function(_, event, added)
        if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or type(added) ~= "table" then
            added = C_AuctionHouse.GetBrowseResults()
        end
        ns.Sweep.OnBrowseResults(added)
        Scan.Collect(added)
        Scan.OnBrowseResults()
    end)
end

---------------------------------------------------------------------------

-- shrinks the window if there is too little room for it beside the auction house
local function FitToScreen(window, house)
    local right, edge = house:GetRight(), UIParent:GetRight()
    if not (right and edge) then return end
    local room = edge * UIParent:GetEffectiveScale() / house:GetEffectiveScale() - right - 4
    window:SetScale(math.max(MIN_SCALE, math.min(1, room / WIDTH)))
end

local function Build()
    local house = AuctionHouseFrame
    local window = CreateFrame("Frame", "AuctionMagicFrame", house, "BackdropTemplate")
    window:Hide()                        -- closed until you open it
    window:SetSize(WIDTH, TOP_HEIGHT + ns.LIST_HEIGHT)
    window:SetPoint("TOPLEFT", house, "TOPRIGHT", 2, 0)
    window:SetFrameStrata(house:GetFrameStrata())
    window:EnableMouse(true)
    Dress(window)
    local title = window:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -8)
    ui.title = title
    local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() window:Hide() end)
    ui.frame = window

    BuildBuyButton(window)
    BuildScanButton(window)
    BuildLimitBox(window)
    BuildSortButtons(window)
    BuildMinProfit(window)
    BuildPostedButton(window)
    BuildToggleButton(window, house)
    BuildStatus(window)
    ns.BuildList(window)
    ListenToAuctionHouse(window)
    ns.SetUpKeys(house)

    -- what KeyboardNavigator needs to work this window from the keyboard
    window.Buttons = { ui.sortButtons.vendor, ui.sortButtons.disenchant, ui.scanButton, ui.buyButton, ui.postedButton }
    window.ToggleButton = ui.toggleButton     -- lies on the auction house, not in this window
    -- it expects a title and a scan button with each list; ours are two of those above
    window.Windows = { {
        category = "the category picked",
        Title = ui.scanButton, ScanButton = ui.buyButton, Body = ui.list,
    } }
    window.LimitBox = ui.limitBox
    window.ProfitBoxes = ui.profitBoxes     -- gold, silver, copper

    window:SetScript("OnShow", function()
        FitToScreen(window, house)
        ShowSort()
        ui.limitBox:SetText(LimitText())     -- saved, so not known any earlier
        ShowMinProfit()
        ns.Rebuild()
        -- a category may still be picked from the last visit
        local cat = Scan.Active()
        if cat and not Scan.IsCurrent(cat) then Scan.Picked() end
    end)
    -- so it is closed on the next visit
    house:HookScript("OnHide", function() window:Hide() end)
    -- the auction house opens on its Sell tab; the game itself opens it on Buy
    local sellMode = AuctionHouseFrameDisplayMode and AuctionHouseFrameDisplayMode.ItemSell
    if sellMode and house.SetDisplayMode then
        house:HookScript("OnShow", function() house:SetDisplayMode(sellMode) end)
    end
    -- picking a category scans it, and changes what "Scan" is for
    if house.CategoriesList and house.CategoriesList.SetSelectedCategory then
        hooksecurefunc(house.CategoriesList, "SetSelectedCategory", function()
            Scan.Picked()
            ns.UpdateStatus()
        end)
    end
    -- back from an item to the browse list: carry on with the lookups
    if house.BrowseResultsFrame then
        house.BrowseResultsFrame:HookScript("OnShow", function()
            C_Timer.After(0.5, function()
                if not Auto.current then Auto.Next() end
            end)
        end)
    end
end

ns.OnAuctionHouseLoaded(function()
    if not (AuctionHouseFrame and C_AuctionHouse and C_AuctionHouse.GetBrowseResults
            and CreateScrollBoxListLinearView and ScrollUtil) then
        ns.Warn("couldn't set up its auction house window.")
        return
    end
    Build()
end)
