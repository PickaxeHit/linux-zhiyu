#!/bin/bash
# Build libzhiyu-camread.so from camread/ with the pinned Zig compiler.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
output=$(realpath -m "${1:?usage: build-camread.sh OUTPUT}")
target=aarch64-linux-gnu.2.28
case "$(uname -m)" in
    aarch64|x86_64) host="$(uname -m)-linux" ;;
    *) echo 'Unsupported Zig build host' >&2; exit 1 ;;
esac
zig="$(python3 scripts/deps.py path "zig-$host")/zig"
work=$(realpath -m "${CAMREAD_BUILD_DIR:-out/build/camread}")
mkdir -p "$work"
rm -rf "$work/source"
mkdir "$work/source"
cp -a camread/build.zig camread/src "$work/source/"
(
    cd "$work/source"
    export ZIG_GLOBAL_CACHE_DIR="$work/global-cache"
    export ZIG_LOCAL_CACHE_DIR="$work/cache"
    mkdir -p "$ZIG_GLOBAL_CACHE_DIR" "$ZIG_LOCAL_CACHE_DIR"
    "$zig" build -Dtarget="$target" -Dcpu=generic -Doptimize=ReleaseFast \
        --prefix "$work/install" --cache-dir "$ZIG_LOCAL_CACHE_DIR"
)
install -Dm755 "$work/install/lib/libzhiyu-camread.so" "$output"
if [[ $(uname -m) == aarch64 ]]; then
    strip --strip-unneeded "$output"
else
    aarch64-linux-gnu-strip --strip-unneeded "$output"
fi
headers=$(readelf -h "$output")
dynamic=$(readelf -d "$output")
[[ "$headers" == *AArch64* ]]
[[ "$dynamic" == *libzhiyu-camread.so* ]]
echo "Built $output"
