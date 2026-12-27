# Update policies

**Update** on the Docker tab (Settings > User Utilities > Auto Update NG) has three choices:

| Update | What a scheduled run updates |
|---|---|
| **All** | every container it can, at once |
| **Selected** | the containers switched on, at once |
| **Policies** | each container by its policy |

A policy says what happens when a container has a new version, and after how many days. You set it once, and each
container uses one. Change the policy, and every container that uses it follows.

The first time you choose Policies, it starts as what you had: under All every container updates automatically, under
Selected the selected ones do and the rest are Off. Going back to All or Selected keeps your policies for later.

| New version | What a scheduled run does |
|---|---|
| **Update automatically** | installs it once it has waited |
| **Only notify** | tells you once about the newest version that has waited, and installs nothing |
| **Never update** | leaves the container alone |

For example:

| Policy | New version | Wait | For |
|---|---|---|---|
| Standard (the default) | Update automatically | 3 days | most containers: a release that is withdrawn before its wait ends is not installed |
| Internet-facing | Update automatically | 0 days | what others can reach: a security fix goes in at the next run |
| Careful | Only notify | 7 days | a database: you read the release notes first |
| Off | Never update | | a container you keep as it is |

- **Default policy** is for every container with no choice of its own, and for each one added later.
- A container's choice goes by its name. It stays when the container is made again, and when you rename the policy.
- Deleting a policy that is in use, or the default, asks which one takes its place.
- A container whose policy is not in the settings any more, after a change by hand for example, is not updated, and its
  card says so.

## How the wait counts

Each version waits on its own. A tag such as `latest` names no date, so a run notes when Unraid's update check first
found each version, by its digest. With 3 days and a new version every day, the container still updates every day: to
the newest version that is three days old. A version that the publisher takes back in the meantime is not installed.

- The last day of a wait counts two hours early, so a daily run that starts a little sooner than the day before does
  not miss it.
- The times are kept in `/boot/config/plugins/auto.update.ng/docker-seen.json`. Making a container again, a restart or a
  failed check does not start a wait again.
- With a schedule rarer than every day, a daily check notes new versions and changes nothing. On a weekly or
  monthly schedule it runs twelve hours from the time you set. A custom cron line does not move it.
- When the registry no longer has the version that is due, the newest one before it that has waited is installed.
- When the version that is due is still the newest, Unraid's own update installs it, and pulls the tag again for that. One
  that comes out between the check and that pull is installed with it, and the log says so.

## What does not wait

- **Update now** and **Update all** here take the newest version at once. The wait holds only the scheduled runs of this
  plugin: an update from Unraid's Docker page is not held.
- A wait cannot hold a container that is set to `--pull=always`. Its card says so when its policy updates it after a
  wait.

A container that is stopped, uses Tailscale, has extra networks or pulls with `--pull=always` can take only the newest
version of its tag, once that one has waited. When newer ones keep coming, the run tells you.

Containers on another container's network are made again with it, on the version they have. Their own updates follow
their own policy.
