#!/bin/bash
# Sourced by docker_lib.sh: Docker, its CLI and the registry of registry.test are fake/docker.php
# shellcheck disable=SC2154  # here is docker_lib.sh's
printf '#!/bin/sh\nexec php %s/fake/docker.php cli "$@"\n' "$here" > /usr/bin/docker && chmod +x /usr/bin/docker
# Under Docker's own name: Unraid looks for dockerd's pid, and its update check counts the processes named docker
ln -sf "$(command -v php)" /usr/local/sbin/dockerd
dockerd "$here/fake/docker.php" serve > /var/log/dockerd.log 2>&1 &
for _ in $(seq 100); do [ -s /var/run/dockerd.pid ] && break; sleep 0.1; done
[ -s /var/run/dockerd.pid ] || fail "the fake Docker did not start: $(cat /var/log/dockerd.log)"
remote() { php "$here/fake/docker.php" remote "$@" || fail "remote $*"; }
# repush <tag>: the registry holds the tag's image under a new digest
repush() { php "$here/fake/docker.php" repush "$1" || fail "repush $*"; }
