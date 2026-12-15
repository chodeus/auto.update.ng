#!/bin/bash
# One test file on one Unraid version, against a throwaway real Docker started as Unraid starts its own (DIND names another image).
# A webgui tree, of a tag or of a pull request's branch: git -C <webgui checkout> archive <ref> emhttp sbin | tar -x -C <folder>
set -u
[ $# -eq 4 ] || { echo "usage: $0 <test file> <webgui-tree> <unraid-version> <row image>, both paths relative to this folder" >&2; exit 2; }
for p in "$1" "$2"; do [ "${p#/}" = "$p" ] || { echo "$0: $p: give it relative to $PWD, the only folder the test sees" >&2; exit 2; }; done
name=aung-harness-$$; socket=unix:///shared/docker.sock
trap 'docker rm -f -v "$name" > /dev/null 2>&1' EXIT
docker run -d --privileged --network none --name "$name" -v /shared "${DIND:-docker:29-dind}" \
	dockerd -H $socket -p /shared/dockerd.pid --storage-driver=overlay2 --log-level=fatal --insecure-registry registry.test --registry-mirror https://registry.test > /dev/null || exit 2
for _ in $(seq 60); do docker exec "$name" docker -H $socket version > /dev/null 2>&1 && break; sleep 0.5; done
# The CLI for the test, and the image the registry makes its images from, saved by the Docker that will pull them
if ! docker save busybox:latest | docker exec -i "$name" docker -H $socket load > /dev/null || ! docker exec "$name" sh -c \
	"cp /usr/local/bin/docker /shared/ && mkdir /shared/base && docker -H $socket save busybox:latest | tar -x -C /shared/base && docker -H $socket rmi busybox:latest > /dev/null"; then
	echo 'The Docker daemon did not start, or this Docker has no busybox:latest to give it (docker pull busybox)' >&2; exit 2
fi
docker run --rm --network "container:$name" --pid "container:$name" --volumes-from "$name" -v "$PWD:/repo" -w /repo "$4" bash "$1" "$2" "$3"
