#!/bin/bash
# Lists the lines of the git repository in the current folder that also stand, whitespace aside, in another source
# tree. It prints where each line is and how long, never the line. Usage: similarity_scan.sh <their tree>...
set -u
export LC_ALL=C
min=${SIMILARITY_MIN:-25}  # a shorter line, its whitespace removed, is too plain to tell

[ $# -ge 1 ] || { echo "usage: $0 <their tree>..." >&2; exit 2; }
top=$(git rev-parse --show-toplevel) || exit 2
work=$(mktemp -d) || exit 2
trap 'rm -rf -- "$work"' EXIT

# Their text files (grep -I leaves a binary file out), without their git folder
find "$@" -name .git -prune -o -type f -print0 2> "$work/errors" | xargs -0 grep -Ih '' 2>> "$work/errors" | tr -d ' \t\r' \
  | awk -v min="$min" 'length($0) >= min' | sort -u > "$work/theirs"
read_of="$(wc -l < "$work/theirs" | tr -d ' ') lines of $(find "$@" -name .git -prune -o -type f -print 2> /dev/null | wc -l | tr -d ' ') files read"
# No line to compare with is a tree that was not read, never a pass
[ -s "$work/theirs" ] || { echo "Nothing to compare with: no line of $min characters or more under $*" >&2; exit 2; }

# similarity_allowed.txt: the lines a file format fixes, which every file of that format has
cd "$top" && git ls-files -z | xargs -0 grep -IHn '' 2>> "$work/errors" \
  | awk -v min="$min" -v theirs="$work/theirs" -v allowed=tests/similarity_allowed.txt -v read_of="$read_of" '
  BEGIN {
    while ((getline line < theirs) > 0) their[line]
    while ((getline line < allowed) > 0) if (line !~ /^#/) { gsub(/[ \t\r]/, "", line); format[line] }
  }
  {
    colon = index($0, ":"); file = substr($0, 1, colon - 1); rest = substr($0, colon + 1)
    colon = index(rest, ":"); number = substr(rest, 1, colon - 1); line = substr(rest, colon + 1)
    gsub(/[ \t\r]/, "", line)
    if (length(line) < min || !(line in their)) next
    if (line in format) { passed++; next }
    print file ":" number " (" length(line) " characters)"; found++
  }
  END {
    tail = " (" read_of "; " passed + 0 " passed as a line its file format fixes)"
    if (!found) { print "No line of this repository stands in the other source" tail; exit 0 }
    print found " lines of this repository also stand in the other source" tail; exit 1
  }' > "$work/found"
found=$?
[ ! -s "$work/errors" ] || { echo 'Not every file could be read:' >&2; cat "$work/errors" >&2; exit 2; }
cat "$work/found"; exit "$found"
