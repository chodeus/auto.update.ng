# Moving from CA Auto Update Applications

Only one of the two may run updates. While `ca.update.applications` is installed, Auto Update NG is paused: its runs
update nothing, and its settings page says so.

1. Install Auto Update NG.
2. Open its settings page (Settings, User Utilities, Auto Update NG). Choose **Import settings** to copy what
   `ca.update.applications` saved on the flash drive. The page then says what it copied. Opening the page alone changes nothing.
3. Once the page says the settings were copied, remove `ca.update.applications` on Unraid's Plugins page. Auto Update
   NG never removes it and never changes its files.

Keep this order: removing the other plugin may delete what it saved. If the page says the copy could not be saved, leave
the other plugin installed and choose **Import settings** again later.

## What is copied

Both schedules, All or Selected with the chosen containers and plugins (not `ca.update.applications` itself), the
notification switches, the wait before a plugin update, and the scripts. **Import settings** is offered only
while Auto Update NG has no settings of its own, as after an install: applying a change on the page first ends the offer.
The page says that it copied, and names what it could not copy, until the settings are next saved.

- A monthly schedule on day 29, 30 or 31 becomes a custom cron line for the same day.
- The scripts in `scripts/stopping` and `scripts/starting` become the `before` and `after` [hooks](hooks.md);
  `stop_all` and `start_all` become `before-all` and `after-all`. A hook that is there already is kept. Here a `before`
  script that ends with a status other than 0 stops that update.
- Not copied: `dockerStopDelay` and `dockerIgnoreThirdParty`. Auto Update NG has no such settings: it stops a container
  with Unraid's own Docker stop timeout, and it never updates a container that Unraid's Docker manager did not make.
