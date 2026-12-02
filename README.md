# gleanvolt-plugin-release

Shared release tooling for Gleanvolt plugins: the small .NET programs that drive EV chargers, cars and data feeds.
It holds one reusable GitHub Actions release workflow, the `.deb` packaging, and an `install.sh`, so each plugin repo
does not have to carry its own copy.

## Plugin repo layout

A plugin repo that uses this workflow must follow this layout.

Each plugin is a folder `<name>/` containing:

- `src/Gleanvolt.Plugin.<Project>/`
- `Gleanvolt.Plugin.<Project>.slnx`

The repo root contains:

- `docker/Dockerfile`, taking the build args `PLUGIN`, `SECTION`, `PORT`, `VERSION` and `SOURCE_REVISION`
- `LICENSE`
- `THIRD-PARTY-NOTICES.md`
- `plugins.json`

The GHCR owner is the owner of the calling repo.

## Calling it

To be written.

## install.sh

To be written.

## winget

To be written.

## Development

CI runs shellcheck and actionlint, then `bats tests/`. Locally you need `bats`, `shellcheck`, `actionlint` and `nfpm`.

## Licence

MIT. See [LICENSE](LICENSE).
