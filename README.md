# Auto Update NG

An Unraid plugin that updates Docker containers and plugins on a schedule.

> [!IMPORTANT]
> **Moving from Squid's CA Auto Update Applications?** Keep it installed and
> [install Auto Update NG](#installation). Open Auto Update NG (Settings, User Utilities, Auto Update NG) and choose **Import settings** to copy your
> settings over. Then uninstall CA Auto Update Applications on Unraid's Plugins page. Until you do, Auto
> Update NG updates nothing. See [Moving over](docs/import.md).

Inspired by Squid's CA Auto Update Applications. Written from scratch.

**Status:** stable. Needs Unraid 7.0 or later.

## What it does differently

- **It decides by the image, not the flag.** After the pull it compares Docker's image IDs. A stuck "update
  available" flag does not restart a container that is up to date. When every container on the tag runs the pulled
  image, the run sets the flag right, so the Docker page reads up to date. A second container on the same tag is
  updated too.
- **Each container is down only for its own update.** Every image is pulled before any container stops. After its
  update, each container is checked by what Docker shows.
- **Shared networks are kept.** Containers on another container's network (a VPN container, for example) are rebuilt
  on it after its update.
- **Plugins wait from their release date.** A new version waits the days you set, counted from the date in its version
  number (most plugins number a release by its date), or from the run that first saw it when that is earlier or the
  number is no date. A plugin that releases more often than the wait still updates: the run installs the newest
  version that has waited.
- **All, Selected or Policies.** All updates every container it can, Selected the ones you switch on, both at the next
  run. Policies says for each container whether a new version is installed, only notified or left alone, and how many
  days it waits first. Containers share policies: change one, and each container that uses it follows. Each version
  waits on its own, so a running container with daily releases still updates.
  [Update policies](docs/policies.md) also names the containers that can take only the newest version, and those that
  no wait can hold.
- **It leaves alone what it should.** It never updates a container that Unraid did not make (Compose, for
  example). It updates itself last.
- **Update now.** Each card shows what Unraid's own Docker and Plugins pages show. **Update now** on a card with an
  update ready updates that one container or plugin. **Update all**, above the cards, does it for every card you
  see that is switched on (under Policies: that has a policy other than **Never update**) and has that button. Both
  start at once, and neither waits the days you set. Containers go through a run like a scheduled one, so your scripts
  run and shared networks are kept. Plugins use Unraid's own update.
- **Two views.** Detail shows the details on each card, with the start of a plugin's description. Compact shows a small
  card, and all its details when you point at its picture.

## Screenshots

![The Docker tab in Detail: containers on a VPN container's network, and two with an update ready](docs/images/docker.png)

![The Plugins tab in Compact, with one plugin's details open: every day at 23:30, after a 3 day wait](docs/images/plugins.png)

## Also

A schedule each for Docker and plugins ([Schedules](docs/schedules.md)), all or only the ones you switch on, your own
scripts before and after container updates ([Hooks](docs/hooks.md)), one notification per run and a Log tab.
To see each container or plugin in a Pushover, Telegram, ntfy or other agent's notification (Discord shows them),
tick **Content** in that agent's Notification Message under Settings, Notifications.

## Installation

Paste this URL into **Plugins → Install Plugin**:

```
https://raw.githubusercontent.com/chodeus/auto.update.ng/main/auto.update.ng.plg
```

For the beta channel:

```
https://raw.githubusercontent.com/chodeus/auto.update.ng/beta/auto.update.ng.plg
```

## Licence

MIT, see [LICENSE.md](LICENSE.md).
