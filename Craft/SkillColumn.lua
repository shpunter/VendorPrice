-- The game's "Skill" column of the auction house browse results, there for recipe items.
-- After the skill a recipe needs it also shows up to where crafting it raises the skill,
-- as in "200 (210/215/220)": from 210 on it is yellow, from 215 green, from 220 gray
-- (no more skill-ups), in the colors the professions window has for them.
-- To make room, the Name column has only the icon then; the row's tooltip has the name.

local _, ns = ...

local PADDING = 6         -- left of the text; the column takes the room the others leave
local ICON_WIDTH = 32     -- of the Name column
local PRICE_WIDTH = 140   -- the game's is 168; fits 999 gold
local TEXT = "%s (|cffffff00%d|r/|cff40bf40%d|r/|cff808080%d|r)"

-- the text of a recipe item, given the skill it needs
local function SkillText(itemID, needed)
    local yellow, gray = (ns.SkillUps[itemID] or ""):match("^(%d+) (%d+)$")
    if not yellow then return tostring(needed) end
    yellow, gray = tonumber(yellow), tonumber(gray)
    return TEXT:format(needed, yellow, math.floor((yellow + gray) / 2), gray)
end

---------------------------------------------------------------------------
-- one cell (template in SkillColumn.xml)

AuctionMagicSkillCellMixin = CreateFromMixins(TableBuilderCellMixin)

function AuctionMagicSkillCellMixin:Init(owner) end

function AuctionMagicSkillCellMixin:Populate(rowData)
    self.itemKey = rowData and rowData.itemKey
    self:Paint()
end

function AuctionMagicSkillCellMixin:Paint()
    local needed = self.itemKey and C_AuctionHouse.GetExtraBrowseInfo(self.itemKey)
    if self.itemKey and not needed then
        self:RegisterEvent("EXTRA_BROWSE_INFO_RECEIVED")     -- the game is asking the server
    else
        self:UnregisterEvent("EXTRA_BROWSE_INFO_RECEIVED")
    end
    self.Text:SetText(needed and SkillText(self.itemKey.itemID, needed) or "")
end

function AuctionMagicSkillCellMixin:OnEvent(_, itemID)
    if self.itemKey and self.itemKey.itemID == itemID then self:Paint() end
end

function AuctionMagicSkillCellMixin:OnHide()
    self:UnregisterEvent("EXTRA_BROWSE_INFO_RECEIVED")
end

---------------------------------------------------------------------------
-- the cell in the Name column: only the icon

AuctionMagicRecipeIconCellMixin = CreateFromMixins(TableBuilderCellMixin)

function AuctionMagicRecipeIconCellMixin:Init(owner) end

function AuctionMagicRecipeIconCellMixin:Populate(rowData)
    local itemID = rowData and rowData.itemKey and rowData.itemKey.itemID
    self.Icon:SetTexture(itemID and C_Item.GetItemIconByID(itemID) or 134400)    -- 134400: question mark
end

---------------------------------------------------------------------------
-- the columns

-- puts our cells in the game's Skill column, if the list has one, and makes room for them
function ns.WidenSkillColumn(tableBuilder, owner)
    local price, name, skill = unpack(tableBuilder:GetColumns())
    local header = skill and skill:GetHeaderFrame()
    if not (header and header:GetText() == AUCTION_HOUSE_BROWSE_HEADER_RECIPE_SKILL) then return end
    price:SetFixedConstraints(PRICE_WIDTH, 0)
    name:ConstructCells("FRAME", "AuctionMagicRecipeIconCellTemplate", owner)
    name:SetFixedConstraints(ICON_WIDTH, 0)
    name:SetCellPadding(0, 0)
    name:GetHeaderFrame():SetText("")                -- no room for it; a click still sorts by name
    skill:ConstructCells("FRAME", "AuctionMagicSkillCellTemplate", owner)
    skill:SetFillConstraints(1, 0)
    skill:SetCellPadding(PADDING, 0)
end
