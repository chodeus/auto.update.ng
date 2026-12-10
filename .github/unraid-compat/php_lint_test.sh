#!/bin/bash
# php_lint.sh on fixtures: clean files pass; a syntax error inside a short tag or a php-shebang script, a deprecation, a
# warning, a folder with no PHP and a PHP that skips the lint's settings each stop it.
# shellcheck disable=SC2016  # the fixtures are PHP source, kept as written
set -u
lint=$(cd "$(dirname "$0")" && pwd)/php_lint.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAILED: $*"; exit 1; }
expect() { # expect <case> <exit status> <text the output must hold>
	local out status
	out=$(bash "$lint" "$tmp/$1" 2>&1); status=$?
	[ "$status" -eq "$2" ] || fail "$1: exit $status, not $2: $out"
	case "$out" in *"$3"*) ;; *) fail "$1: output lacks '$3': $out" ;; esac
}

mkdir "$tmp/clean" "$tmp/syntax" "$tmp/script" "$tmp/deprecated" "$tmp/warning" "$tmp/empty" "$tmp/tabbed" || exit 2
printf 'Menu="Utilities"\n---\n<? $a = 1; ?>\n<p><?=$a?></p>\n' > "$tmp/clean/Ok.page"
printf '<?php\nfunction ok(int $a): int { return $a; }\n' > "$tmp/clean/ok.php"
printf '#!/usr/bin/php -q\n<?php\n$a = 1;\n' > "$tmp/clean/run"
# Not PHP by name or first line: never linted, so its text cannot fail the folder
printf 'notes: <? $a = ; ?>\n' > "$tmp/clean/notes.txt"; cp "$tmp/clean/notes.txt" "$tmp/empty/notes.txt"
printf '#!/usr/bin/php -q\n<?php\n$a = ;\n' > "$tmp/script/updater"
# A tab after the interpreter is a shebang too (Linux splits on blanks)
printf '#!/usr/bin/php\t-q\n<?php\n$a = ;\n' > "$tmp/tabbed/updater"; cp "$tmp/clean/Ok.page" "$tmp/tabbed/"
printf 'Menu="Utilities"\n---\n<? $a = ; ?>\n' > "$tmp/syntax/Broken.page"
# Deprecated since PHP 8.2 and reported when the file is compiled, so php -l sees it
printf '<?php\n$a = 1;\necho "${a}";\n' > "$tmp/deprecated/old.php"
printf '<?php\ndeclare(no_such_directive=1);\n' > "$tmp/warning/odd.php"

expect clean 0 '3 files: no syntax error, and no deprecation, warning or notice at compile time'
expect syntax 1 'Broken.page'
expect script 1 'script/updater'
expect tabbed 1 'tabbed/updater'
expect deprecated 1 'PHP Deprecated:'
expect warning 1 'PHP Warning:'
expect empty 1 'no PHP file under'
mkdir "$tmp/bin" || exit 2
printf '#!/bin/sh\nexec %s -n "$@"\n' "$(command -v php)" > "$tmp/bin/php" && chmod +x "$tmp/bin/php" || exit 2
PATH="$tmp/bin:$PATH" expect deprecated 1 'FAILED: the lint settings did not load'
echo 'php_lint tests passed'
