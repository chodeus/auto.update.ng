#!/bin/bash
# Usage: pkg_build.sh --version YYYY.MM.DD[.N] [--branch BRANCH]
# Writes dist/<name>-<version>-noarch-1.txz, then sets version, md5 and pluginURL in the manifest.
set -euo pipefail

name=auto.update.ng
root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
plg="$root/$name.plg"
src="$root/src/$name"
out="$root/dist"
version="" branch=main

die() { echo "ERROR: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version|--branch) [ $# -ge 2 ] || die "$1 needs a value" ;;
    *) die "unknown option '$1'" ;;
  esac
  if [ "$1" = --version ]; then version="$2"; else branch="$2"; fi
  shift 2
done

[ -n "$version" ] || die "--version is required, for example --version 2026.01.31"
# These reach a file name or a sed replacement, so they stay plain. Same rules as chodeus-ops' PR build.
[[ "$version" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}[0-9a-z.]*$ ]] || die "--version must be a date like 2026.01.31, then only digits, a-z and dots (got '$version')"
[[ "$branch" =~ ^[A-Za-z0-9._/-]+$ ]] || die "--branch must be a plain branch name (got '$branch')"
command -v md5sum >/dev/null || die "md5sum is needed (macOS: brew install coreutils)"
[ -d "$src/usr/local/emhttp/plugins/$name" ] || die "nothing to package: src/$name/usr/local/emhttp/plugins/$name is missing"
for entity in version md5 pluginURL; do
  [ "$(grep -c "^<!ENTITY $entity \"[^\"]*\">\$" "$plg")" = 1 ] || die "$name.plg needs exactly one <!ENTITY $entity \"...\"> line"
done

pkg="$name-$version-noarch-1.txz"
stage=$(mktemp -d)
# Both are written beside their targets and renamed last: a failure before that touches neither dist/ nor the manifest.
new_pkg="$out/.$name.$$.txz"
new_plg="$plg.$$"
old_pkg="$out/.$name.$$.old.txz"
cleanup() { rm -rf -- "$stage" "$new_pkg" "$new_plg" "$old_pkg"; }
trap cleanup EXIT

# Unraid unpacks as root and keeps what the archive says: root-owned, nothing writable by others.
cp -R "$src/." "$stage/"
chmod -R u+rwX,go+rX,go-w "$stage"
case "$(tar --version)" in
  *"GNU tar"*) owner=(--owner=0 --group=0 --numeric-owner --sort=name) ;;
  *) owner=(--uid 0 --gid 0 --uname root --gname root) ;;  # bsdtar (macOS)
esac
mkdir -p "$out"
(cd "$stage" && COPYFILE_DISABLE=1 tar "${owner[@]}" --no-xattrs --exclude .DS_Store -cJf "$new_pkg" -- *)

md5=$(md5sum "$new_pkg" | cut -d' ' -f1)
url="https://raw.githubusercontent.com/chodeus/$name/$branch/$name.plg"
cp -p -- "$plg" "$new_plg"
sed -E \
  -e "s|^(<!ENTITY version \")[^\"]*|\1$version|" \
  -e "s|^(<!ENTITY md5 \")[^\"]*|\1$md5|" \
  -e "s|^(<!ENTITY pluginURL \")[^\"]*|\1$url|" "$plg" > "$new_plg"

# The package first, so the manifest never names one that is not there. If the manifest stays old, so does dist/:
# the new package comes back out, and a rebuild of the same version gets its last package back.
[ ! -e "$out/$pkg" ] || cp -p -- "$out/$pkg" "$old_pkg"
mv -- "$new_pkg" "$out/$pkg"
mv -- "$new_plg" "$plg" || { rm -f -- "$out/$pkg"; [ ! -e "$old_pkg" ] || mv -- "$old_pkg" "$out/$pkg"; exit 1; }
find "$out" -maxdepth 1 -type f -name "$name-*.txz" ! -name "$pkg" -delete

echo "built dist/$pkg"
echo "version $version, md5 $md5, pluginURL on $branch"
