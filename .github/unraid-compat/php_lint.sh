#!/bin/bash
# php -l over each .php, .page and php-shebang file under src, short tags on as Unraid runs them. A syntax error fails, and
# so does a deprecation, warning or notice raised at compile time; nothing is run. Usage: php_lint.sh [folder from repo root]
set -u
cd "$(dirname "$0")/../.." || exit 2
ini=$(mktemp -d) || exit 2
trap 'rm -rf "$ini"' EXIT
log=$ini/errors.log
: > "$log"
printf 'short_open_tag=1\nerror_reporting=-1\nlog_errors=1\nerror_log=%s\n' "$log" > "$ini/zz-lint.ini"
# An empty entry keeps PHP's own scan folder; this file loads after it
export PHP_INI_SCAN_DIR="${PHP_INI_SCAN_DIR:-}:$ini"
php -v | head -1
php -r 'exit((error_reporting() & E_ALL) === E_ALL && ini_get("log_errors") && ini_get("short_open_tag") ? 0 : 1);' \
	|| { echo 'FAILED: the lint settings did not load'; exit 1; }

status=0; files=0
while IFS= read -r -d '' f; do
	case "$f" in *.php|*.page) ;; *) head -c 80 "$f" | head -n 1 | grep -qE '^#!.*[/[:blank:]]php([[:blank:]]|$)' || continue ;; esac
	files=$((files + 1))
	php -l "$f" >/dev/null 2>&1 || { php -l "$f"; status=1; }
done < <(find "${1:-src}" -type f -print0)
[ "$files" -gt 0 ] || { echo "FAILED: no PHP file under ${1:-src}"; exit 1; }
reported='PHP (Deprecated|Warning|Notice):'
if grep -qE "$reported" "$log"; then
	echo 'FAILED: this PHP reported:'
	grep -E "$reported" "$log"
	status=1
fi
[ $status -ne 0 ] || echo "$files files: no syntax error, and no deprecation, warning or notice at compile time"
exit $status
