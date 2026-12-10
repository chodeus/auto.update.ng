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
unsaid 'a third-party container under all' stack-db; says 'an old image nothing uses' "old image ${old:7:12}: removed"
expect 'the old image' "$(answer message GET "/images/$old/json")" "No such image: $old"; notified 'the other update' normal 'Docker: 1 updated'

# Both run the newest image and Unraid still flags an update: no restart
remote $T/web:latest web3; engine POST "/images/create?fromImage=$T/web:latest" >/dev/null
managed first $T/web:latest; start first; managed second $T/web:latest; start second; was=$(inspect first Id)
run '{"mode": "all"}'; says 'a stale flag' 'first: already runs the newest image'; expect 'a stale flag restarts nothing' "$(inspect first Id)" "$was"; notified 'a stale flag'

# The registry does not answer Unraid's check and Docker pulls all the same; then it refuses both; then it knows of an update and the pull fails
remote $T/web:latest web4; refuse $T/web:latest HEAD 404 MANIFEST_UNKNOWN manifest unknown
run '{"selected": ["first"]}'; says 'an unknown flag, settled by the pull' 'first: updated'; notified 'an unknown flag' normal 'Docker: 1 updated'
grep -q '^HEAD /v2/app/web/manifests/latest 404$' $fake/log || fail "the registry answered Unraid's check: $(cat $fake/log)"
remote $T/web:latest web5; refuse $T/web:latest ANY 401 UNAUTHORIZED authentication required
run '{"mode": "all"}'; says 'an unknown flag and a refused pull' 'first: could not check: pull failed: unauthorized'
notified 'an unknown flag and a refused pull' warning 'Docker: 2 could not check'
refuse $T/web:latest GET 429 TOOMANYREQUESTS You have reached your pull rate limit
run '{"mode": "all"}'; says 'a known update and a failed pull' 'second: not updated: pull failed: toomanyrequests: You have reached your pull rate limit'
unsaid 'a failed pull' updating; notified 'a failed pull' warning 'Docker: 2 not updated'
refuse $T/web:latest

# A stopped container is updated and stays stopped; of the two old images, the one another tag names is kept
engine POST '/containers/second/stop?t=1' >/dev/null; old=$(inspect first Image); image $T/web:keep web4; remote $T/web:latest web6
expect 'two tags on one image' "$(answer Id GET "/images/$T/web:keep/json")" "$old"
run '{"mode": "all"}'; says 'a running container' 'first: updated'; says 'a stopped container' 'second: updated'
expect 'a stopped container stays stopped' "$(inspect second State Status)" created
says 'an old image another tag names' "old image ${old:7:12}: kept, the tag $T/web:keep names it"
expect 'the other old image' "$(grep -c '^old image .*: removed$' <<< "$out")" 1; notified 'two updates' normal 'Docker: 2 updated'
clean
echo "Docker run on a real Docker passed [Unraid $version]"
