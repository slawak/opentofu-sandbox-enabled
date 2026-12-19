# OpenTofu and Terraform providers for Linux sandboxes

Build providers that can start when the sandbox rejects Unix sockets with
`listen unix … socket: operation not permitted`. The binaries try a Unix socket
first and fall back to TCP on `127.0.0.1` if listener setup fails. Set
`PLUGIN_FORCE_TCP=1` at runtime to go straight to TCP.

The sandbox must allow the CLI and its child processes to listen and connect
on loopback. The patch leaves the CLI and automatic mutual TLS unchanged.

## Build and test

Use Bash, Git, awk and a Go toolchain that satisfies the selected providers
(Go 1.22.7 or newer for the defaults). The build needs access to Git and Go
module sources. Run these commands from the repository root.

```bash
./build-tcp-providers.sh
./tests/smoke.sh tofu          # or ./tests/smoke.sh terraform
```

By default the script builds static Linux amd64 binaries for
`hashicorp/random` v3.6.3, `hashicorp/null` v3.2.3 and `hashicorp/local` v2.5.2.
Each is pinned to its upstream commit. The smoke test needs a Linux runtime
matching the build and the chosen CLI on PATH. It runs two plans in a temporary
directory, checks all three TCP handshakes, and never applies changes. One run
forces TCP. The other sets a nonexistent socket directory to exercise fallback.

## Use the binaries

On the build machine, set the config path before changing to your project.

```bash
export TF_CLI_CONFIG_FILE="$PWD/dist/tf-providers/.terraformrc"
cd /path/to/your/project
tofu plan                     # or terraform plan
```

If a Unix listener can start but the CLI cannot connect to it, run
`PLUGIN_FORCE_TCP=1 tofu plan`. Unset `TF_CLI_CONFIG_FILE` when you finish.

To cross-compile for a separate Linux arm64 sandbox, set its final **absolute**
path at build time. Copy the entire output directory, including the hidden
`.terraformrc`, to that path.

```bash
TARGET_ARCH=arm64 OUT_DIR=dist/arm64 \
  SANDBOX_PLUGIN_DIR=/workspace/tf-providers ./build-tcp-providers.sh

# Inside the sandbox, from your project directory
TF_CLI_CONFIG_FILE=/workspace/tf-providers/.terraformrc tofu plan
```

## Choose providers

Each quoted argument specifies `source|git-url|ref|package`. Arguments replace
the default list. Use a remote URL or absolute Git repository path, a commit
SHA, tag or branch, and an optional Go main package (default `.`).

```bash
./build-tcp-providers.sh \
  'hashicorp/random|https://github.com/hashicorp/terraform-provider-random.git|v3.6.3|.' \
  'hashicorp/local|https://github.com/hashicorp/terraform-provider-local.git|v2.5.2'
```

Use the same source address as your project's `required_providers`. A two-part
address uses each CLI's default registry. Fully qualified addresses are supported.
Provider types must be unique because the executables share a directory.

The builder copies the Go-selected `github.com/hashicorp/go-plugin` module
into temporary storage, patches `serverListener`, and verifies that the binary
links that copy. It rejects existing module replacements and unfamiliar
listener signatures. Set `WORK_DIR` to choose where temporary checkouts live.
Use a dedicated `OUT_DIR` because the script replaces matching files there.

## Development use

- [OpenTofu](https://opentofu.org/docs/cli/config/config-file/) and
  [Terraform](https://developer.hashicorp.com/terraform/cli/config/config-file)
  development overrides bypass normal provider version and checksum checks.
  Build only trusted revisions and match the versions in your project.
- Keep your dependency lock file. Projects with backends, modules or other
  providers can still need `init`. Initialize those dependencies normally before
  enabling overrides. The smoke test needs no registry downloads or credentials.
- This changes provider startup only. Registry, backend and cloud API access
  still depend on the sandbox's network policy.
