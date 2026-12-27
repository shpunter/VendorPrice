-- Shows for two and a half seconds, above your cast bar, what of yours was just sold: its icon, its
-- name and what it brings after the auction house's cut. Sold.lua calls it when the game tells
-- of a sale, wherever you are. How many of a stack sold it does not tell; the money comes
-- from your posts, and is left out if they do not agree. Several sales at once are shown
-- above each other. /amsold shows an example.

local _, ns = ...

local SHOWN, FADING = 2.5, 0.3     -- seconds in all, and how many of them it fades out
local ABOVE, HEIGHT, GAP = 14, 54, 4     -- the first one's distance from your cast bar
local NO_BAR = 220                 -- the height above the screen's bottom if the bar has no place
local ICON, PADDING = 36, 10
local NO_ICON = 134400             -- the question mark

local toasts = {}                  -- by place, from the cast bar up; hidden ones are free

local function Build(place)
    local toast = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    toast:Hide()
    toast:SetHeight(HEIGHT)
    toast.above = ABOVE + (place - 1) * (HEIGHT + GAP)
    toast:SetClampedToScreen(true)
    toast:SetFrameStrata("FULLSCREEN_DIALOG")      -- over the auction house and our windows
    toast:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    toast:SetBackdropColor(0, 0, 0, 0.9)
    toast:SetBackdropBorderColor(0.6, 0.6, 0.6)

    toast.Icon = toast:CreateTexture(nil, "ARTWORK")
    toast.Icon:SetSize(ICON, ICON)
    toast.Icon:SetPoint("LEFT", PADDING, 0)
    toast.Name = toast:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    toast.Name:SetPoint("TOPLEFT", toast.Icon, "TOPRIGHT", PADDING, -1)
    toast.Detail = toast:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    toast.Detail:SetPoint("BOTTOMLEFT", toast.Icon, "BOTTOMRIGHT", PADDING, 1)

    toast.Fade = toast:CreateAnimationGroup()
    local alpha = toast.Fade:CreateAnimation("Alpha")
    alpha:SetFromAlpha(1)
    alpha:SetToAlpha(0)
    alpha:SetStartDelay(SHOWN - FADING)
    alpha:SetDuration(FADING)
    toast.Fade:SetScript("OnFinished", function() toast:Hide() end)
    return toast
end

-- Puts it over the middle of the cast bar, wherever that is now. It is not anchored to the bar:
-- the game takes the bar out of its layout while you are not casting.
local function Place(toast)
    local bar = PlayerCastingBarFrame or CastingBarFrame
    local x, top = bar and bar:GetCenter(), bar and bar:GetTop()
    toast:ClearAllPoints()
    if x and top then
        local scale = bar:GetEffectiveScale() / toast:GetEffectiveScale()
        toast:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x * scale, top * scale + toast.above)
    else
        toast:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, NO_BAR + toast.above)
    end
end

-- the first free place
local function Free()
    local place = 1
    while toasts[place] and toasts[place]:IsShown() do place = place + 1 end
    toasts[place] = toasts[place] or Build(place)
    return toasts[place]
end

-- What it brings, as far as the posts it may be tell. Of a stack it is not known how many
-- sold, and a starting bid may have been raised.
local function DetailText(posts)
    local price, each
    for _, post in ipairs(posts) do
        if post.bid or not post.price or (price and price ~= post.price) then return "Sold" end
        price = post.price
        each = each or post.quantity > 1
    end
    if not price then return "Sold" end
    return ("Sold: |cff20ff20+%s|r%s"):format(ns.Money(math.floor(price * ns.KEPT + 0.5)), each and " each" or "")
end

-- posts: those of yours that are still up and have this name
function ns.ShowSale(name, posts)
    local link = posts[1] and posts[1].link
    local toast = Free()
    toast.Icon:SetTexture(C_Item.GetItemIconByID(link or name) or NO_ICON)
    toast.Name:SetText(link or name)
    toast.Detail:SetText(DetailText(posts))
    toast:SetWidth(PADDING * 3 + ICON + math.max(toast.Name:GetStringWidth(), toast.Detail:GetStringWidth()))
    Place(toast)
    toast:Show()
    toast.Fade:Play()
end

SLASH_AUCTIONMAGICSOLD1 = "/amsold"
SlashCmdList.AUCTIONMAGICSOLD = function()
    local posts = ns.MyPosts()
    local last = posts[#posts]
    ns.ShowSale(last and ns.NameInLink(last.link) or "Example item", { last })
end
