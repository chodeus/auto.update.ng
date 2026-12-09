#!/bin/bash
# The plugin's Docker run on one Unraid version, on the test bed. Usage: docker_run_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2015  # the last link of each chain is fail, which exits
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
T=registry.test/app; plugin=$docroot/plugins/auto.update.ng; settings=/boot/config/plugins/auto.update.ng/settings.json
mkdir -p "$(dirname $settings)" && cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'

# run [settings.json's docker group]: one run. $out is what it printed, $status its exit, $pulls the pulls it asked Docker for
run() {
	if [ -n "${1:-}" ]; then echo "{\"docker\": $1}" > $settings; else rm -f $settings; fi
	local before; before=$(wc -l < $fakes)
	out=$($plugin/scripts/update_containers 2>&1); status=$?
	pulls=$(tail -n "+$((before + 1))" $fakes | grep -c 'POST /images/create')
}
says() { grep -qxF -- "$2" <<< "$out" || fail "$1: no line '$2' in: $out"; } # says <what> <whole line>
unsaid() { ! grep -qF -- "$2" <<< "$out" || fail "$1: '$2' in: $out"; }      # unsaid <what> <text>
# notified <what> [<level> <subject>]: the run left this one notification, or none; then they are cleared. Unraid quotes the values from 7.2
notified() {
	expect "$1" "$(cat /tmp/notifications/unread/*.notify 2>/dev/null | grep -E '^(importance|subject)=' | sort | tr -d '"' | tr '\n' ' ')" "${2:+importance=$2 subject=$3 }"
	rm -f /tmp/notifications/*/*.notify
}

image $T/web:latest web1; image $T/db:latest db1
managed first $T/web:latest; start first; managed second $T/web:latest; start second
docker run -d --name=stack-db $T/db:latest >/dev/null || fail 'a third-party container'
managed gone $T/db:latest; engine DELETE '/containers/gone?force=1'
managed lone $T/db:latest; rm "$templates/my-lone.xml"
remote $T/web:latest web2; remote $T/db:latest db2

run; expect 'a fresh install pulls nothing' "$status $pulls" '0 0'
expect 'a fresh install' "$out" 'No container is selected: nothing was checked'; notified 'a fresh install'

run '{"selected": ["stack-db", "gone", "lone"]}'; expect 'a third-party, a removed and a template-less container are not pulled for' "$status $pulls" '0 0'
says 'a third-party container' "stack-db: skipped, Unraid's Docker manager did not make it"; unsaid 'a removed container' gone
says 'a container whose template is gone' 'lone: skipped, Unraid has no template for it'
grep -qxF "auto.update.ng: stack-db: skipped, Unraid's Docker manager did not make it" /var/log/syslog || fail 'the line is not in syslog'

run '{"selected": ["first"]}'; expect 'one pull for the selected container' "$pulls" 1
says 'the selected container on a shared tag' 'first: update pending'; unsaid 'the one not selected' 'second: '
run '{"mode": "all"}'; expect 'one pull for two containers on one tag' "$pulls" 1
says 'both on a shared tag' 'first: update pending'; says 'both on a shared tag' 'second: update pending'; unsaid 'a third-party container under all' stack-db

# After the pull, Docker fails to answer about one candidate and no longer has the other: only the second is read as removed
php "$here/fake/docker.php" answer GET /containers/first/json 500 'fake: a failed request'
php "$here/fake/docker.php" answer GET /containers/second/json 404 'No such container: second'
run '{"mode": "all"}'; says 'a candidate Docker did not answer about' 'first: could not check: Docker did not answer about it after the pull'
says 'a candidate Docker no longer has' 'second: skipped, it no longer exists'; notified 'Docker did not answer' warning 'Docker: 1 could not check'
php "$here/fake/docker.php" answer GET /containers/first/json; php "$here/fake/docker.php" answer GET /containers/second/json

# One of the two was updated and Unraid reads the tag as up to date: the image tells
managed first $T/web:latest; start first; rm /var/lib/docker/unraid-update-status.json
run '{"mode": "all"}'; says 'the container left on the old image' 'second: update pending'; unsaid 'the updated one' 'first: '

# Both run the newest image and Unraid still flags an update: no restart
remote $T/web:latest web3; engine POST "/images/create?fromImage=$T/web:latest" >/dev/null
managed first $T/web:latest; start first; managed second $T/web:latest; start second
run '{"mode": "all"}'; expect 'a stale flag costs one pull' "$pulls" 1
says 'a stale flag' 'first: already runs the newest image'; unsaid 'a stale flag' pending; notified 'a stale flag'

remote $T/web:latest web4 unchecked
run '{"selected": ["first"]}'; says 'an unknown flag, settled by the pull' 'first: update pending'
remote $T/web:latest web5 unchecked; remote $T/web:latest error 404 "pull access denied for $T/web"
run '{"mode": "all"}'; says 'an unknown flag and a refused pull' "first: could not check: pull failed: pull access denied for $T/web"
notified 'an unknown flag and a refused pull' warning 'Docker: 2 could not check'
remote $T/web:latest web5; remote $T/web:latest error 200 'toomanyrequests: rate limit'
run '{"mode": "all", "notify": false}'; says 'a known update and a failed pull' 'second: not updated: pull failed: toomanyrequests: rate limit'
says 'a failed pull' 'Docker: 2 not updated'; unsaid 'a failed pull' pending; notified 'notifications off'

run '{"mode": "ALL"}'; expect 'a wrong setting stops the run' "$status $pulls" '1 0'
says 'a wrong setting' "Docker: could not check: the run stopped: $settings: docker.mode has a value that is not allowed"
notified 'a wrong setting' warning 'Docker: 1 could not check'
run '["all"]'; expect 'a docker group that is a list stops the run' "$status $pulls" '1 0'
says 'a docker group that is a list' "Docker: could not check: the run stopped: $settings: docker is not a group of settings"
notified 'a docker group that is a list' warning 'Docker: 1 could not check'
run 'null'; says 'a docker group that is null' "Docker: could not check: the run stopped: $settings: docker is not a group of settings"
notified 'a docker group that is null' warning 'Docker: 1 could not check'

# Docker stops answering after the first step, then is off
kill "$(cat /var/run/dockerd.pid)"; echo $$ > /var/run/dockerd.pid
run '{"mode": "all"}'; says 'a list that cannot be read' 'Docker: could not check: its container list could not be read'
notified 'a list that cannot be read' warning 'Docker: 1 could not check'
rm /var/run/dockerd.pid
run '{"mode": "all"}'; expect 'Docker off' "$out" 'Docker is not running: nothing was checked'; notified 'Docker off'
clean
echo "Docker run passed [Unraid $version]"
