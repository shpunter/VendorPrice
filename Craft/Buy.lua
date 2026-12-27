-- "Buy reagents", on the recipe's page in the professions window: buys at auction what
-- you lack to craft the recipe once; when you have that, what you lack to craft it
-- once more, and so on. The game allows one purchase per press, so each
-- press buys one reagent, through the buyer of the Auction Magic window (Buyer.lua):
-- it pays at once if the price is no higher than the one shown, else it asks first.
--
-- Not bought: what a merchant sells for less, and items not sold by the unit.

local _, ns = ...
local Prices, Recipes, Buyer, ui = ns.Prices, ns.Recipes, ns.Buyer, ns.ui

local WIDTH, HEIGHT = 120, 22
local PAUSE = 1                -- seconds after the last purchase until a press starts anew
local LEFT, RIGHT = 28, 20     -- margins of the page, as in Form.lua

local form, button

local function AtAuctionHouse()
    return ui.frame ~= nil and AuctionHouseFrame:IsShown()
end

local function Money(copper) return ns.Money(math.floor(copper + 0.5)) end
local function Gray(text) return "|cff808080" .. text .. "|r" end

-- as the game counts them on the page
local function Have(itemID)
    if ItemUtil and ItemUtil.GetCraftingReagentCount then
        return ItemUtil.GetCraftingReagentCount(itemID) or 0
    end
    return C_Item.GetItemCount(itemID, true) or 0
end

---------------------------------------------------------------------------
-- What was bought goes to the mailbox. Until it is taken out it counts as yours, so
-- another press doesn't buy it again. Not saved: a reload forgets it.

local coming = {}         -- by item ID: { n, have = how many you had when last counted }

function ns.ReagentBought(entry)
    local c = coming[entry.itemID] or { n = 0, have = Have(entry.itemID) }
    c.n = c.n + entry.quantity
    coming[entry.itemID] = c
end

function ns.ReagentFailed(entry)
    local c = coming[entry.itemID]
    if not c then return end
    c.n = c.n - entry.quantity
    if c.n <= 0 then coming[entry.itemID] = nil end
end

local function CountArrived()
    for itemID, c in pairs(coming) do
        local have = Have(itemID)
        if have > c.have then c.n = c.n - (have - c.have) end
        c.have = have
        if c.n <= 0 then coming[itemID] = nil end
    end
end

---------------------------------------------------------------------------
-- what to buy

-- the reagents of the recipe shown: { { itemID, n } }
local function Reagents()
    local list = {}
    for _, slot in ipairs(form:GetSlotsByReagentType(Enum.CraftingReagentType.Basic) or {}) do
        local schematic = slot:GetReagentSlotSchematic()
        local reagent = schematic and schematic.reagents[1]
        if reagent and reagent.itemID and schematic.quantityRequired > 0 then
            list[#list + 1] = { reagent.itemID, schematic.quantityRequired }
        end
    end
    return list
end

local function Mailed(itemID) return coming[itemID] and coming[itemID].n or 0 end

-- How many crafts to buy for: one more than what you have is enough for. Only what
-- the auction house can supply counts, so that a missing thread doesn't stop the rest.
local function Crafts(reagents)
    local enough
    for _, reagent in ipairs(reagents) do
        local itemID, n = reagent[1], reagent[2]
        local info = Prices.Plan(itemID, 1) > 0
            and C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(itemID))
        if info and info.isCommodity then
            local covered = math.floor((Have(itemID) + Mailed(itemID)) / n)
            enough = math.min(enough or covered, covered)
        end
    end
    return (enough or 0) + 1
end

-- Returns the purchases for Buyer.StartReagents, what they cost, lines for the
-- tooltip: { left, right }, and for how many crafts that is, with what you have.
local function Plan(recipeID)
    local list, total, lines = {}, 0, {}
    local reagents = Reagents()
    local crafts = Crafts(reagents)
    local function Line(n, itemID, right)
        lines[#lines + 1] = { string.format("%d %s", n, Recipes.Name(itemID)), right }
    end
    for _, reagent in ipairs(reagents) do
        local itemID = reagent[1]
        local mailed = Mailed(itemID)
        local lack = reagent[2] * crafts - Have(itemID)
        if lack > 0 and mailed > 0 then Line(math.min(lack, mailed), itemID, Gray("in your mailbox")) end
        lack = lack - mailed
        if lack > 0 then
            local units, cost, merchant, short = Prices.Plan(itemID, lack)
            local itemKey = C_AuctionHouse.MakeItemKey(itemID)
            local info = units > 0 and C_AuctionHouse.GetItemKeyInfo(itemKey)
            if units > 0 and not info and AtAuctionHouse() then
                Line(units, itemID, Gray("loading"))
            elseif units > 0 and info and not info.isCommodity then
                Line(units, itemID, Gray("buy it by hand"))
            elseif units > 0 then
                Line(units, itemID, Money(cost))
                total = total + cost
                list[#list + 1] = {
                    itemKey = itemKey, itemID = itemID, name = Recipes.Name(itemID),
                    quantity = units, price = cost, recipeID = recipeID,
                }
            end
            if merchant > 0 then Line(merchant, itemID, Gray("from a merchant")) end
            if short > 0 then Line(short, itemID, Recipes.Missing(itemID)) end
        end
    end
    return list, total, lines, crafts
end

---------------------------------------------------------------------------
-- the button

local function RecipeID()
    local info = form:GetRecipeInfo()
    return info and info.recipeID
end

-- the purchase under way, if it is for reagents
local function Current()
    local entry = Buyer.state ~= "idle" and Buyer.queue[1]
    return entry and entry.recipeID and entry or nil
end

local function ShowTooltip()
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText("Buy reagents")
    local entry = Current()
    if entry then
        GameTooltip:AddDoubleLine(string.format("Next: %d %s", entry.quantity, entry.name),
            Money(entry.price), 1, 1, 1, 1, 1, 1)
        if Buyer.state == "confirm" then
            GameTooltip:AddLine("It costs more than was shown. Press to buy it at this price.", 1, 0.5, 0, true)
        end
        GameTooltip:AddLine("Right-click or Ctrl+Backspace stops.", 0.7, 0.7, 0.7)
        return GameTooltip:Show()
    end
    local list, total, lines, crafts = Plan(RecipeID())
    if crafts > 1 then
        GameTooltip:AddLine(string.format("You have enough for %d. To craft %d you need:", crafts - 1, crafts), 1, 0.82, 0, true)
    end
    for _, line in ipairs(lines) do
        GameTooltip:AddDoubleLine(line[1], line[2], 1, 1, 1, 1, 1, 1)
    end
    if #lines == 0 then GameTooltip:AddLine("You have all you need to craft this once.", 1, 1, 1, true) end
    if #list > 1 then GameTooltip:AddDoubleLine("Total", Money(total), 1, 0.82, 0, 1, 1, 1) end
    if not AtAuctionHouse() then
        GameTooltip:AddLine("Open the auction house to buy.", 1, 0.5, 0, true)
    elseif Buyer.state ~= "idle" then
        GameTooltip:AddLine("Something else is being bought.", 1, 0.5, 0, true)
    elseif #list > 0 then
        GameTooltip:AddLine("Buys what you lack for one more craft, one reagent per press. If a price went up, it asks first.",
            0.7, 0.7, 0.7, true)
    end
    GameTooltip:Show()
end

local function Paint()
    local recipeID = RecipeID()
    button:SetShown(recipeID ~= nil and form.Reagents:IsShown() and #Reagents() > 0)
    if not button:IsShown() then return end
    -- level with the "Reagents:" title
    button:ClearAllPoints()
    button:SetPoint("TOPRIGHT", form.Reagents, "TOPLEFT", form:GetWidth() - LEFT - RIGHT, 4)
    local text, enabled = "Buy reagents", false
    if Current() then
        if Buyer.Waiting() or Buyer.state == "pricing" then
            text, enabled = "Buying...", true          -- right-click stops
        elseif Buyer.state == "confirm" then
            text, enabled = "Confirm buy", true
        else
            text, enabled = string.format("Buy next (%d)", #Buyer.queue), true
        end
    elseif AtAuctionHouse() and Buyer.state == "idle" then
        local list, _, _, crafts = Plan(recipeID)
        enabled = #list > 0
        if crafts > 1 then text = "Buy more" end
    end
    button:SetText(text)
    button:SetEnabled(enabled)
    if GameTooltip:IsOwned(button) then ShowTooltip() end
end

-- once per frame at most
local waiting = false
local function Repaint()
    if waiting or not button then return end
    waiting = true
    C_Timer.After(0, function()
        waiting = false
        if form:IsVisible() then Paint() end
    end)
end

-- another recipe came up: the button is for that one now
local function Shown()
    local entry = Current()
    local recipeID = RecipeID()
    if entry and recipeID and entry.recipeID ~= recipeID then Buyer.Stop() end
    Repaint()
end

local function OnClick(_, mouse)
    local entry = Current()
    if mouse == "RightButton" then
        if entry then Buyer.Stop() end
    elseif entry then
        if (Buyer.state == "ready" or Buyer.state == "confirm") and not Buyer.Waiting() then Buyer.Next() end
    elseif Buyer.state == "idle" and AtAuctionHouse() then
        -- a press too many must not start on the next craft
        if Buyer.inFlight or (Buyer.boughtAt and GetTime() - Buyer.boughtAt < PAUSE) then return end
        local list = Plan(RecipeID())
        if #list > 0 then Buyer.StartReagents(list) end
    end
end

---------------------------------------------------------------------------

hooksecurefunc(ns, "CraftPricesChanged", Repaint)
hooksecurefunc(ns, "UpdateBuyButton", Repaint)

local events = CreateFrame("Frame")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("ITEM_KEY_ITEM_INFO_RECEIVED")      -- an item was loading
events:SetScript("OnEvent", function(_, event)
    if event == "BAG_UPDATE_DELAYED" then CountArrived() end
    Repaint()
    if event ~= "AUCTION_HOUSE_SHOW" then return end
    C_Timer.After(1, function()              -- once its window is up
        if not (button and form:IsVisible() and RecipeID()) then return end
        for _, reagent in ipairs(Reagents()) do Prices.Want(reagent[1], true) end
        Repaint()
    end)
end)

EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", function()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local found = page and page.SchematicForm
    if not (found and found.Init and found.GetSlotsByReagentType and found.Reagents) then return end   -- Form.lua warns
    form = found
    button = CreateFrame("Button", "AuctionMagicBuyReagents", form, "UIPanelButtonTemplate")   -- KeyboardNavigator finds it by name
    button:SetSize(WIDTH, HEIGHT)
    button:SetFrameLevel(form:GetFrameLevel() + 10)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:SetMotionScriptsWhileDisabled(true)   -- the tooltip says why it is greyed out
    button:SetScript("OnClick", OnClick)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", GameTooltip_Hide)
    button:Hide()
    hooksecurefunc(form, "Init", Shown)
    form:HookScript("OnShow", Shown)
    Shown()
end)
