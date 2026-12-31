-- A small box that is always on the screen, also away from the auction house: the profit
-- of today and the potential one (Profit.lua). It starts again at midnight; the profit of
-- all time is in its tooltip and in the footer of the "Posted" window. It
-- follows what you buy, put up and sell. It sits in the free space at the bottom left of
-- the screen; drag it to move it; a click opens or closes the "Posted" window; /amprofit
-- hides the box or shows it again.

local _, ns = ...

local PADDING, GAP, HEIGHT = 16, 6, 62     -- GAP: between the two rows
-- its center, from the bottom left corner of the screen: midway between the screen's edge
-- and the action bar's gryphon, and between the chat and the bottom
local CENTER_X, CENTER_Y = 205, 44
local LABEL_GAP, COIN_GAP = 10, 6           -- before the widest price, and between its coins
local FADED = 0.5         -- opacity of the potential profit, as in the window

-- Saved per account: { hidden = true if it is off, point, relativePoint, x, y = where you
-- dragged it }. Always read it through the global: the saved copy replaces this table
-- when it loads.
AuctionMagicProfitBox = AuctionMagicProfitBox or {}

local box

-- One row: a label, a text per coin, and one behind them for sales not counted yet
local function NewRow(point, y, alpha)
    local function Text()
        local text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        text:SetAlpha(alpha)
        return text
    end
    local row = { Label = Text(), Coins = { Text(), Text(), Text() }, More = Text() }
    row.Label:SetPoint(point, box, "LEFT", PADDING, y)
    row.Label:SetTextColor(1, 0.82, 0)
    row.More:SetPoint("LEFT", row.Coins[3], "RIGHT", 4, 0)
    row.More:SetTextColor(0.125, 1, 0.125)
    return row
end

-- green for a profit, red with a minus for a loss, as ns.ProfitText
local function FillRow(row, label, copper, more)
    local coins, loss = row.Coins, copper < 0
    row.Label:SetText(label .. ":")
    ns.SetCoins(coins[1], coins[2], coins[3], math.abs(copper), loss and "-" or nil)
    for _, coin in ipairs(coins) do
        if loss then coin:SetTextColor(1, 0.25, 0.25) else coin:SetTextColor(0.125, 1, 0.125) end
    end
    row.More:SetText(more and "+?" or "")
end

-- Lines the coins up: each column is as wide as the wider of its two texts. The box
-- becomes as wide as that takes.
local function Align()
    local rows = { box.Earned, box.Potential }
    local function Widest(textOf)
        return math.max(textOf(rows[1]):GetStringWidth(), textOf(rows[2]):GetStringWidth())
    end
    local right, gap = Widest(function(row) return row.Label end), LABEL_GAP
    for i = 1, 3 do
        local width = Widest(function(row) return row.Coins[i] end)
        if width > 0 then
            right, gap = right + gap + width, COIN_GAP
        end
        for _, row in ipairs(rows) do
            row.Coins[i]:ClearAllPoints()
            row.Coins[i]:SetPoint("RIGHT", row.Label, "LEFT", right, 0)
        end
    end
    local more = Widest(function(row) return row.More end)
    box:SetWidth(PADDING * 2 + right + (more > 0 and more + 4 or 0))
end

local function Fill()
    local earned, potential = ns.ProfitsToday()
    local _, _, selling = ns.Profits()
    FillRow(box.Earned, "Profit today", earned, selling)
    FillRow(box.Potential, "With auctions", potential)
    Align()
end

local function ShowTooltip()
    GameTooltip:SetOwner(box, "ANCHOR_TOP")
    GameTooltip:AddLine("Auction Magic")
    GameTooltip:AddLine("Profit today: what sold today brought in, less what you spent today.", 1, 1, 1)
    GameTooltip:AddLine("+?: maybe more sold; it is counted at the auction house or, once an auction has ended, from your mail.", 1, 1, 1)
    GameTooltip:AddLine("With auctions: the same if all that is still up sells.", 1, 1, 1)
    GameTooltip:AddLine(ns.ProfitText("All time", (ns.Profits())))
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

    box.Earned = NewRow("BOTTOMLEFT", GAP / 2, 1)
    box.Potential = NewRow("TOPLEFT", -GAP / 2, FADED)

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
events:SetScript("OnEvent", function()
    ns.RefreshProfitBox()
    -- a new day starts from nothing
    local day = date("%Y-%m-%d")
    C_Timer.NewTicker(30, function()
        if date("%Y-%m-%d") == day then return end
        day = date("%Y-%m-%d")
        ns.RefreshProfitBox()
    end)
end)
