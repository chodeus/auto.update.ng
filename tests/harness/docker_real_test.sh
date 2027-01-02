#!/bin/bash
# The plugin's Docker run on one Unraid version with a real Docker, which pulls from a registry the test controls: what
# the row tests take from the fake Docker is seen on a real one. Under run.sh: docker_real_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2015,SC2016  # the last link of each chain is fail, which exits; what stands in single quotes is PHP's
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/../../.github/unraid-compat/docker_lib.sh" "$1" "$2" "$(dirname "$0")/engine.sh"
T=registry.test/app; plugin=$docroot/plugins/auto.update.ng; settings=/boot/config/plugins/auto.update.ng/settings.json
mkdir -p "$(dirname $settings)" && cp -a "$here/../../src/auto.update.ng/usr/local/emhttp/plugins/auto.update.ng" $docroot/plugins/ || fail 'the plugin did not install'

# run <settings.json's docker group>: one run. $out is what it printed, $fake/log what the registry was asked in it
run() { echo "{\"docker\": $1}" > $settings; : > $fake/log; out=$($plugin/scripts/update_containers 2>&1); }
# gone <what> <image Id>: nothing used the old image and Docker has it no more. From webgui PR #2807 Unraid's script removes it before the plugin looks
gone() {
	grep -qxE "old image ${2:7:12}: (removed|gone already)" <<< "$out" || fail "$1: no line for the old image ${2:7:12} in: $out"
	expect "$1" "$(answer message GET "/images/$2/json")" "No such image: $2"
}
# webgui PR #2824: Unraid's own update script rebuilds what shares the network of the container it updated, and the plugin leaves that to it
unraid_rebuilds=$(grep -q 'function rebuildNetworkDependents' $dockerman/include/Helpers.php && echo 1 || echo 0)

image $T/web:latest web1; image $T/db:latest db1
managed first $T/web:latest; start first; managed second $T/web:latest; start second
docker run -d --name=stack-db $T/db:latest >/dev/null || fail 'a third-party container'
expect 'the containers as Unraid lists them' "$(php -r 'require "/usr/local/emhttp/plugins/dynamix.docker.manager/include/DockerClient.php";
	foreach ((new DockerClient)->getDockerContainers() as $c) echo $c["Name"], " ", $c["Image"], " ", $c["Running"] ? "runs" : "stopped", "; ";')" \
	"first $T/web:latest runs; second $T/web:latest runs; stack-db $T/db:latest runs; "
remote $T/web:latest web2

# One selected container on a shared tag is updated; the image it left stays while the other container runs it
was=$(inspect first Id); old=$(inspect first Image)
run '{"selected": ["first"]}'; says 'the selected container' 'first: updated'; unsaid 'the one not selected' 'second: '
[ "$(inspect first Id)" != "$was" ] || fail 'the updated container kept its Id'
expect 'the updated container' "$(inspect first State Status) $(inspect first Image)" "running $(answer Id GET "/images/$T/web:latest/json")"
says 'an old image another container runs' "old image ${old:7:12}: kept, container second uses it"; notified 'one update' normal 'Docker: 1 updated'
# Docker names a container's image by Id once its tag has moved: the other one is found by its image, then nothing uses the old image
run '{"mode": "all"}'; says 'the container left on the old image' 'second: updated'; unsaid 'the updated one' 'first: '
unsaid 'a third-party container under all' stack-db; gone 'an old image nothing uses' "$old"; notified 'the other update' normal 'Docker: 1 updated'

# Both run the newest image and Unraid still flags an update: no restart. From webgui PR #2723 its flag is right, and the run has nothing to say
remote $T/web:latest web3; engine POST "/images/create?fromImage=$T/web:latest" >/dev/null
managed first $T/web:latest; start first; managed second $T/web:latest; start second; was=$(inspect first Id)
run '{"mode": "all"}'; [ "$out" = 'Docker: nothing to report' ] || says 'a stale flag' 'first: already runs the newest image'
expect 'a stale flag restarts nothing' "$(inspect first Id)" "$was"; notified 'a stale flag'
expect 'the Docker page after a stale flag' "$(flags first second)" 'true true '
# A rebuild for another platform moves the tag's digest and keeps its image. Unraid flags an update on every version: no
# restart, the flag set so the page reads up to date, and the next run asks the registry for no manifest
repush $T/web:latest
run '{"mode": "all"}'; says 'a re-pushed tag' 'first: already runs the newest image'; says 'a re-pushed tag' "$T/web:latest: Unraid's update flag set to up to date"
expect 'a re-pushed tag restarts nothing' "$(inspect first Id)" "$was"; notified 'a re-pushed tag'
expect 'the Docker page after a re-pushed tag' "$(flags first second)" 'true true '
run '{"mode": "all"}'; expect 'the run after a re-pushed tag' "$out|$(grep -c '^GET /v2/app/web/manifests/' $fake/log)" 'Docker: nothing to report|0'

# The registry does not answer Unraid's check and Docker pulls all the same; then it refuses both; then it knows of an update and the pull fails
remote $T/web:latest web4; refuse $T/web:latest HEAD 404 MANIFEST_UNKNOWN manifest unknown
run '{"selected": ["first"]}'; says 'an unknown flag, settled by the pull' 'first: updated'; notified 'an unknown flag' normal 'Docker: 1 updated'
grep -q '^HEAD /v2/app/web/manifests/latest 404$' $fake/log || fail "the registry answered Unraid's check: $(cat $fake/log)"
remote $T/web:latest web5; refuse $T/web:latest ANY 401 UNAUTHORIZED authentication required
run '{"mode": "all"}'; try_at docker; says 'an unknown flag and a refused pull' "first: could not check: pull failed, next try at $at: unauthorized"
notified 'an unknown flag and a refused pull' warning 'Docker: 2 could not check'
refuse $T/web:latest GET 429 TOOMANYREQUESTS You have reached your pull rate limit
run '{"mode": "all"}'; try_at docker; says 'a known update and a failed pull' "second: not updated: pull failed, next try at $at: toomanyrequests: You have reached your pull rate limit"
unsaid 'a failed pull' updating; notified 'a failed pull' warning 'Docker: 2 not updated'
refuse $T/web:latest

# A stopped container is updated and stays stopped; of the two old images, the one another tag names is kept
engine POST '/containers/second/stop?t=1' >/dev/null; old=$(inspect first Image); image $T/web:keep web4; remote $T/web:latest web6
expect 'two tags on one image' "$(answer Id GET "/images/$T/web:keep/json")" "$old"
run '{"mode": "all"}'; says 'a running container' 'first: updated'; says 'a stopped container' 'second: updated'
expect 'a stopped container stays stopped' "$(inspect second State Status)" created
says 'an old image another tag names' "old image ${old:7:12}: kept, the tag $T/web:keep names it"
expect 'the other old image' "$(grep -cE '^old image .*: (removed|gone already)$' <<< "$out")" 1; notified 'two updates' normal 'Docker: 2 updated'

# An owner of a network gets a new Id, which Docker stores in full: what shares its network is rebuilt on it, running or stopped as it was
image $T/vpn:latest vpn1; managed vpn $T/vpn:latest; start vpn
managed app $T/web:latest container:vpn; start app; managed idle $T/web:latest container:vpn
docker run -d --name=stack-app --net=container:vpn $T/db:latest >/dev/null || fail 'a third-party container on the network'
printf 'vpn 1\nidle\n' > /var/lib/docker/unraid-autostart; remote $T/vpn:latest vpn2
expect 'a sharer names its owner by the full Id' "$(inspect app HostConfig NetworkMode)" "container:$(inspect vpn Id)"
run '{"selected": ["vpn"]}'; says 'the owner' 'vpn: updated'; on="container:$(inspect vpn Id)"
if [ "$unraid_rebuilds" = 1 ]; then
	stopped=created; rm -f /tmp/notifications/*/*.notify
else
	says "the owner's wait" 'waiting 1 seconds for vpn, its autostart wait on the Docker page'; stopped=exited
	says 'a running sharer' 'app: rebuilt: uses the network of vpn, which this run updated'
	says 'a stopped sharer' 'idle: rebuilt: uses the network of vpn, which this run updated'
	none='and Unraid has no template to rebuild it from: make it again with the tool that made it'
	says 'a third-party sharer' "stack-app: needs attention: it uses the network of vpn, which this run updated, $none"
	notified 'an updated owner' alert 'Docker: 1 updated, 1 needs attention'
fi
expect 'the sharers' "$(inspect app State Status) $(inspect app HostConfig NetworkMode) $(inspect idle State Status) $(inspect idle HostConfig NetworkMode)" "running $on $stopped $on"

# Where the plugin does the rebuilds: the owner's hooks stop and start a sharer, which is rebuilt before the after hook. They stop and start the owner: after that hook
if [ "$unraid_rebuilds" = 0 ]; then
	hooked before vpn 'app/stop?t=1'; hooked after vpn app/start; remote $T/vpn:latest vpn2a
	run '{"selected": ["vpn"]}'; notified "a sharer its owner's hooks stop and start" normal 'Docker: 1 updated'
	expect "a sharer its owner's hooks stop and start" "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) running"
	hooked before vpn 'vpn/stop?t=1'; hooked after vpn vpn/start; remote $T/vpn:latest vpn2b
	run '{"selected": ["vpn"]}'
	expect 'the sharer of an owner its hooks stop and start' "$(inspect app HostConfig NetworkMode) $(inspect app State Status)" "container:$(inspect vpn Id) running"
	notified 'an owner its hooks stop and start' normal 'Docker: 1 updated'; rm -r $hooks
fi

# Owner and sharer both have an update: the owner goes first, and its sharer is updated, not rebuilt. A chain is followed.
# Where the plugin does the rebuilds, a sharer whose tag has moved on is left as it is, and so is a paused one
managed tail $T/db:latest container:app; start tail; remote $T/vpn:latest vpn3; remote $T/web:latest web7; was=$(inspect idle Id)
managed nap $T/db:latest container:vpn; start nap; engine POST /containers/nap/pause >/dev/null; nap=$(inspect nap Id)
run '{"selected": ["app", "vpn"]}'; expect 'the owner goes first' "$(grep ': updating$' <<< "$out" | tr '\n' ' ')" 'vpn: updating app: updating '
unsaid 'a sharer that is updated' 'app: rebuilt'
expect 'the chain' "$(inspect app HostConfig NetworkMode) $(inspect tail HostConfig NetworkMode) $(inspect tail State Status)" "container:$(inspect vpn Id) container:$(inspect app Id) running"
if [ "$unraid_rebuilds" = 1 ]; then
	rm -f /tmp/notifications/*/*.notify
else
	says 'a sharer of an updated sharer' 'tail: rebuilt: uses the network of app, which this run updated'
	page='open the Docker page, where Unraid rebuilds'
	moved="but a rebuild could change its image (the Repository in its template does not name the image it runs on this server), so it is left as it is. To rebuild it: $page"
	says 'a sharer on a tag with another image' "idle: needs attention: it uses the network of vpn, which this run updated, $moved idle"
	says 'a paused sharer' "nap: needs attention: it uses the network of vpn, which this run updated: it is paused, and a rebuild would remove it. Resume it, then $page nap"
	expect 'the sharers that are left' "$(inspect idle Id) $(inspect nap Id) $(inspect nap State Status)" "$was $nap paused"
	notified 'owner and sharer' alert 'Docker: 2 updated, 2 needs attention'
fi

# Unraid's script removes the container first: then Docker cannot start the one, and refuses to make the other
extra() { sed -i "s#</Container>#  <ExtraParams>$2</ExtraParams>\n</Container>#" "$templates/my-$1.xml"; } # extra <name> <Extra Parameters>
managed second $T/web:latest; start second; remote $T/web:latest web8; extra first --entrypoint=/missing; extra second --memory=1k
run '{"selected": ["first", "second"]}'
says 'a container Docker cannot start' 'first: needs attention: it ran before the update and does not run now: start it on the Docker page'
expect 'a container Docker cannot start' "$(inspect first State Status)" created
gone='it is gone: Unraid removed it for the update and could not make it again. To get it back: Docker page, Add Container, pick its template'
says 'a container Docker refuses to make' "second: needs attention: $gone"
expect 'a container Docker refuses to make' "$(answer message GET /containers/second/json)" 'No such container: second'
notified 'two containers that did not come back' alert 'Docker: 2 needs attention'

# An official image has no slash: Unraid names it library/..., and Docker takes that name from Docker Hub, here from its mirror
image library/plain:latest plain1; managed plain plain:latest; start plain; old=$(inspect plain Image); remote library/plain:latest plain2
run '{"selected": ["plain"]}'; says 'an official image' 'pulling library/plain:latest'; says 'an official image' 'plain: updated'
gone "an official image's old image" "$old"; notified 'an official image' normal 'Docker: 1 updated'

# A Repository that pins its image to a digest, a tag before it or not: no update can change the container, so nothing is pulled for it
remote $T/pin:latest pin1; pin=$(cat $fake/app/pin/tags/latest); managed pin "$T/pin@sha256:$pin"; start pin; managed both "$T/pin:latest@sha256:$pin"
remote $T/pin:latest pin2; run '{"selected": ["pin", "both"]}'; unsaid 'a pinned digest' pulling; notified 'a pinned digest'
for c in pin both; do says 'a pinned digest' "$c: skipped, its Repository pins the image to a digest"; done

# A selected container that Docker no longer has, its template still there, is passed over; a third-party one is named
managed ghost $T/db:latest; engine DELETE '/containers/ghost?force=1' >/dev/null; remote $T/db:latest db2
run '{"selected": ["ghost", "stack-db"]}'; unsaid 'a removed container' ghost; unsaid 'a removed container' pulling
says 'a selected third-party container' "stack-db: skipped, Unraid's Docker manager did not make it"; notified 'nothing to update'

# The registry is down: Unraid's check and Docker's pull both fail, for a container with an update there as for one without
remote $T/vpn:latest vpn4; down; run '{"selected": ["plain", "vpn", "app"]}'; try_at docker
for c in vpn app; do grep -qE "^$c: could not check: pull failed, next try at $at: .*registry\.test.*connection refused\$" <<< "$out" || fail "$c, the registry down: $out"; done
grep -q "^plain: could not check: pull failed, next try at $at: .*registry-1\.docker\.io" <<< "$out" || fail "an official image, its mirror down: $out"
notified 'the registry down' warning 'Docker: 3 could not check'
clean
echo "Docker run on a real Docker passed [Unraid $version]"
