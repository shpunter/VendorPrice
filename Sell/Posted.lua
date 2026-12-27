-- Remembers every item you put up for auction, whether with "Auction all" (Post.lua) or
-- in the game's own Sell tab, and lists them in a window at the top left of the
-- screen. Its tab "Sells" has first what is still up, then faded what sold and what else
-- ended (Sold.lua), the latest first; "Buys" has what you bought (Buy\Bought.lua). The "Posted" button
-- of the Auction Magic window and /amposted open or close it; the latter works anywhere.
-- It closes when the auction house opens.
--
-- What is still up also shows the lowest price at the auction house, with an arrow if
-- that is not yours; it is looked up when the auction house opens (PostedPrices.lua).

local _, ns = ...

local WIDTH, ROWS, ROW_HEIGHT = 850, 15, 22
local TOP_HEIGHT, BOTTOM_HEIGHT = 48, 24     -- the title and headers; the footer
local TAB_LEFT = 90        -- the tabs hang below, right of the auction house's portrait

-- Saved per account, the oldest first: { time, link, quantity, price (for one, copper),
-- bid = true if it is only a starting bid, character, expires (time) }, and what Sold.lua
-- adds. Always read it through the
-- global: the saved copy replaces this table when it loads.
AuctionMagicPosted = AuctionMagicPosted or {}

local pending = nil       -- put up last, until the game says that the auction is there
local window
local view                -- the tab shown, one of VIEWS
local HOURS = { 2, 24, 48 }     -- by the duration chosen; corrected by Sold.lua
local FADED = 0.5         -- opacity of what is over; the colors stay, as gray blends into the window
ns.KEPT = 0.95             -- what the auction house's cut leaves of a sale

---------------------------------------------------------------------------
-- remembering

function ns.Character()
    local name, realm = UnitName("player"), GetRealmName()
    return realm and realm ~= "" and name .. "-" .. realm or name     -- not every client has realms
end

-- the saved records of the character you play, the oldest first; the lists show only those
function ns.Mine(records)
    local mine, me = {}, ns.Character()
    for _, record in ipairs(records) do
        -- the first ones were saved with an empty realm
        if record.character:gsub("%-$", "") == me then mine[#mine + 1] = record end
    end
    return mine
end

function ns.MyPosts()
    return ns.Mine(AuctionMagicPosted)
end

local function Sent(location, duration, quantity, bid, buyout)
    local link = location and C_Item.DoesItemExist(location) and C_Item.GetItemLink(location)
    pending = link and {
        link = link, quantity = quantity, price = buyout or bid, bid = not buyout or nil,
        character = ns.Character(),
        hours = HOURS[duration],
    }
end

hooksecurefunc(C_AuctionHouse, "PostCommodity", function(location, duration, quantity, price)
    Sent(location, duration, quantity, nil, price)
end)
hooksecurefunc(C_AuctionHouse, "PostItem", function(location, duration, quantity, bid, buyout)
    Sent(location, duration, quantity, bid, buyout)
end)

---------------------------------------------------------------------------
-- the tab "Sells"

local function When(at)
    return date("%Y-%m-%d %H:%M", at)
end

local function PostTooltip(post)
    local found = not post.state and ns.PostedPrices.Get(post)
    if found and not found.failed then
        -- found.time counts from another start than time()
        GameTooltip:AddDoubleLine("Lowest price looked up", When(time() - math.floor(GetTime() - found.time)),
            1, 1, 1, 1, 1, 1)
    end
    if post.bid then GameTooltip:AddLine("The price is a starting bid.", 1, 1, 1) end
    if post.state or post.sold then
        GameTooltip:AddDoubleLine("Sold", ("%d of %d"):format(post.sold or 0, post.quantity), 1, 1, 1, 1, 1, 1)
    end
    if post.selling and not post.state then
        GameTooltip:AddLine("Some sold; how many shows at the auction house.", 1, 1, 1)
    end
    if post.changed then GameTooltip:AddDoubleLine("Noticed", When(post.changed), 1, 1, 1, 1, 1, 1) end
end

local NOTES = { cancelled = "cancelled", ended = "ended" }

local function PostNote(post)
    if post.selling and not post.state then return "selling" end
    return NOTES[post.state] or (not post.state and post.sold and post.sold .. " sold")
end

local function Rank(post)
    return not post.state and 1 or post.state == "sold" and 2 or 3
end

-- a stack sold in part counts for both; what was cancelled or ended, for neither
local function ActiveAndSold(posts)
    local active, sold = 0, 0
    for _, post in ipairs(posts) do
        local price, units = post.price or 0, post.sold or 0
        sold = sold + price * units
        if not post.state then active = active + price * (post.quantity - units) end
    end
    return active, sold
end

-- returns the rows and the text at the right of the footer
local function PostRows()
    local rows = {}
    local ranks = { {}, {}, {} }
    local mine = ns.MyPosts()
    for i = #mine, 1, -1 do
        table.insert(ranks[Rank(mine[i])], mine[i])
    end
    for _, posts in ipairs(ranks) do
        for _, post in ipairs(posts) do rows[#rows + 1] = post end
    end
    local active, sold = ActiveAndSold(mine)
    return rows, ("|cffffd100Active:|r %s    |cff20ff20Sold:|r %s"):format(ns.Money(active), ns.Money(sold))
end

---------------------------------------------------------------------------
-- the tab "Buys"

local function PurchaseRows()
    local rows, spent = {}, { auction = 0, vendor = 0 }
    local mine = ns.MyPurchases()
    for i = #mine, 1, -1 do
        local purchase = mine[i]
        rows[#rows + 1] = purchase
        spent[purchase.from] = spent[purchase.from] + (purchase.total or 0)
    end
    return rows, ("|cffffd100Auction house:|r %s    |cffffd100Vendors:|r %s"):format(
        ns.Money(spent.auction), ns.Money(spent.vendor))
end

local function PurchaseTooltip(purchase)
    GameTooltip:AddLine(purchase.from == "vendor" and "Bought from a vendor." or "Bought at the auction house.", 1, 1, 1)
    if not purchase.total then GameTooltip:AddLine("The price in money is not known.", 1, 1, 1) end
end

---------------------------------------------------------------------------
-- the profit, at the left of the footer in both tabs and in the box (ProfitBox.lua)

-- What sold brought in after the auction house's cut, less all you spent; and the same
-- if what is still up sells too. Third: true if more sold, but not yet known how many.
function ns.Profits()
    local posts, selling = ns.MyPosts(), false
    for _, post in ipairs(posts) do selling = selling or (post.selling and not post.state) or false end
    local active, sold = ActiveAndSold(posts)
    local spent = 0
    for _, purchase in ipairs(ns.MyPurchases()) do spent = spent + (purchase.total or 0) end
    return math.floor(sold * ns.KEPT + 0.5) - spent, math.floor((sold + active) * ns.KEPT + 0.5) - spent, selling
end

-- green for a profit, red with a minus for a loss
-- `more`: some sales are not in it yet
function ns.ProfitText(label, copper, more)
    local money = ns.Money(math.abs(copper))
    return ("|cffffd100%s:|r %s%s|r%s"):format(label, copper < 0 and "|cffff4040-" or "|cff20ff20", money,
        more and " |cff20ff20+?|r" or "")
end

---------------------------------------------------------------------------
-- the window

-- Rows: returns the records to list and the footer's text. Total: what a record cost
-- in all, or nil. lowest = true: has the column "Lowest". Note: shown behind its name, or nil. Tooltip: adds lines to the item's.
local VIEWS = {
    {
        tab = "Sells", title = "Posted", time = "Put up", lowest = true,
        empty = "What you put up for auction from now on is listed here.",
        Rows = PostRows, Note = PostNote, Tooltip = PostTooltip,
        Total = function(post) return post.price and post.price * post.quantity end,
        Faded = function(post) return post.state ~= nil end,
    },
    {
        tab = "Buys", title = "Bought", time = "Bought",
        empty = "What you buy at the auction house and from vendors from now on is listed here.",
        Rows = PurchaseRows, Tooltip = PurchaseTooltip,
        Note = function(purchase) return purchase.from end,
        Total = function(purchase) return purchase.total end,
        Faded = function() return false end,
    },
}
view = VIEWS[1]

-- fills the tooltip, which has its owner already
local function ShowRecord(record)
    GameTooltip:SetHyperlink(record.link)
    GameTooltip:AddLine(" ")
    view.Tooltip(record)
    GameTooltip:Show()
end

local function ShowRowTooltip(row)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    ShowRecord(row.record)
end

local function NameText(record)
    local text, note = record.link, view.Note(record)
    if record.quantity > 1 then text = ("%s |cffffffffx%d|r"):format(text, record.quantity) end
    return note and ("%s |cffffffff(%s)|r"):format(text, note) or text
end

-- The lowest price now, for what is still up. Away from the auction house it stays as last
-- looked up; what was not is left empty, as no answer will come.
local function PaintLowest(row)
    local post = row.record
    local shown = view.lowest and not post.state
    local found = shown and ns.PostedPrices.Get(post) or nil
    shown = shown and (found ~= nil or ns.PostedPrices.Active())
    row.Lowest:SetShown(shown or false)
    if shown then row.Lowest:ShowPrice(found, not post.bid and post.price or nil) end
end

-- the scroll box's element initializer (template in Posted.xml)
local function InitRow(row, record)
    local total = view.Total(record)
    row.record = record
    row.Icon:SetTexture(C_Item.GetItemIconByID(record.link))
    row:SetAlpha(view.Faded(record) and FADED or 1)
    row.Name:SetText(NameText(record))
    row.Price:SetText(total and ns.Money(math.floor(total / record.quantity + 0.5)) or "")
    row.Total:SetText(total and ns.Money(total) or "")
    row.Price:SetPoint("RIGHT", view.lowest and row.Lowest or row.Total, "LEFT", -6, 0)
    PaintLowest(row)
    row.Time:SetText(When(record.time))
    row:SetScript("OnEnter", ShowRowTooltip)
    row:SetScript("OnLeave", GameTooltip_Hide)
end

local function Fill()
    local rows, totals = view.Rows()
    window.Totals:SetText(totals)
    local earned, potential, selling = ns.Profits()
    window.Earned:SetText(ns.ProfitText("Profit", earned, selling))
    window.Potential:SetText(ns.ProfitText("Potential", potential))
    window.ScrollBox:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
    window:SetTitle(#rows > 0 and ("%s (%d)"):format(view.title, #rows) or view.title)
    window.TimeHeader:SetText(view.time)
    window.LowestHeader:SetShown(view.lowest or false)
    window.PriceHeader:SetPoint("TOPRIGHT", view.lowest and -401 or -249, -30)
    window.Empty:SetText(view.empty)
    window.Empty:SetShown(#rows == 0)
end

local function SelectTab(index)
    view = VIEWS[index]
    PanelTemplates_SetTab(window, index)
    Fill()
    window.ScrollBox:ScrollToBegin()
end

local function BuildTabs()
    local last
    window.TabButtons = {}
    for i, each in ipairs(VIEWS) do
        -- PanelTemplates_SetTab finds them by these names
        local tab = CreateFrame("Button", "AuctionMagicPostedFrameTab" .. i, window, "PanelTabButtonTemplate")
        tab:SetID(i)
        tab:SetText(each.tab)
        -- the template draws the tab picked taller, its text lower: both alike here
        for _, part in ipairs({ "Left", "Middle", "Right" }) do
            local active, normal = tab[part .. "Active"], tab[part]
            if active and normal then active:SetHeight(normal:GetHeight()) end
        end
        tab.selectedTextY, tab.deselectedTextY = 2, 2
        if last then
            tab:SetPoint("LEFT", last, "RIGHT", 3, 0)
        else
            tab:SetPoint("TOPLEFT", window, "BOTTOMLEFT", TAB_LEFT, 2)
        end
        tab:SetScript("OnClick", function()
            PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
            SelectTab(i)
        end)
        window.TabButtons[i] = tab
        last = tab
    end
    PanelTemplates_SetNumTabs(window, #VIEWS)
    PanelTemplates_SetTab(window, 1)
end

-- the saved posts or purchases changed
function ns.RefreshPosted()
    ns.RefreshProfitBox()
    if window and window:IsShown() then Fill() end
end

-- the lowest prices changed
function ns.RefreshPostedPrices()
    if window and window:IsShown() then window.ScrollBox:ForEachFrame(PaintLowest) end
end

local function Header(text, justify, right)
    local header = window:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetText(text)
    header:SetJustifyH(justify)
    if right then
        header:SetPoint("TOPRIGHT", -right, -30)
    else
        header:SetPoint("TOPLEFT", 20, -30)
    end
    return header
end

local function Build()
    window = CreateFrame("Frame", "AuctionMagicPostedFrame", UIParent, "ButtonFrameTemplate")
    window:Hide()
    window:SetSize(WIDTH, TOP_HEIGHT + ROWS * ROW_HEIGHT + BOTTOM_HEIGHT)
    window:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
    window:SetFrameStrata("DIALOG")          -- over the auction house
    window:EnableMouse(true)
    -- the game's own window: a title bar, an inset for the list and a bar below it
    ButtonFrameTemplate_HidePortrait(window)
    local inset = window.Inset
    inset:ClearAllPoints()
    inset:SetPoint("TOPLEFT", window, "TOPLEFT", 9, 3 - TOP_HEIGHT)
    inset:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -5, BOTTOM_HEIGHT - 1)
    window.CloseButton:SetScript("OnClick", function() window:Hide() end)
    tinsert(UISpecialFrames, "AuctionMagicPostedFrame")     -- Esc closes it

    -- lined up with the row template
    Header("Item", "LEFT")
    window.PriceHeader = Header("Price each", "RIGHT", 249)      -- Fill moves it
    window.LowestHeader = Header("Lowest", "RIGHT", 321)         -- over the price; the arrow is right of it
    Header("Total", "RIGHT", 143)
    window.TimeHeader = Header("", "RIGHT", 27)      -- Fill names it

    local scrollBox = CreateFrame("Frame", nil, inset, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -TOP_HEIGHT)
    scrollBox:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -23, BOTTOM_HEIGHT)
    local bar = CreateFrame("EventFrame", nil, inset, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 4, -2)
    bar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 4, 2)
    local layout = CreateScrollBoxListLinearView()
    layout:SetElementInitializer("AuctionMagicPostedRowTemplate", InitRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, bar, layout)
    window.ScrollBox = scrollBox

    -- the footer, right. Sells: what is still up brings in if it all sells, and what sold
    -- did. Buys: what you spent.
    window.Totals = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    window.Totals:SetPoint("BOTTOMRIGHT", -27, 8)
    window.Totals:SetJustifyH("RIGHT")
    -- left: the profit so far, and faded what it becomes if all that is still up sells
    window.Earned = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    window.Earned:SetPoint("BOTTOMLEFT", 14, 8)
    window.Potential = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    window.Potential:SetPoint("LEFT", window.Earned, "RIGHT", 12, 0)
    window.Potential:SetAlpha(FADED)

    window.Empty = inset:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    window.Empty:SetPoint("TOP", 0, -16)

    BuildTabs()
    window.ShowRecord = ShowRecord           -- for KeyboardNavigator, as is TabButtons
    window:SetScript("OnShow", Fill)
end

local function Open()
    if not window then Build() end
    window:Show()
    -- KeyboardNavigator works this window from the keyboard; true: you opened it yourself
    EventRegistry:TriggerEvent("AuctionMagic.PostedOpened", window, true)
end

function ns.TogglePosted()
    if window and window:IsShown() then
        window:Hide()
    else
        Open()
    end
end

SLASH_AUCTIONMAGICPOSTED1 = "/amposted"
SlashCmdList.AUCTIONMAGICPOSTED = ns.TogglePosted

---------------------------------------------------------------------------
-- events

local HANDLERS = {
    AUCTION_HOUSE_SHOW = function()
        if window then window:Hide() end
    end,
    -- A post that is refused, or not confirmed, never gets here; the next one replaces it.
    AUCTION_HOUSE_AUCTION_CREATED = function(auctionID)
        if not pending then return end
        pending.time = time()
        pending.id = auctionID ~= 0 and auctionID or nil
        pending.expires = pending.hours and pending.time + pending.hours * 3600
        pending.hours = nil
        table.insert(AuctionMagicPosted, pending)
        pending = nil
        ns.RefreshPosted()
    end,
}

local events = CreateFrame("Frame")
for event in pairs(HANDLERS) do events:RegisterEvent(event) end
events:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
