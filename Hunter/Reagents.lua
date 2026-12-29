-- On the recipe's page in the professions window, a small button at each reagent's price:
-- a plus adds the reagent to the items you hunt (Hunter.lua), a check mark says it is one
-- already. What a reagent is crafted from has one too. Craft\Form.lua and Craft\Blocks.lua
-- put the buttons in their places.

local _, ns = ...
local Hunter, Recipes = ns.Hunter, ns.Recipes

local SIZE = 16
local BIND_ON_PICKUP = 1

local buttons = {}                       -- by reagent slot, or icon of a material
AuctionMagicHuntReagents = {}            -- those on screen, from top to bottom; for KeyboardNavigator

local function ShowTooltip(button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText("Hunt")
    GameTooltip:AddLine(button:IsEnabled() and ("Adds %s to the Hunter window."):format(Recipes.Name(button.itemID))
        or button.disableTooltipTitle, 1, 1, 1, true)
    GameTooltip:Show()
end

local function NewButton(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(SIZE, SIZE)
    button:SetFrameLevel(parent:GetFrameLevel() + 10)
    button:SetNormalTexture("Interface\\Buttons\\UI-PlusButton-Up")
    button:SetPushedTexture("Interface\\Buttons\\UI-PlusButton-Down")
    button:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD")
    button:SetDisabledAtlas("auctionhouse-icon-checkmark")
    button:SetMotionScriptsWhileDisabled(true)       -- the tooltip says what the check mark means
    button:SetScript("OnClick", function(self)
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        Hunter.Add(C_AuctionHouse.MakeItemKey(self.itemID))
    end)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", GameTooltip_Hide)
    return button
end

-- before the reagents of a recipe are painted, and after
function ns.StartHuntButtons() wipe(AuctionMagicHuntReagents) end

function ns.EndHuntButtons()
    for _, button in pairs(buttons) do
        if not tContains(AuctionMagicHuntReagents, button) then button:Hide() end
    end
end

-- the button of a reagent, for the caller to place; nil if it can't be at auction
function ns.HuntButton(slot, parent, itemID)
    if select(14, C_Item.GetItemInfo(itemID)) == BIND_ON_PICKUP then return nil end
    local button = buttons[slot] or NewButton(parent)
    buttons[slot] = button
    button.itemID = itemID
    local hunted = Hunter.HasItem(itemID)
    button:SetEnabled(not hunted)
    button.disableTooltipTitle = hunted and "This item is in the Hunter window already." or nil
    button:Show()
    if GameTooltip:IsOwned(button) then ShowTooltip(button) end
    table.insert(AuctionMagicHuntReagents, button)
    return button
end

-- added or removed, here or in the Hunter window
hooksecurefunc(ns, "HunterListChanged", ns.RecipePageChanged)
