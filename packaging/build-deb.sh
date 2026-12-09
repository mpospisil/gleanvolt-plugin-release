#!/usr/bin/env bash
# Build the .deb for one Gleanvolt plugin from its publish output.
#
#   build-deb.sh --publish-dir DIR --name N --project P --version V --arch amd64|arm64 --port PORT \
#       --kind charger|inverter|car|feed --docs-dir DIR --out DIR [--maintainer M] [--homepage URL] [--license L]
#
# Writes $OUT/gleanvolt-plugin-N_V_ARCH.deb and prints its path. DOCS_DIR holds LICENSE,
# THIRD-PARTY-NOTICES.md and README.md.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PLUGIN_MAINTAINER="Martin Pospisil <mpospisil@users.noreply.github.com>"
PLUGIN_HOMEPAGE="https://github.com/mpospisil/gleanvolt"
PLUGIN_LICENSE="MIT"
PUBLISH_DIR="" PLUGIN_NAME="" PLUGIN_PROJECT="" PLUGIN_VERSION="" PLUGIN_ARCH="" PLUGIN_PORT=""
PLUGIN_KIND="" DOCS_DIR="" out=""

die() { echo "build-deb.sh: $*" >&2; exit 2; }

while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die "missing value for $1"
    case "$1" in
        --publish-dir) PUBLISH_DIR="$2" ;;
        --name) PLUGIN_NAME="$2" ;;
        --project) PLUGIN_PROJECT="$2" ;;
        --version) PLUGIN_VERSION="$2" ;;
        --arch) PLUGIN_ARCH="$2" ;;
        --port) PLUGIN_PORT="$2" ;;
        --kind) PLUGIN_KIND="$2" ;;
        --docs-dir) DOCS_DIR="$2" ;;
        --out) out="$2" ;;
        --maintainer) PLUGIN_MAINTAINER="$2" ;;
        --homepage) PLUGIN_HOMEPAGE="$2" ;;
        --license) PLUGIN_LICENSE="$2" ;;
        *) die "unknown option $1" ;;
    esac
    shift 2
done

for v in PUBLISH_DIR PLUGIN_NAME PLUGIN_PROJECT PLUGIN_VERSION PLUGIN_ARCH PLUGIN_PORT PLUGIN_KIND DOCS_DIR out; do
    [ -n "${!v}" ] || die "missing option for $v"
done
# The Debian version: a SemVer prerelease's first hyphen becomes a tilde, so dpkg sorts 1.1.0~rc1 below 1.1.0.
# Left as a hyphen, dpkg would read "rc1" as a Debian revision of 1.1.0 and rank it above the release.
PLUGIN_VERSION=${PLUGIN_VERSION/-/\~}
case "$PLUGIN_ARCH" in amd64 | arm64) ;; *) die "--arch must be amd64 or arm64" ;; esac
case "$PLUGIN_KIND" in
    charger) PLUGIN_DESCRIPTION="EV charger plugin for Gleanvolt" ;;
    inverter) PLUGIN_DESCRIPTION="Inverter plugin for Gleanvolt" ;;
    car) PLUGIN_DESCRIPTION="Car plugin for Gleanvolt" ;;
    feed) PLUGIN_DESCRIPTION="Data feed plugin for Gleanvolt" ;;
    *) die "--kind must be charger, inverter, car or feed" ;;
esac
# The package's name is its system user and group too, and groupadd refuses one over 32 characters: refuse it
# here, before it builds a package that fails to install.
account="gleanvolt-plugin-$PLUGIN_NAME"
[ "${#account}" -le 32 ] || die "$account is ${#account} characters; its system user and group allow 32 at most"
[ -d "$PUBLISH_DIR" ] || die "no such publish dir: $PUBLISH_DIR"
for f in LICENSE THIRD-PARTY-NOTICES.md README.md; do
    [ -f "$DOCS_DIR/$f" ] || die "$DOCS_DIR/$f is missing"
done

# nfpm wants absolute paths in `contents`, whatever directory it is run from.
PUBLISH_DIR="$(cd "$PUBLISH_DIR" && pwd)"
DOCS_DIR="$(cd "$DOCS_DIR" && pwd)"
mkdir -p "$out"
out="$(cd "$out" && pwd)"

RENDER_DIR="$(mktemp -d)"
trap 'rm -rf "$RENDER_DIR"' EXIT
export PLUGIN_NAME PLUGIN_PROJECT PLUGIN_VERSION PLUGIN_ARCH PLUGIN_PORT PLUGIN_KIND PLUGIN_MAINTAINER \
    PLUGIN_HOMEPAGE PLUGIN_LICENSE PLUGIN_DESCRIPTION PUBLISH_DIR DOCS_DIR RENDER_DIR

# An explicit list, so the `$` of the scripts' own variables survives.
# shellcheck disable=SC2016 # the single quotes are the point: envsubst takes the names literally
vars='${PLUGIN_NAME} ${PLUGIN_PROJECT} ${PLUGIN_VERSION} ${PLUGIN_ARCH} ${PLUGIN_PORT} ${PLUGIN_KIND}'
# shellcheck disable=SC2016
vars="$vars"' ${PLUGIN_MAINTAINER} ${PLUGIN_HOMEPAGE} ${PLUGIN_LICENSE} ${PLUGIN_DESCRIPTION}'
# shellcheck disable=SC2016
vars="$vars"' ${PUBLISH_DIR} ${DOCS_DIR} ${RENDER_DIR}'

render() { envsubst "$vars" <"$here/$1" >"$RENDER_DIR/$2"; }
render nfpm.yaml.in nfpm.yaml
render plugin.service.in plugin.service
render plugin.env.in plugin.env
render postinst.sh.in postinst.sh
render prerm.sh.in prerm.sh
render postrm.sh.in postrm.sh
chmod 0755 "$RENDER_DIR"/*.sh

if [ "$PLUGIN_KIND" != feed ]; then
    cat >>"$RENDER_DIR/nfpm.yaml" <<YAML

# One plugin of a kind at a time: they all provide, conflict with and replace the same virtual package.
provides:
  - gleanvolt-${PLUGIN_KIND}-plugin
conflicts:
  - gleanvolt-${PLUGIN_KIND}-plugin
replaces:
  - gleanvolt-${PLUGIN_KIND}-plugin
YAML
fi

deb="$out/gleanvolt-plugin-${PLUGIN_NAME}_${PLUGIN_VERSION}_${PLUGIN_ARCH}.deb"
nfpm package --packager deb --config "$RENDER_DIR/nfpm.yaml" --target "$deb" >&2
echo "$deb"
