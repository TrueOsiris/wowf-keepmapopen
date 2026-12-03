local addonName = ...
local PROXY_NAME = "KeepMapOpenEscapeProxy"
local events = CreateFrame("Frame")
local active
local hookedMap
local proxy
local syncing = false
local waitingForClose = false
local toggleHooked = false
local hideBlocked = false
local clearScheduled = false
local settingsCategory
local databaseReady = false
local uiReady = false
local initializationScheduled = false
local Apply

local function Print(message)
    print("|cff33ff99KeepMapOpen:|r " .. message)
end

local function KeyDown(key)
    if not key then
        return false
    end
    local ok, down = pcall(IsKeyDown, key)
    return not ok or down
end

local function EscapePressed()
    if not IsKeyDown then
        return true
    end
    local key1, key2 = GetBindingKey("TOGGLEGAMEMENU")
    return KeyDown(key1 or "ESCAPE") or KeyDown(key2)
end

local function CloseMap()
    hideBlocked = false
    if active and active.map:IsShown() then
        active.hide(active.map)
    end
end

local function ClearHideBlocked()
    hideBlocked = false
    clearScheduled = false
end

local function NoteHideBlocked()
    hideBlocked = true
    if not clearScheduled then
        clearScheduled = true
        C_Timer.After(0, ClearHideBlocked)
    end
end

local function HookToggle()
    if toggleHooked or not hooksecurefunc or not ToggleWorldMap then
        return
    end
    toggleHooked = true

    -- The map key runs ToggleWorldMap, whose hide request the map refuses. A refusal
    -- during that same call means the key asked to close the map, so close it here.
    -- A post-hook does not taint Blizzard's toggle code.
    hooksecurefunc("ToggleWorldMap", function()
        if active and hideBlocked then
            CloseMap()
        end
    end)
end

local function SyncProxy()
    if proxy then
        syncing = true
        proxy:SetShown(active ~= nil and active.map:IsShown())
        syncing = false
    end
end

local function CreateProxy()
    if proxy then
        return
    end

    -- Escape reaches this frame through Blizzard's UISpecialFrames sweep, which is
    -- built to tolerate addon frames. Registering an Escape handler instead taints
    -- Blizzard's handler list, after which Escape can no longer cancel spells.
    proxy = CreateFrame("Frame", PROXY_NAME, UIParent)
    proxy:Hide()
    proxy:SetScript("OnHide", function(self)
        if syncing or not active or not active.map:IsShown() then
            return
        end
        if EscapePressed() then
            CloseMap()
        else
            -- Not Escape: some other window sweep. Stay armed for the next Escape.
            self:Show()
        end
    end)
    tinsert(UISpecialFrames, PROXY_NAME)
end

local function HookMap(map)
    if hookedMap == map then
        return
    end
    hookedMap = map

    map:HookScript("OnShow", function()
        if not active then
            return
        end
        -- Outside the panel manager nothing anchors the map on its first open.
        if map:GetNumPoints() == 0 then
            map:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
        end
        SyncProxy()
    end)
    map:HookScript("OnHide", function()
        if active then
            SyncProxy()
        elseif waitingForClose then
            Apply()
        end
    end)
end

local function Uninstall()
    waitingForClose = false
    local state = active
    if not state then
        return
    end

    active = nil
    hideBlocked = false
    if state.map.Hide == state.hideGate then
        state.map.Hide = state.hide
    end
    if state.map.SetShown == state.shownGate then
        state.map.SetShown = state.setShown
    end
    if state.closeButton:GetScript("OnClick") == state.closeClick then
        state.closeButton:SetScript("OnClick", state.originalCloseClick)
    end
    SetUIPanelAttribute(state.map, "area", state.area)
    SyncProxy()
end

local function Install()
    local map = WorldMapFrame
    if active or not map or not map.BorderFrame or not map.BorderFrame.CloseButton then
        return
    end

    HookMap(map)
    if map:IsShown() then
        -- An open map may occupy a panel slot. Only Blizzard code can release that
        -- slot without tainting the panel manager, so wait for the map to close.
        if not waitingForClose then
            waitingForClose = true
            Print("Map protection starts the next time you open the world map.")
        end
        return
    end
    waitingForClose = false
    CreateProxy()
    HookToggle()

    local area
    if map:GetAttribute("UIPanelLayout-defined") then
        area = map:GetAttribute("UIPanelLayout-area")
    elseif UIPanelWindows[map:GetName()] then
        area = UIPanelWindows[map:GetName()].area
    end

    local state = {
        map = map,
        area = area,
        hide = map.Hide,
        setShown = map.SetShown,
        closeButton = map.BorderFrame.CloseButton,
    }
    active = state

    -- Without a panel area Blizzard shows the map directly and it never occupies
    -- a panel slot, so an NPC panel has nothing to replace. This addon must not
    -- call ShowUIPanel or HideUIPanel itself: that taints the panel manager.
    SetUIPanelAttribute(map, "area", nil)

    -- Gate only this frame, before OnHide can tear down pins and interaction state.
    state.hideGate = function(self, ...)
        if active ~= state then
            return state.hide(self, ...)
        end
        if self:IsShown() then
            NoteHideBlocked()
        end
    end
    state.shownGate = function(self, shown)
        if active ~= state or shown then
            return state.setShown(self, shown)
        end
    end
    map.Hide = state.hideGate
    map.SetShown = state.shownGate

    state.originalCloseClick = state.closeButton:GetScript("OnClick")
    state.closeClick = function(self, ...)
        if active == state then
            CloseMap()
        elseif state.originalCloseClick then
            return state.originalCloseClick(self, ...)
        end
    end
    state.closeButton:SetScript("OnClick", state.closeClick)
end

Apply = function()
    if not uiReady then
        return
    end
    if KeepMapOpenDB.enabled then
        Install()
    else
        Uninstall()
    end
end

local function RegisterSettings()
    settingsCategory = Settings.RegisterVerticalLayoutCategory("KeepMapOpen")
    local setting = Settings.RegisterProxySetting(
        settingsCategory,
        "KeepMapOpen_Enabled",
        Settings.VarType.Boolean,
        "Keep the world map open",
        true,
        function()
            return KeepMapOpenDB.enabled
        end,
        function(value)
            KeepMapOpenDB.enabled = value
            Apply()
        end
    )
    Settings.CreateCheckbox(settingsCategory, setting,
        "Only the map key, the map's close button or Escape will close the world map. "
        .. "NPC conversations and the quest-log key will not close it. "
        .. "If the map is open when you enable this, it starts the next time you open the map.")
    Settings.RegisterAddOnCategory(settingsCategory)
end

SLASH_KEEPMAPOPEN1 = "/keepmapopen"
SlashCmdList.KEEPMAPOPEN = function()
    if settingsCategory then
        Settings.OpenToCategory(settingsCategory:GetID())
    else
        Print("Settings will be available after the world has loaded.")
    end
end

events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == addonName then
        if KeepMapOpenDB ~= nil and type(KeepMapOpenDB) ~= "table" then
            Print("Invalid saved settings; restoring defaults.")
            KeepMapOpenDB = nil
        end
        KeepMapOpenDB = KeepMapOpenDB or {}
        if type(KeepMapOpenDB.enabled) ~= "boolean" then
            if KeepMapOpenDB.enabled ~= nil then
                Print("Invalid enabled setting; restoring the default.")
            end
            KeepMapOpenDB.enabled = true
        end
        databaseReady = true
    end
    if event == "PLAYER_ENTERING_WORLD" and databaseReady and not initializationScheduled then
        initializationScheduled = true
        -- Let Blizzard finish its variables-loaded, Settings and gamepad callbacks
        -- before registering settings or touching the map.
        C_Timer.After(0, function()
            RegisterSettings()
            uiReady = true
            events:UnregisterEvent("PLAYER_ENTERING_WORLD")
            Apply()
        end)
    elseif uiReady then
        Apply()
    end
end)
