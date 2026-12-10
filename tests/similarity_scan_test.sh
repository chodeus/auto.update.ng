#!/bin/bash
# Runs the shipped similarity_scan.sh on two made-up trees: lines of theirs planted in ours are found, and no others.
# With arguments it is the control on a real source: similarity_scan_test.sh <their tree>... plants lines of it in a
# copy of this repository, and never prints one.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
fails=0
theirs=("$@")
mkdir "$work/ours" && git -C "$work/ours" init -q > /dev/null 2>&1

fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
# check <what> <exit status> <the places it must list, a space after each>
check() {
  local out status=0 listed
  out=$(cd "$work/ours" && git add -A . && bash "$repo/tests/similarity_scan.sh" "${theirs[@]}" 2>&1) || status=$?
  listed=$(sed -n 's/ ([0-9]* characters)$//p' <<< "$out" | tr '\n' ' ')
  [ "$status" = "$2" ] && [ "$listed" = "$3" ] || fail "$1: exit $status with '$listed' listed, not $2 with '$3': $(tail -1 <<< "$out")"
}

if [ $# -eq 0 ]; then
  theirs=("$work/theirs")
  mkdir -p "$work/theirs/src" "$work/theirs/.git"
  for n in 1 2 3; do printf '\ttheir_value_%s = their_call(argument, "text %s");\n' "$n" "$n"; done > "$work/theirs/src/code.php"
  printf '}\n    return their_value_1;\n' >> "$work/theirs/src/code.php"
  printf 'our_value = our_call(argument, "a line that only their git folder holds");\n' > "$work/theirs/.git/packed"
  cp "$work/theirs/.git/packed" "$work/ours/code.php"
  printf '}\nreturn their_value_1;\n' >> "$work/ours/code.php"
  # A line its file format fixes stands in both, and ours names it as such
  mkdir "$work/ours/tests"
  printf '<Format every="such file has">\n' | tee -a "$work/theirs/src/code.php" "$work/ours/code.php" > "$work/ours/tests/similarity_allowed.txt"
else
  (cd "$repo" && git ls-files -z | xargs -0 tar -cf -) | tar -xf - -C "$work/ours"
fi

check 'ours as it is' 0 ''
# Their three longest lines, spaced another way
find "${theirs[@]}" -name .git -prune -o -type f -print0 | xargs -0 grep -Ih '' | awk '!seen[$0]++ { print length($0) "\t" $0 }' \
  | sort -rn | head -3 | cut -f2- | sed -e 's/ /  /g' -e 's/^/  /' > "$work/ours/planted.txt" || true
check 'three of their lines in ours' 1 'planted.txt:1 planted.txt:2 planted.txt:3 '
rm "$work/ours/planted.txt"
check 'their lines taken out again' 0 ''

if [ $# -eq 0 ]; then
  theirs=("$work/theirs" "$work/none"); check 'a tree that is not there' 2 ''
  mkdir "$work/none"; theirs=("$work/none"); check 'a tree with nothing to compare' 2 ''
fi
[ "$fails" -eq 0 ] || { echo "$fails similarity scan check(s) failed" >&2; exit 1; }
echo 'similarity scan: all checks passed'
