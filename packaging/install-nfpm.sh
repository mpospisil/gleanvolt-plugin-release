#!/usr/bin/env bash
# Installs nfpm into /usr/local/bin, pinned and checked against its release's checksums.
# Usage: install-nfpm.sh            (on a Linux x86_64 or arm64 runner; uses sudo)
# A pinned download rather than an action or `go install`: it runs with the job's token in the environment,
# and a version that moves under us is a build that changes without a commit.
set -euo pipefail

NFPM_VERSION="${NFPM_VERSION:-2.49.0}"

case "$(uname -m)" in
    x86_64) arch=x86_64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) echo "install-nfpm.sh: unsupported machine $(uname -m)" >&2; exit 2 ;;
esac

archive="nfpm_${NFPM_VERSION}_Linux_${arch}.tar.gz"
base="https://github.com/goreleaser/nfpm/releases/download/v${NFPM_VERSION}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsSL -o "$work/$archive" "$base/$archive"
curl -fsSL -o "$work/checksums.txt" "$base/checksums.txt"
(cd "$work" && grep " ${archive}\$" checksums.txt | sha256sum -c -)
tar -xzf "$work/$archive" -C "$work" nfpm
sudo install "$work/nfpm" /usr/local/bin/nfpm
nfpm --version
