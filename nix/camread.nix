{ pkgs, sources }:
let
  inherit (pkgs) lib;
  buildPkgs = pkgs.buildPackages;
  compilerSource = sources."zig-${buildPkgs.stdenv.hostPlatform.system}";
  compiler =
    buildPkgs.runCommand "zig-${compilerSource.version}"
      {
        nativeBuildInputs = [ buildPkgs.xz ];
      }
      ''
        mkdir -p "$out"
        tar -xJf ${compilerSource.src} -C "$out" --strip-components=1
      '';
in
{
  zhiyu-camerad = pkgs.stdenv.mkDerivation {
    pname = "zhiyu-camerad";
    version = "1.0.0";
    src = lib.fileset.toSource {
      root = ../camread;
      fileset = lib.fileset.unions [
        ../camread/build.zig
        ../camread/src
        ../camread/zhiyu-camread.conf
        ../camread/99-zhiyu-camread.rules
        ../camread/zhiyu-cam
      ];
    };
    nativeBuildInputs = [ buildPkgs.patchelf ];
    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR/zig-home"
      export XDG_CACHE_HOME="$TMPDIR/zig-xdg-cache"
      export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global-cache"
      export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-cache"
      mkdir -p "$HOME" "$XDG_CACHE_HOME" "$ZIG_GLOBAL_CACHE_DIR" "$ZIG_LOCAL_CACHE_DIR"
      ${compiler}/zig build -Dtarget=aarch64-linux-gnu.2.28 \
        -Dcpu=generic -Doptimize=ReleaseFast --prefix "$PWD/result" \
        --cache-dir "$ZIG_LOCAL_CACHE_DIR"
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      install -Dm755 result/lib/libzhiyu-camread.so "$out/lib/libzhiyu-camread.so"
      patchelf --set-rpath "${lib.getLib pkgs.glibc}/lib" "$out/lib/libzhiyu-camread.so"
      "$STRIP" --strip-unneeded "$out/lib/libzhiyu-camread.so"
      install -Dm644 zhiyu-camread.conf "$out/etc/zhiyu-camread.conf"
      install -Dm644 99-zhiyu-camread.rules "$out/lib/udev/rules.d/99-zhiyu-camread.rules"
      install -Dm755 zhiyu-cam "$out/bin/zhiyu-cam"
      substituteInPlace "$out/bin/zhiyu-cam" \
        --replace-fail '/usr/lib/libzhiyu-camread.so' "$out/lib/libzhiyu-camread.so"
      runHook postInstall
    '';
    meta = {
      description = "V4L2 single-plane bridge, media0 router and IFE980 3A/CDAF preload library for zhiyu";
      platforms = [ "aarch64-linux" ];
      license = lib.licenses.gpl2Plus;
    };
  };
}
