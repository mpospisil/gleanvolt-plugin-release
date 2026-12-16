load helpers

setup() {
  WORK="$(mktemp -d)"
  STUBS="$WORK/bin"
  mkdir -p "$STUBS"
  export PATH="$STUBS:$PATH"
  export PLUGIN_DRY_RUN=1
  export PLUGIN_API_URL="file://$REPO_ROOT/tests/fixture/releases.json"
  export STUB_ARCH=arm64
  export STUB_DOCKER=""
  export STUB_SS=""
  export STUB_INSTALLED=""
  stub dpkg 'if [ "$1" = "--print-architecture" ]; then echo "$STUB_ARCH"; else exit 1; fi'
  stub dpkg-query 'for p in $STUB_INSTALLED; do [ "gleanvolt-plugin-$p" = "$3" ] && { printf "install ok installed"; exit 0; }; done; exit 1'
  stub docker 'printf "%s" "$STUB_DOCKER"'
  stub ss 'printf "%s" "$STUB_SS"'
}
teardown() { rm -rf "$WORK"; }

# stub NAME BODY: a fake command first on PATH.
stub() { printf '#!/bin/sh\n%s\n' "$2" >"$STUBS/$1"; chmod +x "$STUBS/$1"; }

@test "picks_newest_release_of_that_plugin" {
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
  [[ "$output" == *"solax-v1.0.3"* ]]
  [[ "$output" == *"/solax-v1.0.3/gleanvolt-plugin-solax_1.0.3_arm64.deb"* ]]
  [[ "$output" != *"rc1"* ]]
}

@test "picks_release_from_compact_json" {
  run "$REPO_ROOT/install.sh" huawei
  [ "$status" -eq 0 ]
  [[ "$output" == *"huawei-v1.0.2"* ]]
}

@test "pinned_version" {
  PLUGIN_API_URL="file://$WORK/does-not-exist" PLUGIN_VERSION=1.0.2 run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
  [[ "$output" == *"solax-v1.0.2"* ]]
  [[ "$output" == *"gleanvolt-plugin-solax_1.0.2_arm64.deb"* ]]
}

# The .deb of a prerelease carries the Debian version, with a tilde for the first hyphen; the tag keeps the hyphen.
@test "pinned_prerelease_maps_to_tilde_file" {
  PLUGIN_API_URL="file://$WORK/does-not-exist" PLUGIN_VERSION=1.1.0-rc1 run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
  [[ "$output" == *"/solax-v1.1.0-rc1/gleanvolt-plugin-solax_1.1.0~rc1_arm64.deb"* ]]
}

@test "unknown_name_needs_repo" {
  run "$REPO_ROOT/install.sh" foo
  [ "$status" -ne 0 ]
  [[ "$output" == *"--repo"* ]]
}

@test "repo_flag" {
  # a curl that records the URL and fails: no network, and the URL must name the repo
  stub curl 'echo "$*" >"$WORK/curl-args"; exit 22'
  export WORK
  PLUGIN_API_URL="" run "$REPO_ROOT/install.sh" --repo someone/plugs foo
  [ "$status" -ne 0 ]
  grep -q 'api.github.com/repos/someone/plugs/releases' "$WORK/curl-args"
}

@test "repo_flag_skips_port_check_unless_port_given" {
  export STUB_SS="LISTEN 0 4096 0.0.0.0:8098 0.0.0.0:*"
  PLUGIN_VERSION=1.0.0 run "$REPO_ROOT/install.sh" --repo someone/plugs foo
  [ "$status" -eq 0 ]
  PLUGIN_VERSION=1.0.0 run "$REPO_ROOT/install.sh" --repo someone/plugs --port 8098 foo
  [ "$status" -ne 0 ]
  [[ "$output" == *"8098"* ]]
}

@test "no_release_for_plugin" {
  run "$REPO_ROOT/install.sh" goe
  [ "$status" -ne 0 ]
  [[ "$output" == *"goe-v"* ]]
}

@test "refuses_32bit" {
  STUB_ARCH=armhf run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"64-bit"* ]]
}

@test "refuses_same_kind_container" {
  export STUB_DOCKER="gleanvolt-plugin-huawei"
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"docker rm -f gleanvolt-plugin-huawei"* ]]
  # A Docker Gleanvolt's deploy scripts would bring the container back, and the .deb starts unpaired.
  [[ "$output" == *"GLEANVOLT_PLUGINS"* ]]
  [[ "$output" == *"EV_CHARGER_HOST"* ]]
  [[ "$output" == *"Settings -> Plugins"* ]]
  run "$REPO_ROOT/install.sh" --force solax
  [ "$status" -eq 0 ]
}

@test "inverter_plugins_are_built_in" {
  for name in solax-inverter huawei-inverter; do
    PLUGIN_API_URL="file://$WORK/does-not-exist" PLUGIN_VERSION=1.0.0 run "$REPO_ROOT/install.sh" "$name"
    [ "$status" -eq 0 ]
    [[ "$output" == *"mpospisil/gleanvolt-inverters/releases/download/$name-v1.0.0/gleanvolt-plugin-${name}_1.0.0_arm64.deb"* ]]
  done
}

@test "grid_price_plugins_are_built_in" {
  for name in spotovky pvpc; do
    PLUGIN_API_URL="file://$WORK/does-not-exist" PLUGIN_VERSION=1.0.0 run "$REPO_ROOT/install.sh" "$name"
    [ "$status" -eq 0 ]
    [[ "$output" == *"mpospisil/gleanvolt-feeds/releases/download/$name-v1.0.0/gleanvolt-plugin-${name}_1.0.0_arm64.deb"* ]]
  done
}

@test "refuses_same_kind_inverter_container" {
  export STUB_DOCKER="gleanvolt-plugin-huawei-inverter"
  PLUGIN_API_URL="file://$WORK/does-not-exist" PLUGIN_VERSION=1.0.0 run "$REPO_ROOT/install.sh" solax-inverter
  [ "$status" -ne 0 ]
  [[ "$output" == *"docker rm -f gleanvolt-plugin-huawei-inverter"* ]]
  [[ "$output" == *"GLEANVOLT_PLUGINS"* ]]
}

@test "a_charger_container_does_not_block_an_inverter" {
  export STUB_DOCKER="gleanvolt-plugin-solax"
  PLUGIN_API_URL="file://$WORK/does-not-exist" PLUGIN_VERSION=1.0.0 run "$REPO_ROOT/install.sh" solax-inverter
  [ "$status" -eq 0 ]
}

@test "own_name_container_blocks" {
  export STUB_DOCKER="gleanvolt-plugin-solax"
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"gleanvolt-plugin-solax"* ]]
}

@test "other_kind_container_does_not_block" {
  export STUB_DOCKER="gleanvolt-plugin-openweather"
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
}

@test "feed_blocked_only_by_own_name" {
  export STUB_DOCKER="gleanvolt-plugin-solax"
  run "$REPO_ROOT/install.sh" openweather
  [ "$status" -eq 0 ]
  export STUB_DOCKER="gleanvolt-plugin-openweather"
  run "$REPO_ROOT/install.sh" openweather
  [ "$status" -ne 0 ]
}

@test "refuses_taken_port" {
  export STUB_SS="LISTEN 0 4096 0.0.0.0:8098 0.0.0.0:*"
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"8098"* ]]
  run "$REPO_ROOT/install.sh" --force solax
  [ "$status" -eq 0 ]
}

@test "port_match_is_exact" {
  export STUB_SS="LISTEN 0 4096 0.0.0.0:80981 0.0.0.0:*"
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
}

@test "upgrade_skips_port_check" {
  export STUB_SS="LISTEN 0 4096 0.0.0.0:8098 0.0.0.0:*"
  export STUB_INSTALLED="solax"
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
}

@test "announces_the_plugin_apt_will_replace" {
  export STUB_INSTALLED="huawei"
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
  [[ "$output" == *"gleanvolt-plugin-huawei"*"replace"* ]]
}

@test "refuses_non_root" {
  unset PLUGIN_DRY_RUN
  stub id 'echo 1000'
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"root"* ]]
}

@test "checksum_mismatch_fails" {
  unset PLUGIN_DRY_RUN
  mkdir -p "$WORK/rel"
  printf 'not a deb' >"$WORK/rel/gleanvolt-plugin-solax_1.0.3_arm64.deb"
  printf '%s  gleanvolt-plugin-solax_1.0.3_arm64.deb\n' "$(printf 'x%063d' 0)" >"$WORK/rel/SHA256SUMS"
  stub id 'echo 0'
  stub apt-get 'echo called >>"$WORK/apt-called"'
  export WORK PLUGIN_SYSTEMD_DIR="$WORK"
  export PLUGIN_BASE_URL="file://$WORK/rel" PLUGIN_VERSION=1.0.3
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"checksum"* ]]
  [ ! -e "$WORK/apt-called" ]
}

@test "good_checksum_installs_with_apt" {
  unset PLUGIN_DRY_RUN
  mkdir -p "$WORK/rel"
  printf 'a deb' >"$WORK/rel/gleanvolt-plugin-solax_1.0.3_arm64.deb"
  (cd "$WORK/rel" && sha256sum gleanvolt-plugin-solax_1.0.3_arm64.deb >SHA256SUMS)
  stub id 'echo 0'
  stub apt-get 'echo "$*" >>"$WORK/apt-called"'
  export WORK PLUGIN_SYSTEMD_DIR="$WORK"
  export PLUGIN_BASE_URL="file://$WORK/rel" PLUGIN_VERSION=1.0.3
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
  grep -q 'install -y .*gleanvolt-plugin-solax_1.0.3_arm64.deb' "$WORK/apt-called"
}

# A release from before the .deb packages: its SHA256SUMS lists only the zips.
@test "release_without_deb_says_it_predates_debs" {
  unset PLUGIN_DRY_RUN
  mkdir -p "$WORK/rel"
  printf '%s  gleanvolt-plugin-solax-1.0.0-linux-arm64.zip\n' "$(printf '0%.0s' $(seq 64))" >"$WORK/rel/SHA256SUMS"
  stub id 'echo 0'
  stub apt-get 'echo called >>"$WORK/apt-called"'
  export WORK PLUGIN_SYSTEMD_DIR="$WORK"
  export PLUGIN_BASE_URL="file://$WORK/rel" PLUGIN_VERSION=1.0.0
  run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"predates"* ]]
  [[ "$output" == *"arm64"* ]]
  [[ "$output" == *"https://github.com/mpospisil/gleanvolt-chargers/blob/main/solax/README.md"* ]]
  [ ! -e "$WORK/apt-called" ]
}

# releases_page FILE FIRST COUNT NAME: COUNT non-prerelease releases of NAME, versions FIRST.0.0 upward.
releases_page() {
  {
    printf '['
    i=0
    while [ "$i" -lt "$3" ]; do
      [ "$i" -eq 0 ] || printf ','
      printf '{"tag_name":"%s-v%d.0.0","prerelease":false,"assets":[]}' "$4" "$(($2 + i))"
      i=$((i + 1))
    done
    printf ']'
  } >"$1"
}

# A full first page of other plugins' releases: the plugin's newest is on page two.
@test "picks_release_from_second_page" {
  releases_page "$WORK/page1.json" 1 100 huawei
  releases_page "$WORK/page2.json" 1 3 solax
  # curl ... -o OUT URL: serve page N of the list from pageN.json, and record each URL.
  stub curl 'out=""; url=""; while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift 2 ;; *) url=$1; shift ;; esac; done
echo "$url" >>"$WORK/urls"
n=${url##*page=}; cp "$WORK/page$n.json" "$out"'
  export WORK
  PLUGIN_API_URL="https://api.example/releases?per_page=100" run "$REPO_ROOT/install.sh" solax
  [ "$status" -eq 0 ]
  [[ "$output" == *"Release: solax-v1.0.0"* ]]
  grep -qx 'https://api.example/releases?per_page=100&page=1' "$WORK/urls"
  grep -qx 'https://api.example/releases?per_page=100&page=2' "$WORK/urls"
  [ "$(wc -l <"$WORK/urls")" -eq 2 ]
}

# A page that is not full is the last: no third page is read when nothing matched.
@test "stops_at_a_short_page" {
  releases_page "$WORK/page1.json" 1 100 huawei
  releases_page "$WORK/page2.json" 1 3 huawei
  stub curl 'out=""; url=""; while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift 2 ;; *) url=$1; shift ;; esac; done
echo "$url" >>"$WORK/urls"
n=${url##*page=}; cp "$WORK/page$n.json" "$out"'
  export WORK
  PLUGIN_API_URL="https://api.example/releases?per_page=100" run "$REPO_ROOT/install.sh" solax
  [ "$status" -ne 0 ]
  [[ "$output" == *"no release of 'solax'"* ]]
  [ "$(wc -l <"$WORK/urls")" -eq 2 ]
}

# foo must not take foo-vision's release: a digit has to follow <name>-v.
@test "prefix_needs_digit_after_v" {
  printf '[{"tag_name":"foo-vision-v2.0.0","prerelease":false},{"tag_name":"foo-v1.2.3","prerelease":false}]' \
    >"$WORK/releases.json"
  PLUGIN_API_URL="file://$WORK/releases.json" run "$REPO_ROOT/install.sh" --repo someone/plugs foo
  [ "$status" -eq 0 ]
  [[ "$output" == *"Release: foo-v1.2.3"* ]]
  [[ "$output" != *"vision"* ]]
}
