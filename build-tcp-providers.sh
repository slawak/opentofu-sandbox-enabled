#!/usr/bin/env bash
# Build Linux providers that can use loopback TCP when Unix sockets are unavailable.
set -euo pipefail
unset CDPATH
export GOWORK=off

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  cat <<'HELP'
Usage: ./build-tcp-providers.sh ['source|git-url|ref|package' ...]
Without arguments, build AzureRM, Random, Null and Local from providers.json.
Arguments replace the defaults. The package is optional and defaults to ".".
PROVIDERS_FILE      alternative JSON catalog of source, repo, version and sha
TARGET_ARCH         amd64 (default) or arm64
OUT_DIR             output directory (default ./dist/tf-providers)
SANDBOX_PLUGIN_DIR  absolute path at runtime (default absolute OUT_DIR)
WORK_DIR            parent for temporary checkouts (default TMPDIR or /tmp)
HELP
  exit 0
fi

arch=${TARGET_ARCH:-amd64}
case "$arch" in amd64|arm64) ;; *) die "TARGET_ARCH must be amd64 or arm64" ;; esac
for tool in git go awk; do
  command -v "$tool" >/dev/null || die "missing tool: $tool"
done
go version >/dev/null 2>&1 || die "a working Go toolchain is required"

out=${OUT_DIR:-./dist/tf-providers}
parent=${WORK_DIR:-${TMPDIR:-/tmp}}
mkdir -p -- "$out" "$parent"
out=$(cd -- "$out" && pwd -P)
parent=$(cd -- "$parent" && pwd -P)
target=${SANDBOX_PLUGIN_DIR:-$out}
[[ $target == /* ]] || die 'SANDBOX_PLUGIN_DIR must be absolute'
case "$target" in
  *'"'*|*\\*|*'$'*|*[[:cntrl:]]*) die "unsupported character in plugin path" ;;
esac
[[ ! -d $out/.terraformrc ]] || die "$out/.terraformrc is a directory"
work=$(mktemp -d "$parent/tcp-providers.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
stage=$(mktemp -d "$out/.build.XXXXXXXX")
trap 'rm -rf -- "$work" "$stage"' EXIT

if (( $# == 0 )); then
  catalog=${PROVIDERS_FILE:-"$(dirname "$0")/providers.json"}
  command -v jq >/dev/null || die 'jq is required to read the provider catalog'
  jq -er '.[] |
    if (.sha | test("^[0-9a-f]{40}$")) and
       (.repo | test("^[a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+$")) and
       (.source | test("^[a-z0-9.-]+/[a-z0-9-]+$"))
    then "\(.source)|https://github.com/\(.repo).git|\(.sha)"
    else error("invalid provider pin") end' "$catalog" > "$work/specs"
  while IFS= read -r spec; do set -- "$@" "$spec"; done < "$work/specs"
  (( $# > 0 )) || die "empty catalog"
fi

# Patch only the Unix return in the two known serverListener signatures.
# Keep the upstream Windows branch, port selection, loopback bind and TLS.
patch_listener() {
  local file=$1
  awk '
    /^func serverListener\((unixSocketCfg UnixSocketConfig)?\) \(net\.Listener, error\) \{$/ { listener = 1 }
    /^}/ { listener = 0 }
    listener && /^[[:space:]]*return serverListener_unix\((unixSocketCfg)?\)$/ {
      print "\tif os.Getenv(\"PLUGIN_FORCE_TCP\") == \"1\" {"
      print "\t\treturn serverListener_tcp()"
      print "\t}"
      sub(/return /, "ln, err := ")
      print
      print "\tif err != nil {"
      print "\t\treturn serverListener_tcp()"
      print "\t}"
      print "\treturn ln, nil"
      count++
      next
    }
    { print }
    END { if (count != 1) exit 1 }
  ' "$file" > "$file.new" || die "unrecognized go-plugin listener in $file"
  mv "$file.new" "$file"
}

build_provider() (
  local name=$1 repo=$2 ref=$3 pkg=$4
  local plugin=github.com/hashicorp/go-plugin module version patched='' binary mode
  git init --quiet "$work/src-$name"
  cd "$work/src-$name"
  git fetch --quiet --depth=1 -- "$repo" "$ref"
  git checkout --quiet --detach FETCH_HEAD

  # AzureRM ships its dependency tree. Preserve exactly the vendored sources.
  if [[ -f vendor/$plugin/server.go ]]; then
    mode=vendor
    version=$(go list -mod=vendor -m -f '{{if not .Replace}}{{.Version}}{{end}}' "$plugin")
    [[ -n $version ]] || die "$name needs an unreplaced $plugin module"
    patch_listener "vendor/$plugin/server.go"
  else
    # Patch a private copy of the Go-selected module, never the module cache.
    mode="readonly"
    go mod download "$plugin"
    module=$(go list -mod=readonly -m -f '{{if not .Replace}}{{.Dir}}{{end}}' "$plugin")
    [[ -n $module && -f $module/server.go ]] || die "$name needs an unreplaced $plugin module"
    version=${module##*@}
    patched="../go-plugin-$version"
    if [[ ! -d $patched ]]; then
      cp -R "$module" "$patched"
      chmod -R u+w "$patched"
      patch_listener "$patched/server.go"
    fi
    go mod edit -replace="$plugin=$patched"
  fi
  printf '  %s at %s, go-plugin %s\n' "$name" "$(git rev-parse --short HEAD)" "$version"
  binary="$stage/terraform-provider-$name"
  CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -mod="$mode" -buildvcs=false \
    -trimpath -ldflags='-s -w' -o "$binary" "$pkg"
  [[ -x $binary ]] || die "$pkg must be a main package"
  go version -m "$binary" | awk -v plugin="$plugin" -v version="$version" -v path="${patched:-}" '
    $1 == "dep" && $2 == plugin && $3 == version { linked = 1 }
    $1 == "=>" && $2 == path { replaced = 1 }
    END { if (!linked || (path != "" && !replaced)) exit 1 }
  ' || die "$name did not link the patched go-plugin"
  if [[ -n ${NOTICES_DIR:-} ]]; then
    local notices="$NOTICES_DIR/$name" plugin_dir="${patched:-vendor/$plugin}"
    mkdir -p "$notices/go-plugin"
    cp LICENSE "$notices/"
    cp "$plugin_dir/LICENSE" "$plugin_dir/server.go" "$notices/go-plugin/"
    (cd "$stage" && go version -m "terraform-provider-$name") > "$notices/modules.txt"
    printf '%s at %s\nhttps://github.com/%s/tree/%s\n' "$repo" "$(git rev-parse HEAD)" \
      hashicorp/go-plugin "$version" > "$notices/SOURCES"
  fi
)

config="$stage/.terraformrc"
printf 'provider_installation {\n  dev_overrides {\n' > "$config"
address='^([a-z0-9.-]+(:[0-9]+)?/)?[a-z0-9][-a-z0-9]*/[a-z0-9][-a-z0-9]*$'
for spec in "$@"; do
  IFS='|' read -r source repo ref pkg extra <<< "$spec"
  [[ $source =~ $address && -n $repo && -n $ref && -z $extra ]] || die "expected source|git-url|ref|package"
  [[ $pkg != -* && $spec != *$'\n'* ]] || die "invalid provider specification"
  name=${source##*/}
  [[ ! -e $stage/terraform-provider-$name ]] || die "duplicate provider type: $name"
  [[ ! -d $out/terraform-provider-$name ]] || die "provider output for $name is a directory"
  printf 'Building %s for linux/%s\n' "$source" "$arch"
  build_provider "$name" "$repo" "$ref" "${pkg:-.}"
  # OpenTofu can also see registry.terraform.io entries in a Terraform lock file.
  case "$source" in
    */*/*) printf '    "%s" = "%s"\n' "$source" "$target" ;;
    *) printf '    "registry.terraform.io/%s" = "%s"\n' "$source" "$target"
       printf '    "registry.opentofu.org/%s" = "%s"\n' "$source" "$target" ;;
  esac >> "$config"
done
printf '  }\n  direct {}\n}\n' >> "$config"

# Publish only once every provider has built successfully.
mv "$stage"/terraform-provider-* "$out/"
mv "$config" "$out/.terraformrc"
printf 'Built providers in %s\nexport TF_CLI_CONFIG_FILE=%q\n' "$out" "$target/.terraformrc"
