#!/bin/bash
# Runs the shipped pkg_build.sh on a copy of its inputs and checks what it leaves behind.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
name=auto.update.ng
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
fails=0

fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
entity() { sed -n "s/^<!ENTITY $1 \"\([^\"]*\)\">\$/\1/p" "$work/$name.plg"; }
packages() { find "$work/dist" -name '*.txz' 2>/dev/null | wc -l | tr -d ' '; }
in_dist() { find "$work/dist" -mindepth 1 -exec basename {} \; | sort | tr '\n' ' '; }
fresh() {
  rm -rf -- "${work:?}"/*
  cp -R "$repo/pkg_build.sh" "$repo/$name.plg" "$repo/src" "$work/"
  : > "$work/src/$name/usr/local/emhttp/plugins/$name/.DS_Store"
}
no_change() { :; }
no_src() { rm -rf -- "$work/src"; }
no_md5_line() { grep -v '^<!ENTITY md5 ' "$repo/$name.plg" > "$work/$name.plg"; }

# A refused build says why, writes no package and leaves the manifest alone.
refused() {  # $1 text expected in the error, $2 change made to the copy first, rest: build arguments
  local want="$1" change="$2" err
  shift 2
  fresh
  "$change"
  cp "$work/$name.plg" "$work/before.plg"
  if err=$(bash "$work/pkg_build.sh" "$@" 2>&1 >/dev/null); then fail "build '$*' ($change) was not refused"; fi
  [[ "$err" == *"$want"* ]] || fail "build '$*' ($change) said '$err', expected '$want'"
  cmp -s "$work/before.plg" "$work/$name.plg" || fail "refused build '$*' ($change) changed the manifest"
  [ "$(packages)" = 0 ] || fail "refused build '$*' ($change) left a package"
}

fresh
chmod 602 "$work/src/$name/usr/local/emhttp/plugins/$name/AutoUpdateNG.page"
bash "$work/pkg_build.sh" --version 2026.01.02.3 --branch beta >/dev/null
pkg="$work/dist/$name-2026.01.02.3-noarch-1.txz"
[ -f "$pkg" ] || { echo "FAIL: no package at dist/${pkg##*/}" >&2; exit 1; }
[ "$(entity version)" = 2026.01.02.3 ] || fail "manifest version is '$(entity version)'"
[ "$(entity md5)" = "$(md5sum "$pkg" | cut -d' ' -f1)" ] || fail "manifest md5 '$(entity md5)' is not the package's"
[ "$(entity pluginURL)" = "https://raw.githubusercontent.com/chodeus/$name/beta/$name.plg" ] || fail "pluginURL is '$(entity pluginURL)'"
xmllint --noout "$work/$name.plg" || fail "the manifest is no longer valid XML"

# What Unraid unpacks as root: what src holds and no more, every entry root-owned, readable, not writable by others.
python3 - "$pkg" "$work/src/$name" <<'PY' || fail "the package contents are wrong"
import os, sys, tarfile
with tarfile.open(sys.argv[1]) as tar:
    members = tar.getmembers()
src = sys.argv[2]
want = {os.path.relpath(os.path.join(folder, entry), src)
        for folder, dirs, files in os.walk(src) for entry in dirs + files if entry != ".DS_Store"}
names = {m.name for m in members}
bad = [f"{n} is in the package but is not a source file" for n in sorted(names - want)]
bad += [f"{n} is a source file but is not in the package" for n in sorted(want - names)]
page = "usr/local/emhttp/plugins/auto.update.ng/AutoUpdateNG.page"
if page not in names:
    bad.append(f"{page} is missing")
for m in members:
    if m.uid or m.gid:
        bad.append(f"{m.name} is owned by {m.uid}:{m.gid}, not root")
    if m.mode & 0o022 or m.mode & 0o444 != 0o444:
        bad.append(f"{m.name} has mode {m.mode:o}")
    if m.name.startswith((".", "/")):
        bad.append(f"{m.name} is not a plain path below /")
print("\n".join(bad), file=sys.stderr, end="\n" if bad else "")
sys.exit(1 if bad else 0)
PY

bash "$work/pkg_build.sh" --version 2026.01.02.4 >/dev/null
[ "$(packages)" = 1 ] || fail "a second build left $(packages) packages in dist/"
[ "$(entity pluginURL)" = "https://raw.githubusercontent.com/chodeus/$name/main/$name.plg" ] || fail "pluginURL without --branch is '$(entity pluginURL)'"

# A build that fails before its new manifest is in place puts dist/ and the manifest back as the last good build left them.
late_failure() {  # $1 tool that fails, $2 glob for the last argument of the call that fails, $3 version to build
  local tool="$1" real err why="a build of $3 whose $1 fails on $2"
  real=$(command -v "$tool")
  cat > "$work/bin/$tool" <<STUB
#!/bin/bash
case "\${!#}" in $2) echo "$tool: broken on purpose" >&2; exit 1 ;; esac
exec "$real" "\$@"
STUB
  chmod +x "$work/bin/$tool"
  if err=$(PATH="$work/bin:$PATH" bash "$work/pkg_build.sh" --version "$3" 2>&1 >/dev/null); then fail "$why was not refused"; fi
  rm -f -- "$work/bin/$tool"
  [[ "$err" == *"broken on purpose"* ]] || fail "$why said '$err'"
  cmp -s "$work/before.plg" "$work/$name.plg" || fail "$why changed the manifest"
  [ "$(in_dist)" = "${last##*/} " ] || fail "$why left dist/ holding: $(in_dist)"
  [ "$(md5sum "$last" 2>/dev/null | cut -d' ' -f1)" = "$(entity md5)" ] || fail "$why left a package that is not the one the manifest names"
  [ -z "$(find "$work" -maxdepth 1 -name "$name.plg.*")" ] || fail "$why left a half-written manifest"
}
last="$work/dist/$name-2026.01.02.4-noarch-1.txz"
mkdir "$work/bin"
cp "$work/$name.plg" "$work/before.plg"
echo "changed since the last build" >> "$work/src/$name/usr/local/emhttp/plugins/$name/README.md"
for v in 2026.01.02.5 2026.01.02.4; do  # a new version, then the last good build's own
  late_failure sed '*.plg' "$v"
  late_failure mv '*.txz' "$v"
  late_failure mv '*.plg' "$v"
done

# A rebuild of the same version swaps the package and the manifest together and leaves nothing else in dist/.
bash "$work/pkg_build.sh" --version 2026.01.02.4 >/dev/null
[ "$(in_dist)" = "${last##*/} " ] || fail "a rebuild of the same version left dist/ holding: $(in_dist)"
[ "$(md5sum "$last" | cut -d' ' -f1)" = "$(entity md5)" ] || fail "a rebuild of the same version left a manifest md5 that is not the package's"
! cmp -s "$work/before.plg" "$work/$name.plg" || fail "a rebuild of the same version with a changed file kept the old manifest"

refused "--version is required" no_change
refused "--version must be a date like" no_change --version '1.2;x'
refused "--version needs a value" no_change --version
refused "--branch must be a plain branch name" no_change --version 2026.01.02 --branch 'a|b'
refused "unknown option '--verison'" no_change --verison 2026.01.02
refused "nothing to package" no_src --version 2026.01.02
refused "needs exactly one <!ENTITY md5" no_md5_line --version 2026.01.02

[ "$fails" = 0 ] || { echo "$fails check(s) failed" >&2; exit 1; }
echo "build tests passed"
