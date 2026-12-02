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

One plugin's newest `.deb`, checked before it is installed. Each plugin release carries `install.sh`, so this
installs `solax`:

```sh
curl -fsSL https://github.com/mpospisil/gleanvolt-plugin-release/releases/latest/download/install.sh | sudo sh -s solax
```

```
install.sh [--repo owner/repo] [--port N] [--force] NAME
```

- `NAME` is a built-in plugin: `solax`, `huawei`, `goe`, `shelly` (gleanvolt-chargers), `volkswagen`, `skoda`,
  `vwgroup` (gleanvolt-cars) or `openweather` (gleanvolt-feeds). It knows their repository, kind and port.
- `--repo owner/repo` takes releases from another repository. It is required for a plugin that is not built in;
  the port is then only checked when `--port` is given.
- `--port N` is the port to check, overriding the built-in one.
- `--force` skips the Docker and port checks below.

It runs as root on Debian, Ubuntu or Raspberry Pi OS (64-bit, systemd). It picks the first release tagged
`<name>-v*` that is not a prerelease, downloads the `.deb` for the machine's architecture, verifies it against
`SHA256SUMS`, and runs `apt-get install -y ./<file>`. Apt resolves the dependencies, and a plugin of the same kind
that is installed is replaced (the installer says so first). Running it again is the upgrade.

Before installing it refuses if:

- a Docker container `gleanvolt-plugin-<n>` is running for the same kind of plugin, including this plugin's own
  name (a feed or an unknown-kind plugin is blocked only by its own name), or
- the plugin's port is already listening. This is skipped when `gleanvolt-plugin-<name>` is already installed,
  because its own service holds the port.

Environment (with sudo, pass it after it: `sudo PLUGIN_VERSION=1.0.2 sh -s solax`):

| Variable | Meaning |
| --- | --- |
| `PLUGIN_VERSION` | Install this version (pin, or roll back) and do not read the release list. |
| `PLUGIN_API_URL` | The release list to read, instead of `https://api.github.com/repos/<repo>/releases?per_page=100`. |
| `PLUGIN_BASE_URL` | Take `SHA256SUMS` and the `.deb` from here, instead of `https://github.com/<repo>/releases/download/<tag>`. |
| `PLUGIN_DRY_RUN=1` | Print the chosen tag, the `.deb` URL and the checks. Installs nothing and needs no root. |

## winget

To be written.

## Development

CI runs shellcheck and actionlint, then `bats tests/`. Locally you need `bats`, `shellcheck`, `actionlint` and `nfpm`.

## Licence

MIT. See [LICENSE](LICENSE).
