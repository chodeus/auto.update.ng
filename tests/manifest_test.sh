#!/bin/bash
# Runs the manifest's install step against a scratch folder that stands in for the server's folders.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
name=auto.update.ng
plg="$repo/$name.plg"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fails=0

fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }

# The step as Unraid runs it, entities filled in, with its two folders moved under the scratch folder.
step=$(xmllint --noent --xpath 'string(/PLUGIN/FILE[not(@Name) and not(@Method)]/INLINE)' "$plg" \
  | sed -e "s|/var/log/packages|$root/packages|g" -e "s|/boot/config/plugins/$name|$root/config|g")
package=$(xmllint --noent --xpath 'string(/PLUGIN/FILE/@Name)' "$plg")
package=${package##*/}
package=${package%.txz}
older="$name-1999.01.01-noarch-1.txz"
mkdir -p "$root/packages" "$root/config"
touch "$root/config/$older" "$root/config/$package.txz" "$root/config/settings.cfg"

# The package is not recorded as installed: the step fails, says so and deletes nothing.
if out=$(bash -c "$step" 2>&1); then fail "the step passed although $package is not installed"; fi
[[ "$out" == *"$package did not install"* ]] || fail "the step said '$out'"
[ -e "$root/config/$older" ] || fail "a failed install deleted the older package"

# Recorded as installed: the older package goes, this one and the settings stay.
touch "$root/packages/$package"
bash -c "$step" >/dev/null || fail "the step failed although $package is installed"
[ ! -e "$root/config/$older" ] || fail "a good install kept the older package"
[ -e "$root/config/$package.txz" ] || fail "a good install deleted its own package"
[ -e "$root/config/settings.cfg" ] || fail "a good install deleted a file that is not a package"

# Older packages that cannot be deleted: the install still passes, and says so in plain words.
touch "$root/config/$older"
mkdir "$root/bin"
printf '#!/bin/bash\necho "find: cannot delete: Read-only file system" >&2\nexit 1\n' > "$root/bin/find"
chmod +x "$root/bin/find"
out=$(PATH="$root/bin:$PATH" bash -c "$step" 2>&1) || fail "a clean-up that failed made the install fail"
[[ "$out" == *"could not be removed"* ]] || fail "a clean-up that failed said '$out'"
[[ "$out" == *"is installed"* ]] || fail "a clean-up that failed did not report the install: '$out'"

[ "$fails" = 0 ] || { echo "$fails check(s) failed" >&2; exit 1; }
echo "manifest tests passed"
