local _, ns = ...

-- Every string the player sees. Other locales override keys in files of
-- their own; a missing key falls back to this one.
local L = setmetatable({}, { __index = function(_, k) return k end })
ns.L = L

L["EXT_NAME"] = "HandyNotes"
L["EXT_DESC"] = "HandyNotes' map pins, found by name."
L["PROVIDER_LABEL"] = "Map pins"
L["SETTINGS_HINT"] = "Which pins the search shows. Type a pin's name in EasyFind to find it."

L["OPT_HIDE_DONE"] = "Hide done"
L["OPT_HIDE_DONE_TIP"] = "Leave out pins their plugin marks complete or collected."
L["OPT_NEAR_ME"] = "Near me"
L["OPT_NEAR_ME_TIP"] = "Only pins on the map you are on."

L["HINT_GPS"] = "GPS to the pin"
L["LIST_CHECKLIST_FMT"] = "Save as checklist (%d pins)"
L["LIST_CHECKLIST_TIP"] = "Saves these pins as a checklist in Notes. A pin tied to a quest is ticked off when the game counts it done."
L["LIST_ROUTE_FMT"] = "Route through these pins (%d)"
L["LIST_ROUTE_NEAREST_FMT"] = "Route through the nearest pins (%d)"
L["LIST_ROUTE_TIP"] = "One route past these pins, the nearest first."
L["NOTE_ZONE_FMT"] = "%s pins"
L["NOTE_TITLE"] = "Map pins to visit"
L["NEED_NOTES"] = "A checklist needs the EasyFind: Notes Extension."
L["HINT_LINK"] = "Link in chat"
L["STEP_PIN"] = "Travel to the pin"
L["PIN_FMT"] = "Pin: %s"
L["PLUGIN_FMT"] = "%s: %s"
L["LOOT"] = "Loot"

L["NO_PLACE"] = "No known place for %s."
L["NEEDS_NEWER"] = "This EasyFind is too old for HandyNotes' pins: update EasyFind to search them."
L["NEEDS_GPS"] = "Directions to a pin need EasyFind's GPS extension."
L["NOT_READY"] = "HandyNotes' plugin list is not available in this version, so pin search is off."
