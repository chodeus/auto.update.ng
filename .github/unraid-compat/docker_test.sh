#!/bin/bash
# The Docker test bed on one Unraid version: Unraid's own Docker manager, on the fake Docker and registry, answers as the
# plugin relies on. Usage: docker_test.sh <webgui-tree> <unraid-version>
# shellcheck disable=SC2016  # the single-quoted code is PHP's to expand
set -u
# shellcheck source=.github/unraid-compat/docker_lib.sh
. "$(dirname "$0")/docker_lib.sh" "$1" "$2"
T=registry.test/app

# unraid <php> [argument...]: PHP run after Unraid's own Docker client is loaded, as an entry script loads it
unraid() { php -r 'require_once "/usr/local/emhttp/plugins/dynamix.docker.manager/include/DockerClient.php"; $client = new DockerClient(); '"$1" "${@:2}"; }
# listed <name>: its Image, the lengths of Id and ImageId, Running, NetworkMode and Manager in Unraid's container list
listed() {
	unraid 'foreach ($client->getDockerContainers() as $c) if ($c["Name"] === $argv[1])
		echo implode(" ", [$c["Image"], strlen($c["Id"]), strlen($c["ImageId"]), var_export($c["Running"], true), $c["NetworkMode"], var_export($c["Manager"], true)]);' "$1"
}
# info <name> template|updated: one value of Unraid's per-container info
info() {
	unraid '$all = (new DockerTemplates())->getAllInfo();
		echo isset($all[$argv[1]]) ? var_export($all[$argv[1]][$argv[2]] ?? null, true) : "not in the info";' "$1" "$2"
}
check() { $dockerman/scripts/dockerupdate check nonotify || fail "Unraid's update check"; }
# pulled <tag>: the last line Docker sends for a pull through Unraid's client
pulled() {
	unraid '$client->pullImage($argv[1], function ($line) { $l = json_decode($line, true); if (is_array($l)) echo $l["error"] ?? $l["message"] ?? $l["status"], "\n"; });' "$1" | tail -1
}
# update <name>: Unraid's own update script, as the plugin runs it; PHP exits 255 on a fatal error
update() { $dockerman/scripts/update_container "$1" >/dev/null; [ $? -ne 255 ] || fail "Unraid's update script crashed on $1"; }
# on_its_tag <name> <tag>: whether the container runs the image its tag points to
on_its_tag() {
	unraid '$tagged = $client->getImageID($argv[2]);
		echo $tagged === null ? "no image has the tag" : (array_column($client->getDockerContainers(), "ImageId", "Name")[$argv[1]] === $tagged ? "yes" : "no");' "$1" "$2"
}

# Unraid's list and info: a container its Docker manager made, and one it did not
image $T/web:latest web1; image $T/db:latest db1
managed app $T/web:latest; start app
docker run -d --name=stack-db $T/db:latest >/dev/null || fail 'a third-party container'
expect "a managed container in Unraid's list" "$(listed app)" "$T/web:latest 12 12 true bridge 'dockerman'"
expect "a third-party container in Unraid's list" "$(listed stack-db)" "$T/db:latest 12 12 true bridge false"
expect "a managed container's template" "$(info app template)" "'$templates/my-app.xml'"
expect "a third-party container's template" "$(info stack-db template)" NULL

# Docker reads a name with no tag as its :latest: the list keeps the name, and the image answers to it
docker run -d --name=plain $T/db >/dev/null || fail 'a container from a name with no tag'
expect "a container from a name with no tag in Docker's list" "$(engine GET '/containers/json?all=1' \
	| php -r 'foreach (json_decode(stream_get_contents(STDIN), true) as $c) if ($c["Names"] === ["/plain"]) echo $c["Image"];')" "$T/db"
expect 'an image inspected by a name with no tag' "$(engine GET "/images/$T/db/json" | php -r 'echo json_decode(stream_get_contents(STDIN), true)["Id"] ?? "";')" \
	"sha256:$(printf %s image:db1 | sha256sum | cut -d' ' -f1)"

# Unraid's update flag follows the registry
check; expect 'the flag when the registry holds the same image' "$(info app updated)" "'true'"
remote $T/web:latest web2; check; expect 'the flag when the registry holds a newer image' "$(info app updated)" "'false'"
remote $T/web:latest web2 unchecked; check; expect 'the flag when the registry does not answer' "$(info app updated)" "'NULL'"

# A pull moves the tag and leaves the container on its image; a refused pull and one that fails part-way say why
expect 'a container on the image of its tag' "$(on_its_tag app $T/web:latest)" yes
expect 'a pull of a newer image' "$(pulled $T/web:latest)" "Status: Downloaded newer image for $T/web:latest"
expect 'a container whose tag moved' "$(on_its_tag app $T/web:latest)" no
expect 'a pull with nothing newer' "$(pulled $T/web:latest)" "Status: Image is up to date for $T/web:latest"
expect 'a pull answered in chunks, as dockerd streams it' "$(curl -s -D - -o /dev/null --unix-socket /var/run/docker.sock \
	-X POST "http://docker/images/create?fromImage=$T/web:latest" | tr -d '\r' | grep -i '^transfer-encoding:')" 'Transfer-Encoding: chunked'
remote $T/web:latest error 404 "pull access denied for $T/web"
expect 'a pull Docker refuses' "$(pulled $T/web:latest)" "pull access denied for $T/web"
expect 'a refused pull answered whole, not streamed' "$(curl -s -D - -o /dev/null --unix-socket /var/run/docker.sock \
	-X POST "http://docker/images/create?fromImage=$T/web:latest" | tr -d '\r' | grep -ci '^transfer-encoding:')" 0
remote $T/web:latest error 200 'unexpected EOF'
expect 'a pull that fails part-way' "$(pulled $T/web:latest)" 'unexpected EOF'

# Unraid's update script: a new container on the tag's image
was=$(inspect app Id); remote $T/web:latest web2
update app
[ "$(inspect app Id)" != "$was" ] || fail 'an updated container kept its Id'
expect 'an updated container' "$(inspect app State Status) $(on_its_tag app $T/web:latest)" 'running yes'
# After a pull that came first the script finds no old image and removes nothing
old=$(inspect app Image); remote $T/web:latest web3
expect 'a pull before the script' "$(pulled $T/web:latest)" "Status: Downloaded newer image for $T/web:latest"
update app
expect 'the old image when the pull came before the script' "$(on_its_tag app $T/web:latest) $(answer Id GET "/images/$old/json")" "yes $old"
# Its own pull moves the tag: it removes the old image itself, by force, even when a stopped container still uses it
managed twin $T/web:latest; old=$(inspect app Image); remote $T/web:latest web4
update app
expect 'a stopped container left by the script on a removed image' "$(inspect twin Image) $(answer message GET "/images/$old/json")" "$old No such image: $old"
# A stopped container stays stopped; a failed pull leaves the container alone
engine POST '/containers/app/stop?t=1' >/dev/null; remote $T/web:latest web5
update app
expect 'a stopped container after its update' "$(inspect app State Status) $(on_its_tag app $T/web:latest)" 'created yes'
start app; was=$(inspect app Id); remote $T/web:latest error 200 'unexpected EOF'; logged=$(wc -l < $fakes)
update app
expect 'a container whose pull failed' "$(tail -n "+$((logged + 1))" $fakes | grep -c 'POST /images/create') $(inspect app Id) $(inspect app State Status)" "1 $was running"
# The script removes the container first: a start that fails leaves it created, a create that fails leaves nothing
remote $T/web:latest web6; php "$here/fake/docker.php" fail app start 'failed to set up container networking'
update app
expect 'a container that cannot start after its update' "$(inspect app State Status) $(on_its_tag app $T/web:latest)" 'created yes'
remote $T/web:latest web7; php "$here/fake/docker.php" fail app create 'no space left on device'
update app
expect 'a container that cannot be created again' "$(answer message GET /containers/app/json)" 'No such container: app'

# A plain image removal by Id: refused while two tags name the image or a container uses it; with one tag it takes the tag too
managed app $T/web:latest; start app; used=$(inspect app Image); by=$(inspect app Id | cut -c1-12); remote $T/web:latest web8
expect 'a pull before the removals' "$(pulled $T/web:latest)" "Status: Downloaded newer image for $T/web:latest"
image $T/web:stable web8; new=$(answer Id GET "/images/$T/web:stable/json"); no='conflict: unable to delete'
expect 'removal of an image two tags name' "$(answer message DELETE "/images/$new")" "$no ${new:7:12} (must be forced) - image is referenced in multiple repositories"
expect 'removal of an image a running container uses' "$(answer message DELETE "/images/$used")" "$no ${used:7:12} (cannot be forced) - image is being used by running container $by"
engine POST '/containers/app/stop?t=1' >/dev/null
expect 'removal of an image a stopped container uses' "$(answer message DELETE "/images/$used")" "$no ${used:7:12} (must be forced) - image is being used by stopped container $by"
engine DELETE '/containers/app?force=1' >/dev/null
expect 'removal of an image nothing uses' "$(engine DELETE "/images/$used") $(answer message GET "/images/$used/json")" "[{\"Deleted\":\"$used\"}] No such image: $used"
image $T/web:latest web9
expect 'removal of an image one tag names' "$(engine DELETE "/images/$new")" "[{\"Untagged\":\"$T/web:stable\"},{\"Deleted\":\"$new\"}]"

# Pause through Unraid's client; Docker's answers to a start and a second pause
expect 'a pause' "$(unraid 'var_export($client->pauseContainer($argv[1]));' stack-db) $(inspect stack-db State Status) $(inspect stack-db State Running)" 'true paused true'
expect 'a start of a paused container' "$(answer message POST /containers/stack-db/start)" 'cannot start a paused container, try unpause instead'
expect 'a pause of a paused container' "$(answer message POST /containers/stack-db/pause)" "container $(inspect stack-db Id) is already paused"
expect 'an unpause' "$(unraid 'var_export($client->resumeContainer($argv[1]));' stack-db) $(inspect stack-db State Status)" 'true running'

# A container on another's network names the owner's Id; once the owner is recreated, Unraid's list cannot name it
image $T/vpn:latest vpn1
managed vpn $T/vpn:latest; start vpn; owner=$(inspect vpn Id)
managed torrent $T/web:latest container:vpn
expect "another container's network in Docker's inspect" "$(inspect torrent HostConfig NetworkMode)" "container:$owner"
expect "another container's network in Unraid's list" "$(listed torrent | cut -d' ' -f5)" container:vpn
# A paused owner still shares its network; a stopped one does not
engine POST /containers/vpn/pause >/dev/null; start torrent
engine POST '/containers/torrent/stop?t=1' >/dev/null; engine POST '/containers/vpn/stop?t=1' >/dev/null
expect 'a start while the owner is stopped' "$(answer message POST /containers/torrent/start)" 'cannot join network namespace of a non running container: container vpn is exited'
managed vpn $T/vpn:latest
[ "$(inspect vpn Id)" != "$owner" ] || fail 'a recreated container kept its Id'
expect "a recreated owner in Docker's inspect" "$(inspect torrent HostConfig NetworkMode)" "container:$owner"
expect "a recreated owner in Unraid's list" "$(listed torrent | cut -d' ' -f5)" 'container:???'
expect 'a start once the owner is recreated' "$(answer message POST /containers/torrent/start)" "joining network namespace of container: No such container: $owner"
# Unraid's rebuild while the new owner is stopped: the container is made on the new owner and cannot start yet
$dockerman/scripts/rebuild_container torrent >/dev/null
expect 'a rebuild on a stopped owner' "$(inspect torrent State Status) $(inspect torrent HostConfig NetworkMode)" "created container:$(inspect vpn Id)"

# A restart policy's loop as Docker 29.5.2 shows it: running and restarting, no Pid, counted; a stop ends it
start vpn; php "$here/fake/docker.php" crash vpn; img=$(inspect vpn Image)
expect 'a restarting container' "$(inspect vpn State Running) $(inspect vpn State Restarting) $(inspect vpn State Pid) $(inspect vpn RestartCount)" 'true true 0 1'
expect 'a forced removal of the image a restarting container runs' "$(answer message DELETE "/images/$img?force=1")" \
	"conflict: unable to delete ${img:7:12} (cannot be forced) - image is being used by running container $(inspect vpn Id | cut -c1-12)"
expect 'a stop of a restarting container' "$(engine POST '/containers/vpn/stop?t=1' >/dev/null; inspect vpn State Status)" exited

clean
echo "Docker test bed passed [Unraid $version]"
