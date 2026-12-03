local addonDirectory = assert(..., "Pass the KeepMapOpen directory to this test chunk.")
local passed = 0

local function setup(options)
    options = options or {}
    local frames, messages, timers, keys = {}, {}, {}, {}
    local slot

    -- The addon must never drive Blizzard's panel manager or Escape handler list.
    local function forbidden(name)
        return function() error("KeepMapOpen must not call " .. name) end
    end
    local env = setmetatable({
        KeepMapOpenDB = options.saved,
        SlashCmdList = {},
        UISpecialFrames = {},
        UIPanelWindows = { WorldMapFrame = { area = "left" }, GossipFrame = { area = "left" } },
        tinsert = table.insert,
        ShowUIPanel = forbidden("ShowUIPanel"),
        HideUIPanel = forbidden("HideUIPanel"),
        RegisterGameMenuEscHandler = forbidden("RegisterGameMenuEscHandler"),
        GameMenuEscPriority = { AddOn = 8 },
    }, { __index = _G })

    local Frame = {}
    function Frame:GetName() return self.name end
    function Frame:IsShown() return self.shown end
    function Frame:GetAttribute(key) return self.attributes[key] end
    function Frame:GetNumPoints() return #self.points end
    function Frame:SetPoint(...) table.insert(self.points, { ... }) end
    function Frame:SetScript(event, callback) self.scripts[event] = callback end
    function Frame:GetScript(event) return self.scripts[event] end
    function Frame:RegisterEvent(event) self.events[event] = true end
    function Frame:UnregisterEvent(event) self.events[event] = nil end
    function Frame:HookScript(event, callback)
        self.hooks[event] = self.hooks[event] or {}
        table.insert(self.hooks[event], callback)
    end
    function Frame:Run(event, ...)
        if self.scripts[event] then self.scripts[event](self, ...) end
        for _, hook in ipairs(self.hooks[event] or {}) do hook(self, ...) end
    end
    function Frame:Show()
        if not self.shown then
            self.shown = true
            self.shows = self.shows + 1
            self:Run("OnShow")
        end
    end
    function Frame:Hide()
        if self.shown then
            self.shown = false
            self.hides = self.hides + 1
            self:Run("OnHide")
        end
    end
    function Frame:SetShown(shown)
        -- Native SetShown does not dispatch through a Lua replacement of Hide.
        if shown then Frame.Show(self) else Frame.Hide(self) end
    end

    function env.CreateFrame(_, name)
        local frame = setmetatable({
            name = name, shown = true, shows = 0, hides = 0,
            attributes = {}, events = {}, scripts = {}, hooks = {}, points = {},
        }, { __index = Frame })
        if name then env[name] = frame end
        table.insert(frames, frame)
        return frame
    end
    env.UIParent = env.CreateFrame("Frame", "UIParent")
    env.print = function(message) table.insert(messages, message) end
    env.C_Timer = { After = function(_, callback) table.insert(timers, callback) end }
    env.GetBindingKey = function() return "ESCAPE" end
    if not options.noKeyApi then
        env.IsKeyDown = function(key) return keys[key] == true end
    end
    env.SetUIPanelAttribute = function(frame, key, value)
        local defaults = env.UIPanelWindows[frame:GetName()]
        if not defaults then return end
        if not frame.attributes["UIPanelLayout-defined"] then
            frame.attributes["UIPanelLayout-defined"] = true
            for name, default in pairs(defaults) do
                frame.attributes["UIPanelLayout-" .. name] = default
            end
        end
        frame.attributes["UIPanelLayout-" .. key] = value
    end
    env.Settings = {
        VarType = { Boolean = "boolean" },
        RegisterVerticalLayoutCategory = function() return { GetID = function() return 42 end } end,
        RegisterProxySetting = function(_, _, _, _, _, getter, setter)
            env.getSetting, env.setSetting = getter, setter
            return {}
        end,
        CreateCheckbox = function() env.checkbox = true end,
        RegisterAddOnCategory = function() end,
        OpenToCategory = function(id) env.openedCategory = id end,
    }

    -- Blizzard-side behavior, deliberately unreachable from the addon's environment.
    local blizzard = {}
    local function area(frame)
        if frame.attributes["UIPanelLayout-defined"] then
            return frame.attributes["UIPanelLayout-area"]
        end
        local defaults = env.UIPanelWindows[frame:GetName()]
        return defaults and defaults.area
    end
    function blizzard.ShowUIPanel(frame)
        if frame:IsShown() then return end
        if not area(frame) then return frame:Show() end
        local old = slot
        slot = frame
        if old and old ~= frame then old:Hide() end
        frame.points = { { "TOPLEFT" } }
        frame:Show()
    end
    function blizzard.HideUIPanel(frame)
        if not frame:IsShown() then return end
        if area(frame) and slot == frame then slot = nil end
        frame:Hide()
    end
    function blizzard.CloseAllWindows()
        local found = slot ~= nil
        if slot then blizzard.HideUIPanel(slot) end
        for _, name in ipairs(env.UISpecialFrames) do
            local frame = env[name]
            if frame and frame:IsShown() then
                frame:Hide()
                found = true
            end
        end
        return found
    end
    function blizzard.Escape()
        keys.ESCAPE = true
        local handled = blizzard.CloseAllWindows()
        keys.ESCAPE = nil
        return handled
    end

    local map = env.CreateFrame("Frame", "WorldMapFrame")
    map.shown = false
    map.BorderFrame = { CloseButton = env.CreateFrame("Button") }
    map.BorderFrame.CloseButton:SetScript("OnClick", function() blizzard.HideUIPanel(map) end)
    local original = {
        hide = map.Hide, shown = map.SetShown,
        close = map.BorderFrame.CloseButton:GetScript("OnClick"),
    }
    if options.mapOpen then blizzard.ShowUIPanel(map) end

    -- Blizzard's map key. It only asks to hide when the toggle would close the map.
    local toggleCloses = true
    env.ToggleWorldMap = function()
        if not map:IsShown() then
            blizzard.ShowUIPanel(map)
        elseif toggleCloses then
            blizzard.HideUIPanel(map)
        end
    end
    env.hooksecurefunc = function(name, hook)
        local hooked = env[name]
        env[name] = function(...)
            hooked(...)
            hook(...)
        end
    end

    local eventsIndex = #frames + 1
    local addon = assert(loadfile(addonDirectory .. "\\KeepMapOpen.lua"))
    setfenv(addon, env)
    addon("KeepMapOpen")
    local events = frames[eventsIndex]
    local function emit(event, ...)
        if events.events[event] then events:Run("OnEvent", event, ...) end
    end
    local function flush()
        local queued = timers
        timers = {}
        for _, callback in ipairs(queued) do callback() end
    end
    emit("ADDON_LOADED", "KeepMapOpen")
    if not options.beforeWorld then
        emit("PLAYER_ENTERING_WORLD")
        flush()
    end

    return {
        env = env, map = map, blizzard = blizzard, messages = messages, original = original,
        emit = emit, flush = flush,
        toggle = function() env.ToggleWorldMap() end,
        setToggleCloses = function(value) toggleCloses = value end,
        slot = function() return slot end,
        npc = function()
            local npc = env.CreateFrame("Frame", "GossipFrame")
            npc.shown = false
            blizzard.ShowUIPanel(npc)
            return npc
        end,
    }
end

local function test(name, callback)
    callback()
    passed = passed + 1
    print("PASS " .. name)
end

test("nothing is registered or changed before the world has loaded", function()
    local s = setup({ beforeWorld = true })
    s.emit("ADDON_LOADED", "Blizzard_GamepadActionBars")
    assert(s.env.checkbox == nil and #s.env.UISpecialFrames == 0)
    assert(s.map.Hide == s.original.hide and s.map.SetShown == s.original.shown)
    assert(next(s.map.attributes) == nil and next(s.map.hooks) == nil)
    s.env.SlashCmdList.KEEPMAPOPEN()
    assert(s.messages[1]:find("after the world has loaded"))
    s.emit("PLAYER_ENTERING_WORLD")
    assert(s.env.checkbox == nil)
    s.flush()
    assert(s.env.checkbox and s.env.getSetting() == true)
    s.env.SlashCmdList.KEEPMAPOPEN()
    assert(s.env.openedCategory == 42)
end)

test("the map never takes a panel slot and is anchored on its first open", function()
    local s = setup()
    s.blizzard.ShowUIPanel(s.map)
    assert(s.map:IsShown() and s.slot() == nil)
    assert(s.map:GetNumPoints() == 1)
    assert(s.env.KeepMapOpenEscapeProxy:IsShown())
end)

test("NPC panels and every non-Escape hide request leave the map open", function()
    local s = setup()
    local map = s.map
    s.blizzard.ShowUIPanel(map)
    local npc = s.npc()
    s.blizzard.HideUIPanel(map)
    map:Hide()
    map:SetShown(false)
    assert(npc:IsShown() and s.slot() == npc)
    assert(map:IsShown() and map.hides == 0 and map.shows == 1)
end)

test("Escape closes the map once and is not swallowed while the map is closed", function()
    local s = setup()
    s.blizzard.ShowUIPanel(s.map)
    assert(s.blizzard.Escape() == true)
    assert(not s.map:IsShown() and s.map.hides == 1)
    assert(not s.env.KeepMapOpenEscapeProxy:IsShown())
    assert(s.blizzard.Escape() == false)
    s.blizzard.ShowUIPanel(s.map)
    assert(s.map:IsShown() and s.slot() == nil)
end)

test("a window sweep without Escape keeps the map open and Escape still works after", function()
    local s = setup()
    s.blizzard.ShowUIPanel(s.map)
    s.blizzard.CloseAllWindows()
    assert(s.map:IsShown() and s.env.KeepMapOpenEscapeProxy:IsShown())
    assert(s.blizzard.Escape() == true and not s.map:IsShown())
end)

test("without a key-state API any window sweep closes the map", function()
    local s = setup({ noKeyApi = true })
    s.blizzard.ShowUIPanel(s.map)
    s.npc()
    assert(s.map:IsShown())
    s.blizzard.CloseAllWindows()
    assert(not s.map:IsShown())
end)

test("the map key opens and closes the map while NPC panels still cannot", function()
    local s = setup()
    s.toggle()
    assert(s.map:IsShown() and s.slot() == nil)
    local npc = s.npc()
    s.blizzard.HideUIPanel(s.map)
    assert(s.map:IsShown() and s.map.hides == 0)
    s.flush()
    s.toggle()
    assert(not s.map:IsShown() and s.map.hides == 1)
    assert(npc:IsShown() and not s.env.KeepMapOpenEscapeProxy:IsShown())
    s.toggle()
    assert(s.map:IsShown() and s.map.shows == 2)
    s.npc()
    assert(s.map:IsShown())
end)

test("a map-key press that does not ask to close leaves the map open", function()
    local s = setup()
    s.toggle()
    s.setToggleCloses(false)
    s.map:Hide()
    s.flush()
    s.toggle()
    assert(s.map:IsShown() and s.map.hides == 0)
    s.map:Hide()
    s.blizzard.Escape()
    s.toggle()
    assert(s.map:IsShown() and s.map.shows == 2)
end)

test("the close button closes the map and protection continues afterward", function()
    local s = setup()
    s.blizzard.ShowUIPanel(s.map)
    s.map.BorderFrame.CloseButton:Run("OnClick")
    assert(not s.map:IsShown())
    s.blizzard.ShowUIPanel(s.map)
    s.npc()
    assert(s.map:IsShown())
end)

test("a saved disabled setting leaves Blizzard behavior untouched", function()
    local s = setup({ saved = { enabled = false, unrelated = "preserved" } })
    assert(s.map.Hide == s.original.hide and #s.env.UISpecialFrames == 0)
    s.blizzard.ShowUIPanel(s.map)
    assert(s.slot() == s.map)
    s.npc()
    assert(not s.map:IsShown())
    assert(s.env.KeepMapOpenDB.unrelated == "preserved")
end)

test("enabling while the map is open waits for Blizzard to close it", function()
    local s = setup({ saved = { enabled = false }, mapOpen = true })
    s.env.setSetting(true)
    s.env.setSetting(true)
    assert(#s.messages == 1 and s.messages[1]:find("next time you open"))
    assert(s.map.Hide == s.original.hide and s.slot() == s.map)
    s.blizzard.HideUIPanel(s.map)
    assert(not s.map:IsShown() and s.slot() == nil)
    s.blizzard.ShowUIPanel(s.map)
    s.npc()
    assert(s.map:IsShown())
end)

test("disabling restores the map's methods, close button and panel area", function()
    local s = setup()
    s.blizzard.ShowUIPanel(s.map)
    s.env.setSetting(false)
    assert(s.map:IsShown() and not s.env.KeepMapOpenEscapeProxy:IsShown())
    assert(s.map.Hide == s.original.hide and s.map.SetShown == s.original.shown)
    assert(s.map.BorderFrame.CloseButton:GetScript("OnClick") == s.original.close)
    assert(s.map:GetAttribute("UIPanelLayout-area") == "left")
    assert(s.blizzard.Escape() == false)
    s.toggle()
    assert(not s.map:IsShown())
    s.blizzard.ShowUIPanel(s.map)
    assert(s.slot() == s.map)
    s.env.setSetting(true)
    s.env.setSetting(false)
    assert(#s.env.UISpecialFrames == 1)
end)

test("invalid saved settings are reported and reset to the default", function()
    local s = setup({ saved = "invalid" })
    assert(s.env.getSetting() == true and #s.messages == 1)
    s = setup({ saved = { enabled = "invalid" } })
    assert(s.env.getSetting() == true and #s.messages == 1)
end)

print(passed .. " KeepMapOpen regression tests passed.")
