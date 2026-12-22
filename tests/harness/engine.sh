#!/bin/bash
# Sourced by docker_lib.sh in place of fake/engine.sh: the real Docker that run.sh started, and registry.php as the
# registry of registry.test, which that Docker pulls from
# shellcheck disable=SC2015,SC2154  # the last link of each chain is fail, which exits; fake and fail are docker_lib.sh's
harness=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ -S /shared/docker.sock ] && ln -sf /shared/docker /usr/bin/docker && ln -sf /shared/docker.sock /shared/dockerd.pid /var/run/ \
	&& ln -sfn /shared/base "$fake/base" || fail 'no Docker from tests/harness/run.sh'
# Under a name with docker in it: Unraid's update check goes on only when such a process runs beside it
ln -sf "$(command -v php)" /usr/local/sbin/docker-registry
docker-registry "$harness/registry.php" serve "$fake" > /var/log/registry.log 2>&1 &
registry=$!
for _ in $(seq 50); do curl -s -o /dev/null https://registry.test/v2/ && break; sleep 0.1; done
curl -s -o /dev/null https://registry.test/v2/ || fail "the registry did not start: $(cat /var/log/registry.log)"
# remote <tag> <label>: the registry holds a new image for the tag, and Docker's own tag stays where it is
remote() { local name=${1#registry.test/}; php "$harness/registry.php" hold "$fake" "${name%:*}" "${name##*:}" "$2" || fail "remote $*"; }
# repush <tag>: the registry holds the tag's image under a new digest
repush() { local name=${1#registry.test/}; php "$harness/registry.php" repush "$fake" "${name%:*}" "${name##*:}" || fail "repush $*"; }
# refuse <tag> [<GET|HEAD|ANY> <status> <CODE> <message>]: the registry refuses that request for the manifests of the tag's repository (every tag), or answers it again
refuse() { local name=${1#registry.test/}; echo "${*:2}" > "$fake/${name%:*}/refused" || fail "refuse $*"; }
# down: the registry stops answering. A process of its name stays, for Unraid's update check
down() { kill "$registry"; wait "$registry" 2>/dev/null; docker-registry -r 'sleep(3600);' & }
