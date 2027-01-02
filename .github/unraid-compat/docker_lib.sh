#!/bin/bash
# Sourced by a test: one Unraid version in this container, its own PHP files from <webgui-tree>, with Docker and the
# registry of registry.test from fake/engine.sh, or from the engine file named. Usage: . docker_lib.sh <webgui-tree> <unraid-version> [<engine file>]
# shellcheck disable=SC2015,SC2016  # each chain ends in fail, which exits; the single-quoted code is PHP's to expand
version=$2; here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
docroot=/usr/local/emhttp; dockerman=$docroot/plugins/dynamix.docker.manager
templates=/boot/config/plugins/dockerMan/templates-user; fake=/var/lib/aung-fake; fakes=/var/log/aung-fakes.log
hooks=/boot/config/plugins/auto.update.ng/hooks
fail() { echo "FAILED [Unraid $version]: $*"; exit 1; }
# It replaces system files and the Docker socket: a fresh Docker container with no network (loopback, and the bridge of
# the harness's own Docker), never a host
nets=$(cd /sys/class/net 2>/dev/null && echo *)
if [ ! -f /.dockerenv ] || [ -e /etc/unraid-version ] || [ -d /boot/config ] || { [ "$nets" != lo ] && [ "$nets" != 'docker0 lo' ]; }; then
	echo 'Refusing to run outside a fresh Docker container with no network' >&2; exit 2
fi

# Unraid's /usr/local/emhttp from the webGUI checkout, and the state its Docker manager reads
[ -f "$1/emhttp/plugins/dynamix.docker.manager/include/DockerClient.php" ] || fail "no Unraid Docker manager under $1"
mkdir -p $docroot /var/local/emhttp $templates /boot/config/plugins/dynamix /var/lib/docker $fake /var/run /tmp/notifications/unread /tmp/notifications/archive \
	&& cp -a "$1/emhttp/." $docroot/ && touch /var/run/aung-fake-unraid || fail 'could not lay out the Unraid folders'
printf 'version="%s"\n' "$version" > /etc/unraid-version
printf 'version="%s"\nNAME="Tower"\ntimeZone="Etc/UTC"\ncsrf_token="compat-test-token"\n' "$version" > /var/local/emhttp/var.ini
printf '[eth0]\nIPADDR:0="192.0.2.10"\n' > /var/local/emhttp/network.ini
printf 'DOCKER_ENABLED="yes"\n' > /boot/config/docker.cfg
# PHP as Unraid's php.ini sets it, for scripts too: short tags and Unraid's prepend file; errors to a log, never into the output
printf 'short_open_tag=On\nauto_prepend_file=%s\ndisplay_errors=Off\nlog_errors=On\nerror_log=/var/log/phplog\nerror_reporting=E_ALL\n' \
	$docroot/webGui/include/local_prepend.php > "$PHP_INI_DIR/conf.d/zz-fake-unraid.ini"
: > /var/log/phplog; : > $fakes

# Unraid's scripts run as #!/usr/bin/php; ip is the OS image's, in the one form ipaddr() asks from 7.1
ln -sf "$(command -v php)" /usr/bin/php
cat > /usr/sbin/ip <<'STUB'
#!/bin/bash
[ "$#:$*" = '7:-4 -br addr show eth0 scope global' ] && echo 'eth0             UP             192.0.2.10/24 ' && exit 0
echo "ip UNKNOWN $* ($# arguments)" >> /var/log/aung-fakes.log; exit 1
STUB
chmod +x /usr/sbin/ip
# Unraid logs through logger, in one form: the lines go to /var/log/syslog as "tag: line"
printf '#!/bin/sh\n[ $# = 4 ] && [ "$1" = -t ] && [ "$3" = -- ] && echo "$2: $4" >> /var/log/syslog && exit 0\necho "logger UNKNOWN $*" >> %s; exit 1\n' $fakes \
	> /usr/local/sbin/logger && chmod +x /usr/local/sbin/logger
# The registry answers Unraid's update check over HTTPS, on a certificate this container trusts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj /CN=registry.test \
	-addext subjectAltName=DNS:registry.test -keyout $fake/registry.key -out $fake/registry.crt 2>/dev/null \
	&& cat $fake/registry.crt $fake/registry.key > $fake/registry.pem && cat $fake/registry.crt >> /etc/ssl/certs/ca-certificates.crt \
	&& echo '127.0.0.1 registry.test' >> /etc/hosts || fail 'no certificate for the fake registry'
# The engine: /usr/bin/docker, Docker's socket and dockerd's pid file, the registry, and remote()
# shellcheck source=.github/unraid-compat/fake/engine.sh
. "${3:-$here/fake/engine.sh}"

expect() { [ "$2" = "$3" ] || fail "$1: got '$2', not '$3'"; } # expect <what> <actual> <expected>
out='' # a test's run() leaves here what the run printed
says() { grep -qxF -- "$2" <<< "$out" || fail "$1: no line '$2' in: $out"; } # says <what> <whole line>
unsaid() { ! grep -qF -- "$2" <<< "$out" || fail "$1: '$2' in: $out"; }      # unsaid <what> <text>
# told <what> <description> <message>: the run's notification as Unraid archives it (its \\n as <br>); call it before notified
told() {
	local f; f=$(cat /tmp/notifications/archive/*.notify 2>/dev/null)
	expect "$1" "$(sed -nE 's/^description=//p' <<< "$f" | sed -E 's/^"(.*)"$/\1/') | $(sed -nE 's/^message=//p' <<< "$f" | sed -E 's/^"(.*)"$/\1/')" "$2 | $3"
}
# notified <what> [<level> <subject>]: the run left this one notification, linked to the settings page, or none; then they are cleared. Unraid quotes the values from 7.2
notified() {
	expect "$1" "$(cat /tmp/notifications/unread/*.notify 2>/dev/null | grep -E '^(importance|link|subject)=' | sort | tr -d '"' | tr '\n' ' ')" "${2:+importance=$2 link=/Settings/AutoUpdateNG subject=$3 }"
	rm -f /tmp/notifications/*/*.notify
}
# kept <docker|plugins>: what that area's last run left for the settings page; its time is checked here and left out, its log is logged's
kept() {
	php -n -r '$r = json_decode((string)file_get_contents($argv[1]), true);
		echo abs(time() - ($r["time"] ?? 0)) < 900 ? "" : "NO TIME OF THIS RUN ", json_encode(array_diff_key($r, ["time" => 0, "log" => 0]), JSON_UNESCAPED_SLASHES);' \
		"/boot/config/plugins/auto.update.ng/last-run-$1.json"
}
# try_at <docker|docker-now>: $at becomes the time the last scheduled Docker run (docker-now: the last one for named containers) gave for the next try
# of its failed pulls, which must be 70 minutes after a moment of that run: after its start, or after now
try_at() {
	at=$(php -r '$run = json_decode((string)file_get_contents($argv[1]), true); preg_match("/: pull failed, next try at (\d\d:\d\d)/", implode("\n", $run["lines"] ?? []), $m);
		foreach ([$run["time"] ?? 0, time()] as $t) if (($m[1] ?? "") === date("H:i", $t + 4200)) { echo $m[1]; break; }' "/boot/config/plugins/auto.update.ng/last-run-$1.json")
	[ -n "$at" ] || fail "the last run names no next try 70 minutes after it: $out"
}
# logged <docker|plugins>: the log that area's last run kept for the Log tab, a line each
logged() { php -n -r 'echo implode("\n", json_decode((string)file_get_contents($argv[1]), true)["log"] ?? ["NO LOG"]);' "/boot/config/plugins/auto.update.ng/last-run-$1.json"; }
# cron <webgui-tree>: Unraid's own update_cron, which takes the cron files of each plugin in /var/log/plugins; crontab stands in
# for cron itself, in the two forms update_cron uses
cron() {
	[ -f "$1/sbin/update_cron" ] || fail "no update_cron under $1"
	mkdir -p /var/log/plugins /etc/cron.d && install -m 755 "$1/sbin/update_cron" /usr/local/sbin/update_cron || fail 'update_cron did not install'
	cat > /usr/bin/crontab <<'STUB'
#!/bin/bash
[ "$#:$1:$2:$3" = '3:-c:/etc/cron.d:-' ] && { cat > /etc/cron.d/root; exit; }
[ "$#:$1:$2:$3" = '3:-c:/etc/cron.d:-d' ] && { rm -f /etc/cron.d/root; exit; }
echo "crontab UNKNOWN $*" >> /var/log/aung-fakes.log; exit 1
STUB
	chmod +x /usr/bin/crontab
}
engine() { curl -s --unix-socket /var/run/docker.sock -X "$1" "http://docker$2"; } # engine <method> <path>
# answer <key> <method> <path>: one value of Docker's JSON answer, or nothing
answer() { engine "$2" "$3" | php -r 'echo json_decode(stream_get_contents(STDIN), true)[$argv[1]] ?? "";' "$1"; }
# image <tag> <label>: the registry holds image <label> for the tag, and Docker has pulled it
image() { remote "$1" "$2"; engine POST "/images/create?fromImage=$1" | grep -q '"Status: ' || fail "image $*"; }
# flags <name>...: the update flag Unraid's Docker page shows for each container (getAllInfo()'s 'updated'), space-separated
flags() { php -r 'require "/usr/local/emhttp/plugins/dynamix.docker.manager/include/DockerClient.php"; $i = (new DockerTemplates)->getAllInfo();
	foreach (array_slice($argv, 1) as $n) echo $i[$n]["updated"] ?? "none", " ";' "$@"; }
# inspect <name> <key>...: one value of Docker's own inspect answer
inspect() {
	engine GET "/containers/$1/json" | php -r '$v = json_decode(stream_get_contents(STDIN), true);
		foreach (array_slice($argv, 1) as $k) $v = $v[$k] ?? null;
		echo is_bool($v) ? var_export($v, true) : $v;' "${@:2}"
}
# managed <name> <tag> [network]: a container as Unraid's Docker manager makes it from a template, left stopped (never started, from webgui PR #2824)
managed() {
	printf '<?xml version="1.0"?>\n<Container version="2">\n  <Name>%s</Name>\n  <Repository>%s</Repository>\n  <Network>%s</Network>\n</Container>\n' \
		"$1" "$2" "${3:-bridge}" > "$templates/my-$1.xml"
	$dockerman/scripts/rebuild_container "$1" >/dev/null && [[ "$(inspect "$1" State Status)" =~ ^(exited|created)$ ]] || fail "Unraid's rebuild_container did not make $1"
}
start() { engine POST "/containers/$1/start" >/dev/null; expect "start of $1" "$(inspect "$1" State Status)" running; }
# hooked <before|after> <container> <target>/<stop?t=1|start>: that hook of <container> asks Docker to stop or start <target>, and fails when Docker refuses
hooked() { mkdir -p "$hooks/$1"; echo "curl -sf --unix-socket /var/run/docker.sock -X POST 'http://docker/containers/$3'" > "$hooks/$1/$2"; }
# The end of every scenario: the fakes knew every request, and no file of this repository or of the plugin raised a PHP message
clean() {
	! grep UNKNOWN $fakes || fail 'a fake met a request it does not know'
	! grep -F -e "$here" -e "${here%/.github/unraid-compat}/tests/" -e /plugins/auto.update.ng/ /var/log/phplog || fail 'PHP reported on a file of this repository'
}
