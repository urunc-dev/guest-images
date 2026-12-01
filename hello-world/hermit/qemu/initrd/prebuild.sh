#!/usr/bin/env bash
# Build the two files of this image in the build context (hello-world/src,
# the working directory CI runs this from), where the bunnyfile picks them up:
#
#   hermit-loader  the Hermit loader, which qemu boots as a multiboot kernel
#   hello-hermit   hermit/, a Rust hello world linked with the Hermit kernel,
#                  which the loader takes as the initrd
#
# Both are built from source in containers pinned by digest, with every
# source pinned by commit or sha256. Each build runs inside its container and
# only the result is copied out, so nothing else lands in the build context.
set -euo pipefail

if [ "${ARCH:-}" != amd64 ]; then
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
fi

# The linux/amd64 entry of rust:1.89.0-bookworm, the stable Rust that built
# the loader v0.5.6 release.
LOADER_IMAGE=docker.io/library/rust:1.89.0-bookworm@sha256:c9ac3fa8945b61dede1e4500d25028aa8fd8a8fe46365fcf9c0422f8d999b9b0
# hermit-os/loader v0.5.6.
LOADER_COMMIT=f9ae41b253ab3418ae0080bdf5276cbdff9492ac

# The linux/amd64 entry of rust:1.93.1-bookworm. It must match
# hermit/rust-toolchain.toml and the rust-std-hermit release below.
APP_IMAGE=docker.io/library/rust:1.93.1-bookworm@sha256:1d33950f982ca6411f5e0ee4850be46e03f066f1a9efaeb41922a0e59497c9c2
# The Rust standard library for x86_64-unknown-hermit, from the 1.93.1
# release of hermit-os/rust-std-hermit. Rust does not ship it for this tier 3
# target.
RUST_STD_URL=https://github.com/hermit-os/rust-std-hermit/releases/download/1.93.1/rust-std-1.93.1-x86_64-unknown-hermit.tar.gz
RUST_STD_SHA256=f26def160cb71d6ff9015eb8885452c549cea97482ea057ca4408944b9000306
# The toolchain of the Hermit kernel 0.13.0, from its rust-toolchain.toml.
# The hermit crate builds the kernel with it.
KERNEL_TOOLCHAIN=nightly-2026-02-01

# The release workflow of the loader builds it in /home/runner/work/loader/loader
# with CARGO_HOME at /home/runner/.cargo. The same paths end up in the
# binary's panic messages, so building there gives the release asset
# hermit-loader-x86_64 byte for byte.
docker run --rm -v "$PWD:/out" -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	"$LOADER_IMAGE" bash -euo pipefail -c '
	export HOME=/home/runner CARGO_HOME=/home/runner/.cargo
	mkdir -p /home/runner/work/loader/loader
	cd /home/runner/work/loader/loader
	git init -q
	git fetch -q --depth 1 https://github.com/hermit-os/loader.git '"$LOADER_COMMIT"'
	git checkout -q FETCH_HEAD
	cargo xtask build --release --target x86_64
	install -m 0644 -o "$HOST_UID" -g "$HOST_GID" \
		target/release/hermit-loader-x86_64 /out/hermit-loader'

# SOURCE_DATE_EPOCH fixes the build time that the kernel gets from the built
# crate. The kernel also writes its build time to /proc/version, through the
# build-time crate, which ignores SOURCE_DATE_EPOCH. So hello-hermit is not
# bit-for-bit reproducible: that string and the LLVM symbol hashes it feeds
# change from build to build.
docker run --rm -v "$PWD/hermit:/src:ro" -v "$PWD:/out" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" -e SOURCE_DATE_EPOCH=0 \
	"$APP_IMAGE" bash -euo pipefail -c '
	cd /tmp
	curl -fsSLo rust-std.tar.gz '"$RUST_STD_URL"'
	echo "'"$RUST_STD_SHA256"'  rust-std.tar.gz" | sha256sum -c -
	tar -xzf rust-std.tar.gz
	rust-std-*-x86_64-unknown-hermit/install.sh
	rustup toolchain install --profile minimal \
		--component rust-src,llvm-tools '"$KERNEL_TOOLCHAIN"'
	cp -r /src /build
	cd /build
	export CARGO_HOME=/build/.cargo
	cargo build --locked --release --target x86_64-unknown-hermit
	install -m 0755 -o "$HOST_UID" -g "$HOST_GID" \
		target/x86_64-unknown-hermit/release/hello-world /out/hello-hermit'
