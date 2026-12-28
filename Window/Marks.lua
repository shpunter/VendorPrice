-- A dot on each category of gear in the auction house, for the best return in it (by vendor or
-- by disenchanting, whichever is picked in the window): red from 50%, yellow from 40%,
-- green from 30%, none below that. Two red dots from 100%, three from 200%, four from
-- 300%. Gray: not scanned yet; pulsing: being scanned
-- (Sweep.lua). One with others inside gets its color once all of them are scanned;
-- until then a count next to the dot says how many are ("3/8").

local _, ns = ...

local SIZE = 14
local STEP = 9            -- from one red dot to the next
local RED = "Interface\\COMMON\\Indicator-Red"
local LOOKS = {           -- for each of Sweep.LEVELS: the dot, and how many
    { RED, 4 },
    { RED, 3 },
    { RED, 2 },
    { RED, 1 },
    { "Interface\\COMMON\\Indicator-Yellow", 1 },
    { "Interface\\COMMON\\Indicator-Green", 1 },
}
local MOST = 4            -- dots on one category
local GRAY = "Interface\\COMMON\\Indicator-Gray"

local marks = {}          -- by button: { dot, more, pulse, count, node }; more: the dots left of it
local stale = false       -- something changed since the marks were last drawn

-- the category a button of the list stands for
local function NodeOf(info)
    if info.type == "category" then return AuctionCategories[info.categoryIndex] end
    -- only what is inside the picked category is listed
    local top, sub = AuctionHouseFrame.CategoriesList:GetSelectedCategory()
    local node = AuctionCategories[top]
    if info.type == "subCategory" then
        return node and node.subCategories and node.subCategories[info.subCategoryIndex]
    end
    node = node and node.subCategories and node.subCategories[sub]
    return node and node.subCategories and node.subCategories[info.subSubCategoryIndex]
end

-- the dot for a category, and how many of them; nil: none
local function LookFor(state, best)
    if state ~= "done" then return state and GRAY, 1 end
    for i, least in ipairs(ns.Sweep.LEVELS) do
        if best >= least then return unpack(LOOKS[i]) end
    end
end

local function Draw(mark)
    local state, best, count, total
    if mark.node then state, best, count, total = ns.Sweep.State(mark.node) end
    local texture, dots = LookFor(state, best)
    mark.dot:SetShown(texture ~= nil)
    if texture then mark.dot:SetTexture(texture) end
    for i, dot in ipairs(mark.more) do dot:SetShown(texture ~= nil and i < dots) end
    mark.count:SetText(total and state ~= "done" and count .. "/" .. total or "")
    if state == "scanning" then
        if not mark.pulse:IsPlaying() then mark.pulse:Play() end
    else
        mark.pulse:Stop()
    end
end

local function DrawAll()
    local list = AuctionHouseFrame and AuctionHouseFrame.CategoriesList
    if not (list and list:IsVisible()) then return end   -- drawn once it is shown
    stale = false
    for _, mark in pairs(marks) do Draw(mark) end
end

local DrawSoon = ns.Soon(0.1, DrawAll)

function ns.RefreshMarks()
    stale = true
    DrawSoon()
end

local function NewMark(button)
    local dot = button:CreateTexture(nil, "OVERLAY")
    dot:SetSize(SIZE, SIZE)
    dot:SetPoint("RIGHT", button, "RIGHT", -6, 0)
    local more = {}
    for i = 1, MOST - 1 do
        local extra = button:CreateTexture(nil, "OVERLAY")
        extra:SetSize(SIZE, SIZE)
        extra:SetPoint("RIGHT", dot, "RIGHT", -i * STEP, 0)
        extra:SetTexture(RED)
        extra:Hide()
        more[i] = extra
    end
    local count = button:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    count:SetPoint("RIGHT", dot, "LEFT", -1, 0)
    local pulse = dot:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.2)
    fade:SetDuration(0.6)
    fade:SetSmoothing("IN_OUT")
    return { dot = dot, more = more, pulse = pulse, count = count }
end

ns.OnAuctionHouseLoaded(function()
    if not (AuctionHouseFilterButton_SetUp and AuctionCategories
            and AuctionHouseFrame and AuctionHouseFrame.CategoriesList) then
        ns.Warn("couldn't find the auction house's categories; they won't be marked.")
        return
    end
    -- the game sets a button up again whenever it stands for another category
    hooksecurefunc("AuctionHouseFilterButton_SetUp", function(button, info)
        local mark = marks[button]
        if not mark then
            mark = NewMark(button)
            marks[button] = mark
        end
        mark.node = NodeOf(info)
        Draw(mark)
        if stale then DrawSoon() end
    end)
end)
