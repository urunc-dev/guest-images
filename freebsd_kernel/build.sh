#!/usr/bin/env bash
# Build a FreeBSD kernel laid out as freebsd_kernel/<name>/ into <output
# directory>: the kernel as kernel, its configuration as config, the
# FreeBSD license under LICENSES/, and FreeBSD's makefs as tools/makefs.
#
# Usage: build.sh <name> <output directory>
#
# <name>/source holds the URL and the SHA-256 of the FreeBSD source tarball.
# <name>/config is the kernel configuration, built as the kernel its ident
# line names. Patches in <name>/patches/ are applied to the sources, in name
# order, before the build.
#
# The kernel is cross-built on Linux with FreeBSD's own tooling
# (tools/build/make.py), in an Ubuntu image pinned by digest, with packages
# from a fixed archive snapshot. FreeBSD builds the kernel with
# REPRODUCIBLE_BUILD by default, which leaves the build time, user and host
# out of it, and the sources are always at /build/usr/src, so the same
# inputs give the same kernel.
#
# tools/makefs is the Linux build of makefs(8) that the same build
# bootstraps. Images with a UFS rootfs make it with this makefs, which is
# the tool FreeBSD's own release images use. It needs the glibc of the
# Ubuntu image above, so run it there.
#
# A build takes about 10 minutes and several GB under TMPDIR.
set -euo pipefail

if [ $# -ne 2 ]; then
	echo "Usage: $0 <name> <output directory>" >&2
	exit 1
fi
name=$1
output=$(realpath -m "$2")
dir=$(cd "$(dirname "$0")" && pwd)/$name

for f in source config; do
	if [ ! -f "$dir/$f" ]; then
		echo "Missing $dir/$f" >&2
		exit 1
	fi
done
read -r url sha256 < <(grep -vE '^\s*(#|$)' "$dir/source")
ident=$(awk '$1 == "ident" { print $2 }' "$dir/config")
if [ -z "$ident" ]; then
	echo "$dir/config has no ident line" >&2
	exit 1
fi

# Ubuntu 24.04, linux/amd64, with clang 18 from a fixed snapshot of the
# archive. The bootstrap tools of FreeBSD 14.4 do not build against the
# glibc of Ubuntu 26.04, whose strchr() returns a const pointer.
UBUNTU_IMAGE=docker.io/library/ubuntu:24.04@sha256:9a04f13b3f80ef056361e30868593b1cfd2279fe19e4081cb93a90bf56819d6a
SNAPSHOT=20261201T000000Z

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/conf" "$work/patches"
curl -fsSL -o "$work/src.txz" "$url"
echo "$sha256  $work/src.txz" | sha256sum -c -
cp "$dir/config" "$work/conf/$ident"
if [ -d "$dir/patches" ]; then
	cp "$dir"/patches/*.patch "$work/patches/" 2>/dev/null || true
fi

# The container runs as root to install packages and hands the build back to
# the caller.
docker run --rm --platform linux/amd64 -v "$work:/build" \
	-e SNAPSHOT=$SNAPSHOT -e KERNCONF="$ident" -e OWNER="$(id -u):$(id -g)" \
	"$UBUNTU_IMAGE" bash -euo pipefail -c '
trap "chown -R \$OWNER /build" EXIT
export DEBIAN_FRONTEND=noninteractive
# The image has no CA certificates, which the snapshot service needs.
apt-get -qq update
apt-get -qq install -y --no-install-recommends ca-certificates >/dev/null
apt-get -qq update --snapshot "$SNAPSHOT"
# bc is for the self-tests of the bmake that make.py bootstraps, and flex
# is the host lex that the bootstrap of lex(1) needs. bzip2, patch, time
# and hostname are host tools that the build links into its tree
# (_host_tools_to_symlink in tools/build/Makefile).
apt-get -qq install -y --no-install-recommends --snapshot "$SNAPSHOT" \
	clang-18 lld-18 llvm-18 python3 make libc6-dev libarchive-dev \
	libbz2-dev zlib1g-dev xz-utils bc flex m4 bzip2 patch time hostname >/dev/null

tar -xJf /build/src.txz -C /build
cd /build/usr/src
for p in /build/patches/*.patch; do
	[ -e "$p" ] || continue
	patch -s -p1 --no-backup-if-mismatch < "$p"
done

LLVM=/usr/lib/llvm-18/bin
export CC=$LLVM/clang CXX=$LLVM/clang++ CPP=$LLVM/clang-cpp
# contrib/elftoolchain/common/native-elf-format runs cc by name.
ln -s "$CC" /usr/local/bin/cc
export MAKEOBJDIRPREFIX=/build/obj
mkdir -p "$MAKEOBJDIRPREFIX"
MAKE="./tools/build/make.py --cross-bindir=$LLVM -j$(nproc) TARGET=amd64 TARGET_ARCH=amd64"
$MAKE -s -DWITH_DISK_IMAGE_TOOLS_BOOTSTRAP kernel-toolchain
$MAKE -s KERNCONFDIR=/build/conf KERNCONF="$KERNCONF" buildkernel
OBJ=$MAKEOBJDIRPREFIX/build/usr/src/amd64.amd64
cp "$OBJ/sys/$KERNCONF/kernel" /build/kernel
MAKEFS=$(find "$OBJ/tmp/legacy" -type f -name makefs -perm -u+x | head -n 1)
ldd "$MAKEFS"
cp "$MAKEFS" /build/makefs
'

mkdir -p "$output/LICENSES" "$output/tools"
cp "$work/kernel" "$output/kernel"
cp "$work/makefs" "$output/tools/makefs"
cp "$dir/config" "$output/config"
cp "$work/usr/src/COPYRIGHT" "$output/LICENSES/COPYRIGHT"
