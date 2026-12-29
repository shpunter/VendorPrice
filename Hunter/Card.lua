-- One item in the Hunter window (Window.lua): its icon and name, the quantity to buy and what
-- that costs, the sweet price and how far the cost is from it, the "Buy" button, and the
-- list of prices, with grey bars in its place until they come. The templates are in Hunter.xml.

local _, ns = ...
local Hunter, Buyer = ns.Hunter, ns.Buyer
local Money, Tooltip = ns.Money, ns.Tooltip

local PRICE_HEIGHT = 16                  -- of a line of prices (Hunter.xml)
local SKELETON = { 62, 54, 66, 50, 58, 64, 52, 60, 56 }  -- widths of the grey bars shown while prices load, by line
-- Where the gold, silver and copper of a price end, right of its label (Hunter.xml)
local COIN_ENDS = { 42, 74, 106 }        -- wide enough for the boxes of the sweet price
local SWEET_BOXES = { 27, 17, 17 }       -- widths of its boxes
local SWEET_SCALE = 0.8
local COIN_SIZE = 10
local COIN_WORTH = { 10000, 100, 1 }

local editing                            -- the sweet price being changed: { hunt, sweet = copper typed so far }

local function PaintSelected(row)
    row.Selected:SetShown(row.tier.taken or false)
end

local unshown = { SetText = function() end }     -- takes the text of a coin there is no place for

-- How much cheaper the line is than the one below it; nothing if they are the same. In
-- silver and copper, or from one gold on in gold and silver.
local function PaintStep(row, step)
    local large, small = row.ChangeLarge, row.ChangeSmall
    if step >= 10000 then
        ns.SetCoins(large, small, unshown, step, "-")
    else
        ns.SetCoins(unshown, large, small, step > 0 and step or nil, "-")
    end
end

local function InitPrice(row, tier)
    row.tier = tier
    ns.SetCoins(row.Gold, row.Silver, row.Copper, tier.unit)
    row.Quantity:SetText(tier.quantity)
    local shade = tier.own >= tier.quantity and 0.5 or 1      -- yours can't be bought
    for _, coin in ipairs({ row.Gold, row.Silver, row.Copper }) do coin:SetTextColor(shade, shade, shade) end
    row.Quantity:SetTextColor(shade, shade, shade)
    row.Stripe:SetAtlas(row:GetElementDataIndex() % 2 == 1 and "auctionhouse-rowstripe-1"
        or "auctionhouse-rowstripe-2")
    PaintStep(row, tier.step)
    PaintSelected(row)
end

-- a price next to a label, one text per coin, so the coins line up from price to price
local function NewCoins(display, label)
    local coins = {}
    for i, right in ipairs(COIN_ENDS) do
        coins[i] = display:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        coins[i]:SetPoint("RIGHT", label, "RIGHT", right, 0)
    end
    return coins
end

-- `amount` nil: a dash
local function PaintCoins(coins, amount, sign, r, g, b)
    ns.SetCoins(coins[1], coins[2], coins[3], amount, sign)
    if not amount then coins[3]:SetText("-") end
    for _, coin in ipairs(coins) do coin:SetTextColor(r or 1, g or 1, b or 1) end
end

local function IsEditing(card)
    return editing ~= nil and editing.hunt == card.hunt
end

-- the sweet price; while it is changed, as typed so far. nil: none
local function Sweet(card)
    if not IsEditing(card) then return card.hunt.sweet end
    return editing.sweet > 0 and editing.sweet or nil
end

-- What the units cost now, less what they would at the sweet price: red with a plus if
-- they cost more, green with a minus if less.
local function PaintDifference(card, units, cost)
    local sweet = Sweet(card)
    local difference = sweet and units > 0 and cost - sweet * units
    if not difference or difference == 0 then
        PaintCoins(card.Difference, difference or nil)
    elseif difference > 0 then
        PaintCoins(card.Difference, difference, "+", 1, 0.25, 0.25)
    else
        PaintCoins(card.Difference, -difference, "-", 0.25, 1, 0.25)
    end
end

-- The sweet price: a text, or boxes while it is changed; those all but the one being
-- typed in, unless `all`.
local function PaintSweet(card, all)
    local sweet, edit = Sweet(card), IsEditing(card)
    PaintCoins(card.SweetText, sweet)
    for _, coin in ipairs(card.SweetText) do coin:SetShown(not edit) end
    if edit then
        card.Edit.Icon:SetAtlas("auctionhouse-icon-checkmark")
    else
        card.Edit.Icon:SetTexture("Interface\\Buttons\\UI-GuildButton-PublicNote-Up")
        card.Edit.Icon:SetTexCoord(0, 1, 0, 1)
    end
    for i, box in ipairs(card.Sweet) do
        box:SetShown(edit)
        box.Icon:SetShown(edit)
        if all or not box:HasFocus() then
            local coin = sweet and sweet >= COIN_WORTH[i] and math.floor(sweet / COIN_WORTH[i])
            if coin and i > 1 then coin = coin % 100 end
            box:SetText(coin and tostring(coin) or "")
            box:SetCursorPosition(0)
        end
    end
end

local function PaintBuy(card, units)
    local hunt, buy, entry = card.hunt, card.Display.Buy, Hunter.Buying()
    if entry and entry.hunt == hunt then
        local ready = (Buyer.state == "ready" or Buyer.state == "confirm") and not Buyer.Waiting()
        buy:SetText(not ready and "..." or Buyer.state == "confirm" and "Confirm"
            or #Buyer.queue > 1 and ("Next (%d)"):format(#Buyer.queue) or "Buy now")
        return buy:SetEnabled(true)          -- right-click stops
    end
    -- the number, if it is not the one typed
    buy:SetText(units > 0 and units ~= hunt.want and ("Buy %d"):format(units) or "Buy")
    local why = Hunter.Obstacle(hunt)
    buy:SetEnabled(why == nil)
    buy.disableTooltipTitle = why            -- KeyboardNavigator says this
end

local function EmptyText(state)
    if not state.tiers then return state.failed and "No answer. Update to try again." or "" end
    return #state.tiers == 0 and "None for sale" or ""
end

local function PaintCard(card)
    local hunt, display = card.hunt, card.Display
    if not hunt then return end
    local state, info = Hunter.State(hunt), Hunter.Info(hunt)
    display.Icon:SetTexture(info and info.iconFileID or "Interface\\Icons\\INV_Misc_QuestionMark")
    display.Name:SetText(info and info.itemName or "...")
    local color = info and ITEM_QUALITY_COLORS[info.quality]
    display.Name:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)
    display.Available:SetText(state.failed and "No answer" or state.available and ("%d Available"):format(state.available) or "")
    if not display.Quantity:HasFocus() then display.Quantity:SetText(tostring(hunt.want)) end

    local units, cost = Hunter.Plan(hunt)
    local entry = Hunter.Buying()
    local short = cost > Buyer.Money()
    if entry and entry.hunt == hunt then     -- the purchase the next press makes
        units, cost, short = entry.quantity, entry.price, Buyer.state == "confirm"
    end
    PaintCoins(card.Unit, units > 0 and math.floor(cost / units + 0.5) or nil)
    PaintCoins(card.Total, units > 0 and cost or nil, nil, 1, short and 0.25 or 1, short and 0.25 or 1)
    PaintSweet(card)
    PaintDifference(card, units, cost)
    PaintBuy(card, units)

    local loading = Hunter.Loading(hunt)
    local bare = loading and not state.tiers
    card.Skeleton:SetShown(bare)
    card.PulseSkeleton(bare)
    card.PulsePrices(loading and not bare)                   -- the prices so far
    card.Prices.Empty:SetText(loading and "" or EmptyText(state))
    if card.tiers == state.tiers and card.shown == hunt then
        return card.ScrollBox:ForEachFrame(PaintSelected)
    end
    local tiers = state.tiers or {}
    for i, tier in ipairs(tiers) do
        local below = tiers[i + 1] and tiers[i + 1].unit or state.nextUnit      -- not shown, for the last
        tier.step = below and below - tier.unit or 0
    end
    card.ScrollBox:SetDataProvider(CreateDataProvider(tiers))
    card.tiers, card.shown = state.tiers, hunt
end

local function BuyTooltip(self)
    local card = self:GetParent():GetParent()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Buy")
    local entry = Hunter.Buying()
    if entry and entry.hunt == card.hunt then
        if Buyer.state == "confirm" then
            GameTooltip:AddLine(("The price went up to %s. Press to buy it for that."):format(Money(entry.price)), 1, 0.5, 0, true)
        end
        GameTooltip:AddLine("Right-click stops.", 1, 1, 1, true)
    else
        local why = Hunter.Obstacle(card.hunt)
        if why then
            GameTooltip:AddLine(why, 1, 0.5, 0, true)
        else
            GameTooltip:AddLine("Buys the cheapest first. If the price went up, it asks first. Items that don't stack take one press per auction.", 1, 1, 1, true)
        end
    end
    GameTooltip:Show()
end

local function ClearFocus(card)
    card.Display.Quantity:ClearFocus()
    for _, box in ipairs(card.Sweet) do box:ClearFocus() end
end

local function ClickBuy(card, mouse)
    ClearFocus(card)
    local entry = Hunter.Buying()
    if entry and entry.hunt == card.hunt then
        if mouse == "RightButton" then
            Buyer.Stop()
        elseif (Buyer.state == "ready" or Buyer.state == "confirm") and not Buyer.Waiting() then
            Buyer.Next()
        end
    elseif mouse == "LeftButton" then
        Hunter.Buy(card.hunt)
    end
end

local function BuildQuantity(card)
    local box = card.Display.Quantity
    box:SetScript("OnTextChanged", function(self, userInput)
        if userInput and card.hunt then Hunter.SetWant(card.hunt, tonumber(self:GetText()) or 0) end
    end)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:SetScript("OnEditFocusLost", function(self)
        self:HighlightText(0, 0)
        if card.hunt then self:SetText(tostring(card.hunt.want)) end
    end)
end

-- ends changing the sweet price; without `save` it stays what it was
local function EndEdit(card, save)
    if not IsEditing(card) then return end
    local sweet = editing.sweet
    ClearFocus(card)
    editing = nil
    if save then Hunter.SetSweet(card.hunt, sweet) end
    PaintCard(card)
end

local function StartEdit(card)
    editing = { hunt = card.hunt, sweet = card.hunt.sweet or 0 }
    PaintCard(card)
    ns.HunterChanged()                       -- another card may have been in edit mode
    card.Sweet[1]:SetFocus()
end

-- the button that starts changing the sweet price, and then saves it
local function BuildEdit(card)
    local edit = CreateFrame("Button", nil, card.Display)
    edit:SetSize(16, 16)
    edit:SetPoint("LEFT", card.Display.SweetLabel, "LEFT", -21, 0)     -- below the other labels
    edit.Icon = edit:CreateTexture(nil, "ARTWORK")
    edit.Icon:SetAllPoints()
    edit:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    local function ShowTooltip()
        GameTooltip:SetOwner(edit, "ANCHOR_TOP")
        GameTooltip:SetText(IsEditing(card) and "Save" or "Edit")
        GameTooltip:AddLine(IsEditing(card) and "Saves the sweet price. Escape in a box leaves it as it was."
            or "Changes the sweet price: what you would like to pay for one.", 1, 1, 1, true)
        GameTooltip:Show()
    end
    edit:SetScript("OnClick", function()
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        if IsEditing(card) then EndEdit(card, true) else StartEdit(card) end
        if GameTooltip:IsOwned(edit) then ShowTooltip() end
    end)
    edit:SetScript("OnEnter", ShowTooltip)
    edit:SetScript("OnLeave", GameTooltip_Hide)
    card.Edit = edit
end

-- a box each for the gold, silver and copper of the sweet price
local function BuildSweet(card)
    local display, boxes = card.Display, {}
    local function Take()
        local sweet = 0
        for i, box in ipairs(boxes) do sweet = sweet + (tonumber(box:GetText()) or 0) * COIN_WORTH[i] end
        editing.sweet = sweet
        ns.HunterChanged()                   -- the difference
    end
    for i, coin in ipairs({ "Gold", "Silver", "Copper" }) do
        local icon = display:CreateTexture(nil, "ARTWORK")
        icon:SetSize(COIN_SIZE, COIN_SIZE)
        icon:SetPoint("RIGHT", display.SweetLabel, "RIGHT", COIN_ENDS[i], 0)
        icon:SetTexture("Interface\\MoneyFrame\\UI-" .. coin .. "Icon")

        local box = CreateFrame("EditBox", nil, display, "InputBoxTemplate")
        box:SetScale(SWEET_SCALE)            -- its size and place are in this scale too
        box:SetSize(SWEET_BOXES[i] / SWEET_SCALE, 20)
        box:SetPoint("RIGHT", icon, "LEFT", -1, 0)
        box:SetAutoFocus(false)
        box:SetNumeric(true)
        box:SetMaxLetters(i == 1 and 4 or 2)
        box:SetScript("OnTextChanged", function(_, userInput)
            if userInput and IsEditing(card) then Take() end
        end)
        box:SetScript("OnEnterPressed", function()
            if boxes[i + 1] then boxes[i + 1]:SetFocus() else EndEdit(card, true) end
        end)
        box:SetScript("OnEscapePressed", function() EndEdit(card) end)
        box:SetScript("OnTabPressed", function()
            boxes[IsShiftKeyDown() and (i + 1) % 3 + 1 or i % 3 + 1]:SetFocus()
        end)
        box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
        box:SetScript("OnEditFocusLost", function(self)
            self:HighlightText(0, 0)
            if card.hunt then PaintSweet(card, true) end
        end)
        Tooltip(box, "Sweet price: " .. coin:lower(), "The price for one you would like to pay. Below it is how much more (+) or less (-) the quantity costs now. Enter goes to the next coin and, after the copper, saves; Escape leaves it as it was. All empty: none.")
        box.Icon = icon
        boxes[i] = box
    end
    card.Sweet = boxes
end

-- Has a frame fade out and in again and again, or stop that: Pulse(frame)(on)
local function Pulse(frame)
    local pulse = frame:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.35)
    fade:SetDuration(0.7)
    fade:SetSmoothing("IN_OUT")
    return function(on)
        if not on then pulse:Stop() elseif not pulse:IsPlaying() then pulse:Play() end
    end
end

-- Grey bars where the prices and quantities will be, while there are none yet. Laid out
-- as the lines of AuctionMagicHunterPriceTemplate (Hunter.xml).
local function BuildSkeleton(card)
    local skeleton = CreateFrame("Frame", nil, card.Prices)
    skeleton:Hide()
    skeleton:SetAllPoints(card.ScrollBox)
    local function Bar(line, right, width)
        local bar = skeleton:CreateTexture(nil, "ARTWORK")
        bar:SetColorTexture(1, 1, 1, 0.16)
        bar:SetSize(width, 8)
        bar:SetPoint("TOPRIGHT", -right, -4 - (line - 1) * PRICE_HEIGHT)
    end
    for line, width in ipairs(SKELETON) do
        Bar(line, 42, width)                 -- the price
        Bar(line, 6, line % 2 == 1 and 22 or 16)
    end
    card.Skeleton = skeleton
    card.PulseSkeleton, card.PulsePrices = Pulse(skeleton), Pulse(card.ScrollBox)
end

local function BuildPrices(card)
    local prices = card.Prices
    local scrollBox = CreateFrame("Frame", nil, prices, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", 4, -4)
    scrollBox:SetPoint("BOTTOMRIGHT", -4, 4)
    local layout = CreateScrollBoxListLinearView()
    layout:SetElementInitializer("AuctionMagicHunterPriceTemplate", InitPrice)
    -- all its lines fit, so it has no scroll bar, and the mouse wheel scrolls the window
    scrollBox:Init(layout)
    scrollBox:EnableMouseWheel(false)
    card.ScrollBox = scrollBox
end

local function BuildCard(card)
    local display = card.Display
    display.QuantityLabel:SetText(AUCTION_HOUSE_QUANTITY_LABEL or "Quantity")
    display.UnitLabel:SetText(AUCTION_HOUSE_UNIT_PRICE_LABEL or "Unit Price")
    display.TotalLabel:SetText(AUCTION_HOUSE_TOTAL_PRICE_LABEL or "Total Price")
    display.SweetLabel:SetText("Sweet")
    display.DifferenceLabel:SetText("Difference")
    card.Unit = NewCoins(display, display.UnitLabel)
    card.Total = NewCoins(display, display.TotalLabel)
    card.SweetText = NewCoins(display, display.SweetLabel)
    card.Difference = NewCoins(display, display.DifferenceLabel)
    display.Item:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local hunt = card.hunt
        if hunt.itemLevel > 0 and GameTooltip.SetItemKey then
            GameTooltip:SetItemKey(hunt.itemID, hunt.itemLevel, hunt.itemSuffix)
        else
            GameTooltip:SetItemByID(hunt.itemID)
        end
        GameTooltip:Show()
    end)
    display.Item:SetScript("OnLeave", GameTooltip_Hide)
    display.Remove:SetScript("OnClick", function() Hunter.Remove(card.hunt) end)
    Tooltip(display.Remove, "Remove", "Stops hunting this item.")
    display.Buy:SetNormalFontObject(GameFontNormalSmall)     -- "Next (12)" has to fit
    display.Buy:SetHighlightFontObject(GameFontHighlightSmall)
    display.Buy:SetDisabledFontObject(GameFontDisableSmall)
    display.Buy:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    display.Buy:SetMotionScriptsWhileDisabled(true)      -- the tooltip says why it is greyed out
    display.Buy:SetScript("OnClick", function(_, mouse) ClickBuy(card, mouse) end)
    display.Buy:SetScript("OnEnter", BuyTooltip)
    display.Buy:SetScript("OnLeave", GameTooltip_Hide)
    BuildQuantity(card)
    BuildSweet(card)
    BuildEdit(card)
    BuildPrices(card)
    BuildSkeleton(card)
end

-- the scroll box's element initializer
local function InitCard(card, hunt)
    if not card.ScrollBox then BuildCard(card) end
    if card.hunt ~= hunt then
        ClearFocus(card)                     -- while it is still the other item's
        card.hunt = hunt
    end
    PaintCard(card)
end

-- the window closed: a sweet price being changed stays what it was
local function DropEdit()
    editing = nil
end

ns.HunterCard = { Init = InitCard, Paint = PaintCard, DropEdit = DropEdit }
