-- The items you hunt: chosen by hand at the auction house, whatever they are worth. Their
-- auctions are looked up when you add them, when the Hunter window (Hunter\Window.lua)
-- opens for the first time in a visit, and when you press its update button; only
-- theirs. They are bought through the buyer of the Auction Magic window (Buyer.lua).

local _, ns = ...
local Looks, Buyer, Gate = ns.Looks, ns.Buyer, ns.Gate

local TIMEOUT = 5         -- seconds to wait for an answer
local MAX_TIERS = 9       -- entries shown and bought from per item: the cheapest, as many as fit in its list
local MAX_LOADED = 500    -- entries loaded per item at most, to find those
local BOUGHT_DELAY = 1    -- seconds from a purchase to the lookup: until then it is still listed
local TYPE_DELAY = 0.5    -- seconds from typing a quantity to the lookup it needs
local PAUSE = 1           -- seconds after a purchase until a press starts another

-- Saved per account, in the order added: { itemID, itemLevel, itemSuffix,
-- battlePetSpeciesID, want = units to buy, sweet = the price for one you would like to
-- pay, in copper; nil: none }. Always read it through the global: the
-- saved copy replaces this table when it loads.
AuctionMagicHunted = AuctionMagicHunted or {}

local Hunter = {}
ns.Hunter = Hunter

-- What is known of each in this visit, by the saved record:
--   tiers      { { unit, quantity, own, auctionID?, taken? }, ... }, the cheapest first,
--              MAX_TIERS at most; nil: not looked up
--   nextUnit   the price that follows the last of them; nil: none known
--   available  units for sale; full: did all of them load?
--   time       when they were looked up
--   due        when to look them up (again); nil: no need
--   wait       bought or changed since: no more buying before the lookup
--   failed     no answer came
local states = {}
local current = nil       -- the lookup under way: { hunt, sent, retried? }

function Hunter.List()
    return AuctionMagicHunted
end

function Hunter.State(hunt)
    states[hunt] = states[hunt] or {}
    return states[hunt]
end

local function ItemKey(hunt)
    return C_AuctionHouse.MakeItemKey(hunt.itemID, hunt.itemLevel, hunt.itemSuffix, hunt.battlePetSpeciesID)
end

-- its name, icon, quality and whether it is a commodity; nil while the game loads it
function Hunter.Info(hunt)
    return C_AuctionHouse.GetItemKeyInfo(ItemKey(hunt))
end

---------------------------------------------------------------------------
-- the list

function Hunter.Find(itemKey)
    local id = Looks.KeyID(itemKey)
    for i, hunt in ipairs(AuctionMagicHunted) do
        if Looks.KeyID(hunt) == id then return hunt, i end
    end
end

-- is it hunted, whatever its level?
function Hunter.HasItem(itemID)
    for _, hunt in ipairs(AuctionMagicHunted) do
        if hunt.itemID == itemID then return true end
    end
    return false
end

function Hunter.Add(itemKey)
    if Hunter.Find(itemKey) then return end
    local hunt = {
        itemID = itemKey.itemID, itemLevel = itemKey.itemLevel or 0, itemSuffix = itemKey.itemSuffix or 0,
        battlePetSpeciesID = itemKey.battlePetSpeciesID or 0, want = 1,
    }
    table.insert(AuctionMagicHunted, hunt)
    Hunter.State(hunt).due = 0
    ns.HunterListChanged(true)
end

-- the purchase under way, if it is of an item hunted
function Hunter.Buying()
    local entry = Buyer.state ~= "idle" and Buyer.queue[1]
    return entry and entry.hunt and entry or nil
end

function Hunter.Remove(hunt)
    local entry = Hunter.Buying()
    if entry and entry.hunt == hunt then Buyer.Stop() end
    for i, each in ipairs(AuctionMagicHunted) do
        if each == hunt then table.remove(AuctionMagicHunted, i) break end
    end
    states[hunt] = nil
    if current and current.hunt == hunt then current = nil end
    ns.HunterListChanged()
end

---------------------------------------------------------------------------
-- what buying takes

-- Units that can be bought of those wanted, their cost, and the entries used. The
-- entries bought from are marked `taken`. A commodity is sold by the unit, the
-- cheapest first; anything else a whole auction at a time.
function Hunter.Plan(hunt)
    local tiers, info = Hunter.State(hunt).tiers, Hunter.Info(hunt)
    local units, cost, used = 0, 0, {}
    if not (tiers and info) then return 0, 0, used end
    for _, tier in ipairs(tiers) do
        local free, left = tier.quantity - tier.own, hunt.want - units
        local take = info.isCommodity and math.min(free, left) or (free <= left and free or 0)
        tier.taken = take > 0
        if tier.taken then
            units, cost = units + take, cost + take * tier.unit
            used[#used + 1] = tier
        end
    end
    return units, cost, used
end

-- are more prices needed than were loaded?
local function Short(hunt)
    local state = Hunter.State(hunt)
    return state.tiers and not state.full and #state.tiers < MAX_TIERS and Hunter.Plan(hunt) < hunt.want
end

function Hunter.SetWant(hunt, want)
    hunt.want = want
    if Short(hunt) then Hunter.State(hunt).due = GetTime() + TYPE_DELAY end
    ns.HunterChanged()
end

-- the price for one you would like to pay; 0: none. It is only compared with, buying ignores it.
function Hunter.SetSweet(hunt, sweet)
    hunt.sweet = sweet > 0 and sweet or nil
    ns.HunterChanged()
end

---------------------------------------------------------------------------
-- looking them up

local function NextDue()
    for _, hunt in ipairs(AuctionMagicHunted) do
        local due = Hunter.State(hunt).due
        -- the game searches only for items it has loaded
        if due and due <= GetTime() and Hunter.Info(hunt) then return hunt end
    end
end

-- Not while buying or scanning. An item open at the auction house doesn't matter: these
-- lookups are asked for.
local function MayLookUp()
    return ns.HunterShown() and Gate.Free()
end

-- is there a lookup now? The background ones (Auto, Sweep, PostedPrices, Lowest) wait for it.
function Hunter.Busy()
    return MayLookUp() and (current ~= nil or NextDue() ~= nil)
end

-- Are its prices on their way? Without any that is so until an answer comes; with some,
-- only while lookups are really made, not while they wait for a scan or a purchase.
function Hunter.Loading(hunt)
    local state = Hunter.State(hunt)
    if not state.tiers then return not state.failed end
    return state.due ~= nil and Hunter.Busy()
end

-- lookups still to do
function Hunter.Left()
    local left = 0
    for _, hunt in ipairs(AuctionMagicHunted) do
        if Hunter.State(hunt).due then left = left + 1 end
    end
    return left
end

-- look all of them up; missing = true: only those not looked up in this visit
function Hunter.Update(missing)
    for _, hunt in ipairs(AuctionMagicHunted) do
        local state = Hunter.State(hunt)
        if not (missing and state.tiers) then state.due, state.failed = state.due or 0, nil end
    end
    ns.HunterChanged()
    Hunter.Step()
end

local function Done()
    current = nil
    ns.HunterChanged()
    C_Timer.After(0, function()
        Hunter.Step()
        if not Hunter.Busy() then ns.Auto.Kick() end       -- the background lookups go on
    end)
end

local function Send(hunt, retried)
    current = { hunt = hunt, sent = GetTime(), retried = retried }
    C_AuctionHouse.SendSearchQuery(ItemKey(hunt), Looks.SORTS, true)
    ns.HunterChanged()                       -- the window shows that it is loading
end

-- sends the next search, if there is one and it may be sent now
function Hunter.Step()
    if current and GetTime() - current.sent < TIMEOUT then return end
    if not MayLookUp() or ns.Posting.Busy() or not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
    if current then
        if not current.retried then return Send(current.hunt, true) end
        local state = Hunter.State(current.hunt)
        state.due, state.wait, state.failed = nil, nil, true
        return Done()
    end
    local hunt = NextDue()
    if hunt then Send(hunt) end
end

-- Results came, for a lookup of ours or for something else that searched. Only ours surely
-- start with the cheapest, so others count only if all results are there.
-- `tierAt(i)` gives an entry, or nil if it can't be bought out.
local function Take(hunt, count, available, full, tierAt, RequestMore)
    local ours = current ~= nil and current.hunt == hunt
    if not (ours or full) then return end
    local tiers, units = {}, 0
    for i = 1, count do
        local tier = tierAt(i)
        if tier then
            tiers[#tiers + 1] = tier
            units = units + tier.quantity - tier.own
        end
    end
    if ours and not full and count < MAX_LOADED and #tiers < MAX_TIERS and units < hunt.want and not RequestMore() then
        current.sent = GetTime()             -- more results come
        return
    end
    table.sort(tiers, function(a, b) return a.unit < b.unit end)
    local state = Hunter.State(hunt)
    state.nextUnit = tiers[MAX_TIERS + 1] and tiers[MAX_TIERS + 1].unit
    for i = #tiers, MAX_TIERS + 1, -1 do tiers[i] = nil end
    state.tiers, state.available, state.full = tiers, available, full
    state.time, state.failed = time(), nil
    if ours then
        state.due, state.wait = nil, nil
        return Done()
    end
    ns.HunterChanged()
end

local function CommodityResults(itemID)
    for _, hunt in ipairs(AuctionMagicHunted) do
        local info = hunt.itemID == itemID and Hunter.Info(hunt)
        if info and info.isCommodity then
            return Take(hunt, C_AuctionHouse.GetNumCommoditySearchResults(itemID),
                C_AuctionHouse.GetCommoditySearchResultsQuantity(itemID),
                C_AuctionHouse.HasFullCommoditySearchResults(itemID), function(i)
                    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
                    return r and {
                        unit = r.unitPrice, quantity = r.quantity,
                        own = r.containsAccountItem and r.quantity or r.numOwnerItems or 0,
                    }
                end, function() return C_AuctionHouse.RequestMoreCommoditySearchResults(itemID) end)
        end
    end
end

local function ItemResults(itemKey)
    local hunt = itemKey and itemKey.itemID and Hunter.Find(itemKey)
    if not hunt then return end
    Take(hunt, C_AuctionHouse.GetNumItemSearchResults(itemKey),
        C_AuctionHouse.GetItemSearchResultsQuantity(itemKey),
        C_AuctionHouse.HasFullItemSearchResults(itemKey), function(i)
            local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
            if not (r and r.buyoutAmount) then return nil end       -- it only takes bids
            local quantity = r.quantity or 1
            return {
                unit = r.buyoutAmount, quantity = quantity, auctionID = r.auctionID,
                own = (r.containsOwnerItem or r.containsAccountItem) and quantity or 0,
            }
        end, function() return C_AuctionHouse.RequestMoreItemSearchResults(itemKey) end)
end

---------------------------------------------------------------------------
-- buying

-- Why the units wanted can't be bought now; nil if they can.
function Hunter.Obstacle(hunt)
    local state = Hunter.State(hunt)
    if Buyer.state ~= "idle" then return "Something else is being bought." end
    if Buyer.inFlight or state.wait then return "The last purchase is going through." end
    if not state.tiers then return "Its prices are not looked up yet." end
    local units, cost = Hunter.Plan(hunt)
    if units == 0 then
        if hunt.want == 0 then return "Type how many to buy." end
        return #state.tiers == 0 and "Nobody sells it now." or "No auction is that small, or all are yours."
    end
    if cost > Buyer.Money() then return "You don't have enough money, or your spending limit is too low." end
end

-- Call this only from a click: it already buys the first purchase, if that is ready.
-- A commodity takes one purchase; anything else one press per auction.
function Hunter.Buy(hunt)
    if Hunter.Obstacle(hunt) then return end
    -- a press too many must not buy the same again
    if Buyer.boughtAt and GetTime() - Buyer.boughtAt < PAUSE then return end
    local info, itemKey = Hunter.Info(hunt), ItemKey(hunt)
    local units, cost, used = Hunter.Plan(hunt)
    local list = {}
    local function Queue(quantity, price, auctionID)
        list[#list + 1] = {
            hunt = hunt, commodity = info.isCommodity, itemKey = itemKey, itemID = hunt.itemID,
            name = info.itemName, quantity = quantity, price = price, auctionID = auctionID,
        }
    end
    if info.isCommodity then
        Queue(units, cost)
    else
        for _, tier in ipairs(used) do Queue(tier.quantity, tier.unit * tier.quantity, tier.auctionID) end
    end
    Buyer.StartChosen(list)
end

-- the buyer found that prices changed, or a purchase failed: look them up again
function Hunter.Stale(entry)
    local state = states[entry.hunt]
    if state then state.due, state.wait = 0, true end
end

-- the buyer is done with a purchase, `bought` or not
function Hunter.Settled(entry, bought)
    local state = states[entry.hunt]
    if not state then return end             -- removed meanwhile
    state.due, state.wait = GetTime() + BOUGHT_DELAY, true
    if not (bought and state.tiers) then return end
    -- shown at once, until the lookup tells
    local tiers, left = {}, entry.quantity
    for _, tier in ipairs(state.tiers) do
        local take = 0
        if entry.auctionID then
            take = tier.auctionID == entry.auctionID and tier.quantity or 0
        elseif left > 0 then
            take = math.min(left, tier.quantity - tier.own)
            left = left - take
        end
        if tier.quantity > take then
            tiers[#tiers + 1] = {
                unit = tier.unit, quantity = tier.quantity - take, own = tier.own, auctionID = tier.auctionID,
            }
        end
    end
    state.tiers, state.available = tiers, math.max(0, (state.available or 0) - entry.quantity)
end

---------------------------------------------------------------------------
-- events

local HANDLERS = {
    COMMODITY_SEARCH_RESULTS_UPDATED = CommodityResults,
    COMMODITY_SEARCH_RESULTS_ADDED = CommodityResults,
    ITEM_SEARCH_RESULTS_UPDATED = ItemResults,
    ITEM_SEARCH_RESULTS_ADDED = ItemResults,
    AUCTION_HOUSE_THROTTLED_SYSTEM_READY = function() Hunter.Step() end,
    ITEM_KEY_ITEM_INFO_RECEIVED = function() ns.HunterChanged() end,     -- an item was loading
    PLAYER_MONEY = function() ns.HunterChanged() end,
    AUCTION_HOUSE_CLOSED = function()
        wipe(states)
        current = nil
    end,
}

ns.OnEvents(HANDLERS)
