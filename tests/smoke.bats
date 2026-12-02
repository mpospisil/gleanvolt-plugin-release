load helpers

setup() { WORK="$(mktemp -d)"; }
teardown() { rm -rf "$WORK"; }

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
