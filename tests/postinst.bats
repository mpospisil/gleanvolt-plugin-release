load helpers

setup() {
  export PATH="$HOME/.local/bin:$PATH"
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/publish" "$WORK/out" "$WORK/bin" "$WORK/data"
  cp "$REPO_ROOT/tests/fixture/Gleanvolt.Plugin.Fixture" "$WORK/publish/"
  "$REPO_ROOT/packaging/build-deb.sh" --publish-dir "$WORK/publish" --name fixture --project Fixture \
    --version 1.2.3 --arch amd64 --port 8123 --kind charger \
    --docs-dir "$REPO_ROOT/tests/fixture/docs" --out "$WORK/out" >/dev/null 2>&1
  dpkg-deb -e "$WORK/out/gleanvolt-plugin-fixture_1.2.3_amd64.deb" "$WORK/ctl"
  dpkg-deb --fsys-tarfile "$WORK/out/gleanvolt-plugin-fixture_1.2.3_amd64.deb" |
    tar -xOf - ./etc/gleanvolt-plugin-fixture/plugin.env >"$WORK/plugin.env"
  export PLUGIN_ENV_FILE="$WORK/plugin.env" PLUGIN_DATA_DIR="$WORK/data"
  export PLUGIN_PAGE_URL_FILE="$WORK/page-url.env"
  export PLUGIN_RESTART_MARKER="$WORK/restart-marker" PLUGIN_REMOVED_MARKER="$WORK/data/.removed"
  cp "$WORK/plugin.env" "$WORK/plugin.env.orig"
  export PLUGIN_SKIP_SYSTEMCTL=1 PLUGIN_SKIP_USERADD=1
  # PATH first, so the fakes win over the real commands.
  export PATH="$WORK/bin:$PATH"
}

teardown() { rm -rf "$WORK"; }

# stub_avahi active|inactive; stub_host NAME; stub_ip "lines"
stub_avahi() {
  if [ "$1" = active ]; then rc=0; else rc=3; fi
  printf '#!/bin/sh\n[ "$1" = is-active ] && exit %s\nexit 0\n' "$rc" >"$WORK/bin/systemctl"
  chmod +x "$WORK/bin/systemctl"
}
stub_host() { printf '#!/bin/sh\necho %s\n' "$1" >"$WORK/bin/hostname"; chmod +x "$WORK/bin/hostname"; }
stub_ip() { printf '#!/bin/sh\ncat <<EOT\n%s\nEOT\n' "$1" >"$WORK/bin/ip"; chmod +x "$WORK/bin/ip"; }

postinst() { sh "$WORK/ctl/postinst" "$@"; }

@test "postinst_writes_local_name_with_avahi" {
  stub_avahi active; stub_host pi2; stub_ip ""
  run postinst configure
  [ "$status" -eq 0 ]
  grep -qxF 'Gleanvolt__PageUrl=http://pi2.local:8123/' "$PLUGIN_PAGE_URL_FILE"
  cmp "$WORK/plugin.env.orig" "$PLUGIN_ENV_FILE"
  [ "$(stat -c %a "$PLUGIN_PAGE_URL_FILE")" = 640 ]
}

@test "postinst_writes_ip_without_avahi" {
  stub_avahi inactive; stub_host pi2
  stub_ip "1: lo    inet 127.0.0.1/8 scope host lo
2: eth0    inet 192.168.2.50/24 brd 192.168.2.255 scope global eth0"
  run postinst configure
  [ "$status" -eq 0 ]
  grep -qxF 'Gleanvolt__PageUrl=http://192.168.2.50:8123/' "$PLUGIN_PAGE_URL_FILE"
  cmp "$WORK/plugin.env.orig" "$PLUGIN_ENV_FILE"
}

@test "postinst_leaves_comment_with_nothing" {
  stub_avahi inactive; stub_host pi2
  stub_ip "1: lo    inet 127.0.0.1/8 scope host lo"
  run postinst configure
  [ "$status" -eq 0 ]
  [ ! -e "$PLUGIN_PAGE_URL_FILE" ]
  cmp "$WORK/plugin.env.orig" "$PLUGIN_ENV_FILE"
  [[ "$output" == *Gleanvolt__PageUrl* ]]
}

@test "postinst_upgrade_keeps_page_url" {
  stub_avahi active; stub_host pi2; stub_ip "2: eth0    inet 192.168.2.50/24 scope global eth0"
  echo 'Gleanvolt__PageUrl=http://mine:1/' >"$PLUGIN_PAGE_URL_FILE"
  cp "$PLUGIN_PAGE_URL_FILE" "$WORK/before"
  run postinst configure 1.0.0
  [ "$status" -eq 0 ]
  cmp "$WORK/before" "$PLUGIN_PAGE_URL_FILE"
  cmp "$WORK/plugin.env.orig" "$PLUGIN_ENV_FILE"
  run postinst configure
  [ "$status" -eq 0 ]
  cmp "$WORK/before" "$PLUGIN_PAGE_URL_FILE"
}

# Real systemctl path: a stub that logs its arguments, and a directory standing in for /run/systemd/system.
systemctl_logging() {
  unset PLUGIN_SKIP_SYSTEMCTL
  export PLUGIN_SYSTEMD_DIR="$WORK"
  printf '#!/bin/sh\necho "$*" >>%s/systemctl.log\n[ "$1" = is-active ] && exit 3\nexit 0\n' "$WORK" >"$WORK/bin/systemctl"
  chmod +x "$WORK/bin/systemctl"
  stub_host pi2; stub_ip ""
}

@test "postinst_upgrade_without_marker_does_not_restart" {
  systemctl_logging
  run postinst configure 1.0.0
  [ "$status" -eq 0 ]
  ! grep -qE '^(restart|start|enable) ' "$WORK/systemctl.log"
}

@test "postinst_upgrade_with_marker_restarts" {
  systemctl_logging
  touch "$PLUGIN_RESTART_MARKER"
  run postinst configure 1.0.0
  [ "$status" -eq 0 ]
  grep -qx 'restart gleanvolt-plugin-fixture.service' "$WORK/systemctl.log"
  ! grep -q '^enable ' "$WORK/systemctl.log"
  [ ! -e "$PLUGIN_RESTART_MARKER" ]
}

@test "postinst_fresh_install_enables_and_starts" {
  systemctl_logging
  touch "$PLUGIN_REMOVED_MARKER"
  run postinst configure
  [ "$status" -eq 0 ]
  grep -qx 'enable gleanvolt-plugin-fixture.service' "$WORK/systemctl.log"
  grep -qx 'start gleanvolt-plugin-fixture.service' "$WORK/systemctl.log"
  [ ! -e "$PLUGIN_REMOVED_MARKER" ]
  # a reinstall after `apt remove` passes an old version but the marker makes it fresh
  : >"$WORK/systemctl.log"; touch "$PLUGIN_REMOVED_MARKER"
  run postinst configure 1.0.0
  grep -qx 'start gleanvolt-plugin-fixture.service' "$WORK/systemctl.log"
}

@test "postinst_prints_next_step" {
  stub_avahi active; stub_host pi2; stub_ip ""
  run postinst configure
  [ "$status" -eq 0 ]
  [[ "$output" == *:8123* ]]
  [[ "$output" == *"Settings → Plugins"* ]]
}
