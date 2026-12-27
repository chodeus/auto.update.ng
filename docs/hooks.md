# Hooks

A hook is a script of yours that a Docker update run starts at a fixed point. Use one to stop a container
that depends on another, to back up a database first, or to send your own message. **Update now** and **Update all**
on the Docker tab start such a run too.

## Where to put a hook

Put the script on the flash drive, in `/boot/config/plugins/auto.update.ng/hooks/`:

| File | When it runs |
|---|---|
| `before-all` | once, before the first container is updated |
| `after-all` | once, after the last one |
| `before/<container name>` | just before that container is updated |
| `after/<container name>` | just after, when its `before` hook passed, whether or not the update worked |

The name after `before/` or `after/` is the container's name as the Docker page shows it.

Removing Auto Update NG on the Plugins page deletes `/boot/config/plugins/auto.update.ng/`, your hooks and settings
with it: keep a copy of the hooks if you may install it again.

## Example

Stop Nextcloud while its database container `mariadb` is updated, and start it again after:

`/boot/config/plugins/auto.update.ng/hooks/before/mariadb`

```bash
docker stop nextcloud
```

`/boot/config/plugins/auto.update.ng/hooks/after/mariadb`

```bash
docker start nextcloud
```

## How a hook runs

- Each hook runs with `bash` and gets the container's name as its first argument (`$1`). The two `-all` hooks get
  no argument.
- The run waits for each hook, with no time limit.
- `before-all` and `after-all` run only when, after the pulls, at least one container has an update to install: one that
  still waits under its [policy](policies.md) does not count.

## When a hook fails

A hook fails when it ends with a status other than 0.

- A failed `before` hook stops that update: the container is left as it is and reported as "not updated".
- A failed `before-all` does the same for every container. `after-all` still runs.
- A failed `after` or `after-all` hook is reported as "needs attention".
- The system log (Tools > System Log, tag `auto.update.ng`) shows the hook's status and the last line it printed.

## Hooks and the update result

- A container's result is read after its `after` hook. So a `before` hook may stop the container and the `after`
  hook start it again.
- Containers on another container's network are rebuilt before that container's `after` hook, so the hook may start
  one of them. When the container does not run by then (its `before` hook stopped it), they are rebuilt after the
  `after` hook.
