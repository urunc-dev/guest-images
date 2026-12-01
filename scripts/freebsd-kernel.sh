#!/usr/bin/env bash
# Build a FreeBSD 14.4-RELEASE kernel for urunc guests in the current
# directory, as ./kernel, from the MICROVM configuration next to this
# script. With a directory and a size, also build ./rootfs.ufs: a UFS2
# filesystem with the files of that directory, owned by root, for use as a
# block rootfs. The prebuild.sh of a FreeBSD image calls this from the
# build context, with ARCH set.
#
# Usage: ARCH=amd64 freebsd-kernel.sh [<rootfs dir> <size>]
#   <rootfs dir>  the files of the rootfs, relative to the current directory
#   <size>        the size of the filesystem, as makefs -s takes it (e.g. 64m)
#
# FreeBSD publishes only the GENERIC kernel, which does not boot the way
# urunc starts it. Booted through PVH, it resets the guest before its
# console is up, on QEMU's microvm machine and on Firecracker alike. It
# also has p9fs only as a module, and without loader(8) nothing can load
# one. The kernel is therefore built from the release sources with
# FreeBSD's own cross-build tooling (tools/build/make.py). The same build
# produces FreeBSD's makefs, which is what makes the UFS image.
#
# Every input is pinned: the source tarball by SHA-256, the build image by
# digest and its packages by an Ubuntu archive snapshot. FreeBSD builds the
# kernel with REPRODUCIBLE_BUILD by default, which leaves the build time,
# user and host out of it. makefs runs with a fixed timestamp, which also
# seeds the generation numbers of the inodes. A change to this script or to
# MICROVM rebuilds every image.
set -euo pipefail

if [ $# -ne 0 ] && [ $# -ne 2 ]; then
	echo "Usage: ARCH=amd64 $0 [<rootfs dir> <size>]" >&2
	exit 1
fi

case "${ARCH:-}" in
amd64)
	TARGET=amd64
	TARGET_ARCH=amd64
	;;
*)
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
	;;
esac

# The sources of FreeBSD 14.4-RELEASE (releng/14.4 at a456f852d145), with
# the SHA-256 from the release's MANIFEST.
SRC_URL=https://download.freebsd.org/releases/amd64/amd64/14.4-RELEASE/src.txz
SRC_SHA256=1b337069331dbf0791dc43129900377da256ba1ec0ef94e0d3f6e6232de84fe2
# The linux/amd64 entry of ubuntu:24.04. The kernel is cross-compiled, so
# the same image builds it for every FreeBSD architecture. The bootstrap
# tools of 14.4 do not build against the glibc of Ubuntu 26.04, whose
# strchr() returns a const pointer.
TOOLS=docker.io/library/ubuntu:24.04@sha256:9a04f13b3f80ef056361e30868593b1cfd2279fe19e4081cb93a90bf56819d6a
# The Ubuntu archive snapshot the packages come from (clang 18).
SNAPSHOT=20261201T000000Z

CONF_DIR=$(dirname "$(readlink -f "$0")")/freebsd
ROOTFS=
UFS_SIZE=
if [ $# -eq 2 ]; then
	ROOTFS=$(readlink -f "$1")
	UFS_SIZE=$2
fi

# The sources and the objects take several GB under TMPDIR. On a host short
# of space, point TMPDIR elsewhere.
WORK=$(mktemp -d)
# The build runs as root in the container, so remove its files from there.
trap 'docker run --rm -v "$WORK:/work" "$TOOLS" rm -rf /work/usr /work/obj; rm -rf "$WORK"' EXIT

curl -fsSL -o "$WORK/src.txz" "$SRC_URL"
echo "$SRC_SHA256  $WORK/src.txz" | sha256sum -c -

# The size goes in as UFS_SIZE: the FreeBSD makefiles take ${SIZE} as the
# size(1) command.
docker run --rm --platform linux/amd64 \
	-v "$WORK:/work" -v "$CONF_DIR:/conf:ro" ${ROOTFS:+-v "$ROOTFS:/rootfs:ro"} \
	-e TARGET=$TARGET -e TARGET_ARCH=$TARGET_ARCH -e SNAPSHOT=$SNAPSHOT \
	-e UFS_SIZE="$UFS_SIZE" -e OWNER="$(id -u):$(id -g)" \
	"$TOOLS" bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive
# The image has no CA certificates, which the snapshot service needs.
apt-get update -qq
apt-get install -qq -y --no-install-recommends ca-certificates >/dev/null
apt-get update -qq --snapshot "$SNAPSHOT"
# bc is for the self-tests of the bmake that make.py bootstraps. flex is
# the host lex that the bootstrap of lex(1) needs. bzip2, patch, time and
# hostname are host tools the build links into its tree
# (_host_tools_to_symlink in tools/build/Makefile).
apt-get install -qq -y --no-install-recommends --snapshot "$SNAPSHOT" \
	clang-18 lld-18 llvm-18 python3 make libc6-dev libarchive-dev \
	libbz2-dev zlib1g-dev xz-utils bc flex m4 bzip2 patch time hostname >/dev/null
for t in basename bzip2 bunzip2 chmod chown cmp comm cp date dd dirname \
	echo env false find fmt gzip gunzip head hostname id ln ls mkdir mv \
	nice patch rm sleep stat tee time touch tr true uname uniq unxz wc \
	which xz; do
	command -v "$t" >/dev/null || { echo "missing host tool $t" >&2; exit 1; }
done

tar -xJf /work/src.txz -C /work
cd /work/usr/src
# make_keys and make_hash include ncurses_dll.h, but their rules do not
# depend on it, so a parallel build can compile them before it exists.
sed -i -E "s#^(make_(keys|hash): .*ncurses_def\.h )\\\$\{HEADERS\}#\1\\\${HEADERS} \\\${SRCHDRS}#" \
	lib/ncurses/tinfo/Makefile
[ "$(grep -c "^make_\(keys\|hash\):.*SRCHDRS" lib/ncurses/tinfo/Makefile)" -eq 2 ]
LLVM=/usr/lib/llvm-18/bin
export CC=$LLVM/clang CXX=$LLVM/clang++ CPP=$LLVM/clang-cpp
# contrib/elftoolchain/common/native-elf-format runs cc by name.
ln -s "$CC" /usr/local/bin/cc
export MAKEOBJDIRPREFIX=/work/obj
mkdir -p "$MAKEOBJDIRPREFIX"
MAKE="./tools/build/make.py --cross-bindir=$LLVM -j$(nproc) TARGET=$TARGET TARGET_ARCH=$TARGET_ARCH"
$MAKE -s -DWITH_DISK_IMAGE_TOOLS_BOOTSTRAP kernel-toolchain
$MAKE -s KERNCONFDIR=/conf KERNCONF=MICROVM buildkernel

OBJ=$MAKEOBJDIRPREFIX/work/usr/src/$TARGET.$TARGET_ARCH
install -o "${OWNER%:*}" -g "${OWNER#*:}" -m 0644 "$OBJ/sys/MICROVM/kernel" /work/kernel

if [ -n "$UFS_SIZE" ]; then
	cp -a /rootfs /work/rootfs
	chown -R 0:0 /work/rootfs
	MAKEFS=$(find "$OBJ/tmp/legacy" -name makefs -type f | head -n 1)
	"$MAKEFS" -t ffs -T 0 -s "$UFS_SIZE" \
		-o version=2,label=rootfs /work/rootfs.ufs /work/rootfs
	chown "$OWNER" /work/rootfs.ufs
	rm -rf /work/rootfs
fi
'

mv "$WORK/kernel" kernel
if [ -n "$UFS_SIZE" ]; then
	mv "$WORK/rootfs.ufs" rootfs.ufs
fi
