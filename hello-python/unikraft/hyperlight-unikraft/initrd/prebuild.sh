#!/usr/bin/env bash
# Build the two files of this image in the build context (this image
# directory, the working directory CI runs this from), where the bunnyfile
# picks them up:
#
#   elfloader_hyperlight-x86_64  the Unikraft elfloader kernel for Hyperlight
#                                that hluk v0.18.0 embeds
#   rootfs.cpio                  the initrd: Python 3.12, its standard
#                                library, hluk's Python driver and hello.py
#
# hluk only boots a kernel built against its own plat/hyperlight, and only
# runs a rootfs whose driver speaks its host interface, so both come from
# hyperlight-unikraft v0.18.0, the hluk release urunc's CI installs. Its tree
# pins the kernel sources (as submodules), the kernel config and the driver.
# Everything builds from source in containers pinned by digest, with apt
# pinned to a snapshot. Each build runs inside its container and only the
# result is copied out.
set -euo pipefail

if [ "${ARCH:-}" != amd64 ]; then
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
fi

# hyperlight-unikraft v0.18.0.
HLUK_COMMIT=a2ad7ab464bbd46b49798452281b848e47f3cea5
# Its kernel submodules: unikraft's plat-hyperlight-v2 branch, the
# app-elfloader fork it uses until unikraft/app-elfloader#105 merges, and
# lib-libelf.
UNIKRAFT_COMMIT=c105142709ed4ae3b5c3eee80f628ebd710952cf
ELFLOADER_COMMIT=fee57d0fa7e636b36e59096dad932f6201b41486
LIBELF_COMMIT=c03d4ceb22a2b9e9799238f9c277a14284d313ad

# The linux/amd64 entry of the ubuntu:24.04 that kernel/Dockerfile.build
# pins, with apt at the day v0.18.0 was released, as its CI built it then.
KERNEL_IMAGE=docker.io/library/ubuntu:24.04@sha256:f610ab94648195aa356059f5b41d6085c9d4d903c072430cdd1af7bdb646106b
UBUNTU_SNAPSHOT=20261016T000000Z

# The linux/amd64 entry of the python:3.12-slim-bookworm (3.12.15) that
# drivers/python/Dockerfile pins, with apt pinned the same way.
PYTHON_IMAGE=docker.io/library/python:3.12-slim-bookworm@sha256:2ed6491b93cd49272ee6de2b5a38440c3448360322c089fc23e370722d74179d
DEBIAN_SNAPSHOT=20261016T000000Z

# Fetch one commit of a git repository into a directory, in a container.
FETCH='fetch() { git init -q "$3"; git -C "$3" fetch -q --depth 1 "$1" "$2"; git -C "$3" checkout -q FETCH_HEAD; }'

# The kernel, built as `just build-kernel x86_64` does: the same layout under
# /kernel, the same config and make invocation, so the binary comes out byte
# for byte the kernel/elfloader_hyperlight-x86_64 committed in v0.18.0, which
# is what hluk embeds. The build checks that it does. The image has no CA
# certificates for the snapshot's https, so they come from the archive first;
# they take no part in the build.
docker run --rm -v "$PWD:/out" -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	"$KERNEL_IMAGE" bash -euo pipefail -c "$FETCH"'
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -qq
	apt-get install -qq -y --no-install-recommends ca-certificates >/dev/null
	sed -i "s#^URIs: .*#URIs: https://snapshot.ubuntu.com/ubuntu/'"$UBUNTU_SNAPSHOT"'/#" \
		/etc/apt/sources.list.d/ubuntu.sources
	apt-get update -qq
	apt-get install -qq -y --no-install-recommends \
		build-essential bison flex libncurses-dev python3 make git >/dev/null
	fetch https://github.com/hyperlight-dev/hyperlight-unikraft.git '"$HLUK_COMMIT"' /hluk
	fetch https://github.com/unikraft/unikraft.git '"$UNIKRAFT_COMMIT"' /kernel/unikraft
	fetch https://github.com/danbugs/app-elfloader.git '"$ELFLOADER_COMMIT"' /kernel/app-elfloader
	fetch https://github.com/unikraft/lib-libelf.git '"$LIBELF_COMMIT"' /kernel/libs/libelf
	# Upstream builds the submodules without their git metadata, which
	# stays outside the mounted kernel/, so Unikraft finds no commit to
	# add to its version string ("0.21.0", not "0.21.0~c105142").
	rm -rf /kernel/unikraft/.git /kernel/app-elfloader/.git /kernel/libs/libelf/.git
	cd /kernel
	mkdir -p .build app-elfloader/workdir/libs
	ln -sfn /kernel/unikraft app-elfloader/workdir/unikraft
	ln -sfn /kernel/libs/libelf app-elfloader/workdir/libs/libelf
	ln -sfn /kernel/.build app-elfloader/workdir/build
	cp /hluk/defconfig-elfloader app-elfloader/.config
	cd app-elfloader
	yes "" 2>/dev/null | make WITH_LWIP=n olddefconfig >/dev/null || true
	make WITH_LWIP=n -j"$(nproc)" >/dev/null
	cmp /kernel/.build/elfloader_hyperlight-x86_64 /hluk/kernel/elfloader_hyperlight-x86_64
	install -m 0755 -o "$HOST_UID" -g "$HOST_GID" \
		/kernel/.build/elfloader_hyperlight-x86_64 /out/elfloader_hyperlight-x86_64'

# The rootfs, staged as drivers/python/Dockerfile stages it: hl_pydriver,
# built against the image's Python, the interpreter, its shared library and
# standard library, and the glibc libraries they load. The Debian python3-dev
# that Dockerfile installs is Python 3.11 and unused, as python3-config is
# the image's own, so it is left out. The ld.so cache is the image's, taken
# before apt adds the libraries of the build tools to it.
rm -rf rootfs
docker run --rm -v "$PWD:/out" -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	"$PYTHON_IMAGE" bash -euo pipefail -c "$FETCH"'
	export DEBIAN_FRONTEND=noninteractive
	cp /etc/ld.so.cache /ld.so.cache
	rm -f /etc/apt/sources.list.d/debian.sources
	for s in "debian bookworm" "debian bookworm-updates" "debian-security bookworm-security"; do
		set -- $s
		echo "deb [check-valid-until=no] http://snapshot.debian.org/archive/$1/'"$DEBIAN_SNAPSHOT"' $2 main"
	done > /etc/apt/sources.list
	apt-get update -qq
	apt-get install -qq -y --no-install-recommends gcc libc6-dev git >/dev/null
	fetch https://github.com/hyperlight-dev/hyperlight-unikraft.git '"$HLUK_COMMIT"' /src
	gcc -O2 -Wall -Wextra -Wno-unused-parameter \
		$(python3-config --cflags --embed) \
		-o /hl_pydriver /src/drivers/python/hl_pydriver.c \
		$(python3-config --ldflags --embed)
	lib=/lib/$(gcc -dumpmachine)
	usrlib=/usr$lib
	ldso=$(readelf -l /usr/local/bin/python3.12 | sed -n "s/.*interpreter: \(.*\)]/\1/p")
	stage() { mkdir -p "/rootfs$(dirname "$2")"; cp -rL "$1" "/rootfs$2"; }
	stage $lib/libc.so.6 $lib/libc.so.6
	stage $lib/libm.so.6 $lib/libm.so.6
	stage $ldso $ldso
	stage $usrlib/libz.so.1 $usrlib/libz.so.1
	stage $usrlib/libnss_dns.so.2 $usrlib/libnss_dns.so.2
	stage $usrlib/libnss_files.so.2 $usrlib/libnss_files.so.2
	stage $usrlib/libresolv.so.2 $usrlib/libresolv.so.2
	stage /usr/local/bin/python3.12 /usr/local/bin/python3
	stage /usr/local/lib/libpython3.12.so.1.0 /usr/local/lib/libpython3.12.so.1.0
	stage /usr/local/lib/libpython3.12.so /usr/local/lib/libpython3.12.so
	stage /usr/local/lib/libpython3.so /usr/local/lib/libpython3.so
	stage /usr/local/lib/python3.12 /usr/local/lib/python3.12
	stage /etc/ld.so.conf /etc/ld.so.conf
	stage /etc/ld.so.conf.d /etc/ld.so.conf.d
	stage /ld.so.cache /etc/ld.so.cache
	stage /hl_pydriver /usr/local/bin/hl_pydriver
	stage /src/drivers/python/sitecustomize.py /usr/local/lib/python3.12/sitecustomize.py
	cp -a /rootfs /out/rootfs
	chown -R "$HOST_UID:$HOST_GID" /out/rootfs'

# What `just build-rootfs` adds when it exports the image: the name lookup
# files (hostsock serves DNS one query at a time, hence single-request), and
# the mount points. Then the app, at the path the bunnyfile's cmd names.
mkdir -p rootfs/app rootfs/dev rootfs/proc rootfs/sys rootfs/tmp
printf '127.0.0.1 localhost unikraft\n::1 localhost unikraft\n' >rootfs/etc/hosts
printf 'hosts: files dns\n' >rootfs/etc/nsswitch.conf
printf 'nameserver 8.8.8.8\nnameserver 1.1.1.1\noptions single-request\n' >rootfs/etc/resolv.conf
cp hello.py rootfs/app/hello.py

scripts="$(git rev-parse --show-toplevel)/scripts"
# The kernel runs hl_pydriver itself, so the initrd has no urunit.
URUNIT=none bash "$scripts/cpio-rootfs.sh" rootfs
