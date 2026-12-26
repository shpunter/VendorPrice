-- Shared by every file of the addon: what a vendor pays for an item, and
-- small helpers. Each file gets the addon's private table as `ns`.
--
-- Some items carry a sell price in the client's data that the server refuses
-- ("Vendors don't buy this item."), and the client has no flag for them. Those
-- come from a built-in list plus any the addon learns when a sale is refused
-- (Learn.lua); for them no price is shown anywhere.

local addonName, ns = ...

-- known items whose client sell price vendors refuse
local KNOWN_UNSELLABLE = {
    [5530] = true, -- Blinding Powder (client lists 1s 25c)
}

-- saved per account; filled in when a vendor refuses an item. Always read it
-- through the global: the saved copy replaces this table when it loads.
AuctionMagicUnsellable = AuctionMagicUnsellable or {}

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
    if name ~= addonName then return end
    AuctionMagicUnsellable = AuctionMagicUnsellable or {}
    self:UnregisterEvent("ADDON_LOADED")
end)

function ns.ToItemID(item)
    if type(item) == "number" then return item end
    if not item then return nil end
    return (C_Item.GetItemInfoInstant(item))
end

function ns.IsUnsellable(item)
    local itemID = ns.ToItemID(item)
    if not itemID then return false end
    return KNOWN_UNSELLABLE[itemID] or AuctionMagicUnsellable[itemID] or false
end

-- what a vendor pays: nil while the item isn't cached yet, 0 if vendors won't buy it
function ns.VendorPrice(item)
    local sellPrice = select(11, C_Item.GetItemInfo(item))
    if sellPrice == nil then return nil end
    if ns.IsUnsellable(item) then return 0 end
    return sellPrice
end

-- kept global for macros and other addons
AuctionMagic_IsUnsellable = ns.IsUnsellable
AuctionMagic_VendorPrice = ns.VendorPrice

---------------------------------------------------------------------------
-- helpers

function ns.Money(copper)
    if GetMoneyString then return GetMoneyString(copper, true) end
    return GetCoinTextureString(copper)
end

function ns.Print(msg)
    print("|cff33ff99Auction Magic:|r " .. msg)
end

function ns.Warn(msg)
    print("|cffff8000Auction Magic:|r " .. msg)
end

-- runs fn once the game's auction house UI is loaded (now, if it already is)
function ns.OnAuctionHouseLoaded(fn)
    if C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI") then
        fn()
    else
        EventUtil.ContinueOnAddOnLoaded("Blizzard_AuctionHouseUI", fn)
    end
end
