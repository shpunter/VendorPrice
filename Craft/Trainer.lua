-- A profession trainer's window: every recipe you haven't learned yet whose item can
-- be disenchanted gets the same figures as in the professions window (List.lua),
-- below what learning it costs. The tooltip has it all. What learning costs isn't
-- in the profit. The game loads that window when you first visit a trainer.

local _, ns = ...
local Recipes = ns.Recipes

local RIGHT, TOP = 6, 23             -- place of the figures, below the price
local NEEDS, NEEDS_SHORT = 240, 165  -- width of "Requires: ...": the game's, beside figures

local scrollBox
local outlined = setmetatable({}, { __mode = "k" })

---------------------------------------------------------------------------
-- which recipe a trainer offers

local byName             -- spell name -> spell ID; false if several share it

local function SpellNamed(name)
    if not byName then
        byName = {}
        for spellID in pairs(ns.RecipeSpells) do
            local spell = C_Spell.GetSpellName(spellID)
            if spell then byName[spell] = byName[spell] == nil and spellID or false end
        end
    end
    return byName[name] or nil
end

-- the recipe of a line you haven't learned; nil if you have, or it makes no gear
local function Offered(index)
    local name, state = GetTrainerServiceInfo(index)
    if not name or state == "used" then return nil end
    local data = C_TooltipInfo.GetTrainerService(index)
    local id = data and data.id
    if id and issecretvalue and issecretvalue(id) then id = nil end
    if not (id and ns.RecipeSpells[id]) then id = SpellNamed(name) end
    return id and Recipes.Spell(id)
end

---------------------------------------------------------------------------
-- the lines

local Repaint
local loading = {}        -- items asked for once

local function Paint(row, node)
    local index = node:GetData().skillIndex
    if not index then return end          -- a category
    local recipe = Offered(index)
    if recipe then
        if C_Item.GetItemInfo(recipe.itemID) then
            Recipes.Want(recipe)          -- its prices, on your next visit to the auction house
        elseif not loading[recipe.itemID] then
            loading[recipe.itemID] = true
            Item:CreateFromItemID(recipe.itemID):ContinueOnItemLoad(Repaint)
        end
    end
    local f = Recipes.Figures(recipe)
    local mark = ns.ShowFigures(row, f, RIGHT, TOP)
    row.subText:SetWidth(f and NEEDS_SHORT or NEEDS)
    if mark and not outlined[mark] then   -- easier to read on the golden lines
        outlined[mark] = true
        for _, text in ipairs({ mark.spend, mark.profit }) do
            local font, size = text:GetFont()
            text:SetFont(font, size, "OUTLINE")
        end
    end
end

local function ShownInTooltip()
    local info = GameTooltip:IsShown() and GameTooltip.GetPrimaryTooltipInfo and GameTooltip:GetPrimaryTooltipInfo()
    return info and info.getterName == "GetTrainerService"
end

-- once per frame at most
local waiting = false
function Repaint()
    if waiting or not scrollBox then return end
    waiting = true
    C_Timer.After(0, function()
        waiting = false
        if not scrollBox:IsVisible() then return end
        scrollBox:ForEachFrame(Paint)
        if ShownInTooltip() then GameTooltip:RefreshData() end
    end)
end
hooksecurefunc(ns, "CraftPricesChanged", Repaint)

---------------------------------------------------------------------------
-- the tooltip

TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, function(tooltip)
    if tooltip ~= GameTooltip then return end
    local info = tooltip:GetProcessingTooltipInfo()
    if not info or info.getterName ~= "GetTrainerService" then return end
    local recipe = Offered(info.getterArgs[1])
    local f = Recipes.Figures(recipe)
    if not f then return end
    tooltip:AddLine(" ")
    tooltip:AddLine("Craft and disenchant: " .. Recipes.Name(recipe.itemID), 0.2, 1, 0.6)
    Recipes.AddToTooltip(tooltip, f)
end)

EventUtil.ContinueOnAddOnLoaded("Blizzard_TrainerUI", function()
    local box = ClassTrainerFrame and ClassTrainerFrame.ScrollBox
    if not box then
        ns.Warn("couldn't find the trainer's list; its crafting profits are off.")
        return
    end
    scrollBox = box
    box:RegisterCallback(ScrollBoxListMixin.Event.OnInitializedFrame, function(_, row, node) Paint(row, node) end, {})
    Repaint()
end)
