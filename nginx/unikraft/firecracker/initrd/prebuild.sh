#!/usr/bin/env bash
# Build rootfs.cpio, the initrd of this image, in the build context (this
# image directory, the working directory CI runs this from), where the
# bunnyfile picks it up: nginx 1.31.8 from the Debian based nginx image, with
# the libraries it links, which Unikraft's ELF loader runs unmodified, plus
# nginx.conf and index.html. The loader runs nginx itself, so the initrd has
# no urunit.
set -euo pipefail

case "$ARCH" in
amd64)
	# The linux/amd64 entry of nginx:1.31.8.
	IMAGE=docker.io/library/nginx:1.31.8@sha256:5cb45c65713151f856f6b64f6a9b6a96b74d6a10709a7aa18919a444fd00bffa
	;;
*)
	echo "Unsupported ARCH '$ARCH'" >&2
	exit 1
	;;
esac

scripts="$(git rev-parse --show-toplevel)/scripts"
rm -rf rootfs
# nginx looks up the users in its configuration, so it needs passwd and group.
bash "$scripts/elf-rootfs.sh" "$IMAGE" rootfs /usr/sbin/nginx /etc/passwd /etc/group
mkdir -p rootfs/nginx/conf rootfs/nginx/html rootfs/tmp
cp nginx.conf rootfs/nginx/conf/nginx.conf
cp index.html rootfs/nginx/html/index.html
URUNIT=none bash "$scripts/cpio-rootfs.sh" rootfs
