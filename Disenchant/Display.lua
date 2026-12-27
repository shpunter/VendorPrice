-- What an item disenchants into, as text: for the columns of the Auction Magic window
-- and for tooltips, also those of other addons.

local _, ns = ...
-- from the files loaded before this one
local Disenchant, materials = ns.Disenchant, ns.DisenchantTable.materials
local Average = Disenchant.Average

local RARE = 1            -- outcomes below this chance (%) are only in the tooltip
local LINES = 2           -- materials shown in the column; the tooltip has them all

-- without the copper once there is silver, so a range fits its column
local function Short(copper)
    if copper >= 100 then copper = math.floor(copper / 100) * 100 end
    return ns.Money(copper)
end

-- what one outcome sells for, written by `format`: a range if its count varies
local function MoneyText(outcome, format)
    local known = Disenchant.Price(outcome[1])
    if not known then return "..." end               -- still looked up
    if not known.price then return "no price" end
    local low, high = format(known.price * outcome[2]), format(known.price * outcome[3])
    return low == high and low or low .. " - " .. high
end

-- the material's icon and how many
local function CountText(outcome)
    local low, high = outcome[2], outcome[3]
    return string.format("|T%s:14:14:0:0:64:64:5:59:5:59|t %s",
        tostring(C_Item.GetItemIconByID(outcome[1]) or 134400),    -- 134400: question mark
        low == high and tostring(low) or low .. "-" .. high)
end
Disenchant.CountText = CountText

-- the column: a line with chance, material and money for each of the likeliest materials
function Disenchant.Text(itemID)
    local outcomes = Disenchant.Outcomes(itemID)
    if not outcomes then return "|cff808080-|r" end
    local lines = {}
    for _, o in ipairs(outcomes) do
        if o[4] >= RARE and #lines < LINES then
            lines[#lines + 1] = string.format("|cff33ff99%d%%|r %s  %s",
                math.floor(o[4] + 0.5), CountText(o), MoneyText(o, Short))
        end
    end
    return table.concat(lines, "\n")
end

-- a profit in green, a loss in red
local function ProfitText(profit, format)
    local copper = math.floor(math.abs(profit) + 0.5)
    if profit < 0 and copper > 0 then return "|cffff4040-" .. format(copper) .. "|r" end
    return "|cff1aff1a" .. format(copper) .. "|r"
end

-- the column: average profit of buying one at this auction price to disenchant it
function Disenchant.ProfitText(itemID, auction)
    local outcomes = Disenchant.Outcomes(itemID)
    if not outcomes then return "|cff808080-|r" end
    local average, state = Average(outcomes)
    if state == "loading" then return "|cff808080...|r" end
    if not average then return "|cff808080no price|r" end
    return ProfitText(average - auction, Short)
end

-- the material's icon, how many and its name
local function MaterialText(outcome)
    return CountText(outcome) .. " " .. (C_Item.GetItemInfo(outcome[1]) or ("item " .. outcome[1]))
end

-- an outcome with its chance
local function ChanceText(outcome)
    return string.format("%s%% %s", math.floor(outcome[4] * 10 + 0.5) / 10, MaterialText(outcome))
end

local function AddLearnedLine(tooltip, learnedFrom)
    if learnedFrom == 0 then return end
    tooltip:AddLine(string.format("Corrected by %d |4disenchant:disenchants; of yours", learnedFrom), 0.7, 0.7, 0.7)
end

-- Every material that disenchanting all these items may give: list of
-- { material, min, max, average }, most first, and how many of the items it is
-- unknown for. A material that isn't certain to come has a min of 0.
local function Total(items)
    local list, byMaterial, unknown = {}, {}, 0
    for _, item in ipairs(items) do
        local outcomes = Disenchant.Outcomes(item)
        if not outcomes then unknown = unknown + 1 end
        for _, o in ipairs(outcomes or {}) do
            local t = byMaterial[o[1]]
            if not t then
                t = { o[1], 0, 0, 0 }
                byMaterial[o[1]] = t
                list[#list + 1] = t
            end
            if o[4] >= 100 then t[2] = t[2] + o[2] end
            t[3] = t[3] + o[3]
            t[4] = t[4] + (o[5] or (o[2] + o[3]) / 2) * o[4] / 100
        end
    end
    table.sort(list, function(x, y)
        if x[4] ~= y[4] then return x[4] > y[4] end
        return x[1] < y[1]
    end)
    return list, unknown
end

-- Global for Bag: adds to a tooltip everything these items (a list of ids
-- or links) may give. One item: each material with its chance. Several: how many of
-- each material all of them together give, at least, at most and on average.
function AuctionMagic_AddDisenchantTooltip(tooltip, items)
    if #items == 1 then
        local outcomes, learnedFrom = Disenchant.Outcomes(items[1])
        if not outcomes then return end
        tooltip:AddLine(" ")
        tooltip:AddLine("Disenchants into")
        for _, o in ipairs(outcomes) do tooltip:AddLine(ChanceText(o), 1, 1, 1) end
        AddLearnedLine(tooltip, learnedFrom)
        return
    end
    local list, unknown = Total(items)
    if list[1] then
        tooltip:AddLine(" ")
        tooltip:AddDoubleLine(string.format("All %d may give", #items), "on average")
        for _, t in ipairs(list) do
            tooltip:AddDoubleLine(MaterialText(t), t[4] < 0.1 and "< 0.1" or string.format("%.1f", t[4]), 1, 1, 1, 1, 1, 1)
        end
    end
    if unknown > 0 then
        tooltip:AddLine(string.format("Not known for %d of them", unknown), 0.7, 0.7, 0.7)
    end
end

-- every outcome with its chance and money, and the average
function Disenchant.AddToTooltip(tooltip, itemID, auction)
    local outcomes, learnedFrom = Disenchant.Outcomes(itemID)
    if not outcomes then return end
    tooltip:AddLine(" ")
    tooltip:AddLine("Disenchants into (lowest auction prices)")
    for _, o in ipairs(outcomes) do
        tooltip:AddDoubleLine(ChanceText(o), MoneyText(o, ns.Money), 1, 1, 1, 1, 1, 1)
    end
    AddLearnedLine(tooltip, learnedFrom)
    local average, state = Average(outcomes)
    if not average then return end
    tooltip:AddDoubleLine("Average disenchant profit each", ProfitText(average - auction, ns.Money), 1, 1, 1, 1, 1, 1)
    if state == "partial" then
        tooltip:AddLine("Materials without a price count as nothing.", 0.7, 0.7, 0.7, true)
    end
end

-- have the materials' names ready for the tooltips
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
    for itemID in pairs(materials) do C_Item.RequestLoadItemDataByID(itemID) end
end)
