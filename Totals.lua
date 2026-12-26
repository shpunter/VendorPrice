-- Adds up your own auctions on the auction house's Auctions tab: the money on
-- its way from what sold, and what the rest brings in if it all sells. Shown
-- to the left of the Cancel Auction button.

local _, ns = ...

-- the copper coming from sold auctions, and the asking price of the unsold ones
local function Totals()
    local sold, listed = 0, 0
    for _, info in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
        if info.status == Enum.AuctionStatus.Sold then
            sold = sold + (info.buyoutAmount or info.bidAmount or 0)    -- for the whole stack
        else
            -- the buyout is for one item; an auction without one counts its bid
            listed = listed + (info.buyoutAmount or info.bidAmount or 0) * (info.quantity or 1)
        end
    end
    return sold, listed
end

ns.OnAuctionHouseLoaded(function()
    local auctions = AuctionHouseFrame and AuctionHouseFrame.AuctionsFrame
    local cancel = auctions and auctions.CancelAuctionButton
    if not cancel then return end

    -- a child of the button, so it is hidden with it on the Bids tab
    local frame = CreateFrame("Frame", nil, cancel)
    frame:SetSize(1, 1)
    frame:SetPoint("RIGHT", cancel, "LEFT", -12, 0)
    local text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("RIGHT")

    local function Update()
        local sold, listed = Totals()
        text:SetText(("|cff20ff20Sold:|r %s    |cffffd100Listed:|r %s"):format(
            ns.Money(sold), ns.Money(listed)))
    end

    frame:RegisterEvent("OWNED_AUCTIONS_UPDATED")
    frame:SetScript("OnEvent", Update)
    frame:SetScript("OnShow", Update)
    Update()
end)
