#!/usr/bin/env bash
# Run a build script in the rumprun toolchain, for the images whose
# prebuild.sh builds a rumprun unikernel. The script runs with bash from the
# current directory, which is mounted at /src in the toolchain container.
# RUMPRUN_TOOLCHAIN_TUPLE and CC name the rumprun cross-compiler and PATH
# includes it. The script can also call:
#
#   bake [--no-net] <hvt|spt> <program> <output>
#
# which bakes a program built with CC into a Solo5 unikernel for the monitor.
#
# Usage: ARCH=<amd64|arm64> rumprun.sh <script>
#
# The toolchain is pinned by digest and rumprun-bake is deterministic. Each
# prebuild.sh pins its own sources and keeps build IDs and dates out of the
# binary. A change to this script rebuilds every image.
set -euo pipefail

if [ $# -ne 1 ]; then
	echo "Usage: ARCH=<amd64|arm64> $0 <script>" >&2
	exit 1
fi

# The toolchain is harbor.nbfc.io/nubificus/bunny/rumprun/tools, the image
# the earlier bunny built rumprun apps with. It is Ubuntu 20.04 with gcc-7
# and genisoimage, and cloudkernels/rumprun 3ac6631 (branch
# solo5_aarch64_update, Solo5 v0.9.0) built with `CC=gcc-7 CXX=g++-7 make`
# in /rumprun. The image keeps the rumprun git metadata, so
# `git -C /rumprun log -1` shows the commit. To rebuild it, run the same
# steps on ubuntu:20.04 and check out 3ac6631 before `make`. Its unikernels
# use the Solo5 hvt/spt ABI 2, which Solo5 tenders up to v0.12 run. Solo5
# v0.13 moves hvt to ABI 3.
case "${ARCH:-}" in
amd64)
	# The linux/amd64 entry of bunny/rumprun/tools:latest.
	TOOLS=harbor.nbfc.io/nubificus/bunny/rumprun/tools@sha256:656501c11654bec8704ce28d1a3e5515148f726eb30560a5a5ac678cec741c52
	TUPLE=x86_64-rumprun-netbsd
	;;
arm64)
	# The linux/arm64 entry of bunny/rumprun/tools:latest.
	TOOLS=harbor.nbfc.io/nubificus/bunny/rumprun/tools@sha256:ad663445d4a918a231568ef0411b5a26d8f82c77f630b1cdaac798446cab08e2
	TUPLE=aarch64-rumprun-netbsd
	;;
*)
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
	;;
esac

# bake --no-net edits the rumprun.o of the toolchain, which only root can
# write. The container runs as root and hands the outputs back to the caller.
PRELUDE=$(cat <<'EOF'
set -euo pipefail
trap 'chown -R "$OWNER" /src' EXIT

# Solo5 tenders refuse to start a unikernel unless every device in its
# manifest is attached. rumprun bakes the manifest of
# platform/solo5/manifest.json into rumprun.o: a block device "rootfs" and a
# network device "tap". urunc attaches "tap" only when the container has a
# network, so a unikernel for containers without one must not declare it.
# Drop "tap", the last entry, from the manifest note in rumprun.o.
drop_net() {
	local obj note desc n size
	obj=$(echo /rumprun/rumprun-solo5/rumprun-*/lib/rumprun-solo5/rumprun.o)
	note=$(mktemp)
	"$RUMPRUN_TOOLCHAIN_TUPLE-objcopy" -O binary \
		--only-section=.note.solo5.manifest "$obj" "$note"
	# The note is a 20-byte header, with the size of the payload at offset
	# 4, then the payload, with the number of entries at offset 8 of it.
	desc=$(od -A n -t u4 -j 4 -N 4 "$note" | tr -d ' ')
	n=$(od -A n -t u4 -j 28 -N 4 "$note" | tr -d ' ')
	size=$(( (desc - 12) / n ))
	if [ "$(dd if="$note" bs=1 skip=$((20 + desc - size)) count=3 2>/dev/null)" != tap ]; then
		echo "tap is not the last entry of the Solo5 manifest" >&2
		exit 1
	fi
	le32 $((desc - size)) | dd of="$note" bs=1 seek=4 conv=notrunc 2>/dev/null
	le32 $((n - 1)) | dd of="$note" bs=1 seek=28 conv=notrunc 2>/dev/null
	truncate -s $((20 + desc - size)) "$note"
	"$RUMPRUN_TOOLCHAIN_TUPLE-objcopy" \
		--update-section .note.solo5.manifest="$note" "$obj"
}

le32() {
	printf "\\x$(printf %02x $(($1 & 255)))\\x$(printf %02x $(($1 >> 8 & 255)))\\x00\\x00"
}

bake() {
	if [ "$1" = --no-net ]; then
		drop_net
		shift
	fi
	rumprun-bake "solo5_$1" "$3" "$2"
}
EOF
)

docker run --rm -v "$PWD:/src" -w /src \
	-e OWNER="$(id -u):$(id -g)" \
	-e RUMPRUN_TOOLCHAIN_TUPLE="$TUPLE" \
	-e CC="$TUPLE-gcc" \
	-e PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/rumprun/rumprun-solo5/bin \
	"$TOOLS" bash -c "$PRELUDE
$1"
