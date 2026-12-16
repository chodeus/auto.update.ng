#!/bin/bash
# Runs the manifest's install and remove steps against a scratch folder that stands in for the server's folders.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
name=auto.update.ng
plg="$repo/$name.plg"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fails=0

fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }

# A step as Unraid runs it, entities filled in, with its folders moved under the scratch folder. $1 = which FILE block.
step_of() {
  local s
  s=$(xmllint --noent --xpath "string(/PLUGIN/FILE[$1]/INLINE)" "$plg" | sed -e "s|/var/log/packages|$root/packages|g" \
    -e "s|/var/log/plugins|$root/plugins|g" -e "s|/boot/config/plugins/$name|$root/config|g" -e "s|/usr/local/emhttp/plugins/$name|$root/page|g") || exit 1
  ! grep -qE '(^|[ "=])/[A-Za-z]' <<<"${s//"$root"/ROOT}" || { echo "FAIL: step [$1] names a path this test does not move" >&2; exit 1; }
  printf '%s\n' "$s"
}
step=$(step_of 'not(@Name) and not(@Method)')
package=$(basename "$(xmllint --noent --xpath 'string(/PLUGIN/FILE/@Name)' "$plg")" .txz)
older="$name-1999.01.01-noarch-1.txz"
mkdir -p "$root/packages" "$root/plugins" "$root/config" "$root/page"
touch "$root/config/$older" "$root/config/$package.txz" "$root/config/settings.cfg"

# The package is not recorded as installed: the step fails, says so and deletes nothing.
if out=$(bash -c "$step" 2>&1); then fail "the step passed although $package is not installed"; fi
[[ "$out" == *"$package did not install"* ]] || fail "the step said '$out'"
[ -e "$root/config/$older" ] || fail "a failed install deleted the older package"

# Recorded as installed: the older package goes, this one and the settings stay, and the banner says Updated.
touch "$root/packages/$package"
out=$(bash -c "$step" 2>&1) || fail "the step failed although $package is installed"
[ ! -e "$root/config/$older" ] || fail "a good install kept the older package"
[ -e "$root/config/$package.txz" ] || fail "a good install deleted its own package"
[ -e "$root/config/settings.cfg" ] || fail "a good install deleted a file that is not a package"
[[ "$out" == *"Auto Update NG — Updated"* ]] || fail "an install over an older package said '$out'"
[[ "$out" != *"CA Auto Update Applications is installed"* ]] || fail "an install warned of a plugin that is not installed"

# No older package: Installed. With CA Auto Update Applications' link in place: the paused warning.
out=$(bash -c "$step" 2>&1) || fail "a fresh install failed"
[[ "$out" == *"Auto Update NG — Installed"* ]] || fail "a fresh install said '$out'"
ln -s "$root/config/settings.cfg" "$root/plugins/ca.update.applications.plg"
out=$(bash -c "$step" 2>&1) || fail "an install beside CA Auto Update Applications failed"
[[ "$out" == *"CA Auto Update Applications is installed, so Auto Update NG"* ]] || fail "an install beside it said '$out'"
[[ "$out" == *"Import settings if it is offered"* ]] || fail "an install beside it did not make the import conditional: '$out'"
rm "$root/plugins/ca.update.applications.plg"

# Older packages that cannot be deleted: the install still passes, and says so in plain words.
touch "$root/config/$older"
mkdir "$root/bin"
printf '#!/bin/bash\necho "find: cannot delete: Read-only file system" >&2\nexit 1\n' > "$root/bin/find"
chmod +x "$root/bin/find"
out=$(PATH="$root/bin:$PATH" bash -c "$step" 2>&1) || fail "a clean-up that failed made the install fail"
[[ "$out" == *"could not be removed"* ]] || fail "a clean-up that failed said '$out'"
[[ "$out" == *"Auto Update NG — "* ]] || fail "a clean-up that failed did not report the install: '$out'"

# Removal. removepkg stands in for the server's tool: it drops the package's record, or with KEEP leaves it.
remove=$(step_of '@Method="remove"')
removepkg() { [ -n "${KEEP:-}" ] || /bin/rm -f "$root/packages/$1"; }
export -f removepkg; export root
# The package stays recorded: the removal fails, says so and keeps the settings.
if out=$(KEEP=1 bash -c "$remove" 2>&1); then fail "a removal that left the package installed passed"; fi
[[ "$out" == *"$package could not be removed"* ]] || fail "a removal that left the package installed said '$out'"
[ -e "$root/config/settings.cfg" ] || fail "a removal that left the package installed deleted the settings"
# A folder that cannot be deleted: the removal fails and says so. Run again, it passes with the package already gone.
printf '#!/bin/bash\necho "rm: broken on purpose" >&2\nexit 1\n' > "$root/bin/rm"
chmod +x "$root/bin/rm"
if out=$(PATH="$root/bin:$PATH" bash -c "$remove" 2>&1); then fail "a removal that left files behind passed"; fi
[[ "$out" == *"remove it again"* ]] || fail "a removal that left files behind said '$out'"
bash -c "$remove" >/dev/null || fail "a second removal failed"
[ -z "$(ls "$root/packages")" ] && [ ! -e "$root/page" ] && [ ! -e "$root/config" ] || fail "a good removal left something behind"

[ "$fails" = 0 ] || { echo "$fails check(s) failed" >&2; exit 1; }
echo "manifest tests passed"
