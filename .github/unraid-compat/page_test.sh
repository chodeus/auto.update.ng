#!/bin/bash
# The settings page through Unraid's template.php on one Unraid version: each tab for the saved settings, last run, Docker
# settings, containers and plugins, then in a browser (jsdom) up to a save. Usage: page_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2015,SC2016  # each chain ends in fail, which exits; the single-quoted code is PHP's to expand
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
flash=/boot/config/plugins/auto.update.ng; state=/var/local/emhttp; web=http://127.0.0.1:8082
mkdir -p $flash && cron "$1" && cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'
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

# page [theme]: the settings page as Unraid serves it in that theme, with $cookie, into $html
cookie=
page() {
	printf '[display]\ntheme="%s"\n' "${1:-black}" > /boot/config/plugins/dynamix/dynamix.cfg
	html=$(curl -s -b "$cookie" -w '\n%{http_code}' $web/Settings/AutoUpdateNG) || fail 'no answer for the page'
	[ "${html##*$'\n'}" = 200 ] && grep -q '</html>' <<< "$html" || fail "the page: status ${html##*$'\n'}, or cut short"
	grep -qE "/webGui/styles/(themes/|default-)${1:-black}\.css" <<< "$html" || fail "the page is not in the theme ${1:-black}"
	! grep -q 'Error evaluating content' <<< "$html" || fail 'Unraid caught an error in the page'
}
# shown <xpath>...: what the page shows at each, as each node's text or value with | between them
shown() {
	php -n -r '$d = new DOMDocument(); @$d->loadHTML("<?xml encoding=\"UTF-8\">" . stream_get_contents(STDIN)); $x = new DOMXPath($d); $out = [];
		foreach (iterator_to_array($x->query("//*[@hidden][self::label or self::section or contains(@class, \"aung-row\")]")) as $n) $n->remove();
		foreach (array_slice($argv, 1) as $path) foreach (($found = $x->evaluate($path)) instanceof DOMNodeList ? $found : [$found] as $n) $out[] = trim(preg_replace("/\s+/", " ", $n->textContent ?? $n));
		echo implode("|", $out);' -- "$@" <<< "$html"
}
# chosen <form>: that tab's schedule, day, day of month, hour and minute, its cron line, its wait if it has one, its notifications when on, and what it updates
chosen() { shown "$1//select/option[@selected]/@value | $1//input[@name='cron' or @name='delay']/@value" "$1//input[@name='notify'][@checked]/@name" "$1//input[@name='mode'][@checked]/@value"; }
# policies: each container that shows a choice of its policy, with that policy's name
policies() { shown "$d//select[@name='policy']/@data-name | $d//select[@name='policy']/option[@selected]"; }
# listed <form>: that tab's list as its title and count, why it has no rows, and each row; switches <form> <attribute>: the rows whose switch has it
list="//section[starts-with(@class, 'aung-choices ')]"; listed() { shown "$1$list/h3 | $1$list/p[not(@hidden)] | $1$list//li"; }
# ran <form>: that tab's last run as its time, each count with the names it counts (its tile's popup), then the first names with trouble, or how its log ended.
# $lead/h2 is what a tab says it updates, and when
lead="//div[@class='aung-lead']"; ran() { local r="$1//div[@class='aung-run']"; shown "$1//div[@class='aung-last'] | $r//div[@class='aung-num'] | $r//li | $r/p"; }
switches() { shown "$1//li//input[@role='switch'][@name='selected'][@$2]/@value"; }
# row <form> <label>: what that tab shows beside the label
row() { shown "$1//div[@class='aung-row'][*[1][.='$2']]/*[2]"; }
# logtab: the Log tab as each area's title, what it says and its lines; ask <query>: what Log.php answers, and its status
logs="//section[@class='aung-log']"; logtab() { shown "$logs/h3 | $logs/p | $logs/pre"; }
ask() { curl -s -w ' %{http_code}' "$web/plugins/auto.update.ng/include/Log.php?$1"; }
d="//form[@data-area='docker']"; p="//form[@data-area='plugins']"; file=$flash/settings.json
# saved <Docker's settings> <the plugins' settings>: the settings file holds the defaults with these changes, and the page is read again
saved() {
	php -n -r 'require $argv[1]; $s = AutoUpdateNG\Settings::DEFAULTS; foreach (["docker", "plugins"] as $i => $a) $s[$a] = json_decode($argv[3 + $i], true) + $s[$a];
		file_put_contents($argv[2], json_encode($s));' $docroot/plugins/auto.update.ng/include/Settings.php $file "$@" || fail "saved $*"
	page
}
# browse <steps> [text...]: the page in a browser, and what the steps answer; browser.js has the names they use. held: the settings file as one line
browse() { node "$here/browser.js" $web/Settings/AutoUpdateNG "$@" || fail "the browser stopped in: $1"; }
held() { php -n -r 'echo json_encode(json_decode(file_get_contents($argv[1]), true));' $file; }

# A fresh install: both tabs with their defaults in each theme; then, in the last theme, nothing run yet and nothing to apply
for theme in black white azure gray; do
	page $theme
	expect "$theme: the tabs" "$(shown "//div[@class='tab']/label | //*[@role='tablist']//*[@role='tab']")" 'Plugins|Docker|Log'
	expect "$theme: Docker's defaults" "$(chosen "$d")" 'off|0|1|1|0||notify|selected'
	expect "$theme: the plugins' defaults" "$(chosen "$p")" 'off|0|1|0|30||3|notify|selected'
done
expect 'a fresh install: no schedule, no run, and no alert' "$(shown "//section[@class='aung-summary'] | //form/p")" \
	'Last run None yet Plugin updates are off. Pick a schedule below to turn them on. Your plugin choices are kept.|Last run None yet Docker updates are off. Pick a schedule below to turn them on. Your container choices are kept.'
expect 'a fresh install: no run in the Log tab' "$(logtab)" 'Plugins|No run yet.||Docker|No run yet.|'
for f in "$d" "$p"; do expect "Apply is off and Done is there: $f" "$(shown "count($f//button[.='Apply'][@disabled]) + count($f//input[@value='Done'])")" 2; done
# jsdom keeps no history: a browser's Back and Firefox's reload refill a form's controls unless autocomplete is off (Chrome, seen)
expect 'no browser puts unsaved values back' "$(shown "count(//form[@class='aung'][@autocomplete='off'])")" 2
# jsdom runs the page's script once it has read the whole page; a browser runs it where it stands, so it must follow both tabs
expect "the page's script follows both tabs" "$(shown "count(//script[contains(@src, '/auto.update.ng/javascript/settings.js')]/preceding::form[@class='aung'])")" 2
expect "Docker's own rows" "$(row "$d" 'Stop timeout')|$(row "$d" 'Before the run')|$(row "$d" 'After the run')" "10 seconds (Unraid's Docker setting)|No script|No script"
side="//div[@class='aung-columns']/section/h3"
expect "each tab's sections: the plugins tab has no scripts" "$(shown "$p$side | $d$side")" 'Schedule|Options|Schedule|Options|Scripts'
expect "the plugins tab has none of Docker's rows" "$(shown "count($p//div[@class='aung-row'][*[1][.='Stop timeout' or .='Before the run' or .='After the run']])")" 0
expect 'the wait takes what a save takes' "$(shown "$p//input[@name='delay']/@min | $p//input[@name='delay']/@max")" '0|365'
# The sheet lays a row out as two things side by side: a third would start a line of its own
expect 'every row is a label with text and one value' "$(shown "count(//form//div[@class='aung-row'][count(*[not(self::blockquote)]) != 2 or normalize-space(*[1]) = ''])")" 0
sheet=$(shown "//link[contains(@href, '/auto.update.ng/')]/@href")
for named in "$(sed -n 's/^<PLUGIN .* icon="\([^"]*\)".*/\1/p' "$here/../../auto.update.ng.plg")" "$(sed -n 's/^Icon="\(.*\)"$/\1/p' $docroot/plugins/auto.update.ng/AutoUpdateNG.page)"; do
	expect "the plugin's icon, where Unraid looks for it" "$named $(curl -s -o /dev/null -w '%{http_code} %{content_type}' $web/plugins/auto.update.ng/images/"$named")" 'auto.update.ng.png 200 image/png'
done
expect "Unraid links the page's stylesheet, and serves it" "${sheet%%\?*} $(curl -s -o /dev/null -w '%{http_code} %{content_type}' "$web$sheet")" '/plugins/auto.update.ng/sheets/AutoUpdateNGDocker.css 200 text/css; charset=UTF-8'
expect 'a fresh install: nothing to list' "$(listed "$d") $(listed "$p")" 'Containers 0 of 0 selected Plugins 0 of 0 selected'

# What is saved is what each tab shows
saved '{"schedule": "weekly", "hour": 4, "minute": 5, "weekday": 3, "day": 28, "cron": "*/30 0-6 * * 1-5", "mode": "all", "notify": false}' \
	'{"schedule": "custom", "hour": 23, "minute": 59, "weekday": 6, "day": 15, "cron": "5 4 * * 0", "delay": 0}'
expect 'saved settings: Docker' "$(chosen "$d")" 'weekly|3|28|4|5|*/30 0-6 * * 1-5|all'
expect 'saved settings: plugins' "$(chosen "$p")" 'custom|6|15|23|59|5 4 * * 0|0|notify|selected'
expect 'a weekly schedule and a cron line' "$(shown "$lead/h2 | $lead/p")" 'Updates 0 of 0 plugins on the cron line 5 4 * * 0, with no wait.|Auto Update NG goes last when it is updated.|Updates 0 of 0 containers every Wednesday at 04:05.|One container at a time. A stopped container stays stopped.'
saved '{"schedule": "daily"}' '{"schedule": "monthly", "day": 28}'
expect 'a daily and a monthly schedule' "$(shown "$lead/h2")" 'Updates 0 of 0 plugins on day 28 of each month at 00:30, after a 3 day wait.|Updates 0 of 0 containers every day at 01:00.'

# A settings file that cannot be used: each tab says why, and shows the defaults
echo '{"docker": {"hour": 24}}' > $file; page
alert="$file: docker.hour has a value that is not allowed. This page shows the defaults: Apply saves what it shows over that file."
expect 'settings that cannot be used, and so no schedule to tell' "$(shown "//form/p[1]")" "$alert|$alert"
expect 'settings that cannot be used: no schedule is told' "$(shown "//section[@class='aung-summary']")" 'Last run None yet|Last run None yet'
expect 'settings that cannot be used: the defaults' "$(chosen "$d") $(chosen "$p")" 'off|0|1|1|0||notify|selected off|0|1|0|30||3|notify|selected'
rm $file

# Each area's last run as its record tells it; what a run wrote is shown as text
cat > $flash/last-run-docker.json <<'JSON'
{"time": 1796778000, "counts": {"updated": 2, "not updated": 0, "needs attention": 1, "could not check": 0},
 "lines": ["web: updated", "db: updated", "<b>x</b> & \"y\": needs attention: it is gone"], "ended": "Docker: 2 updated, 1 needs attention <i>"}
JSON
echo '{"time": "yesterday"}' > $flash/last-run-plugins.json; page
expect 'the last Docker run' "$(ran "$d")" 'Last run Wednesday 9 December 2026, 01:00|2 Updated|web|db|0 Not updated|1 Needs attention|<b>x</b> & "y" It is gone|0 Could not check|<b>x</b> & "y": it is gone'
expect 'the names with trouble carry the colour of their outcome' "$(shown "$d//div[@class='aung-run']/p/@class")" aung-alert
alert="//div[@class='aung-tile aung-alert']"
expect 'what needs attention stands out' "$(shown "$d$alert/div[@class='aung-num'] | $d$alert//li")" '1 Needs attention|<b>x</b> & "y" It is gone'
expect 'a tile of none steps back' "$(shown "$d//div[starts-with(@class, 'aung-tile ')]/@class")" 'aung-tile aung-good|aung-tile aung-zero|aung-tile aung-alert|aung-tile aung-zero'
expect 'a record that cannot be read' "$(ran "$p")" "Last run $flash/last-run-plugins.json could not be read"
expect 'the Log tab: a record that cannot be read, and one with no log' "$(logtab)" "Plugins|$flash/last-run-plugins.json could not be read.||Docker|The last run, on Wednesday 9 December 2026, 01:00, kept no log.|"
for bad in 'not json' '"counts": 1, "lines": [], "ended": ""' '"counts": {}, "lines": "x", "ended": ""' '"counts": {}, "lines": [], "ended": 5'; do
	[ "$bad" = 'not json' ] && echo "$bad" > $flash/last-run-plugins.json || echo "{\"time\": 1796778000, $bad}" > $flash/last-run-plugins.json
	page; expect "a record that cannot be read: $bad" "$(ran "$p")" "Last run $flash/last-run-plugins.json could not be read"
done
echo '{"time": 1796778000, "counts": {"updated": 0, "not updated": 0, "needs attention": 0, "could not check": 0}, "lines": [], "ended": "Docker is not running: nothing was checked"}' > $flash/last-run-docker.json
page; expect 'a run with no outcome' "$(ran "$d")|$(shown "count($d//*[@class='aung-alert'])")" 'Last run Wednesday 9 December 2026, 01:00|0 Updated|0 Not updated|0 Needs attention|0 Could not check|Its log ended with: Docker is not running: nothing was checked|0'
# The panel tells the first three names with trouble, the worst first
echo '{"time": 1796778000, "counts": {"not updated": 2, "needs attention": 1, "could not check": 2}, "lines": ["a: could not check", "b: not updated: it is paused", "c: could not check: no answer", "d: not updated: it is gone", "e: needs attention: it failed"], "ended": "x"}' > $flash/last-run-docker.json
page; expect 'more trouble than the panel tells' "$(shown "$d//div[@class='aung-run']/p")" 'e: it failed|b: it is paused|d: it is gone|and 2 more'
# The log a run kept, a line each and as text, in the tab and from Log.php; Log.php answers only for an area it knows
echo '{"time": 1796778000, "log": ["pulling <b>x</b>", 5, "Docker: nothing to report"]}' > $flash/last-run-docker.json; page; dl="${logs}[@data-area='docker']/pre"; nl=$'\n'
expect 'the Log tab: the log a run kept' "$(shown "${logs}[@data-area='docker']/p | $dl" "count($logs//b)" "string-length($dl) - string-length(translate($dl, '$nl', ''))")" \
	'The last run, on Wednesday 9 December 2026, 01:00:|pulling <b>x</b> Docker: nothing to report|0|1'
expect 'Log.php: the log a run kept' "$(ask area=docker)" '{"running":false,"said":"The last run, on Wednesday 9 December 2026, 01:00:","lines":["pulling <b>x<\/b>","Docker: nothing to report"]} 200'
expect 'Log.php: an area it does not know' "$(ask area=x)|$(ask 'area[]=docker')|$(ask '')" ' 400| 400| 400'

# The Docker run's own scripts, and Unraid's stop timeout as its Docker settings hold it
mkdir -p $flash/hooks && echo true > $flash/hooks/after-all
for t in '30:30 seconds' '1:1 second' ':not set'; do
	printf 'DOCKER_ENABLED="yes"\nDOCKER_TIMEOUT="%s"\n' "${t%%:*}" > /boot/config/docker.cfg; page
	expect "a stop timeout of '${t%%:*}'" "$(row "$d" 'Stop timeout')" "${t#*:} (Unraid's Docker setting)"
done
expect 'the scripts' "$(row "$d" 'Before the run')|$(row "$d" 'After the run')" "No script|$flash/hooks/after-all"

# Docker's containers by name, those no run can update after the rest: each of them says why, Unraid's status beside it; a selected name Docker lacks has no row. What a label or the settings file names is shown as text
T=registry.test/app; image $T/web:latest web1; managed first $T/web:latest; start first; engine POST /containers/first/pause >/dev/null
managed second $T/web:latest; managed rider $T/web:latest container:first; managed lost $T/web:latest; rm $templates/my-lost.xml
filter="$d//input[contains(@class, 'aung-filter')]"; page
expect 'no Compose container: no stacks, and what the filter looks in' "$(shown "$filter/@placeholder | $filter/@aria-label" "count($d//div[@class='aung-stacks'])")" 'Filter by name or image|Filter by name or image|0'
docker run -d --name=api -l net.unraid.docker.managed=composeman -l 'com.docker.compose.project=<b>stack</b>' $T/web:latest >/dev/null && docker create --name=plain $T/web:latest >/dev/null || fail 'no container of another tool'
mkdir -p $flash/hooks/before $flash/hooks/after && echo true > $flash/hooks/before/second && echo true > $flash/hooks/after/second
not="Not updated here: Unraid's Docker manager did not make it"
saved '{"selected": ["second", "api", "<i>gone</i>"]}' '{"selected": ["app.plg", "old.plg"]}'
# The last run's word on a row, how long ago and in the colour of its outcome; a name it has no row for is left out
two=$(( $(date +%s) - 7200 )); echo '{"time": '$two', "counts": {}, "lines": ["second: updated", "first: not updated: it is paused", "lost: needs attention: it failed", "plain: could not check: pull failed: check the Log tab", "<i>gone</i>: updated", "rider"], "ended": ""}' > $flash/last-run-docker.json; page
# A card: its name, state and Unraid's status; then its popup: the name again, its facts, its notes and the last run's word
facts="Image: $T/web:latest Managed by:"
expect 'the containers' "$(listed "$d")" "Containers 1 of 6 selected|first paused not available first $facts Unraid template Status: not available Last run Not updated, 2 hours ago: it is paused|rider stopped not available rider $facts Unraid template Status: not available Uses the network of first.|second stopped not available second $facts Unraid template Status: not available Own script before its update. Own script after its update. Last run Updated, 2 hours ago|lost stopped not available lost $facts Unraid template Status: not available Not updated here: Unraid has no template for it. Last run Needs attention, 2 hours ago: it failed|plain stopped 3rd Party plain $facts 3rd party Status: 3rd Party $not. Last run Could not check, 2 hours ago: pull failed: check the Log tab|api started Compose api $facts Compose (<b>stack</b>) Status: Compose $not (Compose project <b>stack</b>)."
expect 'the colour of each result' "$(shown "$d//li//p[starts-with(@class, 'aung-result')]/@class")" 'aung-result aung-warn|aung-result aung-good|aung-result aung-alert|aung-result aung-warn'
expect 'an Unraid template, the usual manager, is named in Compact alone' "$(shown "$d//dd[@class='aung-compact-only'][preceding-sibling::dt[1]='Managed by:']")" 'Unraid template|Unraid template|Unraid template|Unraid template'
flags="//li//span[starts-with(@class, 'aung-flag ')]"; sign() { sed 's/aung-flag aung-compact-only aung-//g'; }
# In Compact: the last run's trouble, else a note that asks for something (here a selected container no run can update), else a note
expect 'the sign of each card' "$(shown "$d$flags/@class" | sign)" 'warn|info|info|alert|warn|warn'
# How long ago: minutes, then hours, then days by the server's calendar
was=$(cat $flash/last-run-docker.json)
for t in "$(( $(date +%s) - 300 ))|5 minutes ago" "$(date -d 'yesterday 00:00' +%s)|yesterday" "$(date -d "$(date -d '3 days ago' +%F) 00:00" +%s)|3 days ago"; do
	echo '{"time": '"${t%%|*}"', "counts": {}, "lines": ["second: updated"], "ended": ""}' > $flash/last-run-docker.json; page
	expect "a result ${t#*|}" "$(shown "$d//li[.//input/@value='second']//p[starts-with(@class, 'aung-result')]")" "Last run Updated, ${t#*|}"
done
echo "$was" > $flash/last-run-docker.json; page
expect "the tiles' popups: each name with its card's picture, a gap for one with no card" "$(shown "$d//div[@class='aung-tpop']//li/img/@src | $d//div[@class='aung-tpop']//li/span/@class")" \
	'/plugins/dynamix.docker.manager/images/question.png|aung-pic aung-nopic|/plugins/dynamix.docker.manager/images/question.png|/plugins/dynamix.docker.manager/images/question.png|/plugins/dynamix.docker.manager/images/question.png'
expect 'the selected containers are on' "$(switches "$d" checked) $(switches "$d" data-chosen)" 'second|api second|api'
expect 'a switch is off for what cannot be updated and is not selected' "$(switches "$d" disabled) $(shown "$d//li[@class='aung-not']//input/@value")" 'lost|plain lost|plain|api'
expect "a state has the icon Unraid's Docker page draws, and missing none" "$(shown "$d//span[@class='aung-state']/i/@class")" \
	'fa fa-pause paused orange-text|fa fa-square stopped red-text|fa fa-square stopped red-text|fa fa-square stopped red-text|fa fa-square stopped red-text|fa fa-play started green-text'
expect "each switch says what it updates; Unraid's generic picture where it has none" "$(shown "$d//li//input/@aria-label" "count($d//li/span[@class='aung-picbox']/img[@src='/plugins/dynamix.docker.manager/images/question.png'])")" 'Update first|Update rider|Update second|Update lost|Update plain|Update api|6'
# Unraid's flag for the image, read again once Unraid's cache of it is gone, and the icon Unraid cached for a container
row="$d//li[.//input/@value='second']"; info=$docroot/state/plugins/dynamix.docker.manager; mkdir -p $info/images && : > $info/images/second-icon.png
sed -i 's#</Network>#</Network><Icon>http://example.test/second.png</Icon>#' $templates/my-second.xml
flagged() { printf '{"%s": {"local": "sha256:1", "remote": "%s"}}' "$T/web:latest" "$1" > /var/lib/docker/unraid-update-status.json; rm -f $info/docker.json; page; }
side="$row//span[@class='aung-side']"; flagged sha256:2
expect "Unraid's flag: update ready, as the link that applies Unraid's update" "$(shown "$side | $side/a/@class | $side/a/i/@class | $side/a/@data-name")" 'update ready update ready|exec aung-apply aung-compact-only|second|fa fa-cloud-download fa-fw'
expect "the card's details offer the same update" "$(shown "$row//a[contains(@class, 'aung-pop-update')] | $row//a[contains(@class, 'aung-pop-update')]/@data-name")" 'Update now|second'
lost="$d//li[.//input/@value='lost']//span[@class='aung-side']"
expect "update ready with no apply update where Unraid's update cannot run: no template" "$(shown "$lost" "count($lost/a)")" 'update ready|0'
# Update now opens the log's window and sends the container's name, with no question first; with unsaved changes it asks to apply them. The real run is below
calls='const calls = []; window.swal("open"); window.swal = (o, then) => { calls.push(o.title + " / " + (o.text.includes("aung-log") ? "(its log)" : o.text)); then?.(true); }; window.swal.disableButtons = window.swal.enableButtons = () => {};
	window.$.post = (url, sent) => { calls.push(url.split("/").pop() + " " + sent.names.join("|")); return window.$.Deferred(); }; window.openPlugin = (...a) => calls.push("openPlugin " + a.join(" | "));
	const made = async n => { for (let tries = 0; tries < 200 && calls.length < n; tries++) await pause(50); return calls.join(" / "); };'
expect 'apply update' "$(browse "$calls"' const link = d.querySelector(".aung-apply[data-name=second]"); link.click(); set(d, "hour", "5"); link.click(); return calls.join(" / ")')" \
	'Update container: second / (its log) / UpdateNow.php second / Unsaved changes / Apply or undo them first: an update reloads this page.'
# Update all takes the cards that are on and have an Update now button: here one of three, then as the switches change, and none with none on
all='const button = form => form.querySelector(".aung-update-all"); const all = form => calls.push(button(form).hidden ? "no button" : button(form).textContent.trim());'
expect 'update all: only what is on' "$(browse "$calls$all"' all(d); button(d).click(); flip(d, "first"); all(d); button(d).click(); flip(d, "first"); flip(d, "second"); all(d); set(d, "mode", "all"); all(d); return calls.join(" / ")')" \
	'Update all (1) / Update container: second / (its log) / UpdateNow.php second / Update all (2) / Unsaved changes / Apply or undo them first: an update reloads this page. / no button / Update all (3)'
saved '{"mode": "all"}' '{}'
expect 'update all: several containers in one run' "$(browse "$calls$all"' button(d).click(); return calls.join(" / ")')" \
	'Update 3 containers / (its log) / UpdateNow.php first|rider|second'
expect 'update all: only what the filter shows' "$(browse "$calls$all"' for (const text of ["second", "zz", ""]) { find(d, text); all(d); if (text === "second") button(d).click(); } return calls.join(" / ")')" \
	'Update all (1) / Update container: second / (its log) / UpdateNow.php second / no button / Update all (3)'
saved '{"selected": ["second", "api", "<i>gone</i>"]}' '{"selected": ["app.plg", "old.plg"]}'
flagged sha256:1
expect "Unraid's flag: up-to-date, with no apply update" "$(shown "$side | $side/span/@class | $side/span/i/@class" "count($side/a)")" 'up-to-date|green-text|fa fa-check fa-fw|0'
expect "the icon Unraid cached" "$(shown "$row/span[@class='aung-picbox']/img/@src")" /state/plugins/dynamix.docker.manager/images/second-icon.png
rm /var/lib/docker/unraid-update-status.json $info/images/second-icon.png $info/docker.json; sed -i 's#<Icon>[^<]*</Icon>##' $templates/my-second.xml; page
# A Repository that pins the image to a digest: no update can change the container, and its row says so
pin=$(engine GET "/images/$T/web:latest/json" | grep -o '@sha256:[0-9a-f]*' | head -1); managed pinned "$T/web:latest$pin"; page
expect 'a pinned container' "$(shown "$d$list//li/div[@class='aung-pop'][starts-with(normalize-space(.), 'pinned ')]") $(switches "$d" disabled)" \
	"pinned Image: $T/web:${pin#@sha256:} Managed by: Unraid template Status: not available Not updated here: its Repository pins the image to a digest. lost|pinned|plain"
engine DELETE '/containers/pinned?force=1' >/dev/null; rm $templates/my-pinned.xml
# Compose containers follow the rest, a part for each stack: projects by name, one named by digits too. The filter finds a project's name too, and takes out a stack with none of its cards left
stacks="$d$list//div[@class='aung-stacks']"; titles() { shown "$stacks/h4 | $stacks/div/h5 | $stacks//li//strong"; }
for c in 'web2 media' 'db Media' 'worker 10' 'cache 9'; do docker create --name="${c% *}" -l net.unraid.docker.managed=composeman -l "com.docker.compose.project=${c#* }" $T/web:latest >/dev/null || fail "no container $c"; done; page
where='Not updated here: update them where you manage them'
expect 'the Compose stacks' "$(titles)" "Compose stacks $where|9 1 container|cache|10 1 container|worker|<b>stack</b> 1 container|api|Media 1 container|db|media 1 container|web2"
expect 'the filter names the stacks it looks in' "$(shown "$filter/@placeholder | $filter/@aria-label")" 'Filter by name, image or stack|Filter by name, image or stack'
left='const left = () => shown(d) + " in " + [...d.querySelectorAll(".aung-stack:not([hidden]) h5")].map(h => h.firstChild.data.trim()) + " " + d.querySelector(".aung-stacks").hidden;'
expect 'the filter and the stacks' "$(browse "$left"'const out = []; for (const text of ["media", "web2", "second", ""]) { find(d, text); out.push(left()); } return out.join(" / ")')" \
	'db|web2 in Media,media false / web2 in media false / second in  true / first|rider|second|lost|plain|cache|worker|api|db|web2 in 9,10,<b>stack</b>,Media,media false'
for c in web2 db worker cache; do engine DELETE "/containers/$c?force=1" >/dev/null; done; page
expect 'plugins have no stacks' "$(shown "count($p//div[@class='aung-stacks'])")" 0
# Every plugin Unraid lists, in A to Z order of its title, those no run can update after the rest, the OS and the language packs left out: its picture, title, .plg, version and Unraid's status;
# one with no address to check; each version that waits and is newer than the installed one, on a plugin a run updates; a selected plugin that is not installed
mkdir -p /var/log/plugins /tmp/plugins && for n in app.plg auto.update.ng.plg 'a<b>c.plg' local9.plg Local10.plg new.plg unRAIDServer.plg lang-xx_XX.xml; do ln -s "/boot/config/plugins/$n" "/var/log/plugins/$n" || fail 'no plugin'; done
plg() { echo "<?xml version=\"1.0\"?><PLUGIN $2/>" > "$1"; }
plg /boot/config/plugins/app.plg 'name="app" version="2026.01.01" icon="wrench" pluginURL="http://example.test/app.plg"'
plg /tmp/plugins/app.plg 'name="app" version="2026.02.05"'
plg /boot/config/plugins/auto.update.ng.plg 'name="auto.update.ng" version="2026.12.12.1" icon="pic.png" pluginURL="http://example.test/aung.plg"'
plg /tmp/plugins/aung.plg 'name="auto.update.ng" version="2026.12.12.1"'
plg '/boot/config/plugins/a<b>c.plg' 'name="a&lt;b&gt;c" version="1" icon="gone.png" support="javascript:alert(1)" pluginURL="http://example.test/x.plg"'
plg /boot/config/plugins/local9.plg 'name="local9" version="1"'
plg /boot/config/plugins/Local10.plg 'name="Local10" icon="icon-hardware"'
plg /boot/config/plugins/new.plg 'name="new" version="1" author="Ann &amp; Bo" support="https://example.test/new" pluginURL="http://example.test/new.plg"'
plg /tmp/plugins/new.plg 'name="new" version="2" max="6.12.0"'
plg /boot/config/plugins/unRAIDServer.plg 'name="unRAIDServer" version="1" pluginURL="http://example.test/os.plg"'
mkdir -p $docroot/plugins/app $docroot/plugins/local9 $docroot/plugins/auto.update.ng/images && echo '**Zed App**' > $docroot/plugins/app/README.md
: > $docroot/plugins/local9/local9.png; : > $docroot/plugins/auto.update.ng/images/pic.png
soon=$(php -r 'echo strtotime("today 12:00") - 86400 + 7200;')
echo '{"app.plg": {"waiting": [{"version": "2025.12.31", "seen": 1796778000}, {"version": "2026.01.01", "seen": 1796778000}, {"version": "2026.02.02", "seen": 1796778000}, {"version": "2026.02.05", "seen": 1796864400}, {"version": "beta2", "seen": '"$soon"'}], "since": 1796778000, "warned": false}, "a<b>c.plg": {"waiting": [{"version": 7, "seen": 1796778000}, {"version": "beta2", "seen": '"$soon"'}]}}' > "$flash/plugins-seen.json"
# The last run shows each plugin by its title, kept with the run; a title that is not text leaves the file name
two=$(( $(date +%s) - 7200 )); echo '{"time": '$two', "counts": {"updated": 1, "not updated": 1}, "lines": ["app.plg: not updated: version 2026.02.05 did not install: check the Log tab", "gone.plg: updated"], "titles": {"app.plg": "Zed App", "gone.plg": 5}, "ended": "Plugins: 1 updated, 1 not updated"}' > $flash/last-run-plugins.json; page
expect 'the last plugin run, by title' "$(ran "$p")" "Last run $(date -d "@$two" '+%A %-d %B %Y, %H:%M')|1 Updated|gone.plg|1 Not updated|Zed App Version 2026.02.05 did not install: check the Log tab|0 Needs attention|0 Could not check|Zed App: version 2026.02.05 did not install: check the Log tab"
# A card: its title, version and Unraid's status; then its popup: the title again, its README's description, its facts, Update now
# when an update is ready, its notes and the last run's word
expect 'the plugins' "$(listed "$p")" 'Plugins 1 of 6 selected|a<b>c 1 not available a<b>c File: a<b>c.plg Version: 1 Status: not available|Auto Update NG 2026.12.12.1 up-to-date Auto Update NG Scheduled updates for Docker containers and plugins. File: auto.update.ng.plg Version: 2026.12.12.1 Status: up-to-date Goes last when it is updated.|new 1 update incompatible new File: new.plg Author: Ann & Bo Version: 1 Status: update incompatible Support thread|Zed App 2026.01.01 update ready update ready Zed App File: app.plg Version: 2026.01.01 Status: update ready Update now Version 2026.02.02 waits: due at the next run. Version 2026.02.05 waits: due at the next run. Version beta2 waits: due in 2 days. Last run Not updated, 2 hours ago: version 2026.02.05 did not install: check the Log tab|local9 1 not available local9 File: local9.plg Version: 1 Status: not available Not updated here: its .plg names no address to check for updates.|Local10 unknown not available Local10 File: Local10.plg Version: unknown Status: not available Not updated here: its .plg names no address to check for updates.'
expect 'only a web address is a support link' "$(shown "$p//a[@class='aung-pop-link']/@href")" https://example.test/new
expect 'the sign of each plugin' "$(shown "$p$flags/@class" | sign)" 'info|warn|info|info'
# Unraid 7.4's check refused a newer version: its flag says so, and that version waits for no run
echo '{"version": "2026.02.05", "summary": "no space"}' > /tmp/plugins/app.plg.invalid; page
expect "a version Unraid's check refused" "$(shown "$p//li[.//input/@value='app.plg']")" "Zed App 2026.01.01 update validation failed Zed App File: app.plg Version: 2026.01.01 Status: update validation failed Version 2026.02.02 waits: due at the next run. Version 2026.02.05 waits: Unraid's check refused it. Version beta2 waits: due in 2 days. Last run Not updated, 2 hours ago: version 2026.02.05 did not install: check the Log tab"
expect 'the refused version asks for something' "$(shown "$p//li[.//input/@value='app.plg']//p[starts-with(@class, 'aung-note')]/@class")" 'aung-note aung-info|aung-note aung-warn|aung-note aung-info'
rm /tmp/plugins/app.plg.invalid; page
expect 'apply update of a plugin' "$(browse "$calls"' p.querySelector(".aung-apply").click(); return made(2)')" \
	'Starting the update / Update plugin: Zed App / openPlugin plugin update app.plg | Update plugin: Zed App | app:update | refresh'
# Unraid's openPlugin opens no window when Unraid starts nothing (here: its own, with a server that answers so): the page says it. A window it opens stays
expect 'apply update of a plugin: Unraid starts nothing' "$(browse 'window.$.post = (url, sent, done) => { done("0"); return window.$.Deferred(); }; p.querySelector(".aung-apply").click(); await told("Unraid did not"); return dialog()')" \
	'Not started / Unraid did not start this update. It may still be running another plugin update: try again once that has ended.'
expect "apply update of a plugin: a double click, and Unraid's window stays" "$(browse 'window.openPlugin = (command, title) => window.swal({title, text: "its log"}); await twice(p.querySelector(".aung-apply")); const out = [dialog(), showing()];
	await pause(7000); return out.concat(dialog(), showing()).join(" / ")')" 'Starting the update / Update plugin: Zed App / true / Update plugin: Zed App / its log / true'
# The new version's alert, from the .plg Unraid's check downloaded, comes first as text: Proceed runs the update, once for a double click, and Cancel does not
echo '<?xml version="1.0"?><PLUGIN name="app" version="2026.02.05"><ALERT><![CDATA[ Back up <b>first</b>. ]]></ALERT></PLUGIN>' > /tmp/plugins/app.plg
expect "apply update of a plugin: the new version's alert first" "$(browse "$calls"' p.querySelector(".aung-apply").click(); return made(3)')" \
	'Alert Message / <pre class="aung-alert">Back up &lt;b&gt;first&lt;/b&gt;.</pre> / Starting the update / Update plugin: Zed App / openPlugin plugin update app.plg | Update plugin: Zed App | app:update | refresh'
expect "apply update of a plugin: Proceed, a double click" "$(browse 'const calls = []; window.openPlugin = command => calls.push(command); p.querySelector(".aung-apply").click(); await confirm(); await confirm(); await pause(3000);
	return calls.concat(dialog(), showing()).join(" / ")')" 'plugin update app.plg / Starting the update / Update plugin: Zed App / true'
expect "apply update of a plugin: its alert cancelled" "$(browse "$calls"' const ask = window.swal; window.swal = (o, then) => ask(o, o.title === "Alert Message" ? () => then(false) : then); p.querySelector(".aung-apply").click(); return made(1)')" \
	'Alert Message / <pre class="aung-alert">Back up &lt;b&gt;first&lt;/b&gt;.</pre>'
# While the scheduled run goes, neither starts beside it: looked at after the alert, which may stay open for long
mkdir -p /var/run/auto.update.ng; bash -c 'exec -a update_plugins sleep 300' & run=$!; echo $run > /var/run/auto.update.ng/update_plugins.pid
expect 'apply update of a plugin while a run goes' "$(browse "$calls"' p.querySelector(".aung-apply").click(); return made(3)')" \
	'Alert Message / <pre class="aung-alert">Back up &lt;b&gt;first&lt;/b&gt;.</pre> / Starting the update / Update plugin: Zed App / Not started / A plugin update run is still going. The Log tab shows that run: try again once it has ended.'
kill $run; rm /var/run/auto.update.ng/update_plugins.pid
# Update all: every alert under its plugin's title, and this plugin last whatever its title
echo '<?xml version="1.0"?><PLUGIN name="auto.update.ng" version="2026.12.13"><ALERT>Read this</ALERT></PLUGIN>' > /tmp/plugins/aung.plg
saved '{"selected": ["second", "api", "<i>gone</i>"]}' '{"mode": "all"}'
expect 'update all: several plugins in one update' "$(browse "$calls$all"' all(p); button(p).click(); return made(4)')" \
	$'Update all (2) / Alert Message / <pre class="aung-alert">Zed App\n\nBack up &lt;b&gt;first&lt;/b&gt;.\n\nAuto Update NG\n\nRead this</pre> / Starting the update / Update 2 plugins / openPlugin multiplugin update app.plg*auto.update.ng.plg | Update 2 plugins |  | refresh'
plg /tmp/plugins/aung.plg 'name="auto.update.ng" version="2026.12.12.1"'
saved '{"selected": ["second", "api", "<i>gone</i>"]}' '{"selected": ["app.plg", "old.plg"]}'
plg /tmp/plugins/app.plg 'name="app" version="2026.02.05"'
expect "each plugin's picture, as Unraid's Plugins page finds it" "$(shown "$p//li/span[@class='aung-picbox']/img/@src | $p//li/span[@class='aung-picbox']/i/@class")" \
	'/plugins/dynamix.plugin.manager/images/dynamix.plugin.manager.png|/plugins/auto.update.ng/images/pic.png|/webGui/images/plg.png|aung-pic fa fa-wrench|/plugins/local9/local9.png|aung-pic icon-hardware'
# A plugin's title is the line of the heading, bold text or page holding the first text its README shows through Unraid's Markdown()
readmes=('**Black Box** — streams your syslog to the array'
	$'<div id="acp-plugin-description" lang="en-US" dir="ltr">\n<p><strong data-acp-plugin-text="title">Appdata Cleanup Plus</strong></p>\n<p data-acp-plugin-text="summary">Finds appdata.</p>\n</div>'
	$'<p align="center"><img src="logo.png"></p>\n\n# Folder View\n\n**Fast** folders' $'![logo](logo.png)\n\n# Image First\n\n**Fast** folders'
	$'My Plugin\n=========\n\nThis plugin **requires** Unraid 7.' '####CA Mover Tuning###' '# Zed **App** Pro' '# Ångström' '<B>Upper Case</B> — in capitals'
	$'<p>&nbsp;</p>\n\n<b>&nbsp;</b> **0** — a name that is a zero' $'<div\n id="description">\n<strong>Split Tag</strong>\n</div>'
	'<b title="2 > 1">Quoted Name</b> — description' '**** **Star Run** description' '** **Space Run** — description' '<b>&#10;</b><b>Encoded</b> — description'
	'**Sonarr <-> Plex Sync**' '**[Link Name](https://example.com)** — description' $'<!-- **TODO** -->\n\n**After Comment**' $'<div><style>.x { color: red }</style>\nIn Style Block\n</div>'
	$'<script>var name = "Script";</script>\n<noscript><b>No Script</b></noscript>\n<template><b>Template</b></template>\n<p hidden><b>Hidden</b></p>\n\n**Shown Name**'
	'The **Foo** plugin does things' $'Plain Name\nmore text on the next line' '## **Bold** in a heading' '*Italic* starts this line'
	'<b>Broken Name<br>its tagline</b>' '<details><summary>Summary Name</summary>what it hides</details>'
	'<div align="center">Nested Name<div>its tagline</div></div>' '# Under_Score_' '** *Stray* marks' $'\\*\\* \\*\\*\n\n# Spaced Marks'
	'**Dean&apos;s &check; Tools**' '<b>&NewLine;</b><b>Line Name</b> — description' '**&amp;NewLine; &lt;b&gt; Literal**'
	'<h1>_<em>Foo</em></h1>' $'<b title=x&Tab;hidden>Tab Kept</b>\n\n# Other Name' $'<b title=x&NewLine;hidden>Line Kept</b>\n\n# Other Name'
	'<span style="color: red; DISPLAY : None !important; display: inline">Draft</span> **Actual Name**' '<span style="display: none; display: inline; --display: none">Later Display</span>'
	$'<title>Title</title><datalist><option>Option</option></datalist><noembed>No Embed</noembed><noframes>No Frames</noframes><dialog>Closed Dialog</dialog><video>No Video</video><audio>No Audio</audio><iframe>No Frame</iframe><canvas>No Canvas</canvas><details><summary></summary>Closed Body<summary>Second Summary</summary></details>\n\n**<rp>(</rp>Rendered Name<rp>)</rp>**'
	'<dialog open><b>Open Dialog</b></dialog>' '<details open><summary></summary>Open Body</details>' '<details open><summary>Open Summary</summary>its body</details>'
	$'<b hidden style="display:block!important">Shown Hidden</b>\n\n# Other Name' '<dialog style="display: revert">Reverted</dialog> **Revert Name**'
	'<title style="display: revert-layer">Layer</title> **Layer Name**' '<b hidden="UNTIL-FOUND" style="display:block">Found</b> **Found Name**'
	'<noembed style="display:block">Embed</noembed> **Embed Name**' '<noframes style="display:block">Frames Name</noframes>'
	'<span style="display:/**/none">Draft</span> **Comment Name**' '<span style="dis/**/play:none">Split Name</span>'
	$'<span style=\'content:"a;display:none;b"\'>String Name</span>' '<span style="display:none /* open">Draft</span> **Open Comment**'
	'<span style="display:none;display:bogus;display:">Draft</span> **Valid Name**' '<span style="display:none; display: unset">Unset Name</span>'
	'<span style="display:none; display: block inline">Draft</span> <span style="display:none; display: inline flex">Flex Name</span>'
	'<span style="display:none; display: flex list-item">Draft</span> <span style="display:none; display: list-item block flow">Item Name</span>')
titles=''; for readme in "${readmes[@]}"; do
	printf '%s\n' "$readme" > $docroot/plugins/app/README.md; page; titles+="$(shown "$p//li[.//input/@value='app.plg']//div[@class='aung-head']/strong")|"
done
expect "each README's title" "${titles%|}" 'Black Box|Appdata Cleanup Plus|Folder View|Image First|My Plugin|CA Mover Tuning|Zed App Pro|Ångström|Upper Case|0|Split Tag|Quoted Name|Star Run|Space Run|Encoded|Sonarr <-> Plex Sync|Link Name|After Comment|In Style Block|Shown Name|The Foo plugin does things|Plain Name|Bold in a heading|Italic starts this line|Broken Name|Summary Name|Nested Name|Under_Score_|Stray marks|Spaced Marks|Dean'\''s ✓ Tools|Line Name|&NewLine; <b> Literal|_Foo|Tab Kept|Line Kept|Actual Name|Later Display|Rendered Name|Open Dialog|Open Body|Open Summary|Shown Hidden|Revert Name|Layer Name|Found Name|Embed Name|Frames Name|Comment Name|Split Name|String Name|Open Comment|Valid Name|Unset Name|Flex Name|Item Name'
# Its description is what the README shows after that title
long=$(printf ' word%.0s' {1..70})
readmes=($'# Folder View\n\nGroups containers.\n\n<script>const names = {};</script>' $'# Badge\n\n[![build](badge.svg)](https://example.com)\n\nDoes **one** [thing](https://example.com).'
	'**Black Box** — “Smart” logs' $'Ångström\n===\n\nångström is a unit & more' $'# Only a title' "# Long$long"
	$'# Tool\n\n*.mkv files are supported.' $'# Tool\n\n.NET is needed.' $'**\n\n# Zed App\n\nDoes one thing.' '**Zed App**. Does one thing.')
told=''; for readme in "${readmes[@]}"; do
	printf '%s\n' "$readme" > $docroot/plugins/app/README.md; page; told+="$(shown "$p//li[.//input/@value='app.plg']//p[@class='aung-pop-desc']/span")|"
done
expect "each README's description" "${told%|}" 'Groups containers.|Does one thing.|“Smart” logs|Ångström is a unit & more|||*.mkv files are supported.|.NET is needed.|Does one thing.|Does one thing.'
printf '# Long\n\n%s.\n' "${long# }" > $docroot/plugins/app/README.md; page
expect 'a long description, cut at a word' "$(shown "$p//li[.//input/@value='app.plg']//p[@class='aung-pop-desc']/span")" "Word$(printf ' word%.0s' {1..63})…"
printf '# Long\n\nword%s.\n' "$(printf ', word%.0s' {1..69})" > $docroot/plugins/app/README.md; page
expect 'a long description, cut after a comma' "$(shown "$p//li[.//input/@value='app.plg']//p[@class='aung-pop-desc']/span")" "Word$(printf ', word%.0s' {1..52})…"
echo '**Zed App**' > $docroot/plugins/app/README.md; page
expect 'the selected plugins are on' "$(switches "$p" checked) $(switches "$p" disabled)" 'app.plg local9.plg|Local10.plg'
saved '{"selected": ["second", "api", "<i>gone</i>"]}' '{"selected": ["app.plg", "local9.plg"]}'
nine="$p//li[.//input/@value='local9.plg']"
expect 'a selected plugin no run can update asks for something' "$(shown "$nine//span[starts-with(@class, 'aung-flag ')]/@class | $nine//p[starts-with(@class, 'aung-note')]/@class" | sign)" 'warn|aung-note aung-warn'
# Under All every switch is locked: on for what can be updated, with the saved choice kept. The owner of a network is gone
engine DELETE '/containers/first?force=1' >/dev/null; echo true > $flash/hooks/before/rider; saved '{"mode": "all", "selected": ["second", "api", "<i>gone</i>"]}' '{"mode": "all", "selected": ["app.plg", "old.plg"]}'
expect 'all containers' "$(shown "$d$list/h3 | $d//li[contains(., 'rider')]/div")" "Containers All 2 that can be updated|rider stopped rebuild ready|rider $facts Unraid template Status: rebuild ready Uses the network of a container that is gone. Own script before its update."
expect 'a note that asks for something gives the card its sign, before one that does not' "$(shown "$d//li[contains(., 'rider')]//span[starts-with(@class, 'aung-flag ')]/@class" | sign)" warn; rm $flash/hooks/before/rider
expect 'all containers: the switches' "$(switches "$d" checked) $(switches "$d" disabled) $(switches "$d" data-chosen)" 'rider|second rider|second|lost|plain|api second|api'
expect 'all plugins' "$(shown "$p$list/h3") $(switches "$p" checked) $(switches "$p" disabled)" 'Plugins All 4 that can be updated a<b>c.plg|auto.update.ng.plg|new.plg|app.plg a<b>c.plg|auto.update.ng.plg|new.plg|app.plg|local9.plg|Local10.plg'

# The view of the lists, for both tabs: Detail, and what the browser kept, unless it is no view
views="$list/@class | //input[@name='view'][@checked]/@value"
for cookie in '' auto_update_ng_view=compact auto_update_ng_view=x 'auto_update_ng_view[]=compact'; do
	[ "$cookie" = auto_update_ng_view=compact ] && view=compact || view=detail
	page; expect "the view with the cookie '$cookie'" "$(shown "$views")" "aung-choices aung-$view|$view|aung-choices aung-$view|$view"
done; cookie=

# In a browser: a tab shows the rows of its schedule alone. A change in one tab lets both apply, and taking it back lets neither
saved '{"selected": ["second", "api", "<i>gone</i>"]}' '{"selected": ["app.plg", "old.plg"]}'
own='Update|Notifications|Stop timeout|Before the run|After the run'; all='rider|second|lost|plain|api'; none='off "No changes" | off "No changes"'
expect 'no schedule, and nothing to apply' "$(browse 'return [rows(d), rows(p), apply()].join(" / ")')" "Run|$own / Run|Update|Wait before installing|Notifications / $none"
expect 'the rows of each schedule' "$(browse 'const out = []; for (const s of ["daily", "weekly", "monthly", "custom"]) { set(d, "schedule", s); out.push(rows(d)); } return out.join(" / ")')" \
	"Run|Time|$own / Run|Day|Time|$own / Run|Day of month|Time|$own / Run|Cron line|$own"
expect 'a change, and the change taken back' "$(browse 'set(p, "hour", "5"); const out = [apply()]; set(p, "hour", "0"); return out.concat(apply()).join(" / ")')" "on \"Unsaved changes\" | on \"Unsaved changes\" / $none"
# The view changes both tabs at once and is kept, with nothing to apply. jsdom does not read the sheet that shows it
expect 'the view, changed and changed back' "$(browse 'const doc = window.document;
	const look = () => [...doc.querySelectorAll(".aung-choices")].map(x => x.className.replace("aung-choices aung-", "") + " " + x.querySelector("[name=view]:checked").value).join(", ")
		+ " " + doc.cookie.match(/auto_update_ng_view=\w+/) + " " + apply() + " " + [...doc.querySelectorAll(".aung-foot input")].map(x => x.value);
	const view = v => d.querySelector(`[name=view][value=${v}]`).click(); const out = [look()];
	for (const v of ["compact", "detail"]) { view(v); out.push(look()); } return out.join(" / ")')" \
	"detail detail, detail detail null $none Done,Done,Done / compact compact, compact compact auto_update_ng_view=compact $none Done,Done,Done / detail detail, detail detail auto_update_ng_view=detail $none Done,Done,Done"
# The view is kept for ten years, for every page. A card's popup opens above it, by focus or pointer, when the room below is short and above is more
expect 'the kept view, and where a popup opens' "$(browse 'const out = []; const keep = window.$.cookie; window.$.cookie = (...a) => { out.push(JSON.stringify(a)); return keep(...a); };
	d.querySelector("[name=view][value=compact]").click(); const li = d.querySelector(".aung-choices li"), open = li.querySelector(".aung-open");
	for (const [type, top, bottom] of [["focusin", 600, 700], ["mouseover", 0, 100]]) { li.getBoundingClientRect = () => ({top, bottom}); open.dispatchEvent(new window.Event(type, {bubbles: true})); out.push(li.classList.contains("aung-up")); }
	return out.join(" / ")')" '["auto_update_ng_view","compact",{"expires":3650,"path":"/"}] / true / false'
# Help is closed until asked for: a click on its label opens it and the next closes it, and Unraid's Help button opens all of it
expect "a label's help, and Unraid's Help button" "$(browse 'const out = [helps()]; for (const form of [d, d, p]) out.push(await help(form, "Update")); window.HelpButton(); await settled(); return out.concat(helps()).join(" / ")')" \
	'0 / All updates every container in the list that can be updated, and each one added later /  / All updates every plugin in the list that can be updated, each one added later, and the language packs / 3'
# A label with help is no <button>, so a sheet that styles every button cannot reach it; each takes keyboard focus
expect 'the labels with help' "$(shown "count(//div[@class='aung-row']/button)" "count(//div[@class='aung-row']/span[@class='aung-help'][@role='button'][@tabindex='0'])")" '0|7'
# By keyboard, as a button: Enter opens the help and Space closes it, a held key toggles it once, another key is left to the page
update_help='All updates every container in the list that can be updated, and each one added later'
expect "a label's help by keyboard" "$(browse 'const out = []; for (const [k, held] of [["Enter"], [" "], [" "], [" ", true], ["x"]]) out.push(await help(d, "Update", k, held)); return out.join(" / ")')" \
	"$update_help /  / $update_help / $update_help / $update_help [default]"
# browser.js gives its browser the rule that closes help: from 7.2 jsdom reads Unraid's sheet only in part
sheets=$(shown "//link[@rel='stylesheet'][contains(@href, '/webGui/styles/')]/@href")
expect "Unraid's own sheets close help" "$(for css in ${sheets//|/ }; do curl -s "$web$css"; done | tr -d '\n' | grep -cE '(^|[},/])\s*\.inline_help\s*\{[^}]*display:\s*none')" 1
# All locks every switch, on for what can be updated, and Selected brings the choice back. A switch that is off for what cannot be updated is locked
was="1 of 5 selected / on second|api / locked lost|plain"
expect 'All, then Selected again' "$(browse 'const out = [list(d)]; set(d, "mode", "all"); out.push(list(d)); set(d, "mode", "selected"); return out.concat(list(d)).join(" // ")')" "$was // All 2 that can be updated / on rider|second / locked $all // $was"
expect 'the switches and the count' "$(browse 'for (const name of ["rider", "api", "api", "lost"]) flip(d, name); return list(d)')" '2 of 5 selected / on rider|second / locked lost|plain|api'
# Policies, the third choice, on the Docker tab alone. Its first use starts from what All or Selected does: no container's updates change by it.
# api was selected and cannot be updated: its policy shows on its card once saved
both='{"selected": ["app.plg", "old.plg"]}'
expect 'what the Plugins and Docker tabs update' "$(shown "$p//input[@name='mode']/@value" "$d//input[@name='mode']/@value")" 'all|selected|all|selected|policies'
own_policies="Default policy|${own#Update|}|What a policy does"
expect 'Policies: its rows' "$(browse 'set(d, "mode", "policies"); return rows(d)')" "Run|Update|$own_policies"
gone='[...d.querySelectorAll("[type=hidden][name=policy]")].map(i => `${i.dataset.name} ${i.value}`).join("|")'
expect 'Policies for the first time, from Selected' "$(browse 'set(d, "mode", "policies"); return [list(d), policies(d), '"$gone"'].join(" // ")')" \
	'1 of 5 updated automatically / rider Default: Off / second Automatic // Automatic auto 0 3 containers|Off never - Default 1 container // api auto|<i>gone</i> auto'
expect 'Policies for the first time, from All' "$(browse 'set(d, "mode", "all"); set(d, "mode", "policies"); return [list(d), policies(d), '"$gone"'].join(" // ")')" \
	'2 of 5 updated automatically / rider Default: Automatic / second Default: Automatic // Automatic auto 0 Default 2 containers|Off never - 0 containers // '
expect 'Selected again: its choice, and nothing to apply' "$(browse 'const out = [list(d)]; set(d, "mode", "policies"); choose(d, "rider", "auto"); set(d, "mode", "selected"); out.push(list(d) === out[0], apply()); set(d, "mode", "policies"); return out.concat(list(d)).join(" // ")')" \
	"$was // true // $none // 2 of 5 updated automatically / rider Automatic / second Automatic"
expect 'the first save of Policies' "$(browse 'set(d, "mode", "policies"); press(d); await answered(); return reloads()') $(held | grep -o '"mode":"policies".*"assigned":{[^}]*}')" \
	'1 "mode":"policies","selected":["second","api","<i>gone<\/i>"],"policies":[{"id":"auto","name":"Automatic","action":"auto","days":0},{"id":"off","name":"Off","action":"never","days":0}],"default":"off","assigned":{"second":"auto","api":"auto","<i>gone<\/i>":"auto"}'
page; expect 'Policies: the page after it' "$(policies) $(shown "$d$list/h3" "count($d//li//input[@role='switch'])")" 'rider|Default: Off|second|Automatic|api|Automatic Containers 1 of 5 updated automatically|0'
# Saved policies are never started over
expect 'Policies, All and Policies again' "$(browse 'const out = [list(d)]; set(d, "mode", "all"); set(d, "mode", "policies"); return out.concat(list(d) === out[0]).join(" // ")')" \
	'1 of 5 updated automatically / rider Default: Off / second Automatic / api Automatic // true'
three='{"mode": "policies", "assigned": {"second": "auto", "api": "auto", "<i>gone</i>": "auto"}}'
saved "$three" "$both"
# Each container's policy, and the count of what is updated; a renamed policy keeps its containers and shows its new name at once
expect 'a policy chosen, and another default' "$(browse 'const out = [list(d)]; choose(d, "rider", "auto"); choose(d, "second", ""); out.push(list(d)); set(d, "default", "auto"); choose(d, "rider", "off"); return out.concat(list(d), policies(d)).join(" // ")')" \
	'1 of 5 updated automatically / rider Default: Off / second Automatic / api Automatic // 1 of 5 updated automatically / rider Automatic / second Default: Off / api Automatic // 1 of 5 updated automatically / rider Off / second Default: Automatic / api Automatic // Automatic auto 0 Default 3 containers|Off never - 1 container'
expect 'a policy renamed, and one that only notifies' "$(browse 'type(policy(d, "Automatic").querySelector("[name=policy-name]"), "  Slow   ones "); type(policy(d, "Off").querySelector("select"), "notify"); return [list(d), policies(d)].join(" // ")')" \
	'1 of 5 updated automatically / rider Default: Off / second Slow ones / api Slow ones //   Slow   ones  auto 0 3 containers|Off notify 0 Default 1 container'
# A new policy needs a name of its own and whole days: until then its row says why, and no tab applies
expect 'a new policy' "$(browse 'const out = []; d.querySelector(".aung-add").click(); const row = policy(d, ""), at = name => row.querySelector(`[name=policy-${name}]`); out.push(window.document.activeElement === at("name"), policies(d), apply());
	type(at("name"), "off"); out.push(policies(d)); type(at("name"), "Slow"); type(at("days"), "366"); out.push(policies(d)); type(at("days"), ""); out.push(at("days").getAttribute("aria-invalid"), document(at("days"))); type(at("days"), "7"); choose(d, "second", row.dataset.id); out.push(/^[a-z0-9]{1,32}$/.test(row.dataset.id), policies(d), apply(), list(d)); return out.join(" // ");
	function document(input) { return window.document.getElementById(input.getAttribute("aria-describedby")).textContent; }')" \
	'true // Automatic auto 0 3 containers|Off never - Default 1 container| auto 3 0 containers Give the policy a name. // off "A policy needs a change first" | off "A policy needs a change first" // Automatic auto 0 3 containers|Off never - Default 1 container Another policy has this name.|off auto 3 0 containers Another policy has this name. // Automatic auto 0 3 containers|Off never - Default 1 container|Slow auto 366 0 containers The wait is a whole number of days, from 0 to 365. // true // The wait is a whole number of days, from 0 to 365. // true // Automatic auto 0 2 containers|Off never - Default 1 container|Slow auto 7 1 container // on "Unsaved changes" | on "Unsaved changes" // 1 of 5 updated automatically / rider Default: Off / second Slow / api Automatic'
expect 'a wrong wait of a policy that never updates' "$(browse 'const row = policy(d, "Automatic"), days = row.querySelector("[name=policy-days]"), hidden = () => days.closest("label").hidden; type(days, ""); type(row.querySelector("select"), "never"); const out = [hidden()]; type(days, "0"); return out.concat(hidden()).join()')" 'false,true'
# Delete: at once for a policy nothing uses; one in use, or the default, asks which takes its place; the last one stays. jsdom has no dialog window: only its open state is given here
dialog='window.HTMLDialogElement.prototype.showModal = function () { this.open = true; }; window.HTMLDialogElement.prototype.close = function () { this.open = false; }; const box = d.querySelector(".aung-move"); const remove = name => policy(d, name).querySelector(".aung-delete").click();
	const question = () => box.open ? `${box.querySelector("h4").textContent} ${[...box.querySelectorAll("option")].map(o => o.text)}` : "no question";'
expect 'a policy in use is deleted' "$(browse "$dialog"' const out = []; d.querySelector(".aung-add").click(); type(policy(d, "").querySelector("input"), "Slow"); remove("Slow"); out.push(question(), policies(d)); remove("Automatic"); out.push(question()); box.querySelector(".aung-move-no").click(); out.push(question(), policies(d));
	remove("Automatic"); box.querySelector(".aung-move-yes").click(); out.push(list(d), policies(d), policy(d, "Off").querySelector(".aung-delete").disabled); press(d); await answered(); return out.concat(reloads()).join(" // ")')" \
	'no question // Automatic auto 0 3 containers|Off never - Default 1 container // Automatic was chosen for 3 containers. Which policy takes its place? Off // no question // Automatic auto 0 3 containers|Off never - Default 1 container // 0 of 5 updated automatically / rider Default: Off / second Off / api Off // Off never - Default 4 containers // true // 1'
expect 'a policy in use is deleted: the settings' "$(held | grep -o '"policies":.*"assigned":{[^}]*}')" '"policies":[{"id":"off","name":"Off","action":"never","days":0}],"default":"off","assigned":{"second":"off","api":"off","<i>gone<\/i>":"off"}'
saved "$three" "$both"
expect 'the default policy is deleted' "$(browse "$dialog"' remove("Off"); const out = [question()]; box.querySelector(".aung-move-yes").click(); return out.concat(list(d), policies(d)).join(" // ")')" \
	'Off is the default policy. Which policy takes its place? Automatic // 2 of 5 updated automatically / rider Default: Automatic / second Automatic / api Automatic // Automatic auto 0 Default 4 containers'
# A policy id that no policy has, as in a file changed by hand: the card says so and keeps it, and no save is refused for it
saved '{"mode": "policies", "assigned": {"second": "lost"}}' "$both"
second="$d$list//li[.//strong='second']"
expect 'a policy that is not there' "$(policies) $(shown "$second//p[contains(@class, 'aung-warn')]")" 'rider|Default: Off|second|Missing policy Not updated: the policy chosen for it is not in the list any more. Choose one.'
expect 'a policy that is not there: the choice of another' "$(browse 'const out = [list(d)]; choose(d, "second", "auto"); return out.concat(list(d)).join(" // ")')" '0 of 5 updated automatically / rider Default: Off / second Missing policy // 1 of 5 updated automatically / rider Default: Off / second Automatic'
# What waits for a container, by its policy and the times the runs kept; a template that pulls on every run cannot be held
slow='{"mode": "policies", "policies": [{"id": "slow", "name": "Slow", "action": "auto", "days": 3}, {"id": "tell", "name": "Tell", "action": "notify", "days": 0}], "default": "tell", "assigned": {"second": "slow"}}'
now=$(date +%s); a=$(printf 'a%.0s' {1..64}); b=$(printf 'b%.0s' {1..64})
echo "{\"$T/web:latest\": {\"seen\": [{\"digest\": \"sha256:$a\", \"at\": $((now - 86400))}, {\"digest\": \"sha256:$b\", \"at\": $now}], \"runs\": {\"$(inspect second Image)\": \"\"}, \"told\": {}}}" > $flash/docker-seen.json
saved "$slow" "$both"
expect 'a version that waits: a stopped container' "$(shown "$second//p[contains(., 'wait')]")" "Takes only the newest version, once that one has waited: it is stopped.|Version ${b:0:12} waits: due in 3 days."
start second; page; expect 'a version that waits' "$(shown "$second//p[contains(., 'wait')]")" "Version ${a:0:12} waits: due in 2 days."; engine POST '/containers/second/stop?t=1' > /dev/null
expect 'what the tab says it does' "$(shown "$d$lead/h2 | $d$lead/p")" 'Docker updates are off.|Pick a schedule below to turn them on. Your container choices are kept.'
saved "${slow%\"slow\"*}\"tell\"}}" "$both"
expect 'a version that a policy only notifies of' "$(shown "$second//p[contains(., 'Version')]")" "Version ${b:0:12} is out: its policy only notifies."
saved "$slow" "$both"
sed -i 's#</Network>#</Network><ExtraParams>--pull=always</ExtraParams>#' $templates/my-second.xml; page
expect 'a version that waits where every run pulls' "$(shown "$second//p[contains(., 'wait')]")" "A wait cannot hold it for sure: it is set to --pull=always.|Version ${b:0:12} waits: due in 3 days."
sed -i 's#<ExtraParams>--pull=always</ExtraParams>##' $templates/my-second.xml; rm $flash/docker-seen.json
saved "${slow%?}, \"schedule\": \"daily\"}" "$both"
expect 'a policy that only notifies: what the tab says it does' "$(shown "$d$lead/h2 | $d$lead/p")" 'Updates 1 of 5 containers every day at 01:00.|Only notifies of new versions for 1 container. One container at a time. A stopped container stays stopped.'
# Update all takes what has a policy that does something, and a save of the policies locks them
flagged sha256:2; saved "$three" "$both"
expect 'update all by policies' "$(browse 'const button = d.querySelector(".aung-update-all"), all = () => button.hidden ? "no button" : button.textContent.trim(), out = [all()]; choose(d, "second", ""); out.push(all()); set(d, "default", "auto"); return out.concat(all()).join(" / ")')" 'Update all (1) / no button / Update all (1)'
rm /var/lib/docker/unraid-update-status.json $info/docker.json
expect 'a save locks the policies' "$(browse 'choose(d, "rider", "auto"); press(d); const locked = [...d.querySelectorAll("select, .aung-policies button, .aung-policies input")].every(control => control.matches(":disabled")); await answered(); return [locked, reloads()].join()')" 'true,1'
saved '{"selected": ["second", "api", "<i>gone</i>"]}' "$both"
expect 'the filter looks in names and images, in any case' "$(browse 'const out = []; for (const text of ["SEC", "registry", "stopped", "kept", ""]) { find(d, text); out.push(shown(d)); } find(p, "zz"); return out.concat(shown(p)).join(" / ")')" \
	"second / rider|second|lost|plain|api /  (No container matches that filter.) /  (No container matches that filter.) / $all /  (No plugin matches that filter.)"
# Apply in one tab saves both, no control changes while the save waits, and the page loads again
expect 'a save of both tabs' "$(browse 'set(d, "schedule", "weekly"); set(d, "weekday", "3"); set(d, "hour", "4"); set(d, "minute", "5"); d.elements.notify.click(); flip(d, "rider");
	set(p, "schedule", "custom"); set(p, "cron", "  5   4 * * 0 "); set(p, "delay", "5"); set(p, "mode", "all"); press(p);
	flip(d, "api"); const during = apply() + " / api " + d.querySelector("[value=api]").checked; await answered(); return during + " / " + reloads()')" 'off "Unsaved changes" | off "Unsaved changes" / api true / 1'
expect 'a save of both tabs: the settings, a saved name with no row kept' "$(held)" '{"docker":{"schedule":"weekly","hour":4,"minute":5,"weekday":3,"day":1,"cron":"","mode":"selected","selected":["rider","second","api","<i>gone<\/i>"],"policies":[{"id":"auto","name":"Automatic","action":"auto","days":0},{"id":"off","name":"Off","action":"never","days":0}],"default":"off","assigned":[],"notify":false},"plugins":{"schedule":"custom","hour":0,"minute":30,"weekday":0,"day":1,"cron":"5 4 * * 0","mode":"all","selected":["app.plg","old.plg"],"delay":5,"notify":true}}'
page; expect 'a save of both tabs: the page after it, and cron' "$(shown "$lead/h2") $(grep -c /scripts/update_ /etc/cron.d/root)" 'Updates 4 of 6 plugins on the cron line 5 4 * * 0, after a 5 day wait.|Updates 2 of 5 containers every Wednesday at 04:05. 2'
# What the server refuses is told as it answers, in both tabs; so is an answer that confirms nothing, as when Unraid turns the token away. Nothing is saved
no='has a value that is not allowed"!'; lost='"The save was not confirmed. Reload the page to see what is saved."!'
expect 'a cron line the server refuses, still told as the view and the filter change, then no number of days' "$(browse 'set(d, "schedule", "custom"); set(d, "cron", "61 * * * *"); press(d); await answered();
	d.querySelector("[name=view][value=compact]").click(); find(p, "app"); const out = [shown(p) + " " + apply()];
	set(d, "schedule", "weekly"); set(p, "delay", ""); press(p); await answered(); return out.concat(apply(), reloads()).join(" / ")')" "app.plg on \"docker.cron $no | on \"docker.cron $no / on \"plugins.delay $no | on \"plugins.delay $no / 0"
expect 'a token Unraid turns away, then the edit taken back, and a switch flipped' "$(browse 'window.csrf_token = "stale"; set(d, "hour", "6"); press(d); await answered(); const out = [apply()];
	flip(d, "api"); set(d, "hour", "4"); return out.concat(apply(), "api " + d.querySelector("[value=api]").checked, reloads()).join(" / ")')" \
	"on $lost | on $lost / on \"Unsaved changes\" | on \"Unsaved changes\" / api false / 0"
expect 'nothing of the three was saved' "$(held | grep -c '"hour":4,.*"delay":5')" 1
# A save that wrote the file but not the schedule is told, and Apply stays on with the edit taken back: the file holds it
printf '#!/bin/bash\ncat > /dev/null; exit 1\n' > /usr/bin/crontab
half="\"The settings are saved, but the schedule could not be set: Unraid's update_cron ended with an error: \"!"
expect 'a save the schedule did not follow, then the edit taken back' "$(browse 'set(d, "schedule", "daily"); press(d); await answered(); const out = [apply()];
	set(d, "schedule", "weekly"); return out.concat(apply(), reloads()).join(" / ")')" "on $half | on $half / on \"Unsaved changes\" | on \"Unsaved changes\" / 0"
expect 'a save the schedule did not follow: the file holds the edit' "$(held | grep -o '"docker":{"schedule":"[a-z]*"')" '"docker":{"schedule":"daily"'
cron "$1"
# Settings that cannot be used: Apply is on as the page loads, and saves the defaults the page shows
echo '{"docker": {"hour": 24}}' > $file
expect 'settings that cannot be used: Apply is on' "$(browse 'const out = [apply()]; press(d); await answered(); return out.concat(reloads()).join(" / ")')" 'on "Unsaved changes" | on "Unsaved changes" / 1'
expect 'settings that cannot be used: the defaults are saved' "$(held)" "$(php -n -r 'require $argv[1]; echo json_encode(AutoUpdateNG\Settings::DEFAULTS);' $docroot/plugins/auto.update.ng/include/Settings.php)"

# A run as it goes, held in its after-all hook: the tab shows its lines, as text, and asks again every 3 seconds until the run has
# ended, also after an answer that failed; then it shows the log the run kept and asks every 10 seconds. A line that is not UTF-8 is shown as such
remote $T/web:latest web2; saved '{"selected": ["second"]}' '{}'; printf 'echo "<b>no</b> caf\351"; exit 3\n' > $flash/hooks/before-all
echo 'touch /tmp/waiting; while [ ! -e /tmp/go ]; do sleep 0.1; done' > $flash/hooks/after-all
$docroot/plugins/auto.update.ng/scripts/update_containers > /tmp/run.out 2>&1 & run=$!
for _ in $(seq 100); do [ -e /tmp/waiting ] && break; sleep 0.1; done; [ -e /tmp/waiting ] || fail "the run did not reach its hook: $(cat /tmp/run.out)"
lines="pulling $T/web:latest|before-all hook: ended with status 3: <b>no</b> caf\xef\xbf\xbd|second: not updated: the before-all hook failed"; lines=$(printf '%b' "$lines")
page; expect 'a run as it goes: the Log tab' "$(shown "${logs}[@data-running]/@data-area | ${logs}[@data-area='docker']/p" "count($logs//b)")" 'docker|A run is going. Its lines so far:|0'
expect 'a run as it goes: Log.php' "$(ask area=docker)" '{"running":true,"said":"A run is going. Its lines so far:","lines":["pulling registry.test\/app\/web:latest","before-all hook: ended with status 3: <b>no<\/b> caf\ufffd","second: not updated: the before-all hook failed"]} 200'
mv $docroot/plugins/auto.update.ng/include/Log.php /tmp/Log.php
# The browser asks for a static file, which the web server logs, once it has seen the failed answer; the run ends a minute later at most
(for _ in $(seq 600); do grep -qF 'GET /robots.txt?put-back' /var/log/web.log && break; sleep 0.1; done; mv /tmp/Log.php $docroot/plugins/auto.update.ng/include/; sleep 1; touch /tmp/go) &
ended=$(browse 'const out = [logged("docker")]; await pause(3500); out.push(asked("docker")); await until("docker", "Asking the server for the log failed"); out.push(logged("docker")); window.$.get("/robots.txt?put-back");
	await until("docker", "The last run"); out.push(logged("docker")); const asks = asked("docker"); await pause(7000); return out.concat(asked("docker") - asks).join(" / ")')
wait $run; when=$(date -u -d "@$(php -n -r 'echo json_decode(file_get_contents($argv[1]), true)["time"];' $flash/last-run-docker.json)" '+%A %-d %B %Y, %H:%M')
expect 'a run as it goes, an answer that failed, then the log it kept' "$ended" "A run is going. Its lines so far: $lines / 1 / Asking the server for the log failed: asking again. $lines / The last run, on $when: $lines|after-all hook: done|Docker: 1 not updated / 0"
first=$when
# A page opened while no run goes shows a run that starts after its first answer, once it asks again
rm /tmp/go /tmp/waiting
(for _ in $(seq 600); do grep -qF 'GET /robots.txt?start' /var/log/web.log && break; sleep 0.1; done; $docroot/plugins/auto.update.ng/scripts/update_containers > /tmp/run.out 2>&1) & run=$!
(for _ in $(seq 600); do grep -qF 'GET /robots.txt?seen' /var/log/web.log && break; sleep 0.1; done; touch /tmp/go) &
later=$(browse 'const out = [logged("docker")]; while (!asked("docker")) await pause(100); await pause(1000); window.$.get("/robots.txt?start"); await until("docker", "A run is going. Its lines so far: " + texts[0]); out.push(logged("docker"));
	window.$.get("/robots.txt?seen"); await until("docker", "The last run"); return out.concat(logged("docker")).join(" / ")' "$lines")
wait $run; when=$(date -u -d "@$(php -n -r 'echo json_decode(file_get_contents($argv[1]), true)["time"];' $flash/last-run-docker.json)" '+%A %-d %B %Y, %H:%M')
expect 'a page opened while no run goes, then a run' "$later" "The last run, on $first: $lines|after-all hook: done|Docker: 1 not updated / A run is going. Its lines so far: $lines / The last run, on $when: $lines|after-all hook: done|Docker: 1 not updated"
rm /tmp/go /tmp/waiting $flash/hooks/before-all; echo true > $flash/hooks/after-all

# Update all for real, in Unraid's own dialog: one run of the cards that are on, held in a before hook with its log so far in the window;
# meanwhile no second run starts; then the log the run kept, and Close reloads the page
start_run() { local n sent=(); for n in "$@"; do sent+=(--data-urlencode "names[]=$n"); done; curl -s --data csrf_token=compat-test-token "${sent[@]}" $web/plugins/auto.update.ng/include/UpdateNow.php; }
managed third $T/web:latest; managed fourth $T/web:latest; remote $T/web:latest web3; $dockerman/scripts/dockerupdate check nonotify || fail "Unraid's update check"
echo 'touch /tmp/waiting; while [ ! -e /tmp/go ]; do sleep 0.1; done' > $flash/hooks/before/third; was=$(inspect fourth Id)
two=$(( $(date +%s) - 7200 )); echo '{"time": '$two', "counts": {"not updated": 1, "could not check": 1}, "lines": ["second: not updated: pull failed", "plain: could not check: no answer"], "ended": ""}' > $flash/last-run-docker.json
last=$(md5sum $flash/last-run-docker.json); saved '{"selected": ["second", "third"]}' '{}'
(for _ in $(seq 600); do grep -qF 'GET /robots.txt?held' /var/log/web.log && break; sleep 0.1; done; start_run fourth > /tmp/second-start; touch /tmp/go) &
ran=$(browse 'const double = twice(d.querySelector(".aung-update-all")), out = [dialog()]; await double; out.push(showing()); await told("second: updated"); out.push(dialog()); window.$.get("/robots.txt?held");
	await told("The last run"); window.document.querySelector(".sweet-alert button.confirm").dispatchEvent(new window.KeyboardEvent("keydown", {keyCode: 27, bubbles: true}));
	out.push(dialog(), showing(), reloads()); await confirm(); return out.concat(reloads()).join(" / ")')
when=$(date -u -d "@$(php -n -r 'echo json_decode(file_get_contents($argv[1]), true)["time"];' $flash/last-run-docker-now.json)" '+%A %-d %B %Y, %H:%M'); window='Update 2 containers'
lines="pulling $T/web:latest|before hook second: done|second: updating|after hook second: done|second: updated"
expect 'update all, for real' "$ran" "$window / Starting the update.  / true / $window / A run is going. Its lines so far: $lines / $window / The last run, on $when: $lines|before hook third: done|third: updating|third: updated|after-all hook: done|$(logged docker-now | grep '^old image ' | tr '\n' '|')Docker: 2 updated / true / 0 / 1"
new=$(answer Id GET "/images/$T/web:latest/json"); expect 'update all, for real: the containers' "$(inspect second Image) $(inspect third Image) $(inspect fourth Id)" "$new $new $was"
expect 'a start while a run is going' "$(cat /tmp/second-start)" '{"started":false,"error":"Another Docker update run is still going, so this one was not started. The Log tab shows that run: try again once it has ended."}'
# The scheduled run's results stay, on its tiles and on the cards the page's run did not name, until the next scheduled run
page; result() { shown "$d//li[.//input/@value='$1']//p[starts-with(@class, 'aung-result')]"; }
expect "both runs' results" "$(md5sum $flash/last-run-docker.json) $(ran "$d") $(result second) $(result plain)" \
	"$last Last scheduled run $(date -d "@$two" '+%A %-d %B %Y, %H:%M')|0 Updated|1 Not updated|second Pull failed|0 Needs attention|1 Could not check|plain No answer|second: pull failed|plain: no answer Last run Updated, 1 minute ago Last run Could not check, 2 hours ago: no answer"
expect "the tiles' popups: which run" "$(shown "$d//div[@class='aung-tpop-head']//span")" "$(for _ in 1 2; do date -d "@$two" '+Last scheduled run, %A %-d %B, %H:%M'; done | paste -sd '|')"
expect "the Log tab: the page's run, the later one" "$(shown "${logs}[@data-area='docker']/p")" "The last run, on $when:"
$docroot/plugins/auto.update.ng/scripts/update_containers third > /tmp/run.out 2>&1; page
expect "another run the page started: the results of the one before stay" "$(logged docker-now) $(result second) $(result plain)" 'Docker: nothing to report Last run Updated, 1 minute ago Last run Could not check, 2 hours ago: no answer'
sed -i "s/\"time\": $two/\"time\": $(date +%s)/" $flash/last-run-docker.json; page
expect 'a scheduled run after them' "$(shown "$d//div[@class='aung-last']/span[1]") $(result second)" 'Last run Last run Not updated, 1 minute ago: pull failed'
# What starts no run: a GET, a page Unraid turns away, names that are none, and a run that cannot start
last=$(md5sum $flash/last-run-docker-now.json)
expect 'a start with a GET' "$(curl -s -o /dev/null -w '%{http_code}' "$web/plugins/auto.update.ng/include/UpdateNow.php?names\[\]=fourth")" 405
expect 'a start with a token Unraid turns away' "$(browse 'window.csrf_token = "stale"; d.querySelector(".aung-apply[data-name=fourth]").click(); await told("The start"); return dialog()')" \
	'Update container: fourth / The start was not confirmed. The Log tab shows whether the run goes. '
none_sent='{"started":false,"error":"The server did not get the names of the containers, so nothing was started."}'
expect 'a start with no name' "$(start_run)" "$none_sent"
for name in '' 'four th' --help $'fourth\n'; do expect "a start with a name that is none: [$name]" "$(start_run fourth "$name")" "$none_sent"; done
for sent in names=fourth 'names[a][]=fourth'; do expect "a start with $sent" "$(curl -s --data csrf_token=compat-test-token --data "$sent" $web/plugins/auto.update.ng/include/UpdateNow.php)" "$none_sent"; done
chmod -x $docroot/plugins/auto.update.ng/scripts/update_containers
expect 'a run that cannot start' "$(start_run fourth)" '{"started":false,"error":"The run did not start. Unraid'"'"'s system log may say why."}'
chmod +x $docroot/plugins/auto.update.ng/scripts/update_containers
# One that has not begun after 5 seconds may begin yet. The window's Close is off until the server has answered
mv $docroot/plugins/auto.update.ng/scripts/update_containers{,.real}; printf '#!/bin/bash\nsleep 7\n' > $docroot/plugins/auto.update.ng/scripts/update_containers; chmod +x $docroot/plugins/auto.update.ng/scripts/update_containers
expect 'a run that begins late' "$(start_run fourth)" '{"started":false,"error":null}'
expect 'a run that begins late: the window' "$(browse 'd.querySelector(".aung-apply[data-name=fourth]").click(); await confirm(); const out = [reloads()]; await told("The start"); out.push(dialog()); await confirm(); return out.concat(reloads()).join(" / ")')" \
	'0 / Update container: fourth / The start was not confirmed. The Log tab shows whether the run goes.  / 1'
mv $docroot/plugins/auto.update.ng/scripts/update_containers{.real,}
expect 'none of them started a run' "$(md5sum $flash/last-run-docker-now.json) $(inspect fourth Id)" "$last $was"
# A scheduled run that waited for the page's, then another run the page starts: the update's window stays on its own run
rm /tmp/go /tmp/waiting; mv $flash/hooks/before/{third,fourth}; saved '{"selected": ["second"]}' '{}'
(for _ in $(seq 600); do grep -qF 'GET /robots.txt?due' /var/log/web.log && break; sleep 0.1; done; for _ in $(seq 100); do [ -e /tmp/waiting ] && break; sleep 0.1; done
	$docroot/plugins/auto.update.ng/scripts/update_containers > /tmp/run.out 2>&1 & due=$!; sleep 2; touch /tmp/go; wait $due; cp $flash/last-run-docker-now.json /tmp/own.json
	for _ in $(seq 600); do grep -qF 'GET /robots.txt?ended' /var/log/web.log && break; sleep 0.1; done; $docroot/plugins/auto.update.ng/scripts/update_containers third > /tmp/run.out 2>&1) & run=$!
ran=$(browse 'd.querySelector(".aung-apply[data-name=fourth]").click(); await told("pulling"); window.$.get("/robots.txt?due"); await told("The last run"); window.$.get("/robots.txt?ended"); await pause(14000); return dialog()'); wait $run
expect 'the scheduled run waited, and the other run came after' "$(logged docker) / $(logged docker-now)" 'Docker: nothing to report / Docker: nothing to report'
own=$(php -n -r '$run = json_decode(file_get_contents("/tmp/own.json"), true); echo $run["time"], " ", implode("|", $run["log"]);')
expect "the update's window, once all have ended" "$ran" "Update container: fourth / The last run, on $(date -u -d "@${own%% *}" '+%A %-d %B %Y, %H:%M'): ${own#* }"
[[ $own == *'|fourth: updated|'* ]] || fail "the page's run: $own"
bash -c 'exec -a /x/update_containers cat' < <(sleep 300) & run=$!; echo $run > /var/run/auto.update.ng/update_containers.pid
expect "the update's window while the scheduled run goes" "$(ask 'area=docker&now=1' | cut -c1-33) $(ask area=docker | cut -c1-16)" '{"running":false,"said":"The last {"running":true,'
kill $run; rm /var/run/auto.update.ng/update_containers.pid
rm /tmp/go /tmp/waiting /tmp/own.json $flash/hooks/before/fourth; for c in third fourth; do engine DELETE "/containers/$c?force=1" >/dev/null; rm "$templates/my-$c.xml"; done

# Never both: while Unraid lists ca.update.applications as installed, both tabs say that runs are paused, and each tab's schedule
# is marked Paused where it is told; Apply is as for any saved settings
ln -s /boot/config/plugins/ca.update.applications.plg /var/log/plugins/ca.update.applications.plg || fail 'no link for the other plugin'
paused='Auto Update NG is paused. ca.update.applications is still installed, and only one of the two may run updates. Remove it on the Plugins page to switch over. Your settings here are kept.'
pill="$lead/h2/span[@class='aung-paused']"
page; expect 'the other plugin is installed' "$(shown "//form/div[@class='aung-banner'] | //form/div[@class='aung-banner']/a/@href")|$(shown "count($lead/h2)")|$(shown "$pill")" "$paused|/Plugins|$paused|/Plugins|2|Paused|Paused"
expect 'the other plugin is installed: nothing to apply' "$(browse 'return apply()')" "$none"
expect 'the other plugin is installed: no update now' "$(start_run second)" '{"started":false,"error":"Auto Update NG is paused: ca.update.applications is still installed, and only one of the two may run updates."}'
rm /var/log/plugins/ca.update.applications.plg; page; expect 'the other plugin is gone' "$(shown "count(//div[@class='aung-banner'])")|$(shown "count($lead/h2)")|$(shown "count($pill)")" '0|2|0'

# The one-time import: GET only offers it; a protected POST copies what ca.update.applications left on the flash. Its folder is only read
old=/boot/config/plugins/ca.update.applications; notice="//div[@class='aung-notice']/div"
copied='Schedules, choices and scripts were copied once from ca.update.applications. Its own folder was not changed.'
# Import through the page's button, with its normal CSRF-protected POST, then read the result.
import_now() {
	imported=$(browse 'const button = d.querySelector(".aung-import button"); if (!button) return "none"; button.click();
	    const said = () => d.querySelector(".aung-import [role=status]").textContent;
	    for (let i = 0; i < 250 && !reloads() && !said(); i++) await pause(20); return reloads() ? "imported" : said() + " / " + apply()')
	page
}
# visit <Docker's file> <the plugins' file>: offer then explicitly import those files; an empty one is no file
visit() {
	rm -f $file $flash/imported.json $old/*.json
	[ -z "$1" ] || echo "$1" > $old/DockerUpdateSettings.json; [ -z "$2" ] || echo "$2" > $old/AutoUpdateSettings.json
	sum=$(tar -cf - $old 2>/dev/null | md5sum)
	before=$(tar -cf - $flash /etc/cron.d/root 2>/dev/null | md5sum); page
	expect 'opening the page leaves settings, hooks and schedules alone' "$(tar -cf - $flash /etc/cron.d/root 2>/dev/null | md5sum)" "$before"
	expect 'GET cannot import' "$(curl -s -o /dev/null -w '%{http_code}' $web/plugins/auto.update.ng/include/ImportSettings.php)" '405'
	curl -s -X POST $web/plugins/auto.update.ng/include/ImportSettings.php > /dev/null
	expect 'GET and a POST without a token change nothing' "$(tar -cf - $flash /etc/cron.d/root 2>/dev/null | md5sum)" "$before"
	import_now
	expect 'the other folder is as it was' "$(tar -cf - $old 2>/dev/null | md5sum)" "$sum"
}
global='"global":{"dockerNotify":"yes","dockerStopDelay":"3","dockerUpdateAll":"yes","dockerIgnoreThirdParty":"no"}'
mkdir -p $old/scripts/stopping $old/scripts/starting && for s in stopping/stop_all stopping/second starting/start_all starting/api; do echo "echo $s" > $old/scripts/$s; done
# While the other plugin is installed, an import on offer comes before its removal; a change applied first ends the offer
offer='Import settings copies the schedules, choices and scripts that ca.update.applications saved. Its folder is not changed. Applying a change here first ends this offer.'
first='Auto Update NG is paused. ca.update.applications is still installed, and only one of the two may run updates. Choose Import settings below first, then remove it on the Plugins page to switch over.'
rm -f $file; ln -s /boot/config/plugins/ca.update.applications.plg /var/log/plugins/ca.update.applications.plg; page
expect 'paused, with an import on offer' "$(shown "//form/div[@class='aung-banner']")|$(shown "$notice")" "$first|$first|$offer|$offer"
expect 'an import with unsaved changes, then with a token Unraid turns away' "$(browse 'set(p, "hour", "5"); d.querySelector(".aung-import button").click(); const out = [apply()]; set(p, "hour", "0");
	window.csrf_token = "stale"; d.querySelector(".aung-import button").click(); const said = () => d.querySelector(".aung-import [role=status]").textContent;
	for (let i = 0; i < 250 && !said(); i++) await pause(20); return out.concat(said(), apply(), reloads()).join(" / ")')|$(ls $file 2>/dev/null)" \
	"on \"Apply or undo unsaved changes before importing settings.\"! | on \"Apply or undo unsaved changes before importing settings.\"! / The import was not confirmed. Reload the page to check, then try again. / $none / 0|"
expect 'an import after a save that was not confirmed' "$(browse 'window.csrf_token = "stale"; set(p, "hour", "5"); press(p); await answered(); d.querySelector(".aung-import button").click(); return apply()')" \
	'on "Reload the page before importing settings."! | on "Reload the page before importing settings."!'
expect 'a change applied first ends the offer' "$(browse 'set(d, "hour", "6"); press(d); await answered(); return reloads()') $(page; shown "count($notice)")" '1 0'
rm /var/log/plugins/ca.update.applications.plg
# Spellings and types as in real files of the other plugin: a capital in the schedule, numbers as text; its own .plg is not copied
mkdir $file.tmp; visit '{"global":{"dockerNotify":"no","dockerStopDelay":"3","dockerUpdateAll":"no","dockerIgnoreThirdParty":"no"},"cron":{"dockerCronFrequency":"Weekly","dockerCronDay":"3","dockerCronDayOfMonth":"1","dockerCronHour":"4","dockerCronMinute":"5","dockerCronCustom":""},"containers":{"second":{"name":"second","update":true},"api":{"name":"api","update":false},"123":{"name":"123","update":true}}}' \
	'{"notify":"yes","delay":"5","Global":"false","app.plg":"true","old.plg":"false","ca.update.applications.plg":"true","cron":{"pluginCronFrequency":"monthly","pluginCronDay":"0","pluginCronDayOfMonth":"31","pluginCronHour":"2","pluginCronMinute":"15","pluginCronCustom":""}}'
retry="The settings of ca.update.applications could not be copied: $file could not be written. Use Import settings to try again."
expect 'settings that cannot be written: the action says so, nothing is saved or copied, and Apply stays off' "$imported|$(ls $file $flash/imported.json $flash/hooks/before-all $flash/hooks/after/api 2>/dev/null)" "$retry / $none|"
rmdir $file.tmp; page
expect 'another GET still does not import' "$(ls $file 2>/dev/null)" ''
import_now
expect 'the next explicit import copies: the settings' "$(held)" '{"docker":{"schedule":"weekly","hour":4,"minute":5,"weekday":3,"day":1,"cron":"","mode":"selected","selected":["second","123"],"policies":[{"id":"auto","name":"Automatic","action":"auto","days":0},{"id":"off","name":"Off","action":"never","days":0}],"default":"off","assigned":[],"notify":false},"plugins":{"schedule":"custom","hour":0,"minute":30,"weekday":0,"day":1,"cron":"15 2 31 * *","mode":"selected","selected":["app.plg"],"delay":5,"notify":true}}'
expect 'the page shows them, says that it copied, and has nothing to apply' "$(chosen "$d") $(chosen "$p") $(shown "$notice") $(browse 'return apply()')" "weekly|3|1|4|5||selected custom|0|1|0|30|15 2 31 * *|5|notify|selected $copied|$copied $none"
expect 'the schedules are in force' "$(sed -n 's|^\(.*\) /usr.*/scripts/\(update_[a-z]*\) .*|\1 \2|p' /etc/cron.d/root | tr '\n' ';')" '5 4 * * 3 update_containers;15 2 31 * * update_plugins;'
expect 'the scripts are hooks, and a hook that was there is kept' "$(cd $flash/hooks && cat before-all after-all before/second after/api)" "$(printf 'echo stopping/stop_all\ntrue\ntrue\necho starting/api')"
# Once: a later visit copies nothing, and a save ends the notice
visit "{$global,\"containers\":{}}" ''; echo '{"docker": {"notify": false}}' > $file; page
expect 'an import asked again, as from a page opened before the first, keeps the settings saved since' "$(curl -s --data csrf_token=compat-test-token $web/plugins/auto.update.ng/include/ImportSettings.php)|$(held)" '{"imported":true,"error":null}|{"docker":{"notify":false}}'
expect 'settings of its own are kept' "$(chosen "$d")|$(shown "count($notice)")" 'off|0|1|1|0||selected|2'
expect 'a save ends the notice' "$(browse 'set(d, "hour", "6"); press(d); await answered(); return reloads()') $(page; shown "count($notice)")$(find $flash -name imported.json)" '1 0'
# Dismiss ends the notice in both tabs for good; with no answer it says so and stays. Dismiss.php answers only a POST
dismissed='d.querySelector(".aung-dismiss button").click(); const all = () => window.document.querySelectorAll(".aung-notice"), said = () => d.querySelector(".aung-dismiss [role=status]")?.textContent;
	for (let i = 0; i < 100 && all().length && !said(); i++) await pause(50); return all().length + (all().length ? " " + said() : "")'
visit "{$global,\"containers\":{}}" ''; mv $docroot/plugins/auto.update.ng/include/Dismiss.php /tmp/
expect 'Dismiss with no answer' "$(browse "$dismissed") $(find $flash -name imported.json | wc -l)" '2 It could not be dismissed. Try again, or apply a change. 1'
mv /tmp/Dismiss.php $docroot/plugins/auto.update.ng/include/
expect 'Dismiss' "$(browse "$dismissed") $(page; shown "count($notice)")$(find $flash -name imported.json) $(curl -s -o /dev/null -w '%{http_code}' $web/plugins/auto.update.ng/include/Dismiss.php)" '0 0 405'
# What cannot be copied is named: a schedule this plugin does not take, a file that cannot be read, a script with no place to go
rm -r $flash/hooks/after && : > $flash/hooks/after
visit "{$global,\"cron\":{\"dockerCronFrequency\":\"hourly\"},\"containers\":{}}" '{"notify"'
expect 'what could not be copied' "$(shown "$d$notice//li")" "The Docker schedule could not be copied: set it on this page.|$old/AutoUpdateSettings.json could not be read: its settings were not copied.|The script $old/scripts/starting/api could not be copied."
expect 'the rest of that file is copied, and the other area has its defaults' "$(chosen "$d") $(chosen "$p")" 'off|0|1|1|0||notify|all off|0|1|0|30||3|notify|selected'
rm $flash/hooks/after
# Each kind of schedule; an hour, a wait and a cron line this plugin does not take, and a custom schedule with no line; a file with no schedule in it
visit "{$global,\"cron\":{\"dockerCronFrequency\":\"custom\",\"dockerCronCustom\":\" 5   4 * * 0 \"}}" '{"notify":"no","delay":"soon","Global":"true","cron":{"pluginCronFrequency":"daily","pluginCronHour":"24","pluginCronMinute":"0"}}'
expect 'a custom line, and an hour that is not one' "$(chosen "$d") $(chosen "$p") $(shown "$p$notice//li")" 'custom|0|1|1|0|5 4 * * 0|notify|all off|0|1|0|30||3|all The wait before a plugin update could not be copied: it is 3 days.|The plugin schedule could not be copied: set it on this page.'
visit "{$global,\"cron\":{\"dockerCronFrequency\":\"custom\",\"dockerCronCustom\":\"0 1 * * mon\"}}" '{"cron":{"pluginCronFrequency":"custom","pluginCronCustom":""}}'
expect 'a cron line with a name in it, and none' "$(shown "$lead/h2") $(shown "$d$notice//li")" 'Plugin updates are off.|Docker updates are off. The Docker schedule could not be copied: set it on this page.|The plugin schedule could not be copied: set it on this page.'
visit "{$global,\"cron\":{\"dockerCronFrequency\":\"daily\",\"dockerCronHour\":\"1\",\"dockerCronMinute\":\"0\"},\"containers\":{}}" '{"notify":"yes","delay":"3","Global":"true","cron":{"pluginCronFrequency":"monthly","pluginCronDayOfMonth":"28","pluginCronHour":"3","pluginCronMinute":"45"}}'
expect 'every day, and a day every month has' "$(shown "$lead/h2") $(shown "$notice")" "Updates 4 of 6 plugins on day 28 of each month at 03:45, after a 3 day wait.|Updates 2 of 5 containers every day at 01:00. $copied|$copied"
visit "{$global,\"cron\":{\"dockerCronFrequency\":\"disabled\"},\"containers\":{}}" '{"notify":"yes","delay":"3","Global":"true"}'
expect 'no schedule to copy' "$(chosen "$d") $(chosen "$p") $(shown "$notice")" "off|0|1|1|0||notify|all off|0|1|0|30||3|notify|all $copied|$copied"
visit "{$global,\"containers\":{}}" '{"delay":"400"}'
expect 'a wait longer than a year' "$(chosen "$p") $(shown "$p$notice//li")" 'off|0|1|0|30||3|notify|selected The wait before a plugin update could not be copied: it is 3 days.'
# A folder with neither file and no script it can copy: nothing is made, and the page says nothing
visit '' ''; expect 'nothing to copy' "$(ls $file $flash/imported.json 2>/dev/null)|$(shown "count($notice) + count(//div[@class='aung-banner'])")" '|0'
rm -r $old $flash/hooks/after/api $flash/hooks/before-all

# Unraid's own test says Docker is stopped: no list to count, and a save keeps the choice it cannot show. Then a Docker that does not answer
saved '{"schedule": "daily", "selected": ["second", "api"]}' '{}'
dockerd=$(cat /var/run/dockerd.pid); rm /var/run/dockerd.pid; page
expect 'Docker is stopped' "$(listed "$d")|$(shown "$d$lead/h2")" 'Containers|Docker is not running, so the container list cannot be read. Runs do nothing until Docker is back.|Updates the selected containers every day at 01:00.'
saved '{"schedule": "daily", "mode": "all"}' '{}'; expect 'Docker is stopped, under All' "$(shown "$d$lead/h2")" 'Updates all containers every day at 01:00.'
saved '{"schedule": "daily", "selected": ["second", "api"]}' '{}'
expect 'Docker is stopped: a save' "$(browse 'd.elements.notify.click(); press(d); await answered(); return reloads()') $(held | grep -c '"selected":\["second","api"\],"policies":.*,"assigned":\[\],"notify":false}')" '1 1'
kill "$dockerd"; wait "$dockerd" 2>/dev/null; echo $$ > /var/run/dockerd.pid; page; rm /var/run/dockerd.pid
expect 'Docker does not answer' "$(listed "$d")" "Containers|Docker's container list could not be read."

# Unraid runs the .page files through eval: PHP's message for them names no file of ours below 7.2
! grep -F "eval()'d code" /var/log/phplog || fail 'PHP reported on code a page ran'
clean
echo "Settings page passed [Unraid $version]"
