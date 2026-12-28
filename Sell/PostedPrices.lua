-- Looks up the lowest price at the auction house now, yours included, of everything you
-- have up, and how many others offer for less or the same, for the "Sells" list (Posted.lua);
-- then of what you sold last. It does so each time
-- the auction house opens, one item at a time, and for an item you put up after that.
-- The prices are kept until you log out, so the list shows them anywhere.

local _, ns = ...
local Looks, Posting = ns.Looks, ns.Posting

local PostedPrices = {}
ns.PostedPrices = PostedPrices

local INTERVAL = 0.2      -- seconds between checks for something to look up
local MAX_SOLD = 30       -- different items sold that are looked up, the latest first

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

-- The exact item of a post, or nil if not known. The game's list of your auctions has it;
-- Sold.lua asks for that, and notes which auction is whose. It is kept with the post, as a
-- sold auction leaves the list.
local function ItemKey(post, listed)
    local itemKey = post.id and listed[post.id]
    if itemKey then post.itemKey = itemKey end
    if itemKey or not post.state then return itemKey end
    if post.itemKey then return post.itemKey end
    -- sold before that was kept: the item ID is enough for a commodity only (see Key)
    local itemID = ns.ToItemID(post.link)
    return itemID and C_AuctionHouse.MakeItemKey(itemID), true
end

-- Returns a post's key in `prices` and its item, or nil if not known; third: true while
-- the game is still loading the item.
local function Key(post, listed)
    local itemKey, guessed = ItemKey(post, listed)
    if not itemKey then return nil end
    local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
    if not info then return nil, nil, true end
    -- commodities go by item ID, as their results do
    if info.isCommodity then return itemKey.itemID, itemKey end
    -- other items differ in level and suffix, so their prices would not compare
    if guessed then return nil end
    return Looks.KeyID(itemKey), itemKey
end

-- the next item whose price is missing or old: first of what is up, then of what sold
local function NextLookup()
    local listed, loading = {}, false
    for _, auction in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
        listed[auction.auctionID] = auction.itemKey
    end
    local posts = ns.MyPosts()

    local function Check(post)
        local key, itemKey, waits = Key(post, listed)
        loading = loading or waits or false
        if not key then return nil end
        keys[post] = key
        if not prices[key] or Old(prices[key], post) then return { key = key, itemKey = itemKey } end
        return nil, key
    end

    for _, post in ipairs(posts) do
        local entry = not post.state and Check(post)
        if entry then return entry end
    end
    local seen, count = {}, 0
    for i = #posts, 1, -1 do
        if posts[i].state == "sold" then
            local entry, key = Check(posts[i])
            if entry then return entry end
            if key and not seen[key] then
                seen[key], count = true, count + 1
                if count >= MAX_SOLD then break end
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
    keepOffers = true,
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

-- How many units others offer for less than a post's price, and how many for the same;
-- nil if not known. Third and fourth: true if there may be more of them, as the game had
-- not sent all offers.
function PostedPrices.Rivals(post)
    local found = PostedPrices.Get(post)
    local offers = found and found.offers
    if not offers or not post.price or post.bid then return nil end
    local cheaper, same, highest = 0, 0, 0
    for _, offer in ipairs(offers) do
        local units = math.max(offer.quantity - offer.own, 0)
        if offer.price < post.price then
            cheaper = cheaper + units
        elseif offer.price == post.price then
            same = same + units
        end
        highest = math.max(highest, offer.price)
    end
    return cheaper, same, not found.full and highest < post.price, not found.full and highest <= post.price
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
