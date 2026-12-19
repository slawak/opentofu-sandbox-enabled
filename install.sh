#!/usr/bin/env bash
# Install a GitHub release and print the absolute TF_CLI_CONFIG_FILE path.
set -euo pipefail
unset CDPATH
umask 077

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
(( $# <= 1 )) || die "usage: [RELEASE_TAG=tag] [PROVIDER=type] [PROVIDER_VERSION=x.y.z] $0 [empty-directory]"
[[ $(uname -s) == Linux ]] || die 'only Linux is supported'
case $(uname -m) in
  x86_64|amd64) arch=amd64 ;;
  aarch64|arm64) arch=arm64 ;;
  *) die "unsupported architecture: $(uname -m)" ;;
esac

if [[ -n ${PROVIDER:-} ]]; then
  [[ $PROVIDER =~ ^[a-z0-9][a-z0-9-]*$ ]] || die 'invalid provider type'
  pattern="^terraform-provider-${PROVIDER}_[0-9]+[.][0-9]+[.][0-9]+_linux_${arch}[.]tar[.]gz$"
else
  pattern="^providers-linux-${arch}[.]tar[.]gz$"
fi
if [[ -n ${PROVIDER_VERSION:-} ]]; then
  [[ -n ${PROVIDER:-} ]] || die 'PROVIDER_VERSION requires PROVIDER'
  [[ $PROVIDER_VERSION =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] || die 'expected PROVIDER_VERSION=x.y.z'
fi

base=https://github.com/slawak/opentofu-sandbox-enabled/releases
if [[ -n ${RELEASE_TAG:-} ]]; then
  [[ $RELEASE_TAG =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die 'invalid release tag'
  base="$base/download/$RELEASE_TAG"
else
  base="$base/latest/download"
fi

if (( $# )); then
  [[ -n $1 && ! -L $1 ]] || die 'invalid destination'
  mkdir -p -- "$1"
  dest=$(cd -- "$1" && pwd -P)
  shopt -s nullglob dotglob
  entries=("$dest"/*)
  (( ${#entries[@]} == 0 )) || die "destination must be empty: $dest"
fi

tmp=${TMPDIR:-/tmp}
# Some hosted workspaces have no /tmp. Keep the fallback under the project cache.
if [[ ! -d $tmp || ! -w $tmp ]]; then
  tmp="$PWD/.terraform"
  mkdir -p -- "$tmp"
fi
work=$(mktemp -d "$tmp/providers-download.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
download() {
  curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
    -o "$work/$1" "$base/$1"
}
download SHA256SUMS

# Require one exact asset. Older releases may only have full bundles.
entry=$(awk -v pattern="$pattern" '
  { sub(/^[*]/, "", $2) }
  $2 ~ pattern {
    if (NF != 2 || length($1) != 64 || $1 !~ /^[[:xdigit:]]+$/) exit 1
    print $1, $2
    count++
  }
  END { if (count != 1) exit 1 }
' "$work/SHA256SUMS") || die "missing, ambiguous or invalid checksum for ${PROVIDER:-bundle} on linux/$arch"
read -r digest archive <<< "$entry"
if [[ -n ${PROVIDER_VERSION:-} && $archive != "terraform-provider-${PROVIDER}_${PROVIDER_VERSION}_linux_${arch}.tar.gz" ]]; then
  die "expected $PROVIDER $PROVIDER_VERSION, found $archive"
fi
download "$archive"
printf '%s  %s\n' "$digest" "$archive" | (cd "$work" && sha256sum --check --status) \
  || die "incorrect checksum for $archive"

if (( $# == 0 )); then
  dest=$(mktemp -d "$tmp/tf-providers.XXXXXXXX")
fi
tar --no-same-owner --no-same-permissions --keep-old-files -xzf "$work/$archive" -C "$dest"
(cd -- "$dest" && ./configure.sh)
