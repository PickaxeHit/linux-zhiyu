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
  mkQsg =
    static:
    pkgs.stdenv.mkDerivation {
      pname = if static then "qslotguard-static" else "qslotguard";
      inherit (sources.qslotguard) src version;
      nativeBuildInputs = lib.optional (!static) buildPkgs.patchelf;
      dontPatchELF = static;
      buildPhase = ''
        runHook preBuild
        export HOME="$TMPDIR/zig-home"
        export XDG_CACHE_HOME="$TMPDIR/zig-xdg-cache"
        export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global-cache"
        export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-cache"
        mkdir -p "$HOME" "$XDG_CACHE_HOME" "$ZIG_GLOBAL_CACHE_DIR" "$ZIG_LOCAL_CACHE_DIR"
        ${compiler}/zig build -Dtarget=${
          if static then "aarch64-linux-musl" else "aarch64-linux-gnu.2.28"
        } \
          -Dcpu=generic -Doptimize=safe --prefix "$PWD/result" \
          --cache-dir "$TMPDIR/zig-cache" --global-cache-dir "$TMPDIR/zig-global-cache"
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        test "$(cat src/version.txt)" = ${sources.qslotguard.version}
        install -Dm755 result/bin/qsg "$out/bin/qsg"
        install -Dm644 LICENSE "$out/share/licenses/qslotguard/LICENSE"
        ${lib.optionalString (!static) ''
          patchelf --set-interpreter "$(cat ${pkgs.stdenv.cc}/nix-support/dynamic-linker)" \
            --set-rpath "${lib.getLib pkgs.glibc}/lib" "$out/bin/qsg"
          install -Dm644 contrib/systemd/qsg-mark-successful.service \
            "$out/lib/systemd/system/qsg-mark-successful.service"
          substituteInPlace "$out/lib/systemd/system/qsg-mark-successful.service" \
            --replace-fail /usr/bin/qsg "$out/bin/qsg"
        ''}
        "$STRIP" --strip-all "$out/bin/qsg"
        runHook postInstall
      '';
      meta = {
        platforms = [ "aarch64-linux" ];
        license = lib.licenses.bsd0;
      };
    };
in
{
  qslotguard = mkQsg false;
  qsg-static = mkQsg true;
}
