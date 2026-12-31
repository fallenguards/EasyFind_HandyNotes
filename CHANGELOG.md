# Changelog

## [1.3.0] - 2026-12-31

- A "Route through these pins" button on a list of pins opened with @hn, when two or more of them on your continent are not done yet. A click starts one route past them, up to 12 pins, the nearest first. It needs EasyFind 5.17.0 or later and EasyFind: GPS Navigation Extension.

## [1.2.0] - 2026-12-29

- A "Save as checklist" button above a list of pins opened with @hn, when two or more of them are not done yet. A click saves them as a checklist in EasyFind: Notes Extension. A pin tied to a quest ticks itself once the game counts it done, and the others are names to tick by hand. Pins of one map go to that map's checklist, any other list to one called Map pins to visit.
- The button needs EasyFind 5.17.0 or later and EasyFind: Notes Extension.

## [1.1.1] - 2026-12-16

- Nothing runs right after you log in anymore. The pins are read the first time you click into the search bar.
- Pins still waiting on their loot names are no longer read again each time the search updates, which caused a stutter while item names loaded.

## [1.1.0] - 2026-12-16

- With EasyFind 5.14.0, pins are found by what they are. Type rare for rare creatures, a plugin's group name such as Profession Knowledge, or skyriding glyph for the glyphs.
- A pin whose title runs over several lines is named by its first line, and its other lines find it too.
- With many HandyNotes plugins, searching no longer stutters. The pins are read again only when you click into the search bar, and a read that finds the same pins changes nothing.

## [1.0.5] - 2026-12-09

- Large HandyNotes plugin sets no longer make the game stutter. The pins are read again only when you search, at most every 30 seconds, instead of on every redraw of the map, and their names are asked for a few at a time.
- Settings rows line up with the title.

## [1.0.4] - 2026-11-23

- Marked up to date for WoW 12.1.7, so the game no longer lists it as out of date there.

## [1.0.3] - 2026-11-16

- Fixed an error ("attempt to index local 'handler'") when a HandyNotes plugin was turned off or removed itself while its pins were being read.
- Fixed a possible error when the game hides a creature's name.
- With many HandyNotes plugins, finishing reading their pins no longer holds up the game for a moment, and pins sharing a name always list in the same order.

## [1.0.2] - 2026-11-05

- Pins are no longer read during a boss fight, a Mythic+ key or a PvP match, where some HandyNotes plugins raise errors; they are read once it ends.
- An error inside a HandyNotes plugin no longer shows up as an error from this extension.

## [1.0.1] - 2026-11-05

- With many HandyNotes plugins installed, reading their pins no longer stops with a "script ran too long" error; the pins are read a little at a time instead.

## [1.0.0] - 2026-11-03

- Find what your HandyNotes plugins mark on the map from EasyFind's search bar: treasures, rares, vendors and more, by name and with no `@` needed.
- Search by what a pin is, what it drops or where it is: "decor durotar", "ek decor", or an item's name to find the rare that drops it.
- A pin EasyFind already lists shows once, as EasyFind's own result, with the plugin's note and loot in its tooltip.
- Click a pin for directions with the [EasyFind: GPS Navigation Extension](https://www.curseforge.com/wow/addons/easyfind-gps-navigation-extension); without it, retail puts the game's map waypoint on the pin. Shift-click links the spot in chat on retail.
- `@hn` lists the pins on your map; the filter menu can hide done pins or keep only your map's.
- Retail and WoW Forever.
