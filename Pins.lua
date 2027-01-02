-- HandyNotes' map pins in EasyFind, read as its own map reads them: a pin
-- EasyFind lists adds to EasyFind's row, any other is a row of its own.
local _, ns = ...
local API = EasyFind and EasyFind.API
if not (API and API.VERSION == 1) then return end

local L = ns.L
-- Loaded beside HandyNotes (OptionalDeps), nothing without it.
local IsAddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
if not (IsAddOnLoaded and IsAddOnLoaded("HandyNotes")) then return end

-- HasRow and HasCreature say which pins EasyFind lists itself; MINOR 7
-- lets its marked rows share @hn and our words, and places our rows.
if (API.MINOR or 0) < 7 then
    local notice = CreateFrame("Frame")
    notice:RegisterEvent("PLAYER_LOGIN")
    notice:SetScript("OnEvent", function()
        notice:UnregisterEvent("PLAYER_LOGIN")
        print("|cff66ccff" .. L["EXT_NAME"] .. ":|r " .. L["NEEDS_NEWER"])
    end)
    return
end
local KEY = "handynotes"
local ICON = "Interface\\AddOns\\EasyFind_HandyNotes\\map"
local COSMIC, AZEROTH = 946, 947
local WALK_MS = 4                          -- each frame's share of the pin walk
local RESOLVE_WAIT, RESOLVE_TRIES = 2, 3   -- names the server has not sent yet
local REWALK_GAP = 30                      -- seconds at least between two walks after a redraw
local NAME_FIELDS = { "label", "name", "title", "text", "desc" }
local NOTE_FIELDS = { "description", "note", "desc" }
-- A node's own word for what it is ("auctioneers", "Herbalism", "rare").
local KIND_FIELDS = { "category", "group", "type", "profession", "description" }
local KIND_MAX = 40   -- longer text is a note, not a kind
-- The skyriding spell the glyph group's pins ask for: its name, in the
-- client's language, makes "skyriding glyph" find them.
local SKYRIDING_SPELL, GLYPH_GROUP = 376777, "glyphs"

local C_Map, C_Item, C_QuestLog, C_Spell, C_CurrencyInfo, C_Timer, C_AddOns =
      C_Map, C_Item, C_QuestLog, C_Spell, C_CurrencyInfo, C_Timer, C_AddOns
local IsShiftKeyDown, CreateVector2D, GetTime, debugprofilestop = IsShiftKeyDown, CreateVector2D, GetTime, debugprofilestop
local sformat, floor, mmin, wipe = string.format, math.floor, math.min, wipe
local issecretvalue = issecretvalue or function(_) return false end
-- Era, TBC and Mists: the classic quest title and faction calls, an NPC's
-- name from a hidden tooltip, no user waypoints or map pin links.
local QuestTitle = C_QuestLog.GetTitleForQuestID or C_QuestLog.GetQuestInfo
local RequestQuest = C_QuestLog.RequestLoadQuestByID
local FactionData = C_Reputation and C_Reputation.GetFactionDataByID
local TooltipLink = C_TooltipInfo and C_TooltipInfo.GetHyperlink
local WAYPOINTS = C_Map.SetUserWaypoint ~= nil and C_SuperTrack ~= nil
-- In a chat lockdown plugins read the calendar and more as secrets.
local InLockdown = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown or function() return false end
local RESTRICTION = "ADDON_RESTRICTION_STATE_CHANGED"
local RESTRICTION_EVENT = C_EventUtils and C_EventUtils.IsEventValid and C_EventUtils.IsEventValid(RESTRICTION)

-- Module state: HandyNotes once bound, the map list, per plugin its own
-- rows and the pins EasyFind lists, what to walk again.
local H = { ready = false, index = {}, lookup = {}, decor = {}, titles = {}, zones = {}, zoneOf = {}, npcs = {},
            dirty = {}, all = true, gens = {}, lootPending = {}, groupLabels = {} }
local events = CreateFrame("Frame")

local function DB()
    EasyFindHandyNotesDB = EasyFindHandyNotesDB or {}
    return EasyFindHandyNotesDB
end

local function ErrorHandler(err)
    geterrorhandler()(err .. "\n" .. debugstack(2))
end

-- ==== names ================================================================

local function Strip(s)
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
             :gsub("\n", ", "):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function TooltipTitle(link)
    if TooltipLink then
        local data = TooltipLink(link)
        local line = data and data.lines and data.lines[1]
        return line and line.leftText
    end
    local scan = H.scan
    if not scan then
        scan = CreateFrame("GameTooltip", "EasyFindHandyNotesScan", nil, "GameTooltipTemplate")
        H.scan = scan
    end
    scan:SetOwner(WorldFrame, "ANCHOR_NONE")
    scan:SetHyperlink(link)
    local line = _G["EasyFindHandyNotesScanTextLeft1"]
    local text = scan:NumLines() > 0 and line and line:GetText() or nil
    scan:Hide()
    return text
end

local function NpcName(id)
    local name = H.npcs[id]
    if name then return name end
    name = TooltipTitle("unit:Creature-0-0-0-0-" .. id)
    if issecretvalue(name) or name == nil then return nil end
    if type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT then return nil end
    H.npcs[id] = name
    return name
end

-- A criterion under 100 is an index into the achievement, above it an id.
local function CriteriaName(achievement, criterion)
    local ok, text
    if criterion < 100 then
        ok, text = pcall(GetAchievementCriteriaInfo, achievement, criterion)
    else
        ok, text = pcall(GetAchievementCriteriaInfoByID, achievement, criterion)
    end
    if ok and type(text) == "string" and text ~= "" then return text end
    return nil
end

local function AchievementName(id)
    local ok, _, name = pcall(GetAchievementInfo, id)
    return ok and name or nil
end

local function TokenName(what, id, sub, text)
    if what =="npc" then return NpcName(id) or text end
    if what =="item" then
        local name = C_Item.GetItemNameByID(id)
        if not name then C_Item.RequestLoadItemDataByID(id) end
        return name or text
    end
    if what == "quest" or what == "daily" then
        local name = QuestTitle(id)
        if not name and RequestQuest then RequestQuest(id) end
        return name or text
    end
    if what =="spell" then
        local name = C_Spell.GetSpellName(id)
        if not name then C_Spell.RequestLoadSpellData(id) end
        return name or text
    end
    if what =="achievement" then
        if sub then return CriteriaName(id, sub) or text end
        return AchievementName(id) or text
    end
    if what =="currency" then
        local info = C_CurrencyInfo.GetCurrencyInfo(id)
        return info and info.name or text
    end
    if what =="faction" then
        if FactionData then
            local info = FactionData(id)
            return info and info.name or text
        end
        return GetFactionInfoByID and GetFactionInfoByID(id) or text
    end
    if what =="map" then
        local info = C_Map.GetMapInfo(id)
        return info and info.name or text
    end
    if what =="area" then return C_Map.GetAreaInfo(id) or text end
    if what =="pet" and C_PetJournal then return C_PetJournal.GetPetInfoBySpeciesID(id) or text end
    return text
end

-- {kind:id}, {kind:id.sub}, {kind:id:text} become names, {kind:text} its text;
-- also whether a name is still on its way. Nil for a label left empty.
local function Render(label)
    local unresolved = false
    local out = label:gsub("{(%l+):(%d+)%.?(%d*):?([^{}]*)}", function(what, id, sub, text)
        local name = TokenName(what, tonumber(id), tonumber(sub), text ~= "" and text or nil)
        if name then return name end
        unresolved = true
        return ""
    end)
    out = Strip((out:gsub("{%l+:([^{}]*)}", "%1")))
    return out ~= "" and out or nil, unresolved
end

local function Get(node, key) return node[key] end

-- A plugin's node may answer a field through a getter that throws.
local function Field(node, key)
    local ok, value = pcall(Get, node, key)
    if ok then return value end
    return nil
end

-- A loot entry: an item id, or a table holding it ({ id }, { 1234, mount = ... }).
local function LootItem(entry)
    if type(entry) == "table" then entry = entry.id or entry[1] end
    return type(entry) == "number" and entry or nil
end

local function ItemName(id)
    local name = C_Item.GetItemNameByID(id)
    if not name then C_Item.RequestLoadItemDataByID(id) end
    return name
end

-- The names of what the pin drops, as far as the client knows them; the
-- ids still on their way second, else false.
local function LootNames(node)
    local loot = Field(node, "loot")
    if type(loot) ~= "table" then return nil, false end
    local names, missing = {}, false
    for i = 1, #loot do
        local id = LootItem(loot[i])
        local name = id and ItemName(id)
        if name then
            names[#names + 1] = name
        elseif id then
            missing = missing or {}
            missing[#missing + 1] = id
        end
    end
    return names, missing
end

-- Whether a name the pin's words waited on has come.
local function LootArrived(ids)
    for i = 1, #ids do
        if C_Item.GetItemNameByID(ids[i]) then return true end
    end
    return false
end

-- A pin without a text field, named from the ids it carries.
local function IdName(node)
    local npc = Field(node, "npc")
    if type(npc) == "number" then
        local name = NpcName(npc)
        return name, name == nil
    end
    local achievement, criterion = Field(node, "achievement"), Field(node, "criteria")
    if type(criterion) == "table" then criterion = criterion[1] end
    if type(achievement) == "number" and type(criterion) == "number" then
        local name = CriteriaName(achievement, criterion)
        if name then return name, false end
    end
    local loot = Field(node, "loot")
    local item = type(loot) == "table" and LootItem(loot[1])
    if item then
        local name = ItemName(item)
        return name, name == nil
    end
    if type(achievement) == "number" then
        local name = AchievementName(achievement)
        if name then return name, false end
    end
    local currency = Field(node, "currency")
    if type(currency) == "number" then
        local info = C_CurrencyInfo.GetCurrencyInfo(currency)
        if info then return info.name, false end
    end
    return nil, false
end

-- A title's first line with its empty comma fields gone: MapNotes keeps a
-- portal room as "Boralus , , Portalroom," and a "==> place" line per portal.
local function FirstLine(value)
    local parts = {}
    for part in (Strip(value:match("^%s*([^\r\n]*)") or "") .. ","):gmatch("([^,]*),") do
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        if part ~= "" then parts[#parts + 1] = part end
    end
    return table.concat(parts, ", ")
end

-- The node's first text field.
local function NameText(node)
    for i = 1, #NAME_FIELDS do
        local value = Field(node, NAME_FIELDS[i])
        if type(value) == "string" and value ~= "" then return value end
    end
end

-- The pin's name from the node its plugin keeps behind the coord: its
-- first text field's first line with the tokens rendered, else its ids.
local function NameOf(node)
    local value = NameText(node)
    if value then
        if value:find("{", 1, true) then return Render(value) end
        local name = FirstLine(value)
        if name ~= "" then return name, false end
    end
    return IdName(node)
end

-- Done as the plugin sees it: its own check, else its quests all flagged.
local function IsDone(node)
    local check = Field(node, "IsCompleted")
    if type(check) == "function" then
        local ok, done = pcall(check, node)
        return ok and done == true
    end
    local quest = Field(node, "quest")
    if type(quest) == "number" then return C_QuestLog.IsQuestFlaggedCompleted(quest) end
    if type(quest) == "table" and #quest > 0 then
        for i = 1, #quest do
            if not C_QuestLog.IsQuestFlaggedCompleted(quest[i]) then return false end
        end
        return true
    end
    return false
end

-- A pin's one quest: Notes ticks its line when the game counts it done.
local function PinQuest(node)
    local quest = Field(node, "quest")
    if type(quest) == "table" and #quest == 1 then quest = quest[1] end
    return type(quest) == "number" and quest or nil
end

-- ==== HandyNotes ===========================================================

local function Bind()
    local HN = _G.HandyNotes
    if type(HN) ~= "table" or type(HN.plugins) ~= "table" or type(HN.getXY) ~= "function"
       or type(HN.UpdatePluginMap) ~= "function" or type(HN.UpdateWorldMap) ~= "function" then
        return false
    end
    H.hn = HN
    return true
end

local function HandyNotesOn()
    local HN = H.hn
    if type(HN.IsEnabled) ~= "function" then return true end
    return HN:IsEnabled() == true
end

-- The player's own switch for the plugin in HandyNotes' options, read as
-- its map reads it (a default of on for every plugin).
local function PluginShown(name)
    local profile = H.hn.db and H.hn.db.profile
    local enabled = profile and profile.enabledPlugins
    return not enabled or enabled[name] == true
end

-- A plugin registers under a name of its own, its folder often under
-- another; metadata for a missing addon is never asked.
local function AddonTitle(addon)
    return C_AddOns.DoesAddOnExist(addon) and C_AddOns.GetAddOnMetadata(addon, "Title") or nil
end

-- The plugin's entry in HandyNotes' own options list.
local function PluginOptions(name)
    local reg = LibStub and LibStub("AceConfigRegistry-3.0", true)
    if not reg then return nil end
    -- The first fetch validates every plugin's options table, which may throw;
    -- the registry refuses a ui name without a version.
    local ok, opts = pcall(reg.GetOptionsTable, reg, "HandyNotes", "dialog", "EasyFind_HandyNotes-1.0")
    local plugins = ok and type(opts) == "table" and type(opts.args) == "table" and opts.args.plugins
    local entry = type(plugins) == "table" and type(plugins.args) == "table" and plugins.args[name]
    return type(entry) == "table" and entry or nil
end

local function OptionsName(name)
    local entry = PluginOptions(name)
    local text = entry and entry.name
    return type(text) == "string" and text ~= "" and text or nil
end

local function FindOption(group, key, depth)
    local args = type(group) == "table" and group.args
    if type(args) ~= "table" or depth > 4 then return nil end
    if type(args[key]) == "table" then return args[key] end
    for _, child in pairs(args) do
        local found = FindOption(child, key, depth + 1)
        if found then return found end
    end
end

-- A plugin's names for its group keys ("glyphs": "Skyriding Glyphs"), from
-- its Show groups setting; none for a plugin without one.
local function GroupLabels(name)
    local labels = H.groupLabels[name]
    if labels then return labels end
    labels = {}
    H.groupLabels[name] = labels
    local option = FindOption(PluginOptions(name), "groupsHidden", 1)
    local values = option and option.values
    if type(values) == "function" then
        local ok, got = pcall(values, { option = option })
        values = ok and got or nil
    end
    if type(values) == "table" then
        for key, label in pairs(values) do
            if type(key) == "string" and type(label) == "string" and not issecretvalue(label) then labels[key] = label end
        end
    end
    return labels
end

local function PluginTitle(name)
    local title = H.titles[name]
    if title then return title end
    -- The addon's title first: a plugin's options name may be its folder's
    -- ("ShadowlandsTreasures") or carry its version ("MapNotes - 3.8.0").
    title = AddonTitle(name) or AddonTitle("HandyNotes_" .. name) or OptionsName(name)
    title = title and (Strip(title):gsub("^HandyNotes:%s*", "")) or (name:gsub("^HandyNotes_", ""))
    H.titles[name] = title
    return title
end

local function ZoneName(mapID)
    local name = H.zones[mapID]
    if name then return name end
    local info = C_Map.GetMapInfo(mapID)
    name = info and info.name or "?"
    H.zones[mapID] = name
    return name
end

-- The zone a map belongs to: itself, or its nearest zone above it (a
-- city's cellar, a cave). A continent or anything above has none.
local ZONE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
local function ZoneOf(mapID)
    local zone = H.zoneOf[mapID]
    if zone ~= nil then return zone end
    zone = false
    local id = mapID
    for _ = 1, 10 do
        local info = id and C_Map.GetMapInfo(id)
        if not info or (info.mapType and info.mapType < ZONE) then break end
        if info.mapType == ZONE then
            zone = id
            break
        end
        id = info.parentMapID
    end
    H.zoneOf[mapID] = zone
    return zone
end

local function SameZone(a, b)
    if a == b then return true end
    local za = ZoneOf(a)
    return za and za == ZoneOf(b) or false
end


-- Every map under both roots: Azeroth's own walk stands where a client
-- answers no children for the cosmic map.
local function MapList()
    if H.maps then return H.maps end
    local list, seen = { COSMIC, AZEROTH }, { [COSMIC] = true, [AZEROTH] = true }
    for _, root in ipairs({ COSMIC, AZEROTH }) do
        local kids = C_Map.GetMapChildrenInfo(root, nil, true)
        for i = 1, kids and #kids or 0 do
            local id = kids[i].mapID
            if not seen[id] then
                seen[id] = true
                list[#list + 1] = id
            end
        end
    end
    H.maps = list
    return list
end

local function EntryKey(mapID, coord)
    return mapID * 100000000 + coord
end

local function IsTexture(v)
    return type(v) == "string" or type(v) == "number"
end

-- The pin's own art: a file, or a cut of one as EasyFind's painter takes it.
local function PinIcon(iconpath)
    if IsTexture(iconpath) then return iconpath end
    if type(iconpath) ~= "table" or not IsTexture(iconpath.icon) then return nil end
    local l, r, t, b = iconpath.tCoordLeft, iconpath.tCoordRight, iconpath.tCoordTop, iconpath.tCoordBottom
    if not l then return iconpath.icon end
    return { file = iconpath.icon, coords = { l, r or 1, t or 0, b or 1 } }
end

local function NpcID(node)
    local id = Field(node, "npcID")
    if type(id) ~= "number" then id = Field(node, "npc") end
    return type(id) == "number" and id or nil
end

local function Entry(plugin, mapID, coord, node, iconpath)
    local name, unresolved = NameOf(node)
    local x, y = H.hn:getXY(coord)
    local e = { name = name, plugin = plugin, mapID = mapID, coord = coord, x = x, y = y, node = node,
                icon = PinIcon(iconpath), npcID = NpcID(node), done = IsDone(node), unresolved = unresolved or nil,
                gen = H.gens[plugin] }
    local continent, pos = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x, y))
    if pos then
        e.ci = continent
        e.wx, e.wy = pos:GetXY()
    end
    return e
end

-- One plugin's pins on one map through HandyNotes' own iterator, so its
-- settings apply; the iterator's state holds the node behind each coord.
-- A plugin's own error ends its map, never reported in our name; one gone
-- from HandyNotes since the walk began has no map left. True once the map
-- is done; at the deadline the cursor keeps the iterator for the next frame
-- (one plugin's big map ran a frame to 19 ms past its share).
local function WalkMap(cur, deadline)
    if not cur.iter then
        local handler = cur.handler
        if type(handler) ~= "table" or type(handler.GetNodes2) ~= "function" then return true end
        local ok, iter, state, init = pcall(handler.GetNodes2, handler, cur.mapID, false)
        if not ok or type(iter) ~= "function" then return true end
        cur.iter, cur.state, cur.prev = iter, state, init
    end
    local iter, state, prev = cur.iter, cur.state, cur.prev
    local plugin, mapID, out = cur.plugin, cur.mapID, cur.out
    local n = 0
    while true do
        local fine, coord, mapID2, iconpath = pcall(iter, state, prev)
        if not fine or coord == nil then
            cur.iter = nil
            return true
        end
        prev = coord
        -- A zone's pin shown on its continent is indexed from the zone.
        if not (mapID2 and mapID2 ~= mapID) and type(state) == "table" then
            local node = rawget(state, coord)
            if node == nil then
                local data = rawget(state, "data")
                node = type(data) == "table" and rawget(data, coord) or nil
            end
            if type(node) == "table" then out[#out + 1] = Entry(plugin, mapID, coord, node, iconpath) end
        end
        n = n + 1
        if n % 8 == 0 and debugprofilestop() >= deadline then
            cur.prev = prev
            return false
        end
    end
end

-- ==== the index ============================================================

local StartWalk

local function Refresh()
    API.RefreshSearchProvider(KEY)
    API.RefreshRowDecorations()
end

local function Push(t, key, e)
    local list = t[key]
    if list then list[#list + 1] = e else t[key] = { e } end
end

-- EasyFind's own row for the pin: the creature's id, true for a place.
local function Listed(e)
    if e.npcID and API.HasCreature(e.npcID) then return e.npcID end
    return e.name ~= nil and API.HasRow(e.name, e.mapID)
end

-- A pin EasyFind lists marks EasyFind's row; any other is a row of ours.
local function Add(e)
    local plugin = e.plugin
    local hit = Listed(e)
    if hit then
        local decor = H.decor[plugin]
        if not decor then
            decor = { byNpc = {}, byName = {} }
            H.decor[plugin] = decor
        end
        if type(hit) == "number" then
            e.rowNpc = hit
            Push(decor.byNpc, hit, e)
        end
        if e.name then Push(decor.byName, e.name:lower(), e) end
        return
    end
    local index = H.index[plugin]
    if not index then
        index = {}
        H.index[plugin] = index
        H.lookup[plugin] = {}
    end
    index[#index + 1] = e
    H.lookup[plugin][EntryKey(e.mapID, e.coord)] = e
end

local function Drop(plugin)
    H.index[plugin], H.lookup[plugin], H.decor[plugin] = nil, nil, nil
end

-- Pins whose name had not arrived: asked again a little later, the
-- frame's share at a time (thousands of unnamed creatures on a French
-- client ran too long in one frame, a player's report, 2026-11-19).
local function Resolve(pending, try)
    C_Timer.After(RESOLVE_WAIT, function()
        local left, added, i = {}, false, 1
        local function Step()
            local deadline = debugprofilestop() + WALK_MS
            while i <= #pending do
                local e = pending[i]
                i = i + 1
                if e.gen == H.gens[e.plugin] then
                    local name, unresolved = NameOf(e.node)
                    if e.carried then
                        -- Listed under the walk before's name: rebuilt only for a new one.
                        if name and not unresolved then
                            if name ~= e.name then added = true end
                            e.name, e.unresolved = name, nil
                        elseif try < RESOLVE_TRIES then
                            left[#left + 1] = e
                        end
                    -- The last try lists a pin under the part of its name known.
                    elseif name and (not unresolved or try == RESOLVE_TRIES) then
                        e.name, e.unresolved = name, nil
                        Add(e)
                        added = true
                    elseif unresolved and try < RESOLVE_TRIES then
                        left[#left + 1] = e
                    end
                end
                if debugprofilestop() >= deadline then return C_Timer.After(0, Step) end
            end
            if added then Refresh() end
            if #left > 0 then Resolve(left, try + 1) end
        end
        Step()
    end)
end

-- The plugin's pins as the walk before found them: the same spots, names,
-- icons and done marks, and no loot name missing when its rows were made.
local function SameIcon(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" or a.file ~= b.file then return false end
    local ca, cb = a.coords, b.coords
    return ca[1] == cb[1] and ca[2] == cb[2] and ca[3] == cb[3] and ca[4] == cb[4]
end

local function Unchanged(plugin, was)
    if H.lootPending[plugin] then return false end
    local now = H.lookup[plugin]
    if not (was and now) then return was == now end
    local n = 0
    for key, e in pairs(now) do
        local old = was[key]
        if not (old and old.name == e.name and old.done == e.done and SameIcon(old.icon, e.icon)) then return false end
        n = n + 1
    end
    for _ in pairs(was) do n = n - 1 end
    return n == 0
end

-- The walk's pins into the index, the frame's share at a time (1,800 pins
-- at once held a retail frame 145 ms). Pins all as before leave EasyFind's
-- rows as they are: each rebuild of them cost a retail frame 34 ms and the
-- search index a 60 ms one (2026-12-13).
local function Finish(fresh)
    local pending, plugins = {}, {}
    for plugin in pairs(fresh) do plugins[#plugins + 1] = plugin end
    local p, i = 1, 1
    local was, changed = nil, H.changed
    H.changed = nil
    local function Step()
        local deadline = debugprofilestop() + WALK_MS
        while p <= #plugins do
            local plugin = plugins[p]
            local entries = fresh[plugin]
            if i == 1 then
                was = H.lookup[plugin]
                Drop(plugin)
            end
            while i <= #entries do
                local e = entries[i]
                i = i + 1
                -- A creature EasyFind has needs no name of ours: its row has one.
                if e.npcID and API.HasCreature(e.npcID) then
                    Add(e)
                elseif e.unresolved then
                    -- Its name from the walk before meanwhile: no row gone, no rebuild
                    -- for a name the server sends again (four a walk, 2026-12-14).
                    local old = was and was[EntryKey(e.mapID, e.coord)]
                    if old and old.name then
                        e.name, e.carried = old.name, true
                        Add(e)
                    end
                    pending[#pending + 1] = e
                elseif e.name then
                    Add(e)
                end
                if debugprofilestop() >= deadline then return C_Timer.After(0, Step) end
            end
            if not changed and not Unchanged(plugin, was) then changed = true end
            p, i = p + 1, 1
        end
        H.walking = false
        if #pending > 0 then Resolve(pending, 1) end
        if changed then Refresh() end
    end
    Step()
end

-- A walk held by a chat lockdown goes on once it lifts.
local function Hold(fn)
    H.held = fn
    if RESTRICTION_EVENT then events:RegisterEvent(RESTRICTION) end
end

local function Resume()
    local held = H.held
    if not held or InLockdown() then return end
    H.held = nil
    if RESTRICTION_EVENT then events:UnregisterEvent(RESTRICTION) end
    C_Timer.After(0, held)
end

-- Walks every map for the plugins that need it, one plugin's map at a
-- time until the frame's share is spent (81 plugins ran too long at 60 maps).
StartWalk = function()
    if H.walking or not H.ready then return end
    if InLockdown() then return Hold(StartWalk) end
    local HN = H.hn
    local plugins, fresh = {}, {}
    for name, handler in pairs(HN.plugins) do
        if not PluginShown(name) then
            if H.index[name] then H.changed = true end
            Drop(name)
        elseif (H.all or H.dirty[name]) and type(handler.GetNodes2) == "function" then
            plugins[#plugins + 1] = name
            fresh[name] = {}
            H.gens[name] = (H.gens[name] or 0) + 1
        end
    end
    H.all = false
    wipe(H.dirty)
    H.walked = true
    H.lastWalk = GetTime()
    -- EasyFind's creature lookups built a slice at a time while the pins are
    -- read: built whole by the first lookup, they held a frame 47 ms.
    if not H.warmed and API.WarmCreatureIndex then
        H.warmed = true
        API.WarmCreatureIndex()
    end
    if #plugins == 0 then
        Refresh()
        return
    end
    H.walking = true
    local maps, m, p = MapList(), 1, 1
    local cur = {}
    -- Each plugin's group names first, one a frame: the first read checks
    -- every plugin's options and each walks its plugin's points.
    local labelled = 0
    local function Step()
        if InLockdown() then return Hold(Step) end
        if labelled < #plugins then
            labelled = labelled + 1
            GroupLabels(plugins[labelled])
            return C_Timer.After(0, Step)
        end
        local deadline = debugprofilestop() + WALK_MS
        repeat
            if not cur.iter then
                local name = plugins[p]
                cur.plugin, cur.handler, cur.mapID, cur.out = name, HN.plugins[name], maps[m], fresh[name]
            end
            local ok, done = xpcall(WalkMap, ErrorHandler, cur, deadline)
            if not ok or done then
                cur.iter = nil
                p = p + 1
                if p > #plugins then p, m = 1, m + 1 end
            end
        until m > #maps or debugprofilestop() >= deadline
        if m <= #maps then
            C_Timer.After(0, Step)
        else
            Finish(fresh)
        end
    end
    C_Timer.After(0, Step)
end

-- A redraw only marks a plugin's pins stale: walked again on every one,
-- plugins that redraw often (every expansion's treasures and rares, a
-- flight over many zones) kept a walk of every map running and the game
-- slow (a player's report, 2026-12-09).
local function MarkDirty(plugin)
    if plugin then H.dirty[plugin] = true else H.all = true end
end

-- Stale pins walked again when the player puts the cursor in EasyFind's
-- search bar, at most once each REWALK_GAP seconds; asked sooner, once when
-- the gap is up. Never from the rows EasyFind rebuilds at our own Refresh:
-- 1.0.5 took that for a search and walked every map each 30 s (2026-12-12).
local function Freshen()
    -- Nothing is walked at login or on a mere focus. The first walk waits
    -- until a search asks for our rows; after that a focus refreshes plugins
    -- whose pins changed.
    if not H.walked then return end
    if not (H.all or next(H.dirty)) or H.walking or H.rewalk then return end
    local wait = (H.lastWalk or 0) + REWALK_GAP - GetTime()
    if wait <= 0 then return StartWalk() end
    H.rewalk = true
    C_Timer.After(wait, function()
        H.rewalk = nil
        StartWalk()
    end)
end

-- ==== rows =================================================================

local function EntryOf(row)
    local lookup = row.plugin and H.lookup[row.plugin]
    return lookup and lookup[EntryKey(row.mapID, row.coord)] or nil
end

-- The same pin drawn on two maps (a zone and its continent) is one row.
local function SpotKey(e)
    if not e.wx then return e.plugin .. "\0" .. e.name .. "\0" .. e.mapID end
    return e.plugin .. "\0" .. e.name .. "\0" .. e.ci .. "\0" .. floor(e.wx / 5) .. "\0" .. floor(e.wy / 5)
end

-- Pins of one name keep one order (EasyFind's saved index matches it).
local function ByName(a, b)
    if a.name ~= b.name then return a.name < b.name end
    if a.plugin ~= b.plugin then return a.plugin < b.plugin end
    if a.mapID ~= b.mapID then return (a.mapID or 0) < (b.mapID or 0) end
    return (a.coord or 0) < (b.coord or 0)
end

-- EasyFind 5.4.0 on: the frame goes while the rows are built.
local Checkpoint = API and API.SliceCheckpoint or function() end

-- table.sort with the frame let go: a merge sort, runs of one width at a
-- time. One table.sort of thousands of pins was a 24-28 ms frame.
local function SortSliced(list, less)
    local n = #list
    local src, dst, width, moved = list, {}, 1, 0
    while width < n do
        for lo = 1, n, 2 * width do
            local mid, hi = mmin(lo + width, n + 1), mmin(lo + 2 * width, n + 1)
            local a, b = lo, mid
            for k = lo, hi - 1 do
                if b >= hi or (a < mid and not less(src[b], src[a])) then
                    dst[k], a = src[a], a + 1
                else
                    dst[k], b = src[b], b + 1
                end
            end
            moved = moved + hi - lo
            if moved >= 256 then
                moved = 0
                Checkpoint()
            end
        end
        src, dst, width = dst, src, width * 2
    end
    if src ~= list then
        for i = 1, n do list[i] = src[i] end
    end
end

-- A group object's own name for its pins ("Rares", "Skyriding Glyphs").
local function GroupLabel(group)
    local label = Field(group, "label")
    if type(label) == "string" then return label end
    local name = Field(group, "name")
    return type(name) == "string" and (name:gsub("_", " ")) or nil
end

-- The word added, if the value is a kind.
local function AddKind(words, value)
    if type(value) == "string" and value ~= "" and #value <= KIND_MAX and not value:find("{", 1, true) then
        -- "primaryProfession" -> "primary profession"
        local word = Strip(value:gsub("(%l)(%u)", "%1 %2")):lower()
        words[#words + 1] = word
        return word
    end
end

-- What a pin is and drops, as words the search matches with its name:
-- its plugin ("decor vendors"), its own kind, its loot. EasyFind adds its
-- place's words (MINOR 7). Built again while a loot name is on its way.
-- A creature pin with an `npc` and no group is what its plugin's options
-- call a rare.
local function Keywords(e)
    if e.keywords then return e.keywords end
    -- Words made while loot names were on their way: made again only once
    -- one of them has come, not at every ask (each decoration refresh).
    if e.lootWaiting and not LootArrived(e.lootWaiting) then
        H.lootPending[e.plugin] = true
        return e.partialWords
    end
    local words = { PluginTitle(e.plugin):lower() }
    -- The name text's other lines ("==> Silithus" under a portal room).
    local text = NameText(e.node)
    if text and not text:find("{", 1, true) then
        for line in text:gmatch("\n([^\n]+)") do
            local word = FirstLine((line:gsub("^%s*==>%s*", ""))):lower()
            if word ~= "" then words[#words + 1] = word end
        end
    end
    local loot, missing = LootNames(e.node)
    -- A walk after its names arrive rebuilds the rows (Unchanged).
    if missing then H.lootPending[e.plugin] = true end
    for i = 1, loot and #loot or 0 do words[#words + 1] = loot[i]:lower() end
    for i = 1, #KIND_FIELDS do
        local field = KIND_FIELDS[i]
        local value = Field(e.node, field)
        if type(value) == "table" and field == "group" then value = GroupLabel(value) end
        local word = AddKind(words, value)
        -- Its group is what it is, for EasyFind's rows (API kind, MINOR 20),
        -- as its plugin names the group.
        if field == "group" then
            local label = type(value) == "string" and GroupLabels(e.plugin)[value]
            e.kind = (label and AddKind(words, label)) or word or e.kind
            local skyriding = value == GLYPH_GROUP and C_Spell.GetSpellName(SKYRIDING_SPELL)
            if type(skyriding) == "string" and skyriding ~= "" then words[#words + 1] = skyriding:lower() end
        end
    end
    if Field(e.node, "group") == nil and type(Field(e.node, "npc")) == "number" then
        e.kind = AddKind(words, "rare")
    end
    if missing then
        e.partialWords, e.lootWaiting = words, missing
    else
        e.keywords, e.partialWords, e.lootWaiting = words, nil, nil
    end
    return words
end

-- What the pin drops, under one heading.
local function AddLoot(tt, node)
    local loot = LootNames(node)
    if not loot or #loot == 0 then return false end
    tt:AddLine(L["LOOT"], 1, 0.82, 0)
    for i = 1, #loot do tt:AddLine(loot[i], 1, 1, 1) end
    return true
end

local function Rows()
    if not H.ready or not HandyNotesOn() then return {} end
    Resume()
    if not H.walked then StartWalk() end
    local db = DB()
    local here = db.nearMe and C_Map.GetBestMapForUnit("player") or nil
    local out, seen = {}, {}
    wipe(H.lootPending)
    for plugin, entries in pairs(H.index) do
        for i = 1, #entries do
            if i % 64 == 0 then Checkpoint() end
            local e = entries[i]
            local keep = not (db.hideDone and e.done)
            if keep and here then keep = e.mapID == here end
            if keep then
                local key = SpotKey(e)
                if not seen[key] then
                    seen[key] = true
                    out[#out + 1] = { name = e.name, icon = e.icon, mapID = e.mapID, coord = e.coord, plugin = plugin,
                                      keywords = Keywords(e), kind = e.kind, pinQuest = PinQuest(e.node),
                                      pinDone = e.done or nil,
                                      searchCommandDesc = sformat(L["PIN_FMT"], ZoneName(e.mapID)) }
                end
            end
        end
    end
    SortSliced(out, ByName)
    return out
end

-- The pin's own icon marks the route's end on the map (a whole file only).
local function Dest(e)
    return { name = e.name, mapID = e.mapID, x = e.x, y = e.y, step = L["STEP_PIN"],
             icon = IsTexture(e.icon) and e.icon or nil }
end

local function Say(text)
    print("|cff66ccff" .. L["EXT_NAME"] .. ":|r " .. text)
end

-- The game's waypoint where the GPS is not installed. Set under an open
-- world map it is rebuilt in our name, so it waits for the map to close.
local function SetWaypoint(dest)
    local map = WorldMapFrame
    if map and map:IsShown() then
        if not H.waitHooked then
            H.waitHooked = true
            map:HookScript("OnHide", function()
                local wait = H.waypointWait
                H.waypointWait = nil
                if wait then SetWaypoint(wait) end
            end)
        end
        H.waypointWait = dest
        return
    end
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(dest.mapID, dest.x, dest.y))
    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
end

local function Navigate(dest)
    if API.HasAction("gps", "navigate") then
        API.CallAction("gps", "navigate", dest, { popout = true })
    elseif not WAYPOINTS then
        Say(L["NEEDS_GPS"])
    elseif C_Map.CanSetUserWaypointOnMap(dest.mapID) then
        SetWaypoint(dest)
    else
        Say(sformat(L["NO_PLACE"], dest.name))
    end
end

-- The game's own map pin link, as a pin's "Link to chat" sends it.
local function InsertChatLink(e)
    local link = sformat("|cffffff00|Hworldmap:%d:%d:%d|h[%s]|h|r", e.mapID, floor(e.x * 10000 + 0.5),
        floor(e.y * 10000 + 0.5), MAP_PIN_HYPERLINK or e.name)
    local active = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
    if active and active:IsShown() then
        active:Insert(link)
    elseif not (ChatEdit_InsertLink and ChatEdit_InsertLink(link)) and ChatFrame_OpenChat then
        ChatFrame_OpenChat(link)
    end
end

local function Select(row)
    local e = EntryOf(row)
    if not e then return end
    if WAYPOINTS and IsShiftKeyDown() then return InsertChatLink(e) end
    Navigate(Dest(e))
end

local function Place(row)
    local e = EntryOf(row)
    return e and Dest(e) or nil
end

-- The plugin's own tooltip for the pin when its node renders one, else
-- the name and its note; the place and the plugin under either.
local function Tooltip(row, tt)
    local e = EntryOf(row)
    if not e then return false end
    local render = Field(e.node, "Render")
    if not (type(render) == "function" and pcall(render, e.node, tt, false)) then
        tt:SetText(e.name)
        local note = Field(e.node, "note") or Field(e.node, "desc")
        local text = type(note) == "string" and Render(note)
        if text then tt:AddLine(text, 1, 1, 1, true) end
        AddLoot(tt, e.node)
    end
    tt:AddLine(sformat("%s  %.1f, %.1f", ZoneName(e.mapID), e.x * 100, e.y * 100), 0.8, 0.8, 0.8)
    tt:AddLine(sformat(L["PLUGIN_FMT"], L["EXT_NAME"], PluginTitle(e.plugin)), 0.6, 0.6, 0.6)
    return true
end

-- ==== EasyFind's rows ======================================================

-- The pin behind one of EasyFind's map rows: by the creature's id, else
-- by name in the row's zone.
local function DecorEntry(row)
    if not H.walked then
        if H.ready then StartWalk() end
        return nil
    end
    local mapID = row.mapID
    if not mapID or not (row.npcID or row.mapSearchResult) or type(row.name) ~= "string" then return nil end
    local npcID, name = row.npcID, nil
    for _, decor in pairs(H.decor) do
        local list = npcID and decor.byNpc[npcID]
        if list then return list[1] end
        name = name or row.name:lower()
        list = decor.byName[name]
        for i = 1, list and #list or 0 do
            if SameZone(list[i].mapID, mapID) then return list[i] end
        end
    end
    return nil
end

-- Text the row already shows or is found by (its name, subtext, an NPC's
-- title among its keywords) is nothing HandyNotes adds.
local function RowKnows(row, text)
    local low = text:lower()
    if low == row.name:lower() then return true end
    local sub = row.searchCommandDesc or row.zoneName
    if type(sub) == "string" and sub:lower():find(low, 1, true) then return true end
    local kws = row.keywordsLower or row.keywords
    for i = 1, type(kws) == "table" and #kws or 0 do
        if type(kws[i]) == "string" and kws[i]:lower() == low then return true end
    end
    return false
end

-- Only what the pin knows and EasyFind's row does not: its notes and its
-- loot, under the plugin's name. Nothing new, nothing added.
local function DecorTooltip(row, _, tt)
    local e = DecorEntry(row)
    if not e then return end
    local notes = {}
    for i = 1, #NOTE_FIELDS do
        local value = Field(e.node, NOTE_FIELDS[i])
        local text = type(value) == "string" and Render(value)
        if text and not RowKnows(row, text) then notes[#notes + 1] = text end
    end
    local loot = LootNames(e.node)
    if #notes == 0 and not (loot and #loot > 0) then return end
    tt:AddLine(sformat(L["PLUGIN_FMT"], L["EXT_NAME"], PluginTitle(e.plugin)), 0.4, 0.8, 1)
    for i = 1, #notes do tt:AddLine(notes[i], 1, 1, 1, true) end
    AddLoot(tt, e.node)
end

-- With nothing typed, the scope lists the pins on the player's map.
-- EasyFind before MINOR 19 says nothing of the bar's focus: @hn's list asks.
local FOCUS_EVENT = (API.MINOR or 0) >= 19 and API.On ~= nil

local function Browse(row)
    if not FOCUS_EVENT then Freshen() end
    -- One map lookup per listing: GetTime holds still within a frame.
    local now = GetTime()
    if now ~= H.hereAt then
        H.hereAt = now
        local here = C_Map.GetBestMapForUnit("player")
        if here ~= H.hereID then
            H.hereID = here
            local info = here and C_Map.GetMapInfo(here)
            H.hereParent = info and info.parentMapID or nil
        end
    end
    return row.mapID == H.hereID or row.mapID == H.hereParent
end

-- ==== registration =========================================================

local function WatchZone()
    if DB().nearMe then events:RegisterEvent("ZONE_CHANGED_NEW_AREA") else events:UnregisterEvent("ZONE_CHANGED_NEW_AREA") end
end

local function Option(key, label, tip)
    return {
        label = label, tooltip = tip,
        get = function() return DB()[key] == true end,
        set = function(on)
            DB()[key] = on or nil
            WatchZone()
            Refresh()
        end,
    }
end

local OPTIONS = {
    Option("hideDone", L["OPT_HIDE_DONE"], L["OPT_HIDE_DONE_TIP"]),
    Option("nearMe", L["OPT_NEAR_ME"], L["OPT_NEAR_ME_TIP"]),
}

API.RegisterExtension({
    id = KEY,
    name = L["EXT_NAME"],
    description = L["EXT_DESC"],
    icon = ICON,
    keywords = { "handynotes", "pin", "pins" },
    scope = KEY,
    settings = function(page, kit)
        local below = kit.Title(page, L["EXT_NAME"], L["SETTINGS_HINT"])
        for i = 1, #OPTIONS do
            local box = kit.Checkbox(page, OPTIONS[i].label, OPTIONS[i].get, OPTIONS[i].set, OPTIONS[i].tooltip)
            -- The first 8 left of the title: its label under the title's first letter.
            box:SetPoint("TOPLEFT", below, "BOTTOMLEFT", i == 1 and -8 or 0, i == 1 and -8 or -4)
            below = box
        end
    end,
    resetSettings = function()
        wipe(DB())
        WatchZone()
        Refresh()
    end,
})

API.RegisterSearchProvider({
    key = KEY,
    label = L["PROVIDER_LABEL"],
    extension = KEY,
    words = { "pin", "pins", "handynotes" },
    -- Found by name when a search has few other matches; @hn only narrows to them.
    -- Load on a search that asks for us (its words, filter or low results),
    -- not when the bar is focused: walking every HandyNotes plugin on focus
    -- drops the frame rate for several seconds.
    lazy = true,
    lowResults = true,
    aliases = { "pins", "handynotes", "hn" },
    options = OPTIONS,
    rows = Rows,
    select = Select,
    tooltip = Tooltip,
    hint = { click = L["HINT_GPS"], shift = WAYPOINTS and L["HINT_LINK"] or nil },
    place = Place,
    browse = Browse,
})

-- ==== a list of pins saved as a checklist ====================================

local TIP_NAMES = 10   -- names the button's hover shows

local function PinLeft(row)
    return row.plugin ~= nil and row.coord ~= nil and not row.pinDone
end

local function LeftCount(rows)
    local n = 0
    for i = 1, #rows do
        if PinLeft(rows[i]) then n = n + 1 end
    end
    return n
end

-- The pins left as lines for Notes, and their one map if they share it.
local function ChecklistEntries(rows)
    local out, mapID = {}, nil
    for i = 1, #rows do
        local row = rows[i]
        if PinLeft(row) then
            local line = row.pinQuest and { link = "quest", quest = row.pinQuest, text = row.name } or { text = row.name }
            out[#out + 1] = { ref = tostring(row.plugin) .. ":" .. tostring(row.mapID) .. ":" .. tostring(row.coord), line = line }
            if #out == 1 then mapID = row.mapID elseif mapID ~= row.mapID then mapID = false end
        end
    end
    return out, mapID or nil
end

-- Lacked, but EasyFind recommends it: its button opens that page (MINOR 27).
local function Offered(addon) return API.ExtensionOffered and API.ExtensionOffered(addon) end

local function NotesOn()
    local State = C_AddOns and C_AddOns.GetAddOnEnableState
    if not State then return false end
    local ok, state = pcall(State, "EasyFind_Notes", UnitGUID("player"))
    return ok and (tonumber(state) or 0) > 0
end

-- One note a map, one for a list across maps.
local function SaveChecklist(rows)
    local entries, mapID = ChecklistEntries(rows)
    if #entries == 0 then return end
    local noteID = API.LinkedChecklist(KEY, mapID and ("map:" .. mapID) or "list",
        mapID and sformat(L["NOTE_ZONE_FMT"], ZoneName(mapID)) or L["NOTE_TITLE"], true)
    if not noteID then return print("|cff66ccff" .. L["EXT_NAME"] .. ":|r " .. L["NEED_NOTES"]) end
    -- A Notes that ticks only items takes the names, to tick by hand.
    if not (API.HasAction and API.HasAction("notes", "checklistKinds")) then
        for i = 1, #entries do entries[i].line = { text = entries[i].line.text } end
    end
    API.SyncChecklist(noteID, entries)
    API.OpenNote(noteID)
end

local function ChecklistLabel(rows, scoped)
    -- A plain search is no list to save.
    if not scoped then return nil end
    local n = LeftCount(rows)
    if n < 2 then return nil end
    return sformat(L["LIST_CHECKLIST_FMT"], n), n
end

local function ChecklistTip(rows, scoped)
    if not scoped or LeftCount(rows) < 2 then return nil end
    local taken = {}
    for i = 1, #rows do
        local row = rows[i]
        if PinLeft(row) then taken[#taken + 1] = #taken < TIP_NAMES and { name = row.name } or row end
    end
    return { text = (NotesOn() or Offered("EasyFind_Notes")) and L["LIST_CHECKLIST_TIP"] or L["NEED_NOTES"], rows = taken }
end
ns.Checklist = { Entries = ChecklistEntries, Label = ChecklistLabel, Tip = ChecklistTip, Save = SaveChecklist }

if (API.MINOR or 0) >= 22 and API.RegisterListAction and API.LinkChecklists then
    API.LinkChecklists(KEY, { category = { key = "HandyNotes", label = L["EXT_NAME"] } })
    API.RegisterListAction({ key = KEY, extension = KEY, kind = "checklist", label = ChecklistLabel, onClick = SaveChecklist, tooltip = ChecklistTip })
end

-- ==== a list of pins as one route ===========================================

local MAX_STOPS = 12   -- a trip's stops, the nearest pins

local function CanTour()
    return API.HasAction and API.HasAction("gps", "navigateTrip") or Offered("EasyFind_GPS")
end

local function PlayerWorld()
    local map = C_Map.GetBestMapForUnit("player")
    local pos = map and C_Map.GetPlayerMapPosition(map, "player")
    if not pos then return nil end
    local ci, at = C_Map.GetWorldPosFromMapPos(map, pos)
    if not at then return nil end
    local x, y = at:GetXY()
    return ci, x, y
end

-- The pins left on the player's continent, each next one the nearest to
-- the last.
local function TourStops(rows)
    local ci, x, y = PlayerWorld()
    if not ci then return {} end
    local left, out = {}, {}
    for i = 1, #rows do
        local e = PinLeft(rows[i]) and EntryOf(rows[i])
        if e and e.wx and e.ci == ci then left[#left + 1] = e end
    end
    while #left > 0 and #out < MAX_STOPS do
        local best, bestD = 1, math.huge
        for i = 1, #left do
            local d = (left[i].wx - x) ^ 2 + (left[i].wy - y) ^ 2
            if d < bestD then best, bestD = i, d end
        end
        local e = table.remove(left, best)
        x, y = e.wx, e.wy
        out[#out + 1] = Dest(e)
    end
    return out
end

local function TourLabel(rows, scoped)
    if not (scoped and CanTour()) then return nil end
    local n = #TourStops(rows)
    if n < 2 then return nil end
    return sformat(n == MAX_STOPS and L["LIST_ROUTE_NEAREST_FMT"] or L["LIST_ROUTE_FMT"], n), n
end

local function TourTip(rows)
    return { text = L["LIST_ROUTE_TIP"], rows = TourStops(rows) }
end

local function Tour(rows)
    local stops = TourStops(rows)
    if #stops > 0 then API.CallAction("gps", "navigateTrip", stops, { popout = true }) end
end

if (API.MINOR or 0) >= 22 and API.RegisterListAction then
    API.RegisterListAction({ key = KEY .. "Route", extension = KEY, kind = "route", label = TourLabel, onClick = Tour, tooltip = TourTip })
end

-- EasyFind's rows the decorator takes, by the creature's id and by name
-- on a map (place and service rows carry no id): asked before applies.
local function Candidates()
    local npcs, names = {}, {}
    for _, decor in pairs(H.decor) do
        for id in pairs(decor.byNpc) do npcs[id] = true end
        for name, list in pairs(decor.byName) do
            local maps = names[name] or {}
            names[name] = maps
            for i = 1, #list do maps[list[i].mapID] = true end
        end
    end
    return { npcID = npcs, name = names }
end

local function Merge(into, words)
    for i = 1, #words do
        local seen = false
        for j = 1, #into do seen = seen or into[j] == words[i] end
        if not seen then into[#into + 1] = words[i] end
    end
end

-- The pins' own words on the EasyFind rows they mark ("decor" finds the
-- decor vendors EasyFind lists): a creature by its id, a place by name@map.
local function Words()
    local npc, name = {}, {}
    for _, decor in pairs(H.decor) do
        for id, list in pairs(decor.byNpc) do
            local into = npc[id] or {}
            npc[id] = into
            for i = 1, #list do Merge(into, Keywords(list[i])) end
        end
        for _, list in pairs(decor.byName) do
            for i = 1, #list do
                local e = list[i]
                if not e.rowNpc then
                    local key = e.name:lower() .. "@" .. e.mapID
                    local into = name[key] or {}
                    name[key] = into
                    Merge(into, Keywords(e))
                end
            end
        end
    end
    return { npc = npc, name = name }
end

-- Its id is the provider's key, so @hn lists both.
API.RegisterRowDecorator({
    id = KEY,
    label = L["EXT_NAME"],
    applies = function(row) return DecorEntry(row) ~= nil end,
    tooltip = DecorTooltip,
    browse = Browse,
    candidates = Candidates,
    words = Words,
})

events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        events:UnregisterEvent("PLAYER_LOGIN")
        if not Bind() then
            Say(L["NOT_READY"])
            return
        end
        H.ready = true
        -- A plugin's pins changed, or HandyNotes redrew everything.
        hooksecurefunc(H.hn, "UpdatePluginMap", function(_, _, plugin) MarkDirty(plugin) end)
        hooksecurefunc(H.hn, "UpdateWorldMap", function() MarkDirty() end)
        if FOCUS_EVENT then API.On("easyfind", "searchFocused", Freshen) end
        WatchZone()
    elseif event == RESTRICTION then
        Resume()
    else
        Refresh()
    end
end)
events:RegisterEvent("PLAYER_LOGIN")
