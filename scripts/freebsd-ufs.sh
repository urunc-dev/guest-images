#!/usr/bin/env bash
# Make <image>, a UFS2 filesystem of <size> with the files of <dir>, owned by
# root, for the block rootfs of a FreeBSD image.
#
# Usage: freebsd-ufs.sh <bunnyfile> <dir> <size> <image>
#   <bunnyfile>  the bunnyfile of the image, whose kernel is a freebsd-kernel
#                image pinned by digest
#   <dir>        the files of the rootfs
#   <size>       the size of the filesystem, as makefs -s takes it (e.g. 64m)
#   <image>      the filesystem to write
#
# It uses the makefs that ships in the same freebsd-kernel image as the
# kernel (/.boot/tools/makefs), so the bunnyfile is the only place that pins
# it. That makefs is a Linux build and needs the glibc of the Ubuntu image
# that freebsd_kernel/build.sh builds it in, so it runs there. A fixed
# timestamp, which also seeds the inode generation numbers, makes the same
# files give the same filesystem.
#
# To try a kernel that is not published yet, point FREEBSD_KERNEL_DIR at the
# output directory of freebsd_kernel/build.sh.
set -euo pipefail

if [ $# -ne 4 ]; then
	echo "Usage: $0 <bunnyfile> <dir> <size> <image>" >&2
	exit 1
fi
bunnyfile=$1
dir=$(realpath "$2")
size=$3
image=$(realpath -m "$4")

# The image freebsd_kernel/build.sh builds makefs in.
UBUNTU_IMAGE=docker.io/library/ubuntu:24.04@sha256:9a04f13b3f80ef056361e30868593b1cfd2279fe19e4081cb93a90bf56819d6a

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ -n "${FREEBSD_KERNEL_DIR:-}" ]; then
	cp "$FREEBSD_KERNEL_DIR/tools/makefs" "$work/makefs"
else
	kernel=$(awk '/^kernel:/ { k = 1 } k && $1 == "from:" { print $2; exit }' "$bunnyfile")
	case "$kernel" in
	*/freebsd-kernel@sha256:*) ;;
	*)
		echo "The kernel of $bunnyfile is not a freebsd-kernel image pinned by digest: '$kernel'" >&2
		exit 1
		;;
	esac
	id=$(docker create --platform linux/amd64 "$kernel" /makefs)
	docker cp "$id:/.boot/tools/makefs" "$work/makefs"
	docker rm "$id" >/dev/null
fi

# makefs runs as root, so the files are owned by root in the filesystem, and
# hands the image back to the caller.
docker run --rm --platform linux/amd64 -v "$dir:/rootfs:ro" -v "$work:/work" \
	-e SIZE="$size" -e OWNER="$(id -u):$(id -g)" "$UBUNTU_IMAGE" sh -euc '
cp -a /rootfs /work/rootfs
chown -R 0:0 /work/rootfs
/work/makefs -t ffs -T 0 -s "$SIZE" -o version=2,label=rootfs /work/rootfs.ufs /work/rootfs
chown "$OWNER" /work/rootfs.ufs
rm -rf /work/rootfs
'
mv "$work/rootfs.ufs" "$image"
