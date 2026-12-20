#!/usr/bin/env bash
# Builds the Linux x64 desktop app into a portable tar.gz bundle:
#   tooling/build-desktop-linux.sh [--out dist] [--entry <dart file>] [--build-name <x.y.z>] [--build-number <code>] [--flutter <bin>] [--dry-run]
#
# --entry builds another entry point and names the archive with -entry; the shipped build omits --entry.
# Each build passes --build-name, --build-number, and --dart-define=DSH_APP_VERSION=<name>+<code>
# (UTC+8 build minute from tooling/build_number.py unless --build-number or a non-placeholder pubspec +N
# is set) so AppInfo.version matches the build and LocalHost upgrades ~/.dsh-go/host automatically.
# The archive packages the release bundle plus data/node/node (Node 22 LTS, linux-x64, the host's runtime)
# and Freedesktop launcher integration files (dsh-go.desktop, install-linux.sh).
set -euo pipefail

# https://nodejs.org/dist/v22.24.0/SHASUMS256.txt
readonly NODE_VERSION="22.24.0"
readonly NODE_ARCHIVE="node-v${NODE_VERSION}-linux-x64.tar.xz"
readonly NODE_URL="https://nodejs.org/dist/v${NODE_VERSION}/${NODE_ARCHIVE}"
readonly NODE_SHA256="d97f6cf3dcda8aac8401ffc168b0e6b6debb387a10816752e40e4bc88de33fa2"

ROOT=$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
APP="$ROOT/app"
RELEASE_DIR="$APP/build/linux/x64/release/bundle"

usage() { sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { printf 'build-desktop-linux: %s\n' "$*" >&2; exit 1; }

out_dir="$ROOT/dist"
entry=""
build_name=""
build_number=""
flutter_bin="${FLUTTER_BIN:-flutter}"
dry_run=0

while (($#)); do
  case "$1" in
    --out)
      (($# >= 2)) || die "--out needs a value"
      out_dir="$2"; shift 2 ;;
    --out=*)
      out_dir="${1#*=}"; shift ;;
    --entry)
      (($# >= 2)) || die "--entry needs a value"
      entry="$2"; shift 2 ;;
    --entry=*)
      entry="${1#*=}"; shift ;;
    --build-name)
      (($# >= 2)) || die "--build-name needs a value"
      build_name="$2"; shift 2 ;;
    --build-name=*)
      build_name="${1#*=}"; shift ;;
    --build-number)
      (($# >= 2)) || die "--build-number needs a value"
      build_number="$2"; shift 2 ;;
    --build-number=*)
      build_number="${1#*=}"; shift ;;
    --flutter)
      (($# >= 2)) || die "--flutter needs a value"
      flutter_bin="$2"; shift 2 ;;
    --flutter=*)
      flutter_bin="${1#*=}"; shift ;;
    --dry-run)
      dry_run=1; shift ;;
    -h | --help)
      usage; exit 0 ;;
    *)
      usage >&2; die "unknown option: $1" ;;
  esac
done

pubspec_line=$(grep -m1 -E '^version:[[:space:]]*[^[:space:]+]+(\+[0-9]+)?' "$APP/pubspec.yaml" | tr -d '\r' || true)
[[ -n "$pubspec_line" ]] || die "version not found in app/pubspec.yaml"
pubspec_raw=$(printf '%s\n' "$pubspec_line" | sed -E 's/^version:[[:space:]]*([^[:space:]]+).*/\1/')
pubspec_name="${pubspec_raw%%+*}"
pubspec_build=""
if [[ "$pubspec_raw" == *+* ]]; then
  pubspec_build="${pubspec_raw#*+}"
fi

version="${build_name:-$pubspec_name}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] \
  || die "build name must be X.Y.Z or X.Y.Z-pre: $version"

if [[ -n "$build_number" ]]; then
  [[ "$build_number" =~ ^[0-9]+$ ]] || die "build number is a positive integer: $build_number"
  code=$((10#$build_number))
  ((code != 1)) || die "build number 1 is reserved for the pubspec placeholder; omit --build-number for automatic numbering"
  ((code >= 1 && code <= 2100000000)) || die "build number must be 2..2100000000: $build_number"
elif [[ -n "$pubspec_build" && "$pubspec_build" =~ ^[0-9]+$ ]] && ((10#$pubspec_build > 1)); then
  code=$((10#$pubspec_build))
  ((code <= 2100000000)) || die "pubspec build number exceeds 2100000000: $code"
else
  if command -v python3 >/dev/null 2>&1; then
    code=$(python3 "$ROOT/tooling/build_number.py")
  elif command -v python >/dev/null 2>&1; then
    code=$(python "$ROOT/tooling/build_number.py")
  else
    die "python3 is required to compute the build number (tooling/build_number.py)"
  fi
fi

app_version="${version}+${code}"
build_args=(
  build linux --release --no-pub
  --build-name "$version"
  --build-number "$code"
  "--dart-define=DSH_APP_VERSION=$app_version"
)
if [[ -n "$entry" ]]; then
  build_args+=(-t "$entry")
fi

if ((dry_run)); then
  printf '%s\n' "$flutter_bin ${build_args[*]}"
  exit 0
fi

host_os=$(uname -s)
host_arch=$(uname -m)
[[ "$host_os" == Linux && "$host_arch" == x86_64 ]] \
  || die "Linux x86_64 host required (got ${host_os}/${host_arch})"

for tool in "$flutter_bin" curl tar sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done

# Clean previous Release output so stale binaries, assets or cross-entry leftovers never leak into the bundle.
rm -rf "$RELEASE_DIR"

(
  cd "$APP"
  "$flutter_bin" pub get
  "$flutter_bin" "${build_args[@]}"
)

cache_dir="$ROOT/tooling/.node-cache"
mkdir -p "$cache_dir"
node_tarball="$cache_dir/$NODE_ARCHIVE"

work_dir=""
download_tmp=""
cleanup() {
  if [[ -n "$download_tmp" ]]; then
    rm -f "$download_tmp"
  fi
  if [[ -n "$work_dir" ]]; then
    rm -rf "$work_dir"
  fi
}
trap cleanup EXIT

if [[ ! -f "$node_tarball" ]]; then
  download_tmp=$(mktemp "$cache_dir/.${NODE_ARCHIVE}.tmp.XXXXXX")
  curl -fsSL --retry 3 --output "$download_tmp" "$NODE_URL"
  mv -f "$download_tmp" "$node_tarball"
  download_tmp=""
fi

actual_sha=$(sha256sum "$node_tarball" | awk '{print tolower($1)}')
if [[ "$actual_sha" != "$NODE_SHA256" ]]; then
  rm -f "$node_tarball"
  die "Node tarball hash $actual_sha is not the pinned $NODE_SHA256"
fi

entry_suffix=""
if [[ -n "$entry" ]]; then
  entry_suffix="-entry"
fi
bundle_name="dsh-go-linux-x64-${version}${entry_suffix}"

work_dir=$(mktemp -d "$cache_dir/work.XXXXXX")
extract_dir="$work_dir/extract"
stage_dir="$work_dir/$bundle_name"
mkdir -p "$extract_dir" "$stage_dir"

cp -a "$RELEASE_DIR/." "$stage_dir/"

tar -xJf "$node_tarball" -C "$extract_dir" "node-v${NODE_VERSION}-linux-x64/bin/node"
install -Dm755 "$extract_dir/node-v${NODE_VERSION}-linux-x64/bin/node" "$stage_dir/data/node/node"

install -Dm644 "$ROOT/tooling/desktop/dsh-go.desktop" "$stage_dir/dsh-go.desktop"
install -Dm755 "$ROOT/tooling/desktop/install-linux.sh" "$stage_dir/install-linux.sh"

forbidden=(
  "native_assets.json"
  "lib/native_assets.json"
  "data/flutter_assets/native_assets.json"
  "data/flutter_assets/kernel_blob.bin"
  "data/flutter_assets/isolate_snapshot_data"
  "data/flutter_assets/vm_snapshot_data"
)
for rel in "${forbidden[@]}"; do
  if [[ -e "$stage_dir/$rel" ]]; then
    die "unexpected non-release file in staged bundle: $rel"
  fi
done

required_files=(
  "dsh_go"
  "lib/libapp.so"
  "lib/libflutter_linux_gtk.so"
  "lib/libsqlite3.so"
  "lib/libwebrtc.so"
  "lib/libsherpa-onnx-c-api.so"
  "lib/libonnxruntime.so"
  "data/icudtl.dat"
  "data/node/node"
  "data/flutter_assets/NativeAssetsManifest.json"
  "data/flutter_assets/desktop/app_icon.png"
  "dsh-go.desktop"
  "install-linux.sh"
)
for rel in "${required_files[@]}"; do
  if [[ ! -f "$stage_dir/$rel" ]]; then
    die "missing required file in staged bundle: $rel"
  fi
done

required_execs=(
  "dsh_go"
  "data/node/node"
  "install-linux.sh"
)
for rel in "${required_execs[@]}"; do
  if [[ ! -x "$stage_dir/$rel" ]]; then
    die "required executable is not marked executable in staged bundle: $rel"
  fi
done

grep -Fq 'libsqlite3.so' "$stage_dir/data/flutter_assets/NativeAssetsManifest.json" \
  || die "data/flutter_assets/NativeAssetsManifest.json does not reference libsqlite3.so"

mkdir -p "$out_dir"
out_abs=$(CDPATH= cd "$out_dir" && pwd)
target="$out_abs/${bundle_name}.tar.gz"
rm -f "$target"
tar -czf "$target" -C "$work_dir" "$bundle_name"

printf 'version %s\n' "$app_version"
printf 'built %s\n' "$target"
