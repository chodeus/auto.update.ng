#!/bin/bash
# The later tries of a failed pull on one Unraid version, on the test bed. The wait before a try is a sleep that the test ends.
# Usage: docker_retry_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2015,SC2016  # each chain ends in fail, which exits; the single-quoted code is for sh or PHP to expand
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
T=registry.test/app; plugin=$docroot/plugins/auto.update.ng; flash=/boot/config/plugins/auto.update.ng; settings=$flash/settings.json
mkdir -p $flash && cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'
# sleep, for 100 seconds or more: /tmp/slept gets its seconds and the process that waits, and it ends when the test makes /tmp/wake
real=$(command -v sleep); : > /tmp/slept
printf '#!/bin/sh\ncase $1 in [0-9][0-9][0-9]*) echo "$1 $PPID" >> /tmp/slept; while ! rm /tmp/wake 2>/dev/null; do %s 0.1; done; exit 0;; esac\nexec %s "$@"\n' "$real" "$real" \
	> /usr/local/sbin/sleep && chmod +x /usr/local/sbin/sleep || fail 'no sleep that the test can end'

# run <settings.json's docker group> [<container>...]: a scheduled run, or the page's for those containers. $out is what it printed, $origin when a scheduled run started
run() {
	echo "{\"docker\": $1}" > $settings
	out=$($plugin/scripts/update_containers "${@:2}" 2>&1)
	[ $# -gt 1 ] || origin=$(php -n -r 'echo json_decode((string)file_get_contents($argv[1]), true)["time"] ?? "";' $flash/last-run-docker.json)
}
# slept: what waits has had the time to say so
slept() { for _ in $(seq 50); do [ -s /tmp/slept ] && break; sleep 0.1; done; }
# waits <n> <container>...: one process sleeps 70 minutes, then runs later try <n> for those containers
waits() {
	local n=$1 pid; shift; slept
	expect "what waits for later try $n" "$(wc -l < /tmp/slept)" 1; read -r _ pid < /tmp/slept
	expect "the run of later try $n" "$(tr '\0' ' ' < "/proc/$pid/cmdline")" "sh -c sleep \"\$0\" && exec \"\$@\" 4200 $plugin/scripts/update_containers --retry=$origin,$n $* "
}
alive() { [ -n "$({ tr -d '\0' < "/proc/$1/cmdline"; } 2>/dev/null)" ]; }
# wake: the sleep ends for the try that waits, a second after the run before it as a record's time is in seconds. ended: it has run to its end;
# $out is what syslog has since wake, $pulls the pulls since then. later: both
wake() { slept; sleep 1; asked=$(wc -l < $fakes); said=$(wc -l < /var/log/syslog); tried=''; read -r _ tried < /tmp/slept; [ -n "$tried" ] || fail 'nothing waits for a later try'; : > /tmp/slept; touch /tmp/wake; }
ended() {
	for _ in $(seq 600); do alive "$tried" || break; sleep 0.1; done; ! alive "$tried" || fail 'the later try did not end'
	pulls=$(tail -n "+$((asked + 1))" $fakes | grep -c 'POST /images/create'); out=$(tail -n "+$((said + 1))" /var/log/syslog | sed 's/^auto\.update\.ng: //')
}
later() { wake; ended; }
# follows <what> <log>: the log the last try kept for the Log tab has <log>, that of the run before it, above its own
follows() { [[ $(logged docker-now) == "$2"$'\n''Docker: the failed pulls are tried again'$'\n'* ]] || fail "$1: the log of the run before is not above the try's own: $(logged docker-now | paste -sd '|')"; }
# shown <container>: the Docker tab as it loads: the panel's four counts / the trouble it tells / that container's last run, with no "how long ago"
shown() {
	php -r '$d = "/usr/local/emhttp/plugins"; require "$d/dynamix.docker.manager/include/DockerClient.php";
		foreach (["State", "Settings", "Report", "Lock", "Hooks", "Docker", "Plugins", "Guard", "Cron", "Import", "Page", "Choices"] as $f) require_once "$d/auto.update.ng/include/$f.php";
		$page = new AutoUpdateNG\Page("docker"); $list = AutoUpdateNG\Choices::containers(new AutoUpdateNG\Docker(new DockerClient, new DockerTemplates), $page->settings);
		$x = new DOMDocument; @$x->loadHTML("<?xml encoding=\"UTF-8\"><div>" . $page->summary($list) . $list->html() . "</div>"); $p = new DOMXPath($x);
		$text = fn(string $q): string => implode("|", array_map(fn($n) => trim(preg_replace("/\s+/", " ", $n->textContent)), iterator_to_array($p->query($q))));
		echo $text("//div[@class=\"aung-num\"]/strong"), " / ", $text("//div[@class=\"aung-run\"]/p"), " / ",
			preg_replace("/, \d+ minutes? ago/", "", $text("//li[.//input/@value=\"$argv[1]\"]//p[starts-with(@class, \"aung-result\")]"));' "$1"
}
# window: what the window of an update the page started shows: whether a run goes, then each container its lines call updated
window() {
	php -r '$_GET = ["area" => "docker", "now" => "1"]; require $argv[1];' $plugin/include/Log.php \
		| php -n -r '$log = json_decode(stream_get_contents(STDIN), true); echo var_export($log["running"] ?? null, true), " ", implode(" ", preg_grep("/: updated$/", $log["lines"] ?? []));'
}
limit='toomanyrequests: rate limit'; all='{"schedule": "daily", "mode": "all"}'

image $T/web:latest web1; managed first $T/web:latest; managed second $T/web:latest
# A pull fails in a scheduled run: the run tells when it is tried again, and the later try updates once the registry answers
remote $T/web:latest web2; remote $T/web:latest error 200 "$limit"
run "$all"; try_at docker; waits 1 first second; says 'a failed pull' "first: not updated: pull failed, next try at $at: $limit"
told 'a failed pull' '2 were not updated.' "Not updated<br>• first: pull failed, next try at $at: check the Log tab<br>• second: pull failed, next try at $at: check the Log tab"
notified 'a failed pull' warning 'Docker: 2 not updated'; wait="pull failed, next try at $at: check the Log tab"
expect 'a failed pull: the page' "$(shown first)" "0|2|0|0 / first: $wait|second: $wait / Last run Not updated: $wait"
before=$(logged docker); remote $T/web:latest web2; later; says 'the later try' 'first: updated'; says 'the later try' 'second: updated'
expect 'nothing waits after a try that worked' "$(cat /tmp/slept)" ''; notified 'the later try' normal 'Docker: 2 updated'
# The page tells what came of it, and the Log tab still has the scheduled run's log
expect 'the later try: the page' "$(shown first)" '2|0|0|0 /  / Last run Updated'; follows 'the later try' "$before"

# No answer from the registry, so no flag either: at the later try it answers, and no container has an update. Nothing is left to tell
remote $T/web:latest web2 unchecked; remote $T/web:latest error 500 'no such host'; run "$all"; try_at docker; waits 1 first second
says 'a registry that is away' "first: could not check: pull failed, next try at $at: no such host"; wait="pull failed, next try at $at: check the Log tab"
expect 'a registry that is away: the page' "$(shown first)" "0|0|0|2 / first: $wait|second: $wait / Last run Could not check: $wait"
notified 'a registry that is away' warning 'Docker: 2 could not check'; before=$(logged docker); remote $T/web:latest web2; later
expect 'a try with nothing to update' "$pulls $(cat /tmp/slept)" '1 '; notified 'a try with nothing to update'
expect 'a try with nothing to update: the page' "$(shown first)" '0|0|0|0 /  / '; follows 'a try with nothing to update' "$before"

# It fails again at each try: the middle one tells nobody, the last one reports it with no next try
remote $T/web:latest web3; remote $T/web:latest error 200 "$limit"
run "$all"; notified 'the scheduled run' warning 'Docker: 2 not updated'; later; waits 2 first second
try_at docker-now; says 'a try that fails again' "first: not updated: pull failed, next try at $at: $limit"; notified 'a try that only fails again'
wait="pull failed, next try at $at: check the Log tab"; expect 'a try that fails again: the page' "$(shown first)" "0|2|0|0 / first: $wait|second: $wait / Last run Not updated: $wait"
before=$(logged docker-now); later; says 'the last try' "first: not updated: pull failed: $limit"; says 'the last try' "second: not updated: pull failed: $limit"
notified 'the last try' warning 'Docker: 2 not updated'; expect 'nothing waits after the last try' "$(cat /tmp/slept)" ''; wait='pull failed: check the Log tab'
expect 'the last try: the page' "$(shown first)" "0|2|0|0 / first: $wait|second: $wait / Last run Not updated: $wait"; follows 'the last try' "$before"

# One tag answers at the first try and the other does not: that try has an update to tell, and the second try is for the other tag alone
image $T/db:latest db1; managed third $T/db:latest; remote $T/db:latest db2; remote $T/db:latest error 404 'manifest unknown'
run "$all"; notified 'two tags' warning 'Docker: 3 not updated'; waits 1 first second third
remote $T/web:latest web3; later; waits 2 third; says 'the tag that answers' 'second: updated'
try_at docker-now; says 'the tag that does not' "third: not updated: pull failed, next try at $at: manifest unknown"
notified 'a try with an update to tell' warning 'Docker: 2 updated, 1 not updated'

# A newer scheduled run has its own tries: the try that still waits from the run before it pulls nothing and leaves both records as they are
sleep 1; remote $T/db:latest db2; run "$all"; says 'a newer scheduled run' 'third: updated'; notified 'a newer scheduled run' normal 'Docker: 1 updated'
records=$(cat $flash/last-run-docker*.json | md5sum); later
expect 'a try after a newer scheduled run' "$pulls $(cat $flash/last-run-docker*.json | md5sum)" "0 $records"; notified 'a try after a newer scheduled run'
grep -qxF 'auto.update.ng: Docker: a scheduled run has started since: the failed pulls of the run before it are not tried again' /var/log/syslog \
	|| fail 'no line in syslog from the try after a newer scheduled run'

# The schedule changes before a try: a container switched off since is left, and with the schedule off nothing is tried
remote $T/web:latest web4; remote $T/web:latest error 200 "$limit"; run "$all"; notified 'the scheduled run' warning 'Docker: 2 not updated'
echo '{"docker": {"schedule": "daily", "selected": ["second"]}}' > $settings; remote $T/web:latest web4; later
says 'a container still selected' 'second: updated'; unsaid 'a container switched off since' 'first: '; notified 'a try for one of the two' normal 'Docker: 1 updated'
expect 'a container switched off since: the page' "$(shown first)" '1|0|0|0 /  / '
remote $T/web:latest web5; remote $T/web:latest error 200 "$limit"; run '{"schedule": "daily", "selected": ["first"]}'; waits 1 first
notified 'the scheduled run' warning 'Docker: 1 not updated'; echo '{"docker": {"selected": ["first"]}}' > $settings; remote $T/web:latest web5; later
expect 'the schedule switched off' "$pulls|$out" '0|Docker: the schedule no longer updates the containers whose pull failed: nothing was tried again'; notified 'the schedule switched off'
expect 'the schedule switched off: the page' "$(shown first)" '0|0|0|0 /  / '

# The page's run has no later try
remote $T/web:latest error 200 "$limit"; run '{"schedule": "daily", "mode": "all"}' first; says "the page's run" "first: not updated: pull failed: $limit"
expect "nothing waits after the page's run" "$(cat /tmp/slept)" ''; notified "the page's run" warning 'Docker: 1 not updated'

# A try comes due while the page's run goes: it waits for that run, and for the update's window, which asks every 3 seconds, to see its own run end
run "$all"; notified 'the scheduled run' warning 'Docker: 2 not updated'; remote $T/web:latest web5; start second
mkdir -p $hooks/before; echo 'touch /tmp/waiting; while [ ! -e /tmp/go ]; do sleep 0.1; done' > $hooks/before/first
sleep 1; $plugin/scripts/update_containers first > /tmp/page-run 2>&1 & page=$!
for _ in $(seq 100); do [ -e /tmp/waiting ] && break; sleep 0.1; done; [ -e /tmp/waiting ] || fail "the page's run did not reach its hook: $(cat /tmp/page-run)"
wake; sleep 2; touch /tmp/go; wait "$page"; notified "the page's run" normal 'Docker: 1 updated'; sleep 3
expect "the update's window, 3 seconds after its run" "$(window)" 'false first: updated'
ended; says "the try after the page's run" 'second: updated'
notified "the try after the page's run" normal 'Docker: 1 updated'
expect "the try after the page's run: the page keeps that run's result" "$(shown first)" '2|0|0|0 /  / Last run Updated'

# A try comes due just after the page's run ended: that run's window still sees its own run end
remote $T/web:latest web6; remote $T/web:latest error 200 "$limit"; run "$all"; notified 'the scheduled run' warning 'Docker: 2 not updated'
remote $T/web:latest web6; run "$all" first; notified "the page's run" normal 'Docker: 1 updated'; wake; sleep 3
expect "the update's window, when a try came due as its run ended" "$(window)" 'false first: updated'
ended; says 'the try after a run that had just ended' 'second: updated'; notified 'the try after a run that had just ended' normal 'Docker: 1 updated'
clean
echo "Docker retry passed [Unraid $version]"
