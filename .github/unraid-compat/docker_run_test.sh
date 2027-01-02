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
run '{"mode": "all"}'; try_at docker; says 'an unknown flag and a refused pull' "first: could not check: pull failed, next try at $at: pull access denied for $T/web"
told 'an unknown flag and a refused pull' '2 could not be checked.' "Could not check<br>• first: pull failed, next try at $at: check the Log tab<br>• second: pull failed, next try at $at: check the Log tab"
notified 'an unknown flag and a refused pull' warning 'Docker: 2 could not check'
remote $T/web:latest web6; remote $T/web:latest error 200 'toomanyrequests: rate limit'
run '{"mode": "all", "notify": false}'; try_at docker; says 'a known update and a failed pull' "second: not updated: pull failed, next try at $at: toomanyrequests: rate limit"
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
