#!/bin/bash
# The settings page through Unraid's own template.php on one Unraid version: what each tab shows for the saved settings,
# the last run and Unraid's Docker settings. Usage: page_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2015,SC2016  # each chain ends in fail, which exits; the single-quoted code is PHP's to expand
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
flash=/boot/config/plugins/auto.update.ng; state=/var/local/emhttp; web=http://127.0.0.1:8082
mkdir -p $flash && cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'
# What Unraid's page template reads of the server: the array started, a licence, root alone, no disks and no shares
cat >> $state/var.ini <<'INI'
COMMENT=""
SYS_MODEL=""
fsState="Started"
mdState="STARTED"
deviceCount="0"
shareSMBEnabled="yes"
shareNFSEnabled="no"
configValid="yes"
flashGUID="0000-0000-0000-000000000000"
flashVendor="Example"
flashProduct="Test Flash"
regTy="Pro"
regTm="1735689600"
regExp=""
regBuildTime="1735689600"
INI
for ini in devs disks sec sec_nfs shares; do : > $state/$ini.ini; done
printf '["root"]\nidx="0"\nname="root"\ndesc="Console and webGui login account"\npasswd="yes"\n' > $state/users.ini
# The OS image adds the Connect plugin, which the webGUI repo lacks from 7.2: the header includes its files, and from 7.4 needs its class
connect=$docroot/plugins/dynamix.my.servers/include
if [ ! -f $connect/state.php ]; then
	mkdir -p $connect && : > $connect/myservers1.php && : > $connect/myservers2.php
	echo '<?php class ServerState { public function getServerStateJsonForHtmlAttr() { return "{}"; } }' > $connect/state.php
fi
# Unraid's web server: PHP behind a router that routes as nginx does and loads Unraid's prepend file itself
php -d auto_prepend_file= -S 127.0.0.1:8082 -t $docroot "$here/fake/page_router.php" > /var/log/web.log 2>&1 &
for _ in $(seq 100); do curl -s -o /dev/null $web/robots.txt && break; sleep 0.1; done

# page [theme]: the settings page as Unraid serves it in that theme, into $html
page() {
	printf '[display]\ntheme="%s"\n' "${1:-black}" > /boot/config/plugins/dynamix/dynamix.cfg
	html=$(curl -s -w '\n%{http_code}' $web/Settings/AutoUpdateNG) || fail 'no answer for the page'
	[ "${html##*$'\n'}" = 200 ] && grep -q '</html>' <<< "$html" || fail "the page: status ${html##*$'\n'}, or cut short"
	grep -qE "/webGui/styles/(themes/|default-)${1:-black}\.css" <<< "$html" || fail "the page is not in the theme ${1:-black}"
	! grep -q 'Error evaluating content' <<< "$html" || fail 'Unraid caught an error in the page'
}
# shown <xpath>: what the page shows there, as each node's text or value with | between them
shown() {
	php -n -r '$d = new DOMDocument(); @$d->loadHTML("<?xml encoding=\"UTF-8\">" . stream_get_contents(STDIN));
		$found = (new DOMXPath($d))->evaluate($argv[1]); $out = [];
		foreach ($found instanceof DOMNodeList ? $found : [$found] as $n) $out[] = trim(preg_replace("/\s+/", " ", $n->textContent ?? $n));
		echo implode("|", $out);' -- "$1" <<< "$html"
}
# chosen <form>: that tab's schedule, day, day of month, hour and minute, its cron line, its wait if it has one, and its boxes that are on
chosen() { shown "$1//select/option[@selected]/@value | $1//input[@name='cron' or @name='delay']/@value | $1//input[@checked]/@name"; }
# row <form> <label>: what that tab shows beside the label
row() { shown "$1//dt[.='$2:']/following-sibling::dd[1]"; }
d="//form[@data-area='docker']"; p="//form[@data-area='plugins']"; file=$flash/settings.json

# A fresh install: both tabs with their defaults in each theme; then, in the last theme, nothing run yet and nothing to apply
for theme in black white azure gray; do
	page $theme
	expect "$theme: the tabs" "$(shown "//div[@class='tab']/label | //*[@role='tablist']//*[@role='tab']")" 'Docker|Plugins'
	expect "$theme: Docker's defaults" "$(chosen "$d")" 'off|0|1|1|0||notify'
	expect "$theme: the plugins' defaults" "$(chosen "$p")" 'off|0|1|0|30||3|notify'
done
expect 'a fresh install: no run, and no alert' "$(shown "$d/p | $p/p")" 'Last run: none yet.|Last run: none yet.'
for f in "$d" "$p"; do expect "Apply is off and Done is there: $f" "$(shown "count($f//input[@value='Apply'][@disabled][@class='lock']) + count($f//input[@value='Done'])")" 2; done
expect "Docker's own rows" "$(row "$d" 'Stop timeout')|$(row "$d" 'Script before the run')|$(row "$d" 'Script after the run')" "10 seconds (Unraid's Docker setting)|No script|No script"
expect "the plugins tab has none of Docker's rows" "$(shown "count($p//dt[.='Stop timeout:' or .='Script before the run:' or .='Script after the run:'])")" 0
expect 'no empty label' "$(shown "count(//form//dt[.=''])")" 0
expect 'the wait takes what a save takes' "$(shown "$p//input[@name='delay']/@min | $p//input[@name='delay']/@max")" '0|365'

# What is saved is what each tab shows
cat > $file <<'JSON'
{"docker": {"schedule": "weekly", "hour": 4, "minute": 5, "weekday": 3, "day": 28, "cron": "*/30 0-6 * * 1-5", "mode": "all", "selected": [], "notify": false},
 "plugins": {"schedule": "custom", "hour": 23, "minute": 59, "weekday": 6, "day": 15, "cron": "5 4 * * 0", "mode": "selected", "selected": [], "delay": 0, "notify": true}}
JSON
page; expect 'saved settings: Docker' "$(chosen "$d")" 'weekly|3|28|4|5|*/30 0-6 * * 1-5'
expect 'saved settings: plugins' "$(chosen "$p")" 'custom|6|15|23|59|5 4 * * 0|0|notify'

# A settings file that cannot be used: each tab says why, and shows the defaults
echo '{"docker": {"hour": 24}}' > $file; page
alert="$file: docker.hour has a value that is not allowed. This page shows the defaults: Apply saves what it shows over that file."
expect 'settings that cannot be used' "$(shown "//form/p[@role='alert']")" "$alert|$alert"
expect 'settings that cannot be used: the defaults' "$(chosen "$d") $(chosen "$p")" 'off|0|1|1|0||notify off|0|1|0|30||3|notify'
rm $file

# Each area's last run as its record tells it; what a run wrote is shown as text
cat > $flash/last-run-docker.json <<'JSON'
{"time": 1796778000, "counts": {"updated": 2, "not updated": 0, "needs attention": 1, "could not check": 0},
 "lines": ["web: updated", "db: updated", "<b>x</b> & \"y\": needs attention: it is gone"], "ended": "Docker: 2 updated, 1 needs attention <i>"}
JSON
echo '{"time": "yesterday"}' > $flash/last-run-plugins.json; page
expect 'the last Docker run' "$(shown "$d/p | $d/ul/li")" 'Last run: Wednesday 9 December 2026, 01:00. 2 updated, 0 not updated, 1 needs attention, 0 could not check.|web: updated|db: updated|<b>x</b> & "y": needs attention: it is gone|Its log ended with: Docker: 2 updated, 1 needs attention <i>'
expect 'what needs attention stands out' "$(shown "$d/p/span[@class='red-text']")" '1 needs attention'
expect 'a record that cannot be read' "$(shown "$p/p")" "Last run: $flash/last-run-plugins.json could not be read."
for bad in 'not json' '"counts": 1, "lines": [], "ended": ""' '"counts": {}, "lines": "x", "ended": ""' '"counts": {}, "lines": [], "ended": 5'; do
	[ "$bad" = 'not json' ] && echo "$bad" > $flash/last-run-plugins.json || echo "{\"time\": 1796778000, $bad}" > $flash/last-run-plugins.json
	page; expect "a record that cannot be read: $bad" "$(shown "$p/p")" "Last run: $flash/last-run-plugins.json could not be read."
done
echo '{"time": 1796778000, "counts": {"updated": 0, "not updated": 0, "needs attention": 0, "could not check": 0}, "lines": [], "ended": "Docker is not running: nothing was checked"}' > $flash/last-run-docker.json
page; expect 'a run with no outcome' "$(shown "$d/p | $d/ul/li | $d/p/span")" 'Last run: Wednesday 9 December 2026, 01:00. 0 updated, 0 not updated, 0 needs attention, 0 could not check.|Its log ended with: Docker is not running: nothing was checked'

# The Docker run's own scripts, and Unraid's stop timeout as its Docker settings hold it
mkdir -p $flash/hooks && echo true > $flash/hooks/after-all
for t in '30:30 seconds' '1:1 second' ':not set'; do
	printf 'DOCKER_ENABLED="yes"\nDOCKER_TIMEOUT="%s"\n' "${t%%:*}" > /boot/config/docker.cfg; page
	expect "a stop timeout of '${t%%:*}'" "$(row "$d" 'Stop timeout')" "${t#*:} (Unraid's Docker setting)"
done
expect 'the scripts' "$(row "$d" 'Script before the run')|$(row "$d" 'Script after the run')" "No script|$flash/hooks/after-all"

# Unraid runs the .page files and Tab.php through eval: PHP's message for them names no file of ours below 7.2
! grep -F "eval()'d code" /var/log/phplog || fail 'PHP reported on code a page ran'
clean
echo "Settings page passed [Unraid $version]"
