-- Puts bag items up for auction, one kind of item per click or key press: the game
-- takes no more from an addon. The Bag addon's "Auction all" button uses this.
--
-- The price is the lowest one at the auction house now, yours included, as in the
-- game's own Sell tab; the duration is the one last chosen there. Not put up: what
-- nobody else sells, as there is no price to go by, and what a vendor pays at least
-- as much for as is left after the auction house's cut.

local _, ns = ...
local Looks, Buyer, Scan = ns.Looks, ns.Buyer, ns.Scan

local Posting = {}
ns.Posting = Posting

local KEPT = 0.95         -- what the auction house's cut leaves of the price
local RENEW = 90          -- seconds until a price is looked up again
local TTL = 180           -- seconds a price may be used
local INTERVAL = 0.2      -- seconds between checks for something to look up
local TIMEOUT = 5         -- seconds to wait for an answer
local HOLD = 3            -- seconds other lookups wait, so that a press gets through
local REFUSED = 30        -- seconds an item is left out after the game refused it

local prices = {}         -- by key: { time, price = copper, or nil if none is for sale, failed? }
local wanted = {}         -- by key: the item key to look up
local current = nil       -- the lookup under way: { key, itemKey, sent, retried? }
local sent = {}           -- by item GUID: when it was put up; it leaves the bag a moment later
local refused = {}        -- by key: when
local posting = nil       -- what was put up last: { time, key, text }, until the game answers
local unconfirmed = nil   -- a post the game asks about: { commodity, location, duration, amount, price }
local holdUntil, resuming = 0, false
local atAuctionHouse = false

local function Recent(time, seconds)
    return time ~= nil and GetTime() - time < seconds
end

---------------------------------------------------------------------------
-- looking up prices

-- not while buying or scanning, nor while an item is open to buy
local function MayLookUp()
    local house = AuctionHouseFrame
    if not (atAuctionHouse and house and house:IsShown()) then return false end
    if Buyer.state ~= "idle" or Buyer.inFlight or Scan.Running() then return false end
    for _, name in ipairs({ "ItemBuyFrame", "CommoditiesBuyFrame" }) do
        if house[name] and house[name]:IsShown() then return false end
    end
    return true
end

local function Send(lookup)
    current = lookup
    lookup.sent = GetTime()
    C_AuctionHouse.SendSearchQuery(lookup.itemKey, Looks.SORTS, false)
end

-- sends the next lookup, if there is one and it may be sent now; returns whether it did
local function Step()
    if current and Recent(current.sent, TIMEOUT) then return false end
    if not (current or next(wanted)) or not MayLookUp()
        or not C_AuctionHouse.IsThrottledMessageSystemReady() then return false end
    if current then                          -- no answer: try once more
        if not current.retried then
            current.retried = true
            Send(current)
            return true
        end
        prices[current.key] = { time = GetTime(), failed = true }
        current = nil
    end
    for key, itemKey in pairs(wanted) do
        if C_AuctionHouse.GetItemKeyInfo(itemKey) then   -- else the game is still loading it
            wanted[key] = nil
            Send({ key = key, itemKey = itemKey })
            return true
        end
    end
    return false
end

-- The background lookups (Auto.lua) ask before each one. True: they wait, until the
-- auction house is ready again, or for the end of the hold.
function Posting.TakeTurn()
    if Step() then return true end
    local left = holdUntil - GetTime()
    if left <= 0 or not atAuctionHouse then return false end
    if not resuming then
        resuming = true
        C_Timer.After(left + 0.05, function()
            resuming = false
            ns.Auto.OnThrottleReady()
        end)
    end
    return true
end

-- Results came, for this or for something else that searched. Only a lookup of ours
-- surely starts with the cheapest, so others count only if all results are there.
local function Keep(key, full, count, priceAt)
    local ours = current and current.key == key
    if not (ours or full) then return end
    local price
    for i = 1, count do
        local p = priceAt(i)
        if p and p > 0 and (not price or p < price) then price = p end
    end
    prices[key] = { time = GetTime(), price = price }
    wanted[key] = nil
    if ours then current = nil end
end

---------------------------------------------------------------------------
-- what can be put up

local function Judge(entry)
    if Recent(refused[entry.key], REFUSED) then return "refused" end
    local found = prices[entry.key]
    if not found or found.failed or not Recent(found.time, RENEW) then
        if not (found and found.failed and Recent(found.time, TIMEOUT))
            and not (current and current.key == entry.key) then
            wanted[entry.key] = entry.itemKey
        end
    end
    if not found or not Recent(found.time, TTL) then return "wait" end
    if found.failed then return "failed" end
    if not found.price then return "none" end
    entry.price = found.price
    if found.price * KEPT <= (ns.VendorPrice(entry.link) or 0) then return "vendor" end
    return "ready"
end

-- The items in these slots ({ { bag, slot }, ... }) that can be auctioned, in order,
-- the stacks of one item together. Looks up the prices that are missing or old.
--   { link, quantity, price?, state, ... }, state one of:
--   ready, wait (for its price), failed (no answer), none (nobody sells it),
--   vendor (a vendor pays more), refused (by the game, a moment ago)
function AuctionMagic_PostList(slots)
    local list, byKey = {}, {}
    if not atAuctionHouse then return list end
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
                    location = location, first = info.stackCount, quantity = 0, guids = {},
                }
                byKey[key] = entry
                list[#list + 1] = entry
                entry.state = status == Enum.ItemCommodityStatus.Unknown and "wait" or Judge(entry)
            end
            entry.quantity = entry.quantity + info.stackCount
            entry.guids[#entry.guids + 1] = guid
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
-- Anything else goes one stack at a time.
local function Amount(entry)
    local available = C_AuctionHouse.GetAvailablePostCount(entry.location)
    if entry.commodity and available <= entry.quantity then return available, true end
    return math.min(entry.first, available), false
end

local function PutUp(entry)
    local amount, all = Amount(entry)
    if amount < 1 then
        refused[entry.key] = GetTime()
        return "The game doesn't let you auction " .. entry.link .. " now."
    end
    local duration = tonumber(GetCVar("auctionHouseDurationDropdown")) or 2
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
    for i, guid in ipairs(entry.guids) do
        if all or i == 1 then sent[guid] = GetTime() end
    end
    local asks
    if entry.commodity then
        asks = C_AuctionHouse.PostCommodity(entry.location, duration, amount, entry.price)
    else
        asks = C_AuctionHouse.PostItem(entry.location, duration, amount, nil, entry.price)
    end
    unconfirmed = asks and { entry.commodity, entry.location, duration, amount, entry.price } or nil
end

-- Puts up the next item of these slots; call it from a click or key press only.
-- Returns the reason if nothing was put up.
function AuctionMagic_PostNext(slots)
    if not atAuctionHouse then return "Open the auction house first." end
    AuctionMagic_PostSoon()
    local waiting, skipped = false, false
    for _, entry in ipairs(AuctionMagic_PostList(slots)) do
        if entry.state == "ready" then
            if (posting and Recent(posting.time, TIMEOUT))
                or not C_AuctionHouse.IsThrottledMessageSystemReady() then
                return "The auction house is busy. Try again in a moment."
            end
            return PutUp(entry)
        elseif entry.state == "wait" then
            waiting = true
        else
            skipped = true
        end
    end
    if waiting then
        return MayLookUp() and "Still looking up prices. Try again in a moment."
            or "Prices can't be looked up during a scan or while you buy."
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
    AUCTION_HOUSE_SHOW = function() atAuctionHouse = true end,
    AUCTION_HOUSE_CLOSED = function()
        atAuctionHouse = false
        wipe(prices)
        wipe(wanted)
        wipe(sent)
        wipe(refused)
        current, posting, unconfirmed = nil, nil, nil
    end,
    AUCTION_HOUSE_AUCTION_CREATED = function()
        if posting then ns.Print(posting.text) end
        posting = nil
    end,
    AUCTION_HOUSE_POST_ERROR = Refused,
    AUCTION_HOUSE_SHOW_ERROR = Refused,
    COMMODITY_SEARCH_RESULTS_UPDATED = function(itemID)
        if not itemID then return end
        Keep(itemID, C_AuctionHouse.HasFullCommoditySearchResults(itemID),
            C_AuctionHouse.GetNumCommoditySearchResults(itemID), function(i)
                local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
                return info and info.unitPrice
            end)
    end,
    ITEM_SEARCH_RESULTS_UPDATED = function(itemKey)
        if not (itemKey and itemKey.itemID) then return end
        Keep(Looks.KeyID(itemKey), C_AuctionHouse.HasFullItemSearchResults(itemKey),
            C_AuctionHouse.GetNumItemSearchResults(itemKey), function(i)
                local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
                return info and info.buyoutAmount    -- none if it only takes bids
            end)
    end,
}

local frame = CreateFrame("Frame")
for event in pairs(HANDLERS) do frame:RegisterEvent(event) end
frame:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
local elapsed = 0
frame:SetScript("OnUpdate", function(_, passed)
    elapsed = elapsed + passed
    if elapsed < INTERVAL then return end
    elapsed = 0
    if atAuctionHouse then Step() end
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
