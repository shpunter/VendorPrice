-- Three buttons in a row under "Create Auction" on the game's Sell tab, for materials
-- (whatever is sold in any amount): "Cut 51c", "Cut 101c" and "Cut 201c". Each puts up
-- one of the item whose prices are listed on the right, for that much less than the
-- lowest price in that list, yours included, and for the duration chosen above. The item
-- need not be in the slot: the list stays after an auction is put up, and so do the buttons.
--
-- The game has two such pages, and the Sell tab opens on the one for single items such as
-- gear. The row is there as well, but greyed out: choosing a material opens the other page.

local _, ns = ...
local Posting = ns.Posting

local CUTS = { 51, 101, 201 }     -- copper
local WIDTH, HEIGHT, GAP = 80, 22, 6

AuctionMagicCutButtons = {}       -- those of both pages; for KeyboardNavigator

local page, list                  -- the game's: the Sell tab's left side for materials, and its prices
local putUp = nil                 -- the item ID of what was put up here last, until the list is renewed

-- the lowest price listed, or nil and why there is none
local function Lowest(itemID)
    local count = C_AuctionHouse.GetNumCommoditySearchResults(itemID)
    local first = count > 0 and C_AuctionHouse.GetCommoditySearchResultInfo(itemID, 1)
    local last = count > 0 and C_AuctionHouse.GetCommoditySearchResultInfo(itemID, count)
    if not (first and last) then return nil, "There are no prices to go by." end
    -- the highest first, and the lowest not loaded yet
    if first.unitPrice > last.unitPrice and not C_AuctionHouse.HasFullCommoditySearchResults(itemID) then
        return nil, "Sort the list by the lowest price first."
    end
    return math.min(first.unitPrice, last.unitPrice)
end

-- where one of the item is: in the game's slot, else in your bags
local function Find(itemID)
    local chosen = page:GetItem()
    if chosen and chosen:IsValid() and C_Item.GetItemID(chosen) == itemID then return chosen end
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID == itemID and not info.isLocked then
                local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
                if C_AuctionHouse.IsSellItemValid(location, false) then return location end
            end
        end
    end
end

-- What a button would put up: its place and price; or nil and why not.
local function Plan(button)
    local cut = button.cut
    if button.page ~= page then
        return nil, button.page:GetItem() and "This works only for materials." or "Choose a material from your bags first."
    end
    local itemID = list.itemID
    if not itemID then return nil, "Choose an item first." end
    local lowest, why = Lowest(itemID)
    if not lowest then return nil, why end
    if lowest <= cut then return nil, "The lowest price is too low for this cut." end
    local location = Find(itemID)
    if not location then return nil, "You have none of this item to auction." end
    return location, lowest - cut
end

local function Paint()
    for _, button in ipairs(AuctionMagicCutButtons) do
        if button:IsVisible() then
            local location, why = Plan(button)
            button:SetEnabled(location ~= nil)
            button.disableTooltipTitle = not location and why or nil     -- KeyboardNavigator says this
            if GameTooltip:IsOwned(button) then button:GetScript("OnEnter")(button) end
        end
    end
end

local PaintSoon = ns.Soon(0, Paint)

local function OnClick(button)
    local itemID = list.itemID
    local location, price = Plan(button)
    if not location then return ns.Warn(price) end
    putUp = itemID                -- noted first: the game may answer during the call
    local problem = Posting.PutUpOne(location, price, page:GetDuration())
    if problem then
        putUp = nil
        ns.Warn(problem)
    end
end

local function OnEnter(button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(button:GetText())
    GameTooltip:AddLine(("Puts up one of this item for %s less than the lowest price."):format(ns.Money(button.cut)),
        1, 1, 1, true)
    local location, price = Plan(button)
    if location then
        GameTooltip:AddDoubleLine("Price", ns.Money(price), 1, 1, 1, 1, 1, 1)
    else
        GameTooltip:AddLine(price, 1, 0.25, 0.25, true)
    end
    GameTooltip:Show()
end

-- The one put up may have come from the stack in the game's slot: that is one less now,
-- or gone. The list keeps its item either way.
local function FixSlot()
    local chosen = page:GetItem()
    if not chosen then return end
    if not chosen:IsValid() then
        local itemID = list.itemID
        page:SetItem(nil)
        list:SetItemID(itemID)
    elseif page:GetQuantity() > page:GetMaxQuantity() then
        page:SetToMaxQuantity()
    end
end

local HANDLERS = {
    -- the list shows the new price, so that the next cut goes by it
    AUCTION_HOUSE_AUCTION_CREATED = function()
        if not putUp then return end
        local itemID = putUp
        putUp = nil
        C_Timer.After(0.1, function()            -- once the bags have changed
            if not page:IsVisible() then return end
            FixSlot()
            if list.itemID == itemID then
                AuctionHouseFrame:RefreshSearchResults(list.searchContext, C_AuctionHouse.MakeItemKey(itemID))
            end
        end)
    end,
    AUCTION_HOUSE_POST_ERROR = function() putUp = nil end,
    AUCTION_HOUSE_SHOW_ERROR = function() putUp = nil end,
    AUCTION_HOUSE_CLOSED = function() putUp = nil end,
    COMMODITY_SEARCH_RESULTS_UPDATED = PaintSoon,
    COMMODITY_SEARCH_RESULTS_RECEIVED = PaintSoon,
    COMMODITY_SEARCH_RESULTS_ADDED = PaintSoon,
    BAG_UPDATE_DELAYED = PaintSoon,
}

-- the row on one of the two pages, centered below the game's button
local function BuildRow(parent)
    local left = -((#CUTS - 1) * (WIDTH + GAP)) / 2
    for i, cut in ipairs(CUTS) do
        local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
        button.cut, button.page = cut, parent
        button:SetSize(WIDTH, HEIGHT)
        button:SetPoint("TOP", parent.PostButton, "BOTTOM", left + (i - 1) * (WIDTH + GAP), -10)
        button:SetFrameLevel(parent.PostButton:GetFrameLevel())     -- over what takes dragged items
        button:SetText(("Cut %dc"):format(cut))
        button:SetMotionScriptsWhileDisabled(true)       -- the tooltip says why it is greyed out
        button:SetScript("OnClick", OnClick)
        button:SetScript("OnEnter", OnEnter)
        button:SetScript("OnLeave", GameTooltip_Hide)
        table.insert(AuctionMagicCutButtons, button)
    end
    hooksecurefunc(parent, "SetItem", PaintSoon)
    parent:HookScript("OnShow", PaintSoon)
end

ns.OnAuctionHouseLoaded(function()
    local house = AuctionHouseFrame
    page, list = house and house.CommoditiesSellFrame, house and house.CommoditiesSellList
    if not (page and page.PostButton and list and list.SetItemID) then return end

    BuildRow(page)
    if house.ItemSellFrame and house.ItemSellFrame.PostButton then BuildRow(house.ItemSellFrame) end
    hooksecurefunc(list, "SetItemID", PaintSoon)
    ns.OnEvents(HANDLERS)        -- these need nothing of what the events tell
    Paint()
end)
