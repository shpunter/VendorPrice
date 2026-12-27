-- Looks up the lowest price at the auction house now, yours included, of everything you
-- have up, for the "Lowest" column of the "Sells" list (Posted.lua). It does so each time
-- the auction house opens, one item at a time, and for an item you put up after that.
-- The prices are kept until you log out, so the list shows them anywhere.

local _, ns = ...
local Looks, Posting = ns.Looks, ns.Posting

local PostedPrices = {}
ns.PostedPrices = PostedPrices

local INTERVAL = 0.2      -- seconds between checks for something to look up

local prices = {}         -- by key: { time, price = copper, or nil if none is for sale, failed? }
local keys = setmetatable({}, { __mode = "k" })     -- by post: its item's key in `prices`
local since = 0           -- prices from before this are looked up again
local todo = false        -- may there be something to look up?
local atAuctionHouse = false

---------------------------------------------------------------------------
-- looking them up (Lookup.lua)

-- is this price from before the visit, or from before the item was put up?
local function Old(found, post)
    return found.time < math.max(since, GetTime() - (time() - post.time))
end

-- The next item whose price is missing or old. The game's list of your auctions has the
-- exact item of each post; Sold.lua asks for it, and notes which auction is whose.
local function NextLookup()
    local itemKeys, loading = {}, false
    for _, auction in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
        itemKeys[auction.auctionID] = auction.itemKey
    end
    for _, post in ipairs(ns.MyPosts()) do
        local itemKey = not post.state and post.id and itemKeys[post.id]
        if itemKey then
            local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
            if not info then
                loading = true               -- the game is still loading the item
            else
                -- commodities go by item ID, as their results do
                local key = info.isCommodity and itemKey.itemID or Looks.KeyID(itemKey)
                keys[post] = key
                if not prices[key] or Old(prices[key], post) then
                    return { key = key, itemKey = itemKey }
                end
            end
        end
    end
    todo = loading
end

local function Changed()
    ns.RefreshPostedPrices()
end

local lookup = ns.NewLookup({
    prices = prices,
    HasMore = function() return todo end,
    -- not while buying, scanning or putting things up, nor while an item is open to buy
    MayLookUp = function() return Posting.MayLookUp() and not Posting.Busy() end,
    Next = NextLookup,
    OnFound = Changed,
    OnFailed = Changed,
})

-- The background lookups (Auto.lua) ask before each one. True: one of ours was sent.
function PostedPrices.TakeTurn()
    return atAuctionHouse and lookup.Step()
end

---------------------------------------------------------------------------
-- for the list

-- What was found for a post: { time, price?, failed? }, or nil. Before the game's list
-- told its key, only a commodity can be found, as those go by item ID.
function PostedPrices.Get(post)
    return prices[keys[post] or ns.ToItemID(post.link)]
end

-- may prices still come?
function PostedPrices.Active()
    return atAuctionHouse
end

---------------------------------------------------------------------------
-- events

local HANDLERS = {
    AUCTION_HOUSE_SHOW = function()
        atAuctionHouse, since, todo = true, GetTime(), true
    end,
    AUCTION_HOUSE_CLOSED = function()
        atAuctionHouse, todo, lookup.current = false, false, nil
        ns.RefreshPostedPrices()
    end,
    OWNED_AUCTIONS_UPDATED = function() todo = true end,
    COMMODITY_SEARCH_RESULTS_UPDATED = lookup.CommodityResults,
    COMMODITY_SEARCH_RESULTS_ADDED = lookup.CommodityResults,
    ITEM_SEARCH_RESULTS_UPDATED = lookup.ItemResults,
    ITEM_SEARCH_RESULTS_ADDED = lookup.ItemResults,
}

local frame = CreateFrame("Frame")
for event in pairs(HANDLERS) do frame:RegisterEvent(event) end
frame:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
local elapsed = 0
frame:SetScript("OnUpdate", function(_, passed)
    elapsed = elapsed + passed
    if elapsed < INTERVAL then return end
    elapsed = 0
    if atAuctionHouse then lookup.Step() end
end)
