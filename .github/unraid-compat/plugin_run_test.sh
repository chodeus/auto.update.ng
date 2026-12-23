#!/bin/bash
# The plugin's plugin run on one Unraid version, through Unraid's own plugin and language scripts. Usage: plugin_run_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2015,SC2016  # each chain ends in fail, which exits; the single-quoted code is PHP's to expand
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
plugin=$docroot/plugins/auto.update.ng; flash=/boot/config/plugins/auto.update.ng; seen=$flash/plugins-seen.json; web=/srv/plugins; live=/var/run/auto.update.ng/plugins.log
unraid=$docroot/plugins/dynamix.plugin.manager/scripts/plugin; lang=$docroot/plugins/dynamix.plugin.manager/scripts/language
mkdir -p $flash $web /var/log/plugins /tmp/plugins /boot/config/plugins-error /boot/config/plugins/dynamix \
	&& cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'
# Each plugin's pluginURL is answered here, as its author's server would: with a Last-Modified time from before the check
echo '<?php $f = "/srv/plugins" . parse_url($_SERVER["REQUEST_URI"], PHP_URL_PATH);
if (!is_file($f)) return http_response_code(404);
header("Last-Modified: Wed, 01 Jan 2025 00:00:00 GMT"); readfile($f);' > /srv/server.php
php -n -S 127.0.0.1:8080 /srv/server.php > /var/log/web.log 2>&1 &
for _ in $(seq 100); do curl -s -o /dev/null http://127.0.0.1:8080/ && break; sleep 0.1; done
# release <name> <version> [attributes] [install script]: its author publishes this version
release() {
	printf '<?xml version="1.0"?>\n<PLUGIN name="%s" version="%s" pluginURL="http://127.0.0.1:8080/%s.plg" %s>\n<FILE Run="/bin/bash"><INLINE>%s</INLINE></FILE>\n</PLUGIN>\n' \
		"$1" "$2" "$1" "${3:-}" "${4:-true}" > "$web/$1.plg"
}
# broken <name> <version>: its author publishes this version with a file whose hash is wrong
broken() {
	release "$1" "$2"; echo package > "$web/$1.txz"
	sed -i "s|<FILE Run|<FILE Name=\"/boot/config/plugins/$1/$1.txz\"><URL>http://127.0.0.1:8080/$1.txz</URL><MD5>00000000000000000000000000000000</MD5></FILE>\n<FILE Run|" "$web/$1.plg"
}
# have <name> <version>: Unraid's own installer has installed it
have() { release "$1" "$2"; $unraid install "$web/$1.plg" > /dev/null 2>&1 || fail "Unraid's installer refused $1"; }
at() { $unraid version "/var/log/plugins/$1.plg"; } # at <name>: its installed version, as Unraid reads it
# packaged <name> <file>: the newest release of <name> also downloads this file from its author, by its hash
packaged() {
	echo "$2" > "$web/$2"
	sed -i "s|</PLUGIN>|<FILE Name=\"/tmp/$2\"><URL>http://127.0.0.1:8080/$2</URL><MD5>$(md5sum < "$web/$2" | cut -d' ' -f1)</MD5></FILE>\n</PLUGIN>|" "$web/$1.plg"
}
# pack <version> [zip]: the author of the language pack xx_XX publishes this version, its files in that zip
pack() {
	printf '<?xml version="1.0"?>\n<Language><LanguagePack>xx_XX</LanguagePack><Language>Test</Language><Version>%s</Version>\n' "$1" > $web/lang-xx_XX.xml
	printf '<LanguageURL>%s/%s</LanguageURL><TemplateURL>%s/lang-xx_XX.xml</TemplateURL></Language>\n' http://127.0.0.1:8080 "${2:-lang-xx_XX.zip}" http://127.0.0.1:8080 >> $web/lang-xx_XX.xml
}
packed() { $lang Version /var/log/plugins/lang-xx_XX.xml; } # the installed pack's version, as Unraid reads it
# run [settings.json's plugins group]: one run. $out is what it printed, $status its exit
run() {
	if [ -n "${1:-}" ]; then echo "{\"plugins\": $1}" > $flash/settings.json; else rm -f $flash/settings.json; fi
	out=$($plugin/scripts/update_plugins 2>&1); status=$?
}
# tab: what Log.php answers the Log tab for the plugins, as running|what it says|each line
tab() {
	php -r '$_GET = ["area" => "plugins"]; require $argv[1];' $plugin/include/Log.php \
		| php -n -r '$a = json_decode(stream_get_contents(STDIN), true); echo json_encode($a["running"]), "|", $a["said"], "|", implode("|", $a["lines"]);'
}
# aged <hours>: every waiting update was first seen that much earlier
aged() {
	php -n -r '$d = json_decode(file_get_contents($argv[1]), true) ?: exit(1);
		foreach ($d as &$r) { $r["since"] -= 3600 * $argv[2]; foreach ($r["waiting"] as &$v) $v["seen"] -= 3600 * $argv[2]; }
		file_put_contents($argv[1], json_encode($d));' $seen "$1" || fail "aged $1: no waiting update in $(cat $seen)"
}

have app 2099.01.01; have other 2099.01.01
release local 2099.01.01; sed -i 's/ pluginURL="[^"]*"//' $web/local.plg; $unraid install $web/local.plg > /dev/null 2>&1 || fail "Unraid's installer refused local"
pack 2099.01.01; php -r '$z = new ZipArchive(); $z->open($argv[1], ZipArchive::CREATE); $z->addFromString("helptext.txt", "text"); $z->close();' $web/lang-xx_XX.zip
$lang install $web/lang-xx_XX.xml > /dev/null 2>&1 || fail "Unraid's installer refused the language pack"
run; expect 'a fresh install checks nothing' "$status $out $(find /tmp/plugins -type f | wc -l)" '0 No plugin is selected: nothing was checked 0'; notified 'a fresh install'
expect 'a fresh install leaves its run for the page' "$(kept plugins)" '{"counts":{"updated":0,"not updated":0,"needs attention":0,"could not check":0},"lines":[],"ended":"No plugin is selected: nothing was checked"}'

# A new version waits the days the user set, counted from the run that first saw it when its number names a later day: the
# fixtures are dated 2099. A plugin that is not selected is left alone
release app 2099.02.01; release other 2099.02.01; pack 2099.02.01; S='{"selected": ["app.plg", "local.plg", "removed.plg", "lang-xx_XX.xml"], "delay": 3}'
run "$S"; says 'first sight' 'app.plg: waiting: version 2099.02.01 has waited 0 days of 3 days'
says 'a plugin without an address' 'local.plg: skipped, its .plg names no address to check for updates'
says 'a selected plugin that is gone' 'removed.plg: skipped, it is not an installed plugin'
says 'a language pack is no plugin to select' 'lang-xx_XX.xml: skipped, it is not an installed plugin'
unsaid 'a plugin that is not selected' other.plg; notified 'a wait is not news'
aged 69; file=$(stat -c %i $seen); run "$S"; says 'two days on' 'app.plg: waiting: version 2099.02.01 has waited 2 days of 3 days'
expect 'the record is written only when it changes' "$(stat -c %i $seen)" "$file"
# A daily run can start a little early, and a day can have 23 hours. The run names a plugin as Unraid's Markdown() shows its README
mkdir -p $docroot/plugins/app && echo '**Zed App** — the test plugin' > $docroot/plugins/app/README.md
aged 1; run "$S"; says 'after the wait' 'app.plg: updated: from 2099.01.01 to 2099.02.01'; told 'after the wait' '1 updated.' 'Updated<br>• Zed App: from 2099.01.01 to 2099.02.01'; notified 'after the wait' normal 'Plugins: 1 updated'
expect 'after the wait' "$status $(at app) $(at other) $(cat $seen)" '0 2099.02.01 2099.01.01 []'
expect 'the run left for the page' "$(kept plugins)" '{"counts":{"updated":1,"not updated":0,"needs attention":0,"could not check":0},"lines":["app.plg: updated: from 2099.01.01 to 2099.02.01"],"titles":{"app.plg":"Zed App"},"ended":"Plugins: 1 updated"}'
# A README Markdown() cannot render (a PCRE limit makes it throw), or no Markdown(), and a plugin is named by its folder, with no warning
title='foreach (["Lock", "Plugins"] as $c) require "$argv[1]/include/$c.php"; echo AutoUpdateNG\Plugins::title("app");'
expect "Markdown() fails: the folder's name" "$(php -d display_errors=1 -d error_reporting=-1 -d pcre.jit=0 -d pcre.backtrack_limit=1 -r "$title" $plugin 2>&1)" app
md=$docroot/webGui/include/MarkdownExtra.inc.php; mv $md $md.off
expect "no Markdown(): the folder's name" "$(php -d display_errors=1 -d error_reporting=-1 -r "$title" $plugin 2>&1)" app
mv $md.off $md; rm $docroot/plugins/app/README.md
expect "the run's log as it went, and as kept" "$(cat $live)|$(logged plugins)" "$(printf '%s\n' 'removed.plg: skipped, it is not an installed plugin' 'lang-xx_XX.xml: skipped, it is not an installed plugin' \
	'local.plg: skipped, its .plg names no address to check for updates' 'app.plg: updating from 2099.01.01 to 2099.02.01' 'app.plg: updated: from 2099.01.01 to 2099.02.01' 'Plugins: 1 updated')|$out"
# A record keeps the last 1,000 lines of a run. A live log that cannot be written is told, and the run goes on
run "{\"selected\": [$(seq -f '"gone%g.plg"' 1001 | paste -sd,)], \"delay\": 0}"
expect 'a long run keeps its last 1,000 lines' "$(grep -c '' <<< "$out")|$(logged plugins | head -1)|$(logged plugins | grep -c '')" '1002|gone3.plg: skipped, it is not an installed plugin|1000'
rm $live && mkdir $live; run; rmdir $live
expect 'a live log that cannot be written' "$status|$(logged plugins)" "0|$live could not be written: the Log tab shows this run once it ends
No plugin is selected: nothing was checked"

# A version that is no date waits the same days
have numbered 1.3.3; release numbered 1.3.4; S='{"selected": ["numbered.plg"], "delay": 3}'
run "$S"; says 'a version that is no date' 'numbered.plg: waiting: version 1.3.4 has waited 0 days of 3 days'; notified 'a version that is no date'
aged 72; run "$S"; says 'a version that is no date, after the wait' 'numbered.plg: updated: from 1.3.3 to 1.3.4'
notified 'a version that is no date, after the wait' normal 'Plugins: 1 updated'

# A version numbered by its day waits from the server's midnight that day. The zone is 12 hours off UTC, on the side where its date is not UTC's
zone=Etc/GMT-12; [ "$(date -u +%-H)" -lt 12 ] && zone=Etc/GMT+12
ln -sf /usr/share/zoneinfo/$zone /etc/localtime
ago() { TZ=$zone date -d "$1 days ago" +%Y.%m.%d; } # ago <days>: that day, as a version number names it
have dated 2000.01.01; D='{"selected": ["dated.plg"], "delay": 3}'
release dated "$(ago 3).2145"; run "$D"; says 'numbered three days ago' "dated.plg: updated: from 2000.01.01 to $(ago 3).2145"
notified 'numbered three days ago' normal 'Plugins: 1 updated'
release dated "$(ago 1)a1"; run "$D"; says 'numbered yesterday' "dated.plg: waiting: version $(ago 1)a1 has waited 1 day of 3 days"
# A run that saw it before that day counts from that run
aged 48; run "$D"; says 'seen before its day' "dated.plg: waiting: version $(ago 1)a1 has waited 2 days of 3 days"
aged 24; run "$D"; says 'seen three days ago' "dated.plg: updated: from $(ago 3).2145 to $(ago 1)a1"; notified 'seen three days ago' normal 'Plugins: 1 updated'
have odd 2000.01.01; release odd 2001.02.30; run '{"selected": ["odd.plg"], "delay": 3}'
says 'a day that does not exist' 'odd.plg: waiting: version 2001.02.30 has waited 0 days of 3 days'; notified 'a day that does not exist'
# A third digit after the day is a counter, not a day
have count 2000.01.01; release count 2001.02.101; run '{"selected": ["count.plg"], "delay": 3}'
says 'a counter after the day' 'count.plg: waiting: version 2001.02.101 has waited 0 days of 3 days'; notified 'a counter after the day'
# Its updates have waited since that day: a version for another Unraid numbered long ago is reported on the first run
have far 2000.01.01; release far 2026.1.5 'max="6.0"'; run '{"selected": ["far.plg"], "delay": 3}'
days=$(( ($(date +%s) - $(TZ=$zone date -d 2026-01-05 +%s)) / 86400 ))
says 'numbered long ago, for another Unraid' "far.plg: not updated: its updates have waited $days days: version 2026.1.5 is for Unraid 6.0 or older"
notified 'numbered long ago, for another Unraid' warning 'Plugins: 1 not updated'
ln -sf /usr/share/zoneinfo/Etc/UTC /etc/localtime
for p in dated odd count far; do $unraid remove $p.plg > /dev/null 2>&1 || fail "Unraid's remove of $p"; done

# No wait, every plugin: language packs too, our own plugin goes last, and the OS is never ours to update
have auto.update.ng 2099.01.01; have zz 2099.01.01; have unRAIDServer 2099.01.01
for p in auto.update.ng zz unRAIDServer; do release $p 2099.03.01; done
$unraid check unRAIDServer.plg > /dev/null || fail "Unraid's own check of the OS"
# Unraid's language update tests no Unraid version: neither does the run
sed -i 's|<TemplateURL>|<max>6.0</max><TemplateURL>|' $web/lang-xx_XX.xml
run '{"mode": "all", "delay": 0}'
expect 'the order of the updates' "$(grep -o '^[^:]*: updating' <<< "$out" | tr '\n' ' ')" 'other.plg: updating zz.plg: updating lang-xx_XX.xml: updating auto.update.ng.plg: updating '
expect 'every plugin' "$(at other) $(at zz) $(at auto.update.ng) $(at unRAIDServer) $(packed)" '2099.02.01 2099.03.01 2099.03.01 2099.01.01 2099.02.01'
told 'every plugin' 'All 4 updated.' 'Updated<br>• other: from 2099.01.01 to 2099.02.01<br>• zz: from 2099.01.01 to 2099.03.01<br>• lang-xx_XX.xml: from 2099.01.01 to 2099.02.01<br>• Auto Update NG: from 2099.01.01 to 2099.03.01'
unsaid 'the OS' unRAIDServer; notified 'every plugin' normal 'Plugins: 4 updated'

# A language pack waits its days too. Unraid installs one only from the file its check downloaded: a newer pack takes the place of the one that waits
A='{"mode": "all", "delay": 3}'
pack 2099.02.02; run "$A"; aged 48; pack 2099.02.03; run "$A"; says 'a newer pack' 'lang-xx_XX.xml: waiting: version 2099.02.03 has waited 0 days of 3 days'
aged 62; pack 2099.02.04; run "$A"; notified 'packs faster than the wait'; aged 36; run "$A"; notified 'six days without a pack' warning 'Plugins: 1 not updated'
says 'six days without a pack' 'lang-xx_XX.xml: not updated: its updates have waited 6 days: version 2099.02.04 has waited 1 day of 3 days: shorten the wait in the Auto Update NG settings, or update it under Tools > Language'
aged 36; run "$A"; says 'a pack after its wait' 'lang-xx_XX.xml: updated: from 2099.02.01 to 2099.02.04'; notified 'a pack after its wait' normal 'Plugins: 1 updated'

# A language pack whose update fails: Unraid has unlisted it by then, and its own boot command lists the old one again, or cannot
pack 2099.03.01 missing.zip; run '{"mode": "all", "delay": 0}'
why="version 2099.03.01 did not install: Unraid's installer said: missing.zip download failure (Invalid URL / Server error response)"
says 'a pack that fails' "lang-xx_XX.xml: not updated: $why"; notified 'a pack that fails' warning 'Plugins: 1 not updated'
expect 'the old pack is listed again' "$(packed)" 2099.02.04
mv $web/lang-xx_XX.xml /tmp/; run '{"mode": "all", "delay": 0}'; mv /tmp/lang-xx_XX.xml $web/
says 'a pack with no download' "lang-xx_XX.xml: could not check: Unraid's check got no usable .xml"; notified 'a pack with no download' warning 'Plugins: 1 could not check'
rm $web/lang-xx_XX.zip; run '{"mode": "all", "delay": 0}'
says 'a pack that cannot come back' "lang-xx_XX.xml: needs attention: version 2099.03.01 did not install, and Unraid no longer lists it: install it again under Tools > Language: ${why#*: }"
told 'a pack that cannot come back' '1 needs attention.' 'Needs attention<br>• lang-xx_XX.xml: version 2099.03.01 did not install, and Unraid no longer lists it: install it again under Tools > Language: check the Log tab'
notified 'a pack that cannot come back' alert 'Plugins: 1 needs attention'
run '{"mode": "all", "delay": 0}'; notified 'a pack Unraid no longer lists is not asked about'

# A process the install leaves running does not hold the run
release zz 2099.03.02 '' 'sleep 60 &gt; /dev/null &amp;'; SECONDS=0; run '{"selected": ["zz.plg"], "delay": 0}'
[ "$SECONDS" -lt 20 ] || fail 'the run waited for a process the install left running'
says 'a process the install left running' 'zz.plg: updated: from 2099.03.01 to 2099.03.02'; notified 'a process the install left running' normal 'Plugins: 1 updated'

# A failed install warns on every run
release app 2099.04.01 '' 'exit 1'
for n in first second; do
	run '{"selected": ["app.plg"], "delay": 0}'
	says "a failed install, $n run" "app.plg: not updated: version 2099.04.01 did not install: Unraid's installer said: run failed: '/bin/bash' returned 1"
	told "a failed install, $n run" '1 was not updated.' 'Not updated<br>• app: version 2099.04.01 did not install: check the Log tab'
	notified "a failed install, $n run" warning 'Plugins: 1 not updated'
done
expect 'a failed install' "$(at app)" 2099.02.01

# A version for another Unraid is skipped, and the run says so once after a day; the next one that fits installs
for limit in 'min="99.0":needs Unraid 99.0 or newer' 'max="6.0":is for Unraid 6.0 or older' 'Unraid="6.0":is for Unraid 6.0 or older'; do
	release app 2099.05.01 "${limit%%:*}"; run '{"selected": ["app.plg"], "delay": 0}'
	says "${limit%%:*}" "app.plg: skipped: version 2099.05.01 ${limit#*:}"; notified "${limit%%:*}"
done
mv /etc/unraid-version /etc/unraid-version.kept; release app 2099.05.01 'max="99.0"'; run '{"selected": ["app.plg"], "delay": 0}'
mv /etc/unraid-version.kept /etc/unraid-version; notified 'no Unraid version to compare with'
says 'no Unraid version to compare with' 'app.plg: skipped: version 2099.05.01 has Unraid version limits, and /etc/unraid-version cannot be read'
release app 2099.05.01 'Unraid="6.0"'
aged 30; run '{"selected": ["app.plg"], "delay": 0}'; notified 'a day without a version that fits' warning 'Plugins: 1 not updated'
says 'a day without a version that fits' 'app.plg: not updated: its updates have waited 1 day: version 2099.05.01 is for Unraid 6.0 or older'
run '{"selected": ["app.plg"], "delay": 0}'; notified 'a version that does not fit is reported once'
release app 2099.05.02; run '{"selected": ["app.plg"], "delay": 0}'; says 'a version that fits' 'app.plg: updated: from 2099.02.01 to 2099.05.02'
notified 'a version that fits' normal 'Plugins: 1 updated'

# A plugin that releases faster than the wait: each version installs once its own days are over, from the .plg kept while it was the newest
S='{"selected": ["app.plg", "other.plg"], "delay": 3}'
release app 2099.06.01; run "$S"; aged 48
release app 2099.06.02; run "$S"; says 'a newer version does not start the wait again' 'app.plg: waiting: version 2099.06.01 has waited 2 days of 3 days'; aged 24
release app 2099.06.03; run "$S"; says 'the version that has waited' 'app.plg: updated: from 2099.05.02 to 2099.06.01'; notified 'the version that has waited' normal 'Plugins: 1 updated'
expect 'the newer ones wait on, and Unraid still offers the newest' "$(at app) $($unraid version /tmp/plugins/app.plg) $(find $flash/waiting -type f | wc -l)" '2099.06.01 2099.06.03 2'

# Unraid's check gets nothing for a plugin, or a page that is no .plg: the run says so, and a waiting update is not forgotten
mv $web/app.plg /tmp/app.plg; cp $web/other.plg /tmp/other.plg; echo '<html>' > $web/other.plg
run "$S"; says 'no download' "app.plg: could not check: Unraid's check got no usable .plg"; told 'no download' '2 could not be checked.' "Could not check<br>• app: Unraid's check got no usable .plg<br>• other: Unraid's check got no usable .plg"; notified 'no download' warning 'Plugins: 2 could not check'
says 'a page that is no .plg' "other.plg: could not check: Unraid's check got no usable .plg"
expect 'no download leaves what is kept' "$(find $flash/waiting -type f | wc -l)" 2
mv /tmp/app.plg /tmp/other.plg $web/; aged 48; release app 2099.06.04 '' 'touch /tmp/ran-four'; packaged app four.txz
run "$S"; says 'the wait went on' 'app.plg: updated: from 2099.06.01 to 2099.06.02'; notified 'the wait went on' normal 'Plugins: 1 updated'

# A plugin that keeps up is not warned about, however long it has had an update waiting
aged 24; release app 2099.06.05; packaged app five.txz; run "$S"; says 'the next one' 'app.plg: updated: from 2099.06.02 to 2099.06.03'; notified 'the next one' normal 'Plugins: 1 updated'
aged 12; run "$S"; says 'seven days of releases' 'app.plg: waiting: version 2099.06.04 has waited 1 day of 3 days'; notified 'seven days of releases'

# An older version whose author took its files away: Unraid's own test of its downloads stops it before any of it runs.
# One warning when the updates have waited more than twice the wait, and no second one; the next version that has waited installs
rm $web/four.txz $web/five.txz; aged 44; release app 2099.06.06; run "$S"; fault='download failure: Invalid URL / Server error response'
says 'files that are gone' "app.plg: skipped: version 2099.06.04 did not pass Unraid's download test: four.txz $fault"; notified 'files that are gone'
expect 'files that are gone' "$(at app) $([ -e /tmp/ran-four ] || echo 'its install did not start')" '2099.06.03 its install did not start'
aged 66; run "$S"; advice='shorten the wait in the Auto Update NG settings, or update it on the Plugins page'
says 'six days of waiting' "app.plg: not updated: its updates have waited 6 days: version 2099.06.05 did not pass Unraid's download test: $advice: five.txz $fault"
told 'six days of waiting' '1 was not updated.' "Not updated<br>• app: its updates have waited 6 days: version 2099.06.05 did not pass Unraid's download test: $advice: check the Log tab"
notified 'six days of waiting' warning 'Plugins: 1 not updated'
# The warning comes once; a run the settings page cannot show says so, in its notification too
mkdir $flash/last-run-plugins.json.tmp; run "$S"; rmdir $flash/last-run-plugins.json.tmp; unkept="$flash/last-run-plugins.json could not be written, so the settings page does not show this run: check the flash drive"
says 'a last run that cannot be kept' "Auto Update NG: needs attention: $unkept"; told 'a last run that cannot be kept' '1 needs attention.' "Needs attention<br>• Auto Update NG: $unkept"
notified 'a last run that cannot be kept' alert 'Plugins: 1 needs attention'
aged 5; run "$S"; says 'the next version that has waited' 'app.plg: updated: from 2099.06.03 to 2099.06.06'; notified 'the next version that has waited' normal 'Plugins: 1 updated'

# A version its author took back during its wait is not installed
release app 2099.06.08; run "$S"; aged 48; release app 2099.06.07; run "$S"; aged 24; run "$S"
says 'a version taken back' 'app.plg: waiting: version 2099.06.07 has waited 1 day of 3 days'
aged 48; run "$S"; says 'the version that took its place' 'app.plg: updated: from 2099.06.06 to 2099.06.07'; notified 'the version that took its place' normal 'Plugins: 1 updated'

# An older version whose install fails is reported like any failed install, and Unraid adds a notification of its own
release app 2099.06.09 '' 'exit 1'; run "$S"; aged 48; release app 2099.06.10; run "$S"; aged 24; run "$S"
expect "Unraid's own notification" "$(grep -l 'Install error' /tmp/notifications/unread/*.notify | wc -l)" 1; grep -l 'Install error' /tmp/notifications/unread/*.notify | xargs rm
says 'an older version that fails' "app.plg: not updated: version 2099.06.09 did not install: Unraid's installer said: run failed: '/bin/bash' returned 1"
notified 'an older version that fails' warning 'Plugins: 1 not updated'; expect 'an older version that fails' "$(at app)" 2099.06.07
aged 48; run "$S"; says 'the newest after it' 'app.plg: updated: from 2099.06.07 to 2099.06.10'; notified 'the newest after it' normal 'Plugins: 1 updated'
expect 'nothing is kept once nothing waits' "$(cat $seen) $(find $flash/waiting -type f | wc -l)" '[] 0'

# A version its author publishes again under the same number while it waits: the kept .plg is the one published last
have re 2099.01.01; release re 2099.02.01; packaged re re-1.txz; R='{"selected": ["re.plg"], "delay": 3}'; run "$R"
release re 2099.02.01; packaged re re-2.txz; rm $web/re-1.txz; run "$R"; aged 72; release re 2099.02.02; run "$R"
says 'a version published again' 're.plg: updated: from 2099.01.01 to 2099.02.01'; notified 'a version published again' normal 'Plugins: 1 updated'

# A newer version installed by hand while an older one waits: a run does not go back to the older one once its days are over
have hand 2099.01.01; release hand 2099.02.01; H='{"selected": ["hand.plg"], "delay": 3}'; run "$H"; aged 72
have hand 2099.02.02; release hand 2099.02.03; run "$H"; says 'a newer version by hand' 'hand.plg: waiting: version 2099.02.03 has waited 0 days of 3 days'
notified 'a newer version by hand'; expect 'a newer version by hand' "$(at hand)" 2099.02.02

# The folder of kept versions cannot be written: the run says so, and a version with no .plg kept is passed over once a newer one is out
rm -rf $flash/waiting; touch $flash/waiting; release other 2099.07.01; run "$S"
says 'a version that cannot be kept' "Auto Update NG: needs attention: $flash/waiting cannot be written, so a version that waits is passed over once a newer one is out: check the flash drive"
notified 'a version that cannot be kept' alert 'Plugins: 1 needs attention'; aged 48; release other 2099.07.02; rm $flash/waiting
run "$S"; says 'a version that was not kept' 'other.plg: waiting: version 2099.07.02 has waited 0 days of 3 days'; notified 'a version that was not kept'

# A newer version whose file fails Unraid's validation: from Unraid 7.4.0 the run says why and keeps the wait; before, Unraid's check shows it up to date
have val 2099.01.01; release val 2099.02.01; V='{"selected": ["val.plg"], "delay": 3}'
run "$V"; says 'a newer version' 'val.plg: waiting: version 2099.02.01 has waited 0 days of 3 days'; broken val 2099.02.01; aged 24; run "$V"
if grep -q '\.invalid' $docroot/plugins/dynamix.plugin.manager/pre-hooks/pre_plugin_checks; then
	grep -q "^val.plg: could not check: Unraid's check refused version 2099.02.01: ." <<< "$out" || fail "a version that fails validation: $out"
	notified 'a version that fails validation' warning 'Plugins: 1 could not check'
	release val 2099.02.01; run "$V"; says 'the wait was kept' 'val.plg: waiting: version 2099.02.01 has waited 1 day of 3 days'
	# A newest version that Unraid's check refuses holds no older one: that one installs once it has waited. The refused one keeps its wait, and installs once the check takes it
	release val 2099.02.02; run "$V"; aged 24; broken val 2099.02.02; run "$V"
	says 'an older version, the newest refused' 'val.plg: waiting: version 2099.02.01 has waited 2 days of 3 days'
	grep -q "^val.plg: could not check: Unraid's check refused version 2099.02.02: ." <<< "$out" || fail "the newest refused: $out"
	notified 'the newest refused' warning 'Plugins: 1 could not check'
	# A check that gets no .plg leaves the refusal it wrote before: it holds nothing back, and starts nothing
	mv $web/val.plg /tmp/val.plg; aged 24; run "$V"; says 'a refusal left from before' "val.plg: could not check: Unraid's check got no usable .plg"
	notified 'a refusal left from before' warning 'Plugins: 1 could not check'; expect 'a refusal left from before' "$(at val)" 2099.01.01
	mv /tmp/val.plg $web/; run "$V"; says 'an older version that has waited' 'val.plg: updated: from 2099.01.01 to 2099.02.01'
	notified 'an older version that has waited' warning 'Plugins: 1 updated, 1 could not check'; expect 'an older version that has waited' "$(at val)" 2099.02.01
	aged 24; run "$V"; unsaid 'a refused version that has waited' 'val.plg: updat'; notified 'a refused version that has waited' warning 'Plugins: 1 could not check'
	grep -q "^val.plg: could not check: Unraid's check refused version 2099.02.02: ." <<< "$out" || fail "a refused version that has waited: $out"
	release val 2099.02.02; run "$V"; says 'the refused version kept its wait' 'val.plg: updated: from 2099.02.01 to 2099.02.02'
	notified 'the refused version kept its wait' normal 'Plugins: 1 updated'
	# A version refused when first seen starts no wait
	broken val 2099.02.03; run "$V"; expect 'a version refused when first seen' "$(cat $seen)" '[]'
	notified 'a version refused when first seen' warning 'Plugins: 1 could not check'
else
	unsaid 'Unraid shows it up to date' val.plg; notified 'Unraid shows it up to date'
fi

# The record cannot be written, cannot be read, or was written while the clock ran ahead
release other 2099.07.03; mkdir $seen.tmp; run "$S"; rmdir $seen.tmp
says 'a record that cannot be written' "Auto Update NG: needs attention: $seen cannot be written, so a plugin update's wait may start again on every run: check the flash drive"
notified 'a record that cannot be written' alert 'Plugins: 1 needs attention'
echo garbage > $seen; run "$S"; says 'a record that cannot be read' "$seen could not be read: every wait for a plugin update starts again"
aged -240; run "$S"; says 'a time ahead of the clock' 'other.plg: waiting: version 2099.07.03 has waited 0 days of 3 days'
expect 'the stretch start ahead of the clock' "$(php -n -r 'echo max(array_column(json_decode(file_get_contents($argv[1]), true), "since")) <= time() ? "pulled back" : "ahead";' $seen)" 'pulled back'
aged 71; run '{"selected": ["other.plg"], "delay": 3, "notify": false}'; says 'notifications off' 'other.plg: updated: from 2099.02.01 to 2099.07.03'; notified 'notifications off'
echo garbage > $seen; run "$S"; expect 'a record that cannot be read is replaced, with nothing waiting too' "$(cat $seen)" '[]'

# A wrong setting stops the run before Unraid's check, and the run says so. A wait is a year at most
release other 2099.07.04
for d in -1 366; do
	run "{\"selected\": [\"other.plg\"], \"delay\": $d}"; expect "a wait of $d days stops the run" "$status $(at other)" '1 2099.07.03'
	says "a wait of $d days" "Plugins: could not check: the run stopped: $flash/settings.json: plugins.delay has a value that is not allowed"
	notified "a wait of $d days" warning 'Plugins: 1 could not check'
done
run '{"selected": ["other.plg"], "delay": 365}'; says 'a wait of a year' 'other.plg: waiting: version 2099.07.04 has waited 0 days of 365 days'; notified 'a wait of a year'

# checkfails <script> <settings>: that check of Unraid's ends with an error: nothing is updated, and the run says so
checkfails() {
	chmod -x "$1"; run "$2"; chmod +x "$1"
	says "Unraid's ${1##*/} check fails" "Unraid's check for updates: could not check: it ended with an error, so nothing was updated"
	notified "Unraid's ${1##*/} check fails" warning 'Plugins: 1 could not check'; expect "Unraid's ${1##*/} check fails" "$(at other)" 2099.07.03
}
release other 2099.08.01; checkfails "$lang" '{"mode": "all", "delay": 0}'; checkfails "$unraid" '{"selected": ["other.plg"], "delay": 0}'

# A second start while a run is going ends at once
release other 2099.09.01 '' 'touch /tmp/installing; while [ ! -e /tmp/go ]; do sleep 0.1; done'
was=$(kept plugins); $plugin/scripts/update_plugins > /tmp/first-run 2>&1 & first=$!
for _ in $(seq 100); do [ -e /tmp/installing ] && break; sleep 0.1; done; [ -e /tmp/installing ] || fail 'the first run did not reach its install'
going='true|A run is going. Its lines so far:|other.plg: updating from 2099.07.03 to 2099.09.01'; expect 'the Log tab while a run goes' "$(tab)" "$going"
mv $live $live.away; expect 'the Log tab while a run goes and its live log cannot be read' "$(tab)" "true|A run is going. $live could not be read.|"; mv $live.away $live
out=$($plugin/scripts/update_plugins 2>&1); expect 'a second start' "$out" 'Plugins: another run is still going: this one ends'
expect 'a second start leaves the last run and the live log as they were' "$(kept plugins)|$(tab)" "$was|$going"
touch -d '2 hours ago' /var/run/auto.update.ng/update_plugins.pid
run '{"selected": ["other.plg"], "delay": 0}'; notified 'a start while a run has gone on for two hours' warning 'Plugins: 1 could not check'
says 'a start while a run has gone on for two hours' "Plugins: could not check: an earlier run started 120 minutes ago and is still going: an Unraid script it ran may be stuck"
expect 'a stuck report leaves the last run and the live log as they were' "$(kept plugins)|$(tab)" "$was|$going"
run '{"delay": -1}'; notified 'a stuck run and settings that cannot be read' warning 'Plugins: 1 could not check'
expect 'a stuck run and settings that cannot be read leave the last run and the live log as they were' "$status $(kept plugins)|$(tab)" "1 $was|$going"
touch /tmp/go; wait "$first"; grep -qx 'other.plg: updated: from 2099.07.03 to 2099.09.01' /tmp/first-run || fail "the first run: $(cat /tmp/first-run)"
when=$(date -u -d "@$(php -n -r 'echo json_decode(file_get_contents($argv[1]), true)["time"];' $flash/last-run-plugins.json)" '+%A %-d %B %Y, %H:%M')
expect 'the Log tab once the run has ended: the log it kept' "$(tab)" "false|The last run, on $when:|$(paste -sd'|' /tmp/first-run)"
notified 'the first run' normal 'Plugins: 1 updated'

# Never both: while Unraid lists ca.update.applications, a run checks nothing and says why. Once Unraid has removed it, runs go on
have ca.update.applications 2099.01.01; release other 2099.10.01; was="$(kept plugins)|$(cat $live)"
run '{"mode": "all", "delay": 0}'; expect 'the other plugin is installed' "$status $out $(at other)" '0 Plugins: Auto Update NG is paused: ca.update.applications is still installed, and only one of the two may run updates 2099.09.01'
expect 'a paused run leaves the last run and the live log as they were' "$(kept plugins)|$(cat $live)" "$was"; notified 'the other plugin is installed'
$unraid remove ca.update.applications.plg > /dev/null 2>&1 || fail "Unraid's removal of the other plugin"
run '{"selected": ["other.plg"], "delay": 0}'; says 'the other plugin is removed' 'other.plg: updated: from 2099.09.01 to 2099.10.01'; notified 'the other plugin is removed' normal 'Plugins: 1 updated'

clean
echo "Plugin run passed [Unraid $version]"
