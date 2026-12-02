#!/usr/bin/env bash
# Build rootfs/, the files of the FreeBSD caddy images, in the build context
# (caddy/src, the working directory CI runs this from):
#
#   /urunit                   urunit 86913f1, built for FreeBSD
#   /usr/local/bin/caddy      caddy 2.11.9, cross-compiled for FreeBSD
#   /etc/Caddyfile            from this directory
#   /var/www/index.html       from this directory
#   /tmp
#   /dev                      the mount point of devfs
#
# The raw images take these files one by one. The block images put the
# whole tree in a UFS filesystem. Every input is pinned: the Go image by
# digest, the caddy module by version and its go.sum, so caddy builds
# bit-for-bit the same.
set -euo pipefail

case "${ARCH:-}" in
amd64)
	# The freebsd/amd64 image of urunit 86913f1, which the urunit CI
	# cross-compiles against the FreeBSD 14.3 base system.
	URUNIT=harbor.nbfc.io/nubificus/urunit:freebsd-amd64-86913f1@sha256:865c55300890e4c9c4e9ac4f70b14f9d2c7d854f9be60b6f44938ff0b964ef44
	;;
*)
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
	;;
esac
CADDY_VERSION=v2.11.9
# The linux/amd64 entry of golang:1.26.8. Go cross-compiles, so the same
# image builds caddy for every FreeBSD architecture.
GO_IMAGE=docker.io/library/golang:1.26.8@sha256:9673e30907b6f7e4f9c555dea88eb62bb4051e787fe5ae2f58d7e48464fc004c

rm -rf rootfs
mkdir -p rootfs/usr/local/bin rootfs/etc rootfs/var/www rootfs/tmp rootfs/dev
chmod 1777 rootfs/tmp
install -m 0644 Caddyfile rootfs/etc/Caddyfile
install -m 0644 index.html rootfs/var/www/index.html

# The urunit image is a FreeBSD one, so copy the binary out of it rather
# than run it.
docker buildx build --platform "freebsd/$ARCH" --output type=local,dest=rootfs - <<EOF
FROM $URUNIT AS urunit
FROM scratch
COPY --from=urunit /urunit /urunit
EOF

# go install puts a cross-compiled binary in $GOPATH/bin/<os>_<arch>. The
# module cache is read-only, so make it writable before removing it.
GOPATH=$(mktemp -d)
trap 'chmod -R u+w "$GOPATH"; rm -rf "$GOPATH"' EXIT
docker run --rm --platform linux/amd64 -u "$(id -u):$(id -g)" -v "$GOPATH:/go" \
	-e HOME=/tmp -e GOPATH=/go -e GOCACHE=/go/cache -e GOTOOLCHAIN=local \
	-e CGO_ENABLED=0 -e GOOS=freebsd -e "GOARCH=$ARCH" \
	"$GO_IMAGE" \
	go install -trimpath -ldflags='-s -w' "github.com/caddyserver/caddy/v2/cmd/caddy@$CADDY_VERSION"
install -m 0755 "$GOPATH/bin/freebsd_$ARCH/caddy" rootfs/usr/local/bin/caddy
