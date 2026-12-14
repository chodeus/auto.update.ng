# Changelog

## Unreleased

- fix: a plugin's wait counts from the date in its version number, not from the first run that saw it (#30)
- feat: notifications list each item on its own line; Docker rows show Unraid's icon, status and last result (#32)
- feat: plugin rows show the icon, name, version and update status Unraid's Plugins page shows (#33)
- feat: apply update under Unraid's update-ready flag, for a container or a plugin (#34)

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
