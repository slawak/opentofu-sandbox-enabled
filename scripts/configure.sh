#!/usr/bin/env bash
# Generate a local config after unpacking or moving a release.
set -euo pipefail
unset CDPATH
cd -- "$(dirname "$0")"
dir=$(pwd -P)
case "$dir" in
  *'"'*|*\\*|*'$'*|*[[:cntrl:]]*) echo 'Unsupported character in plugin path' >&2; exit 1 ;;
esac
tmp=$(mktemp .terraformrc.XXXXXXXX)
trap 'rm -f -- "$tmp"' EXIT
{
  printf 'provider_installation {\n  dev_overrides {\n'
  while IFS= read -r source; do
    [[ -x terraform-provider-${source##*/} ]] || { echo "Missing binary for $source" >&2; exit 1; }
    printf '    "%s" = "%s"\n' "$source" "$dir"
  done < sources.txt
  printf '  }\n  direct {}\n}\n'
} > "$tmp"
mv -f "$tmp" .terraformrc
printf '%s/.terraformrc\n' "$dir"
