#!/bin/bash
# Runs as container root only; installs packages into the ephemeral container.
set -euo pipefail
case ${DISTRO:?} in
    debian)
        export DEBIAN_FRONTEND=noninteractive
        apt-get update
        apt-get install -y --no-install-recommends bash coreutils findutils tar gzip xz-utils zstd binutils python3 util-linux ca-certificates dpkg-dev
        if [[ $BUILD_KERNEL == true && $BUILD_USERSPACE != true ]]; then
            apt-get install -y --no-install-recommends build-essential
        fi
        if [[ $BUILD_USERSPACE == true ]]; then
            apt-get install -y --no-install-recommends build-essential meson ninja-build git curl patch pkg-config \
                python3-jinja2 python3-ply python3-yaml python3-pip \
                libudev-dev libdrm-dev libevent-dev libyaml-dev libjpeg-dev libglib2.0-dev \
                qt6-base-dev libgl-dev libegl-dev libgles-dev libssl-dev libqrtr-dev libprotobuf-c-dev protobuf-c-compiler
        fi
        ;;
    arch)
        # Use only Arch Port repositories, never inherit ALARM repositories.
        test -f /usr/share/zhiyu/arch-port.key
        fingerprint=$(cat /usr/share/zhiyu/arch-port.fingerprint)
        cat > /etc/pacman.conf <<'CONF'
[options]
Architecture = auto
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 5
DisableSandbox

[core]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/$arch

[extra]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/$arch

[forge]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/$arch
CONF
        pacman-key --init
        pacman-key --populate archlinux
        pacman-key --add /usr/share/zhiyu/arch-port.key
        pacman-key --lsign-key "$fingerprint"
        pacman -Syu --noconfirm --needed bash coreutils findutils tar gzip xz zstd binutils python util-linux ca-certificates
        if [[ $BUILD_KERNEL == true && $BUILD_USERSPACE != true ]]; then
            pacman -S --noconfirm --needed gcc make
        fi
        if [[ $BUILD_USERSPACE == true ]]; then
            pacman -S --noconfirm --needed base-devel meson ninja git curl patch pkgconf qt6-tools \
                python-jinja python-ply python-yaml systemd-libs libdrm libevent libyaml \
                libjpeg-turbo glib2 qt6-base libglvnd mesa openssl protobuf-c libva json-c
            scripts/build-aur.sh
        fi
        ;;
    fedora)
        dnf -y --setopt=install_weak_deps=False install rpm-build redhat-rpm-config bash coreutils findutils tar gzip xz zstd binutils python3 util-linux ca-certificates
        if [[ $BUILD_KERNEL == true && $BUILD_USERSPACE != true ]]; then
            dnf -y --setopt=install_weak_deps=False install gcc make
        fi
        if [[ $BUILD_USERSPACE == true ]]; then
            dnf -y --setopt=install_weak_deps=False install gcc gcc-c++ make meson ninja-build git patch \
                python3-pyyaml python3-jinja2 python3-ply pkgconf-pkg-config \
                glib2-devel systemd-devel libdrm-devel libevent-devel libyaml-devel \
                libjpeg-turbo-devel qt6-qtbase-devel mesa-libEGL-devel mesa-libGL-devel mesa-libGLES-devel \
                openssl-devel libatomic curl qmic qrtr-devel protobuf-c-devel protobuf-c-compiler libva-devel mesa-libgbm-devel libglvnd-devel
        fi
        ;;
    void)
        [[ $(xbps-uhelper arch) == aarch64 ]] || { echo 'Void glibc aarch64 required' >&2; exit 1; }
        xbps-install -Suy xbps
        xbps-install -Suy
        xbps-install -y bash coreutils findutils tar gzip xz zstd binutils python3 util-linux ca-certificates git base-devel
        if [[ $BUILD_USERSPACE == true ]]; then
            xbps-install -y meson ninja curl patch pkg-config python3-Jinja2 python3-ply python3-yaml \
                eudev-libudev-devel libdrm-devel libevent-devel libyaml-devel libjpeg-turbo-devel \
                glib-devel qt6-base-devel libglvnd-devel libgbm-devel openssl-devel \
                gstreamer1-devel gst-plugins-base1-devel protobuf-c-devel libva-devel linux-headers
        fi
        ;;
    *) exit 2 ;;
esac
