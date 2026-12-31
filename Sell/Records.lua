-- Remembers every item you put up for auction, whether with "Auction all" (Post.lua) or
-- in the game's own Sell tab. The window that lists them is in Posted.lua; what became of
-- them, Sold.lua finds out.

local _, ns = ...

-- Saved per account, the oldest first: { time, link, quantity, price (for one, copper),
-- bid = true if it is only a starting bid, character, expires (time), cut = percent the auction
-- house it is in keeps of a sale, nil if not known (Gate.lua) }, and what Sold.lua and
-- PostedPrices.lua (itemKey) add. Always read it through the
-- global: the saved copy replaces this table when it loads.
AuctionMagicPosted = AuctionMagicPosted or {}

-- Put up last, until the game says that the auction is there: { link, quantity (of one
-- auction), price, bid, character, cut, hours, count = how many auctions, saved = how many of them
-- are in the list, created = how many the game says there are, at = when it said so }
local pending = nil
local HOURS = { 2, 8, 24 }     -- by the duration chosen; corrected by Sold.lua
local SETTLE = 2          -- seconds until each of several auctions put up at once was told of
local SEVERAL = 10        -- seconds the game may take from one of them to the next

function ns.Character()
    local name, realm = UnitName("player"), GetRealmName()
    return realm and realm ~= "" and name .. "-" .. realm or name     -- not every client has realms
end

-- the saved records of the character you play, the oldest first; the lists show only those
function ns.Mine(records)
    local mine, me = {}, ns.Character()
    for _, record in ipairs(records) do
        -- the first ones were saved with an empty realm
        if record.character:gsub("%-$", "") == me then mine[#mine + 1] = record end
    end
    return mine
end

function ns.MyPosts()
    return ns.Mine(AuctionMagicPosted)
end

-- saves one auction of what is pending; without an id, Sold.lua finds its auction
local function Save(post, auctionID)
    local now = time()
    post.saved = post.saved + 1
    table.insert(AuctionMagicPosted, {
        time = now, link = post.link, quantity = post.quantity, price = post.price, bid = post.bid,
        character = post.character, id = auctionID, expires = post.hours and now + post.hours * 3600,
        cut = post.cut,
    })
end

-- No more is told of what is pending: saves those created that the game told of only in number.
local function Finish()
    local post = pending
    pending = nil
    if not post or post.saved >= post.created then return end
    while post.saved < post.created do Save(post) end
    ns.RefreshPosted()
end

local function FinishSoon()
    local post = pending
    C_Timer.After(SETTLE, function()
        if post and pending == post then Finish() end
    end)
end

-- Is the game still creating several auctions, one after the other? What is put up
-- meanwhile would be taken for one of them.
function ns.PuttingUpSeveral()
    return pending ~= nil and pending.at ~= nil and GetTime() - pending.at < SEVERAL
end

local function Sent(location, duration, quantity, count, bid, buyout)
    Finish()
    local link = location and C_Item.DoesItemExist(location) and C_Item.GetItemLink(location)
    pending = link and {
        link = link, quantity = quantity, price = buyout or bid, bid = not buyout or nil,
        character = ns.Character(), cut = ns.CutOf(location, quantity),
        hours = HOURS[duration],
        count = count, saved = 0, created = 0,
    } or nil
end

hooksecurefunc(C_AuctionHouse, "PostCommodity", function(location, duration, quantity, price)
    Sent(location, duration, quantity, 1, nil, price)
end)
-- of single items, each becomes an auction of its own
hooksecurefunc(C_AuctionHouse, "PostItem", function(location, duration, quantity, bid, buyout)
    Sent(location, duration, 1, quantity, bid, buyout)
end)

---------------------------------------------------------------------------
-- events

local HANDLERS = {
    -- A post that is refused, or not confirmed, never gets here; the next one replaces it.
    AUCTION_HOUSE_AUCTION_CREATED = function(auctionID)
        if not pending then return end
        Save(pending, auctionID ~= 0 and auctionID or nil)
        if pending.saved >= pending.count then pending = nil else pending.at = GetTime() end
        ns.RefreshPosted()
    end,
    -- Of several put up at once. Whether the event above comes for each is not certain; this
    -- one tells how many there are.
    AUCTION_MULTISELL_UPDATE = function(created, total)
        if not pending or pending.count < 2 or pending.count ~= total then return end
        pending.created, pending.at = math.max(pending.created, created), GetTime()
        if created >= total then FinishSoon() end
    end,
    AUCTION_MULTISELL_FAILURE = function()
        if pending and pending.count > 1 then FinishSoon() end
    end,
}

ns.OnEvents(HANDLERS)
