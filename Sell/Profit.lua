-- The profit: of all time at the left of the footer of the "Posted" window (Posted.lua), of
-- today in the box (ProfitBox.lua). And the sums it is made of.

local _, ns = ...

-- A stack sold in part counts for both; what was cancelled or ended, for neither. Third and
-- fourth: the same after the cut of the auction house each is in.
local function ActiveAndSold(posts)
    local active, sold, activeKept, soldKept = 0, 0, 0, 0
    for _, post in ipairs(posts) do
        local price, units = post.price or 0, post.sold or 0
        sold = sold + price * units
        soldKept = soldKept + ns.AfterCut(price * units, post.cut)
        if not post.state then
            local left = price * (post.quantity - units)
            active, activeKept = active + left, activeKept + ns.AfterCut(left, post.cut)
        end
    end
    return active, sold, activeKept, soldKept
end

-- Did some sell, or may have before it ran out (Mail.lua), but it is not yet known how many?
local function Selling(posts)
    for _, post in ipairs(posts) do
        if post.selling and not post.state then return true end
    end
    return ns.MailMayTell(posts)
end

ns.ActiveAndSold = ActiveAndSold     -- the window shows these too
ns.Selling = Selling

-- What sold brought in after the auction house's cut, less all you spent; and the same
-- if what is still up sells too. Third: true if more sold or may have, but not yet known how many.
function ns.Profits()
    local posts = ns.MyPosts()
    local _, _, active, sold = ActiveAndSold(posts)
    local spent = 0
    for _, purchase in ipairs(ns.MyPurchases()) do spent = spent + (purchase.total or 0) end
    return sold - spent, sold + active - spent, Selling(posts)
end

-- The same for today: what sold today, less what you spent today; and if all that is
-- still up sells too, whenever you put it up.
function ns.ProfitsToday()
    local posts, sold, spent = ns.MyPosts(), 0, 0
    for _, post in ipairs(posts) do
        sold = sold + ns.AfterCut((post.price or 0) * ns.SoldToday(post), post.cut)
    end
    for _, purchase in ipairs(ns.MyPurchases()) do
        if ns.IsToday(purchase.time) then spent = spent + (purchase.total or 0) end
    end
    local _, _, active = ActiveAndSold(posts)
    return sold - spent, sold + active - spent
end

-- green for a profit, red with a minus for a loss
-- `more`: some sales are not in it yet
function ns.ProfitText(label, copper, more)
    local money = ns.Money(math.abs(copper))
    return ("|cffffd100%s:|r %s%s|r%s"):format(label, copper < 0 and "|cffff4040-" or "|cff20ff20", money,
        more and " |cff20ff20+?|r" or "")
end
