#!/usr/bin/env bash
# Build once, then package the full bundle and the same providers individually.
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."
catalog=${1:-providers.json}
arch=${TARGET_ARCH:-amd64}
case "$arch" in amd64|arm64) ;; *) echo 'Expected amd64 or arm64' >&2; exit 1 ;; esac
mkdir -p dist
dir=$(mktemp -d "$PWD/dist/package.XXXXXXXX")
trap 'rm -rf -- "$dir"' EXIT
cp "$catalog" "$dir/providers.json"
export TARGET_ARCH="$arch" OUT_DIR="$dir" PROVIDERS_FILE="$dir/providers.json" NOTICES_DIR="$dir/notices"
./build-tcp-providers.sh
cp "$(go env GOROOT)/LICENSE" "$NOTICES_DIR/Go-LICENSE"
cp scripts/configure.sh "$dir/"
awk -F'"' '/^    "/ { print $2 }' "$dir/.terraformrc" > "$dir/sources.txt"
test -s "$dir/sources.txt"
rm "$dir/.terraformrc"
# Never ship a temporary build path as an active development override.
tar -C "$dir" -czf "dist/providers-linux-$arch.tar.gz" .
./scripts/split.sh "$dir" dist "$arch"
