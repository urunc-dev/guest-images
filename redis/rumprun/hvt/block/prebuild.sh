#!/usr/bin/env bash
# Build redis.hvt, the unikernel of this image, and data.ext2, its block
# rootfs, in the build context (this image directory, the working directory
# CI runs this from), where the bunnyfile picks them up. This is
# the redis of cloudkernels/rumprun-packages (branch feat_update_docker):
# redis 3.0.6 built with MALLOC=libc and baked with rumprun for solo5-hvt,
# with the configuration files of that package.
set -euo pipefail

# The redis release rumprun-packages builds, and its two configuration
# files at commit e7fc8de of feat_update_docker.
REDIS=https://download.redis.io/releases/redis-3.0.6.tar.gz
REDIS_SHA256=6f1e1523194558480c3782d84d88c2decf08a8e4b930c56d4df038e565b75624
CONF=https://raw.githubusercontent.com/cloudkernels/rumprun-packages/e7fc8de49fcb78be99a6111eea50e9b52ea9be86/redis/images/data/conf
REDIS_CONF_SHA256=383d187aa74f54cedbcf1972fe682d35fb2addedeb861ea072a1dc310e59194c
REDISAOF_CONF_SHA256=996d287264e738996a570ee56f4bca84b332b8ba964b34ec7c4011de24a3f6e4

fetch() {
	curl -fsSL -o "$1" "$2"
	echo "$3  $1" | sha256sum -c -
}

rm -rf data data.ext2 redis-3.0.6.tar.gz
mkdir -p data/conf
fetch data/conf/redis.conf "$CONF/redis.conf" "$REDIS_CONF_SHA256"
fetch data/conf/redisaof.conf "$CONF/redisaof.conf" "$REDISAOF_CONF_SHA256"
fetch redis-3.0.6.tar.gz "$REDIS" "$REDIS_SHA256"

# Put data/ in an ext2 filesystem. rumprun-packages ships these files in an
# ISO image, but genisoimage writes the build time into it. rumprun mounts
# ext2 too, and mke2fs sets every timestamp to SOURCE_DATE_EPOCH. The image
# and the arguments are the ones scripts/ext4-rootfs.sh uses: mke2fs 1.47.2,
# a fixed UUID and directory hash seed. The files are copied first, to own
# them by root and fix their modes whoever builds them.
TOOLS=docker.io/library/ubuntu:26.04@sha256:065aa8626841f16057b78b027b464cd59c4fac36c204c72dcbf48d66f5fa8a96
UUID=6b2f3c7e-5f2a-4c1e-9a7d-2d0b8e4f1a90
docker run --rm -v "$PWD:/src" -w /src -e SOURCE_DATE_EPOCH=0 "$TOOLS" sh -euc "
	cp -r data /tmp/data
	chown -R 0:0 /tmp/data
	chmod 755 /tmp/data /tmp/data/conf
	chmod 644 /tmp/data/conf/*
	mke2fs -q -t ext2 -d /tmp/data -L data -U $UUID -E hash_seed=$UUID data.ext2 4M
	chown $(id -u):$(id -g) data.ext2
"
rm -rf data
# solo5-hvt opens the block device for writing, and urunc's tests also run
# the image as an unprivileged user (65534), so anyone must be able to write
# it. The old image had the same mode on its data.iso.
chmod 666 data.ext2

# redis puts the git commit and a build ID with the host name and the time
# into release.h. Build outside the repository and write release.h
# beforehand with fixed values, which mkreleasehdr.sh then keeps.
exec bash "$(git rev-parse --show-toplevel)/scripts/rumprun.sh" '
	mkdir /build
	tar -xzf redis-3.0.6.tar.gz -C /build --strip-components 1
	printf "%s\n" "#define REDIS_GIT_SHA1 \"00000000\"" \
		"#define REDIS_GIT_DIRTY \"0\"" \
		"#define REDIS_BUILD_ID \"rumprun\"" > /build/src/release.h
	make -C /build MALLOC=libc redis-server
	bake hvt /build/src/redis-server redis.hvt
	rm redis-3.0.6.tar.gz
'
