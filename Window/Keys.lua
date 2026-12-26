-- Scanning and buying without the mouse, while the auction house is open.
-- Ctrl+Enter always does the next step: scan the category picked in the auction
-- house, then start buying what is listed, then one purchase per press. Picking
-- another category makes scanning that one the next step. While something is still being
-- scanned or checked it does nothing, so pressing it too often is safe.
-- Ctrl+Backspace stops.

local _, ns = ...
local Buyer, Scan, ui = ns.Buyer, ns.Scan, ns.ui

local function NextStep()
    if not (ui.frame and AuctionHouseFrame:IsShown()) then return end
    if not ui.frame:IsShown() then ui.frame:Show() end
    if Buyer.state == "ready" or Buyer.state == "confirm" then
        if not Buyer.Waiting() then Buyer.Next() end
    elseif Buyer.state ~= "idle" or Scan.Running() then
        return
    elseif ns.ListPending() then
        local browse = AuctionHouseFrame.BrowseResultsFrame
        if browse and not browse:IsShown() then
            ns.Print("go back to the auction house's list of items, so the prices can be checked.")
        end
        ns.RebuildSoon()
    elseif ns.ReadyToBuy() then
        Buyer.StartAll()
    else
        Scan.Start()
    end
end

local function Stop()
    if Buyer.state ~= "idle" then
        Buyer.Stop()
    elseif Scan.Running() then
        Scan.Stop()
        ns.Print("scan stopped.")
    end
end

local function KeyButton(name, action)
    local button = CreateFrame("Button", name)
    button:RegisterForClicks("AnyDown")
    button:SetScript("OnClick", action)
end

-- called once the auction house is loaded; the keys are only taken while it is open
function ns.SetUpKeys(house)
    KeyButton("AuctionMagicNextStep", NextStep)
    KeyButton("AuctionMagicStop", Stop)
    local owner = CreateFrame("Frame")
    local function Update(inCombat)
        if InCombatLockdown() then return end    -- keys can't change now
        ClearOverrideBindings(owner)
        if inCombat or not house:IsShown() then return end
        SetOverrideBindingClick(owner, true, "CTRL-ENTER", "AuctionMagicNextStep")
        SetOverrideBindingClick(owner, true, "CTRL-NUMPADENTER", "AuctionMagicNextStep")
        SetOverrideBindingClick(owner, true, "CTRL-BACKSPACE", "AuctionMagicStop")
    end
    house:HookScript("OnShow", function() Update() end)
    house:HookScript("OnHide", function() Update() end)
    owner:RegisterEvent("PLAYER_REGEN_DISABLED")     -- fires just before the lock
    owner:RegisterEvent("PLAYER_REGEN_ENABLED")
    owner:SetScript("OnEvent", function(_, event) Update(event == "PLAYER_REGEN_DISABLED") end)
    Update()
end
