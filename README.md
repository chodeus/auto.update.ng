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

## Containers on another container's network

A container whose Network is another container (`container:<name>`, a VPN container for example) loses that network
when the other container is updated: the update makes a new container, and Docker ties the network to the old one.

- When both have an update, the owner of the network is updated first, also when a container with no update is between
  them (a container on the network of a container on the VPN's network).
- After the owner's update, each container on its network is rebuilt from its template with Unraid's own rebuild
  script, and ends as it was: running or stopped. The log says "rebuilt: uses the network of ...".
- The rebuild comes before the owner's `after` [hook](#hooks), so that hook may start a container on the network.
  When the owner does not run by then (its `before` hook stopped it), the rebuild comes after the `after` hook,
  which may start the owner but not a container on its network. A container on the network that has an update of
  its own in the same run is not rebuilt: it is updated in its own turn, after the owner's `after` hook.
- A rebuild never changes a container's image. A container that cannot be rebuilt as it is gets a "needs attention"
  line that says what to do: it is paused, Unraid has no template for it (Compose or another tool made it), the
  owner does not run, its template names another network or another image than the ones it has, or its Extra
  Parameters hold `--pull=always`. What the owner's `after` hook does counts: when it resumes such a container, or
  starts or makes the owner again, the rebuild goes ahead after the hook.
- A network option in Extra Parameters is followed only when it is one plain `--net=container:<name>` or
  `--network=container:<name>`, no option before it takes it as its value, and Extra Parameters hold no unquoted
  shell sign (`$ ; & | < > ( )` or a backtick). Anything else stops the rebuild: Unraid versions read it
  differently, and a rebuild could move the container off the owner's network.
- A container that its rebuild puts on another network than the owner's is stopped again (Unraid's rebuild starts a
  container on its autostart list), and the report says so, or that Docker refused the stop.
- When the owner is gone after its update and its `after` hook (Docker could not make it again, for example), a
  container on its network is not updated: Unraid's update would remove it and could not make it again either.
- On an Unraid version that rebuilds these containers itself after an update, the plugin leaves them to Unraid.
