# Sandbox Providers

Linux AMD64 and ARM64 provider builds for OpenTofu and Terraform. If starting a
Unix socket fails with `listen unix … socket: operation not permitted`, the provider
falls back to TCP on `127.0.0.1`. The CLI and automatic mutual TLS stay unchanged.
Both processes need permission to use loopback.

[Setup and downloads](https://slawak.github.io/opentofu-sandbox-enabled/) ·
[All releases](https://github.com/slawak/opentofu-sandbox-enabled/releases) ·
[Agent guide](https://slawak.github.io/opentofu-sandbox-enabled/llms.txt) ·
[Release index](https://slawak.github.io/opentofu-sandbox-enabled/releases.json)

## Install in a new session

Check the versions in [the release manifest](https://github.com/slawak/opentofu-sandbox-enabled/releases/latest/download/providers.json)
against your project. Download the [installer](install.sh), review it, and run it
in Bash from your project directory. It selects the Linux architecture, verifies
the archive against the release's SHA256SUMS, and prints the path to the generated
config. You need curl, GNU tar and coreutils. No Go toolchain is required.

```bash
url=https://slawak.github.io/opentofu-sandbox-enabled/install.sh
setup=$(mktemp ./.provider-setup.XXXXXXXX) &&
curl -fsSL "$url" -o "$setup" &&
TF_CLI_CONFIG_FILE=$(bash "$setup") &&
rm -f -- "$setup" &&
export TF_CLI_CONFIG_FILE

terraform validate            # or tofu validate -no-tests for HPC
```

The installer uses a private temporary directory, falling back to the project’s
`.terraform` directory when no writable temporary directory exists. If temporary
storage is mounted `noexec`, pass an empty executable directory as the first
argument. For an older build, copy its exact tag from the releases list. This
example uses the [AzureRM 4.50.0 archive](https://github.com/slawak/opentofu-sandbox-enabled/releases/tag/archive-b6cdbc446621c320)
with Random 3.7.2, from a checkout of this repository.

```bash
TF_CLI_CONFIG_FILE=$(RELEASE_TAG=archive-b6cdbc446621c320 bash ./install.sh) &&
export TF_CLI_CONFIG_FILE
```

For manual installation, download [AMD64](https://github.com/slawak/opentofu-sandbox-enabled/releases/latest/download/providers-linux-amd64.tar.gz)
or [ARM64](https://github.com/slawak/opentofu-sandbox-enabled/releases/latest/download/providers-linux-arm64.tar.gz)
and [SHA256SUMS](https://github.com/slawak/opentofu-sandbox-enabled/releases/latest/download/SHA256SUMS).
Verify with `sha256sum --check --ignore-missing SHA256SUMS` in the download
directory. Extract into an empty folder and run its `configure.sh`. Export
the absolute path it prints as `TF_CLI_CONFIG_FILE`. Repeat after moving the folder.

## How updates work

[GitHub Actions](https://github.com/slawak/opentofu-sandbox-enabled/actions/workflows/providers.yml)
checks both sets of versions every Monday at 05:17 UTC and on build-related
changes to `main`. Published bundles are retained under separate tags.
The installer defaults to the latest HPC release. Select any other release
by tag. Each bundle contains the exact versions and source commits.

| Channel | Version selection | Publication |
| --- | --- | --- |
| HPC | [HPC's current dependency lock](https://github.com/slawak/hpc-azure/blob/main/infra/.terraform.lock.hcl) plus the other catalog pins | Default release |
| Upstream | Newest stable `vX.Y.Z` tag of each registered provider, including major versions | Opt-in prerelease |
| Custom | Exact requested versions plus remaining catalog pins | Opt-in prerelease with its own run ID |

The two automatic checks skip bundles already published for the same provider
commits and build scripts. A new locked provider needs a matching catalog entry.
Missing versions or moved catalog tags stop the build. No changes are written
to the HPC repository. A provider with an incompatible major version can still
start successfully, so check project compatibility before switching releases.

## Build a specific version

Maintainers can open [Build and release providers](https://github.com/slawak/opentofu-sandbox-enabled/actions/workflows/providers.yml),
choose **Run workflow** on `main`, and enter `azurerm=4.50.0,random=3.7.2`
in **versions**. A nonempty list overrides the channel choice. The workflow
builds a new custom release for both architectures, even if an earlier copy
exists. It never replaces an older release.

For local builds, use Bash, Git, jq, awk, Python 3 and a current Go toolchain
that satisfies the selected providers. AzureRM needs several GB of RAM and
scratch space. Run these commands from a clone of this repository.

```bash
mkdir -p dist
python3 scripts/upstream.py providers.json --versions azurerm=4.50.0,random=3.7.2 > dist/selected.json
PROVIDERS_FILE=dist/selected.json ./build-tcp-providers.sh
export TF_CLI_CONFIG_FILE="$PWD/dist/tf-providers/.terraformrc"
```

To select from a project's lock file instead, replace the `--versions` option
and its value with `--lock-file /path/to/.terraform.lock.hcl`. For the newest
stable versions, omit both options. With no arguments or environment overrides,
`./build-tcp-providers.sh` builds the checked-in [catalog](providers.json).

## Add a provider

Run one command and commit the updated `providers.json` after reviewing the diff.
The catalog drives compilation, weekly checks, CLI configuration and schema tests.

```bash
python3 scripts/upstream.py providers.json --add hashicorp/time=0.13.1 --write
```

For a third-party provider include `--repo owner/repository`. For an existing
entry use `--versions name=X.Y.Z --write`. Catalog providers need a unique type,
a public GitHub repository, stable `vX.Y.Z` tags, a root Go main package,
a root LICENSE and a supported HashiCorp go-plugin listener. Review the
provider's license before distributing binaries.

For one-off builds you can supply quoted `source|git-url|ref|package` arguments.
These replace the catalog. An omitted package defaults to `.`.

```bash
./build-tcp-providers.sh 'hashicorp/random|https://github.com/hashicorp/terraform-provider-random.git|v3.7.2|.'
```

## Verification and limitations

- The builder patches a disposable copy of the selected go-plugin sources,
  including vendored dependencies, and checks the linked module. To produce a
  relocatable archive, run `TARGET_ARCH=amd64 ./scripts/package.sh` or use
  `arm64`. Test it on a matching Linux host with `TARGET_ARCH=amd64 ./tests/release.sh`.
  The tests request every provider schema, check forced and fallback TCP
  handshakes, and run local-only plans with both CLIs.
- [OpenTofu](https://opentofu.org/docs/cli/config/config-file/) and
  [Terraform](https://developer.hashicorp.com/terraform/cli/config/config-file)
  development overrides bypass normal provider version and checksum checks.
  Use only trusted builds. Keep your lock file. Initialize backends, modules
  and non-overridden providers normally before enabling the overrides.
- If the listener starts but the CLI cannot connect, try `PLUGIN_FORCE_TCP=1`.
  Cloud API and registry access still depend on the sandbox's network policy.
  Restore the previous config or run `unset TF_CLI_CONFIG_FILE` when done.
- The HPC module uses Terraform-specific mock tests. Use `terraform test` to
  run those tests and `tofu validate -no-tests` to validate the module in OpenTofu.
