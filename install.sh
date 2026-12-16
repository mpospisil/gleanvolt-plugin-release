#!/bin/sh
# Install or upgrade one Gleanvolt plugin on Debian, Ubuntu or Raspberry Pi OS.
#
#   curl -fsSL https://github.com/mpospisil/gleanvolt-plugin-release/releases/latest/download/install.sh | sudo sh -s solax
#
# Finds the newest release of the plugin (a tag <name>-v<version>) in its repository, downloads the
# .deb for this machine's architecture, checks it against the release's SHA256SUMS, and installs it
# with apt. Running it again is the upgrade: the plugin's settings and data are kept.
#
#   install.sh [--repo owner/repo] [--port N] [--force] NAME
#
#   --repo owner/repo  take releases from this repository. Needed for a plugin that is not one of the
#                      built-in ones (solax, huawei, goe, shelly, solax-inverter, huawei-inverter, volkswagen, skoda,
#                      vwgroup, openweather).
#   --port N           the port the plugin listens on, checked to be free. Built-in plugins know theirs.
#   --force            go on although another plugin of the same kind runs in Docker or the port is taken.
#
# Optional environment (with sudo, pass it after it: `... | sudo PLUGIN_VERSION=1.0.2 sh -s solax`):
#
#   PLUGIN_VERSION=1.0.2  install that release instead of the newest -- to pin, or to roll back
#   PLUGIN_API_URL=url    the release list to read, instead of
#                         https://api.github.com/repos/<repo>/releases?per_page=100 (&page=N is added)
#   PLUGIN_BASE_URL=url   take SHA256SUMS and the .deb from this URL instead of
#                         https://github.com/<repo>/releases/download/<tag>
#   PLUGIN_DRY_RUN=1      print the release, the .deb URL and the checks; install nothing

# Everything is inside main, called on the last line: a download cut off half way through defines a
# function and runs nothing, rather than running half of an installer as root.
main() {
    set -eu

    say "Gleanvolt plugin installer"

    # --- what was asked for ----------------------------------------------------------------------
    repo=""
    port=""
    force=0
    name=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --repo)
                [ $# -ge 2 ] || fail "--repo needs a value, e.g. --repo owner/repo"
                repo=$2
                shift 2
                ;;
            --port)
                [ $# -ge 2 ] || fail "--port needs a value, e.g. --port 8098"
                port=$2
                shift 2
                ;;
            --force)
                force=1
                shift
                ;;
            -*)
                fail "unknown option $1. Usage: install.sh [--repo owner/repo] [--port N] [--force] NAME"
                ;;
            *)
                [ -z "$name" ] || fail "more than one plugin name given ($name and $1); install one at a time."
                name=$1
                shift
                ;;
        esac
    done
    [ -n "$name" ] || fail "which plugin? Usage: install.sh [--repo owner/repo] [--port N] [--force] NAME"
    case "$name" in
        *[!a-z0-9-]* | -*) fail "'$name' is not a plugin name (lower-case letters, digits and hyphens)." ;;
    esac
    case "$port" in
        *[!0-9]*) fail "--port '$port' is not a port number." ;;
    esac

    dry=${PLUGIN_DRY_RUN:-}
    kind=$(builtin_field "$name" kind)
    if [ -z "$kind" ] && [ -z "$repo" ]; then
        fail "'$name' is not a built-in plugin. If it is a plugin from another repository, say where it lives:
  install.sh --repo owner/repo $name"
    fi
    [ -n "$repo" ] || repo=$(builtin_field "$name" repo)
    [ -n "$port" ] || port=$(builtin_field "$name" port)

    # --- what this machine is --------------------------------------------------------------------
    if [ "$dry" != 1 ]; then
        if [ "$(id -u)" -ne 0 ]; then
            fail "run this as root, e.g. with sudo:
  curl -fsSL https://github.com/mpospisil/gleanvolt-plugin-release/releases/latest/download/install.sh | sudo sh -s $name"
        fi

        if ! command -v apt-get >/dev/null 2>&1 || ! command -v dpkg >/dev/null 2>&1; then
            fail "this installer needs apt and dpkg (Debian, Ubuntu, Raspberry Pi OS).
On another distribution, download the self-contained linux zip from the release page instead:
  https://github.com/$repo/releases"
        fi

        if [ ! -d "${PLUGIN_SYSTEMD_DIR:-/run/systemd/system}" ]; then
            fail "systemd is not running on this machine, and the plugin is installed as a systemd service.
In a container, use the plugin's Docker image instead: ghcr.io/${repo%%/*}/gleanvolt-plugin-$name"
        fi
    fi

    arch=$(dpkg --print-architecture)
    case "$arch" in
        amd64 | arm64) ;;
        armhf)
            fail "this is a 32-bit ARM system (armhf), and Gleanvolt plugins are built for 64-bit only.
On a Raspberry Pi 3B or newer, reinstall with Raspberry Pi OS (64-bit) from Raspberry Pi Imager."
            ;;
        *)
            fail "no Gleanvolt plugin package for the '$arch' architecture; amd64 and arm64 are supported."
            ;;
    esac
    say "Architecture: $arch"

    if command -v curl >/dev/null 2>&1; then
        fetch() { curl -fsSL --retry 3 -o "$2" "$1"; }
    elif command -v wget >/dev/null 2>&1; then
        fetch() { wget -q --tries=3 -O "$2" "$1"; }
    elif [ "$dry" = 1 ]; then
        fail "neither curl nor wget is installed."
    else
        say "Installing curl"
        apt-get update -qq
        apt-get install -y -qq curl ca-certificates >/dev/null
        fetch() { curl -fsSL --retry 3 -o "$2" "$1"; }
    fi

    # Readable by apt's unprivileged _apt user, which otherwise warns that the download was
    # "performed unsandboxed as root".
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    chmod 0755 "$work"

    # --- which release ---------------------------------------------------------------------------
    version=${PLUGIN_VERSION:-}
    version=${version#v}
    if [ -n "$version" ]; then
        tag="$name-v$version"
    else
        api=${PLUGIN_API_URL:-https://api.github.com/repos/$repo/releases?per_page=100}
        case "$api" in
            *\?*) sep='&' ;;
            *) sep='?' ;;
        esac
        say "Reading the releases of $repo"
        # A repository with several plugins can have more than 100 releases since this plugin's newest one, so read
        # page after page until a match, a page that is not full (the last one), or ten pages.
        tag=""
        page=1
        while [ "$page" -le 10 ]; do
            fetch "${api}${sep}page=$page" "$work/releases.json" || fail "could not read the releases from $api"
            tag=$(newest_tag "$name" <"$work/releases.json")
            [ -z "$tag" ] || break
            [ "$(grep -o '"tag_name"' "$work/releases.json" | wc -l)" -ge 100 ] || break
            page=$((page + 1))
        done
        [ -n "$tag" ] || fail "$repo has no release of '$name' (no tag ${name}-v<version> that is not a prerelease)."
        version=${tag#"$name-v"}
    fi
    say "Release: $tag"

    if [ -n "${PLUGIN_BASE_URL:-}" ]; then
        base=${PLUGIN_BASE_URL%/}
    else
        base="https://github.com/$repo/releases/download/$tag"
    fi
    # The .deb carries the Debian version: a prerelease's first hyphen is a tilde (1.1.0-rc1 -> 1.1.0~rc1).
    deb_version=$(printf '%s' "$version" | sed 's/-/~/')
    package="gleanvolt-plugin-${name}_${deb_version}_${arch}.deb"
    say "Package: $base/$package"

    # --- is it safe to install -------------------------------------------------------------------
    # The same-kind plugins are the ones that would fight over the device: a charger plugin in Docker
    # next to this one, for example. A feed or a plugin of an unknown kind only clashes with itself.
    if [ -n "$kind" ]; then
        siblings=$(builtin_names "$kind")
    else
        siblings=$name
    fi

    if [ "$force" -eq 1 ]; then
        say "--force: not checking for the same plugin in Docker, or for the port"
    else
        if command -v docker >/dev/null 2>&1; then
            running=$(docker ps --format '{{.Names}}' 2>/dev/null || true)
            for n in $siblings; do
                if printf '%s\n' "$running" | grep -qx "gleanvolt-plugin-$n"; then
                    fail "the Docker container gleanvolt-plugin-$n is running, and it would fight this plugin over the same device.
Stop and remove it first (docker rm -f gleanvolt-plugin-$n), or go on anyway with --force.
If Gleanvolt itself runs in Docker, its deploy scripts start that container again: first remove $n from
GLEANVOLT_PLUGINS (and, for a charger, clear EV_CHARGER_HOST) in Gleanvolt's .env.
The .deb plugin starts from scratch: accept it again under Gleanvolt's Settings -> Plugins and enter its settings
again on its own page."
                fi
            done
            say "Docker: no same-kind plugin container is running"
        fi

        if [ -z "$port" ]; then
            say "Port: not checked (no --port given)"
        elif is_installed "$name"; then
            say "Port $port: not checked, gleanvolt-plugin-$name is installed and its own service holds it (upgrade)"
        elif command -v ss >/dev/null 2>&1; then
            if ss -ltnH 2>/dev/null | awk '{print $4}' | grep -q ":$port\$"; then
                fail "port $port is already in use, and the plugin needs it.
Find what holds it with: ss -ltnp | grep :$port
Or go on anyway with --force."
            fi
            say "Port $port: free"
        fi
    fi

    for n in $siblings; do
        if [ "$n" != "$name" ] && is_installed "$n"; then
            say "gleanvolt-plugin-$n is installed; apt will replace it with gleanvolt-plugin-$name"
        fi
    done

    if [ "$dry" = 1 ]; then
        say "Dry run: nothing was downloaded or installed"
        return 0
    fi

    # --- is it intact ----------------------------------------------------------------------------
    say "Reading $base/SHA256SUMS"
    fetch "$base/SHA256SUMS" "$work/SHA256SUMS" \
        || fail "could not download SHA256SUMS from $base -- is $tag a released version?"

    line=$(grep -E "[[:space:]]\*?${package}\$" "$work/SHA256SUMS" || true)
    if [ -z "$line" ]; then
        fail "the release $tag has no $package. It predates this plugin's .deb packages, or has none for $arch.
Install a newer release, or see the plugin's README for the other ways to run it:
  https://github.com/$repo/blob/main/$name/README.md"
    fi
    if [ "$(printf '%s\n' "$line" | wc -l)" -ne 1 ]; then
        fail "the release at $base lists $package more than once in SHA256SUMS."
    fi

    fetch "$base/$package" "$work/$package" || fail "could not download $base/$package"
    chmod 0644 "$work/$package"

    say "Verifying the checksum"
    (cd "$work" && printf '%s\n' "$line" | sha256sum -c --quiet -) \
        || fail "$package does not match its checksum in SHA256SUMS. Nothing was installed."

    # --- install ----------------------------------------------------------------------------------
    if installed=$(dpkg-query -W -f='${Version}' "gleanvolt-plugin-$name" 2>/dev/null) && [ -n "$installed" ]; then
        say "Upgrading from $installed; your settings and data are kept"
    fi

    # confold: an edited plugin.env is always kept, and nothing stops to ask. apt resolves Depends and,
    # through Conflicts, replaces another plugin of the same kind.
    say "Installing"
    apt-get update -qq || say "apt-get update failed; continuing with the package lists there are"
    DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        "$work/$package"

    say "Done. To remove it later: sudo apt remove gleanvolt-plugin-$name (keeps data) or sudo apt purge gleanvolt-plugin-$name (deletes everything)."
}

# The built-in plugins: name, repository, kind, port.
builtin_table() {
    cat <<'TABLE'
solax mpospisil/gleanvolt-chargers charger 8098
huawei mpospisil/gleanvolt-chargers charger 8099
goe mpospisil/gleanvolt-chargers charger 8100
shelly mpospisil/gleanvolt-chargers charger 8097
solax-inverter mpospisil/gleanvolt-inverters inverter 8107
huawei-inverter mpospisil/gleanvolt-inverters inverter 8108
volkswagen mpospisil/gleanvolt-cars car 8095
skoda mpospisil/gleanvolt-cars car 8101
vwgroup mpospisil/gleanvolt-cars car 8102
openweather mpospisil/gleanvolt-feeds feed 8096
spotovky mpospisil/gleanvolt-feeds feed 8106
pvpc mpospisil/gleanvolt-feeds feed 8110
TABLE
}

# builtin_field NAME repo|kind|port: that column of NAME's row, or nothing.
builtin_field() {
    case "$2" in
        repo) col=2 ;;
        kind) col=3 ;;
        *) col=4 ;;
    esac
    builtin_table | awk -v n="$1" -v c="$col" '$1 == n { print $c }'
}

# builtin_names KIND: the names of every built-in plugin of that kind.
builtin_names() {
    builtin_table | awk -v k="$1" '$3 == k { print $1 }'
}

is_installed() {
    [ "$(dpkg-query -W -f='${Status}' "gleanvolt-plugin-$1" 2>/dev/null || true)" = "install ok installed" ]
}

# newest_tag NAME < releases.json: the first tag of the form NAME-v<digit>* that is not a prerelease. The digit
# keeps foo from taking foo-vision-v2. GitHub lists newest first, and a release object has tag_name before
# prerelease; its assets have neither.
# No jq on a clean Pi, so the JSON is cut at every , { } [ ] -- it then reads as one "key":value per
# line, whether it came pretty-printed or on a single line.
newest_tag() {
    tr '{}[]' ',,,,' | tr ',' '\n' | awk -v prefix="$1-v" '
        /^[[:space:]]*"tag_name"[[:space:]]*:/ {
            tag = $0
            sub(/^[^:]*:[[:space:]]*"/, "", tag)
            sub(/".*$/, "", tag)
            next
        }
        /^[[:space:]]*"prerelease"[[:space:]]*:/ {
            if ($0 ~ /false/ && index(tag, prefix) == 1 && substr(tag, length(prefix) + 1, 1) ~ /[0-9]/) { print tag; exit }
            tag = ""
        }'
}

say() {
    printf '==> %s\n' "$*"
}

fail() {
    printf '\nThe plugin was not installed: %s\n' "$*" >&2
    exit 1
}

main "$@"
