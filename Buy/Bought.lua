-- Remembers every item you buy, at the auction house or from a vendor, whether with
-- this addon or in the game's own windows. The "Buys" tab lists them (Sell\Posted.lua).
-- A purchase is noted when you ask for it, and saved once the game shows that it went
-- through: refused ones never are. What you buy back from a vendor is left out.

local _, ns = ...

-- Saved per account, the oldest first: { time, link, quantity, total (for all, copper;
-- nil if it cost something else than money), from = "auction" or "vendor", character }.
-- Always read it through the global: the saved copy replaces this table when it loads.
AuctionMagicBought = AuctionMagicBought or {}

local ANSWER = 30         -- seconds the auction house has to answer a purchase
local DELIVERY = 10       -- seconds until what a vendor sold must be in your bags

function ns.MyPurchases()
    return ns.Mine(AuctionMagicBought)
end

-- `link` may be nil while the game hasn't loaded the item
local function Save(from, itemID, link, quantity, total)
    local purchase = {
        time = time(), link = link, quantity = quantity, total = total,
        from = from, character = ns.Character(),
    }
    local function Add()
        purchase.link = purchase.link or select(2, C_Item.GetItemInfo(itemID))
        if not purchase.link then return end
        table.insert(AuctionMagicBought, purchase)
        ns.RefreshPosted()
    end
    if link then return Add() end
    Item:CreateFromItemID(itemID):ContinueOnItemLoad(Add)
end

---------------------------------------------------------------------------
-- commodities (stackable goods): a price is asked for, then confirmed

local quote = nil         -- the last asked for: { itemID, quantity, total }
local confirmed = {}      -- quotes accepted but not answered yet, the oldest first

hooksecurefunc(C_AuctionHouse, "StartCommoditiesPurchase", function(itemID, quantity)
    quote = { itemID = itemID, quantity = quantity }
end)

hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, quantity)
    if not quote or quote.itemID ~= itemID or quote.quantity ~= quantity then
        quote = { itemID = itemID, quantity = quantity }
    end
    quote.at = GetTime()
    confirmed[#confirmed + 1] = quote
end)

-- the purchase that the game's answer is about
local function Answered()
    while confirmed[1] and GetTime() - confirmed[1].at > ANSWER do table.remove(confirmed, 1) end
    return table.remove(confirmed, 1)
end

---------------------------------------------------------------------------
-- single items: bought out, or won with a bid

local searchKey = nil     -- the item last searched for; auctions are bought from its results
-- what you offered, the oldest first: { auctionID, itemID, link, quantity, total, at,
-- buyout = true if that buys it at once, saved = when it was saved }
local offers = {}

hooksecurefunc(C_AuctionHouse, "SendSearchQuery", function(itemKey) searchKey = itemKey end)

-- returns the auction and what buys it out
local function FindAuction(auctionID)
    if searchKey then
        for i = 1, C_AuctionHouse.GetNumItemSearchResults(searchKey) do
            local info = C_AuctionHouse.GetItemSearchResultInfo(searchKey, i)
            if info and info.auctionID == auctionID then
                -- there it is the price of one
                return info, info.buyoutAmount and info.buyoutAmount * (info.quantity or 1)
            end
        end
    end
    for i = 1, C_AuctionHouse.GetNumBids() do
        local info = C_AuctionHouse.GetBidInfo(i)
        if info and info.auctionID == auctionID then return info, info.buyoutAmount end
    end
    local info = C_AuctionHouse.GetAuctionInfoByID(auctionID)
    return info, info and info.buyoutAmount
end

hooksecurefunc(C_AuctionHouse, "PlaceBid", function(auctionID, amount)
    local info, buyout = FindAuction(auctionID)
    if not (info and info.itemKey) then return end
    for i = #offers, 1, -1 do                -- a higher bid replaces yours
        if offers[i].auctionID == auctionID then table.remove(offers, i) end
    end
    offers[#offers + 1] = {
        auctionID = auctionID, itemID = info.itemKey.itemID, link = info.itemLink,
        quantity = info.quantity or 1, total = amount, at = GetTime(),
        buyout = buyout ~= nil and amount >= buyout,
    }
end)

local function SaveOffer(offer)
    offer.saved = GetTime()
    Save("auction", offer.itemID, offer.link, offer.quantity, offer.total)
end

-- buyouts that were refused, or saved long ago
local function DropOldOffers()
    for i = #offers, 1, -1 do
        local offer = offers[i]
        if (offer.saved or offer.buyout) and GetTime() - (offer.saved or offer.at) > ANSWER then
            table.remove(offers, i)
        end
    end
end

local function OnCompleted(auctionID)
    DropOldOffers()
    for _, offer in ipairs(offers) do
        if offer.auctionID == auctionID and offer.buyout and not offer.saved then
            return SaveOffer(offer)
        end
    end
end

-- "You won an auction for %s": the only sign of a bid that won. It may come for buyouts
-- too, before or after the event above, so those are looked for first.
local function OnMessage(text)
    local name = ns.NameInMessage(text, ERR_AUCTION_WON_S)
    if not name then return end
    DropOldOffers()
    local function Find(fits)
        for i, offer in ipairs(offers) do
            local itemName = offer.link and offer.link:match("%[(.-)%]") or C_Item.GetItemInfo(offer.itemID)
            if itemName == name and fits(offer) then return table.remove(offers, i) end
        end
    end
    if Find(function(offer) return offer.saved end) then return end
    local offer = Find(function(offer) return offer.buyout end) or Find(function() return true end)
    if offer then SaveOffer(offer) end
end

---------------------------------------------------------------------------
-- vendors: the game doesn't say that a purchase went through, but the item gets into
-- your bags

local orders = {}         -- not in your bags yet: { itemID, link, quantity, total, at }
local counts = {}         -- by item with orders: how many you had, without those orders
local dragged = nil       -- index of the vendor's item on the cursor

local function Count(itemID)
    return C_Item.GetItemCount(itemID) or 0
end

local function DropOldOrders()
    local open = {}
    for i = #orders, 1, -1 do
        if GetTime() - orders[i].at > DELIVERY then
            table.remove(orders, i)
        else
            open[orders[i].itemID] = true
        end
    end
    for itemID in pairs(counts) do
        if not open[itemID] then counts[itemID] = nil end
    end
end

-- `quantity` nil: as many as the vendor sells at once
local function Order(index, quantity)
    local itemID, info = GetMerchantItemID(index), C_MerchantFrame.GetItemInfo(index)
    if not (itemID and info) then return end
    DropOldOrders()
    local lot = math.max(info.stackCount or 1, 1)
    quantity = quantity or lot
    counts[itemID] = counts[itemID] or Count(itemID)
    orders[#orders + 1] = {
        itemID = itemID, link = GetMerchantItemLink(index), quantity = quantity, at = GetTime(),
        total = info.price and info.price > 0 and math.floor(info.price * quantity / lot + 0.5) or nil,
    }
end

-- the order that brought this many, or the oldest that fits in
local function TakeOrder(itemID, gained)
    local oldest
    for i, order in ipairs(orders) do
        if order.itemID == itemID then
            if order.quantity == gained then return table.remove(orders, i) end
            if order.quantity < gained then oldest = oldest or i end
        end
    end
    return oldest and table.remove(orders, oldest)
end

local function OnBags()
    if #orders == 0 then return end
    DropOldOrders()
    for itemID, had in pairs(counts) do
        local gained = Count(itemID) - had
        local order = gained > 0 and TakeOrder(itemID, gained)
        while order do
            Save("vendor", itemID, order.link, order.quantity, order.total)
            gained = gained - order.quantity
            counts[itemID] = counts[itemID] + order.quantity
            order = gained > 0 and TakeOrder(itemID, gained)
        end
    end
    DropOldOrders()
end

hooksecurefunc("BuyMerchantItem", Order)

-- an item dragged from the vendor is bought when it is dropped on a bag
hooksecurefunc("PickupMerchantItem", function(index)
    dragged = GetCursorInfo() == "merchant" and index or nil
end)

local function OnCursor()
    if not dragged or GetCursorInfo() == "merchant" then return end
    local index = dragged
    dragged = nil
    if MerchantFrame and MerchantFrame:IsShown() then Order(index) end
end

---------------------------------------------------------------------------
-- events

local HANDLERS = {
    COMMODITY_PRICE_UPDATED = function(_, total)      -- for one, for all
        if quote then quote.total = total end
    end,
    COMMODITY_PURCHASE_SUCCEEDED = function()
        local bought = Answered()
        if bought then Save("auction", bought.itemID, nil, bought.quantity, bought.total) end
    end,
    COMMODITY_PURCHASE_FAILED = Answered,
    AUCTION_HOUSE_PURCHASE_COMPLETED = OnCompleted,
    CHAT_MSG_SYSTEM = OnMessage,
    BAG_UPDATE_DELAYED = OnBags,
    CURSOR_CHANGED = OnCursor,
}

local events = CreateFrame("Frame")
for event in pairs(HANDLERS) do events:RegisterEvent(event) end
events:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
