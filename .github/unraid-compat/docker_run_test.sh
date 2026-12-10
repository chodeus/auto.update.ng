#!/bin/bash
# The plugin's Docker run on one Unraid version, on the test bed. Usage: docker_run_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2015,SC2016  # each chain ends in fail, which exits; the single-quoted code is for a hook or PHP to expand
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
T=registry.test/app; plugin=$docroot/plugins/auto.update.ng; settings=/boot/config/plugins/auto.update.ng/settings.json
mkdir -p "$(dirname $settings)" && cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'

# run [settings.json's docker group]: one run. $out is what it printed, $status its exit, $asked what Docker was asked, $pulls the pulls in it
run() {
	if [ -n "${1:-}" ]; then echo "{\"docker\": $1}" > $settings; else rm -f $settings; fi
	local before; before=$(wc -l < $fakes)
	out=$($plugin/scripts/update_containers 2>&1); status=$?
	asked=$(tail -n "+$((before + 1))" $fakes); pulls=$(grep -c 'POST /images/create' <<< "$asked")
}
says() { grep -qxF -- "$2" <<< "$out" || fail "$1: no line '$2' in: $out"; } # says <what> <whole line>
unsaid() { ! grep -qF -- "$2" <<< "$out" || fail "$1: '$2' in: $out"; }      # unsaid <what> <text>
# notified <what> [<level> <subject>]: the run left this one notification, or none; then they are cleared. Unraid quotes the values from 7.2
notified() {
	expect "$1" "$(cat /tmp/notifications/unread/*.notify 2>/dev/null | grep -E '^(importance|subject)=' | sort | tr -d '"' | tr '\n' ' ')" "${2:+importance=$2 subject=$3 }"
	rm -f /tmp/notifications/*/*.notify
}
hooks=/boot/config/plugins/auto.update.ng/hooks
# after_start <name> <command>: <name>'s before hook leaves a process that runs <command> 3 s after Docker makes its new container
after_start() {
	mkdir -p $hooks/before
	cat > "$hooks/before/$1" <<-EOF
	id() { curl -s --unix-socket /var/run/docker.sock http://docker/containers/$1/json | php -r 'echo json_decode(stream_get_contents(STDIN), true)["Id"] ?? "";'; }
	( for _ in \$(seq 100); do now=\$(id); [ -n "\$now" ] && [ "\$now" != "$(inspect "$1" Id)" ] && break; sleep 0.1; done; sleep 3; $2 ) > /dev/null 2>&1 &
	EOF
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

# One selected container on a shared tag is updated; the image it left stays while the other container runs it
was=$(inspect first Id); old=$(inspect first Image); managed ghost $T/db:latest
run '{"selected": ["first"]}'; says 'the selected container' 'first: updated'; unsaid 'the one not selected' 'second: '
[ "$(inspect first Id)" != "$was" ] || fail 'the updated container kept its Id'
expect 'the updated container' "$(inspect first State Status) $(inspect first Image)" "running $(answer Id GET "/images/$T/web:latest/json")"
says 'an old image another container runs' "old image ${old:7:12}: kept, container second uses it"; notified 'one update' normal 'Docker: 1 updated'
# The other one: Unraid reads the tag as up to date, the image tells; then nothing uses the old image.
# A container removed since the last run, its template still there, is passed over and not made again
engine DELETE '/containers/ghost?force=1'
run '{"mode": "all"}'; unsaid 'a removed container under all' ghost; expect 'a removed container is not made again' "$(inspect ghost Id)" ''
says 'the container left on the old image' 'second: updated'; unsaid 'the updated one' 'first: '
unsaid 'a third-party container under all' stack-db; says 'an old image nothing uses' "old image ${old:7:12}: removed"
expect 'the old image' "$(answer message GET "/images/$old/json")" "No such image: $old"; notified 'the other update' normal 'Docker: 1 updated'

# Two tags, three containers: one pull of ours per tag, and every pull is done before the first stop
managed third $T/db:latest; start third; remote $T/web:latest web3
run '{"mode": "all"}'; expect 'one pull of ours per tag' "$(grep -c '^pulling ' <<< "$out")" 2
order=$(grep -oE 'fromImage=[^ ]+|/stop' <<< "$asked" | awk '!seen[$0]++' | tr '\n' ' ')
expect 'every pull before the first stop' "$order" 'fromImage=registry.test%2Fapp%2Fweb%3Alatest fromImage=registry.test%2Fapp%2Fdb%3Alatest /stop '
says 'an old image a third-party container runs' "old image $(inspect stack-db Image | cut -c8-19): kept, container stack-db uses it"
notified 'three updates' normal 'Docker: 3 updated'

# Before its update, Docker fails to answer about one candidate and no longer has the other: only the second is read as removed
remote $T/web:latest web4
php "$here/fake/docker.php" answer GET /containers/first/json 500 'fake: a failed request'
php "$here/fake/docker.php" answer GET /containers/second/json 404 'No such container: second'
run '{"mode": "all"}'; says 'a candidate Docker did not answer about' 'first: could not check: Docker did not answer about it before its update'
says 'a candidate Docker no longer has' 'second: skipped, it no longer exists'; notified 'Docker did not answer' warning 'Docker: 1 could not check'
php "$here/fake/docker.php" answer GET /containers/first/json; php "$here/fake/docker.php" answer GET /containers/second/json

# Both run the newest image and Unraid still flags an update: one pull, no restart
remote $T/web:latest web4; engine POST "/images/create?fromImage=$T/web:latest" >/dev/null
managed first $T/web:latest; start first; managed second $T/web:latest; start second; was=$(inspect first Id)
run '{"mode": "all"}'; expect 'a stale flag costs one pull' "$pulls" 1
says 'a stale flag' 'first: already runs the newest image'; expect 'a stale flag restarts nothing' "$(inspect first Id)" "$was"; notified 'a stale flag'

remote $T/web:latest web5 unchecked
run '{"selected": ["first"]}'; says 'an unknown flag, settled by the pull' 'first: updated'; notified 'an unknown flag' normal 'Docker: 1 updated'
remote $T/web:latest web6 unchecked; remote $T/web:latest error 404 "pull access denied for $T/web"
run '{"mode": "all"}'; says 'an unknown flag and a refused pull' "first: could not check: pull failed: pull access denied for $T/web"
notified 'an unknown flag and a refused pull' warning 'Docker: 2 could not check'
remote $T/web:latest web6; remote $T/web:latest error 200 'toomanyrequests: rate limit'
run '{"mode": "all", "notify": false}'; says 'a known update and a failed pull' 'second: not updated: pull failed: toomanyrequests: rate limit'
says 'a failed pull' 'Docker: 2 not updated'; unsaid 'a failed pull' updating; notified 'notifications off'

run '{"mode": "ALL"}'; expect 'a wrong setting stops the run' "$status $pulls" '1 0'
says 'a wrong setting' "Docker: could not check: the run stopped: $settings: docker.mode has a value that is not allowed"
notified 'a wrong setting' warning 'Docker: 1 could not check'
run '["all"]'; expect 'a docker group that is a list stops the run' "$status $pulls" '1 0'
says 'a docker group that is a list' "Docker: could not check: the run stopped: $settings: docker is not a group of settings"
notified 'a docker group that is a list' warning 'Docker: 1 could not check'
run 'null'; says 'a docker group that is null' "Docker: could not check: the run stopped: $settings: docker is not a group of settings"
notified 'a docker group that is null' warning 'Docker: 1 could not check'

# Hooks in order; a stopped container is updated and stays stopped; of the two old images, the one another tag names is kept
mkdir -p $hooks/before $hooks/after
for h in before-all after-all before/first after/first; do echo "echo \"$h \$# \$*\" >> /tmp/hooks" > "$hooks/$h"; done
remote $T/web:latest web6; engine POST '/containers/second/stop?t=1' >/dev/null; old=$(inspect first Image); image $T/web:keep web5
run '{"mode": "all"}'; says 'a running container' 'first: updated'; says 'a stopped container' 'second: updated'
expect 'a stopped container stays stopped' "$(inspect second State Status)" created
expect 'the hooks, in order' "$(tr '\n' ';' < /tmp/hooks)" 'before-all 0 ;before/first 1 first;after/first 1 first;after-all 0 ;'
says 'an old image another tag names' "old image ${old:7:12}: kept, the tag $T/web:keep names it"
expect 'the other old image' "$(grep -c '^old image .*: removed$' <<< "$out")" 1; notified 'two updates' normal 'Docker: 2 updated'

# A before hook that fails keeps its container as it is, quoted by its own last line while a process before-all left writes;
# a failing after-all hook needs attention
echo '(sleep 1; echo a line of what before-all left running) &' >> $hooks/before-all; echo 'echo no backup; sleep 2; exit 3' > $hooks/before/first
echo 'exit 1' > $hooks/after-all; remote $T/web:latest web7; was=$(inspect first Id)
run '{"mode": "all"}'; says 'a failing before hook' 'before hook first: ended with status 3: no backup'
says 'a failing before hook' 'first: not updated: its before hook failed'; expect 'a container whose before hook failed' "$(inspect first Id)" "$was"
says 'the other container' 'second: updated'; says 'a failing after-all hook' 'after-all hook: needs attention: it failed'
notified 'failing hooks' alert 'Docker: 1 updated, 1 not updated, 1 needs attention'

# A template that names another tag than the container: Unraid makes it again from the template, and that is no update
rm -r $hooks; image $T/web:pinned web6; sed -i "s#<Repository>.*</Repository>#<Repository>$T/web:pinned</Repository>#" $templates/my-first.xml
run '{"selected": ["first"]}'; notified 'a template on another tag' warning 'Docker: 1 not updated'
says 'a template on another tag' "first: not updated: Unraid made it again, but not on the image of $T/web:latest: check the Repository in its template"
managed first $T/web:latest; start first

# A before hook that stops its container and an after hook that starts it: the result is read after the after hook
mkdir -p $hooks/before $hooks/after; remote $T/web:latest web-hooks; was=$(inspect first Id)
echo "curl -s --unix-socket /var/run/docker.sock -X POST 'http://docker/containers/first/stop?t=1'" > $hooks/before/first
echo "curl -s --unix-socket /var/run/docker.sock -X POST http://docker/containers/first/start" > $hooks/after/first
run '{"selected": ["first"]}'; says 'a container its hooks stop and start' 'first: updated'
expect 'a container its hooks stop and start' "$([ "$(inspect first Id)" != "$was" ] && echo new) $(inspect first State Status)" 'new running'
notified 'a container its hooks stop and start' normal 'Docker: 1 updated'; rm -r $hooks

# A paused container is left alone. Unraid's own pull fails after ours worked: its script leaves the container, and the run says so
remote $T/web:latest web8; engine POST /containers/first/pause >/dev/null; was=$(inspect first Id)
run '{"selected": ["first"]}'; says 'a paused container' 'first: not updated: it is paused: resume it and the next run updates it'
expect 'a paused container' "$(inspect first Id) $(inspect first State Status)" "$was paused"; notified 'a paused container' warning 'Docker: 1 not updated'
# A restart in its past, by a restart policy, is no failure of the container left as it was
engine POST /containers/first/unpause >/dev/null; php "$here/fake/docker.php" crash first back; mkdir -p $hooks/before
echo "php $here/fake/docker.php remote $T/web:latest error 200 'unexpected EOF'" > $hooks/before/first
run '{"selected": ["first"]}'; says "a pull of Unraid's own that failed" "first: not updated: Unraid's update script left it as it was"
expect "a pull of Unraid's own that failed" "$(inspect first Id) $(inspect first State Status)" "$was running"
notified "a pull of Unraid's own that failed" warning 'Docker: 1 not updated'

# Removed by hand while the run is going: skipped, with nothing to report
echo "curl -s --unix-socket /var/run/docker.sock -X DELETE 'http://docker/containers/third?force=1'" > $hooks/before-all; remote $T/db:latest db3
run '{"selected": ["third"]}'; says 'a container removed during the run' 'third: skipped, it no longer exists'
says 'a container removed during the run' 'Docker: nothing to report'; notified 'a container removed during the run'

# Unraid's script removes the container first: one that does not start again, and one that cannot be made again
rm -r $hooks; remote $T/web:latest web8; php "$here/fake/docker.php" fail first start 'failed to set up container networking'
run '{"selected": ["first"]}'; says 'a container that does not start again' 'first: needs attention: it ran before the update and does not run now: start it on the Docker page'
notified 'a container that does not start again' alert 'Docker: 1 needs attention'
remote $T/web:latest web9; php "$here/fake/docker.php" fail second create 'no space left on device'
run '{"selected": ["second"]}'; notified 'a container that cannot be made again' alert 'Docker: 1 needs attention'
gone='it is gone: Unraid removed it for the update and could not make it again. To get it back: Docker page, Add Container, pick its template'
says 'a container that cannot be made again' "second: needs attention: $gone"
ran='it ran before the update and does not run now: start it on the Docker page'
# Its removal fails after the stop: Unraid's script leaves it stopped on its old Id
start first; was=$(inspect first Id); php "$here/fake/docker.php" answer DELETE '/containers/first?force=1' 500 'fake: device or resource busy'
run '{"selected": ["first"]}'; says 'a container whose removal failed' "first: needs attention: $ran"
expect 'a container whose removal failed' "$(inspect first Id) $(inspect first State Status)" "$was exited"
notified 'a container whose removal failed' alert 'Docker: 1 needs attention'; php "$here/fake/docker.php" answer DELETE '/containers/first?force=1'
# A new container that stops seconds after its start, and one a restart policy keeps bringing back, are no update
start first; remote $T/web:latest web-stops; after_start first "curl -s --unix-socket /var/run/docker.sock -X POST 'http://docker/containers/first/stop?t=1'"
run '{"selected": ["first"]}'; says 'a container that stops after its start' "first: needs attention: $ran"
notified 'a container that stops after its start' alert 'Docker: 1 needs attention'
start first; remote $T/web:latest web-loops; after_start first "php $here/fake/docker.php crash first"
run '{"selected": ["first"]}'; says 'a container its restart policy brings back' "first: needs attention: $ran"
expect 'a container its restart policy brings back' "$(inspect first State Status)" restarting
notified 'a container its restart policy brings back' alert 'Docker: 1 needs attention'; rm -r $hooks

# A second start while a run is going ends with one line; a process a hook leaves behind holds neither that run nor the next
managed second $T/web:latest; remote $T/web:latest web10; mkdir -p $hooks
echo 'touch /tmp/waiting; while [ ! -e /tmp/go ]; do sleep 0.1; done' > $hooks/before-all; echo 'sleep 60 &' > $hooks/after-all
echo '{"docker": {"selected": ["second"]}}' > $settings; $plugin/scripts/update_containers > /tmp/first-run 2>&1 & first=$!
for _ in $(seq 100); do [ -e /tmp/waiting ] && break; sleep 0.1; done; [ -e /tmp/waiting ] || fail 'the first run did not reach its hook'
run '{"selected": ["second"]}'; expect 'a second start' "$status $out" '0 Another Docker update run is still going: this one ends'
touch -d '2 hours ago' /var/run/auto.update.ng/update_containers.pid
run '{"selected": ["second"]}'; notified 'a start while a run has gone on for two hours' warning 'Docker: 1 could not check'
says 'a start while a run has gone on for two hours' 'Docker: could not check: an earlier run started 120 minutes ago and is still going: a hook or Docker may be stuck'
SECONDS=0; touch /tmp/go; wait "$first"; [ "$SECONDS" -lt 20 ] || fail 'the run waited for a process its hook left behind'
grep -qx 'second: updated' /tmp/first-run || fail "the first run: $(cat /tmp/first-run)"; notified 'the first run' normal 'Docker: 1 updated'
run '{"selected": ["second"]}'; expect 'a run after one whose hook left a process' "$out" 'Docker: nothing to report'

# Docker stops answering while a container is updated (that is not "gone"), then after the first step, then is off
rm $hooks/*-all; mkdir $hooks/before; echo 'kill "$(cat /var/run/dockerd.pid)"' > $hooks/before/second; remote $T/web:latest web11
run '{"selected": ["second"]}'; says 'Docker stopped during an update' 'second: could not check: Docker did not answer after its update'
notified 'Docker stopped during an update' warning 'Docker: 1 could not check'
echo $$ > /var/run/dockerd.pid
run '{"mode": "all"}'; says 'a list that cannot be read' 'Docker: could not check: its container list could not be read'
notified 'a list that cannot be read' warning 'Docker: 1 could not check'
rm /var/run/dockerd.pid
run '{"mode": "all"}'; expect 'Docker off' "$out" 'Docker is not running: nothing was checked'; notified 'Docker off'
clean
echo "Docker run passed [Unraid $version]"
