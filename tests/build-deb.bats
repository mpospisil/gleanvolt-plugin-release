load helpers

setup() {
  export PATH="$HOME/.local/bin:$PATH"
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/publish" "$WORK/out"
  cp "$REPO_ROOT/tests/fixture/Gleanvolt.Plugin.Fixture" "$WORK/publish/"
}

teardown() { rm -rf "$WORK"; }

build() {
  "$REPO_ROOT/packaging/build-deb.sh" --publish-dir "$WORK/publish" --name fixture --project Fixture \
    --version "${VERSION:-1.2.3}" --arch amd64 --port 8123 --kind "${KIND:-charger}" \
    --docs-dir "$REPO_ROOT/tests/fixture/docs" --out "$WORK/out" "$@"
}

deb() { echo "$WORK/out/gleanvolt-plugin-fixture_${VERSION:-1.2.3}_amd64.deb"; }

@test "deb_name_and_fields" {
  run build
  [ "$status" -eq 0 ]
  [ "$output" = "$(deb)" ] || [[ "$output" == *"$(deb)" ]]
  [ -f "$(deb)" ]
  [ "$(dpkg-deb -f "$(deb)" Package)" = "gleanvolt-plugin-fixture" ]
  [ "$(dpkg-deb -f "$(deb)" Version)" = "1.2.3" ]
  rec="$(dpkg-deb -f "$(deb)" Recommends)"
  [[ "$rec" == *gleanvolt* ]]
  [[ "$rec" == *avahi-daemon* ]]
  # nfpm's deb has no License control field, so the licence travels as the Debian copyright file.
  [ -z "$(dpkg-deb -f "$(deb)" License)" ]
  dpkg-deb --fsys-tarfile "$(deb)" | tar -xOf - ./usr/share/doc/gleanvolt-plugin-fixture/copyright | grep -q "MIT License"
}

# A SemVer prerelease's first hyphen becomes a tilde, so dpkg sorts 1.2.3-rc1 below 1.2.3 rather than reading
# "rc1" as a Debian revision that outranks it. The file name follows the Debian version.
@test "prerelease_hyphen_becomes_tilde" {
  run build --version 1.2.3-rc.1-x
  [ "$status" -eq 0 ]
  f="$WORK/out/gleanvolt-plugin-fixture_1.2.3~rc.1-x_amd64.deb"
  [[ "$output" == *"$f" ]]
  [ -f "$f" ]
  [ "$(dpkg-deb -f "$f" Version)" = "1.2.3~rc.1-x" ]
  dpkg --compare-versions "1.2.3~rc.1-x" lt "1.2.3"
}

@test "dev_version_keeps_tilde" {
  VERSION="1.2.3~dev" run build
  [ "$status" -eq 0 ]
  VERSION="1.2.3~dev"
  [ "$(dpkg-deb -f "$(deb)" Version)" = "1.2.3~dev" ]
}

@test "charger_deb_provides_and_conflicts" {
  KIND=charger run build
  [ "$status" -eq 0 ]
  for f in Provides Conflicts Replaces; do
    [ "$(dpkg-deb -f "$(deb)" $f)" = "gleanvolt-charger-plugin" ]
  done
}

@test "inverter_deb_provides_and_conflicts" {
  KIND=inverter run build
  [ "$status" -eq 0 ]
  for f in Provides Conflicts Replaces; do
    [ "$(dpkg-deb -f "$(deb)" $f)" = "gleanvolt-inverter-plugin" ]
  done
  [[ "$(dpkg-deb -f "$(deb)" Description)" == *"Inverter plugin for Gleanvolt"* ]]
}

# The inverter plugins are named for what they drive, beside the charger plugins of the same make: solax-inverter.
@test "hyphenated_name_builds" {
  run "$REPO_ROOT/packaging/build-deb.sh" --publish-dir "$WORK/publish" --name solax-inverter --project Fixture \
    --version 1.0.0 --arch amd64 --port 8107 --kind inverter \
    --docs-dir "$REPO_ROOT/tests/fixture/docs" --out "$WORK/out"
  [ "$status" -eq 0 ]
  f="$WORK/out/gleanvolt-plugin-solax-inverter_1.0.0_amd64.deb"
  [ -f "$f" ]
  [ "$(dpkg-deb -f "$f" Package)" = "gleanvolt-plugin-solax-inverter" ]
  dpkg-deb -c "$f" | grep -q "gleanvolt-plugin-solax-inverter.service"
}

# The package name is also its system user and group, and groupadd refuses a name over 32 characters: such a
# package would build, then fail to install. huawei-inverter makes exactly 32.
@test "longest_name_that_installs_builds" {
  run "$REPO_ROOT/packaging/build-deb.sh" --publish-dir "$WORK/publish" --name huawei-inverter --project Fixture \
    --version 1.0.0 --arch amd64 --port 8108 --kind inverter \
    --docs-dir "$REPO_ROOT/tests/fixture/docs" --out "$WORK/out"
  [ "$status" -eq 0 ]
}

@test "name_too_long_for_its_account_is_refused" {
  run "$REPO_ROOT/packaging/build-deb.sh" --publish-dir "$WORK/publish" --name fixture-inverter --project Fixture \
    --version 1.0.0 --arch amd64 --port 8124 --kind inverter \
    --docs-dir "$REPO_ROOT/tests/fixture/docs" --out "$WORK/out"
  [ "$status" -eq 2 ]
  [[ "$output" == *"gleanvolt-plugin-fixture-inverter"*"32"* ]]
  [ -z "$(ls "$WORK/out")" ]
}

@test "feed_deb_has_no_conflicts" {
  KIND=feed run build
  [ "$status" -eq 0 ]
  [ -z "$(dpkg-deb -f "$(deb)" Provides)" ]
  [ -z "$(dpkg-deb -f "$(deb)" Conflicts)" ]
  [ -z "$(dpkg-deb -f "$(deb)" Replaces)" ]
}

@test "contents_paths" {
  run build
  [ "$status" -eq 0 ]
  list="$(dpkg-deb -c "$(deb)")"
  for p in \
    ./opt/gleanvolt-plugin-fixture/Gleanvolt.Plugin.Fixture \
    ./usr/lib/systemd/system/gleanvolt-plugin-fixture.service \
    ./etc/gleanvolt-plugin-fixture/plugin.env \
    ./usr/share/doc/gleanvolt-plugin-fixture/LICENSE \
    ./usr/share/doc/gleanvolt-plugin-fixture/THIRD-PARTY-NOTICES.md \
    ./usr/share/doc/gleanvolt-plugin-fixture/README.md; do
    echo "$list" | grep -q " $p\$" || { echo "missing $p"; echo "$list"; false; }
  done
}

@test "unit_rendered" {
  run build
  [ "$status" -eq 0 ]
  unit="$(dpkg-deb --fsys-tarfile "$(deb)" | tar -xOf - ./usr/lib/systemd/system/gleanvolt-plugin-fixture.service)"
  for l in \
    "ExecStart=/opt/gleanvolt-plugin-fixture/Gleanvolt.Plugin.Fixture" \
    "Environment=Urls=http://0.0.0.0:8123" \
    "Environment=DataDirectory=/var/lib/gleanvolt-plugin-fixture" \
    "User=gleanvolt-plugin-fixture" \
    "ReadWritePaths=/var/lib/gleanvolt-plugin-fixture" \
    "Type=simple" "SuccessExitStatus=143"; do
    echo "$unit" | grep -qxF "$l" || { echo "missing $l"; false; }
  done
  ! echo "$unit" | grep -qF '${'
  [ "$(echo "$unit" | grep -n '^EnvironmentFile=-/etc/.*page-url.env' | cut -d: -f1)" -lt "$(echo "$unit" | grep -n '^EnvironmentFile=-/etc/.*plugin.env' | cut -d: -f1)" ]
  envline=$(echo "$unit" | grep -n '^EnvironmentFile=-/etc/.*/plugin.env' | cut -d: -f1)
  lastenv=$(echo "$unit" | grep -n '^Environment=' | tail -n1 | cut -d: -f1)
  [ -n "$envline" ] && [ "$envline" -gt "$lastenv" ]
}
