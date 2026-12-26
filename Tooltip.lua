-- Adds the vendor sell price to item tooltips wherever the game leaves it out
-- (the auction house hides it on purpose; elsewhere it only shows at a merchant).

local _, ns = ...

local SELL_PRICE_LINE = Enum.TooltipDataLineType.SellPrice

local function FormatMoney(copper)
    if MoneyFormatterUtil and GameTooltipMoneyFormat then
        return MoneyFormatterUtil.FormatMoney(copper, GameTooltipMoneyFormat)
    end
    return GetCoinTextureString(copper)
end

local function TooltipItemID(tooltip, data)
    if data and data.id then return data.id end
    if tooltip.GetPrimaryTooltipData then
        local primary = tooltip:GetPrimaryTooltipData()
        if primary and primary.id then return primary.id end
    end
    if tooltip.GetItem then
        local _, link = tooltip:GetItem()
        return ns.ToItemID(link)
    end
end

local function HasSellPriceLine(data)
    if not data.lines then return false end
    for _, line in ipairs(data.lines) do
        if line.type == SELL_PRICE_LINE and line.price then
            return true
        end
    end
    return false
end

local function AddUnsellableLine(tooltip)
    tooltip:AddLine("Vendors won't buy this", 0.6, 0.6, 0.6)
end

-- hide the game's own "Sell Price" line for items vendors refuse
if TooltipDataProcessor.AddLinePreCall and SELL_PRICE_LINE then
    TooltipDataProcessor.AddLinePreCall(SELL_PRICE_LINE, function(tooltip)
        local itemID = TooltipItemID(tooltip)
        if itemID and ns.IsUnsellable(itemID) then
            return true -- skip the line
        end
    end)
end

local function AddVendorPrice(tooltip, data)
    if tooltip.isShopping then return end            -- comparison tooltips
    if not tooltip.AddLine then return end

    local itemID = TooltipItemID(tooltip, data)
    if not itemID then return end

    if ns.IsUnsellable(itemID) then return AddUnsellableLine(tooltip) end
    if HasSellPriceLine(data) then return end        -- game already shows it

    local sellPrice = ns.VendorPrice(itemID)
    if not sellPrice then return end

    if sellPrice == 0 then
        AddUnsellableLine(tooltip)
    else
        tooltip:AddLine(string.format("%s: %s", SELL_PRICE, FormatMoney(sellPrice)), 1, 1, 1)
    end
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, AddVendorPrice)
