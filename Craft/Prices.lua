-- The last auction prices seen of what the professions window and the tooltips of
-- recipe items need: the reagents of items to craft and disenchant, and the materials
-- those give. Saved, so they
-- show away from the auction house too, with their age. While it is open they are
-- looked up again, after everything the Auction Magic window waits for (Auto.lua).
--
--   AuctionMagicPrices[itemID] = { time?, low?, once?, tiers? = { { units, unit price }, ... } }
--     cheapest first, without your own; low: the lowest price, yours too; no time: never looked up; no tiers: none was for sale
--     once: only a tooltip needed it, so later visits don't look it up by themselves
--   AuctionMagicMerchants[itemID] = what merchants ask for one

local _, ns = ...

local Prices = {}
ns.Prices = Prices

local TTL = 300           -- seconds until a price is looked up again
local DEPTH = 100         -- units whose prices are kept, more than any recipe needs
local TRADE_GOODS = 7     -- item class

-- Reagents merchants always have, and what they ask (copper), so nobody has to buy
-- them at auction. From https://wago.tools/db2/ItemSparse, build 1.60.1.71619.
-- What a merchant really asked you replaces these.
local MERCHANT = {
    [2320] = 10, [2321] = 100, [4291] = 500, [8343] = 2000, [14341] = 5000,  -- threads
    [2324] = 25, [2325] = 1000, [2604] = 50, [2605] = 100, [4340] = 350,     -- bleach, dyes
    [4341] = 500, [4342] = 2500, [6260] = 50, [6261] = 1000, [10290] = 2500,
    [4289] = 50,                                                             -- salt
    [2880] = 100, [3466] = 2000, [3857] = 500,                               -- fluxes, coal
    [4399] = 200, [4400] = 2000,                                             -- stocks
}

local asked = {}          -- when an item was last put in line, this visit

-- read through the global: the saved copy replaces it when it loads
local function Saved()
    AuctionMagicPrices = AuctionMagicPrices or {}
    return AuctionMagicPrices
end

local function MerchantPrice(itemID)
    return AuctionMagicMerchants and AuctionMagicMerchants[itemID] or MERCHANT[itemID]
end

---------------------------------------------------------------------------
-- reading them

-- lowest auction price: { price = copper, or false if none was for sale }; nil if
-- it was never looked up
function Prices.Lowest(itemID)
    local entry = Saved()[itemID]
    if not (entry and entry.time) then return nil end
    return { price = entry.low or false }
end

-- What n of an item cost, the cheapest first, at a merchant where that is cheaper;
-- nil if there is no price. Second value: "merchant" if all come from one, "short"
-- if fewer than n were for sale (the rest count at the dearest price seen).
function Prices.Cost(itemID, n)
    local entry, merchant = Saved()[itemID], MerchantPrice(itemID)
    local cost, left, dearest = 0, n, nil
    for _, tier in ipairs(entry and entry.tiers or {}) do
        if left <= 0 or (merchant and merchant <= tier[2]) then break end
        local take = math.min(left, tier[1])
        cost, left, dearest = cost + take * tier[2], left - take, tier[2]
    end
    if left <= 0 then return cost end
    if merchant then return cost + left * merchant, left == n and "merchant" or nil end
    if not dearest then return nil end
    return cost + left * dearest, "short"
end

-- How to get n of an item, the cheapest first: how many at auction, what those cost,
-- how many at a merchant, and how many nobody was seen to sell.
function Prices.Plan(itemID, n)
    local entry, merchant = Saved()[itemID], MerchantPrice(itemID)
    local units, cost = 0, 0
    for _, tier in ipairs(entry and entry.tiers or {}) do
        if units >= n or (merchant and merchant <= tier[2]) then break end
        local take = math.min(n - units, tier[1])
        units, cost = units + take, cost + take * tier[2]
    end
    local left = n - units
    return units, cost, merchant and left or 0, merchant and 0 or left
end

-- when it was looked up; nil if never, or if it doesn't matter (a merchant has it)
function Prices.Time(itemID)
    local entry = Saved()[itemID]
    return not MERCHANT[itemID] and entry and entry.time or nil
end

function Prices.NeverSeen(itemID)
    local entry = Saved()[itemID]
    return not MerchantPrice(itemID) and not (entry and entry.time)
end

---------------------------------------------------------------------------
-- looking them up

local function AtAuctionHouse()
    return AuctionHouseFrame ~= nil and AuctionHouseFrame:IsShown()
end

-- put an item in line, unless its price is recent
local function Ask(itemID, entry, first)
    if entry.time and GetServerTime() - entry.time <= TTL then return end
    if asked[itemID] and GetTime() - asked[itemID] < TTL then return end
    asked[itemID] = GetTime()
    -- the game searches only for items it has loaded
    C_Item.RequestLoadItemDataByID(itemID)
    C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(itemID))
    ns.Auto.LookUpLater(itemID, first)
end

-- look up everything known to be needed
function Prices.LookUp()
    if not AtAuctionHouse() then return end
    for itemID, entry in pairs(Saved()) do
        if not (entry.once and entry.time) then Ask(itemID, entry) end
    end
    ns.Auto.Kick()
end

-- The price of this item is needed. With `once`, for a tooltip on screen: it is
-- looked up now, before the others, and only until it is known.
function Prices.Want(itemID, once)
    if MERCHANT[itemID] then return end
    local saved = Saved()
    local entry = saved[itemID]
    if not entry then
        entry = { once = once }
        saved[itemID] = entry
    elseif not once then
        entry.once = nil
    end
    if once and AtAuctionHouse() then
        Ask(itemID, entry, true)
        ns.Auto.Kick()
    end
end

-- some of this item was just bought: look its price up again, however recent
function Prices.Renew(itemID)
    if not (Saved()[itemID] and AtAuctionHouse()) then return end
    asked[itemID] = GetTime()
    ns.Auto.LookUpLater(itemID, true)
    ns.Auto.Kick()
end

-- The auction house asks more than was seen: `total` for the cheapest n. Shown
-- everywhere at once; a lookup follows for the rest, as soon as buying allows.
function Prices.Quoted(itemID, n, total)
    local entry = Saved()[itemID]
    if not entry then return end
    -- whole coppers that add up to exactly the total
    local unit = math.floor(total / n)
    local rest = total - unit * n
    local tiers = {}
    if rest < n then tiers[1] = { n - rest, unit } end
    if rest > 0 then tiers[#tiers + 1] = { rest, unit + 1 } end
    local dearest = tiers[#tiers][2]
    -- what was seen beyond those n costs no less than they do
    local skip = n
    for _, tier in ipairs(entry.tiers or {}) do
        local left = math.max(0, tier[1] - skip)
        skip = math.max(0, skip - tier[1])
        if left > 0 then tiers[#tiers + 1] = { left, math.max(tier[2], dearest) } end
    end
    entry.tiers, entry.time = tiers, GetServerTime()
    ns.CraftPricesChanged()
    Prices.Renew(itemID)
end

local function Keep(itemID, found, low)
    table.sort(found, function(a, b) return a[2] < b[2] end)
    local tiers, units = {}, 0
    for _, tier in ipairs(found) do
        if units >= DEPTH then break end
        units = units + tier[1]
        local last = tiers[#tiers]
        if last and last[2] == tier[2] then
            last[1] = last[1] + tier[1]
        else
            tiers[#tiers + 1] = tier
        end
    end
    local once = Saved()[itemID].once
    Saved()[itemID] = { time = GetServerTime(), low = low, once = once, tiers = tiers[1] and tiers or nil }
    ns.CraftPricesChanged()
end

local function CommodityResults(itemID)
    if not (itemID and Saved()[itemID]) then return end
    local found, low = {}, nil
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice then
            low = math.min(low or info.unitPrice, info.unitPrice)
            if not info.containsOwnerItem and not info.containsAccountItem then
                found[#found + 1] = { info.quantity, info.unitPrice }
            end
        end
    end
    Keep(itemID, found, low)
end

local function ItemResults(itemKey)
    local itemID = itemKey and itemKey.itemID
    if not (itemID and Saved()[itemID]) then return end
    local found, low = {}, nil
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.buyoutAmount then
            low = math.min(low or info.buyoutAmount, info.buyoutAmount)
            if not info.containsOwnerItem and not info.containsAccountItem then
                found[#found + 1] = { info.quantity or 1, info.buyoutAmount }
            end
        end
    end
    Keep(itemID, found, low)
end

-- what merchants ask for the trade goods they never run out of
local function ReadMerchant()
    AuctionMagicMerchants = AuctionMagicMerchants or {}
    for i = 1, GetMerchantNumItems() do
        local info = C_MerchantFrame.GetItemInfo(i)
        local itemID = GetMerchantItemID(i)
        if info and itemID and info.numAvailable == -1 and not info.hasExtendedCost
            and info.price > 0 and info.stackCount > 0
            and select(6, C_Item.GetItemInfoInstant(itemID)) == TRADE_GOODS then
            AuctionMagicMerchants[itemID] = info.price / info.stackCount
        end
    end
    ns.CraftPricesChanged()
end

local HANDLERS = {
    COMMODITY_SEARCH_RESULTS_UPDATED = CommodityResults,
    COMMODITY_SEARCH_RESULTS_ADDED = CommodityResults,
    ITEM_SEARCH_RESULTS_UPDATED = ItemResults,
    ITEM_SEARCH_RESULTS_ADDED = ItemResults,
    MERCHANT_SHOW = ReadMerchant,
    AUCTION_HOUSE_SHOW = function() C_Timer.After(1, Prices.LookUp) end,   -- once its window is up
    AUCTION_HOUSE_CLOSED = function() wipe(asked) end,
}

local events = CreateFrame("Frame")
for event in pairs(HANDLERS) do events:RegisterEvent(event) end
events:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
