-- What buying (Buyer.lua) spends: the money left for the next purchase, the spending limit,
-- and the bids on item auctions, whose price is given back if the game refuses them.
-- Loaded after Buyer.lua; it adds to the same table.

local _, ns = ...
local Looks, Buyer = ns.Looks, ns.Buyer

---------------------------------------------------------------------------
-- money

-- Purchases just made that the game hasn't taken from your money yet: it
-- does so a moment later, when your money changes. A purchase that fails
-- never takes it, so the count is also dropped after a few seconds.
local SPENT_TTL = 5
Buyer.spent, Buyer.spentAt = 0, 0

local moneyEvents = CreateFrame("Frame")
moneyEvents:RegisterEvent("PLAYER_MONEY")
moneyEvents:SetScript("OnEvent", function() Buyer.spent = 0 end)

function Buyer.Spend(amount)
    if GetTime() - Buyer.spentAt > SPENT_TTL then Buyer.spent = 0 end
    Buyer.spent, Buyer.spentAt = Buyer.spent + amount, GetTime()
    Buyer.visitSpent = Buyer.visitSpent + amount
end

-- The spending limit (AuctionMagicLimit, saved, in copper; nil: none) is for
-- everything bought through this addon in one visit to the auction house.
Buyer.visitSpent = 0

-- what the limit still allows, or nil without one
function Buyer.LimitLeft()
    return AuctionMagicLimit and math.max(0, AuctionMagicLimit - Buyer.visitSpent) or nil
end

-- money left for the next purchase
function Buyer.Money()
    if GetTime() - Buyer.spentAt > SPENT_TTL then Buyer.spent = 0 end
    local own = math.max(0, GetMoney() - Buyer.spent)
    local limit = Buyer.LimitLeft()
    return limit and math.min(own, limit) or own
end

-- whether the limit, not your money, is what stops a purchase
function Buyer.Limited()
    local limit = Buyer.LimitLeft()
    return limit ~= nil and limit < GetMoney() - Buyer.spent
end

function Buyer.WarnNothingFits()
    ns.Warn(Buyer.Limited() and "your spending limit doesn't allow anything left on the list."
        or "not enough money for anything left on the list.")
end

---------------------------------------------------------------------------
-- What became of the item auctions paid for. The press doesn't wait for that: a refused
-- one is given back once the game tells. It names the auctions bought, but not the one
-- an error is about.

-- Item auctions paid for that the game hasn't answered yet, the oldest first: { entry, at,
-- refunded = true if it was taken for refused }; and how many of them were refused.
local bids, refusals = {}, 0

-- the auction house closed
function Buyer.ForgetBids()
    wipe(bids)
    refusals = 0
end

local ANSWER = 30         -- seconds the auction house has to answer
local OTHER = 5           -- seconds an error may be about something else you did

-- the errors a purchase may bring; the others are about putting things up, or searches
local BID_ERRORS = {}
for _, name in ipairs({
    "NotEnoughMoney", "HigherBid", "BidIncrement", "BidOwn", "ItemNotFound", "RestrictedAccountTrial",
    "HasRestriction", "Unavailable", "ItemHasQuote", "DatabaseError", "MinBid", "DoubleBid", "ItemNotAvailable",
}) do
    local code = Enum.AuctionHouseError and Enum.AuctionHouseError[name]
    if code then BID_ERRORS[code] = true end
end

local bidding = false     -- set while the buyer places its own bid
local otherAt = nil       -- when something else was asked for that may bring such an error
for _, name in ipairs({
    "PlaceBid", "PostItem", "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity", "CancelAuction",
    "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase",
}) do
    if C_AuctionHouse and C_AuctionHouse[name] then
        hooksecurefunc(C_AuctionHouse, name, function()
            if not bidding then otherAt = GetTime() end
        end)
    end
end

-- Without an answer it can't be told whether one was bought, so it counts as spent.
local function DropOldBids()
    while bids[1] and GetTime() - bids[1].at > ANSWER do
        table.remove(bids, 1)
        refusals = 0      -- maybe it was that one
    end
end

function Buyer.Bid(entry)
    DropOldBids()
    bids[#bids + 1] = { entry = entry, at = GetTime() }     -- noted first: the game may answer during the call
    bidding = true
    C_AuctionHouse.PlaceBid(entry.auctionID, entry.price)
    bidding = false
end

local function Refund(bid)
    local entry = bid.entry
    bid.refunded = true
    Buyer.visitSpent = math.max(0, Buyer.visitSpent - entry.price)
    Buyer.spent = math.max(0, Buyer.spent - entry.price)
    if entry.hunt then ns.Hunter.Stale(entry) end
    Looks.Drop(entry.keyID)
    ns.ItemChanged(entry.keyID)
    ns.Warn(string.format("buying %s failed; nothing was paid.", entry.name or "the item"))
end

-- Of several unanswered, it is not known which was refused until the others are bought.
local function SettleBids()
    local open = {}
    for _, bid in ipairs(bids) do
        if not bid.refunded then open[#open + 1] = bid end
    end
    if refusals < #open then return end
    refusals = 0
    for _, bid in ipairs(open) do Refund(bid) end
    if #open > 0 then ns.UpdateBuyButton() end
end

function Buyer.OnBidCompleted(auctionID)
    DropOldBids()
    for i, bid in ipairs(bids) do
        if bid.entry.auctionID == auctionID then
            table.remove(bids, i)
            if bid.refunded then                 -- the error was about something else
                Buyer.Spend(bid.entry.price)
                ns.UpdateBuyButton()
            end
            return SettleBids()
        end
    end
end

function Buyer.OnError(code)
    DropOldBids()
    if not BID_ERRORS[code] or (otherAt and GetTime() - otherAt < OTHER) then return end
    refusals = refusals + 1
    SettleBids()
end
