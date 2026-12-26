-- Adds a "Lowest" column to your own auctions (the All Auctions list of the
-- Auctions tab): the lowest buyout for one of that item at the auction house now,
-- yours included. Green: nobody is cheaper than you. Red: somebody is.
--
-- The prices are looked up one item at a time, each time the list is shown, its
-- refresh button is clicked or you cancel an auction. Purchases and scans go first.

local _, ns = ...
local Looks, Buyer, Scan = ns.Looks, ns.Buyer, ns.Scan

local COLUMN_TITLE = "Lowest"
local COLUMN_WIDTH = 100
local INTERVAL = 0.2      -- seconds between checks for something to look up
local TIMEOUT = 5         -- seconds to wait for an answer
local CANCEL_WAIT = 2     -- seconds without lookups after a cancel, so the next one isn't held up

local lowest = {}         -- by Key: { time, price = copper, or nil if none is for sale, failed? }
local cells = setmetatable({}, { __mode = "k" })
local current = nil       -- the lookup under way: { key, itemKey, sent, retried? }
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

function AuctionMagicLowestCellMixin:Paint()
    local auction = self.auction
    if not auction then return self.Text:SetText("") end
    local key = Key(auction.itemKey)
    local found = key and lowest[key]
    if not found then return self.Text:SetText("|cff808080...|r") end
    if not found.price then
        return self.Text:SetText(found.failed and "|cff808080?|r" or "|cff808080-|r")
    end
    local text = ns.Money(found.price)
    -- a sold auction's amount is what you get for the stack, so it can't be compared
    if auction.status ~= Enum.AuctionStatus.Sold and auction.buyoutAmount then
        local color = found.price < auction.buyoutAmount and "|cffff4040" or "|cff1aff1a"
        text = color .. text .. "|r"
    end
    self.Text:SetText(text)
end

local function Repaint()
    for cell in pairs(cells) do
        if cell:IsVisible() then cell:Paint() end
    end
end

---------------------------------------------------------------------------
-- looking them up

local function Send(lookup)
    current = lookup
    lookup.sent = GetTime()
    C_AuctionHouse.SendSearchQuery(lookup.itemKey, Looks.SORTS, false)
end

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

local function Step()
    local now = GetTime()
    if current and now - current.sent <= TIMEOUT then return end
    if not (current or todo) or now < holdUntil then return end
    if Buyer.state ~= "idle" or Buyer.inFlight or Scan.Running()
        or not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
    if current then                          -- no answer: try once more
        if not current.retried then
            current.retried = true
            return Send(current)
        end
        lowest[current.key] = { time = now, failed = true }
        current = nil
        Repaint()
    end
    local lookup = NextLookup()
    if lookup then Send(lookup) end
end

-- Results came, for this or for something else that searched. Only a lookup of ours
-- surely starts with the cheapest, so others count only if all results are there.
local function Keep(key, full, count, priceAt)
    local ours = current and current.key == key
    if not (ours or full) then return end
    local price
    for i = 1, count do
        local p = priceAt(i)
        if p and (not price or p < price) then price = p end
    end
    lowest[key] = { time = ours and current.sent or GetTime(), price = price }
    if ours then current = nil end
    Repaint()
end

local function CommodityResults(itemID)
    if not itemID then return end
    Keep(itemID, C_AuctionHouse.HasFullCommoditySearchResults(itemID),
        C_AuctionHouse.GetNumCommoditySearchResults(itemID), function(i)
            local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
            return info and info.unitPrice
        end)
end

local function ItemResults(itemKey)
    if not (itemKey and itemKey.itemID) then return end
    Keep(Looks.KeyID(itemKey), C_AuctionHouse.HasFullItemSearchResults(itemKey),
        C_AuctionHouse.GetNumItemSearchResults(itemKey), function(i)
            local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
            return info and info.buyoutAmount    -- none if it only takes bids
        end)
end

-- the prices shown stay until the new ones come
local function LookUpAgain()
    since, todo = GetTime(), true
end

local HANDLERS = {
    COMMODITY_SEARCH_RESULTS_UPDATED = CommodityResults,
    COMMODITY_SEARCH_RESULTS_ADDED = CommodityResults,
    ITEM_SEARCH_RESULTS_UPDATED = ItemResults,
    ITEM_SEARCH_RESULTS_ADDED = ItemResults,
    OWNED_AUCTIONS_UPDATED = function() todo = true end,
    AUCTION_CANCELED = function()
        LookUpAgain()
        holdUntil = GetTime() + CANCEL_WAIT
    end,
    AUCTION_HOUSE_CLOSED = function()
        wipe(lowest)
        current = nil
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
        Step()
    end)
    frame:SetScript("OnShow", LookUpAgain)
    frame:SetScript("OnHide", function() current = nil end)
    frame:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
    for event in pairs(HANDLERS) do frame:RegisterEvent(event) end
    if frame:IsVisible() then LookUpAgain() end

    local refresh = list.RefreshFrame and list.RefreshFrame.RefreshButton
    if refresh then refresh:HookScript("OnClick", LookUpAgain) end
end)
