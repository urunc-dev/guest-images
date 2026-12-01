#!/usr/bin/env bash
# Build readfile-pie in the build context (readfile/src, the working directory
# CI runs this from), where the bunnyfile picks it up: readfile.c as a static
# PIE, the kind of binary Unikraft's ELF loader runs. The Linux readfile
# images build a plain static binary, readfile, in the same directory.
set -euo pipefail

PIE=1 bash "$(git rev-parse --show-toplevel)/scripts/cc-static.sh" readfile.c readfile-pie
