-- One row of the window's list (template AuctionMagicResultRowTemplate in
-- Row.xml): icon, name, auction price, vendor price, what
-- disenchanting it gives and earns on average, the return, a box for how many units to buy, and a Buy button.

local _, ns = ...
local Looks, Buyer, ui = ns.Looks, ns.Buyer, ns.ui
local Money = ns.Money

-- the row the current purchase belongs to; a lookup started from an item's
-- single row carries on in its cheapest price row
local function IsMine(data)
    return Buyer.rowID ~= nil and (Buyer.rowID == data.rowKey
        or (Buyer.rowID == data.keyID and data.first))
end

local function ShowName(button, data)
    local text = data.name or ("item:" .. data.itemID)
    if data.price then
        text = string.format("%s |cff33ff99x%d|r", text, data.quantity)
    elseif data.quantity and data.quantity > 1 then
        text = string.format("%s |cff808080x%d|r", text, data.quantity)
    end
    button.Name:SetText(text)
    local color = data.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[data.quality]
    if color then
        button.Name:SetTextColor(color.r, color.g, color.b)
    else
        button.Name:SetTextColor(1, 1, 1)
    end
    button.Name:SetAlpha((data.price and not data.first) and 0.75 or 1)
end

local function ShowRowTooltip(button, data)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(data.itemID)
    GameTooltip:AddLine(" ")
    if data.price then
        local units, cost, profit = Looks.TierPlan(data.look, data.price, ui.wantQty[data.rowKey])
        GameTooltip:AddDoubleLine("At this price", string.format("%d @ %s", data.quantity, Money(math.floor(data.auction))), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine(ns.ProfitName() .. " each", Money(math.floor(data.profit)), 1, 1, 1, 0.1, 1, 0.1)
        GameTooltip:AddDoubleLine(string.format("Buying %d costs", units), Money(cost), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine(ns.ProfitName(), Money(profit), 1, 1, 1, 0.1, 1, 0.1)
        local _, _, all = Looks.Plan(data.look)
        GameTooltip:AddDoubleLine("Worth buying, all prices",
            string.format("%d of %d listed", data.look.units, data.listed or 0), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
        GameTooltip:AddDoubleLine(ns.ProfitName() .. ", all prices", Money(all), 0.7, 0.7, 0.7, 0.1, 1, 0.1)
    else
        GameTooltip:AddDoubleLine(ns.ProfitName() .. " each (cheapest)", Money(data.profit), 1, 1, 1, 0.1, 1, 0.1)
        GameTooltip:AddLine("Press Buy to look up every price worth buying; each gets its own row.", 0.7, 0.7, 0.7, true)
    end
    ns.Disenchant.AddToTooltip(GameTooltip, data.itemID, data.auction)
    GameTooltip:Show()
end

-- quantity box: defaults to max (every unit listed, or after a lookup every
-- unit at this price)
local function SetUpQtyBox(qty, rk, maxQty)
    local wantQty = ui.wantQty
    if not qty:HasFocus() then
        qty:SetText(tostring(wantQty[rk] or maxQty))
    end
    qty:SetScript("OnTextChanged", function(self, userInput)
        if not userInput then return end
        local n = tonumber(self:GetText())
        if n and n >= maxQty then n = nil end   -- max
        wantQty[rk] = n
    end)
    qty:SetScript("OnEnterPressed", EditBox_ClearFocus)
    qty:SetScript("OnEscapePressed", EditBox_ClearFocus)
    qty:SetScript("OnEditFocusLost", function(self)
        if self:GetText() == "" then wantQty[rk] = nil end
        self:SetText(tostring(wantQty[rk] or maxQty))
    end)
end

local function SetUpBuyButton(buy, data, qty)
    buy:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    buy:SetScript("OnClick", function(_, mouse)
        qty:ClearFocus()
        local mine = IsMine(data)
        if mouse == "RightButton" then
            if mine then Buyer.Stop() end
        elseif mine and (Buyer.state == "ready" or Buyer.state == "confirm") then
            Buyer.Next()
        elseif not mine then
            Buyer.StartRow(data)
        end
    end)
    -- the row's own tooltip; hovering does nothing else
    buy:SetScript("OnEnter", function(self) ShowRowTooltip(self:GetParent(), data) end)
    buy:SetScript("OnLeave", GameTooltip_Hide)
end

-- the profit (by vendor or by disenchanting, whichever is picked) as a share of the price
local function ReturnText(data)
    local worth = ns.Worth(data.itemID) or data.worth
    local percent = math.floor(ns.Return(worth - data.auction, data.auction) * 100 + 0.5)
    return string.format("|cff%s%d%%|r", percent < 0 and "ff4040" or "1aff1a", percent)
end

local function ShowDisenchant(button, data)
    button.Disenchant:SetText(ns.Disenchant.Text(data.itemID))
    button.DisenchantProfit:SetText(ns.Disenchant.ProfitText(data.itemID, data.auction))
    button.Return:SetText(ReturnText(data))
end

-- the scroll box's element initializer
function ns.InitRow(button, data)
    local rk = data.rowKey
    -- before a lookup: every unit listed; after: the units at this price
    local maxQty = data.quantity or 1
    if ui.wantQty[rk] and ui.wantQty[rk] >= maxQty then ui.wantQty[rk] = nil end   -- back to max

    button.data = data
    button.Icon:SetTexture(data.icon)
    ShowName(button, data)
    button.Auction:SetText(Money(math.floor(data.auction)))
    button.Vendor:SetText((data.vendor or 0) > 0 and Money(data.vendor) or "|cff808080-|r")
    ShowDisenchant(button, data)
    button.Stripe:SetShown(button.GetElementDataIndex and button:GetElementDataIndex() % 2 == 0)

    button:SetScript("OnEnter", function(self) ShowRowTooltip(self, data) end)
    button:SetScript("OnLeave", GameTooltip_Hide)
    -- open the item in the auction house to buy it
    button:SetScript("OnClick", function()
        if AuctionHouseFrame and AuctionHouseFrame.SelectBrowseResult then
            AuctionHouseFrame:SelectBrowseResult(data.result)
        end
    end)

    SetUpQtyBox(button.Qty, rk, maxQty)
    SetUpBuyButton(button.BuyBtn, data, button.Qty)
    ns.UpdateRowButton(button)
end

-- a material's price came: show it in the rows
function ns.UpdateDisenchant()
    if not ui.list then return end
    ui.list.ScrollBox:ForEachFrame(function(button)
        if button.data then ShowDisenchant(button, button.data) end
    end)
end

-- the row's Buy button follows the purchase it belongs to
function ns.UpdateRowButton(button)
    local buy, data = button.BuyBtn, button.data
    if not (buy and data) then return end
    if not IsMine(data) then
        buy:SetText("Buy")
        buy:SetEnabled(Buyer.state == "idle")
        return
    end
    local s = Buyer.state
    if Buyer.Waiting() then s = "pricing" end
    if s == "ready" or s == "confirm" then
        buy:SetText(#Buyer.queue > 1 and string.format("Next %d", #Buyer.queue) or "Buy!")
        buy:SetEnabled(true)
    else
        buy:SetText("...")
        buy:SetEnabled(true)                -- busy; right-click stops
    end
end
