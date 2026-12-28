# Changelog

## 2026.12.28

- Fixed: "update ready" is the same colour in Compact and Detail view

## 2026.12.28.1 (beta)

- Fixed: "update ready" is the same colour in Compact and Detail view

## 2026.12.27

- Fixed: In Compact view, popups are no longer cut off at the bottom of the page
- Fixed: Popups open in front of Unraid's header and menu bar
- Fixed: Popups no longer open when the pointer only passes over a card or tile
- Fixed: The first popup to open above its card slides in the right way

## 2026.12.27.1 (beta)

- Fixed: In Compact view, popups are no longer cut off at the bottom of the page
- Fixed: Popups open in front of Unraid's header and menu bar
- Fixed: Popups no longer open when the pointer only passes over a card or tile
- Fixed: The first popup to open above its card slides in the right way

## 2026.12.25

- New: Compose Manager's containers are grouped by stack, at the end of the Docker tab (luuvasara)
- New: The filter on the Docker tab finds stack names too (luuvasara)
- Improved: Containers and plugins that can't be updated come after the ones that can
- Improved: The plugin's Support link opens its forum topic
- Fixed: In Detail view, a long name no longer overlaps the line below it

## 2026.12.25.1 (beta)

- New: Compose Manager's containers are grouped by stack, at the end of the Docker tab (luuvasara)
- New: The filter on the Docker tab finds stack names too (luuvasara)
- Improved: Containers and plugins that can't be updated come after the ones that can
- Improved: The plugin's Support link opens its forum topic
- Fixed: In Detail view, a long name no longer overlaps the line below it

## 2026.12.23

- New: Each container and plugin has its own card (hernandito)
- New: Compact view keeps the cards small, and Detail view shows everything on them (hernandito)
- New: Update all updates every switched-on card you see that has an update ready
- New: The plugin has its own icon (hernandito)
- Improved: Colours follow your Unraid theme, custom themes too (hernandito)
- Improved: Update now starts on one click, with no question first
- Improved: Update now on a container also runs your own scripts
- Fixed: Update now no longer cuts off containers that use the updated container's network
- Fixed: A paused container stays paused when you press Update now
- Fixed: "update ready" no longer stays on Unraid's Docker page when a container is already on the newest image
- Fixed: Plugins with an unusual README show their real name (hernandito)
- Fixed: Help labels keep their look under custom CSS that restyles buttons (hernandito)
- Fixed: A plugin no longer shows an older version as waiting once a newer one is installed

## 2026.12.23.2 (beta)

- fix: a plugin's card no longer says a version waits once that version or a newer one is installed (#56)

## 2026.12.23.1 (beta)

- fix: a description fills the height its row leaves free, and Apply and Done are the size of Unraid's buttons (#53)
- feat: Update all, one button for every card that is switched on and has an update ready (#55)

## 2026.12.22.2 (beta)

- fix: read a plugin's title from its README's first line with text (#46)
- fix: help labels are spans with the role of a button, so a theme cannot draw them as buttons (#47)
- fix: read a plugin's title from its README as Unraid's Markdown() renders it (#51)
- feat: cards with popups, a Compact or Detail view, and colours that follow the theme (#48)

## 2026.12.22.1 (beta)

- fix: the Docker page reads up to date when the run finds containers already on the newest image (#43)

## 2026.12.17

- Opening the settings page no longer copies CA Auto Update Applications' settings: choose Import settings to copy them
- After a reboot the saved schedules run, without saving the settings again
- The Plugins tab no longer says the Unraid OS is never updated

## 2026.12.17.1 (beta)

- Opening the settings page no longer copies CA Auto Update Applications' settings: choose Import settings to copy them
- After a reboot the saved schedules run, without saving the settings again
- The Plugins tab no longer says the Unraid OS is never updated

## 2026.12.15

- First stable release, for Unraid 7.0 and later
- Written from scratch, inspired by Squid's CA Auto Update Applications
- Updates Docker containers and plugins, each on its own schedule
- Pulls every image first, then updates one container at a time
- Decides by Docker's image IDs, so a stuck update flag restarts nothing
- Containers on a VPN container's network are rebuilt on it after its update
- Containers pinned to an image digest are left alone, and their row says why
- A new plugin version waits the days you set, counted from its release date
- Fast releasers still update; an older version that waited installs if Unraid refuses the newest
- Set to all plugins, language packs update too; the Unraid OS is never updated
- All or Selected: update everything, or only what you switch on
- Rows show Unraid's icon, status and the last result; a waiting version says when it is due
- "apply update" under "update ready" runs Unraid's own update for that row
- Your own scripts can run before and after container updates
- One notification per run: the counts, then each item, problems first
- The Log tab shows each run's lines, live while it runs
- Paused while CA Auto Update Applications is installed; copies its settings once
- The installer shows a banner, says installed or updated, and warns while CA Auto Update Applications is installed

## 2026.12.15.3 (beta)

- New icon: Unraid's own update glyph (cloud-download), on the Plugins page and in Settings
- The installer shows a banner, says installed or updated, and warns while CA Auto Update Applications is installed

## 2026.12.15.2 (beta)

- Unraid's Plugins page no longer says this plugin is in development

## 2026.12.15.1 (beta)

- A new plugin version's wait counts from the date in its version number
- Notifications list the counts, then each container or plugin, problems first
- Docker rows show Unraid's icon, state, image, update status and last result
- Plugin rows show the name, icon, version and status of Unraid's Plugins page
- A plugin version that waits says when it is due
- "apply update" under "update ready" runs Unraid's own update for that row

## 2026.12.12.1 (beta) - First release

- First beta: tested against Unraid 7.0 to 7.4, not yet on real servers
- Inspired by Squid's CA Auto Update Applications, written from scratch
- Updates Docker containers and plugins, each on its own schedule
- Pulls every image first, so each container is down only for its own update
- Decides by Docker's image IDs, so a stuck update flag restarts nothing
- Containers on a VPN container's network are rebuilt on it after its update
- Containers pinned to an image digest are left alone, and their row says why
- Each new plugin version waits the days you set; fast releasers still update
- An older plugin version that waited installs when Unraid refuses the newest
- Set to all plugins, language packs update too; the Unraid OS is never updated
- All or Selected: update everything, or only what you switch on
- Your own scripts can run before and after container updates
- One notification per run; the Log tab shows each run's lines
- Paused while CA Auto Update Applications is installed; copies its settings once
