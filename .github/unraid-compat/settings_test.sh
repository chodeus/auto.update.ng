#!/bin/bash
# The plugin's settings store on one Unraid version: its save address behind Unraid's own token check, and its cron
# files through Unraid's own update_cron. Usage: settings_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2012,SC2015,SC2016  # ls lists files the test made; each chain ends in fail, which exits; the single-quoted code is PHP's to expand
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
plugin=$docroot/plugins/auto.update.ng; flash=/boot/config/plugins/auto.update.ng; file=$flash/settings.json; live=/etc/cron.d/root
url=http://127.0.0.1:8081/plugins/auto.update.ng/include/Save.php
mkdir -p $flash && cron "$1" && touch /var/log/plugins/auto.update.ng.plg && cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'
# Unraid's web server: PHP with Unraid's prepend file, which checks the token of a POST
php -S 127.0.0.1:8081 -t $docroot > /var/log/web.log 2>&1 &
for _ in $(seq 100); do curl -s -o /dev/null http://127.0.0.1:8081/robots.txt && break; sleep 0.1; done

# sent [<area>.<key>=<JSON value>]... [-<area>.<key>]...: every setting as the page sends it, with those changed or left out
sent() {
	php -n -r '$both = ["notify" => true, "selected" => ["a b"], "mode" => "selected", "cron" => "", "day" => 1, "weekday" => 0, "minute" => 0, "hour" => 1, "schedule" => "off"];
		$s = ["docker" => $both + ["assigned" => ["a b" => "slow"], "default" => "off", "policies" => [["id" => "slow", "name" => "Slow", "action" => "auto", "days" => 0], ["id" => "off", "name" => "Off", "action" => "never", "days" => 0]]],
			"plugins" => $both + ["delay" => 3]];
		foreach (array_slice($argv, 1) as $change) {
			[$path, $value] = explode("=", $change, 2) + [1 => null]; [$area, $key] = explode(".", ltrim($path, "-"));
			if ($path[0] === "-") unset($s[$area][$key]); else $s[$area][$key] = json_decode($value);
		}
		echo json_encode($s);' -- "$@"
}
# post <settings> [token]: the page's save request. $code is the HTTP status, $body the answer
post() {
	body=$(curl -s -w '\n%{http_code}' --data-urlencode "settings=$1" --data-urlencode "csrf_token=${2-compat-test-token}" $url) || fail 'no answer to the save request'
	code=${body##*$'\n'}; body=${body%$'\n'*}
}
# said <key>: that part of the answer
said() { php -n -r '$v = json_decode($argv[1], true)[$argv[2]] ?? null; echo is_string($v) ? $v : json_encode($v);' -- "$body" "$1"; }
# saved <what> <changes>...: the answer says saved and carries what was sent, and so does the flash
saved() {
	local what=$1 json; shift; json=$(sent "$@"); post "$json"
	expect "$what: the answer" "$code $(said saved) $(said error)" '200 true null'
	php -n -r '$sent = json_decode($argv[1], true);
		exit($sent == json_decode($argv[2], true)["settings"] && $sent == json_decode(file_get_contents($argv[3]), true) ? 0 : 1);' -- "$json" "$body" $file \
		|| fail "$what: sent $json, answered $body, the flash holds $(cat $file)"
}
# refused <what> <reason> <changes>...: the answer says not saved and why; the settings, the cron files and the crontab are as they were
refused() {
	local what=$1 why=$2 before; shift 2; before=$(cat $file $flash/*.cron $live 2>&1)
	post "$(sent "$@")"; expect "$what: the answer" "$code $(said saved) $(said error)" "200 false $why"
	expect "$what: what is kept" "$(cat $file $flash/*.cron $live 2>&1)" "$before"
}
# cronjobs: the system crontab's lines of ours, each as its five fields and its script
cronjobs() { sed -n "s|^\(.*\) $plugin/scripts/\(.*\) > /dev/null 2>&1\$|\1 \2|p" $live 2>/dev/null | tr '\n' ';'; }

# Without Unraid's token nothing is saved: Unraid answers nothing at all up to 7.3, and says why from 7.4. A GET saves nothing either
post "$(sent 'docker.schedule="daily"')" wrong
case "$code:$body" in 200:|403:*csrf_token*) ;; *) fail "a wrong token: answered $code $body" ;; esac
expect 'a wrong token' "$(ls $flash)" ''
code=$(curl -s -o /dev/null -w '%{http_code}' -G --data-urlencode "settings=$(sent)" --data-urlencode csrf_token=compat-test-token $url)
expect 'a GET' "$code $(ls $flash)" '405 '

# Each kind of schedule becomes its cron line: in its file, and in the system crontab through Unraid's update_cron
saved 'daily' 'docker.schedule="daily"' docker.minute=30
expect 'daily' "$(cat $live)" "$(printf '# Auto Update NG, from its settings\n30 1 * * * %s/scripts/update_containers > /dev/null 2>&1' $plugin)"
expect 'daily: the files' "$(ls $flash | tr '\n' ' ')" 'docker.cron settings.json '
saved 'weekly and monthly' 'docker.schedule="monthly"' docker.hour=0 docker.day=28 'plugins.schedule="weekly"' plugins.hour=4 plugins.minute=15 plugins.weekday=3
expect 'weekly and monthly' "$(cronjobs)" '0 0 28 * * update_containers;15 4 * * 3 update_plugins;'
saved 'custom' 'docker.schedule="custom"' 'docker.cron="*/30 0-6,22-23 1,15 * 1-5/2"' 'plugins.cron="5 4 * * 0"'
expect 'custom, and a cron line that is kept while the schedule is off' "$(cronjobs) $(ls $flash | tr '\n' ' ')" '*/30 0-6,22-23 1,15 * 1-5/2 update_containers; docker.cron settings.json '
inodes=$(stat -c %i $file $flash/docker.cron)
saved 'the same again' 'docker.schedule="custom"' 'docker.cron="*/30 0-6,22-23 1,15 * 1-5/2"' 'plugins.cron="5 4 * * 0"'
expect 'what did not change is not written again' "$(stat -c %i $file $flash/docker.cron)" "$inodes"
saved 'off'; expect 'off: no cron file, and no crontab' "$(ls $flash) $(ls $live 2>/dev/null)" 'settings.json '

# With a policy in use that waits, a schedule rarer than daily gets a daily look half a day from its hour
policies='docker.mode="policies"'; wait='docker.policies=[{"id":"slow","name":"Slow","action":"auto","days":3},{"id":"off","name":"Off","action":"never","days":0}]'
saved 'weekly, with a wait' 'docker.schedule="weekly"' docker.hour=14 docker.minute=5 "$policies" "$wait"; expect 'weekly, with a wait' "$(cronjobs)" '5 14 * * 0 update_containers;5 2 * * * update_containers --look;'
saved 'daily, with a wait' 'docker.schedule="daily"' "$policies" "$wait"; expect 'daily, with a wait' "$(cronjobs)" '0 1 * * * update_containers;'
saved 'weekly, with a wait no container has' 'docker.schedule="weekly"' "$policies" "$wait" 'docker.assigned={}'; expect 'weekly, with a wait no container has' "$(cronjobs)" '0 1 * * 0 update_containers;'
for mode in all selected; do saved "weekly, $mode" 'docker.schedule="weekly"' "docker.mode=\"$mode\"" "$wait"; expect "weekly, $mode: no wait, whatever policies are saved" "$(cronjobs)" '0 1 * * 0 update_containers;'; done

# What is not a whole set of allowed settings is refused, and nothing changes
saved 'a schedule to keep' 'docker.schedule="daily"' 'plugins.schedule="weekly"'
refused 'hour 24' 'docker.hour has a value that is not allowed' docker.hour=24
refused 'a number sent as text' 'docker.minute has a value that is not allowed' 'docker.minute="5"'
refused 'weekday 7' 'plugins.weekday has a value that is not allowed' plugins.weekday=7
refused 'a day that not every month has' 'plugins.day has a value that is not allowed' plugins.day=29
refused 'an unknown schedule' 'docker.schedule has a value that is not allowed' 'docker.schedule="hourly"'
refused 'custom with no cron line' 'docker: a custom schedule needs a cron line' 'docker.schedule="custom"'
for line in '0 1 * *' '0 1 * * * *' '60 1 * * *' '0 24 * * *' '0 1 0 * *' '0 1 * 13 *' '0 1 * * 7' '0 1 * * mon' '5-1 1 * * *' '*/0 1 * * *' \
	'5/2 1 * * *' '0  1 * * *' ' 0 1 * * *' '0 1 * * *; reboot' $'0 1 * * 1\n' '@daily'; do
	refused "the cron line '$line'" 'plugins.cron has a value that is not allowed' "plugins.cron=$(php -n -r 'echo json_encode($argv[1]);' -- "$line")"
done
refused 'names that are not a list' 'docker.selected has a value that is not allowed' 'docker.selected={"a": "b"}'
refused 'policies for plugins' 'plugins.mode has a value that is not allowed' 'plugins.mode="policies"'; refused 'a mode there is not' 'docker.mode has a value that is not allowed' 'docker.mode="policy"'
refused 'a policy that is no text' 'docker.assigned has a value that is not allowed' 'docker.assigned={"a": 5}'
refused 'a default that is not in the list' 'docker: the default policy is not in the list' 'docker.default="gone"'
p='"action":"auto","days":0'; for list in '[]' '{"a":1}' "[{\"id\":\"A\",\"name\":\"x\",$p}]" "[{\"id\":\"off\",\"name\":\" \",$p}]" "[{\"id\":\"off\",\"name\":\"$(printf 'x%.0s' {1..41})\",$p}]" "[{\"id\":\"off\",\"name\":\"x\",$p},{\"id\":\"off\",\"name\":\"y\",$p}]" \
	"[{\"id\":\"off\",\"name\":\"x\",$p},{\"id\":\"b\",\"name\":\"X\",$p}]" "[{\"id\":\"off\",\"name\":\"été\",$p},{\"id\":\"b\",\"name\":\"ÉTÉ\",$p}]" '[{"id":"off","name":"x","action":"later","days":0}]' '[{"id":"off","name":"x","action":"auto","days":366}]' '[{"id":"off","name":"x","action":"auto","days":"3"}]' '[{"id":"off","name":"x","action":"auto"}]'; do
	refused "the policies $list" 'docker.policies has a value that is not allowed' "docker.policies=$list"
done
saved 'a name in other letters, as long as it may be' "docker.policies=[{\"id\":\"off\",\"name\":\"$(printf 'ö%.0s' {1..40})\",$p}]" 'docker.assigned={"123":"off","0":"off"}'
saved 'a schedule to keep' 'docker.schedule="daily"' 'plugins.schedule="weekly"'
refused 'a setting left out' 'docker does not hold each of its settings and nothing else' -docker.notify
refused 'a setting it does not have' 'plugins does not hold each of its settings and nothing else' plugins.extra=1
refused 'a group it does not have' 'what was sent is not a set of settings' other.x=1
post "$(php -n -r '$s = json_decode($argv[1], true); $s["docker"] = 5; echo json_encode($s);' -- "$(sent)")"
expect 'a group that is a number' "$code $(said saved) $(said error)" '200 false docker does not hold each of its settings and nothing else'
post 'no JSON'; expect 'no JSON' "$code $(said saved) $(said error)" '200 false what was sent is not a set of settings'
expect 'the schedule to keep' "$(cronjobs)" '0 1 * * * update_containers;0 1 * * 0 update_plugins;'

# The flash cannot be written: the answer says which file, and what is in force
mkdir $file.tmp; refused 'settings that cannot be written' "$file could not be written" docker.hour=5; rmdir $file.tmp
half='The settings are saved, but the schedule could not be set:'
mkdir $flash/plugins.cron.tmp; post "$(sent 'docker.schedule="daily"' docker.hour=6 'plugins.schedule="daily"')"
expect 'a cron file that cannot be written' "$code $(said saved) $(said error)" "200 false $half $flash/plugins.cron could not be written"
expect 'a cron file that cannot be written: the settings and the other schedule' "$(grep -c '"hour": 6' $file) $(cronjobs)" '1 0 6 * * * update_containers;0 1 * * 0 update_plugins;'
rmdir $flash/plugins.cron.tmp; saved 'the same save again' 'docker.schedule="daily"' docker.hour=6 'plugins.schedule="daily"'
expect 'the same save again sets the schedule' "$(cronjobs)" '0 6 * * * update_containers;0 1 * * * update_plugins;'
rm $flash/plugins.cron; mkdir -p $flash/plugins.cron/kept; post "$(sent 'docker.schedule="daily"' docker.hour=6)"
expect 'a cron file that cannot be removed' "$(said saved) $(said error)" "false $half $flash/plugins.cron could not be removed"
rm -r $flash/plugins.cron /etc/cron.d; post "$(sent 'docker.schedule="daily"' docker.hour=7)"
case "$(said saved) $(said error)" in "false $half Unraid's update_cron ended with an error: "*' No such file or directory'*) ;; *) fail "cron's folder is gone: answered $body" ;; esac

# Settings saved before there were policies: the same choice, and the two policies of a fresh install next to it
group() { php -r 'require $argv[1]; $d = AutoUpdateNG\Settings::load($argv[2])["docker"]; echo json_encode([$d["mode"], $d["selected"], array_column($d["policies"], "days", "id"), $d["default"], $d["assigned"], $d["hour"]]);' $plugin/include/Settings.php $file; }
echo '{"docker": {"mode": "selected", "selected": ["web", "123"], "hour": 4}}' > $file; expect 'settings from before the policies' "$(group)" '["selected",["web","123"],{"auto":0,"off":0},"off",[],4]'

# A settings file changed by hand into a custom schedule with no cron line stops a run with the reason
why="Plugins: could not check: the run stopped: $file: plugins: a custom schedule needs a cron line"
echo '{"plugins": {"schedule": "custom"}}' > $file; out=$($plugin/scripts/update_plugins 2>&1)
expect 'a file changed by hand' "$? $(tr '\n' ';' <<< "$out")" "1 $why;Plugins: 1 could not check;"
notified 'a file changed by hand' warning 'Plugins: 1 could not check'
expect 'a stopped run is left for the page' "$(kept plugins)" "{\"counts\":{\"updated\":0,\"not updated\":0,\"needs attention\":0,\"could not check\":1},\"lines\":[\"$why\"],\"ended\":\"Plugins: 1 could not check\"}"

# A line that is not UTF-8, as a program's error can be, is kept readable
php -n -r 'require $argv[1]; exit((new AutoUpdateNG\State($argv[2]))->save(["said" => "caf\xe9"]) ? 0 : 1);' $plugin/include/State.php $flash/said.json
expect 'a line that is not UTF-8' "$? $(php -n -r 'echo json_encode(json_decode(file_get_contents($argv[1]), true));' $flash/said.json)" '0 {"said":"caf\ufffd"}'

clean
echo "Settings passed [Unraid $version]"
