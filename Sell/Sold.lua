-- Follows what became of the items you put up (Posted.lua): sold, partly sold, cancelled
-- or run out. The game tells only while the auction house is open, and only about the
-- character you play: its list of your auctions is asked for now and then. A single item
-- is also marked sold when the game's message about it comes, wherever you are.
--
-- A post gets: id (of its auction), seen (it was in the game's list), expires (time),
-- sold (how many so far) and state: nil while it is up, or
--   "sold"
--   "cancelled"
--   "ended"      gone, but it may have run out as well as sold
-- and selling = true while some of a stack sold, but not yet known how many; and changed (time): when the last of this was noticed, which may be later than it was.

local _, ns = ...
local Buyer, Scan, MyPosts = ns.Buyer, ns.Scan, ns.MyPosts

local RENEW = 30          -- seconds until the game's list is asked for again
local INTERVAL = 0.5      -- seconds between checks whether to ask
local SETTLE = 2          -- seconds until a new auction must be in the game's list
local LONGEST = 48        -- hours an auction lasts at most

local atAuctionHouse = false
local asked = nil         -- when the list was last asked for, this visit
local askSoon = false
local cancelling = {}     -- auctions you asked to cancel, by id
local lastCancel = nil    -- the latest of them

---------------------------------------------------------------------------
-- comparing with the game's list

-- what the game lists, by auction: { active = units, sold = units, left = seconds }
local function OwnAuctions()
    local own = {}
    for _, auction in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
        local entry = own[auction.auctionID] or { active = 0, sold = 0 }
        own[auction.auctionID] = entry
        entry.itemID = auction.itemKey.itemID
        if auction.status == Enum.AuctionStatus.Sold then
            entry.sold = entry.sold + (auction.quantity or 1)
            entry.paid = auction.buyoutAmount or auction.bidAmount      -- for all of them
        else
            entry.active = entry.active + (auction.quantity or 1)
            entry.left = auction.timeLeftSeconds
            entry.price = auction.buyoutAmount or auction.bidAmount
        end
    end
    return own
end

-- could this auction be that post's?
local function Fits(post, entry)
    if entry.active > 0 then return entry.price == post.price and entry.active <= post.quantity end
    return entry.sold == post.quantity and post.price ~= nil and entry.paid == post.price * post.quantity
end

-- finds the auctions of posts saved without one, by item, price and quantity
local function Adopt(posts, own)
    local taken = {}
    for _, post in ipairs(posts) do
        if post.id then taken[post.id] = true end
    end
    for _, post in ipairs(posts) do
        if not post.id and (not post.state or post.state == "ended") then
            local itemID = ns.ToItemID(post.link)
            for id, entry in pairs(own) do
                if not taken[id] and entry.itemID == itemID and Fits(post, entry) then
                    post.id, taken[id] = id, true
                    break
                end
            end
        end
    end
end

-- returns the state and how many are sold
local function Judge(post, entry, now)
    if post.state == "cancelled" then
        -- what the game lists as sold in full was taken for cancelled by mistake
        if entry and entry.active == 0 and entry.sold >= post.quantity then return "sold", post.quantity end
        return post.state, post.sold
    end
    if entry and entry.active > 0 then
        -- also puts right what was taken for sold by mistake
        post.seen = true
        if entry.left then post.expires = now + entry.left end
        local sold = post.quantity - entry.active
        return nil, sold > 0 and sold or nil
    end
    if entry then return "sold", post.quantity end
    -- Not listed: it is gone, unless the list is older than the auction. Before its time
    -- is up it can only have sold, as cancelling is noticed.
    if post.state == "sold" or not asked or post.time > asked - SETTLE then return post.state, post.sold end
    local expires = post.expires or post.time + LONGEST * 3600
    if now < expires then return "sold", post.quantity end
    return "ended", post.sold
end

local function Check()
    if not asked then return end
    if C_AuctionHouse.HasFullOwnedAuctionResults and not C_AuctionHouse.HasFullOwnedAuctionResults() then return end
    local posts, own, now, changed = MyPosts(), OwnAuctions(), time(), false
    Adopt(posts, own)
    for _, post in ipairs(posts) do
        local state, sold = Judge(post, post.id and own[post.id], now)
        if post.selling then post.selling, changed = nil, true end
        if state ~= post.state or sold ~= post.sold then
            post.state, post.sold, post.changed, changed = state, sold, now, true
        end
    end
    if changed then ns.RefreshPosted() end
end

---------------------------------------------------------------------------
-- asking for the list

-- not while buying, scanning or putting things up, nor while an item is open to buy;
-- the game's own list of your auctions asks by itself
local function MayAsk()
    local house = AuctionHouseFrame
    if not (house and house:IsShown()) or not C_AuctionHouse.IsThrottledMessageSystemReady() then return false end
    if Buyer.state ~= "idle" or Buyer.inFlight or Scan.Running() or ns.Posting.Busy() then return false end
    for _, name in ipairs({ "ItemBuyFrame", "CommoditiesBuyFrame", "AuctionsFrame" }) do
        if house[name] and house[name]:IsShown() then return false end
    end
    return true
end

local function Step()
    if not atAuctionHouse then return end
    if asked and not askSoon and time() - asked < RENEW then return end
    if MayAsk() then C_AuctionHouse.QueryOwnedAuctions({}) end
end

hooksecurefunc(C_AuctionHouse, "QueryOwnedAuctions", function() asked, askSoon = time(), false end)
hooksecurefunc(C_AuctionHouse, "CancelAuction", function(auctionID)
    cancelling[auctionID], lastCancel = true, auctionID
    Adopt(MyPosts(), OwnAuctions())      -- so that its post is known by then
end)

---------------------------------------------------------------------------
-- events

-- your posts still up that a sale may be of: the one of that auction, or else by name
local function PostsSold(name, auctionID)
    local named = {}
    for _, post in ipairs(MyPosts()) do
        if not post.state then
            if auctionID and post.id == auctionID then return { post } end
            if ns.NameInLink(post.link) == name then named[#named + 1] = post end
        end
    end
    return named
end

-- "A buyer has been found for your auction of %s." The game writes that in the chat by
-- itself on this event; CHAT_MSG_SYSTEM does not come for it.
-- Marks the item as sold, the oldest if the auction is not known. Of several units some
-- may be left, which only the game's list tells: a stack is marked as selling until then.
-- Either way it is shown on the screen (SoldToast.lua).
local function OnNotification(kind, text, auctionID)
    if kind ~= Enum.AuctionHouseNotification.AuctionSold then return end
    askSoon = true
    local name = ns.NameInLink(text) or text
    local posts = PostsSold(name, auctionID)
    ns.ShowSale(name, posts)
    local stack
    for _, post in ipairs(posts) do
        if post.quantity == 1 then
            post.state, post.sold, post.changed = "sold", 1, time()
            return ns.RefreshPosted()
        end
        stack = stack or post
    end
    if stack then
        stack.selling = true
        ns.RefreshPosted()
    end
end

-- Only what you asked to cancel counts: the event may also come for an auction that sold.
-- The game's list tells what became of the others.
local function OnCanceled(auctionID)
    local id = auctionID and auctionID ~= 0 and auctionID or lastCancel
    askSoon = true
    if not id or not cancelling[id] then return end
    cancelling[id] = nil
    for _, post in ipairs(MyPosts()) do
        if post.id == id then
            post.state, post.changed = "cancelled", time()
            return ns.RefreshPosted()
        end
    end
end

local HANDLERS = {
    AUCTION_HOUSE_SHOW = function() atAuctionHouse = true end,
    AUCTION_HOUSE_CLOSED = function() atAuctionHouse, asked = false, nil end,
    OWNED_AUCTIONS_UPDATED = Check,
    AUCTION_CANCELED = OnCanceled,
    AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION = OnNotification,
}

local frame = CreateFrame("Frame")
for event in pairs(HANDLERS) do frame:RegisterEvent(event) end
frame:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
local elapsed = 0
frame:SetScript("OnUpdate", function(_, passed)
    elapsed = elapsed + passed
    if elapsed < INTERVAL then return end
    elapsed = 0
    Step()
end)
