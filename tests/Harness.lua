-- The extension loaded offline: its toc's files run in a stand-in game
-- (maps, timers, frames, tooltips; retail or classic calls) against a
-- recording EasyFind.API and a stand-in HandyNotes with plugins.
--   local Harness = require("Harness")
--   local ctx = Harness.Load({ client = "classic", gps = true })
local Harness = {}

local source = debug.getinfo(1, "S").source:sub(2)
local ROOT = source:gsub("[/\\]?tests[/\\]Harness%.lua$", "")
if ROOT == "" then ROOT = "." end
Harness.ROOT = ROOT
Harness.TOC = "EasyFind_HandyNotes.toc"

function Harness.Read(path)
    local f = assert(io.open(ROOT .. "/" .. path, "rb"))
    local text = f:read("a")
    f:close()
    return text
end

function Harness.Eq(got, want, label)
    if got ~= want then
        error(string.format("%s: got %s, wanted %s", label or "value", tostring(got), tostring(want)), 2)
    end
end

function Harness.True(ok, label)
    if not ok then error((label or "check") .. " failed", 2) end
end

-- The toc's fields and the Lua files it lists, in order.
function Harness.Toc()
    local text = Harness.Read(Harness.TOC)
    local fields, files = {}, {}
    for line in text:gmatch("[^\r\n]+") do
        local key, value = line:match("^## ([%w%-]+):%s*(.-)%s*$")
        if key then
            fields[key] = value
        elseif not line:match("^#") and line:match("%.lua") then
            files[#files + 1] = line:match("^(%S+)"):gsub("\\", "/")
        end
    end
    return fields, files
end

-- EasyFind's field types (Core/API.lua, MINOR 7): anything else passed is
-- an unknown field, a wrong type a load error there.
Harness.EXTENSION_FIELDS = {
    id = "string", name = "string", description = "string", icon = "texture", iconCoords = "table",
    addon = "string", loadInCombat = "boolean", loadAtLogin = "boolean", open = "function", close = "function",
    isOpen = "function", menu = "function", settings = "function", settingsRows = "function",
    resetSettings = "function", keywords = "table",
    hideFromSearch = "boolean", experimental = "string", scope = "string",
}
Harness.PROVIDER_FIELDS = {
    key = "string", label = "string", category = "string", icon = "texture", iconCoords = "table", iconWell = "boolean",
    words = "table", eager = "boolean", lazy = "boolean", lowResults = "boolean",
    aliases = "table", options = "table", rows = "function", select = "function", tooltip = "function",
    leave = "function", extension = "string", loadOnSearch = "any", hint = "any", browse = "function",
    place = "function", places = "function", link = "table", menu = "function",
}
Harness.DECORATOR_FIELDS = {
    id = "string", extension = "string", slot = "string", label = "string", applies = "function",
    categories = "table", text = "function", tooltip = "function", menu = "function", submenu = "boolean",
    subtext = "function", select = "function", hint = "function", keep = "function", sortKey = "function",
    aliases = "table", browse = "function", candidates = "function", words = "function",
}

-- Unknown fields and wrong types in a registration, as one string.
function Harness.FieldErrors(def, fields)
    local bad = {}
    for k, v in pairs(def) do
        local want = fields[k]
        if want == nil then
            bad[#bad + 1] = k .. " is no field"
        elseif want == "texture" then
            if type(v) ~= "string" and type(v) ~= "number" then bad[#bad + 1] = k .. " is no texture" end
        elseif want ~= "any" and type(v) ~= want then
            bad[#bad + 1] = k .. " is a " .. type(v)
        end
    end
    table.sort(bad)
    return table.concat(bad, "; ")
end

-- ==== the world ==============================================================

-- Maps: Cosmic over Azeroth over Kalimdor over Durotar and Orgrimmar (its
-- Cleft of Shadow below it), and Outland beside Azeroth. A map's spot in
-- its continent's yards: { continent, left, top, size }; type as the
-- client's (0 cosmic, 1 world, 2 continent, 3 zone, 4 dungeon).
local MAPS = {
    [946] = { name = "Cosmic", type = 0 },
    [947] = { name = "Azeroth", parent = 946, type = 1 },
    [12] = { name = "Kalimdor", parent = 947, type = 2, at = { 1, 0, 0, 10000 } },
    [1] = { name = "Durotar", parent = 12, type = 3, at = { 1, 1000, 1000, 1000 } },
    [85] = { name = "Orgrimmar", parent = 1, type = 3, at = { 1, 1200, 1200, 200 } },
    [86] = { name = "Cleft of Shadow", parent = 85, type = 4 },
    [13] = { name = "Eastern Kingdoms", parent = 947, type = 2, at = { 0, 0, 0, 10000 } },
    [37] = { name = "Elwynn Forest", parent = 13, type = 3, at = { 0, 3000, 3000, 1000 } },
    [1945] = { name = "Outland", parent = 946, type = 2, at = { 530, 0, 0, 10000 } },
    [100] = { name = "Hellfire Peninsula", parent = 1945, type = 3, at = { 530, 2000, 2000, 1000 } },
}
Harness.MAPS = MAPS

local function Descendants(id, out)
    for child, info in pairs(MAPS) do
        if info.parent == id then
            out[#out + 1] = { mapID = child }
            Descendants(child, out)
        end
    end
    return out
end

local function Hooksecurefunc(t, name, fn)
    local orig = assert(t[name], name .. " is not a function")
    t[name] = function(...)
        local r = table.pack(orig(...))
        fn(...)
        return table.unpack(r, 1, r.n)
    end
end

-- A frame: scripts, events and shown state; a GameTooltip also reads a
-- creature's name onto its first line, as the scan in Pins.lua expects.
local function NewFrame(ctx, kind, name)
    local f = { scripts = {}, hooks = {}, events = {}, shown = true, lines = 0 }
    function f:SetScript(which, fn) self.scripts[which] = fn end
    function f:HookScript(which, fn)
        self.hooks[which] = self.hooks[which] or {}
        table.insert(self.hooks[which], fn)
    end
    function f:RegisterEvent(e) self.events[e] = true end
    function f:UnregisterEvent(e) self.events[e] = nil end
    function f:IsEventRegistered(e) return self.events[e] == true end
    function f:IsShown() return self.shown end
    function f:Show() self.shown = true end
    function f:Hide()
        local was = self.shown
        self.shown = false
        if was then for _, fn in ipairs(self.hooks.OnHide or {}) do fn(self) end end
    end
    if kind == "GameTooltip" then
        local line = { text = nil }
        function line.GetText() return line.text end
        ctx.env[name .. "TextLeft1"] = line
        function f:SetOwner() self.lines = 0 end
        function f:SetHyperlink(link)
            local id = tonumber(link:match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
            line.text = id and ctx.npcs[id] or nil
            self.lines = line.text and 1 or 0
            ctx.scans = (ctx.scans or 0) + 1
        end
        function f:NumLines() return self.lines end
    end
    ctx.frames[#ctx.frames + 1] = f
    return f
end

-- The game's globals for the client: "retail" (12.x) or "classic" (Era,
-- TBC Anniversary, Mists: the classic quest and faction calls, no
-- tooltip data, no user waypoints).
local function Game(ctx, client)
    local env, w = ctx.env, ctx.world
    env.C_Timer = { After = function(delay, fn)
        ctx.timers[#ctx.timers + 1] = { at = ctx.now + (delay or 0), fn = fn, seq = #ctx.timers }
    end }
    env.CreateFrame = function(kind, name) return NewFrame(ctx, kind, name) end
    env.CreateVector2D = function(x, y) return { x = x, y = y } end
    env.GetTime = function() return ctx.now end
    -- msPerRead: what each read costs, for a walk that stops on time
    env.debugprofilestop = function() ctx.ms = ctx.ms + (ctx.msPerRead or 0) return ctx.ms end
    env.IsShiftKeyDown = function() return w.shift end
    env.hooksecurefunc = Hooksecurefunc
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    env.debugstack = function() return "" end
    env.geterrorhandler = function() return function(err) ctx.errors[#ctx.errors + 1] = err end end
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
        ctx.printed[#ctx.printed + 1] = table.concat(parts, " ")
    end
    env.UNKNOWNOBJECT = "Unknown"
    env.Enum = { UIMapType = { Zone = 3 } }
    env.WorldFrame = {}
    env.WorldMapFrame = NewFrame(ctx, "Frame", "WorldMapFrame")
    env.WorldMapFrame.shown = false

    env.C_Map = {
        GetMapInfo = function(id)
            local m = MAPS[id]
            return m and { mapID = id, name = m.name, parentMapID = m.parent, mapType = m.type } or nil
        end,
        GetMapChildrenInfo = function(id, _, all)
            if id == 946 and w.noCosmicChildren then return {} end
            assert(all, "the walk asks for every descendant")
            return Descendants(id, {})
        end,
        GetWorldPosFromMapPos = function(id, pos)
            local at = MAPS[id] and MAPS[id].at
            if not at then return nil end
            local x, y = at[2] + pos.x * at[4], at[3] + pos.y * at[4]
            return at[1], { GetXY = function() return x, y end }
        end,
        GetBestMapForUnit = function() return w.map end,
        GetPlayerMapPosition = function() return { x = 0, y = 0 } end,
        GetAreaInfo = function(id) return "Area " .. id end,
    }
    env.C_Item = {
        GetItemNameByID = function(id) return ctx.items[id] end,
        RequestLoadItemDataByID = function(id) ctx.requested[#ctx.requested + 1] = "item " .. id end,
    }
    env.C_Spell = {
        GetSpellName = function(id) return ctx.spells[id] end,
        RequestLoadSpellData = function(id) ctx.requested[#ctx.requested + 1] = "spell " .. id end,
    }
    env.C_CurrencyInfo = { GetCurrencyInfo = function(id) return ctx.currencies[id] and { name = ctx.currencies[id] } end }
    env.C_QuestLog = { IsQuestFlaggedCompleted = function(id) return ctx.questsDone[id] == true end }
    env.C_AddOns = {
        IsAddOnLoaded = function(name) return ctx.loaded[name] == true end,
        DoesAddOnExist = function(name) return ctx.addons[name] ~= nil end,
        -- The client answers a name it has no addon for with an error.
        GetAddOnMetadata = function(name, field)
            local meta = ctx.addons[name] or error("no addon named " .. name)
            return meta[field]
        end,
    }
    env.GetAchievementInfo = function(id) return id, ctx.achievements[id] end
    env.GetAchievementCriteriaInfo = function(a, i) return ctx.criteria[a .. "." .. i] end
    env.GetAchievementCriteriaInfoByID = function(a, id) return ctx.criteria[a .. ":" .. id] end
    env.ChatEdit_InsertLink = function(link) ctx.linked[#ctx.linked + 1] = link return true end

    if client == "retail" then
        env.issecretvalue = function() return false end
        -- world.lockdown: a chat lockdown (an encounter, a key, a match)
        env.C_ChatInfo = { InChatMessagingLockdown = function() return w.lockdown == true end }
        env.C_EventUtils = { IsEventValid = function(e) return e == "ADDON_RESTRICTION_STATE_CHANGED" end }
        env.C_TooltipInfo = { GetHyperlink = function(link)
            local id = tonumber(link:match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
            local name = id and ctx.npcs[id]
            return name and { lines = { { leftText = name } } } or { lines = {} }
        end }
        env.C_QuestLog.GetTitleForQuestID = function(id) return ctx.quests[id] end
        env.C_QuestLog.RequestLoadQuestByID = function(id) ctx.requested[#ctx.requested + 1] = "quest " .. id end
        env.C_Reputation = { GetFactionDataByID = function(id) return ctx.factions[id] and { name = ctx.factions[id] } end }
        env.C_Map.CanSetUserWaypointOnMap = function(id) return MAPS[id] ~= nil and MAPS[id].at ~= nil end
        env.C_Map.SetUserWaypoint = function(point) ctx.waypoints[#ctx.waypoints + 1] = point end
        env.C_SuperTrack = { SetSuperTrackedUserWaypoint = function(on) ctx.tracked = on end }
        env.UiMapPoint = { CreateFromCoordinates = function(id, x, y) return { mapID = id, x = x, y = y } end }
        env.MAP_PIN_HYPERLINK = "Map Pin Location"
    else
        env.C_QuestLog.GetQuestInfo = function(id) return ctx.quests[id] end
        env.GetFactionInfoByID = function(id) return ctx.factions[id], "", 4 end
    end
end

-- ==== EasyFind and HandyNotes ================================================

-- EasyFind's own rows: ctx.listed["name@mapID"] = npcID or true (its map
-- search's rows), ctx.creatures[npcID] = true (its creature catalog).
local function FakeAPI(ctx, opts)
    local rec = ctx.api
    local API = { VERSION = opts.apiVersion or 1, MINOR = opts.apiMinor or 7 }
    function API.RegisterExtension(def) rec.extension = def return true end
    function API.RegisterSearchProvider(def) rec.provider = def return true end
    function API.RegisterRowDecorator(def) rec.decorator = def return true end
    -- As EasyFind does: the rows built again at once, and the shown rows'
    -- decorations asked again (the echo 1.0.5 took for a search).
    function API.RefreshSearchProvider(key)
        rec.refreshes[#rec.refreshes + 1] = key
        if rec.provider and rec.provider.rows then rec.provider.rows() end
    end
    function API.RefreshRowDecorations()
        rec.repaints = rec.repaints + 1
        if rec.decorator and rec.decorator.candidates then rec.decorator.candidates() end
    end
    -- Extension events; EasyFind's searchFocused through ctx.Focus().
    rec.listeners = {}
    function API.On(id, event, fn)
        local key = id .. ":" .. event
        rec.listeners[key] = rec.listeners[key] or {}
        table.insert(rec.listeners[key], fn)
    end
    function API.HasRow(name, mapID)
        rec.asked = rec.asked + 1
        return ctx.listed[name:lower() .. "@" .. mapID] or false
    end
    function API.HasCreature(npcID) return ctx.creatures[npcID] == true end
    function API.WarmCreatureIndex() ctx.warmed = (ctx.warmed or 0) + 1 end
    -- Where the rows let the frame go (EasyFind 5.4.0 on).
    function API.SliceCheckpoint() rec.checkpoints = (rec.checkpoints or 0) + 1 end
    function API.HasAction(id, name)
        if id == "notes" and name == "checklistKinds" then return ctx.world.notesTicks == true end
        if name == "navigateTrip" then return ctx.world.gpsTrip == true end
        return id == "gps" and name == "navigate" and ctx.world.gps
    end
    -- List buttons and checklists (EasyFind MINOR 22): recorded.
    function API.LinkChecklists(id, handlers) rec.linked = { id = id, handlers = handlers } end
    function API.RegisterListAction(def)
        if def.key == "handynotesRoute" then rec.routeAction = def else rec.listAction = def end
        return true
    end
    function API.LinkedChecklist(id, key, title, make)
        rec.checklist = { id = id, key = key, title = title, make = make }
        return ctx.world.notes ~= false and 7 or nil
    end
    function API.SyncChecklist(noteID, entries) rec.synced = { noteID = noteID, entries = entries } end
    function API.OpenNote(noteID) rec.opened = noteID end
    function API.CallAction(id, name, dest, o)
        rec.actions[#rec.actions + 1] = { id = id, name = name, dest = dest, opts = o }
        return true
    end
    return API
end

-- A plugin in the shape HandyNotes reads: GetNodes2(map) gives an
-- iterator over coord -> node for that map. A node with `continent` is
-- also shown on that map, handed back with its own map's id. `wrapped`
-- keeps the nodes under a data field, as some plugin cores do.
function Harness.Plugin(nodes, opts)
    opts = opts or {}
    local handler = { nodes = nodes, calls = 0 }
    function handler:GetNodes2(mapID)
        self.calls = self.calls + 1
        local own = nodes[mapID] or {}
        local list = {}
        for coord, node in pairs(own) do list[#list + 1] = { coord = coord, node = node } end
        for zone, zoneNodes in pairs(nodes) do
            for coord, node in pairs(zoneNodes) do
                if node.continent == mapID then list[#list + 1] = { coord = coord, map = zone, node = node } end
            end
        end
        table.sort(list, function(a, b) return a.coord < b.coord end)
        local state = {}
        for _, item in ipairs(list) do
            if not item.map then state[item.coord] = item.node end
        end
        if opts.wrapped then state = { data = state } end
        local i = 0
        local function iter()
            i = i + 1
            local item = list[i]
            if not item then return nil end
            return item.coord, item.map, item.node.icon or opts.icon
        end
        return iter, state, nil
    end
    return handler
end

function Harness.Coord(x, y)
    return math.floor(x * 10000 + 0.5) * 10000 + math.floor(y * 10000 + 0.5)
end

-- HandyNotes' options as AceConfigRegistry hands them out: names maps a
-- plugin to its name there, or to { name, groups }; a names of false makes
-- the fetch throw.
local function FakeLibStub(names)
    local reg = {}
    function reg:GetOptionsTable(app, uiType, uiName)
        if names == false then error("a plugin's options table is malformed") end
        -- The registry's own check (AceConfigRegistry-3.0 validateGetterArgs).
        if not (type(uiName) == "string" and uiName:match("[A-Za-z]%-[0-9]")) then
            error("AceConfigRegistry-3.0: Requesting options table: 'uiName' - badly formatted or missing version number")
        end
        if app ~= "HandyNotes" then return nil end
        local plugins = {}
        for plugin, name in pairs(names) do
            local entry = { type = "group", name = type(name) == "table" and name.name or name }
            -- groups: its Show groups setting's labels, built by a values function.
            local groups = type(name) == "table" and name.groups
            if groups then
                entry.args = { display = { type = "group", args = { groupsHidden = { type = "multiselect",
                    values = function(info) info.option.values = groups return groups end } } } }
            end
            plugins[plugin] = entry
        end
        return { args = { plugins = { args = plugins } } }
    end
    return function(lib, silent)
        if lib == "AceConfigRegistry-3.0" then return reg end
        assert(silent, "no library " .. lib)
    end
end

local function FakeHandyNotes(ctx)
    local HN = { plugins = {}, enabled = true, notified = 0 }
    HN.db = { profile = { enabledPlugins = setmetatable({}, { __index = function() return true end }) } }
    function HN:getXY(id) return math.floor(id / 10000) / 10000, (id % 10000) / 10000 end
    function HN:IsEnabled() return self.enabled end
    function HN:UpdatePluginMap(_, pluginName) self.notified = self.notified + 1 return pluginName end
    function HN:UpdateWorldMap() self.notified = self.notified + 1 end
    ctx.loaded.HandyNotes = true
    ctx.addons.HandyNotes = { Title = "HandyNotes" }
    return HN
end

-- ==== loading ================================================================

-- opts: client ("retail" default or "classic"), gps (the GPS extension
-- installed), easyfind = false (no EasyFind), apiVersion, apiMinor,
-- handynotes = false (not loaded), bare = true (loaded without its plugin
-- list), login = false (stop before PLAYER_LOGIN), plugins = { name =
-- handler }, addons = { folder = { Title = ... } }, optionNames = { plugin =
-- its name in HandyNotes' options } (false: the fetch throws), db (saved
-- settings).
function Harness.Load(opts)
    opts = opts or {}
    local ctx = {
        now = 0, ms = 0, ran = 0, timers = {}, frames = {}, printed = {}, errors = {}, linked = {}, waypoints = {}, requested = {},
        api = { refreshes = {}, actions = {}, repaints = 0, asked = 0 }, listed = {}, creatures = {},
        world = { map = 1, shift = false, gps = opts.gps == true },
        npcs = {}, items = {}, spells = {}, quests = {}, questsDone = {}, factions = {}, currencies = {},
        achievements = {}, criteria = {}, loaded = {}, addons = {},
    }
    ctx.Fire = function(event, ...) Harness.Fire(ctx, event, ...) end
    ctx.Advance = function(seconds) Harness.Advance(ctx, seconds) end
    -- The player puts the cursor in the search bar (EasyFind MINOR 19).
    ctx.Focus = function()
        for _, fn in ipairs(ctx.api.listeners and ctx.api.listeners["easyfind:searchFocused"] or {}) do fn() end
    end
    local env = setmetatable({}, { __index = _G })
    env._G = env
    ctx.env = env
    Game(ctx, opts.client or "retail")
    if opts.easyfind ~= false then env.EasyFind = { API = FakeAPI(ctx, opts) } end
    if opts.handynotes ~= false then
        local HN = FakeHandyNotes(ctx)
        if opts.bare then HN.plugins = nil end
        for name, handler in pairs(opts.plugins or {}) do HN.plugins[name] = handler end
        env.HandyNotes = HN
        ctx.hn = HN
    end
    for folder, meta in pairs(opts.addons or {}) do ctx.addons[folder] = meta end
    if opts.optionNames ~= nil then env.LibStub = FakeLibStub(opts.optionNames) end
    env.EasyFindHandyNotesDB = opts.db

    local ns = {}
    local _, files = Harness.Toc()
    for _, file in ipairs(files) do
        local chunk = assert(loadfile(ROOT .. "/" .. file, "t", env))
        chunk("EasyFind_HandyNotes", ns)
    end
    ctx.ns, ctx.L = ns, ns.L
    ctx.extension, ctx.provider, ctx.decorator = ctx.api.extension, ctx.api.provider, ctx.api.decorator
    if opts.login ~= false then ctx.Fire("PLAYER_LOGIN") end
    return ctx
end

-- Every frame's OnEvent hears the event.
function Harness.Fire(ctx, event, ...)
    for _, f in ipairs(ctx.frames) do
        if f.scripts.OnEvent and f.events[event] then f.scripts.OnEvent(f, event, ...) end
    end
end

-- The clock moves on; every timer due by then runs, earliest first,
-- the ones those schedule included.
function Harness.Advance(ctx, seconds)
    ctx.now = ctx.now + (seconds or 0)
    for _ = 1, 100000 do
        local due, best
        for i, t in ipairs(ctx.timers) do
            if t.at <= ctx.now and (not best or t.at < best.at or (t.at == best.at and t.seq < best.seq)) then
                due, best = i, t
            end
        end
        if not due then return end
        ctx.ran = ctx.ran + 1
        table.remove(ctx.timers, due).fn()
    end
    error("timers never settle")
end

-- The rows the search gets once the walk is done.
function Harness.Rows(ctx)
    ctx.provider.rows()
    ctx.Advance(0)
    return ctx.provider.rows()
end

-- EasyFind's rule for a query of several words (Database:ScoreEntryFields):
-- each word of two letters or more starts a word of the row's name, of
-- one of its keywords, or of its place's words.
-- A row with a numeric mapID also answers to its place (MINOR 7): its map,
-- the maps above it up to the continent, and a two-word continent's
-- initials ("ek").
local function PlaceWords(mapID, out)
    local id = mapID
    while MAPS[id] and MAPS[id].type >= 2 do
        local name = MAPS[id].name:lower()
        for w in name:gmatch("%S+") do out[#out + 1] = w end
        if MAPS[id].type == 2 then
            local initials, n = "", 0
            for w in name:gmatch("%S+") do initials, n = initials .. w:sub(1, 1), n + 1 end
            if n >= 2 then out[#out + 1] = initials end
            break
        end
        id = MAPS[id].parent
    end
end

function Harness.Matches(row, query)
    local words = {}
    for w in row.name:lower():gmatch("%S+") do words[#words + 1] = w end
    for _, kw in ipairs(row.keywords or {}) do
        for w in kw:lower():gmatch("%S+") do words[#words + 1] = w end
    end
    if type(row.mapID) == "number" then PlaceWords(row.mapID, words) end
    for q in query:lower():gmatch("%S+") do
        if #q >= 2 then
            local hit = false
            for _, w in ipairs(words) do hit = hit or w:sub(1, #q) == q end
            if not hit then return false end
        end
    end
    return true
end

-- The names of the rows a query finds, in order.
function Harness.Find(rows, query)
    local out = {}
    for _, row in ipairs(rows) do
        if Harness.Matches(row, query) then out[#out + 1] = row.name end
    end
    return table.concat(out, ", ")
end

-- The row named so, or nil.
function Harness.Row(rows, name)
    for _, row in ipairs(rows) do if row.name == name then return row end end
    return nil
end

-- A tooltip that keeps its lines.
function Harness.Tooltip()
    local tt = { lines = {} }
    function tt:SetText(text) self.lines = { text } end
    function tt:AddLine(text) self.lines[#self.lines + 1] = text end
    return tt
end

return Harness
