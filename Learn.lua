-- Learns which items vendors refuse: remembers what was last offered to a
-- merchant, and marks it when the server answers "Vendors don't buy this item."

local _, ns = ...

local REFUSAL_WINDOW = 3 -- seconds between the sale attempt and the error
local VENDOR_REFUSES = ERR_VENDOR_DOESNT_BUY or "Vendors don't buy this item."

local lastOfferedID, lastOfferedTime

local function MerchantOpen()
    return MerchantFrame and MerchantFrame:IsShown()
end

local function RememberBagItem(bag, slot)
    if not MerchantOpen() then return end
    local itemID = bag and slot and C_Container.GetContainerItemID(bag, slot)
    if itemID then
        lastOfferedID, lastOfferedTime = itemID, GetTime()
    end
end

hooksecurefunc(C_Container, "UseContainerItem", RememberBagItem)
hooksecurefunc(C_Container, "PickupContainerItem", RememberBagItem)

local function RefusedItemID()
    -- dragged onto the merchant: it is usually still on the cursor
    local kind, cursorID = GetCursorInfo()
    if kind == "item" and cursorID then return cursorID end
    if lastOfferedID and GetTime() - lastOfferedTime <= REFUSAL_WINDOW then
        return lastOfferedID
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("UI_ERROR_MESSAGE")
events:SetScript("OnEvent", function(_, _, _, message)   -- errorType, message
    if message ~= VENDOR_REFUSES or not MerchantOpen() then return end
    local itemID = RefusedItemID()
    lastOfferedID = nil
    if not itemID or ns.IsUnsellable(itemID) then return end
    AuctionMagicUnsellable[itemID] = true
    local link = select(2, C_Item.GetItemInfo(itemID)) or ("item " .. itemID)
    ns.Print("vendors don't buy " .. link .. "; its price is hidden from now on.")
end)
