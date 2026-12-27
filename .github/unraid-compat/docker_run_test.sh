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

# Never both: while Unraid lists ca.update.applications as installed, a run says why and pulls nothing
mkdir -p /var/log/plugins && ln -s /boot/config/plugins/ca.update.applications.plg /var/log/plugins/ca.update.applications.plg || fail 'no link for the other plugin'
run '{"mode": "all"}'; expect 'the other plugin is installed' "$status|$out|$pulls" '0|Docker: Auto Update NG is paused: ca.update.applications is still installed, and only one of the two may run updates|0'
notified 'the other plugin is installed'; rm /var/log/plugins/ca.update.applications.plg

run '{"selected": ["stack-db", "gone", "lone"]}'; expect 'a third-party, a removed and a template-less container are not pulled for' "$status $pulls" '0 0'
says 'a third-party container' "stack-db: skipped, Unraid's Docker manager did not make it"; unsaid 'a removed container' gone
says 'a container whose template is gone' 'lone: skipped, Unraid has no template for it'
grep -qxF "auto.update.ng: stack-db: skipped, Unraid's Docker manager did not make it" /var/log/syslog || fail 'the line is not in syslog'
# Docker names the newest user of an image first: from here the third-party container alone runs the old db image
engine DELETE '/containers/lone?force=1'

# A Repository that pins its image to a digest, a tag before it or not: no update can change the container, so nothing is pulled for it
pin=$(engine GET "/images/$T/db:latest/json" | grep -o '@sha256:[0-9a-f]*' | head -1); managed pinned "$T/db$pin"; managed both "$T/db:latest$pin"
run '{"selected": ["pinned", "both"]}'; expect 'pinned containers are not pulled for' "$status $pulls" '0 0'; notified 'pinned containers'
for c in pinned both; do says 'a pinned container' "$c: skipped, its Repository pins the image to a digest"; engine DELETE "/containers/$c?force=1"; rm "$templates/my-$c.xml"; done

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

# Both run the newest image, pulled outside Unraid: no restart, and the Docker page reads up to date after the run (up to
# 7.4.1 because the run sets Unraid's flag; from webgui PR #2723 Unraid's own check reads it right and nothing is pulled)
remote $T/web:latest web4; engine POST "/images/create?fromImage=$T/web:latest" >/dev/null
managed first $T/web:latest; start first; managed second $T/web:latest; start second; was=$(inspect first Id)
run '{"mode": "all"}'; expect 'a stale flag restarts nothing' "$(inspect first Id)" "$was"; notified 'a stale flag'
expect 'the Docker page after a stale flag' "$(flags first second)" 'true true '
# Unraid's update check, counted in /tmp/checks; it fails once /tmp/check-fails exists
mv $dockerman/scripts/dockerupdate $dockerman/scripts/dockerupdate.real
printf '#!/bin/bash\necho "$*" >> /tmp/checks\n[ -e /tmp/check-fails ] && exit 1\nexec %s.real "$@"\n' $dockerman/scripts/dockerupdate > $dockerman/scripts/dockerupdate
chmod +x $dockerman/scripts/dockerupdate
# A rebuild for another platform moves the tag's digest and keeps its image. Unraid flags an update on every version: one
# pull, no restart, the flag set and Unraid's check run again so the page reads up to date, and the next run pulls nothing
repush $T/web:latest; : > /tmp/checks
run '{"mode": "all"}'; expect 'a re-pushed tag costs one pull' "$pulls" 1
expect "Unraid's checks in a run that sets a flag" "$(wc -l < /tmp/checks)" 2
says 'a re-pushed tag' 'first: already runs the newest image'; says 'a re-pushed tag' 'second: already runs the newest image'
says 'a re-pushed tag' "$T/web:latest: Unraid's update flag set to up to date"
expect 'a re-pushed tag restarts nothing' "$(inspect first Id)" "$was"; notified 'a re-pushed tag'
expect 'the Docker page after a re-pushed tag' "$(flags first second)" 'true true '
rm /tmp/checks; run '{"mode": "all"}'; expect 'the run after a re-pushed tag' "$pulls|$out|$(wc -l < /tmp/checks)" '0|Docker: nothing to report|1'
# The registry does not answer Unraid's check for a tag they already run: one pull, and Unraid's flag is left alone
remote $T/web:latest web4 unchecked
run '{"mode": "all"}'; expect 'an unknown flag they already run' "$pulls" 1; says 'an unknown flag they already run' 'first: already runs the newest image'
unsaid 'an unknown flag they already run' "Unraid's update flag"; notified 'an unknown flag they already run'
expect 'the Docker page after an unknown flag' "$(flags first second)" 'NULL NULL '
# A container on the tag the run does not update, still on an older image, keeps Unraid's flag on update for the tag
managed lagging $T/web:latest; start lagging; remote $T/web:latest web4c
run '{"selected": ["first", "second"]}'; notified 'the two selected' normal 'Docker: 2 updated'; repush $T/web:latest
run '{"selected": ["first", "second"]}'; says 'a container left behind' 'first: already runs the newest image'
unsaid 'a container left behind' "Unraid's update flag"; notified 'a container left behind'
expect 'the Docker page with a container left behind' "$(flags first second lagging)" 'false false false '
engine DELETE '/containers/lagging?force=1' >/dev/null; rm "$templates/my-lagging.xml"

remote $T/web:latest web5 unchecked
run '{"selected": ["first"]}'; says 'an unknown flag, settled by the pull' 'first: updated'; notified 'an unknown flag' normal 'Docker: 1 updated'
remote $T/web:latest web6 unchecked; remote $T/web:latest error 404 "pull access denied for $T/web"
run '{"mode": "all"}'; says 'an unknown flag and a refused pull' "first: could not check: pull failed: pull access denied for $T/web"
told 'an unknown flag and a refused pull' '2 could not be checked.' 'Could not check<br>• first: pull failed: check the Log tab<br>• second: pull failed: check the Log tab'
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
told 'failing hooks' '1 needs attention, 1 was not updated.' 'Needs attention<br>• after-all hook: it failed<br><br>Not updated<br>• first: its before hook failed<br><br>Updated<br>• second'
notified 'failing hooks' alert 'Docker: 1 updated, 1 not updated, 1 needs attention'

# A template that names another tag than the container: Unraid makes it again from the template, and that is no update
rm -r $hooks; image $T/web:pinned web6; sed -i "s#<Repository>.*</Repository>#<Repository>$T/web:pinned</Repository>#" $templates/my-first.xml
run '{"selected": ["first"]}'; notified 'a template on another tag' warning 'Docker: 1 not updated'
why="first: not updated: Unraid made it again, but not on the image of $T/web:latest: check the Repository in its template"
says 'a template on another tag' "$why"; expect 'the run left for the page' "$(kept docker)" "{\"counts\":{\"updated\":0,\"not updated\":1,\"needs attention\":0,\"could not check\":0},\"lines\":[\"$why\"],\"ended\":\"Docker: 1 not updated\"}"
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
expect 'the Docker page after a paused container' "$(flags first)" 'false '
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
run '{"selected": ["second"]}'; expect 'a second start' "$status $out" '0 Docker: another run is still going: this one ends'
touch -d '2 hours ago' /var/run/auto.update.ng/update_containers.pid
run '{"selected": ["second"]}'; notified 'a start while a run has gone on for two hours' warning 'Docker: 1 could not check'
says 'a start while a run has gone on for two hours' 'Docker: could not check: an earlier run started 120 minutes ago and is still going: a hook or Docker may be stuck'
SECONDS=0; touch /tmp/go; wait "$first"; [ "$SECONDS" -lt 20 ] || fail 'the run waited for a process its hook left behind'
grep -qx 'second: updated' /tmp/first-run || fail "the first run: $(cat /tmp/first-run)"; notified 'the first run' normal 'Docker: 1 updated'
run '{"selected": ["second"]}'; expect 'a run after one whose hook left a process' "$out" 'Docker: nothing to report'

# An owner of a network gets a new Id: what shares its network is rebuilt on it, running or stopped as it was
rm -r $hooks; image $T/vpn:latest vpn1; managed vpn $T/vpn:latest; start vpn
managed app $T/web:latest container:vpn; start app; managed idle $T/web:latest container:vpn
docker run -d --name=stack-app --net=container:vpn $T/db:latest >/dev/null || fail 'a third-party container on the network'
sed 's/>app</>stack-app</' $templates/my-app.xml > $templates/my-stack-app.xml # a template by its name is not its template
printf 'vpn 1\nidle\n' > /var/lib/docker/unraid-autostart; remote $T/vpn:latest vpn2
run '{"selected": ["vpn"]}'; says 'the owner' 'vpn: updated'; says "the owner's wait" 'waiting 1 seconds for vpn, its autostart wait on the Docker page'
says 'a running sharer' 'app: rebuilt: uses the network of vpn, which this run updated'
says 'a stopped sharer' 'idle: rebuilt: uses the network of vpn, which this run updated'; on="container:$(inspect vpn Id)"
expect 'the sharers' "$(inspect app State Status) $(inspect app HostConfig NetworkMode) $(inspect idle State Status) $(inspect idle HostConfig NetworkMode)" "running $on exited $on"
expect "a rebuilt sharer's time zone and server name" "$(engine GET /containers/app/json | grep -oE '"(TZ|HOST_HOSTNAME)=[^"]*"' | tr '\n' ' ')" '"TZ=Etc/UTC" "HOST_HOSTNAME=Tower" '
none='and Unraid has no template to rebuild it from: make it again with the tool that made it'
says 'a third-party sharer' "stack-app: needs attention: it uses the network of vpn, which this run updated, $none"
notified 'an updated owner' alert 'Docker: 1 updated, 1 needs attention'
# The page starts a run for the containers it names, whatever is saved, with no check of every image first: Unraid's flag is what the page showed
remote $T/vpn:latest vpn2b; $dockerman/scripts/dockerupdate.real check nonotify; echo '{"docker": {"selected": ["app"]}}' > $settings; : > /tmp/checks; out=$($plugin/scripts/update_containers vpn 2>&1)
says 'the owner, named by the page' 'vpn: updated'; says 'its sharer' 'app: rebuilt: uses the network of vpn, which this run updated'; expect 'no check first' "$(wc -l < /tmp/checks)" 0
expect 'the sharer runs on the network of the new owner' "$(inspect app State Status) $(inspect app HostConfig NetworkMode)" "running container:$(inspect vpn Id)"
notified 'the owner, named by the page' normal 'Docker: 1 updated'
# A scheduled run that comes due while the page's run goes waits for it, then does its own work
remote $T/vpn:latest vpn2c; $dockerman/scripts/dockerupdate.real check nonotify; mkdir -p $hooks/before; rm -f /tmp/go /tmp/waiting; echo 'touch /tmp/waiting; while [ ! -e /tmp/go ]; do sleep 0.1; done' > $hooks/before/vpn
$plugin/scripts/update_containers vpn > /tmp/named-run 2>&1 & named=$!
for _ in $(seq 100); do [ -e /tmp/waiting ] && break; sleep 0.1; done; [ -e /tmp/waiting ] || fail "the page's run did not reach its hook: $(cat /tmp/named-run)"
(sleep 3; touch /tmp/go) & run '{"selected": ["app"]}'; wait "$named"; rm -r $hooks
expect "a scheduled run due during the page's run" "$out $(grep -x 'vpn: updated' /tmp/named-run)" 'Docker: nothing to report vpn: updated'; notified "a scheduled run due during the page's run" normal 'Docker: 1 updated'

# Owner and sharer both have an update: the owner goes first, and its sharer is updated, not rebuilt. A chain is followed.
# A rebuild never changes an image: a sharer whose tag this run pulled for another container is left as it is
managed tail $T/db:latest container:app; start tail; remote $T/vpn:latest vpn3; remote $T/web:latest web11; was=$(inspect idle Id)
run '{"selected": ["app", "vpn"]}'; expect 'the owner goes first' "$(grep ': updating$' <<< "$out" | tr '\n' ' ')" 'vpn: updating app: updating '
unsaid 'a sharer that is updated' 'app: rebuilt'; says 'a sharer of an updated sharer' 'tail: rebuilt: uses the network of app, which this run updated'
expect 'the chain' "$(inspect app HostConfig NetworkMode) $(inspect tail HostConfig NetworkMode) $(inspect tail State Status)" "container:$(inspect vpn Id) container:$(inspect app Id) running"
page='open the Docker page, where Unraid rebuilds'
moved="but a rebuild could change its image (the Repository in its template does not name the image it runs on this server), so it is left as it is. To rebuild it: $page"
says 'a sharer on a tag with another image' "idle: needs attention: it uses the network of vpn, which this run updated, $moved idle"
expect 'a sharer on a tag with another image' "$(inspect idle Id)" "$was"; notified 'owner and sharer' alert 'Docker: 2 updated, 1 needs attention'

# The owner alone: its sharer is rebuilt, and so is what shares the sharer's network. A paused sharer is left alone
managed nap $T/db:latest container:vpn; start nap; engine POST /containers/nap/pause >/dev/null; was=$(inspect nap Id); remote $T/vpn:latest vpn4
run '{"selected": ["vpn"]}'; says 'a sharer of a rebuilt sharer' 'tail: rebuilt: uses the network of app, which this run rebuilt'
says 'a paused sharer' "nap: needs attention: it uses the network of vpn, which this run updated: it is paused, and a rebuild would remove it. Resume it, then $page nap"
expect 'a paused sharer' "$(inspect nap Id) $(inspect nap State Status)" "$was paused"; notified 'a paused sharer' alert 'Docker: 1 updated, 1 needs attention'
# Up a chain through a sharer with no update: the owner still goes first, and the sharer at the end is updated, not rebuilt
remote $T/vpn:latest vpn4a; remote $T/db:latest db4
run '{"selected": ["tail", "vpn"]}'; expect 'an owner up a chain goes first' "$(grep ': updating$' <<< "$out" | tr '\n' ' ')" 'vpn: updating tail: updating '
says 'the sharer between them' 'app: rebuilt: uses the network of vpn, which this run updated'; unsaid 'the sharer at the end' 'tail: rebuilt'
expect 'the chain' "$(inspect app HostConfig NetworkMode) $(inspect tail HostConfig NetworkMode) $(inspect tail State Status)" "container:$(inspect vpn Id) container:$(inspect app Id) running"
notified 'an owner up a chain' normal 'Docker: 2 updated'

# A sharer that was to be updated and was not is left as it is too: its rebuild would update it
mkdir -p $hooks/before; echo 'exit 1' > $hooks/before/app; remote $T/vpn:latest vpn5; remote $T/web:latest web12; was=$(inspect app Id)
run '{"selected": ["app", "vpn"]}'; says 'a sharer whose hook failed' 'app: not updated: its before hook failed'
says 'a sharer whose hook failed' "app: needs attention: it uses the network of vpn, which this run updated, $moved app"
expect 'a sharer whose hook failed' "$(inspect app Id)" "$was"; notified 'a sharer whose hook failed' alert 'Docker: 1 updated, 1 not updated, 1 needs attention'

# An owner that was stopped stays stopped: no rebuild until it runs. An owner that cannot be made again: its sharers are told
rm -r $hooks; managed app $T/web:latest container:vpn; engine POST '/containers/vpn/stop?t=1' >/dev/null; remote $T/vpn:latest vpn6
run '{"selected": ["vpn"]}'; says 'a sharer of a stopped owner' "app: needs attention: it uses the network of vpn, which this run updated and which does not run: start vpn, then $page app"
notified 'a stopped owner' alert 'Docker: 1 updated, 1 needs attention'
# A sharer that has an update too is not updated then: Unraid's update would remove it and could not make it again
start vpn; managed app $T/web:latest container:vpn; remote $T/vpn:latest vpn7; php "$here/fake/docker.php" fail vpn create 'no space left on device'
remote $T/web:latest web-gone; was=$(inspect app Id)
run '{"selected": ["vpn", "app"]}'; says 'a sharer of a gone owner' "app: needs attention: it uses the network of vpn, which is gone: get vpn back first, then $page app. A restart is not enough"
says 'a sharer of a gone owner' 'app: skipped, it uses the network of vpn, which is gone'; expect 'a sharer of a gone owner' "$(inspect app Id)" "$was"
notified 'a gone owner' alert 'Docker: 2 needs attention'
# The owner's after hook makes it again: the sharer's own update goes ahead
printf 'idle\n' > /var/lib/docker/unraid-autostart; managed vpn $T/vpn:latest; start vpn; managed app $T/web:latest container:vpn; start app
remote $T/vpn:latest vpn7b; remote $T/web:latest web-back; php "$here/fake/docker.php" fail vpn create 'no space left on device'; mkdir -p $hooks/after
echo "$dockerman/scripts/rebuild_container vpn && curl -sf --unix-socket /var/run/docker.sock -X POST http://docker/containers/vpn/start" > $hooks/after/vpn
run '{"selected": ["vpn", "app"]}'; says 'an owner its after hook makes again' 'app: updated'; unsaid 'an owner its after hook makes again' 'app: skipped'
expect 'an owner its after hook makes again' "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) running"
notified 'an owner its after hook makes again' normal 'Docker: 2 updated'; rm -r $hooks

# A rebuild that goes wrong: the sharer cannot be made again, lands on another network (it stays stopped), or does not start
rm /var/lib/docker/unraid-autostart; again() { managed app $T/web:latest container:vpn; start app; remote $T/vpn:latest "$1"; }
managed vpn $T/vpn:latest; start vpn; again vpn8; php "$here/fake/docker.php" fail app create 'no space left on device'
back='To get it back: Docker page, Add Container, pick its template'
run '{"selected": ["vpn"]}'; says 'a rebuild that cannot make the sharer' "app: needs attention: it is gone: Unraid removed it to rebuild it on the network of vpn and could not make it again. $back"
notified 'a rebuild that cannot make the sharer' alert 'Docker: 1 updated, 1 needs attention'
# Unraid's rebuild starts a container on its autostart list: one it puts on another network is stopped again
offnet() { sed -i 's/xmlToCommand($tmpl);/&\n$cmd = str_replace("container:vpn", "bridge", $cmd);/' $dockerman/scripts/rebuild_container; }
onnet() { sed -i '/str_replace("container:vpn"/d' $dockerman/scripts/rebuild_container; }; check='check Network Type and Extra Parameters in its template'
again vpn9; offnet; echo app > /var/lib/docker/unraid-autostart
run '{"selected": ["vpn"]}'; onnet; says 'a rebuild onto another network' "app: needs attention: its rebuild did not put it on the network of vpn, so it was stopped: $check"
expect 'a rebuild onto another network' "$(inspect app State Status)" exited; notified 'a rebuild onto another network' alert 'Docker: 1 updated, 1 needs attention'
rm /var/lib/docker/unraid-autostart; again vpn9b; offnet; echo app > /var/lib/docker/unraid-autostart
php "$here/fake/docker.php" answer POST '/containers/app/stop?t=10' 500 'fake: busy'
run '{"selected": ["vpn"]}'; php "$here/fake/docker.php" answer POST '/containers/app/stop?t=10'; onnet
says 'a rebuild onto another network that does not stop' "app: needs attention: its rebuild did not put it on the network of vpn, and it did not stop: stop it on the Docker page and $check: Server error"
notified 'a rebuild onto another network that does not stop' alert 'Docker: 1 updated, 1 needs attention'; rm /var/lib/docker/unraid-autostart
# A template whose Extra Parameters pull on every run: a rebuild could move it to a newer image
again vpn9c; sed -i 's#</Network>#</Network><ExtraParams>--pull=always</ExtraParams>#' $templates/my-app.xml; was=$(inspect app Id)
run '{"selected": ["vpn"]}'; says 'a sharer whose template pulls' "app: needs attention: it uses the network of vpn, which this run updated, but a rebuild could change its image (its Extra Parameters ask Docker to pull the image on every run), so it is left as it is. To rebuild it: $page app"
expect 'a sharer whose template pulls' "$(inspect app Id)" "$was"; notified 'a sharer whose template pulls' alert 'Docker: 1 updated, 1 needs attention'
again vpn10; php "$here/fake/docker.php" fail app request 'port is already allocated'
run '{"selected": ["vpn"]}'; says 'a rebuilt sharer that does not start' 'app: needs attention: it was rebuilt on the network of vpn, but it did not start: start it on the Docker page: Server error'
expect 'a rebuilt sharer that does not start' "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) exited"
notified 'a rebuilt sharer that does not start' alert 'Docker: 1 updated, 1 needs attention'

# The owner's hooks stop and start a sharer: it is rebuilt before the after hook. They stop and start the owner: after that hook
again vpn10a; hooked before vpn 'app/stop?t=1'; hooked after vpn app/start
run '{"selected": ["vpn"]}'; notified "a sharer its owner's hooks stop and start" normal 'Docker: 1 updated'
expect "a sharer its owner's hooks stop and start" "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) running"
again vpn10b; hooked before vpn 'vpn/stop?t=1'; hooked after vpn vpn/start
run '{"selected": ["vpn"]}'
expect 'the sharer of an owner its hooks stop and start' "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) running"
notified 'an owner its hooks stop and start' normal 'Docker: 1 updated'; rm -r $hooks

# A sharer Docker keeps restarting (its restart policy, its network gone) is meant to run: it is rebuilt and started
again vpn10c; mkdir -p $hooks/before; echo "php $here/fake/docker.php crash app" > $hooks/before/vpn
run '{"selected": ["vpn"]}'; says 'a restarting sharer' 'app: rebuilt: uses the network of vpn, which this run updated'
expect 'a restarting sharer' "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) running"
notified 'a restarting sharer' normal 'Docker: 1 updated'; rm -r $hooks

# The owner's hooks pause and resume a sharer: the pass after the after hook rebuilds it
again vpn10d; hooked before vpn app/pause; hooked after vpn app/unpause
run '{"selected": ["vpn"]}'; says 'a sharer its owner pauses and resumes' 'app: rebuilt: uses the network of vpn, which this run updated'
expect 'a sharer its owner pauses and resumes' "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) running"
notified 'a sharer its owner pauses and resumes' normal 'Docker: 1 updated'; rm -r $hooks
# Down a chain: a paused container on a rebuilt sharer's network is told, after the owner's after hook
managed nap $T/db:latest container:app; start nap; engine POST /containers/nap/pause >/dev/null; remote $T/vpn:latest vpn10e
run '{"selected": ["vpn"]}'; says 'a paused sharer down a chain' "nap: needs attention: it uses the network of app, which this run rebuilt: it is paused, and a rebuild would remove it. Resume it, then $page nap"
notified 'a paused sharer down a chain' alert 'Docker: 1 updated, 1 needs attention'; engine DELETE '/containers/nap?force=1' >/dev/null
# The template is read before a rebuild: Unraid's rebuild puts the container on the network the template names
tmpl() { sed -i "s#<Network>.*</Network>#$2#" "$templates/my-$1.xml"; } # tmpl <name> <what replaces its Network element>
for n in moved flag older unsure; do managed $n $T/db:latest container:vpn; start $n; done; was="$(inspect moved Id) $(inspect unsure Id)"
tmpl moved '<Network>bridge</Network>'; tmpl flag '<Network>bridge</Network><ExtraParams>--net=container:vpn</ExtraParams>'
tmpl older '<Network></Network><Networking><Mode>container:vpn</Mode></Networking>'
tmpl unsure '<Network>container:vpn</Network><ExtraParams>--env --net=container:vpn</ExtraParams>'
again vpn11; run '{"selected": ["vpn"]}'; on="container:$(inspect vpn Id)"
edit='it is left as it is. To make it again: Docker page, Edit, check Network Type and Extra Parameters, Apply'; why='it uses the network of vpn, which this run updated, but'
says 'a template on another network' "moved: needs attention: $why its template names the network bridge, not container:vpn, so a rebuild would move it: $edit"
says 'a network option that is not sure' "unsure: needs attention: $why the network option in its template's Extra Parameters cannot be read for sure, so a rebuild could move it: $edit"
expect 'the containers that are left' "$(inspect moved Id) $(inspect unsure Id)" "$was"
expect 'a network option in Extra Parameters, and the older Networking Mode' "$(inspect flag HostConfig NetworkMode) $(inspect older HostConfig NetworkMode)" "$on $on"
says 'a network option in Extra Parameters' 'flag: rebuilt: uses the network of vpn, which this run updated'
says 'the older Networking Mode' 'older: rebuilt: uses the network of vpn, which this run updated'
expect 'the rebuilt containers run' "$(inspect flag State Status) $(inspect older State Status)" 'running running'
notified 'templates and networks' alert 'Docker: 1 updated, 2 needs attention'
# net <what stands in the template>: the network the plugin reads from it
net() {
	printf '<?xml version="1.0"?>\n<Container version="2">\n  <Name>t</Name>\n  %s\n</Container>\n' "$1" > /tmp/t.xml
	php -r 'require $argv[1]; echo AutoUpdateNG\TemplateNetwork::of("/tmp/t.xml") ?? "unsure";' "$plugin/include/TemplateNetwork.php"
}
while IFS='|' read -r want network extra; do
	expect "the network of a template with Network [$network] and Extra Parameters [$extra]" "$(net "<Network>$network</Network><ExtraParams>$extra</ExtraParams>")" "$want"
done <<'TABLE'
container:vpn|container:vpn|
bridge|bridge|--network-alias=web --hostname=x
container:vpn|bridge|--net=container:vpn
container:vpn|bridge|--init --network=container:vpn
container:vpn|bridge|-it --restart always --net=container:vpn
container:vpn|bridge|-t --net=container:vpn
container:vpn|bridge|-uroot --net=container:vpn
container:vpn|bridge|--restart=unless-stopped --net=container:vpn
unsure|container:vpn|-e --net=container:vpn
unsure|bridge|-tu --net=container:vpn
unsure|bridge|'-e' --net=container:vpn
unsure|container:vpn|--label 'note= --net=container:vpn'
unsure|container:vpn|--net=container:vpn &amp;amp;&amp;amp; true
host|container:vpn|--net&amp;#61;host
unsure|container:vpn|--label 'a --net=container:vpn
unsure|container:vpn|"--net=container:vpn"
unsure|container:vpn|--net container:vpn
unsure|container:vpn|--net=container:vpn --net=host
unsure|container:vpn|--net=$NET
unsure|container:vpn|-e X=--net=y
unsure|container:vpn|--rm --network
TABLE

# Where webgui rebuilds sharers itself (its function is there), the plugin leaves them to it
again vpn12; was=$(inspect app Id)
echo '<?php function rebuildNetworkDependents() {}' >> $dockerman/include/Helpers.php
run '{"selected": ["vpn"]}'; says "webgui's own rebuild" 'vpn: updated'; unsaid "webgui's own rebuild" 'app: '
expect "webgui's own rebuild" "$(inspect app Id)" "$was"; notified "webgui's own rebuild" normal 'Docker: 1 updated'; sed -i '$d' $dockerman/include/Helpers.php

# Unraid's flag file cannot be written once the run has started: the tag they already run is reported, the update goes on
image $T/settle:latest settle1
managed one $T/settle:latest; start one; managed two $T/settle:latest; start two; run '{"selected": ["one", "two"]}'; notified 'the flags before'
image $T/flag:latest flag1; managed flagged $T/flag:latest; remote $T/flag:latest flag2; repush $T/settle:latest
flagfile=/var/lib/docker/unraid-update-status.json; cp $flagfile /tmp/flags.json; mkdir -p $hooks; echo "rm $flagfile && mkdir $flagfile" > $hooks/before-all
run '{"selected": ["one", "two", "flagged"]}'; says 'a flag that cannot be written' 'flagged: updated'
says 'a flag that cannot be written' "$T/settle:latest: could not check: Unraid's update flag could not be set, so its Docker page may still show an update"
notified 'a flag that cannot be written' warning 'Docker: 1 updated, 1 could not check'; rm -r $hooks; rmdir $flagfile && cp /tmp/flags.json $flagfile || fail 'the flag file is not back'
# Unraid's check fails after the run set a flag: the containers whose page may still show an update are named
repush $T/settle:latest; remote $T/flag:latest flag3; mkdir -p $hooks; echo 'touch /tmp/check-fails' > $hooks/after-all
run '{"selected": ["one", "two", "flagged"]}'; says 'a check that fails after a set flag' 'flagged: updated'
says 'a check that fails after a set flag' "Unraid's update check: could not check: it ended with an error, so its Docker page may still show an update for one, two"
notified 'a check that fails after a set flag' warning 'Docker: 1 updated, 1 could not check'; rm -r $hooks /tmp/check-fails
for c in one two flagged; do engine DELETE "/containers/$c?force=1" >/dev/null; rm "$templates/my-$c.xml"; done

# Policies. The container on $T/w:latest runs w1. Unraid's check runs in each run; seen <days> makes the times it kept that much older
policies() { # policies <the containers' policies> [<default>]
	run "{\"mode\": \"policies\", \"policies\": [{\"id\": \"now\", \"name\": \"Now\", \"action\": \"auto\", \"days\": 0}, {\"id\": \"wait\", \"name\": \"Wait\", \"action\": \"auto\", \"days\": 3}, {\"id\": \"tell\", \"name\": \"Tell\", \"action\": \"notify\", \"days\": 2}, {\"id\": \"off\", \"name\": \"Off\", \"action\": \"never\", \"days\": 0}], \"default\": \"${2:-off}\", \"assigned\": $1}"
}
times=/boot/config/plugins/auto.update.ng/docker-seen.json
seen() { php -n -r '$s = json_decode(file_get_contents($argv[1]), true); foreach ($s as &$t) foreach ($t["seen"] as &$v) $v["at"] -= $argv[2] * 86400; file_put_contents($argv[1], json_encode($s));' $times "$1"; }
digest() { php -n -r 'echo "sha256:", hash("sha256", "digest:$argv[1]");' "$1"; }; short() { digest "$1" | cut -c8-19; }
runs() { [ "$(inspect "$1" Image)" = "sha256:$(php -n -r 'echo hash("sha256", "image:$argv[1]");' "$2")" ] || fail "$3: $1 does not run $2"; } # runs <name> <label> <what>
W=registry.test/w:latest; rm -f $times; image $W w1; managed held $W; start held; was=$(inspect held Id)
policies '{"held": "wait"}'; expect 'a container on its newest version' "$pulls|$out" '0|Docker: nothing to report'
remote $W w2; policies '{"held": "wait"}'; expect 'a new version waits' "$pulls $(inspect held Id)" "0 $was"
says 'a new version waits' "held: waiting: version $(short w2) has waited 0 days of 3"; notified 'a new version waits'
expect "Unraid's own flag while a version waits" "$(flags held)" 'false '
# Each version waits on its own: w3 comes two days later and does not start the wait of w2 again. A container made again keeps the times
seen 2; remote $W w3; policies '{"held": "wait"}'; says 'a second version' "held: waiting: version $(short w2) has waited 2 days of 3"
engine DELETE '/containers/held?force=1'; managed held $W; start held; was=$(inspect held Id)
# A check with no answer, and one that failed, keep the times and install nothing
seen 1; remote $W w3 unchecked; policies '{"held": "wait"}'; expect 'no answer from the registry' "$pulls $(inspect held Id)" "0 $was"
says 'no answer from the registry' "held: could not check: Unraid's update check got no answer for $W"; notified 'no answer from the registry' warning 'Docker: 1 could not check'
remote $W w3; touch /tmp/check-fails; policies '{"held": "wait"}'; rm /tmp/check-fails; expect 'a check that failed' "$pulls $(inspect held Id)" "0 $was"
notified 'a check that failed' warning 'Docker: 1 could not check'
# So does Docker, when it does not answer about the image it runs
image=/images/$(inspect held Image)/json; php "$here/fake/docker.php" answer GET "$image" 500 busy; policies '{"held": "wait"}'; php "$here/fake/docker.php" answer GET "$image"
says 'no answer about its image' 'held: could not check: Docker did not answer about its image'; notified 'no answer about its image' warning 'Docker: 1 could not check'
# Nor is it made again when Docker does not answer whether it runs: it would be left stopped
mkdir -p $hooks/before $hooks/after; answer="php '$here/fake/docker.php' answer GET /containers/held/json"; echo "$answer 500 busy" > $hooks/before/held; echo "$answer" > $hooks/after/held
policies '{"held": "wait"}'; rm -r $hooks; says 'no answer whether it runs' 'held: not updated: Docker did not answer about it after its before hook'
expect 'no answer whether it runs' "$(inspect held Id) $(inspect held State Status)" "$was running"; notified 'no answer whether it runs' warning 'Docker: 1 not updated'
policies '{"held": "wait"}'; says 'the newest version that has waited' "held: version $(short w2) has waited 3 days of 3"; says 'the newest version that has waited' 'held: updated'
runs held w2 'the newest version that has waited'; expect 'it runs as before' "$(inspect held State Status)" running
grep -qF "fromImage=${W%:*}%40" <<< "${asked//%2F//}" || fail "no pull by digest: $asked"; [[ $asked != *'fromImage='*'w%3Alatest'* ]] || fail "a pull of the tag: $asked"
notified 'the newest version that has waited' normal 'Docker: 1 updated'; expect "Unraid's own flag after it" "$(flags held)" 'false '
was=$(inspect held Id); policies '{"held": "wait"}'; says 'the next version still waits' "held: waiting: version $(short w3) has waited 1 day of 3"; expect 'the next version still waits' "$(inspect held Id)" "$was"
seen 2; policies '{"held": "wait"}'; says 'the newest version of all' 'held: updated'; runs held w3 'the newest version of all'
expect "Unraid's own flag at the newest version" "$(flags held)" 'true '; notified 'the newest version of all' normal 'Docker: 1 updated'
# The registry deleted the version that has waited: the one before it that has waited too is installed. A version taken back is not installed
remote $W w4; policies '{"held": "wait"}'; remote $W w5; policies '{"held": "wait"}'; seen 4; remote $W w6; php "$here/fake/docker.php" gone w5
policies '{"held": "wait"}'; says 'a version the registry deleted' "held: version $(short w5) is no longer in the registry: manifest unknown: manifest unknown"
runs held w4 'a version the registry deleted'; notified 'a version the registry deleted' normal 'Docker: 1 updated'
seen 4; remote $W w4; was=$(inspect held Id); policies '{"held": "wait"}'; expect 'a version taken back' "$pulls $(inspect held Id)" "0 $was"; notified 'a version taken back'
# Two containers on one tag: one without a wait takes the newest, the other its own version, and this server's tag stays on the newest
managed quick $W; start quick; remote $W w7; policies '{"held": "wait"}'; seen 3; remote $W w8; policies '{"held": "wait", "quick": "now"}'
runs quick w8 'the one without a wait'; runs held w7 'the one that waits'; notified 'two policies on one tag' normal 'Docker: 2 updated'
expect "this server's tag" "$(answer Id GET "/images/$W/json")" "$(inspect quick Image)"
# All and Selected know no wait, whatever policies are saved: both take the newest at once
unused='"policies": [{"id": "wait", "name": "Wait", "action": "auto", "days": 3}], "default": "wait", "assigned": {}'
remote $W w8b; policies '{"held": "wait"}'; run "{\"mode\": \"selected\", \"selected\": [\"held\"], $unused}"; runs held w8b 'Selected, with a wait saved'; runs quick w8 'Selected, one that is not'; notified 'Selected, with a wait saved' normal 'Docker: 1 updated'
remote $W w8c; run "{\"mode\": \"all\", $unused}"; runs held w8c 'All, with a wait saved'; runs quick w8c 'All, with a wait saved'; notified 'All, with a wait saved: three others with an update too' normal 'Docker: 5 updated'
remote $W w8; run "{\"mode\": \"all\", $unused}"; notified 'All, back to the version before' normal 'Docker: 2 updated'
remote $W w7; policies '{"held": "now"}'; notified 'held, back to w7' normal 'Docker: 1 updated'; remote $W w8
# Update now does not wait. Only notify tells each version once, after its wait, and never installs. Never does nothing
policies '{"held": "wait"}'; runs held w7 'before Update now'; $plugin/scripts/update_containers held > /tmp/out 2>&1; runs held w8 'Update now'; notified 'Update now' normal 'Docker: 1 updated'
remote $W w9; policies '{"held": "tell"}'; notified 'only notify, before its wait'; seen 2; policies '{"held": "tell"}'; expect 'only notify pulls nothing' "$pulls" 0
says 'only notify' "held: update ready: version $(short w9)"; notified 'only notify' normal 'Docker: 1 update ready'; policies '{"held": "tell"}'; notified 'only notify, once'
# A look that gets no container list forgets nothing: what was told once is not told again. The times stay while a container is on the tag, also when the registry does not answer
php "$here/fake/docker.php" answer GET '/containers/json?all=1' 500 busy; $plugin/scripts/update_containers --look > /tmp/out 2>&1; php "$here/fake/docker.php" answer GET '/containers/json?all=1'
policies '{"held": "tell"}'; notified 'a look with no container list'
kept_left() { php -n -r '$s = json_decode(file_get_contents($argv[1]), true); if (isset($argv[3])) { $s[$argv[2]]["left"] = time() - $argv[3] * 86400; file_put_contents($argv[1], json_encode($s)); } echo isset($s[$argv[2]]) ? (isset($s[$argv[2]]["left"]) ? "left" : "in use") : "gone";' $times $W "$@"; }
expect 'a tag no container was on' "$(kept_left 400)" left; remote $W w9 unchecked; policies '{"held": "tell"}'; expect 'a tag in use again, with no answer' "$(kept_left)" 'in use'
notified 'a tag in use again, with no answer' warning 'Docker: 1 could not check'; remote $W w9; policies '{"held": "tell"}'; notified 'a tag in use again'
runs held w8 'only notify'; policies '{}'; expect 'never' "$pulls|$out" '0|No container has a policy that updates it: nothing was checked'
# A policy that is not in the list updates nothing, says so, and does not stop the others
was=$(inspect held Id); policies '{"held": "lost", "quick": "now"}'; says 'a policy that is not there' 'held: not updated: its policy is not in the list any more: choose one on the settings page'
expect 'a policy that is not there' "$(inspect held Id)" "$was"; runs quick w9 'the others'; notified 'a policy that is not there' warning 'Docker: 1 updated, 1 not updated'
run '{"mode": "policies", "default": "lost"}'; expect 'a default that is not in the list' "$status $pulls" '1 0'; notified 'a default that is not in the list' warning 'Docker: 1 could not check'
# A template that pulls on every run can take the newest version alone, and only once that one has waited
engine DELETE '/containers/quick?force=1' >/dev/null; rm "$templates/my-quick.xml"; sed -i 's#</Network>#</Network><ExtraParams>--pull=always</ExtraParams>#' $templates/my-held.xml
seen 3; remote $W w10; policies '{"held": "wait"}'; expect '--pull=always with an older version that has waited' "$pulls $(inspect held Id)" "0 $was"; notified '--pull=always with an older version that has waited'
seen 4; policies '{"held": "wait"}'; runs held w10 '--pull=always once the newest has waited'; notified '--pull=always once the newest has waited' normal 'Docker: 1 updated'
sed -i 's#<ExtraParams>--pull=always</ExtraParams>##' $templates/my-held.xml
# An owner and its sharer with policies of their own: the owner takes an older version, its sharer is made again on it and keeps its image
V=registry.test/v:latest; image $V v1; managed door $V; start door; managed guest $W container:door; start guest; policies '{"door": "wait", "guest": "off"}'
remote $V v2; remote $W w11; policies '{"door": "wait", "guest": "off"}'; seen 3; remote $V v3; policies '{"door": "wait", "guest": "off"}'
runs door v2 'an owner that waits'; says 'the sharer of an owner that waits' 'guest: rebuilt: uses the network of door, which this run updated'
runs guest w10 'the sharer of an owner that waits'; expect 'the sharer of an owner that waits' "$(inspect guest HostConfig NetworkMode) $(inspect guest State Status)" "container:$(inspect door Id) running"
notified 'an owner that waits' normal 'Docker: 1 updated'
# Also where webgui rebuilds sharers itself: only its update script does, and an older version is not installed by that
seen 3; remote $V v4; echo '<?php function rebuildNetworkDependents() {}' >> $dockerman/include/Helpers.php; policies '{"door": "wait", "guest": "off"}'; sed -i '$d' $dockerman/include/Helpers.php
runs door v3 "an owner that waits, with webgui's own rebuild"; expect "an owner that waits, with webgui's own rebuild" "$(inspect guest HostConfig NetworkMode)" "container:$(inspect door Id)"; notified "an owner that waits, with webgui's own rebuild" normal 'Docker: 1 updated'
# The look between two runs times what is out, changes nothing and leaves no record
remote $V v5; was="$(inspect door Id) $(kept docker)"; $plugin/scripts/update_containers --look > /tmp/out 2>&1; expect 'a look' "$? $(cat /tmp/out)" '0 '
expect 'a look changes nothing' "$(inspect door Id) $(kept docker)" "$was"; notified 'a look'; grep -qF "$(digest v5)" $times || fail "a look kept no time: $(cat $times)"
# Of more versions than the file keeps, the oldest stay: they end their wait first
php -n -r '$s = json_decode(file_get_contents($argv[1]), true); $v = [["digest" => $argv[3], "at" => time()]]; for ($i = 1; $i < 400; $i++) $v[] = ["digest" => "sha256:$i", "at" => time()]; $s[$argv[2]]["seen"] = $v; file_put_contents($argv[1], json_encode($s));' $times $V "$(digest v3)"
$plugin/scripts/update_containers --look > /tmp/out 2>&1; expect 'more versions than are kept' "$(php -n -r '$v = array_column(json_decode(file_get_contents($argv[1]), true)[$argv[2]]["seen"], "digest"); echo count($v), " $v[1] $v[398] $v[399]";' $times $V)" "400 sha256:1 sha256:398 $(digest v5)"
# The registry deleted a version that another container on the tag runs: what came after it is still newer for that one
D=registry.test/d:latest; image $D d1; managed late $D; start late; policies '{"late": "wait"}'; image $D d2; managed early $D; start early; policies '{"late": "wait", "early": "tell"}'
seen 1; remote $D d3; policies '{"late": "wait", "early": "tell"}'; seen 2; remote $D d4; php "$here/fake/docker.php" gone d2; policies '{"late": "wait", "early": "tell"}'
says 'a deleted version another container runs' "late: version $(short d2) is no longer in the registry: manifest unknown: manifest unknown"
says 'a deleted version another container runs' "late: waiting: version $(short d3) has waited 2 days of 3"; says 'a deleted version another container runs' "early: update ready: version $(short d3)"
expect 'what the file keeps of it' "$(php -n -r 'echo implode(" ", json_decode(file_get_contents($argv[1]), true)[$argv[2]]["runs"]);' $times $D | tr ' ' '\n' | sort -u)" "$(digest d1)"
notified 'a deleted version another container runs' normal 'Docker: 1 update ready'; for c in late early; do engine DELETE "/containers/$c?force=1" >/dev/null; rm "$templates/my-$c.xml"; done
# Another pull moves the tag while an older version is installed: the tag stays on what that pull brought, and is not put back
M=registry.test/m:latest; image $M m1; managed stay $M; start stay; managed swift $M; start swift; policies '{"stay": "wait"}'; remote $M m2; policies '{"stay": "wait"}'; seen 2
remote $M m3; policies '{"stay": "wait", "swift": "now"}'; runs swift m3 'the one on the newest version'; notified 'the one on the newest version' normal 'Docker: 1 updated'; seen 1
cp $dockerman/scripts/rebuild_container /tmp/rebuild_container; remote $M m4
echo "<?php exec('curl -s --unix-socket /var/run/docker.sock -X POST \"http://docker/images/create?fromImage=$M\"'); ?>" >> $dockerman/scripts/rebuild_container
policies '{"stay": "wait"}'; cp /tmp/rebuild_container $dockerman/scripts/rebuild_container; runs stay m2 'a pull in the meantime'; notified 'a pull in the meantime' normal 'Docker: 1 updated'
expect "this server's tag after a pull in the meantime" "$(answer Id GET "/images/$M/json")" "sha256:$(php -n -r 'echo hash("sha256", "image:m4");')"
for c in stay swift; do engine DELETE "/containers/$c?force=1" >/dev/null; rm "$templates/my-$c.xml"; done
# A file that cannot be read starts the waits again; one that cannot be written is told
echo 'no JSON' > $times; policies '{"door": "wait"}'; says 'times that cannot be read' "$times could not be read: every wait for a container update starts again"; notified 'times that cannot be read'
rm $times; mkdir -p $times.tmp; policies '{"door": "wait"}'; notified 'times that cannot be written' alert 'Docker: 1 needs attention'; rmdir $times.tmp
# Unraid's update script gives a container on br0 its route for remote WireGuard access, its rebuild script does not
php -n -r '$s = json_decode(file_get_contents($argv[1]), true); $s["networks"]["br0"] = "macvlan"; file_put_contents($argv[1], json_encode($s));' /var/lib/aung-fake/docker.json
printf '#!/bin/bash\necho "$*" >> /tmp/routes\n' > /usr/local/bin/nsenter; chmod +x /usr/local/bin/nsenter; mkdir -p /etc/wireguard; echo 'Network:0="10.253.0.0/24"' > /etc/wireguard/wg0.cfg
rm -f $times; managed roam $W br0; start roam; echo roam > /var/lib/docker/unraid-autostart; policies '{"roam": "wait"}'; seen 3; remote $W w12; rm -f /tmp/routes; policies '{"roam": "wait"}'
runs roam w11 'an older version on br0'; notified 'an older version on br0' normal 'Docker: 1 updated'; grep -qF 'ip -4 route add 10.253.0.0/24 via' /tmp/routes || fail 'an older version on br0 has no route for WireGuard'
rm -r /usr/local/bin/nsenter /etc/wireguard /var/lib/docker/unraid-autostart
for c in held guest door roam; do engine DELETE "/containers/$c?force=1" >/dev/null; rm "$templates/my-$c.xml"; done

# Docker stops answering while a container is updated (that is not "gone"), then after the first step, then is off
mkdir -p $hooks/before; echo 'kill "$(cat /var/run/dockerd.pid)"' > $hooks/before/second; remote $T/web:latest web11
run '{"selected": ["second"]}'; says 'Docker stopped during an update' 'second: could not check: Docker did not answer after its update'
notified 'Docker stopped during an update' warning 'Docker: 1 could not check'
echo $$ > /var/run/dockerd.pid
run '{"mode": "all"}'; says 'a list that cannot be read' 'Docker: could not check: its container list could not be read'
notified 'a list that cannot be read' warning 'Docker: 1 could not check'
rm /var/run/dockerd.pid
run '{"mode": "all"}'; expect 'Docker off' "$out" 'Docker is not running: nothing was checked'; notified 'Docker off'
clean
echo "Docker run passed [Unraid $version]"
