-- Buying. The game allows one purchase per real click or key press, so buying
-- first looks up every auction of the chosen items that costs less than it is
-- worth (ns.Worth), then each press buys the next one (highest return first,
-- one item after the other). Items
-- looked up a moment ago are not looked up again.
--
-- A commodity (stackable goods) is bought in two requests: one for the server's
-- price, which the game only accepts during a real press, and one to confirm,
-- which it accepts any time. So the press asks for the price, and the purchase is
-- confirmed as soon as a price comes that is no higher than the one shown.
--
-- What you chose yourself is bought the same way, but whatever it is worth: `chosen` is set
-- on those purchases. They are the reagents of a recipe (Craft\Buy.lua), which have a
-- `recipeID`, and the items you hunt (Hunter\Hunter.lua), which have a `hunt`.
--
-- What it costs, the spending limit and the bids the game refuses are in Spending.lua,
-- which adds its functions to the same table.

local _, ns = ...
local Looks, ui = ns.Looks, ns.ui
local ALL = Looks.ALL

local Buyer = {
    state = "idle",   -- idle, scan, ready, pricing (commodity), confirm (commodity)
    keys = {},        -- items still to look up
    queue = {},       -- auctions to buy
    current = nil,    -- item being looked up
    token = 0,        -- changes on every lookup and reset, so stale timers do nothing
    -- also set while buying:
    --   rowID         row the purchase belongs to (nil: "Buy all")
    --   boughtAt      when the last purchase was made
    --   inFlight      a confirmed commodity purchase is going through
    --   flight        counts those, so a stale timer does nothing
    --   flightEntry   what that purchase is
    --   waitThrottle  lookup waits for the auction house to accept queries
}
ns.Buyer = Buyer

-- The auction house buys an item auction only out of the results of the
-- last item search, so whoever sends a search (this addon, or the game's
-- own window), the buyer notes which item it was and when its results came.
local searched, loaded    -- key IDs: last item searched; set once its results came
if C_AuctionHouse and C_AuctionHouse.SendSearchQuery then
    hooksecurefunc(C_AuctionHouse, "SendSearchQuery", function(itemKey)
        searched = itemKey and itemKey.itemID and Looks.KeyID(itemKey) or nil
        loaded = nil
    end)
end
if C_AuctionHouse and C_AuctionHouse.SendBrowseQuery then
    hooksecurefunc(C_AuctionHouse, "SendBrowseQuery", function() searched, loaded = nil, nil end)
end

-- next purchase is a commodity waiting for the last one to go through
function Buyer.Waiting()
    local e = Buyer.queue[1]
    return Buyer.state == "ready" and e and e.commodity and Buyer.inFlight
end

function Buyer.Reset()
    local e = Buyer.queue[1]
    if (Buyer.state == "pricing" or Buyer.state == "confirm") and e and e.commodity then
        C_AuctionHouse.CancelCommoditiesPurchase()
    end
    Buyer.state = "idle"
    wipe(Buyer.keys)
    wipe(Buyer.queue)
    Buyer.current = nil
    Buyer.rowID = nil
    Buyer.waitThrottle = false
    Buyer.waitPrice = false
    Buyer.token = Buyer.token + 1
    ns.UpdateBuyButton()
end

-- the auction house closed: its search results are gone too
function Buyer.Closed()
    Buyer.Reset()
    Buyer.ForgetBids()
    searched, loaded = nil, nil
    Buyer.visitSpent = 0
end

function Buyer.Stop()
    Buyer.Reset()
    ns.Print("buying stopped.")
    ns.Auto.Kick()            -- lookups waited for the purchase
end

---------------------------------------------------------------------------
-- the queue

-- Not enough money for all of the next purchase: a commodity is cut down to
-- the units the money pays for (the server sells the cheapest first, so the
-- same share of the total is enough; the price quote then says for sure);
-- an auction, which can't be split, is skipped
-- for the next one that fits. Returns false once nothing left fits, and as
-- second value whether the next commodity's quantity changed.
local function FitToMoney(money)
    money = money or Buyer.Money()
    local queue, cut = Buyer.queue, false
    while queue[1] do
        local e = queue[1]
        if e.price <= money then return true, cut end
        local qty = (e.commodity and e.price > 0) and math.floor(e.quantity * money / e.price) or 0
        if qty > 0 then
            e.wanted = e.wanted or e.quantity   -- told when it is bought
            e.price = math.floor(e.price * qty / e.quantity)
            e.quantity = qty
            e.profit = e.worth * qty - e.price
            return true, true
        end
        -- not even one: try the next
        if not Buyer.Limited() then
            ns.Warn(string.format("not enough money for %s (%s); skipped.", e.name or "the item", ns.Money(e.price)))
        end
        table.remove(queue, 1)
    end
    return false, cut
end

local PRICE_TIMEOUT = 5   -- seconds to wait for an answer
local BUSY_TIMEOUT = 15   -- seconds the auction house may refuse all requests
local SearchForNext, SkipUnpriced
local searches = 0        -- how often the next item auction's search was sent again

-- restarts the wait for search results; one that runs out searches again, or gives up
local function AwaitResults()
    Buyer.token = Buyer.token + 1
    local token = Buyer.token
    C_Timer.After(PRICE_TIMEOUT, function()
        if Buyer.token ~= token or Buyer.state ~= "pricing" then return end
        if searches < 1 then SearchForNext(searches + 1) else SkipUnpriced() end
    end)
end

-- the auction house accepts no requests at all: don't wait forever
local function GiveUp()
    ns.Warn("the auction house isn't accepting requests, so buying stopped. Try again in a moment; if that keeps happening, restart the game.")
    Buyer.Reset()
end

-- An item auction can only be bid on out of the results of a search for its
-- item. That needs no press, so it is searched for as soon as it is next. The
-- request waits while the auction house is throttled, and is sent once more if
-- no answer comes; then the purchase is skipped.
function SearchForNext(tries, since)
    local entry = Buyer.queue[1]
    if Buyer.state ~= "pricing" or not entry or entry.commodity then return end
    Buyer.token = Buyer.token + 1
    local token = Buyer.token
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        since = since or GetTime()
        if GetTime() - since > BUSY_TIMEOUT then return GiveUp() end
        Buyer.waitPrice = true               -- OnThrottleReady asks
        C_Timer.After(1, function()
            if Buyer.token == token and Buyer.waitPrice then SearchForNext(tries, since) end
        end)
        return
    end
    Buyer.waitPrice = false
    searches = tries
    C_AuctionHouse.SendSearchQuery(entry.itemKey, Looks.SORTS, true)
    AwaitResults()
end

-- Can a press bid on it? Its item's results must be loaded; of what you chose, only the
-- pages up to the auction wanted are, so the next one may be missing.
local function Loaded(entry)
    return loaded == entry.keyID and (not entry.chosen or Looks.HasAuction(entry.itemKey, entry.auctionID))
end

-- gets the next purchase ready, as far as that goes without a press
local function Prepare()
    local entry = Buyer.queue[1]
    if Buyer.state ~= "ready" or not entry then return end
    if entry.commodity then return end           -- the press asks for its price
    if Loaded(entry) then return end             -- a press bids
    Buyer.state = "pricing"
    SearchForNext(0)
end

-- Ask for a commodity's price. Only call this directly from a click or key
-- press: the game ignores the request at any other time.
local function RequestQuote(entry)
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        ns.Warn("the auction house is busy; press again in a moment.")
        return
    end
    Buyer.state = "pricing"
    Buyer.token = Buyer.token + 1
    local token = Buyer.token
    C_AuctionHouse.StartCommoditiesPurchase(entry.itemID, entry.quantity)
    C_Timer.After(PRICE_TIMEOUT, function()
        if Buyer.token ~= token or Buyer.state ~= "pricing" then return end
        entry.unanswered = (entry.unanswered or 0) + 1
        if entry.unanswered > 1 then return SkipUnpriced() end
        Buyer.QuoteDropped()
    end)
end

-- no price came for the commodity: back to where a press asks again
function Buyer.QuoteDropped()
    local entry = Buyer.queue[1]
    if Buyer.state ~= "pricing" or not (entry and entry.commodity) then return end
    C_AuctionHouse.CancelCommoditiesPurchase()
    Buyer.token = Buyer.token + 1
    Buyer.state = "ready"
    ns.Warn(string.format("no price for %s yet; press again.", entry.name or "the item"))
    ns.UpdateBuyButton()
end

local function EnterReady()
    if not FitToMoney() then
        Buyer.WarnNothingFits()
        return Buyer.Reset()
    end
    Buyer.state = "ready"
    Prepare()
    ns.UpdateBuyButton()
end

-- a confirmed commodity purchase went through (or failed): go on
local function Landed()
    local entry = Buyer.flightEntry
    Buyer.inFlight, Buyer.flightEntry = false, nil
    Prepare()
    ns.UpdateBuyButton()
    if entry and entry.chosen then ns.Prices.Renew(entry.itemID) end
end

-- take what was just bought out of its lookup, so the row stays true
local function ForgetBought(entry)
    if not entry then return end
    local look = Looks.Get(entry.keyID)
    if not look then return ns.ItemChanged(entry.keyID) end   -- ran out: looked up again
    if entry.commodity then
        local left = entry.quantity
        while left > 0 and look.tiers[1] do
            local t = look.tiers[1]
            local take = math.min(left, t.qty)
            t.qty, left = t.qty - take, left - take
            if t.qty == 0 then table.remove(look.tiers, 1) end
        end
    else
        for i, t in ipairs(look.tiers) do
            if t.auctionID == entry.auctionID then
                table.remove(look.tiers, i)
                break
            end
        end
    end
    Looks.Summarize(look)
    ns.ItemChanged(entry.keyID)
end

local function AfterPurchase(bought)
    local entry = Buyer.queue[1]
    if entry and entry.hunt then ns.Hunter.Settled(entry, bought) end
    if bought then
        ForgetBought(Buyer.queue[1])
        Buyer.boughtAt = GetTime()
    end
    table.remove(Buyer.queue, 1)
    if #Buyer.queue == 0 then
        if bought then
            ns.Print(entry.hunt and string.format("done buying %s; look in your mailbox.", entry.name or "the item")
                or entry.chosen and "done buying reagents; they are in your mailbox." or "bought everything on the list.")
        end
        Buyer.state = "idle"
        ns.UpdateBuyButton()
    else
        EnterReady()
    end
end

-- no price quote for the next commodity: skip it, and forget its lookup
function SkipUnpriced()
    local entry = Buyer.queue[1]
    if entry and entry.commodity then C_AuctionHouse.CancelCommoditiesPurchase() end
    Buyer.waitPrice = false
    ns.Warn(string.format(entry and not entry.commodity
            and "the auction house didn't answer the search for %s; skipped."
            or "the auction house gave no price for %s; skipped.",
        entry and entry.name or "the item"))
    if entry then
        Looks.Drop(entry.keyID)
        ns.ItemChanged(entry.keyID)
        if entry.chosen then ns.Prices.Renew(entry.itemID) end
    end
    AfterPurchase()
end

-- the queue entries a lookup gives for one item, as far as its boxes allow
local function QueueFromLook(key, look)
    local queue = Buyer.queue
    if look.commodity then
        local qty, cost = Looks.Plan(look, key.sel)
        if qty > 0 then
            queue[#queue + 1] = {
                commodity = true,
                itemKey = key.itemKey,
                itemID = key.itemID,
                keyID = key.keyID,
                name = key.name,
                quantity = qty,
                worth = key.worth,
                price = cost,
                profit = key.worth * qty - cost,
            }
        end
    else
        local _, _, _, used = Looks.Plan(look, key.sel)
        for _, t in ipairs(used) do
            queue[#queue + 1] = {
                auctionID = t.auctionID,
                itemKey = key.itemKey,
                itemID = key.itemID,
                keyID = key.keyID,
                name = key.name,
                quantity = t.qty,
                worth = key.worth,
                price = t.price,
                profit = key.worth * t.qty - t.price,
            }
        end
    end
end

---------------------------------------------------------------------------
-- looking up the items to buy, one at a time

local ScanNext

-- Highest return on the price first, as listed, but all auctions of one item in a row: each change of item
-- costs a search before the next press can buy.
local function SortQueue()
    local best = {}
    for _, e in ipairs(Buyer.queue) do
        e.ratio = ns.Return(e.profit, e.price)
        best[e.keyID] = math.max(best[e.keyID] or 0, e.ratio)
    end
    table.sort(Buyer.queue, function(a, b)
        if a.keyID == b.keyID then
            if a.ratio ~= b.ratio then return a.ratio > b.ratio end
            return a.profit > b.profit
        end
        if best[a.keyID] ~= best[b.keyID] then return best[a.keyID] > best[b.keyID] end
        return a.keyID < b.keyID
    end)
end

local function FinishScan()
    Buyer.current = nil
    SortQueue()
    if #Buyer.queue == 0 then
        ns.Print("no auctions left that are worth buying.")
        Buyer.state = "idle"
        ns.UpdateBuyButton()
        return
    end
    if #Buyer.queue > 1 then
        local cost, profit = 0, 0
        for _, e in ipairs(Buyer.queue) do
            cost, profit = cost + e.price, profit + e.profit
        end
        ns.Print(string.format("%d purchases for %s, %s %s. One press each (Ctrl+Backspace or right-click stops).",
            #Buyer.queue, ns.Money(cost), ns.ProfitName():lower(), ns.Money(profit)))
    end
    EnterReady()
end

function ScanNext()
    local key = Buyer.keys[1]
    if not key then return FinishScan() end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        Buyer.waitThrottle = true            -- AUCTION_HOUSE_THROTTLED_SYSTEM_READY resumes
        Buyer.token = Buyer.token + 1
        local token = Buyer.token
        C_Timer.After(BUSY_TIMEOUT, function()
            if Buyer.token == token and Buyer.waitThrottle then GiveUp() end
        end)
        return
    end
    Buyer.waitThrottle = false
    table.remove(Buyer.keys, 1)
    Buyer.current = key
    Buyer.token = Buyer.token + 1
    local token = Buyer.token
    C_AuctionHouse.SendSearchQuery(key.itemKey, Looks.SORTS, true)
    -- don't hang forever on an item the server doesn't answer for
    C_Timer.After(5, function()
        if Buyer.token == token and Buyer.state == "scan" then ScanNext() end
    end)
    ns.UpdateBuyButton()
end

-- the lookup of the current item arrived
local function TakeLook(look)
    local cur = Buyer.current
    Looks.Set(cur.keyID, look)
    QueueFromLook(cur, look)   -- buy the cheap ones the boxes allow
    ns.ItemChanged(cur.keyID)
    ScanNext()
end

-- Search results for an item auction (gear etc.: one entry per auction).
-- Returns false if they aren't for the item being looked up.
function Buyer.OnItemResults(itemKey)
    local id = itemKey and itemKey.itemID and Looks.KeyID(itemKey)
    if id and id == searched then loaded = id end
    -- the search the next item auction waits for
    local entry = Buyer.queue[1]
    if Buyer.state == "pricing" and entry and not entry.commodity and id == entry.keyID then
        if loaded ~= id then return true end      -- an older search's results
        local found = false
        if entry.chosen then
            -- it may cost anything, so only the auction itself is looked for, page by page
            found = Looks.HasAuction(itemKey, entry.auctionID)
            if not found and C_AuctionHouse.GetNumItemSearchResults(itemKey) > 0
                and not C_AuctionHouse.HasFullItemSearchResults(itemKey) then
                Buyer.waitPrice = false           -- it is answering: no new search
                AwaitResults()
                C_AuctionHouse.RequestMoreItemSearchResults(itemKey)
                return true
            end
        else
            local look = Looks.ReadItem(itemKey, entry.worth)
            if not look then return true end      -- asked for more results
            Looks.Set(id, look)
            ns.ItemChanged(id)
            for _, t in ipairs(look.tiers) do
                if t.auctionID == entry.auctionID then found = true end
            end
        end
        Buyer.token = Buyer.token + 1             -- the search answered: no timeout
        if found then
            Buyer.state = "ready"                 -- the click bids
            ns.UpdateBuyButton()
            return true
        end
        if entry.chosen then ns.Warn(string.format("%s was sold meanwhile; skipped.", entry.name or "the item")) end
        AfterPurchase()                           -- sold meanwhile: next one
        return true
    end
    local cur = Buyer.current
    if not (Buyer.state == "scan" and cur and itemKey and itemKey.itemID == cur.itemID) then
        return false
    end
    local look = Looks.ReadItem(itemKey, cur.worth)
    if look then TakeLook(look) end
    return true
end

-- Search results for a commodity (stackable goods: one entry for all the
-- cheap units). Returns false if they aren't for the item being looked up.
function Buyer.OnCommodityResults(itemID)
    local cur = Buyer.current
    if not (Buyer.state == "scan" and cur and itemID == cur.itemID) then
        return false
    end
    local look = Looks.ReadCommodity(itemID, cur.worth)
    if look then TakeLook(look) end
    return true
end

---------------------------------------------------------------------------
-- starting and clicking

-- Looks up the items of the given rows, then buys what their boxes allow.
-- A row with one price buys only at that price (commodities: the server
-- sells the cheapest first). With `others`, prices the lookup finds that
-- have no row yet are bought too.
function Buyer.Start(rows, rowID, others)
    Buyer.Reset()
    local byItem = {}
    for _, row in ipairs(rows) do
        local id = row.keyID
        local want = ui.wantQty[row.rowKey]
        local key = byItem[id]
        if not key then
            local k = row.result.itemKey
            key = { itemKey = k, itemID = k.itemID, keyID = id, name = row.name, worth = row.worth }
            if row.price then key.sel = { only = {}, others = others } end
            byItem[id] = key
            Buyer.keys[#Buyer.keys + 1] = key
        end
        if row.price then
            key.sel.only[row.price.key] = want or ALL
        else
            key.sel = { limit = want }
        end
    end
    if #Buyer.keys == 0 then return end
    -- the auction house shows one search at a time
    ns.Scan.Stop()
    Buyer.rowID = rowID
    -- items looked up a moment ago need no new lookup
    for i = #Buyer.keys, 1, -1 do
        local key = Buyer.keys[i]
        local look = Looks.Get(key.keyID)
        if look then
            QueueFromLook(key, look)
            ns.ItemChanged(key.keyID)   -- newer than its rows, maybe
            table.remove(Buyer.keys, i)
        end
    end
    if #Buyer.keys == 0 then return FinishScan() end
    Buyer.state = "scan"
    ScanNext()
end

function Buyer.StartAll()
    Buyer.Start(ui.rows, nil, true)
end

-- Buys these whatever they are worth; the press that calls this already buys the first,
-- if it is ready. Each: { itemKey, itemID, name, quantity, price, commodity, and
-- auctionID if it is no commodity; recipeID or hunt }.
function Buyer.StartChosen(list)
    Buyer.Reset()
    ns.Scan.Stop()
    for _, entry in ipairs(list) do
        entry.chosen, entry.keyID = true, Looks.KeyID(entry.itemKey)
        entry.worth, entry.profit = 0, 0
        Buyer.queue[#Buyer.queue + 1] = entry
    end
    EnterReady()
    if Buyer.state == "ready" and not Buyer.Waiting() then Buyer.Next() end
end

-- pay for the commodity at the price the server gave (entry.price)
local function Confirm(entry)
    C_AuctionHouse.ConfirmCommoditiesPurchase(entry.itemID, entry.quantity)
    if entry.wanted and entry.wanted > entry.quantity then
        ns.Print(string.format("%s for all of %s: bought %d of %d.",
            Buyer.Limited() and "your spending limit is too low" or "not enough money",
            entry.name or "the item", entry.quantity, entry.wanted))
    end
    Buyer.Spend(entry.price)
    if entry.recipeID then ns.ReagentBought(entry) end
    -- the next commodity waits until this one has gone through
    Buyer.token = Buyer.token + 1
    Buyer.inFlight, Buyer.flightEntry = true, entry
    Buyer.flight = (Buyer.flight or 0) + 1
    local flight = Buyer.flight
    C_Timer.After(5, function()
        if Buyer.flight == flight and Buyer.inFlight then Landed() end
    end)
    AfterPurchase(true)
end

-- a click or key press on a ready purchase: buy the next auction in the queue
function Buyer.Next()
    local before = Buyer.queue[1]
    if not before then return Buyer.Reset() end
    -- a press meant for the old price must not pay the higher one
    if before.raisedAt and GetTime() - before.raisedAt < 1 then return end
    -- money, or the limit, may have changed since the purchase got ready
    local fits, cut = FitToMoney()
    if not fits then
        if Buyer.state == "confirm" then C_AuctionHouse.CancelCommoditiesPurchase() end
        Buyer.WarnNothingFits()
        return Buyer.Reset()
    end
    local entry = Buyer.queue[1]
    if (cut or entry ~= before) then
        -- not the purchase that was shown: show the new one (the next press buys it)
        if Buyer.state == "confirm" then C_AuctionHouse.CancelCommoditiesPurchase() end
        Buyer.state = "ready"
        Prepare()
        return ns.UpdateBuyButton()
    end
    if not entry.commodity then
        if Buyer.state ~= "ready" or not Loaded(entry) then
            -- another search replaced its item's results, or it is on a later page: search first
            Buyer.state = "ready"
            Prepare()
            return ns.UpdateBuyButton()
        end
        Buyer.Spend(entry.price)
        Buyer.Bid(entry)
        return AfterPurchase(true)
    end
    if Buyer.state == "confirm" then
        Confirm(entry)
    elseif not Buyer.inFlight then
        RequestQuote(entry)
        ns.UpdateBuyButton()
    end
end

-- A press on a row's Buy button. If the row shows a price just looked up, this
-- press already buys; otherwise it looks the prices up, or loads the item's
-- auctions, and the next press buys.
function Buyer.StartRow(row)
    -- a second press meant for the last purchase must not buy the row that took its place
    if Buyer.boughtAt and GetTime() - Buyer.boughtAt < 0.7 then return end
    Buyer.Start({ row }, row.rowKey)
    if row.price and Buyer.state == "ready" and not Buyer.Waiting() then Buyer.Next() end
end

---------------------------------------------------------------------------
-- auction house events

function Buyer.OnThrottleReady()
    if Buyer.state == "scan" and Buyer.waitThrottle then ScanNext() end
    if Buyer.state == "pricing" and Buyer.waitPrice then SearchForNext(0) end
end

-- the server has no price for the commodity (e.g. sold out meanwhile)
function Buyer.OnPriceUnavailable()
    local e = Buyer.queue[1]
    if Buyer.state == "pricing" and e and e.commodity then SkipUnpriced() end
end

-- The server's price for the commodity. At or below the price shown it is paid at
-- once; above it, but still less than it is worth, it is shown first and the
-- next press pays it.
function Buyer.OnCommodityPrice(totalPrice)
    local entry = Buyer.queue[1]
    if Buyer.state ~= "pricing" or not (entry and entry.commodity) then return end
    Buyer.token = Buyer.token + 1             -- answered: no timeout
    if not totalPrice then return SkipUnpriced() end
    if totalPrice > entry.price then
        ns.Prices.Quoted(entry.itemID, entry.quantity, totalPrice)
        if entry.chosen then                  -- its lookup is stale too
            Looks.Drop(entry.keyID)
            ns.ItemChanged(entry.keyID)
        end
        if entry.hunt then ns.Hunter.Stale(entry) end
    end
    if not entry.chosen and not Looks.Pays(totalPrice / entry.quantity, entry.worth) then
        -- price went up since we looked: skip it, and forget the stale lookup
        C_AuctionHouse.CancelCommoditiesPurchase()
        Looks.Drop(entry.keyID)
        ns.ItemChanged(entry.keyID)
        ns.Warn(string.format(AuctionMagicMinProfit and "%s went up in price and no longer brings your least profit; skipped."
            or "%s now costs as much as it is worth; skipped.", entry.name or "the item"))
        return AfterPurchase()
    end
    local shown = entry.price
    entry.price = totalPrice
    if entry.chosen and totalPrice > shown then entry.raisedAt = GetTime() end
    entry.profit = entry.worth * entry.quantity - totalPrice
    local money = Buyer.Money()
    if totalPrice > money then
        -- more than you have: the next press asks for what the money pays for
        C_AuctionHouse.CancelCommoditiesPurchase()
        Buyer.state = "ready"
        if not FitToMoney(money) then
            Buyer.WarnNothingFits()
            return Buyer.Reset()
        end
        Prepare()
        return ns.UpdateBuyButton()
    end
    Buyer.state = "confirm"
    if totalPrice <= shown then return Confirm(entry) end
    if entry.chosen then
        ns.Print(string.format("%d %s cost %s now, not %s. Press again to buy, Ctrl+Backspace or right-click stops.",
            entry.quantity, entry.name, ns.Money(totalPrice), ns.Money(shown)))
    else
        ns.Print(string.format("%s went up to %s, still a profit of %s. Press again to buy.",
            entry.name or "the item", ns.Money(totalPrice), ns.Money(entry.profit)))
    end
    ns.UpdateBuyButton()
end

function Buyer.OnPurchaseSucceeded()
    if Buyer.inFlight then Landed() end
end

function Buyer.OnPurchaseFailed()
    local entry = Buyer.flightEntry
    if not (Buyer.inFlight and entry) then return end
    -- nothing was paid; its lookup no longer says what is there
    Buyer.visitSpent = math.max(0, Buyer.visitSpent - entry.price)
    Buyer.spent = math.max(0, Buyer.spent - entry.price)
    if entry.recipeID then ns.ReagentFailed(entry) end
    if entry.hunt then ns.Hunter.Stale(entry) end
    Looks.Drop(entry.keyID)
    ns.ItemChanged(entry.keyID)
    ns.Warn(string.format("buying %s failed; nothing was paid.", entry.name or "the item"))
    Landed()
end
