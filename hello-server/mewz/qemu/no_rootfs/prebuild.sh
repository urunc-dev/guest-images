#!/usr/bin/env bash
# Build mewz.elf, the kernel of this image, in the build context (this image
# directory, the working directory CI runs this from), where the bunnyfile
# picks it up. Mewz links one Wasm application into the kernel: here the
# hello_server example of Mewz, a Rust HTTP server on port 1234 built for
# wasm32-wasi and compiled to a native object by Wasker.
#
# Everything is built from source in a container pinned by digest, with every
# source pinned by commit or sha256. The build runs inside the container and
# only the kernel is copied out.
set -euo pipefail

if [ "${ARCH:-}" != amd64 ]; then
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
fi

# The linux/amd64 entry of rust:1.80.1-bookworm. Its Debian gcc 12.2 builds
# newlib and lwIP, as for the old harbor image.
IMAGE=docker.io/library/rust:1.80.1-bookworm@sha256:883df89a3ed53fb0e0f6a67d79cfebf72906d97f9d816379fdf941af969be1b5
# A Debian snapshot from a week after the image, for cmake.
SNAPSHOT=http://snapshot.debian.org/archive/debian/20240815T000000Z
# LLVM 15.0.0, the release Wasker's Dockerfile builds with. Wasker needs LLVM
# 15 (inkwell's llvm15-0 feature) and links it statically. Debian's llvm-15-dev
# does not work: its llvm-config lists Polly, which bookworm does not ship.
LLVM_URL=https://github.com/llvm/llvm-project/releases/download/llvmorg-15.0.0/clang+llvm-15.0.0-x86_64-linux-gnu-rhel-8.4.tar.xz
LLVM_SHA256=20b17fabc97b93791098e771adf18013c50eae2e45407f8bfa772883b6027d30
# Zig 0.12.1, the version Mewz builds with at MEWZ_COMMIT.
ZIG_URL=https://ziglang.org/download/0.12.1/zig-linux-x86_64-0.12.1.tar.xz
ZIG_SHA256=8860fc9725c2d9297a63008f853e9b11e3c5a2441217f99c1e3104cc6fa4a443
# mewz-project/wasker main, the last commit before the old image was built.
WASKER_COMMIT=bacb755c1e2ebfbdbfd886293abf0455ddb904af
# mewz-project/mewz "upgrade zig to 0.12.1", the last commit on Zig 0.12.
# Later commits move to Zig dev builds, which ziglang.org does not keep.
MEWZ_COMMIT=d44819cdca172fec771cee6281628c71594b1cf7
# The submodules of MEWZ_COMMIT.
LWIP_COMMIT=73fcf72792a926a4e0ac8b656b29bff70552d927
NEWLIB_COMMIT=1a177610d8e181d09206a5a8ce2d873822751657

docker run --rm -v "$PWD:/out" -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	-e SOURCE_DATE_EPOCH=0 "$IMAGE" bash -euo pipefail -c '
	fetch() { # <dir> <url> <commit>
		git init -q "$1"
		git -C "$1" fetch -q --depth 1 "$2" "$3"
		git -C "$1" checkout -q FETCH_HEAD
	}

	rm -f /etc/apt/sources.list.d/debian.sources
	echo "deb [check-valid-until=no] '"$SNAPSHOT"' bookworm main" \
		>/etc/apt/sources.list
	apt-get -qq update
	apt-get -qq install -y --no-install-recommends cmake >/dev/null

	cd /tmp
	curl -fsSLo zig.tar.xz '"$ZIG_URL"'
	echo "'"$ZIG_SHA256"'  zig.tar.xz" | sha256sum -c -
	mkdir zig
	tar -xJf zig.tar.xz -C zig --strip-components=1
	export PATH=/tmp/zig:$PATH

	# Only what llvm-sys needs, so the 5.5G of the release stay packed.
	curl -fsSLo llvm.tar.xz '"$LLVM_URL"'
	echo "'"$LLVM_SHA256"'  llvm.tar.xz" | sha256sum -c -
	mkdir llvm
	tar -xJf llvm.tar.xz -C llvm --strip-components=1 --wildcards \
		"*/bin/llvm-config" "*/lib/libLLVM*.a" "*/lib/libPolly*.a" \
		"*/include/llvm/*" "*/include/llvm-c/*"
	rm llvm.tar.xz

	fetch wasker https://github.com/mewz-project/wasker.git '"$WASKER_COMMIT"'
	LLVM_SYS_150_PREFIX=/tmp/llvm \
		cargo build --locked --release --manifest-path wasker/Cargo.toml

	fetch mewz https://github.com/mewz-project/mewz.git '"$MEWZ_COMMIT"'
	cd mewz
	fetch submodules/lwip https://git.savannah.nongnu.org/git/lwip.git '"$LWIP_COMMIT"'
	fetch submodules/newlib https://sourceware.org/git/newlib-cygwin.git '"$NEWLIB_COMMIT"'

	cd examples/hello_server
	rustup target add wasm32-wasi
	cargo build --locked --release --target wasm32-wasi
	/tmp/wasker/target/release/wasker target/wasm32-wasi/release/hello_server.wasm
	cd ../..

	export ZIG_GLOBAL_CACHE_DIR=/tmp/zig-cache
	zig build -Dapp-obj=examples/hello_server/wasm.o
	# qemu boots it with multiboot, which only takes 32-bit ELFs. Mewz
	# patches e_machine to EM_386 and keeps the 64-bit ELF.
	scripts/rewrite-kernel.sh
	install -m 0644 -o "$HOST_UID" -g "$HOST_GID" zig-out/bin/mewz.elf /out/mewz.elf'
