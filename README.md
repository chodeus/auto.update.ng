# Auto Update NG

An Unraid plugin that updates Docker containers and plugins on a schedule.

Inspired by Squid's CA Auto Update Applications. Written from scratch: it shares no code with it.

**Status:** in development. There is no release yet.

- Needs Unraid 7.0 or later.
- Licence: MIT, see [LICENSE.md](LICENSE.md).

## Hooks

A hook is a script of yours that a Docker update run starts at a fixed point. Put it on the flash drive, in
`/boot/config/plugins/auto.update.ng/hooks/`:

| File | When it runs |
|---|---|
| `before-all` | once, before the first container is updated |
| `after-all` | once, after the last one |
| `before/<container name>` | just before that container is updated |
| `after/<container name>` | just after, when its `before` hook passed, whether or not the update worked |

- Each runs with `bash` and gets the container's name as its first argument (nothing for the two `-all` hooks).
- The run waits for each hook, with no time limit.
- A `before` hook that ends with a status other than 0 stops that update: the container is left as it is and
  reported as "not updated". A failed `before-all` does the same for every container; `after-all` still runs.
- A failed `after` or `after-all` hook is reported as "needs attention".
- A container's result is read after its `after` hook, so a `before` hook may stop it and the `after` hook start
  it again.
- `before-all` and `after-all` run only when, after the pulls, at least one container does not run the newest image
  of its tag.
