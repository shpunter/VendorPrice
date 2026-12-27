-- Looks up the lowest price of one item after the other at the auction house, for the
-- Lowest column (Owned\Lowest.lua), for posting (Sell\Post.lua) and for the list of what
-- you put up (Sell\PostedPrices.lua). They can be at it at once, so each makes a lookup of its own, with its own prices.

local _, ns = ...
-- from the files loaded before this one
local Looks = ns.Looks

local TIMEOUT = 5         -- seconds to wait for an answer

-- options:
--   prices      the table to fill, by key: { time, price = copper, or nil if none is for sale, failed? }
--               The key is the item ID for commodities, Looks.KeyID for the rest.
--   HasMore()   may there be something to look up?
--   MayLookUp() may a search be sent now? (whether the auction house is ready is checked here)
--   Next()      the next item to look up: { key, itemKey }, or nil
--   skipZero    true: prices of 0 don't count
--   timeSent    true: a price is as old as its search, not as its answer
--   OnFound(key), OnFailed(key)   called once a price is noted, or no answer came; optional
function ns.NewLookup(options)
    local prices = options.prices
    local lookup = {
        current = nil,    -- the one under way: { key, itemKey, sent, retried? }
    }

    local function Send(entry)
        lookup.current = entry
        entry.sent = GetTime()
        C_AuctionHouse.SendSearchQuery(entry.itemKey, Looks.SORTS, false)
    end

    -- sends the next search, if there is one and it may be sent now; returns whether it did
    function lookup.Step()
        local now, current = GetTime(), lookup.current
        if current and now - current.sent < TIMEOUT then return false end
        if not (current or options.HasMore()) or not options.MayLookUp()
            or not C_AuctionHouse.IsThrottledMessageSystemReady() then return false end
        if current then                      -- no answer: try once more
            if not current.retried then
                current.retried = true
                Send(current)
                return true
            end
            prices[current.key] = { time = now, failed = true }
            lookup.current = nil
            if options.OnFailed then options.OnFailed(current.key) end
        end
        local entry = options.Next()
        if not entry then return false end
        Send(entry)
        return true
    end

    -- Results came, for this or for something else that searched. Only a lookup of ours
    -- surely starts with the cheapest, so others count only if all results are there.
    local function Keep(key, full, count, priceAt)
        local current = lookup.current
        local ours = current and current.key == key
        if not (ours or full) then return end
        local price
        for i = 1, count do
            local p = priceAt(i)
            if p and not (options.skipZero and p <= 0) and (not price or p < price) then price = p end
        end
        prices[key] = { time = ours and options.timeSent and current.sent or GetTime(), price = price }
        if ours then lookup.current = nil end
        if options.OnFound then options.OnFound(key) end
    end

    -- for COMMODITY_SEARCH_RESULTS_UPDATED and _ADDED
    function lookup.CommodityResults(itemID)
        if not itemID then return end
        Keep(itemID, C_AuctionHouse.HasFullCommoditySearchResults(itemID),
            C_AuctionHouse.GetNumCommoditySearchResults(itemID), function(i)
                local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
                return info and info.unitPrice
            end)
    end

    -- for ITEM_SEARCH_RESULTS_UPDATED and _ADDED
    function lookup.ItemResults(itemKey)
        if not (itemKey and itemKey.itemID) then return end
        Keep(Looks.KeyID(itemKey), C_AuctionHouse.HasFullItemSearchResults(itemKey),
            C_AuctionHouse.GetNumItemSearchResults(itemKey), function(i)
                local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
                return info and info.buyoutAmount    -- none if it only takes bids
            end)
    end

    return lookup
end
