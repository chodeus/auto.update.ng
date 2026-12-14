# Auto Update NG

An Unraid plugin that will update Docker containers and plugins on a schedule.

> [!IMPORTANT]
> **Moving from Squid's CA Auto Update Applications?** Keep it installed and install Auto Update NG. Open Auto Update
> NG once (Settings, User Utilities, Auto Update NG): your settings are copied over. Then uninstall CA Auto Update
> Applications on Unraid's Plugins page. Until you do, Auto Update NG updates nothing. See [Moving over](docs/import.md).

Inspired by Squid's CA Auto Update Applications. Written from scratch: it shares no code with it.

**Status:** beta.

## Features

- **Container updates**: one container at a time, each checked afterwards by what Docker shows.
- **Shared networks**: containers on another container's network (a VPN container, for example) are rebuilt on it
  after its update.
- **Plugin updates**: the plugins you choose, with Unraid's own plugin command; each new version waits the days you
  set, counted from the date in its version number (most plugins number a release by its date), or from the run that
  first saw it when that is earlier or the number is no date. Set to all plugins, it updates language packs too. This plugin goes last; the Unraid OS is never updated.
- **Settings page** (Settings, User Utilities, Auto Update NG): a tab for plugins and one for Docker, each with its own schedule
  (every day, week or month, or a custom cron line). **Apply** in either tab saves both.
- **All or Selected**: each tab updates everything it can, and what is added later, or only what you switch on in
  its list. Each row shows what Unraid's own Docker and Plugins pages show (its icon, name, image or version, and
  Unraid's update status) and the last run's result. **apply update** under an update that is ready runs Unraid's own
  update of that one container or plugin now.
- **Hooks**: your own scripts run before and after container updates. See [Hooks](docs/hooks.md).
- **Report**: one Unraid notification per run, a summary such as "Docker: 2 updated, 1 needs attention", with the counts
  as its description and each container or plugin as a line of its message, problems first. The Log tab has the full
  detail of each problem. Unraid's bell shows the counts and opens the settings page, whose Last run lists each one. Discord shows the
  message; for Pushover, Telegram, ntfy and the other agents, tick
  **Content** in that agent's Notification Message under Settings, Notifications.
- **Log tab**: for plugins and for Docker, a run's lines while it goes, else the last run's log (its last 1,000 lines).
- **Never both**: while CA Auto Update Applications (`ca.update.applications`) is installed, this plugin is paused:
  its runs update nothing, and its settings page says so. Remove that plugin on Unraid's Plugins page to switch over.
- **Import**: the first time you open the settings page, it copies what CA Auto Update Applications saved:
  schedules, choices, notifications, the plugin wait and its scripts. See [Moving over](docs/import.md).

## How it differs from CA Auto Update Applications

- It decides by Docker's image IDs after the pull, not only by Unraid's "update available" flag. A stuck flag does
  not restart a container that is up to date, and a second container on the same tag is updated too.
- It pulls every image before it stops any container, so each container is down only for its own update, not for
  the whole run.
- It rebuilds the containers on an updated container's network, so they keep that network.
- It has no "skip third-party" setting: it never updates a container that Unraid did not make (Compose, for example).
- It has no stop timeout of its own: Unraid's Docker Stop Timeout (Settings > Docker) applies.
- A plugin that releases more often than the wait still updates: each version waits its own days, and the run installs
  the newest one that has waited.

## Requirements

Unraid 7.0 or later.

## Licence

MIT, see [LICENSE.md](LICENSE.md).
