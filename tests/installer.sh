#!/usr/bin/env bash
set -euo pipefail
# Offline installer checks with a local stand-in for the two release downloads.
unset CDPATH RELEASE_TAG PROVIDER PROVIDER_VERSION ARCH OS
INSTALL=$(cd "$(dirname "$0")/.." && pwd -P)/install.sh
ROOT=$(mktemp -d)
trap 'rm -rf -- "$ROOT"' EXIT
cd "$ROOT"
export TMPDIR="$ROOT/tmpdir"
export FIXTURE="$ROOT/files"
export PATH="$ROOT/mock:$PATH"

mkdir -p "$ROOT/mock" "$FIXTURE" "$TMPDIR" "$ROOT/source"
cat > "$ROOT/mock/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == *"--proto =https --proto-redir =https"* ]]
while [[ $1 != -o ]]; do shift; done
target=$2 url=$3
[[ "$url" == "https://github.com/slawak/opentofu-sandbox-enabled/releases/$EXPECT/${target##*/}" ]]
echo "${target##*/}" >> "$FIXTURE/downloads"
cp "$FIXTURE/${target##*/}" "$target"
MOCK
cat > "$ROOT/mock/uname" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
 -s) echo "${OS:-Linux}" ;;
 -m) echo "${ARCH:-x86_64}" ;;
esac
MOCK
chmod +x "$ROOT/mock/"*
cp "${INSTALL%/*}/scripts/configure.sh" "$ROOT/source/"
touch "$ROOT/source/terraform-provider-azurerm" "$ROOT/source/terraform-provider-random"
chmod +x "$ROOT/source/"terraform-provider-*
for arch in arm64 amd64; do
 echo "$arch" >"$ROOT/source/providers.json"
 printf 'hashicorp/azurerm\nhashicorp/random\n' >"$ROOT/source/sources.txt"
 tar -C "$ROOT/source" -czf "$FIXTURE/providers-linux-$arch.tar.gz" .
 echo hashicorp/random >"$ROOT/source/sources.txt"
 tar -C "$ROOT/source" -czf "$FIXTURE/terraform-provider-random_3.9.1_linux_$arch.tar.gz" \
   configure.sh providers.json sources.txt terraform-provider-random
done
(cd "$FIXTURE"; sha256sum -- *.tar.gz >SHA256SUMS; cp SHA256SUMS good)
export EXPECT=latest/download
cfg=$(TMPDIR="$ROOT/missing" "$INSTALL")
[[ $cfg == "$ROOT"/.terraform/tf-providers.*/.terraformrc && -f $cfg ]]
echo "PASS missing temporary directory"
cfg=$("$INSTALL")
[[ "$cfg" = "$TMPDIR"/tf-providers.*/.terraformrc && -f "$cfg" && $(cat "${cfg%/*}/providers.json") = amd64 ]]
[[ $(stat --format=%a "${cfg%/*}") = 700 ]]
grep -q hashicorp/azurerm "$cfg"
echo "PASS default AMD64 path, permissions and config"
d=$(mktemp -d "$ROOT/dir with spaces.XXXXXXXX")
cfg=$(EXPECT=download/upstream-123.4 RELEASE_TAG=upstream-123.4 ARCH=aarch64 "$INSTALL" "$d")
[[ "$cfg" = "$d/.terraformrc" && $(cat "$d/providers.json") = arm64 ]]
echo "PASS tag, ARM64 and spaces"
: > "$FIXTURE/downloads"
cfg=$(PROVIDER=random "$INSTALL")
[[ $(cat "$FIXTURE/downloads") == $'SHA256SUMS\nterraform-provider-random_3.9.1_linux_amd64.tar.gz' ]]
[[ -x ${cfg%/*}/terraform-provider-random && ! -e ${cfg%/*}/terraform-provider-azurerm ]]
grep -q hashicorp/random "$cfg"
if grep -q hashicorp/azurerm "$cfg"; then exit 1; fi
cfg=$(EXPECT=download/upstream-123.4 RELEASE_TAG=upstream-123.4 ARCH=aarch64 \
  PROVIDER=random PROVIDER_VERSION=3.9.1 "$INSTALL")
[[ $(cat "${cfg%/*}/providers.json") == arm64 ]]
echo "PASS single-provider downloads and version check"
fail() {
  msg=$1; shift
  if "$@" >"$ROOT/stdout" 2>"$ROOT/stderr"; then echo "FAIL $msg" >&2; exit 1; fi
  [[ ! -s "$ROOT/stdout" ]]
  echo "PASS reject $msg"
}
fail nonempty "$INSTALL" "$d"
fail traversal env RELEASE_TAG='../foo' "$INSTALL"
fail extra "$INSTALL" a b
fail windows env OS=Windows "$INSTALL"
fail cpu env ARCH=foo "$INSTALL"
fail type env PROVIDER='../random' "$INSTALL"
fail version_without_type env PROVIDER_VERSION=3.9.1 "$INSTALL"
fail invalid_version env PROVIDER=random PROVIDER_VERSION='3.*' "$INSTALL"
: > "$FIXTURE/downloads"
fail wrong_version env PROVIDER=random PROVIDER_VERSION=3.7.2 "$INSTALL"
[[ $(cat "$FIXTURE/downloads") == SHA256SUMS ]]
grep '^.*  providers-linux-' "$FIXTURE/good" >"$FIXTURE/SHA256SUMS"
fail bundle_only_release env PROVIDER=random "$INSTALL"
cp "$FIXTURE/good" "$FIXTURE/SHA256SUMS"
sed -n 's/_3\.9\.1_/_3.9.2_/p' "$FIXTURE/good" >>"$FIXTURE/SHA256SUMS"
fail conflicting_versions env PROVIDER=random "$INSTALL"
cat "$FIXTURE/good" "$FIXTURE/good" >"$FIXTURE/SHA256SUMS"
fail duplicate "$INSTALL"
grep arm64 "$FIXTURE/good" >"$FIXTURE/SHA256SUMS"
fail missing "$INSTALL"
cp "$FIXTURE/good" "$FIXTURE/SHA256SUMS"
echo corrupt >>"$FIXTURE/terraform-provider-random_3.9.1_linux_amd64.tar.gz"
fail single_corruption env PROVIDER=random "$INSTALL"
echo corrupt >>"$FIXTURE/providers-linux-amd64.tar.gz"
fail corruption "$INSTALL"
[[ -z $(find "$TMPDIR" -name 'providers-download.*') ]]
echo 'PASS cleanup'
