#!/usr/bin/env bash
# Build redis.spt, the unikernel of this image, and conf/, the files of its
# raw rootfs, in the build context (this image directory, the working
# directory CI runs this from), where the bunnyfile picks them up. This is
# the redis of cloudkernels/rumprun-packages (branch feat_update_docker):
# redis 3.0.6 built with MALLOC=libc and baked with rumprun for solo5-spt,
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

rm -rf conf redis-3.0.6.tar.gz
mkdir conf
fetch conf/redis.conf "$CONF/redis.conf" "$REDIS_CONF_SHA256"
fetch conf/redisaof.conf "$CONF/redisaof.conf" "$REDISAOF_CONF_SHA256"
fetch redis-3.0.6.tar.gz "$REDIS" "$REDIS_SHA256"
# The mode would otherwise follow the umask of whoever builds it.
chmod 644 conf/*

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
	bake spt /build/src/redis-server redis.spt
	rm redis-3.0.6.tar.gz
'
