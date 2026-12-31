-- Whether something may be asked of the auction house now. Everything that asks goes
-- through here for what all of them wait for, and adds only what is its own.
--
-- The game takes one request at a time, so they have an order. Each waits for those above
-- it, as far as said here, and never for one below, so no two can wait for each other:
--
--   1. buying (Window\Buyer.lua): waits for none of these
--   2. the list of your auctions, if a cancel needs it or the auction house just opened
--      (Sell\Sold.lua): only buying goes before it
--   3. the scan of a category (Window\Scan.lua): also waits a moment for a cancel. It never
--      runs along with buying: starting either stops the other
--   4. putting things up, and the prices for that (Sell\Post.lua). Posting.Busy() ends by
--      itself after a few seconds
--   5. the items you hunt (Hunter\Hunter.lua). Hunter.Busy() is only true while these may
--      be looked up, and each lookup ends with an answer or after a while without
--   6. the prices of what you have up (Sell\PostedPrices.lua, Owned\Lowest.lua) wait for
--      4 and 5; your list, now and then (Sell\Sold.lua), waits for 4
--   7. the lookups for the lists and the professions window (Window\Auto.lua): each time
--      they let 4 and 6 send first, but for the Lowest column, which has its own turn
--
-- Whether the auction house takes a request at this moment
-- (C_AuctionHouse.IsThrottledMessageSystemReady), each asks for itself, last of all.
--
-- Also here: how much of a sale the auction house that is open keeps.

local _, ns = ...

local Gate = {}
ns.Gate = Gate

local ITEM_PAGES = { "ItemBuyFrame", "CommoditiesBuyFrame" }

---------------------------------------------------------------------------
-- is the auction house open?

-- This file loads before all others that listen to these events, so they find it up to date.
local open = false
local cut = nil           -- what it keeps of a sale, in percent; nil until known
local PROBE = 2589        -- Linen Cloth, to tell the cut by
ns.OnEvents({
    PLAYER_LOGIN = function() C_Item.RequestLoadItemDataByID(PROBE) end,
    -- what crafting brings depends on the cut, so it is painted again
    AUCTION_HOUSE_SHOW = function()
        open, cut = true, nil
        ns.CraftPricesChanged()
    end,
    AUCTION_HOUSE_CLOSED = function()
        open, cut = false, nil
        ns.CraftPricesChanged()
    end,
})

-- as the game's events tell
function Gate.Open()
    return open
end

-- Is its window on the screen? That comes and goes a moment before or after the events.
function Gate.Shown()
    return AuctionHouseFrame ~= nil and AuctionHouseFrame:IsShown()
end

---------------------------------------------------------------------------
-- its cut
--
-- The game doesn't tell the cut, but the deposit gives it away: for 2 hours the houses of
-- the Alliance and the Horde take 5% of what a vendor pays, and 5% of a sale; the neutral
-- one, Blackwater, takes 25% and 15%. This works at any auctioneer, wherever it stands.

local USUAL = 5           -- also counts while the cut is not known, and away from the auction house
local CUTS = { [5] = 5, [25] = 15 }     -- by the deposit, both in percent
local SHORTEST = 1        -- the game's number for 2 hours
local UNITS = 20          -- of the cloth
local LEAST = 20          -- copper a vendor must pay, or the deposits are too close to tell

-- the cut that goes with this deposit for something a vendor pays so much for; nil if none does
local function CutBy(deposit, vendor)
    if not deposit or vendor < LEAST then return nil end
    for rate, percent in pairs(CUTS) do
        if math.abs(deposit - vendor * rate / 100) <= 1 then return percent end      -- it is rounded
    end
end

-- What a vendor pays by the game's data, which the deposit goes by, even if vendors refuse it.
local function SellPrice(item)
    return select(11, C_Item.GetItemInfo(item)) or 0
end

-- what the auction house keeps of a sale now, in percent
function ns.Cut()
    if open and not cut then
        cut = CutBy(C_AuctionHouse.CalculateCommodityDeposit(PROBE, SHORTEST, UNITS), SellPrice(PROBE) * UNITS)
    end
    return cut or USUAL
end

-- The same for what is being put up, told by its own deposit if that is enough; nil if
-- not known.
function ns.CutOf(location, units)
    local itemID, deposit = C_Item.GetItemID(location), nil
    if C_AuctionHouse.GetItemCommodityStatus(location) == Enum.ItemCommodityStatus.Commodity then
        deposit = C_AuctionHouse.CalculateCommodityDeposit(itemID, SHORTEST, units)
    else
        deposit = C_AuctionHouse.CalculateItemDeposit(location, SHORTEST, units)
    end
    local own = CutBy(deposit, SellPrice(C_Item.GetItemLink(location) or itemID) * units)
    if own then cut = own else ns.Cut() end
    return cut
end

-- What is left of a sale. The cut is rounded down to whole coppers. `percent`: that of the
-- house it was put up in; the usual one if not known.
function ns.AfterCut(copper, percent)
    return copper - math.floor(copper * (percent or USUAL) / 100)
end

---------------------------------------------------------------------------
-- may something be asked?

-- The buyer and the scan load later, so they are looked up at each call.
function Gate.NotBuying()
    return ns.Buyer.state == "idle" and not ns.Buyer.inFlight
end

-- neither buying nor scanning
function Gate.Free()
    return Gate.NotBuying() and not ns.Scan.Running()
end

-- For what runs in the background: not while an item is open to buy either, as a search
-- would replace its results.
function Gate.MayLookUp()
    if not (open and Gate.Shown() and Gate.Free()) then return false end
    for _, name in ipairs(ITEM_PAGES) do
        local page = AuctionHouseFrame[name]
        if page and page:IsShown() then return false end
    end
    return true
end
