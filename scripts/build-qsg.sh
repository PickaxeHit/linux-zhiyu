#!/bin/bash
# Build QSlotGuard from the pinned source with a separately pinned Zig compiler.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
linkage=${1:?usage: build-qsg.sh dynamic|static OUTPUT}
output=$(realpath -m "${2:?output file required}")
case "$linkage" in
    dynamic) target=aarch64-linux-gnu.2.28 ;;
    static) target=aarch64-linux-musl ;;
    *) exit 2 ;;
esac
case "$(uname -m)" in
    aarch64|x86_64) host="$(uname -m)-linux" ;;
    *) echo 'Unsupported Zig build host' >&2; exit 1 ;;
esac
zig="$(python3 scripts/deps.py path "zig-$host")/zig"
source_dir=$(python3 scripts/deps.py path qslotguard)
work=$(realpath -m "${QSG_BUILD_DIR:-out/build/qsg/$linkage}")
mkdir -p "$work"
rm -rf "$work/source"
mkdir "$work/source"
cp -a "$source_dir/build.zig" "$source_dir/src" "$work/source/"
(
    cd "$work/source"
    export ZIG_GLOBAL_CACHE_DIR="$work/global-cache"
    export ZIG_LOCAL_CACHE_DIR="$work/cache"
    mkdir -p "$ZIG_GLOBAL_CACHE_DIR" "$ZIG_LOCAL_CACHE_DIR"
    "$zig" build -Dtarget="$target" -Dcpu=generic -Doptimize=safe \
        --prefix "$work/install" --cache-dir "$ZIG_LOCAL_CACHE_DIR"
)
install -Dm755 "$work/install/bin/qsg" "$output"
if [[ $(uname -m) == aarch64 ]]; then
    strip --strip-all "$output"
else
    aarch64-linux-gnu-strip --strip-all "$output"
fi
headers=$(readelf -h -l "$output")
dynamic=$(readelf -d "$output")
[[ "$headers" == *AArch64* ]]
case "$linkage" in
    dynamic) [[ "$headers" == *INTERP* && "$dynamic" == *NEEDED* ]] ;;
    static) [[ "$headers" != *INTERP* && "$dynamic" != *NEEDED* ]] ;;
esac
echo "Built $output ($linkage, source $(python3 scripts/deps.py rev qslotguard))"
