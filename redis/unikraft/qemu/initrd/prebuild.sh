#!/usr/bin/env bash
# Build rootfs.cpio, the initrd of this image, in the build context (this
# image directory, the working directory CI runs this from), where the
# bunnyfile picks it up: redis 8.8.4 from the Debian based redis image, with
# the libraries it links, which Unikraft's ELF loader runs unmodified, plus
# redis.conf. The loader runs redis itself, so the initrd has no urunit.
set -euo pipefail

case "$ARCH" in
amd64)
	# The linux/amd64 entry of redis:8.8.4.
	IMAGE=docker.io/library/redis:8.8.4@sha256:5eae7f4f36fac395870e5f58e964159756eea403b83c10d128ef6b216b63e227
	;;
*)
	echo "Unsupported ARCH '$ARCH'" >&2
	exit 1
	;;
esac

scripts="$(git rev-parse --show-toplevel)/scripts"
rm -rf rootfs
bash "$scripts/elf-rootfs.sh" "$IMAGE" rootfs /usr/local/bin/redis-server
mkdir rootfs/tmp
cp redis.conf rootfs/redis.conf
URUNIT=none bash "$scripts/cpio-rootfs.sh" rootfs
