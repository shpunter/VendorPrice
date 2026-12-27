-- Adds a "Lowest" column to your own auctions (the All Auctions list of the
-- Auctions tab): the lowest buyout for one of that item at the auction house now,
-- yours included, and how far that is from your own price for one. Green arrow up:
-- it is higher now than your price. Red arrow down: it is lower.
--
-- The prices are looked up one item at a time, each time the list is shown, its
-- refresh button is clicked or you cancel an auction. Purchases and scans go first.

local _, ns = ...
local Looks, Buyer, Scan = ns.Looks, ns.Buyer, ns.Scan

local COLUMN_TITLE = "Lowest"
local COLUMN_WIDTH = 146
local INTERVAL = 0.2      -- seconds between checks for something to look up
local CANCEL_WAIT = 2     -- seconds without lookups after a cancel, so the next one isn't held up

local lowest = {}         -- by Key: { time, price = copper, or nil if none is for sale, failed? }
local cells = setmetatable({}, { __mode = "k" })
local since = 0           -- prices from before this are looked up again
local holdUntil = 0
local todo = false        -- may there be something to look up?

-- Commodities go by item ID, as their results do; the rest by item key.
-- nil while the game is still loading the item.
local function Key(itemKey)
    local info = itemKey and C_AuctionHouse.GetItemKeyInfo(itemKey)
    if not info then return nil end
    return info.isCommodity and itemKey.itemID or Looks.KeyID(itemKey)
end

---------------------------------------------------------------------------
-- one cell (template in Lowest.xml)

AuctionMagicLowestCellMixin = CreateFromMixins(TableBuilderCellMixin)

function AuctionMagicLowestCellMixin:Init(owner) end

function AuctionMagicLowestCellMixin:Populate(rowData)
    cells[self] = true
    self.auction = rowData
    self:Paint()
end

-- Your price for one. An auction still up has it as its buyout; a sold one has what
-- the whole stack brings in. nil if it only takes bids.
local function OwnPrice(auction)
    if auction.status ~= Enum.AuctionStatus.Sold then return auction.buyoutAmount end
    local amount = auction.buyoutAmount or auction.bidAmount
    return amount and math.floor(amount / math.max(auction.quantity or 1, 1) + 0.5)
end

-- the arrow and the difference; nothing if there is none
function AuctionMagicLowestCellMixin:ShowChange(change)
    local changed = change ~= nil and change ~= 0
    self.Arrow:SetShown(changed)
    self.Change:SetShown(changed)
    if not changed then return end
    local copper = math.abs(change)
    if copper >= 10000 then copper = math.floor(copper / 100) * 100 end   -- so it fits
    self.Change:SetText(ns.Money(copper))
    if change > 0 then
        self.Arrow:SetTexCoord(0, 1, 0, 1)
        self.Arrow:SetVertexColor(0.1, 1, 0.1)
        self.Change:SetTextColor(0.1, 1, 0.1)
    else
        self.Arrow:SetTexCoord(0, 1, 1, 0)       -- upside down
        self.Arrow:SetVertexColor(1, 0.25, 0.25)
        self.Change:SetTextColor(1, 0.25, 0.25)
    end
end

-- `found`: what the lookup noted, or nil while there is no answer; `own`: your price for
-- one, or nil. The list of what you put up (Sell\Posted.lua) uses this too.
function AuctionMagicLowestCellMixin:ShowPrice(found, own)
    self:ShowChange(nil)
    if not found then return self.Text:SetText("|cff808080...|r") end
    if not found.price then
        return self.Text:SetText(found.failed and "|cff808080?|r" or "|cff808080-|r")
    end
    self.Text:SetText(ns.Money(found.price))
    self:ShowChange(own and found.price - own)
end

function AuctionMagicLowestCellMixin:Paint()
    local auction = self.auction
    if not auction then
        self:ShowChange(nil)
        return self.Text:SetText("")
    end
    local key = Key(auction.itemKey)
    self:ShowPrice(key and lowest[key], OwnPrice(auction))
end

local function Repaint()
    for cell in pairs(cells) do
        if cell:IsVisible() then cell:Paint() end
    end
end

---------------------------------------------------------------------------
-- looking them up (Lookup.lua)

-- the next item whose price is missing or old
local function NextLookup()
    local loading = false
    for _, auction in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
        local key = Key(auction.itemKey)
        if not key then
            loading = true
        elseif not lowest[key] or lowest[key].time < since then
            return { key = key, itemKey = auction.itemKey }
        end
    end
    todo = loading
end

local lookup = ns.NewLookup({
    prices = lowest,
    HasMore = function() return todo end,
    MayLookUp = function()
        return GetTime() >= holdUntil
            and Buyer.state == "idle" and not Buyer.inFlight and not Scan.Running()
    end,
    Next = NextLookup,
    timeSent = true,
    OnFound = Repaint,
    OnFailed = Repaint,
})

-- the prices shown stay until the new ones come
local function LookUpAgain()
    since, todo = GetTime(), true
end

local HANDLERS = {
    COMMODITY_SEARCH_RESULTS_UPDATED = lookup.CommodityResults,
    COMMODITY_SEARCH_RESULTS_ADDED = lookup.CommodityResults,
    ITEM_SEARCH_RESULTS_UPDATED = lookup.ItemResults,
    ITEM_SEARCH_RESULTS_ADDED = lookup.ItemResults,
    OWNED_AUCTIONS_UPDATED = function() todo = true end,
    AUCTION_CANCELED = function()
        LookUpAgain()
        holdUntil = GetTime() + CANCEL_WAIT
    end,
    AUCTION_HOUSE_CLOSED = function()
        wipe(lowest)
        lookup.current = nil
    end,
}

---------------------------------------------------------------------------
-- the column

local function AddColumn(tableBuilder, owner)
    local column = tableBuilder:AddColumn()
    column:ConstructHeader("BUTTON", "AuctionHouseTableHeaderStringTemplate", owner, COLUMN_TITLE)
    column:ConstructCells("FRAME", "AuctionMagicLowestCellTemplate", owner)
    column:SetFixedConstraints(COLUMN_WIDTH, 0)
    -- next to the buyout, before the time left
    local columns = tableBuilder.GetColumns and tableBuilder:GetColumns()
    if columns and #columns > 1 and columns[#columns] == column then
        table.insert(columns, #columns - 1, table.remove(columns))
    end
end

ns.OnAuctionHouseLoaded(function()
    local owner = AuctionHouseFrame and AuctionHouseFrame.AuctionsFrame
    local list = owner and owner.AllAuctionsList
    local layout = list and list.tableBuilderLayoutFunction
    if not layout then
        ns.Warn("couldn't find your auctions' columns; the Lowest column is off.")
        return
    end
    list:SetTableBuilderLayout(function(tableBuilder)
        layout(tableBuilder)
        AddColumn(tableBuilder, owner)
    end)

    -- a child of the list, so lookups are only sent while it is on screen
    local frame = CreateFrame("Frame", nil, list)
    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, passed)
        elapsed = elapsed + passed
        if elapsed < INTERVAL then return end
        elapsed = 0
        lookup.Step()
    end)
    frame:SetScript("OnShow", LookUpAgain)
    frame:SetScript("OnHide", function() lookup.current = nil end)
    frame:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
    for event in pairs(HANDLERS) do frame:RegisterEvent(event) end
    if frame:IsVisible() then LookUpAgain() end

    local refresh = list.RefreshFrame and list.RefreshFrame.RefreshButton
    if refresh then refresh:HookScript("OnClick", LookUpAgain) end
end)
