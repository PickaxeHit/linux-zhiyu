#!/bin/bash
# Build only the BSP-owned runtime packages and build-only tools for this distro.
set -euo pipefail
cd "$(dirname "$0")/.."
build="$PWD/$BUILD_ROOT"
stage="$PWD/$STAGE_ROOT"
mkdir -p "$build" "$stage"
libdir=lib
case $DISTRO in debian) libdir=lib/aarch64-linux-gnu;; fedora) libdir=lib64;; esac
for n in zhiyu-qrtr sensh hexagonrpc qcom-va-driver qbootctl; do rm -rf "$build/$n" "$stage/$n"; done
if [[ $DISTRO == debian || $DISTRO == void ]]; then
    qmic=$(python3 scripts/deps.py path qmic)
    make -C "$qmic" -j"${JOBS:-1}"
    install -Dm755 "$qmic/qmic" "$build/tools/qmic"
    export PATH="$build/tools:$PATH"
fi
if [[ $DISTRO == void ]]; then
    qrtr=$(python3 scripts/deps.py path qrtr)
    meson setup "$build/zhiyu-qrtr" "$qrtr" --buildtype=release --prefix=/usr --libdir=lib
    meson compile -C "$build/zhiyu-qrtr" -j"${JOBS:-1}"
    DESTDIR="$stage/zhiyu-qrtr" meson install -C "$build/zhiyu-qrtr" --no-rebuild
    for license in "$qrtr"/LICENSE* "$qrtr"/COPYING*; do
        [[ -f "$license" ]] || continue
        install -Dm644 "$license" "$stage/zhiyu-qrtr/usr/share/licenses/zhiyu-qrtr/${license##*/}"
    done
    PKG_NAME=zhiyu-qrtr PKG_VERSION=1.2 PKG_LICENSE=BSD-3-Clause \
        PKG_DESC='Qualcomm QRTR IPC library and utilities' \
        scripts/emit-package.sh "$stage/zhiyu-qrtr" "$PACKAGE_OUT"
fi
sensh="$build/sensh-source"
rm -rf "$sensh"
mkdir -p "$sensh"
cp -R --preserve=mode "$(python3 scripts/deps.py path sensh)/." "$sensh/"
chmod u+w "$sensh" "$sensh/sensh.c"
patch -d "$sensh" -p1 --batch --forward < sensors/sensh-non-wakeup.patch
if [[ $DISTRO == void ]]; then
    qrtr_usr="$stage/zhiyu-qrtr/usr"
    export PKG_CONFIG_PATH="$qrtr_usr/lib/pkgconfig"
    export CFLAGS="-I$qrtr_usr/include" LDFLAGS="-L$qrtr_usr/lib"
fi
meson setup "$build/sensh" "$sensh" --buildtype=release --prefix=/usr --libdir="$libdir"
meson compile -C "$build/sensh" -j"${JOBS:-1}"
DESTDIR="$stage/sensh" meson install -C "$build/sensh" --no-rebuild
if [[ $DISTRO == void ]]; then unset PKG_CONFIG_PATH CFLAGS LDFLAGS; fi
install -Dm644 "$sensh/COPYING" "$stage/sensh/usr/share/licenses/sensh/COPYING"
bash scripts/stage-license-notices.sh "$stage/sensh" sensh
sensh_version=$(meson introspect "$build/sensh" --projectinfo | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')
arch_deps='glibc protobuf-c'
if [[ $DISTRO == arch ]]; then
    read -r qrtr_name qrtr_pkgver < <(pacman -Q qrtr)
    [[ $qrtr_name == qrtr && $qrtr_pkgver == *-* ]]
    # Depend on the exact upstream pkgver (including epoch, if any), not
    # the AUR packaging revision. Pacman permits pkgrel-only updates.
    qrtr_version=${qrtr_pkgver%-*}
    arch_deps+=" qrtr=$qrtr_version"
    echo "sensh requires qrtr=$qrtr_version (built with $qrtr_pkgver)"
fi
PKG_NAME=sensh PKG_VERSION="$sensh_version" PKG_LICENSE=GPL-3.0-or-later \
    PKG_DESC='Qualcomm Sensor Core diagnostic shell' PKG_XBPS_QRTR=1 \
    PKG_DEB_DEPENDS='libc6, libqrtr1, libprotobuf-c1' \
    PKG_ARCH_DEPENDS="$arch_deps" \
    scripts/emit-package.sh "$stage/sensh" "$PACKAGE_OUT"
case $DISTRO in
    fedora)
        hexagonrpc_source=$(python3 scripts/deps.py path hexagonrpc)
        meson setup "$BUILD_ROOT/hexagonrpc" "$hexagonrpc_source" \
            --buildtype=release --prefix=/usr --libdir=lib64
        meson compile -j "${JOBS:-$(nproc)}" -C "$BUILD_ROOT/hexagonrpc"
        hexagonrpc_stage="$PWD/$STAGE_ROOT/hexagonrpc"
        DESTDIR="$hexagonrpc_stage" meson install -C "$BUILD_ROOT/hexagonrpc" --no-rebuild
        install -d "$hexagonrpc_stage/usr/lib/systemd/system" \
            "$hexagonrpc_stage/usr/lib/sysusers.d" "$hexagonrpc_stage/usr/lib/tmpfiles.d"
        mv "$hexagonrpc_stage"/usr/lib64/systemd/system/hexagonrpcd-*.service \
            "$hexagonrpc_stage/usr/lib/systemd/system/"
        printf '%s\n' 'u fastrpc - "FastRPC" /var/lib/fastrpc' \
            > "$hexagonrpc_stage/usr/lib/sysusers.d/fastrpc.conf"
        printf '%s\n' 'd /usr/share/qcom/sensors/registry 0755 fastrpc fastrpc -' \
            > "$hexagonrpc_stage/usr/lib/tmpfiles.d/hexagonrpc.conf"
        license_dir="$hexagonrpc_stage/usr/share/licenses/hexagonrpc"
        install -Dm644 "$hexagonrpc_source/COPYING" "$license_dir/COPYING"
        install -m644 licenses/LGPL-3.0.txt "$license_dir/LGPL-3.0.txt"
        hexagonrpc_version=$(meson introspect "$BUILD_ROOT/hexagonrpc" --projectinfo |
            python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')
        PKG_NAME=hexagonrpc PKG_VERSION="$hexagonrpc_version" \
            PKG_DESC="Qualcomm Hexagon FastRPC daemon and libraries" \
            PKG_LICENSE='GPL-3.0-or-later AND LGPL-3.0-or-later' \
            scripts/emit-package.sh "$hexagonrpc_stage" "$PACKAGE_OUT"
        ;;
    void)
        hex=$(python3 scripts/deps.py path hexagonrpc)
        meson setup "$build/hexagonrpc" "$hex" --buildtype=release --prefix=/usr --libdir=lib
        meson compile -C "$build/hexagonrpc" -j"${JOBS:-1}"
        DESTDIR="$stage/hexagonrpc" meson install -C "$build/hexagonrpc" --no-rebuild
        rm -rf "$stage/hexagonrpc/usr/lib/systemd"
        for service in hexagonrpcd-adsp-rootpd hexagonrpcd-adsp-sensorspd; do
            install -Dm755 scripts/void/"$service.run" "$stage/hexagonrpc/etc/sv/$service/run"
        done
        install -Dm644 "$hex/COPYING" "$stage/hexagonrpc/usr/share/licenses/hexagonrpc/COPYING"
        install -m644 licenses/LGPL-3.0.txt "$stage/hexagonrpc/usr/share/licenses/hexagonrpc/"
        PKG_NAME=hexagonrpc PKG_VERSION=0.5.0 PKG_LICENSE='GPL-3.0-or-later AND LGPL-3.0-or-later' \
            PKG_DESC='Qualcomm Hexagon FastRPC daemon and libraries' \
            PKG_XBPS_DEPENDS='shadow>=0 runit>=0 kmod>=0 coreutils>=0' \
            scripts/emit-package.sh "$stage/hexagonrpc" "$PACKAGE_OUT"
        ;;
esac
if [[ $DISTRO == arch || $DISTRO == fedora || $DISTRO == void ]]; then
    va=$(python3 scripts/deps.py path qcom-va-driver)
    meson setup "$build/qcom-va-driver" "$va" --buildtype=release --prefix=/usr --libdir="$libdir" \
        -Dgpu_copy=enabled -Dcdsp_vpp=disabled -Dvulkan_vpp=disabled
    meson compile -C "$build/qcom-va-driver" -j"${JOBS:-1}"
    DESTDIR="$stage/qcom-va-driver" meson install -C "$build/qcom-va-driver" --no-rebuild
    # Upstream names the backend v4l2 and supplies the msm alias. Retain the
    # qcom alias used by existing Zhiyu desktop configurations as well.
    dri="$stage/qcom-va-driver/usr/$libdir/dri"
    test -f "$dri/v4l2_drv_video.so"
    test -f "$dri/msm_drv_video.so"
    if [[ ! -e "$dri/qcom_drv_video.so" && ! -L "$dri/qcom_drv_video.so" ]]; then
        ln -s v4l2_drv_video.so "$dri/qcom_drv_video.so"
    fi
    test -f "$dri/qcom_drv_video.so"
    for license in "$va"/LICENSE* "$va"/COPYING*; do
        [[ -f "$license" ]] || continue
        install -Dm644 "$license" "$stage/qcom-va-driver/usr/share/licenses/qcom-va-driver/${license##*/}"
    done
    PKG_NAME=qcom-va-driver PKG_VERSION=1.1.1 PKG_LICENSE=MIT \
        PKG_DESC='Qualcomm Iris V4L2 VA-API driver' \
        PKG_ARCH_DEPENDS='glibc gcc-libs libva libdrm mesa libglvnd' \
        scripts/emit-package.sh "$stage/qcom-va-driver" "$PACKAGE_OUT"
fi
if [[ $DISTRO == void ]]; then
    qboot=$(python3 scripts/deps.py path qbootctl)
    meson setup "$build/qbootctl" "$qboot" --buildtype=release --prefix=/usr --libdir=lib
    meson compile -C "$build/qbootctl" -j"${JOBS:-1}"
    DESTDIR="$stage/qbootctl" meson install -C "$build/qbootctl" --no-rebuild
    install -Dm644 "$qboot/LICENSE" "$stage/qbootctl/usr/share/licenses/qbootctl/LICENSE"
    test -x "$stage/qbootctl/usr/bin/qbootctl"
    PKG_NAME=qbootctl PKG_VERSION=0.0.20250324 PKG_LICENSE=GPL-3.0-or-later \
        PKG_DESC='Qualcomm boot slot controller' \
        scripts/emit-package.sh "$stage/qbootctl" "$PACKAGE_OUT"
fi

# QSlotGuard is built in each distribution container from the same source pin.
qsg_source=$(python3 scripts/deps.py path qslotguard)
qsg_stage="$stage/qslotguard"
rm -rf "$qsg_stage"
QSG_BUILD_DIR="$build/qslotguard" bash scripts/build-qsg.sh dynamic "$qsg_stage/usr/bin/qsg"
if [[ $DISTRO == void ]]; then
    for script in run finish; do
        install -Dm755 "$qsg_source/contrib/runit/qsg-mark-successful/$script" \
            "$qsg_stage/etc/sv/qsg-mark-successful/$script"
    done
else
    install -Dm644 "$qsg_source/contrib/systemd/qsg-mark-successful.service" \
        "$qsg_stage/usr/lib/systemd/system/qsg-mark-successful.service"
fi
qsg_version=$(python3 -c 'import json; print(json.load(open("deps/deps.json"))["qslotguard"]["tag"].removeprefix("v"))')
test "$(cat "$qsg_source/src/version.txt")" = "$qsg_version"
install -Dm644 "$qsg_source/LICENSE" "$qsg_stage/usr/share/licenses/qslotguard/LICENSE"
notice="$qsg_stage/usr/share/licenses/qslotguard/NOTICE.md"
mkdir -p "$(dirname "$notice")"
printf 'QSlotGuard\n\nSource: %s\nRevision: %s\n\nLicense: 0BSD\n' \
    "$(python3 scripts/deps.py url qslotguard)" "$(python3 scripts/deps.py rev qslotguard)" > "$notice"
PKG_NAME=qslotguard PKG_VERSION="$qsg_version" PKG_LICENSE=0BSD \
    PKG_URL=https://github.com/PickaxeHit/QSlotGuard \
    PKG_DESC='Qualcomm UFS A/B slot metadata inspection and maintenance' \
    PKG_DEB_DEPENDS=libc6 PKG_ARCH_DEPENDS=glibc \
    scripts/emit-package.sh "$qsg_stage" "$PACKAGE_OUT"
