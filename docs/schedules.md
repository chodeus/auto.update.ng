# Schedules

The settings page (Settings > User Utilities > Auto Update NG) has a tab for plugins and a tab for Docker, each with
its own schedule: every day, every week, every month, or a custom cron line. A fresh install has both off.

- **Every month** takes day 1 to 28, the days every month has. For day 29, 30 or 31, use a custom cron line.
- **Custom (cron)** takes one line of five fields with one space between them: minute, hour, day of month, month,
  day of week (0 is Sunday). A field holds numbers with `*`, `,`, `-` and `/`: no names (`mon`, `jan`) and no
  `@daily`. A step (`/`) goes on `*` or on a range.

| Cron line | Runs |
|---|---|
| `0 3 * * 1,4` | Monday and Thursday at 03:00 |
| `0 */6 * * *` | every six hours, on the hour |
| `30 2 31 * *` | at 02:30 on day 31, in the months that have one |

With a weekly, monthly or custom Docker schedule, and a policy in use that waits, a second line in the plugin's cron file
starts a daily check that only notes which versions are out ([Update policies](policies.md)).
