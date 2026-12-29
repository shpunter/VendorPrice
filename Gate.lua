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
--   8. the background scan of categories (Window\Sweep.lua): once nothing waits for 7
--
-- Whether the auction house takes a request at this moment
-- (C_AuctionHouse.IsThrottledMessageSystemReady), each asks for itself, last of all.

local _, ns = ...

local Gate = {}
ns.Gate = Gate

local ITEM_PAGES = { "ItemBuyFrame", "CommoditiesBuyFrame" }

---------------------------------------------------------------------------
-- is the auction house open?

-- This file loads before all others that listen to these events, so they find it up to date.
local open = false
ns.OnEvents({
    AUCTION_HOUSE_SHOW = function() open = true end,
    AUCTION_HOUSE_CLOSED = function() open = false end,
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
