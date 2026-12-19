#!/usr/bin/env bash
# Install a GitHub release and print the absolute TF_CLI_CONFIG_FILE path.
set -euo pipefail
unset CDPATH
umask 077

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
(( $# <= 1 )) || die "usage: [RELEASE_TAG=tag] $0 [empty-directory]"
[[ $(uname -s) == Linux ]] || die 'only Linux is supported'
case $(uname -m) in
  x86_64|amd64) arch=amd64 ;;
  aarch64|arm64) arch=arm64 ;;
  *) die "unsupported architecture: $(uname -m)" ;;
esac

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
archive="providers-linux-$arch.tar.gz"
for file in SHA256SUMS "$archive"; do
  curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
    -o "$work/$file" "$base/$file"
done

# Accept exactly one checksum, and never pass other paths from the manifest to sha256sum.
awk -v file="$archive" '
  $2 == file || $2 == "*" file { print $1 "  " file; count++ }
  END { if (count != 1) exit 1 }
' "$work/SHA256SUMS" | (cd "$work" && sha256sum --check --status) \
  || die "missing, ambiguous or incorrect checksum for $archive"

if (( $# == 0 )); then
  dest=$(mktemp -d "$tmp/tf-providers.XXXXXXXX")
fi
tar --no-same-owner --no-same-permissions --keep-old-files -xzf "$work/$archive" -C "$dest"
(cd -- "$dest" && ./configure.sh)
