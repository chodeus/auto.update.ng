#!/bin/bash
# One test file on one Unraid version with a real Docker: a throwaway Docker daemon with no network, started the way
# Unraid starts its own, and the test in a second container that shares its network, its processes and its socket.
# Docker Hub is out of reach, and registry.test stands in as its mirror.
# Usage: run.sh <test file> <webgui-tree> <unraid-version> <row image>   (DIND names another Docker image)
# A webgui tree, of a tag or of a pull request's branch: git -C <webgui checkout> archive <ref> emhttp sbin | tar -x -C <folder>
set -u
[ $# -eq 4 ] || { echo "usage: $0 <test file> <webgui-tree> <unraid-version> <row image>" >&2; exit 2; }
name=aung-harness-$$; socket=unix:///shared/docker.sock
docker run -d --privileged --network none --name "$name" -v /shared "${DIND:-docker:29-dind}" \
	dockerd -H $socket -p /shared/dockerd.pid --storage-driver=overlay2 --log-level=fatal --insecure-registry registry.test --registry-mirror https://registry.test > /dev/null || exit 2
trap 'docker rm -f -v "$name" > /dev/null' EXIT
for _ in $(seq 60); do docker exec "$name" docker -H $socket version > /dev/null 2>&1 && break; sleep 0.5; done
# The CLI for the test, and the image the registry makes its images from, saved by the Docker that will pull them
if ! docker save busybox:latest | docker exec -i "$name" docker -H $socket load > /dev/null || ! docker exec "$name" sh -c \
	"cp /usr/local/bin/docker /shared/ && mkdir /shared/base && docker -H $socket save busybox:latest | tar -x -C /shared/base && docker -H $socket rmi busybox:latest > /dev/null"; then
	echo 'The Docker daemon did not start, or this Docker has no busybox:latest to give it (docker pull busybox)' >&2; exit 2
fi
docker run --rm --network "container:$name" --pid "container:$name" --volumes-from "$name" -v "$PWD:/repo" -w /repo "$4" bash "$1" "$2" "$3"
