# AGENTS.md

Rules for an AI coding agent that works on Auto Update NG, and for the person who runs it. Code written by hand
follows the same rules. Where a change goes and how it is reviewed is in [CONTRIBUTING.md](CONTRIBUTING.md).

Auto Update NG is an Unraid plugin: PHP for Unraid's web interface, bash, and a `.plg` manifest. It runs as root on
other people's servers, on Unraid 7.0.0 up to the newest release.

## The pull request goes to `beta`

- Start your branch from this repository's `beta`, and open the pull request against `beta`.
- A fork that GitHub made with its default option has only `main`. There, take `beta` from this repository:
  `git fetch https://github.com/chodeus/auto.update.ng beta`, then `git switch -c <your-branch> FETCH_HEAD`.
- GitHub offers `main` as the base, because `main` is the default branch. Change the base to `beta`.
- `main` is the stable channel. A release moves `beta` into it.

## Before you write

- Read the code you are going to change, and the code that calls it.
- Do not write an Unraid function, file, script, page field or CSS class from memory. Find it in
  [unraid/webgui](https://github.com/unraid/webgui) at tag `7.0.0` and at the newest tag, and use only what both have.
- Read the rules for the files you change in [.coderabbit.yaml](.coderabbit.yaml), under `path_instructions`. The
  review of your pull request applies them.
- Make one change. Leave the code that the change does not need as it is: no reformatting, no renaming, no tidying.
- Keep a pull request under about 400 changed lines. Split a larger change into pull requests that each work alone.

## Comments

Add a comment only where a reader would otherwise make a mistake.

- A comment is one or two lines. A docstring is one line.
- It warns about a trap, or it points to related code. It does not say what the next line does, why you chose this
  way, or what the code was before.
- No banners, no section dividers, no `TODO`.
- A longer reason goes in the pull request text, not in the code.

```php
// Bad: it says what the code says
// Loop over the containers and check each one for an update

// Good: it warns about a trap
// Docker refuses a pull with "message" before the stream starts and with "error" inside it
```

A comment, help text, label or test name that does not match the code is a bug. Check each one that you add or change.

## Code

`.coderabbit.yaml` has the rules for each path. The ones that most changes meet:

- PHP runs on PHP 8.3 and bash on bash 5.2, which Unraid 7.0.0 ships. There is no Composer and no autoloader.
- Validate every request value before you use it. Escape every value where a page prints it. No request value reaches
  a shell.
- A check that cannot read its settings or its list refuses the request. It does not let the request through.
- A change to how a setting, a file under `/boot/config/plugins/auto.update.ng` or a cron entry is stored still reads
  what an installed version wrote, and has a test that starts from that older form.
- Do not edit `CHANGELOG.md`, or the version and md5 in `auto.update.ng.plg`. A release writes them.
- Write the code yourself. Do not copy code from another plugin or project.

## Tests

- A change to what the plugin does comes with a test. A bug fix comes with a test that fails without the fix.
- A test runs the plugin's real code and checks what a user would see: a file's content, a page's text, a log line. It
  does not copy the code under test, and it does not put a stand-in in its place.
- Prove each new test: take your change out, see the test fail, put the change back.
- `tests/*_test.sh` run without Docker. `.github/unraid-compat/*_test.sh` run against Unraid's own code in Docker,
  once for each Unraid version in `.github/workflows/ci.yml`.

## Before you open the pull request

1. Run the checks that need no Docker:

   ```bash
   xmllint --noout auto.update.ng.plg
   git ls-files -z '*.sh' | xargs -0 shellcheck
   for t in tests/*_test.sh; do bash "$t" || echo "FAILED: $t"; done
   ```

   The commands for the Docker tests are in `.github/workflows/ci.yml`, in the job `unraid`. If you cannot run them,
   say so in the pull request.

2. Get a second review of the finished diff. Start a new session, or a second agent, that has not seen your work.
   Give it the diff, this file and `.coderabbit.yaml`. Do not give it your notes or your reasoning. Ask it for real
   failures only: an input or a state, and the wrong result that a user would see.

3. Reproduce each failure it reports, then fix it. If you leave one, say why in the pull request.

4. Read your whole diff once more. Take out debug output, every change that the pull request does not need, and
   every comment over two lines.

5. Fill in the pull request template, and check that the base is `beta`.

## The pull request

- The title starts with `fix:`, `feat:`, `docs:`, `test:` or `ci:`, then says in plain words what a user gets. A
  pull request of one commit gives that commit the same subject. The release notes start from it.
- The text says what changes and how you tested it, in a few lines.
- The commits and the text describe the change and nothing else: no tool signature, no `Co-authored-by` line for a
  tool, no link to a chat session.
