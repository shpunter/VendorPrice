-- Reads the auction house's letters, which tell what the game's list no longer does once an
-- auction has run out (Sold.lua): how many sold, and how many came back. They are read as
-- soon as the inbox is there, before anything takes them out. Nothing is opened or taken.
--
-- A post gets: mailed = units whose sale was read of, returned = units that came back.
-- The letters don't say which auction they are of, so it is found by name, price and time;
-- sales already known are matched first, so that none counts twice.
--
-- What ran out and did not come back has sold: once the whole inbox was seen without it, a
-- post counts as sold in full. Should it come back after all, its letter puts that right.

local _, ns = ...

local LIFE = 30 * 86400    -- seconds a letter stays in the inbox
local DELAY = 3600         -- seconds from a sale until its letter comes
local SLACK = 300          -- seconds the game may be off
local LATE = 3600          -- seconds what ran out may take to come back
local SAME = 60            -- seconds the times of one letter, read twice, may differ
local MARGIN = 600         -- seconds after its end from which a post should have come back
local SETTLE = 3           -- seconds until the inbox is surely there
local LONGEST = 24 * 3600  -- seconds an auction lasts at most
local FETCH = 60           -- seconds until the game fetches the letters again
local CLOSED = 5           -- seconds after the mailbox closed that the last of it may be told

ns.MAIL_LIFE = LIFE

-- Saved per account, the letters already counted, as they may stay in the inbox: { character,
-- kind = "sale" or "back", name, units, paid, buyer, ends = when the game deletes it,
-- lost = true if it came back, but no post was found for it }.
-- Always read it through the global: the saved copy replaces this table when it loads.
AuctionMagicMails = AuctionMagicMails or {}
-- Saved too: AuctionMagicMailsSince (time), set at the first login with this file. What ran
-- out before may have come back unseen.

-- by letter: the days left as the game said last; it may not count them down by itself
local daysLeft = setmetatable({}, { __mode = "k" })

---------------------------------------------------------------------------
-- reading

-- "Strange Dust (20)" -> "Strange Dust", 20
local function SplitCount(text)
    local name, count = text:match("^(.-) %((%d+)%)$")
    return name or text, tonumber(count)
end

local function Attached(index)
    local units = 0
    for i = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
        local _, _, _, count = GetInboxItem(index, i)
        units = units + (count or 0)
    end
    return units
end

-- the letter as it is saved, or nil if it is of no sale and nothing that ran out
local function Read(index)
    local _, _, _, subject, _, _, days = GetInboxHeaderInfo(index)
    if not subject or not days then return nil end
    local mail = { character = ns.Character(), ends = math.floor(time() + days * 86400 + 0.5) }
    local kind, item, buyer, paid, _, _, _, _, _, _, count = GetInboxInvoiceInfo(index)
    if kind == "seller" then
        local name, inSubject = SplitCount(ns.NameInMessage(subject, AUCTION_SOLD_MAIL_SUBJECT) or "")
        mail.kind, mail.name = "sale", item or name
        mail.units = count and count > 0 and count or inSubject or 1
        mail.paid, mail.buyer = paid, buyer
    elseif not kind then
        local text = ns.NameInMessage(subject, AUCTION_EXPIRED_MAIL_SUBJECT)
        if not text then return nil end
        mail.kind, mail.name, mail.units = "back", (SplitCount(text)), Attached(index)
        if mail.units == 0 then return nil end      -- already taken out
    end
    if not mail.kind or mail.name == "" then return nil end
    return mail, days
end

-- How far apart in time two letters are that are otherwise the same, or nil. What is still
-- in a returned one changes as it is taken out; a buyer's name may come late.
local function Apart(mail, old, days)
    if mail.kind ~= old.kind or mail.name ~= old.name or mail.paid ~= old.paid then return nil end
    if mail.kind == "sale" and mail.units ~= old.units then return nil end
    if mail.buyer and old.buyer and mail.buyer ~= old.buyer then return nil end
    if daysLeft[old] == days then return 0 end
    local apart = math.abs(mail.ends - old.ends)
    return apart <= SAME and apart or nil
end

---------------------------------------------------------------------------
-- finding the post

local function Expires(post)
    return post.expires or post.time + LONGEST
end

local function PaidFor(post, mail)
    return post.bid or not mail.paid or mail.paid == (post.price or 0) * mail.units
end

-- the one with most units sold that no letter told of yet, then the oldest
local function PostOfSale(posts, mail, arrived)
    local best, bestKnown
    for _, post in ipairs(posts) do
        local sold, mailed = post.sold or 0, post.mailed or 0
        -- how many were sold when it was cancelled is known
        local most = post.state == "cancelled" and sold or post.quantity - (post.returned or 0)
        if ns.NameInLink(post.link) == mail.name and PaidFor(post, mail) and mailed + mail.units <= most
            and post.time <= arrived - DELAY + SLACK and arrived <= Expires(post) + DELAY + SLACK then
            local known = math.min(math.max(sold - mailed, 0), mail.units)
            if not best or known > bestKnown then best, bestKnown = post, known end
        end
    end
    return best
end

-- the one that ran out closest to when the letter came
local function PostOfReturn(posts, mail, arrived)
    local best, bestLate
    for _, post in ipairs(posts) do
        local late = arrived - Expires(post)
        -- before its time was up it can't have come back
        local soldBefore = post.state == "sold" and (post.changed or 0) < Expires(post)
        -- noticed later, "sold" may be a mistake; what the letters say is not
        local sold = (post.state == "sold" and post.mailed or post.state ~= "sold" and post.sold) or 0
        if ns.NameInLink(post.link) == mail.name and post.state ~= "cancelled" and not soldBefore
            and sold + (post.returned or 0) + mail.units <= post.quantity
            and late >= -SLACK and late <= LATE and (not best or math.abs(late) < bestLate) then
            best, bestLate = post, math.abs(late)
        end
    end
    return best
end

---------------------------------------------------------------------------
-- counting

local function CountSale(post, mail, arrived)
    post.mailed = (post.mailed or 0) + mail.units
    if post.mailed <= (post.sold or 0) then
        ns.NoteMailed(post, mail.units, arrived, SLACK)
        return false
    end
    post.saleAt = arrived - DELAY       -- its money is here, not on its way
    ns.SetSold(post, post.mailed)
    ns.NoteMailed(post, mail.units, arrived, SLACK)
    post.changed = time()
    if post.sold >= post.quantity then post.state, post.selling = "sold", nil end
    return true
end

local function CountReturn(post, mail)
    post.returned = (post.returned or 0) + mail.units
    local sold = post.quantity - post.returned
    ns.SetSold(post, sold > 0 and sold or nil)
    post.state, post.changed, post.selling = "ended", time(), nil
    return true
end

-- the letters counted before, without those the game has deleted since
local function Counted()
    local kept = {}
    for _, mail in ipairs(AuctionMagicMails) do
        if mail.ends > time() - 86400 then kept[#kept + 1] = mail end
    end
    AuctionMagicMails = kept
    return ns.Mine(kept)
end

local function ReadInbox()
    local letters = GetInboxNumItems()
    if letters == 0 then return end
    local counted, found, new, changed = Counted(), {}, {}, false
    for index = 1, letters do
        local mail, days = Read(index)
        if mail then
            local same, least
            for _, old in ipairs(counted) do
                local apart = not found[old] and Apart(mail, old, days)
                if apart and (not least or apart < least) then same, least = old, apart end
            end
            if same then
                found[same], daysLeft[same] = true, days
                same.buyer = same.buyer or mail.buyer
            else
                daysLeft[mail] = days
                new[#new + 1] = mail
            end
        end
    end
    if not new[1] then return end
    table.sort(new, function(a, b) return a.ends < b.ends end)
    local posts = ns.MyPosts()
    for _, mail in ipairs(new) do
        table.insert(AuctionMagicMails, mail)
        local arrived = mail.ends - LIFE
        if mail.kind == "sale" then
            local post = PostOfSale(posts, mail, arrived)
            if post and CountSale(post, mail, arrived) then changed = true end
        else
            local post = PostOfReturn(posts, mail, arrived)
            if post then changed = CountReturn(post, mail) else mail.lost, changed = true, true end
        end
    end
    if changed then ns.RefreshPosted() end
end

---------------------------------------------------------------------------
-- what did not come back

-- did something come back that may be this post, though it was not certain?
local function MayBeBack(post, mails)
    for _, mail in ipairs(mails) do
        local late = mail.ends - LIFE - Expires(post)
        if mail.lost and mail.name == ns.NameInLink(post.link) and late >= -SLACK and late <= LATE then return true end
    end
    return false
end

-- Ran out, and the letters have yet to tell how much of it sold? Not if it ran out before they
-- were read at all, or if what came back may be of another post: that is never known.
local function Untold(post, mails)
    local expires = Expires(post)
    return (not post.state or post.state == "ended") and not post.returned
        and expires > (AuctionMagicMailsSince or time()) and time() > expires and not MayBeBack(post, mails)
end

-- is there such a post among these?
function ns.MailMayTell(posts)
    local mails = Counted()
    for _, post in ipairs(posts) do
        if Untold(post, mails) then return true end
    end
    return false
end

local function CountNotReturned()
    if not MailFrame:IsShown() then return end
    local shown, all = GetInboxNumItems()
    if all and all > shown then return end         -- it may be among those not shown yet
    local mails, changed = Counted(), false
    for _, post in ipairs(ns.MyPosts()) do
        if Untold(post, mails) and time() > Expires(post) + MARGIN then
            ns.SetSold(post, post.quantity)
            post.state, post.changed, post.selling, changed = "sold", time(), nil, true
        end
    end
    if changed then ns.RefreshPosted() end
end

---------------------------------------------------------------------------
-- the money in the mailbox (Arriving.lua)

local fetched = nil        -- when the game last fetched the letters
local closed = nil         -- when the mailbox was closed, by GetTime()
local hooked = false

hooksecurefunc("CheckInbox", function()
    if not fetched or time() - fetched >= FETCH then fetched = time() end
end)

-- away from the mailbox the game may still have the letters of before, or none
local function AtMailbox()
    if not hooked then
        hooked = true
        MailFrame:HookScript("OnHide", function() closed = GetTime() end)
    end
    return MailFrame:IsShown() or closed ~= nil and GetTime() - closed < CLOSED
end

local function ReadMoney()
    local shown, all = GetInboxNumItems()
    local money = 0
    for index = 1, shown do
        local _, _, _, _, inLetter = GetInboxHeaderInfo(index)
        money = money + (inLetter or 0)
    end
    ns.NoteInbox(fetched or time(), money, all ~= nil and all > shown)
end

local CountSoon = ns.Soon(SETTLE, CountNotReturned)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")         -- what was saved is loaded by then
events:RegisterEvent("MAIL_INBOX_UPDATE")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        AuctionMagicMailsSince = AuctionMagicMailsSince or time()
        return
    end
    if AtMailbox() then ReadMoney() end      -- first: sales read of are then in it
    ReadInbox()
    CountSoon()
    ns.RefreshMoney()
end)
