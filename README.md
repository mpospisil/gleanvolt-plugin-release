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

A plugin repository's `.github/workflows/release.yml` reads its own `plugins.json` and the tag, then calls
`release.yml` here. The owner pushes the tag (`solax-v1.0.1`); the workflow never creates or moves one. A dispatch
with `dry-run` builds and checks everything and publishes nothing; it builds the branch it is dispatched on, and the
tag only names the plugin and version, so the tag need not exist yet.

A dispatch without `dry-run` builds the tag it names again. That only finishes when the tag's earlier run failed
before its Release existed: `gh release create` refuses a tag that already has one. If the Release exists, delete the
Release (not the tag) first, then re-run.

This is the caller in the owner's own plugin repositories (gleanvolt-chargers, gleanvolt-cars, gleanvolt-feeds),
which trust this repository and so call `@v1` with `secrets: inherit`. Any other repository should pin a commit and
pass only the two secrets; see "Secrets".

```yaml
name: Release

on:
  push:
    tags: ['*-v*']
  workflow_dispatch:
    inputs:
      tag:
        description: 'The plugin tag to build, e.g. solax-v1.0.1.'
        type: string
        required: true
      dry-run:
        description: 'Build and check everything, publish nothing.'
        type: boolean
        default: true

permissions:
  contents: read

jobs:
  plugin:
    runs-on: ubuntu-latest
    outputs:
      name: ${{ steps.plugin.outputs.name }}
      project: ${{ steps.plugin.outputs.project }}
      section: ${{ steps.plugin.outputs.section }}
      port: ${{ steps.plugin.outputs.port }}
      kind: ${{ steps.plugin.outputs.kind }}
      version: ${{ steps.plugin.outputs.version }}
    steps:
      - uses: actions/checkout@v4
      - name: Which plugin and which version
        id: plugin
        env:
          TAG: ${{ inputs.tag || github.ref_name }}
        run: |
          name="${TAG%%-v*}"
          version="${TAG#*-v}"
          row=$(jq -c --arg name "$name" '.[] | select(.name == $name)' plugins.json)
          if [ -z "$row" ]; then
            echo "::error::$TAG names no plugin in plugins.json"
            exit 1
          fi
          if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
            echo "::error::$TAG has no version after -v"
            exit 1
          fi
          {
            echo "name=$name"
            echo "version=$version"
            echo "project=$(jq -r .project <<< "$row")"
            echo "section=$(jq -r .section <<< "$row")"
            echo "port=$(jq -r .port <<< "$row")"
            echo "kind=$(jq -r .kind <<< "$row")"
          } >> "$GITHUB_OUTPUT"

  release:
    needs: plugin
    permissions:
      contents: write
      packages: write
      id-token: write
      attestations: write
    uses: mpospisil/gleanvolt-plugin-release/.github/workflows/release.yml@v1
    with:
      name: ${{ needs.plugin.outputs.name }}
      project: ${{ needs.plugin.outputs.project }}
      section: ${{ needs.plugin.outputs.section }}
      port: ${{ fromJSON(needs.plugin.outputs.port) }}
      kind: ${{ needs.plugin.outputs.kind }}
      version: ${{ needs.plugin.outputs.version }}
      dry-run: ${{ inputs.dry-run || false }}
      # A tag push builds the pushed tag (empty keeps the default), a real dispatch builds the tag it names, and a dry
      # run builds the branch it was started on: the tag only names the plugin and version, so it need not exist.
      source-ref: ${{ !inputs.dry-run && inputs.tag || '' }}
    secrets: inherit
```

`plugins.json` has one row per plugin: `{ "name": "solax", "project": "Solax", "section": "Solax", "port": 8098,
"kind": "charger", "winget": false }`. `winget` is read by the winget caller below.

### Inputs

| Input | Required | Default | Meaning |
| --- | --- | --- | --- |
| `name` | yes | | The plugin in lower case, words joined by hyphens (`solax-inverter`): its folder, package, image, service and tag prefix. |
| `project` | yes | | `Solax` for `<name>/src/Gleanvolt.Plugin.Solax/`; also the winget id suffix. |
| `section` | yes | | Its configuration section, the Dockerfile's `SECTION`. |
| `port` | yes | | The page's port (a number): image, systemd unit, smoke start. |
| `version` | yes | | From the tag. A hyphen (`1.1.0-rc1`) makes the Release a prerelease. |
| `kind` | yes | | `charger`, `inverter`, `car` or `feed`. One charger, one inverter and one car plugin at a time; feeds side by side. |
| `dry-run` | | `false` | Build and check everything; push no image, create no Release. |
| `winget-id-prefix` | | `MartinPospisil.Gleanvolt.Plugin.` | Followed by `project`, the winget id named in the notes. |
| `maintainer` | | `Martin Pospisil <mpospisil@users.noreply.github.com>` | The `.deb`'s Maintainer. |
| `homepage` | | the plugin repository | The `.deb`'s Homepage. |
| `license` | | `MIT` | The `.deb`'s licence. |
| `source-repository` | | the caller | The repository to build. Only for testing this workflow. |
| `source-ref` | | the caller's ref | The ref to build: the pushed tag, or a real dispatch's `tag`. A dry run leaves it empty and builds the dispatched branch. |
| `tools-ref` | | `v1` | The ref of this repository whose packaging scripts are used. Keep it at the tag you call. |

### Permissions

The calling job must grant `contents: write` (the Release), `packages: write` (the GHCR image), `id-token: write`
and `attestations: write` (build provenance). A called workflow can't hold more than its caller grants, and GitHub
checks this before the run starts, so a dry-run caller needs all four too.

### Secrets

The owner's own callers above pass them with `secrets: inherit`. A plugin repository that is not the owner's should
not hand its every secret to a workflow it does not control: pass the two by name, and call a full commit SHA rather
than the moving `@v1` (set `tools-ref` to the same SHA):

```yaml
    uses: mpospisil/gleanvolt-plugin-release/.github/workflows/release.yml@<commit sha> # v1.x.y
    with:
      # ... as above, plus:
      tools-ref: <commit sha>
    secrets:
      RELEASE_TAG_TOKEN: ${{ secrets.RELEASE_TAG_TOKEN }}
```

```yaml
    uses: mpospisil/gleanvolt-plugin-release/.github/workflows/winget.yml@<commit sha> # v1.x.y
    with:
      # ... as above
    secrets:
      WINGET_TOKEN: ${{ secrets.WINGET_TOKEN }}
```

| Secret | Needed by | Meaning |
| --- | --- | --- |
| `RELEASE_TAG_TOKEN` | `release.yml`, optional | A PAT with `contents: write` on the plugin repository. A Release created with `GITHUB_TOKEN` starts no other workflow, so without it the winget caller does not start; the run summary then gives the `gh workflow run winget.yml` command to dispatch it by hand. |
| `WINGET_TOKEN` | `winget.yml`, required | A classic PAT with `public_repo`, on the account that holds the fork of `microsoft/winget-pkgs` (the repository owner). |

### What it does

1. `test`: `dotnet test <name>/Gleanvolt.Plugin.<project>.slnx -c Release`.
2. `build`, one leg per runtime on its own OS (`win-x64` on windows-latest, `linux-x64` on ubuntu-latest,
   `linux-arm64` on ubuntu-24.04-arm): a self-contained publish (single-file on win-x64, see "winget"), the zip,
   then a smoke start of the binary from the unpacked zip (`packaging/smoke.sh`: no Gleanvolt reachable, GET / must
   answer 200). On `win-x64` it is started a second time the way winget starts it: through a symbolic link in a
   `Links` folder, from a third folder (gleanvolt#498; a plugin needs SDK 1.3.3-preview.9 or later to pass). Each zip holds one top-level folder named for the runtime only: `win-x64/`, `linux-x64/`,
   `linux-arm64/`. The Linux legs also build the `.deb` and install, remove and purge it on the runner
   (`packaging/deb-check.sh`).
3. `image`: `ghcr.io/<owner>/gleanvolt-plugin-<name>:<version>` for linux/amd64 and linux/arm64, after every leg
   passed. A dry run builds both and pushes nothing. The image is pushed before the release job runs, so a run that
   fails there leaves only `:<version>` pushed and `:latest` where it was; re-running pushes the same tag again.
4. `release` (not in a dry run): checks the five files by exact name, writes `SHA256SUMS`, attests every file and
   runs `gh release create <name>-v<version> --verify-tag` with the title `gleanvolt-plugin-<name> <version>`:
   - `gleanvolt-plugin-<name>-<version>-win-x64.zip`, `-linux-x64.zip`, `-linux-arm64.zip`
   - `gleanvolt-plugin-<name>_<debian version>_amd64.deb`, `_arm64.deb`
   - `SHA256SUMS`

   The `.deb`'s Debian version is the version with its first hyphen turned into a tilde (`1.1.0-rc1` becomes
   `1.1.0~rc1`), so dpkg sorts a prerelease below its release; a release's is the version unchanged. A dry run adds
   `~dev` (`1.0.1~dev`), which sorts below the release too.

   The notes name the image, the one-line install, the winget command, `<name>/README.md` and how to verify a
   download's attestation. The attestation is signed by this repository's workflow, so `gh attestation verify` needs
   `--signer-repo mpospisil/gleanvolt-plugin-release` beside `--repo <plugin repo>`.
5. `latest` (not in a dry run, not for a prerelease): once the Release exists, points `:latest` at `:<version>` with
   `docker buildx imagetools create`, so `:latest` never names a version that has no Release.

### The winget caller

`.github/workflows/winget.yml` in the plugin repository submits a released version to winget, for a plugin whose
`plugins.json` row has `"winget": true` (after its first manual submission, see "winget" below). The winget version is
the tag without `<name>-v`. This is the owner's own caller; another repository pins a commit and passes
`WINGET_TOKEN` by name (see "Secrets"):

```yaml
name: Publish to WinGet

on:
  release:
    types: [released]
  workflow_dispatch:
    inputs:
      tag:
        description: 'The release tag to submit, e.g. solax-v1.0.1.'
        type: string
        required: true

permissions:
  contents: read

jobs:
  plugin:
    runs-on: ubuntu-latest
    outputs:
      name: ${{ steps.plugin.outputs.name }}
      project: ${{ steps.plugin.outputs.project }}
      winget: ${{ steps.plugin.outputs.winget }}
    steps:
      - uses: actions/checkout@v4
      - id: plugin
        env:
          TAG: ${{ inputs.tag || github.event.release.tag_name }}
        run: |
          name="${TAG%%-v*}"
          row=$(jq -c --arg name "$name" '.[] | select(.name == $name)' plugins.json)
          [ -n "$row" ] || { echo "::error::$TAG names no plugin in plugins.json"; exit 1; }
          {
            echo "name=$name"
            echo "project=$(jq -r .project <<< "$row")"
            echo "winget=$(jq -r '.winget // false' <<< "$row")"
          } >> "$GITHUB_OUTPUT"
          if [ "$(jq -r '.winget // false' <<< "$row")" != "true" ]; then
            echo "$name is not on winget yet; nothing submitted." >> "$GITHUB_STEP_SUMMARY"
          fi

  winget:
    needs: plugin
    if: needs.plugin.outputs.winget == 'true'
    uses: mpospisil/gleanvolt-plugin-release/.github/workflows/winget.yml@v1
    with:
      name: ${{ needs.plugin.outputs.name }}
      project: ${{ needs.plugin.outputs.project }}
      tag: ${{ inputs.tag || github.event.release.tag_name }}
    secrets: inherit
```

### Releasing this repository

`publish.yml` runs on a tag `v<major>.<minor>.<patch>` and attaches `install.sh` and its `SHA256SUMS` to a Release,
which is what `releases/latest/download/install.sh` serves. Plugin repositories call `@v1`, a moving major tag that
no workflow touches. After the `v1.x.y` run is green, move it by hand:

```sh
git tag -f v1 v1.x.y
git push -f origin v1
```

A breaking change to an input makes `v2`.

## install.sh

One plugin's newest `.deb`, checked before it is installed. This repository's own Release carries `install.sh`, so
this installs `solax`:

```sh
curl -fsSL https://github.com/mpospisil/gleanvolt-plugin-release/releases/latest/download/install.sh | sudo sh -s solax
```

```
install.sh [--repo owner/repo] [--port N] [--force] NAME
```

- `NAME` is a built-in plugin: `solax`, `huawei`, `goe`, `shelly` (gleanvolt-chargers), `solax-inverter`,
  `huawei-inverter` (gleanvolt-inverters), `volkswagen`, `skoda`, `vwgroup` (gleanvolt-cars) or `openweather`,
  `spotovky`, `pvpc` (gleanvolt-feeds). It knows their repository, kind and port.
- `--repo owner/repo` takes releases from another repository. It is required for a plugin that is not built in;
  the port is then only checked when `--port` is given.
- `--port N` is the port to check, overriding the built-in one.
- `--force` skips the Docker and port checks below.

It runs as root on Debian, Ubuntu or Raspberry Pi OS (64-bit, systemd). It picks the first release tagged
`<name>-v<digit>…` that is not a prerelease (so `foo` never takes `foo-vision-v2`), reading up to ten pages of 100
releases, downloads the `.deb` for the machine's architecture, verifies it against
`SHA256SUMS` (a release from before the plugin had `.deb` packages is refused with a pointer to its README), and runs `apt-get install -y ./<file>`. Apt resolves the dependencies, and a plugin of the same kind
that is installed is replaced (the installer says so first). Running it again is the upgrade.

Before installing it refuses if:

- a Docker container `gleanvolt-plugin-<n>` is running for the same kind of plugin, including this plugin's own
  name (a feed or an unknown-kind plugin is blocked only by its own name). The refusal also says that on a Docker
  Gleanvolt the deploy scripts start that container again unless it is removed from `GLEANVOLT_PLUGINS` (and, for a
  charger, `EV_CHARGER_HOST` is cleared), and that the `.deb` plugin is accepted and set up again from scratch; or
- the plugin's port is already listening. This is skipped when `gleanvolt-plugin-<name>` is already installed,
  because its own service holds the port.

Environment (with sudo, pass it after it: `sudo PLUGIN_VERSION=1.0.2 sh -s solax`):

| Variable | Meaning |
| --- | --- |
| `PLUGIN_VERSION` | Install this version (pin, or roll back) and do not read the release list. A prerelease such as `1.1.0-rc1` is installed from its `1.1.0~rc1` `.deb`. |
| `PLUGIN_API_URL` | The release list to read, instead of `https://api.github.com/repos/<repo>/releases?per_page=100`. `&page=N` is appended. |
| `PLUGIN_BASE_URL` | Take `SHA256SUMS` and the `.deb` from here, instead of `https://github.com/<repo>/releases/download/<tag>`. |
| `PLUGIN_DRY_RUN=1` | Print the chosen tag, the `.deb` URL and the checks. Installs nothing and needs no root. |

## winget

`winget install MartinPospisil.Gleanvolt.Plugin.<Project>` needs the package to exist in
[microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs). The first version is a manual pull request; every
version after it is submitted by `winget.yml`.

### The first version is a manual pull request

`winget-releaser` only ever updates. Its first step checks that the package already exists and fails the run if it
does not. It then runs `komac update … --submit`, which copies the previous version's manifest forward with a new
URL, version and hash. So the shape of the package (a zip holding a portable exe, and which exe) is decided once, by
this submission, and every release inherits it.

That is why the zip's layout never carries the version. komac copies `NestedInstallerFiles` forward unchanged, so
the exe's path inside the zip must be the same in every release: the single top-level folder is named for the runtime
only, and `RelativeFilePath` is `win-x64\Gleanvolt.Plugin.<Project>.exe` for every version. And the win-x64 build is
single-file: `PortableCommandAlias` starts the exe through a `Links\gleanvolt-plugin-<name>.exe` shim, the .NET
apphost looks for its companion `.dll` next to the path it was started as, and a split exe+dll build fails there.
Gleanvolt's own win-x64 build does both for the same reasons.

Prerequisites:

| | |
| --- | --- |
| A fork of `microsoft/winget-pkgs` | on the account named by `fork-user` (the plugin repository's owner). `komac sync-fork` fails without it. |
| `WINGET_TOKEN` | a classic PAT with `public_repo` on that same account, as a secret of the plugin repository. Not `GITHUB_TOKEN`: the pull request is opened against another organisation's repository. |

### The manifests

Three files, for a released version. In them `<Project>` is `Solax`, `<name>` is `solax`, `<version>` is `1.0.1`
and `<repo>` is `mpospisil/gleanvolt-chargers`.

`MartinPospisil.Gleanvolt.Plugin.<Project>.yaml`:

```yaml
# yaml-language-server: $schema=https://aka.ms/winget-manifest.version.1.12.0.schema.json

PackageIdentifier: MartinPospisil.Gleanvolt.Plugin.<Project>
PackageVersion: <version>
DefaultLocale: en-US
ManifestType: version
ManifestVersion: 1.12.0
```

`MartinPospisil.Gleanvolt.Plugin.<Project>.installer.yaml`:

```yaml
# yaml-language-server: $schema=https://aka.ms/winget-manifest.installer.1.12.0.schema.json

PackageIdentifier: MartinPospisil.Gleanvolt.Plugin.<Project>
PackageVersion: <version>
# A self-contained zip, not an installer: it needs no .NET and has nothing to uninstall. WinGet installs it as a
# portable.
InstallerType: zip
NestedInstallerType: portable
ReleaseDate: '<yyyy-mm-dd>'
Installers:
- Architecture: x64
  NestedInstallerFiles:
  # The zip holds one top-level directory, win-x64, with the single-file exe inside it. No version in this path:
  # komac carries it forward unchanged to every later version.
  - RelativeFilePath: win-x64\Gleanvolt.Plugin.<Project>.exe
    PortableCommandAlias: gleanvolt-plugin-<name>
  InstallerUrl: https://github.com/<repo>/releases/download/<name>-v<version>/gleanvolt-plugin-<name>-<version>-win-x64.zip
  InstallerSha256: <SHA256, upper case>
ManifestType: installer
ManifestVersion: 1.12.0
```

`MartinPospisil.Gleanvolt.Plugin.<Project>.locale.en-US.yaml`:

```yaml
# yaml-language-server: $schema=https://aka.ms/winget-manifest.defaultLocale.1.12.0.schema.json

PackageIdentifier: MartinPospisil.Gleanvolt.Plugin.<Project>
PackageVersion: <version>
PackageLocale: en-US
Publisher: Martin Pospisil
PublisherUrl: https://github.com/mpospisil
PublisherSupportUrl: https://github.com/<repo>/issues
PackageName: Gleanvolt <Project> plugin
PackageUrl: https://github.com/<repo>
License: MIT
LicenseUrl: https://github.com/<repo>/blob/main/LICENSE
Copyright: Copyright (c) 2026 Martin Pospisil
CopyrightUrl: https://github.com/<repo>/blob/main/LICENSE
ShortDescription: <The SolaX EV charger> plugin for Gleanvolt, the locally hosted solar and EV charging controller.
Description: >-
  Connects Gleanvolt to <the device>. It runs in a terminal window, serves its own page on port <port>, finds
  Gleanvolt on the local network and waits to be accepted under Gleanvolt's Settings → Plugins. It keeps its settings
  in a data folder beside the program, wherever it is started from, or wherever --DataDirectory=<path> points.
Moniker: gleanvolt-plugin-<name>
Tags:
- ev-charger
- gleanvolt
- solar
ReleaseNotesUrl: https://github.com/<repo>/releases/tag/<name>-v<version>
ManifestType: defaultLocale
ManifestVersion: 1.12.0
```

winget-pkgs may ask for a `PrivacyUrl`, as it did for Gleanvolt, when the plugin stores or sends personal data (a
car account, for example).

### Submitting

1. Fill in the version-specific fields:

   | File | Field | Where it comes from |
   | --- | --- | --- |
   | all three | `PackageVersion` | the tag without `<name>-v` |
   | installer | `InstallerUrl` | the release asset's download URL |
   | installer | `InstallerSha256` | the release's own `SHA256SUMS`, upper-cased |
   | installer | `ReleaseDate` | the release's publication date, quoted |
   | locale | `ReleaseNotesUrl` | the release page |

   The hash is already published with every release:

   ```sh
   gh release download <name>-v<version> --repo <repo> --pattern SHA256SUMS
   grep win-x64 SHA256SUMS | cut -d' ' -f1 | tr 'a-f' 'A-F'
   ```

2. Copy the three files into your winget-pkgs fork at
   `manifests/m/MartinPospisil/Gleanvolt/Plugin/<Project>/<version>/`, and open a pull request against
   `microsoft/winget-pkgs`.
3. Validate first if you are on Windows: `winget validate --manifest manifests\m\MartinPospisil\Gleanvolt\Plugin\<Project>\<version>`.
   Elsewhere, the `$schema` lines let a YAML language server check them.
4. A Microsoft reviewer merges it. Automated validation installs the package on a clean machine, so an installer URL
   that 404s or a hash that does not match is rejected there.

Once it is merged, set `"winget": true` in the plugin's `plugins.json` row. From the next release on, the winget
caller submits each version. Don't edit a submitted version's manifest by hand; the action maintains the package.

## Development

CI runs shellcheck and actionlint, then `bats tests/`. Locally you need `bats`, `shellcheck`, `actionlint` and `nfpm`.

## Licence

MIT. See [LICENSE](LICENSE).
