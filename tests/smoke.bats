load helpers

setup() { WORK="$(mktemp -d)"; }
teardown() {
  # A plugin left behind by a failed run must not hold its port for the next test.
  if [ -f "$WORK/pid" ]; then kill -9 "$(cat "$WORK/pid")" 2>/dev/null || true; fi
  rm -rf "$WORK"
}

@test "smoke_passes_on_fixture" {
  run "$REPO_ROOT/packaging/smoke.sh" "$REPO_ROOT/tests/fixture/Gleanvolt.Plugin.Fixture" 8124
  [ "$status" -eq 0 ]
}

@test "smoke_fails_on_dead_binary" {
  printf '#!/bin/sh\necho "exit 3" >&2\nexit 3\n' >"$WORK/dead"
  chmod +x "$WORK/dead"
  run "$REPO_ROOT/packaging/smoke.sh" "$WORK/dead" 8125
  [ "$status" -eq 1 ]
  [[ "$output" == *"exit 3"* ]]
}

# On Windows (Git Bash) the plugin is a native .exe, which cannot read /tmp/...: the data directory
# goes through `cygpath -w` when cygpath exists. A stand-in cygpath proves the converted path is passed.
@test "smoke_passes_data_directory_through_cygpath" {
  mkdir -p "$WORK/bin"
  printf '#!/bin/sh\n[ "$1" = -w ] && printf "%%s\\n" "C:\\\\fake\\\\data"\n' >"$WORK/bin/cygpath"
  chmod +x "$WORK/bin/cygpath"
  cat >"$WORK/plugin" <<SCRIPT
#!/bin/sh
printf '%s' "\$DataDirectory" >"$WORK/seen"
exec "$REPO_ROOT/tests/fixture/Gleanvolt.Plugin.Fixture"
SCRIPT
  chmod +x "$WORK/plugin"
  PATH="$WORK/bin:$PATH" run "$REPO_ROOT/packaging/smoke.sh" "$WORK/plugin" 8126
  [ "$status" -eq 0 ]
  [ "$(cat "$WORK/seen")" = 'C:\fake\data' ]
}

# A plugin that ignores SIGTERM must not hang the job: after about 10 s it gets SIGKILL.
@test "smoke_kills_a_plugin_that_ignores_sigterm" {
  cat >"$WORK/plugin" <<SCRIPT
#!/bin/sh
trap '' TERM
echo \$\$ >"$WORK/pid"
exec "$REPO_ROOT/tests/fixture/Gleanvolt.Plugin.Fixture"
SCRIPT
  chmod +x "$WORK/plugin"
  start=$SECONDS
  run timeout 40 "$REPO_ROOT/packaging/smoke.sh" "$WORK/plugin" 8127
  [ "$status" -eq 0 ]
  [[ "$output" == *"SIGKILL"* ]]
  [ $((SECONDS - start)) -lt 30 ]
  ! kill -0 "$(cat "$WORK/pid")" 2>/dev/null
}
