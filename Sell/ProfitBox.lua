-- A small box that is always on the screen, also away from the auction house: the profit
-- so far and the potential one, as in the footer of the "Posted" window (Posted.lua). It
-- follows what you buy, put up and sell. It sits in the free space at the bottom left of
-- the screen; drag it to move it; a click opens or closes the "Posted" window; /amprofit
-- hides the box or shows it again.

local _, ns = ...

local PADDING, GAP, HEIGHT = 16, 18, 42
-- its center, from the bottom left corner of the screen: midway between the screen's edge
-- and the action bar's gryphon, and between the chat and the bottom
local CENTER_X, CENTER_Y = 205, 44
local FADED = 0.5         -- opacity of the potential profit, as in the window

-- Saved per account: { hidden = true if it is off, point, relativePoint, x, y = where you
-- dragged it }. Always read it through the global: the saved copy replaces this table
-- when it loads.
AuctionMagicProfitBox = AuctionMagicProfitBox or {}

local box

local function Fill()
    local earned, potential, selling = ns.Profits()
    box.Earned:SetText(ns.ProfitText("Profit", earned, selling))
    box.Potential:SetText(ns.ProfitText("Potential", potential))
    box:SetWidth(PADDING * 2 + GAP + box.Earned:GetStringWidth() + box.Potential:GetStringWidth())
end

local function ShowTooltip()
    GameTooltip:SetOwner(box, "ANCHOR_TOP")
    GameTooltip:AddLine("Auction Magic")
    GameTooltip:AddLine("Profit: what sold brought in, less all you spent.", 1, 1, 1)
    GameTooltip:AddLine("+?: more sold; how much is counted at the auction house.", 1, 1, 1)
    GameTooltip:AddLine("Potential: the same if all that is still up sells.", 1, 1, 1)
    GameTooltip:AddLine("Click to list what you sold and bought, drag to move, /amprofit to hide.", 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function Place()
    local saved = AuctionMagicProfitBox
    box:ClearAllPoints()
    if saved.point then
        box:SetPoint(saved.point, UIParent, saved.relativePoint, saved.x, saved.y)
    else
        box:SetPoint("CENTER", UIParent, "BOTTOMLEFT", CENTER_X, CENTER_Y)
    end
end

local function StopMoving()
    box:StopMovingOrSizing()
    local saved, _ = AuctionMagicProfitBox
    saved.point, _, saved.relativePoint, saved.x, saved.y = box:GetPoint(1)
end

local function Build()
    box = CreateFrame("Button", "AuctionMagicProfitBoxFrame", UIParent, "BackdropTemplate")
    box:SetHeight(HEIGHT)
    box:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    box:SetBackdropColor(0, 0, 0, 0.8)
    box:SetBackdropBorderColor(0.6, 0.6, 0.6)

    box.Earned = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    box.Earned:SetPoint("LEFT", PADDING, 0)
    box.Potential = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    box.Potential:SetPoint("LEFT", box.Earned, "RIGHT", GAP, 0)
    box.Potential:SetAlpha(FADED)

    box:SetMovable(true)
    box:SetClampedToScreen(true)
    box:SetDontSavePosition(true)            -- it is kept in the saved table instead
    box:RegisterForDrag("LeftButton")
    box:SetScript("OnDragStart", box.StartMoving)
    box:SetScript("OnDragStop", StopMoving)
    box:SetScript("OnClick", ns.TogglePosted)
    box:SetScript("OnEnter", ShowTooltip)
    box:SetScript("OnLeave", GameTooltip_Hide)
    Place()
end

-- something was bought, put up or sold, or the box was switched on or off
function ns.RefreshProfitBox()
    if AuctionMagicProfitBox.hidden then
        if box then box:Hide() end
        return
    end
    if not box then Build() end
    Fill()
    box:Show()
end

SLASH_AUCTIONMAGICPROFIT1 = "/amprofit"
SlashCmdList.AUCTIONMAGICPROFIT = function()
    AuctionMagicProfitBox.hidden = not AuctionMagicProfitBox.hidden or nil
    ns.RefreshProfitBox()
    if AuctionMagicProfitBox.hidden then ns.Print("the profit box is hidden; /amprofit shows it again.") end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")         -- what was saved is loaded by then
events:SetScript("OnEvent", ns.RefreshProfitBox)
