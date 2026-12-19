#!/usr/bin/env bash
# Split an extracted release using its own catalog, binaries and notices.
set -euo pipefail
unset CDPATH
if [[ $# != 3 || ( $3 != amd64 && $3 != arm64 ) ]]; then
  echo "Usage: $0 EXTRACTED_BUNDLE OUTDIR amd64|arm64" >&2
  exit 2
fi
bundle=$(cd -- "$1" && pwd -P)
mkdir -p -- "$2"
out=$(cd -- "$2" && pwd -P)
arch=$3
work=$(mktemp -d "$out/.split.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

# These fields become file names. Reject unsafe paths and ambiguous binary names.
jq -er '
  if type != "array" or length == 0 or length != (unique_by(.source | split("/")[-1]) | length)
  then error("expected a nonempty catalog with unique provider types") else .[] end |
  if (.source | test("^[a-z0-9][a-z0-9-]*/[a-z0-9][a-z0-9-]*\\z")) and
     (.version | test("^[0-9]+[.][0-9]+[.][0-9]+\\z"))
  then [.source, .version] | @tsv else error("invalid provider name or version") end
' "$bundle/providers.json" > "$work/list"

while IFS=$'\t' read -r source version; do
  name=${source##*/}
  binary="terraform-provider-$name"
  archive="${binary}_${version}_linux_${arch}.tar.gz"
  if [[ ! -x $bundle/$binary ]] || ! grep -q "GOARCH=$arch$" "$bundle/notices/$name/modules.txt"; then
    echo "Missing or incompatible $binary for linux/$arch" >&2
    exit 1
  fi
  jq --arg source "$source" 'map(select(.source == $source))' "$bundle/providers.json" > "$work/providers.json"
  awk -v src="$source" '$0 == src || $0 == "registry.terraform.io/" src ||
    $0 == "registry.opentofu.org/" src' "$bundle/sources.txt" > "$work/sources.txt"
  [[ -s $work/sources.txt ]] || { echo "Missing override for $source" >&2; exit 1; }

  # Include only the selected files, even if the bundle has already been configured.
  tar -czf "$work/$archive" -C "$bundle" "$binary" "notices/$name" notices/Go-LICENSE configure.sh \
    -C "$work" providers.json sources.txt
done < "$work/list"
mv "$work"/*.tar.gz "$out/"
