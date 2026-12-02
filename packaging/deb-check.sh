#!/usr/bin/env bash
# Installs a plugin .deb on this machine and checks install, remove and purge.
# Usage: deb-check.sh DEB NAME PORT        (needs root and systemd)
set -u

deb="${1:?usage: deb-check.sh DEB NAME PORT}"
name="${2:?usage: deb-check.sh DEB NAME PORT}"
port="${3:?usage: deb-check.sh DEB NAME PORT}"

pkg="gleanvolt-plugin-$name"
unit="/usr/lib/systemd/system/$pkg.service"

fail() {
    echo "deb-check FAILED: $1" >&2
    exit 1
}
ok() { echo "ok: $1"; }

export DEBIAN_FRONTEND=noninteractive

apt-get install -y "$(realpath "$deb")" || fail "apt-get install"
ok "installed"

systemctl is-active --quiet "$pkg" || fail "$pkg is not active after install"
ok "$pkg is active"

for path in "/opt/$pkg" "/etc/$pkg" "$unit"; do
    [ -e "$path" ] || fail "$path is missing after install"
done
getent passwd "$pkg" >/dev/null || fail "user $pkg is missing after install"
getent group "$pkg" >/dev/null || fail "group $pkg is missing after install"
ok "/opt, /etc, the unit file, the user and the group exist after install"

answered=""
for _ in $(seq 1 30); do
    if curl -fsS "http://127.0.0.1:$port/" >/dev/null 2>&1; then answered=1; break; fi
    sleep 1
done
[ -n "$answered" ] || fail "GET http://127.0.0.1:$port/ did not answer within 30 s"
ok "GET / answers on port $port"

apt-get remove -y "$pkg" || fail "apt-get remove"
if systemctl is-active --quiet "$pkg"; then fail "$pkg is still active after remove"; fi
ok "$pkg is inactive after remove"
[ -d "/var/lib/$pkg" ] || fail "/var/lib/$pkg was deleted by remove"
ok "/var/lib/$pkg kept after remove"

apt-get purge -y "$pkg" || fail "apt-get purge"
for path in "/opt/$pkg" "/etc/$pkg" "/var/lib/$pkg" "$unit"; do
    [ ! -e "$path" ] || fail "$path is left after purge"
done
getent passwd "$pkg" >/dev/null && fail "user $pkg is left after purge"
getent group "$pkg" >/dev/null && fail "group $pkg is left after purge"
ok "nothing left after purge"
exit 0
