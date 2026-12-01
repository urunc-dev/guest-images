#!/usr/bin/env bash
# Build a MirageOS unikernel from mirage-skeleton for a solo5 target, for the
# native architecture. The prebuild.sh of the mirage images calls this from
# the build context, with ARCH set.
#
# Usage: ARCH=<amd64|arm64> mirage-unikernel.sh <app> <target> <output>
#   <app>     the unikernel's directory in mirage-skeleton (e.g. tutorial/hello-key)
#   <target>  the mirage target: hvt, spt, or virtio for qemu
#   <output>  the unikernel binary to write, relative to the current directory
#
# The build runs in a container and writes the binary to stdout, so the
# output does not depend on the uid of the runner. The OCaml image, the opam
# repository it ships, mirage-skeleton and the dune-universe overlays are
# pinned, and opam-monorepo checks every source it pulls against the hash in
# the lock file. The build path inside the container is fixed, so two builds
# on the same host give the same binary. We have not compared builds across
# hosts.
# A change to this script rebuilds every image.
set -euo pipefail

if [ $# -ne 3 ]; then
	echo "Usage: ARCH=<amd64|arm64> $0 <app> <target> <output>" >&2
	exit 1
fi

case "${ARCH:-}" in
amd64)
	# The linux/amd64 entry of ocaml/opam:debian-13-ocaml-5.5 (OCaml 5.5.2,
	# opam 2.1.6 to 2.6, opam-repository d382c25).
	OCAML_IMAGE=docker.io/ocaml/opam:debian-13-ocaml-5.5@sha256:19487b866da09160c1461f3ae79cd50dfd6331381029cc66b3dec108c6fd8aca
	;;
arm64)
	# The linux/arm64 entry of ocaml/opam:debian-13-ocaml-5.5.
	OCAML_IMAGE=docker.io/ocaml/opam:debian-13-ocaml-5.5@sha256:c7bdfb6a678297e6e2f8cfa1628176c0980939ba405e6a1d9e74c5ed19421670
	;;
*)
	echo "Unsupported ARCH '${ARCH:-}'" >&2
	exit 1
	;;
esac

# mirage-skeleton main as of May 2026 (mirage >= 4.11).
SKELETON_COMMIT=52abe5aedb1f19f6dd3a18dc9ad81c766f813ebc
# dune-universe/opam-overlays main as of December 2026. mirage adds this
# repository at its HEAD to resolve the lock file, so pin it instead.
OVERLAYS_COMMIT=393c219a4234da1b575581baf8bfa7b87869086a
MIRAGE_VERSION=4.11.2
MONOREPO_VERSION=0.5.0

# Follow the steps of the Makefile that `mirage configure` generates (lock,
# install-switch, pull, build), with the overlay repository pinned. opam
# resolves against the opam-repository clone in the image.
docker run --rm -i "$OCAML_IMAGE" bash -s -- "$1" "$2" \
	"$SKELETON_COMMIT" "$OVERLAYS_COMMIT" "$MIRAGE_VERSION" "$MONOREPO_VERSION" \
	>"$3.tmp" <<'IN_CONTAINER'
set -euxo pipefail
APP=$1 TARGET=$2 SKELETON_COMMIT=$3 OVERLAYS_COMMIT=$4
# Keep stdout for the binary.
exec 3>&1 1>&2

# opam-monorepo 0.5.0 links the opam 2.6 libraries and refuses to work on the
# opam 2.1 layout the image defaults to. The image ships opam 2.6 as well.
# The first opam 2.6 command upgrades the layout and exits with 10, so it is
# a no-op `opam update`: it reads the repository from its clone in the image.
# bwrap cannot create namespaces in an unprivileged container.
sudo ln -sf /usr/bin/opam-2.6 /usr/bin/opam
opam update || [ $? -eq 10 ]
opam-sandbox-disable
opam install -y "mirage.$5" "opam-monorepo.$6"

git init -q ~/skeleton
cd ~/skeleton
git fetch -q --depth 1 https://github.com/mirage/mirage-skeleton.git "$SKELETON_COMMIT"
git checkout -q FETCH_HEAD
cd "$APP"

opam exec -- mirage configure -t "$TARGET"
NAME=$(sed -n 's/^UNIKERNEL_NAME = //p' Makefile)
LOCK=mirage/$NAME.opam.locked

opam repo add opam-overlays \
	"git+https://github.com/dune-universe/opam-overlays.git#$OVERLAYS_COMMIT"
OPAMVAR_monorepo=opam-monorepo opam monorepo lock --require-cross-compile \
	--build-only "$NAME" -l "$LOCK" --ocaml-version "$(ocamlc --version)"
opam repo remove opam-overlays
opam install -y "mirage/$NAME.opam" --deps-only
OPAMVAR_monorepo=opam-monorepo opam monorepo pull -l "$LOCK" -r "$PWD"
opam exec -- dune build --profile release --root . ./dist

cat dist/*."$TARGET" >&3
IN_CONTAINER

mv "$3.tmp" "$3"
chmod 0755 "$3"
