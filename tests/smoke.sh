#!/usr/bin/env bash
# Run against the full release, with no cloud account or state.
set -euo pipefail
unset CDPATH TF_CLI_ARGS TF_CLI_ARGS_plan TF_REATTACH_PROVIDERS TF_DATA_DIR TF_WORKSPACE
cli=${1:-tofu}
case "$cli" in tofu|terraform) ;; *) echo "usage: $0 [tofu|terraform]" >&2; exit 2 ;; esac
root=$(cd "$(dirname "$0")/.." && pwd -P)
providers=$(cd "${OUT_DIR:-$root/dist/tf-providers}" && pwd -P)
export TF_CLI_CONFIG_FILE="$providers/.terraformrc" CHECKPOINT_DISABLE=1
[[ -f $TF_CLI_CONFIG_FILE ]] || { echo "Missing $TF_CLI_CONFIG_FILE" >&2; exit 1; }

catalog="$providers/providers.json"
[[ -f $catalog ]] || catalog="$root/providers.json"
work=$(mktemp -d "${TMPDIR:-/tmp}/provider-test.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
# Exercise the same registry mix as a project with an existing Terraform lock file.
jq -r '.[] | select(.source == "hashicorp/azurerm" or .source == "hashicorp/random") |
  "provider \"registry.terraform.io/\(.source)\" {\n  version = \"\(.version)\"\n}"' \
  "$catalog" > .terraform.lock.hcl
cat > main.tf <<'HCL'
resource "random_integer" "sample" {
  min = 1
  max = 100
}

resource "null_resource" "sample" {
  triggers = { value = tostring(random_integer.sample.result) }
}

resource "local_file" "sample" {
  filename = "${path.module}/sample.txt"
  content  = tostring(random_integer.sample.result)
}
HCL

for mode in forced fallback; do
  if [[ $mode == forced ]]; then
    unset PLUGIN_UNIX_SOCKET_DIR
    export PLUGIN_FORCE_TCP=1
  else
    unset PLUGIN_FORCE_TCP
    # A missing socket directory forces the Unix setup to fail even on a normal host.
    export PLUGIN_UNIX_SOCKET_DIR="$PWD/missing"
  fi
  export TF_LOG=DEBUG TF_LOG_PATH="$PWD/$mode.log"
  # Request an AzureRM schema without configuring the provider or accessing Azure.
  printf 'terraform {\n  required_providers {\n    azurerm = { source = "hashicorp/azurerm" }\n  }\n}\n' > azure.tf
  "$cli" providers schema -json | jq -e '
    .provider_schemas | to_entries |
    any(.[]; (.key | endswith("/hashicorp/azurerm")) and
        (.value.resource_schemas.azurerm_resource_group != null))' > /dev/null
  rm azure.tf
  "$cli" plan -refresh=false -input=false -no-color > plan.txt
  grep -F 'Plan: 3 to add, 0 to change, 0 to destroy.' plan.txt
  for name in azurerm random null local; do
    if ! awk -v provider="terraform-provider-$name:" '
      index($0, provider) && /plugin address:/ && /network=tcp/ && /address=127\.0\.0\.1:/ { ok=1 }
      END { if (!ok) exit 1 }
    ' "$TF_LOG_PATH"; then
      echo "Missing loopback TCP handshake for $name ($mode)" >&2
      exit 1
    fi
  done
  printf '%s passed in %s mode\n' "$cli" "$mode"
done
