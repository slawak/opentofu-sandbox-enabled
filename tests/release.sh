#!/usr/bin/env bash
# Test the shipped bytes, from a different directory on a native Linux runner.
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export OUT_DIR="$work/provider bundle"
mkdir "$OUT_DIR"
arch=${TARGET_ARCH:?set TARGET_ARCH to amd64 or arm64}
tar -C "$OUT_DIR" -xzf "dist/providers-linux-$arch.tar.gz"
"$OUT_DIR/configure.sh"

# Compare bytes with the full bundle so the CLI smoke tests below cover both.
jq -er '.[] | [.source, .version] | @tsv' "$OUT_DIR/providers.json" > "$work/list"
while IFS=$'\t' read -r source version; do
  name=${source##*/}
  binary="terraform-provider-$name"
  one="$work/single $name"
  mkdir "$one"
  tar -C "$one" -xzf "dist/${binary}_${version}_linux_${arch}.tar.gz"
  binaries=("$one"/terraform-provider-*)
  notices=("$one"/notices/*)
  [[ ${#binaries[@]} == 1 && ${#notices[@]} == 2 && ! -e $one/.terraformrc ]]
  cmp "$one/$binary" "$OUT_DIR/$binary"
  cmp "$one/notices/Go-LICENSE" "$OUT_DIR/notices/Go-LICENSE"
  diff -r "$one/notices/$name" "$OUT_DIR/notices/$name"
  jq -es --arg source "$source" '.[1] == (.[0] | map(select(.source == $source)))' \
    "$OUT_DIR/providers.json" "$one/providers.json" >/dev/null
  awk -F/ -v name="$name" '$NF == name' "$OUT_DIR/sources.txt" | cmp - "$one/sources.txt"
  "$one/configure.sh"
  awk -F'"' '/^    "/ { print $2 }' "$one/.terraformrc" | cmp - "$one/sources.txt"
done < "$work/list"

# Checksums from the publishers' signed 1.11.5 and 1.12.2 release manifests.
case "$arch" in
  amd64)
    tofu_sha=901121681e751574d739de5208cad059eddf9bd739b575745cf9e3c961b28a13
    terraform_sha=1eaed12ca41fcfe094da3d76a7e9aa0639ad3409c43be0103ee9f5a1ff4b7437 ;;
  arm64)
    tofu_sha=1b79f8fe3cbf7ac0540507bb6bd0ecab1675c78393bbf492867eaabb79840eec
    terraform_sha=f8a0347dc5e68e6d60a9fa2db361762e7943ed084a773f28a981d988ceb6fdc9 ;;
  *) exit 2 ;;
esac
install_cli() {
  local cli=$1 url=$2 sha=$3
  curl -fsSL --retry 3 "$url" -o "$work/$cli.zip"
  printf '%s  %s\n' "$sha" "$work/$cli.zip" | sha256sum --check
  unzip -q "$work/$cli.zip" "$cli" -d "$work"
}
install_cli tofu "https://github.com/opentofu/opentofu/releases/download/v1.11.5/tofu_1.11.5_linux_$arch.zip" "$tofu_sha"
install_cli terraform "https://releases.hashicorp.com/terraform/1.12.2/terraform_1.12.2_linux_$arch.zip" "$terraform_sha"
export PATH="$work:$PATH"
./tests/smoke.sh tofu
./tests/smoke.sh terraform
