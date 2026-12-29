-- The Hunter window: the items you hunt (Hunter.lua), each with what the game's page of an
-- item shows, only smaller. With more than fit below each other it grows wider, by a column
-- at a time, as far as the screen goes; the rest scroll. The "Hunter" button on the auction
-- house opens it; "Hunt" on an item's page adds that item, as "Add" does in the window. It can be dragged.
-- What is in an item's card is in Card.lua.

local _, ns = ...
local Hunter, Card, Buyer, Scan, ui = ns.Hunter, ns.HunterCard, ns.Buyer, ns.Scan, ns.ui
local Tooltip = ns.Tooltip

local HEIGHT = 538                       -- as high as the auction house
local CARD_WIDTH, GAP = 375, 6           -- of an item (Hunter.xml), and between two columns
local BORDERS = 36                       -- left and right of the items, with the scroll bar
local ROWS = 3                           -- items that fit below each other
local TOP_HEIGHT, BOTTOM_HEIGHT = 58, 8
local INTERVAL = 0.2                     -- seconds between checks for something to look up

local window
local layout                             -- of the items
local dragging, moved                    -- is it being dragged; was it ever?
local hooks = {}                         -- "Hunt" buttons, by the page they are on

---------------------------------------------------------------------------
-- adding the item open at the auction house

-- the item key a page of the auction house shows, or nil
local function ItemOn(page)
    if page.itemKey then return page.itemKey end
    local itemID = page.GetItemID and page:GetItemID()
    return itemID and C_AuctionHouse.MakeItemKey(itemID) or nil
end

local function OpenItem()
    for page in pairs(hooks) do
        if page:IsVisible() then return ItemOn(page) end
    end
end

local function PaintAdd()
    for page, button in pairs(hooks) do
        local itemKey = ItemOn(page)
        button:SetEnabled(itemKey ~= nil and not Hunter.Find(itemKey))
    end
    if window then
        local itemKey = OpenItem()
        window.Add:SetEnabled(itemKey ~= nil and not Hunter.Find(itemKey))
        window.Add.disableTooltipTitle = itemKey and "This item is here already."
            or "Open an item at the auction house first."
    end
end

local function Add(itemKey)
    if not itemKey then return end
    window:Show()
    window:Raise()
    Hunter.Add(itemKey)
    EventRegistry:TriggerEvent("AuctionMagic.HunterOpened", window, true)
end

---------------------------------------------------------------------------
-- the window

function ns.HunterShown()
    return window ~= nil and window:IsVisible()
end

local function PaintStatus()
    local left, text = Hunter.Left(), ""
    if left > 0 then
        text = Scan.Running() and "Updates after the scan" or Buyer.state ~= "idle" and "Updates after the purchase"
            or ("Updating, %d left"):format(left)
    else
        local oldest
        for _, hunt in ipairs(Hunter.List()) do
            local at = Hunter.State(hunt).time
            if at and (not oldest or at < oldest) then oldest = at end
        end
        if oldest then
            local minutes = math.floor((time() - oldest) / 60)
            text = minutes < 1 and "Updated just now" or ("Updated %d min ago"):format(minutes)
        end
    end
    window.Status:SetText(text)
end

local function Paint()
    if not ns.HunterShown() then return end
    PaintStatus()
    PaintAdd()
    window.ScrollBox:ForEachFrame(Card.Paint)
end

-- once per frame at most
ns.HunterChanged = ns.Soon(0, Paint, ns.HunterShown)

local function Width(columns) return BORDERS + columns * (CARD_WIDTH + GAP) - GAP end

-- As many columns as the items need, if there is room to the right. The auction house may
-- move, and this window with it.
local function Fit()
    if dragging then return end
    local house = AuctionHouseFrame:GetRight()
    local left = moved and window:GetLeft() or house and house + 2
    local columns = 1
    if left then
        local right = UIParent:GetRight() * UIParent:GetEffectiveScale() / window:GetEffectiveScale()
        local room = math.floor((right - left - BORDERS + GAP) / (CARD_WIDTH + GAP))
        columns = math.max(1, math.min(math.ceil(#Hunter.List() / ROWS), room))
    end
    if columns == window.Columns then return end
    window.Columns = columns                 -- KeyboardNavigator goes by it too
    layout:SetStride(columns)
    window:SetWidth(Width(columns))          -- the list lays itself out anew
end

-- an item was added (last = true) or removed
function ns.HunterListChanged(last)
    PaintAdd()
    if not window then return end
    local list = Hunter.List()
    window.Empty:SetShown(#list == 0)
    Fit()
    window.ScrollBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
    if last then window.ScrollBox:ScrollToEnd() end
    ns.HunterChanged()
end

local function BuildTop()
    local add = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    add:SetSize(110, 22)
    add:SetPoint("TOPLEFT", 12, -29)
    add:SetText("Add")
    add:SetMotionScriptsWhileDisabled(true)
    add:SetScript("OnClick", function() Add(OpenItem()) end)
    Tooltip(add, "Add", "Adds the item that is open at the auction house. Click an item in its list to open it.")
    window.Add = add

    local update = CreateFrame("Button", nil, window, "RefreshButtonTemplate")     -- the game's own
    update:SetPoint("TOPRIGHT", -8, -24)
    update:SetScript("OnClick", function()
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        Hunter.Update()
    end)
    Tooltip(update, "Update", "Looks up the prices of the items in this window again, and nothing else.")
    window.Update = update

    window.Status = window:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    window.Status:SetPoint("RIGHT", update, "LEFT", -3, 0)
end

local function BuildList()
    local inset = window.Inset
    inset:ClearAllPoints()
    inset:SetPoint("TOPLEFT", window, "TOPLEFT", 9, 3 - TOP_HEIGHT)
    inset:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -5, BOTTOM_HEIGHT - 1)
    local scrollBox = CreateFrame("Frame", nil, inset, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", 4, -4)
    scrollBox:SetPoint("BOTTOMRIGHT", -18, 4)
    local bar = CreateFrame("EventFrame", nil, inset, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 5, -2)
    bar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 5, 2)
    layout = CreateScrollBoxListGridView(1, 0, 0, 0, 0, GAP, 0)
    layout:SetElementInitializer("AuctionMagicHunterItemTemplate", Card.Init)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, bar, layout)
    window.ScrollBox = scrollBox

    window.Empty = inset:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    window.Empty:SetPoint("TOP", 0, -24)
    window.Empty:SetWidth(Width(1) - 80)
    window.Empty:SetText("Nothing to hunt yet. Open an item at the auction house and press Hunt, next to Back.")
end

local function BuildWindow(house)
    window = CreateFrame("Frame", "AuctionMagicHunterFrame", house, "ButtonFrameTemplate")
    window:Hide()
    window:SetSize(Width(1), HEIGHT)
    window.Columns = 1
    window:SetPoint("TOPLEFT", house, "TOPRIGHT", 2, 0)
    window:SetFrameStrata("DIALOG")          -- over the Auction Magic window
    window:SetToplevel(true)
    window:SetClampedToScreen(true)
    window:EnableMouse(true)
    window:SetMovable(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", function(self)
        dragging = true
        self:StartMoving()
    end)
    window:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self:SetUserPlaced(false)            -- the game must not save where it is
        -- held by its left edge, so that it grows to the right
        local left, top = self:GetLeft(), self:GetTop()
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        dragging, moved = false, true
        Fit()
    end)
    ButtonFrameTemplate_HidePortrait(window)
    window:SetTitle("Hunter")
    window.CloseButton:SetScript("OnClick", function() window:Hide() end)
    BuildTop()
    BuildList()

    window:SetScript("OnShow", function()
        ns.HunterListChanged()
        Hunter.Update(true)
        -- KeyboardNavigator works this window from the keyboard; Add says when an item was added
        EventRegistry:TriggerEvent("AuctionMagic.HunterOpened", window)
    end)
    window:SetScript("OnHide", function()
        dragging = false
        Card.DropEdit()                      -- what isn't saved is dropped
        if Hunter.Buying() then Buyer.Stop() end
        PaintAdd()
        if house:IsShown() then ns.Auto.Kick() end       -- the background lookups go on
    end)
    ns.Every(window, INTERVAL, function()
        Fit()
        Hunter.Step()
        PaintStatus()
        PaintAdd()
    end)
    house:HookScript("OnHide", function() window:Hide() end)     -- closed on the next visit
    window.HuntButtons = {}
    ui.hunter = window
end

-- on the auction house's title bar, left of "Auction Magic"
local function BuildToggle(house)
    local toggle = CreateFrame("Button", nil, house, "UIPanelButtonTemplate")
    toggle:SetSize(70, 20)
    -- left of that button (100 wide, 28 from the edge: Window\Window.lua), which may not be
    -- there yet: the game doesn't run what waits for the auction house in a fixed order
    toggle:SetPoint("TOPRIGHT", house, "TOPRIGHT", -130, -1)
    toggle:SetFrameLevel(house:GetFrameLevel() + 600)     -- over the title bar
    toggle:SetText("Hunter")
    toggle:SetScript("OnClick", function() window:SetShown(not window:IsShown()) end)
    window.ToggleButton = toggle             -- for KeyboardNavigator, as is HuntButtons
    Tooltip(toggle, "Hunter", "Opens or closes the window with the items you hunt: their prices now, and a button to buy each.")
end

-- "Hunt" next to "Back" on the pages of one item
local function BuildHunt(page, setter)
    if not (page and page.BackButton) then return end
    local hunt = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    hunt:SetSize(70, 22)
    hunt:SetPoint("LEFT", page.BackButton, "RIGHT", 4, 0)
    hunt:SetText("Hunt")
    hunt:SetMotionScriptsWhileDisabled(true)
    hunt:SetScript("OnClick", function() Add(ItemOn(page)) end)
    Tooltip(hunt, "Hunt", "Adds this item to the Hunter window. Greyed out if it is there already.")
    hooks[page] = hunt
    table.insert(window.HuntButtons, hunt)
    if page[setter] then hooksecurefunc(page, setter, PaintAdd) end
end

ns.OnAuctionHouseLoaded(function()
    local house = AuctionHouseFrame
    if not (house and CreateScrollBoxListLinearView and CreateScrollBoxListGridView and ScrollUtil) then return end      -- Window\Window.lua warns
    BuildWindow(house)
    BuildToggle(house)
    BuildHunt(house.CommoditiesBuyFrame, "SetItemIDAndPrice")
    BuildHunt(house.ItemBuyFrame, "SetItemKey")
    hooksecurefunc(ns, "UpdateBuyButton", function() ns.HunterChanged() end)
end)
