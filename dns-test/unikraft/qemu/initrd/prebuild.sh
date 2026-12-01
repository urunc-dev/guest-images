#!/usr/bin/env bash
# Build rootfs.cpio, the initrd of this image, in the build context
# (dns-test/src, the working directory CI runs this from), where the bunnyfile
# picks it up: dns-test, built from main.go as a static PIE, the kind of
# binary Unikraft's ELF loader runs. Go's internal linker only makes PIEs
# that need the dynamic loader, so link externally with -static-pie, and use
# Go's own resolver and user lookup (netgo, osusergo) so that nothing from
# glibc is loaded at run time. The compiler image is pinned by digest, and
# -trimpath and an empty build ID keep the binary the same on every build.
set -euo pipefail

case "$ARCH" in
amd64)
	# The linux/amd64 entry of golang:1.27-bookworm.
	GO_IMAGE=docker.io/library/golang:1.27-bookworm@sha256:8c4f7ee39e95f12739404475e5be21f2be462ddeb4470eb0f88f5edbd330a375
	;;
*)
	echo "Unsupported ARCH '$ARCH'" >&2
	exit 1
	;;
esac

scripts="$(git rev-parse --show-toplevel)/scripts"
rm -rf rootfs
mkdir rootfs
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/src" -w /src \
	-e CGO_ENABLED=1 -e GOCACHE=/tmp/go-cache "$GO_IMAGE" \
	go build -buildmode=pie -trimpath -tags netgo,osusergo \
	-ldflags='-s -w -buildid= -linkmode=external -extldflags=-static-pie' \
	-o rootfs/dns-test .
URUNIT=none bash "$scripts/cpio-rootfs.sh" rootfs
