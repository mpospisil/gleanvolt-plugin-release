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
  [[ "$output" == *"gleanvolt-plugin-huawei"* ]]
  run "$REPO_ROOT/install.sh" --force solax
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
