#!/bin/bash
# Build-time AUR dependencies only. Never copy these packages into BSP output.
set -euo pipefail
work=$(mktemp -d)
chmod 755 "$work"
trap 'rm -rf "$work"' EXIT
useradd -m -s /bin/bash zhiyu-aur
install -d -o zhiyu-aur -g zhiyu-aur "$work/packages"
: > /tmp/zhiyu-aur-sources.tsv
for name in qmic qrtr; do
    src="$work/$name"
    git clone --depth 1 "https://aur.archlinux.org/$name.git" "$src"
    commit=$(git -C "$src" rev-parse HEAD)
    # Preserve AUR version, release, sources and checksums.
    printf '\noptions+=(!debug)\n' >> "$src/PKGBUILD"
    chown -R zhiyu-aur:zhiyu-aur "$src"
    runuser -u zhiyu-aur -- env HOME=/home/zhiyu-aur PKGDEST="$work/packages" PKGEXT=.pkg.tar.zst bash -ec 'cd "$1"; makepkg --noconfirm --cleanbuild' _ "$src"
    shopt -s nullglob
    packages=("$work/packages/$name"-[0-9]*.pkg.tar.zst)
    if [[ ${#packages[@]} != 1 ]]; then
        printf 'Expected one runtime package for %s, got %s\n' "$name" "${#packages[@]}" >&2
        exit 1
    fi
    pacman -U --noconfirm "${packages[0]}"
    read -r installed version < <(pacman -Q "$name")
    [[ $installed == "$name" && -n $version ]]
    printf '%s\t%s\t%s\n' "$name" "$version" "$commit" >> /tmp/zhiyu-aur-sources.tsv
done
