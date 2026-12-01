#!/usr/bin/env bash
# Copy files out of an image, with the shared libraries and the dynamic
# loader that its programs need, into a directory. Unikraft's ELF loader runs
# unmodified, dynamically linked Linux programs, so the prebuild.sh of an
# image that runs such a program on Unikraft calls this from the build
# context, with ARCH set, and then packs the directory, e.g. with
# cpio-rootfs.sh.
#
# Usage: ARCH=<amd64|arm64> elf-rootfs.sh <image> <directory> <path>...
#   <image>      the image, pinned by the digest of its ARCH entry; it must
#                have ldd, as Debian based images do
#   <directory>  where to copy the files, relative to the current directory;
#                it is created and must not exist
#   <path>       absolute paths of the files or directories to copy; the
#                libraries of every executable among them are copied too
#
# Paths keep their place in the tree. The image is pinned by digest, so the
# files are the same on every build; cpio-rootfs.sh then fixes their owners,
# modes and timestamps. A change to this script rebuilds every image.
set -euo pipefail

if [ $# -lt 3 ]; then
	echo "Usage: ARCH=<amd64|arm64> $0 <image> <directory> <path>..." >&2
	exit 1
fi
IMAGE=$1
DIR=$2
shift 2
if [[ "$IMAGE" != *@sha256:* ]]; then
	echo "Pin the image by digest: $IMAGE" >&2
	exit 1
fi
case "${ARCH:-}" in
amd64 | arm64) ;;
*)
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
	;;
esac
if [ -e "$DIR" ]; then
	echo "$DIR already exists" >&2
	exit 1
fi

# For every executable file under the given paths, ldd lists the libraries
# as "name => /path (addr)" and the loader as "/path (addr)". Statically
# linked programs and scripts have none, so ldd fails and is ignored.
docker buildx build --platform "linux/$ARCH" --output "type=local,dest=$DIR" - <<EOF
FROM $IMAGE AS files
RUN mkdir /out \\
 && for p in $*; do cp -a --parents "\$p" /out; done \\
 && find $* -type f -perm -u+x \\
  | while read -r f; do ldd "\$f" 2>/dev/null || true; done \\
  | awk '\$2 == "=>" && \$3 ~ /^\// { print \$3 } \$1 ~ /^\// { print \$1 }' \\
  | sort -u \\
  | while read -r lib; do cp -L --parents "\$lib" /out; done

FROM scratch
COPY --from=files /out /
EOF
