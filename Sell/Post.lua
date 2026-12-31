-- Puts bag items up for auction, one kind of item per click or key press: the game
-- takes no more from an addon. The Bag addon's "Auction all" and "Sell 5"
-- buttons use this.
--
-- The price is the lowest one at the auction house now, yours included, as in the
-- game's own Sell tab; the duration is always 2 hours. Not put up: what
-- nobody else sells, as there is no price to go by, and what a vendor pays at least
-- as much for as is left after the auction house's cut.

local _, ns = ...
local Looks, Gate = ns.Looks, ns.Gate

local Posting = {}
ns.Posting = Posting

local DURATION = 1        -- the game's number for its shortest duration, 2 hours
local RENEW = 90          -- seconds until a price is looked up again
local TTL = 180           -- seconds a price may be used
local INTERVAL = 0.2      -- seconds between checks for something to look up
local TIMEOUT = 5         -- seconds to wait for the answer to a post, and to try again after a failed lookup
local HOLD = 3            -- seconds other lookups wait, so that a press gets through
local REFUSED = 30        -- seconds an item is left out after the game refused it

local prices = {}         -- by key: { time, price = copper, or nil if none is for sale, failed? }
local wanted = {}         -- by key: the item key to look up
local sent = {}           -- by item GUID: when it was put up; it leaves the bag a moment later
local refused = {}        -- by key: when
local posting = nil       -- what was put up last: { time, key, text }, until the game answers
local unconfirmed = nil   -- a post the game asks about: { commodity, location, duration, amount, price }
local holdUntil, resuming = 0, false

local function Recent(time, seconds)
    return time ~= nil and GetTime() - time < seconds
end

---------------------------------------------------------------------------
-- looking up prices (Lookup.lua)

local lookup = ns.NewLookup({
    prices = prices,
    HasMore = function() return next(wanted) ~= nil end,
    MayLookUp = Gate.MayLookUp,
    Next = function()
        for key, itemKey in pairs(wanted) do
            if C_AuctionHouse.GetItemKeyInfo(itemKey) then   -- else the game is still loading it
                wanted[key] = nil
                return { key = key, itemKey = itemKey }
            end
        end
    end,
    skipZero = true,      -- a price of 0 is none to go by
    OnFound = function(key) wanted[key] = nil end,
})

-- is something being put up, or likely to be in a moment?
function Posting.Busy()
    return GetTime() < holdUntil or (posting ~= nil and Recent(posting.time, TIMEOUT))
end

-- The background lookups (Auto.lua) ask before each one. True: they wait, until the
-- auction house is ready again, or for the end of the hold.
function Posting.TakeTurn()
    if lookup.Step() then return true end
    local left = holdUntil - GetTime()
    if left <= 0 or not Gate.Open() then return false end
    if not resuming then
        resuming = true
        C_Timer.After(left + 0.05, function()
            resuming = false
            ns.Auto.OnThrottleReady()
        end)
    end
    return true
end

---------------------------------------------------------------------------
-- what can be put up

local function Judge(entry)
    if Recent(refused[entry.key], REFUSED) then return "refused" end
    local found = prices[entry.key]
    -- when a press is likely, a price that may still be used is not renewed: that would hold it up
    local fresh = GetTime() < holdUntil and TTL or RENEW
    if not found or found.failed or not Recent(found.time, fresh) then
        if not (found and found.failed and Recent(found.time, TIMEOUT))
            and not (lookup.current and lookup.current.key == entry.key) then
            wanted[entry.key] = entry.itemKey
        end
    end
    if not found or not Recent(found.time, TTL) then return "wait" end
    if found.failed then return "failed" end
    if not found.price then return "none" end
    entry.price = found.price
    if ns.AfterCut(found.price, ns.Cut()) <= (ns.VendorPrice(entry.link) or 0) then return "vendor" end
    return "ready"
end

-- The items in these slots ({ { bag, slot }, ... }) that can be auctioned, in order,
-- the stacks of one item together. Looks up the prices that are missing or old.
--   { link, quantity, price?, state, ... }, state one of:
--   ready, wait (for its price), failed (no answer), none (nobody sells it),
--   vendor (a vendor pays more), refused (by the game, a moment ago)
function AuctionMagic_PostList(slots)
    local list, byKey = {}, {}
    if not Gate.Open() then return list end
    for _, place in ipairs(slots) do
        local location = ItemLocation:CreateFromBagAndSlot(place[1], place[2])
        local info = C_Container.GetContainerItemInfo(place[1], place[2])
        local guid = info and C_Item.DoesItemExist(location) and C_Item.GetItemGUID(location)
        if guid and not info.isLocked and not Recent(sent[guid], TIMEOUT)
            and C_AuctionHouse.IsSellItemValid(location, false) then
            local status = C_AuctionHouse.GetItemCommodityStatus(location)
            local commodity = status == Enum.ItemCommodityStatus.Commodity
            local itemKey = C_AuctionHouse.GetItemKeyFromItem(location)
            local key = commodity and itemKey.itemID or Looks.KeyID(itemKey)
            local entry = byKey[key]
            if not entry then
                entry = {
                    key = key, itemKey = itemKey, commodity = commodity, link = info.hyperlink,
                    location = location, first = info.stackCount, quantity = 0, stacks = {},
                }
                byKey[key] = entry
                list[#list + 1] = entry
                entry.state = status == Enum.ItemCommodityStatus.Unknown and "wait" or Judge(entry)
            end
            entry.quantity = entry.quantity + info.stackCount
            entry.stacks[#entry.stacks + 1] = { guid = guid, count = info.stackCount, place = place }
        end
    end
    return list
end

-- lets other lookups wait a moment, as a press is likely to come
function AuctionMagic_PostSoon()
    holdUntil = GetTime() + HOLD
end

---------------------------------------------------------------------------
-- putting it up

-- How many to put up at once. All stacks of a commodity, unless there are more of it
-- than in the slots given: the game picks the stacks, and might take a protected one.
-- Anything else goes one stack at a time. Never more than `most`, if given.
-- Also returns the stacks it comes from, those used up with `whole` set.
local function Amount(entry, most)
    local available = C_AuctionHouse.GetAvailablePostCount(entry.location)
    local together = entry.commodity and available <= entry.quantity
    local amount = together and available or math.min(entry.first, available)
    amount = math.min(amount, most or amount)
    local taken, left = {}, amount
    for i, stack in ipairs(entry.stacks) do
        if left <= 0 or (i > 1 and not together) then break end
        stack.whole = stack.count <= left
        left = left - stack.count
        taken[i] = stack
    end
    return amount, taken
end

-- `taken`: the stacks it comes from, as Amount returns them
local function PutUp(entry, amount, taken, duration)
    if amount < 1 then
        refused[entry.key] = GetTime()
        return "The game doesn't let you auction " .. entry.link .. " now."
    end
    local deposit
    if entry.commodity then
        deposit = C_AuctionHouse.CalculateCommodityDeposit(entry.itemKey.itemID, duration, amount)
    else
        deposit = C_AuctionHouse.CalculateItemDeposit(entry.location, duration, amount)
    end
    if (deposit or 0) > GetMoney() then return "You can't afford the deposit." end

    -- noted first: the game may answer during the call
    posting = {
        time = GetTime(), key = entry.key,
        text = ("%dx %s put up at %s each."):format(amount, entry.link, ns.Money(entry.price)),
    }
    for _, stack in ipairs(taken) do
        if stack.whole then sent[stack.guid] = GetTime() end   -- the rest of a stack stays in the bag
    end
    local asks
    if entry.commodity then
        asks = C_AuctionHouse.PostCommodity(entry.location, duration, amount, entry.price)
    else
        asks = C_AuctionHouse.PostItem(entry.location, duration, amount, nil, entry.price)
    end
    unconfirmed = asks and { entry.commodity, entry.location, duration, amount, entry.price } or nil
end

-- may the next item be put up only once the game has answered?
local function MustWait()
    return ns.PuttingUpSeveral() or (posting ~= nil and Recent(posting.time, TIMEOUT))
        or not C_AuctionHouse.IsThrottledMessageSystemReady()
end

-- Puts up one of the commodity at `location` (Cut.lua); call it from a click or key press
-- only. Returns the reason if it was not put up.
function Posting.PutUpOne(location, price, duration)
    if not Gate.Open() then return "Open the auction house first." end
    AuctionMagic_PostSoon()
    if MustWait() then return "The auction house is busy. Try again in a moment." end
    local itemKey = C_AuctionHouse.GetItemKeyFromItem(location)
    return PutUp({
        key = itemKey.itemID, itemKey = itemKey, commodity = true, link = C_Item.GetItemLink(location),
        location = location, price = price,
    }, math.min(1, C_AuctionHouse.GetAvailablePostCount(location)), {}, duration)
end

-- Would a press now come too early, for what AuctionMagic_PostList returned? That is while
-- the last item is being put up, the auction house is busy, or prices are looked up.
function AuctionMagic_PostLoading(list)
    if posting and Recent(posting.time, TIMEOUT) then return true end
    local waiting = false
    for _, entry in ipairs(list) do
        if entry.state == "ready" then return MustWait() end
        waiting = waiting or entry.state == "wait"
    end
    return waiting and Gate.MayLookUp()
end

-- What AuctionMagic_PostNext would put up next, for what AuctionMagic_PostList returned:
-- the slots it comes from, as they were given to that. Empty if there is nothing.
function AuctionMagic_PostPreview(list, most)
    local places = {}
    for _, entry in ipairs(list) do
        if entry.state == "ready" then
            local _, taken = Amount(entry, most)
            for i, stack in ipairs(taken) do places[i] = stack.place end
            break
        end
    end
    return places
end

-- Puts up the next item of these slots, no more than `most` of it if given; call it from
-- a click or key press only.
-- Returns the reason if nothing was put up, and true if that is only for a moment.
function AuctionMagic_PostNext(slots, most)
    if not Gate.Open() then return "Open the auction house first." end
    AuctionMagic_PostSoon()
    local waiting, skipped = false, false
    for _, entry in ipairs(AuctionMagic_PostList(slots)) do
        if entry.state == "ready" then
            if MustWait() then return "The auction house is busy. Try again in a moment.", true end
            local amount, taken = Amount(entry, most)
            return PutUp(entry, amount, taken, DURATION)
        elseif entry.state == "wait" then
            waiting = true
        else
            skipped = true
        end
    end
    if waiting then
        if Gate.MayLookUp() then return "Still looking up prices. Try again in a moment.", true end
        return "Prices can't be looked up during a scan or while you buy."
    end
    return skipped and "Nothing left to auction at a good price." or "Nothing left to auction."
end

---------------------------------------------------------------------------
-- events

local function Refused()
    if not posting then return end
    if Recent(posting.time, TIMEOUT) then
        refused[posting.key] = GetTime()
        wipe(sent)
    end
    posting, unconfirmed = nil, nil
end

local HANDLERS = {
    AUCTION_HOUSE_CLOSED = function()
        wipe(prices)
        wipe(wanted)
        wipe(sent)
        wipe(refused)
        lookup.current, posting, unconfirmed = nil, nil, nil
    end,
    AUCTION_HOUSE_AUCTION_CREATED = function()
        if posting then ns.Print(posting.text) end
        posting = nil
    end,
    AUCTION_HOUSE_POST_ERROR = Refused,
    AUCTION_HOUSE_SHOW_ERROR = Refused,
    COMMODITY_SEARCH_RESULTS_UPDATED = lookup.CommodityResults,
    ITEM_SEARCH_RESULTS_UPDATED = lookup.ItemResults,
}

local frame = ns.OnEvents(HANDLERS)
ns.Every(frame, INTERVAL, function()
    if Gate.Open() then lookup.Step() end
end)

-- The game may ask whether you are sure. Its question confirms only what its own Sell
-- tab put up, so ours is confirmed along with it. Whatever is put up next, there or
-- here, takes its place.
ns.OnAuctionHouseLoaded(function()
    local sell = AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellFrame
    if not (sell and sell.ConfirmPost) then return end
    hooksecurefunc(sell, "ConfirmPost", function()
        local post = unconfirmed
        unconfirmed = nil
        if not post then return end
        if posting then posting.time = GetTime() end
        if post[1] then
            C_AuctionHouse.ConfirmPostCommodity(post[2], post[3], post[4], post[5])
        else
            C_AuctionHouse.ConfirmPostItem(post[2], post[3], post[4], nil, post[5])
        end
    end)
    local function Forget() unconfirmed = nil end
    hooksecurefunc(C_AuctionHouse, "PostCommodity", Forget)
    hooksecurefunc(C_AuctionHouse, "PostItem", Forget)
end)
