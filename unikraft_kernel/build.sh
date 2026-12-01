#!/usr/bin/env bash
# Build a Unikraft kernel laid out as unikraft_kernel/<name>/, for one
# platform, into <output directory>: the kernel as kernel, the expanded
# .config as config, and the license files of every source under LICENSES/.
#
# Usage: build.sh <name> <qemu|fc> <output directory>
#
# <name>/sources lists the repositories and commits to build from.
# <name>/config holds the options for every platform and
# <name>/config-<platform> those for one. Together they are the defconfig
# that Unikraft expands with `make defconfig`. Patches in
# <name>/patches/<source directory>/ are applied to that source, in name
# order, before the build. The build runs in a gcc image pinned by digest,
# with a fixed source path, build time, user and host, so the same inputs
# give the same kernel.
set -euo pipefail

if [ $# -ne 3 ]; then
	echo "Usage: $0 <name> <qemu|fc> <output directory>" >&2
	exit 1
fi
name=$1
plat=$2
output=$(realpath -m "$3")
dir=$(cd "$(dirname "$0")" && pwd)/$name

case "$plat" in
qemu|fc) ;;
*)
	echo "Unsupported platform '$plat'" >&2
	exit 1
	;;
esac
for f in sources config "config-$plat"; do
	if [ ! -f "$dir/$f" ]; then
		echo "Missing $dir/$f" >&2
		exit 1
	fi
done

# gcc 13.4.0 on Debian bookworm, linux/amd64. Unikraft 0.21 does not build
# with gcc 15 yet. Its kconfig also needs flex and bison, which come from a
# fixed snapshot of bookworm.
GCC_IMAGE=gcc:13.4.0@sha256:3617a214e52a25bde5375dc9503b5e67f01b6c7322a30137e2790aa8e6db5d1f
SNAPSHOT=https://snapshot.debian.org/archive/debian/20261101T000000Z

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/src"
grep -vE '^\s*(#|$)' "$dir/sources" | while read -r path repo commit; do
	git init -q "$work/src/$path"
	git -C "$work/src/$path" fetch -q --depth 1 "$repo" "$commit"
	git -C "$work/src/$path" checkout -q FETCH_HEAD
	for patch in "$dir/patches/$path"/*.patch; do
		[ -e "$patch" ] || continue
		git -C "$work/src/$path" apply "$patch"
	done
done
cat "$dir/config" "$dir/config-$plat" > "$work/defconfig"

libs=$(grep -vE '^\s*(#|$)' "$dir/sources" | awk '$1 ~ /^libs\// {printf "%s/src/%s:", "/build", $1}')
# The container runs as root to install packages and hands the build back to
# the caller.
docker run --rm -v "$work:/build" -w /build/src/app \
	-e SOURCE_DATE_EPOCH=0 -e OWNER="$(id -u):$(id -g)" "$GCC_IMAGE" sh -c "
		set -e
		trap 'chown -R \$OWNER /build' EXIT
		rm -f /etc/apt/sources.list.d/*
		echo 'deb [check-valid-until=no] $SNAPSHOT bookworm main' \
			> /etc/apt/sources.list
		apt-get -qq update
		apt-get -qq install -y --no-install-recommends flex bison >/dev/null
		# Unikraft records the build time, user and host in the kernel.
		# Fix them, so that rebuilds give the same kernel.
		set -- A=/build/src/app L=${libs%:} O=/build/out \
			HOSTUTC=1970-01-01T00:00:00+00:00 HOSTNAME=builder HOSTUSER=builder
		make -C /build/src/unikraft \"\$@\" UK_DEFCONFIG=/build/defconfig defconfig
		make -C /build/src/unikraft \"\$@\" -j\$(nproc)
	"

kernel=$(find "$work/out" -maxdepth 1 -type f -name "*_${plat}-x86_64" | head -n 1)
if [ -z "$kernel" ]; then
	echo "The build wrote no kernel" >&2
	exit 1
fi
mkdir -p "$output"
cp "$kernel" "$output/kernel"
cp "$work/out/config" "$output/config"
# Repositories without a license file (app-elfloader, lib-lwip) state theirs
# in an SPDX header in every source file. Sources that the build downloads,
# such as lwIP, are unpacked under */origin/.
licenses() {
	find "$1" -maxdepth 1 -type f \( -name 'COPYING*' -o -name 'LICENSE*' \) \
		-exec sh -c 'mkdir -p "$1" && cp "$2" "$1/"' _ "$output/LICENSES/$2" {} \;
}
grep -vE '^\s*(#|$)' "$dir/sources" | while read -r path _; do
	licenses "$work/src/$path" "$path"
done
for origin in "$work"/out/*/origin/*/; do
	if [ -d "$origin" ]; then
		licenses "$origin" "$(basename "$origin")"
	fi
done
