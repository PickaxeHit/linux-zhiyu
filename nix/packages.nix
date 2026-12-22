{
  pkgs,
  kernelSource ? null,
}:
let
  sources = import ./sources.nix { inherit pkgs; };
  source = if kernelSource == null then sources.kernel-source else kernelSource;
  cameraBase = pkgs.libcamera;
  cameraABI = pkgs.lib.versions.majorMinor cameraBase.version;
  kernel = pkgs.callPackage ./kernel.nix {
    inherit source;
    kernelPatches = [ ];
  };
  hardware = import ./hardware.nix { inherit pkgs sources; };
  keymint = import ./keymint.nix { inherit pkgs sources; };
  qsg = import ./qslotguard.nix { inherit pkgs sources; };
  mkInitramfs =
    kernel:
    import ./initramfs.nix {
      inherit pkgs sources kernel;
      inherit (hardware) firmware;
      inherit (keymint) keymint;
      inherit (qsg) qsg-static;
    };
  initramfs = mkInitramfs kernel;
  dtb = import ./dtb.nix {
    inherit pkgs source;
  };
  mkImages =
    kernel:
    import ./images.nix {
      inherit
        pkgs
        kernel
        dtb
        ;
      inherit (mkInitramfs kernel) initramfs;
    };
  defaultImages = (mkImages kernel { }).packages;
  packages =
    hardware
    // keymint
    // qsg
    // initramfs
    // defaultImages
    // {
      inherit kernel dtb;
      libcamera =
        if pkgs.stdenv.hostPlatform.isAarch64 then
          {
            "0.7" = packages.libcamera-0_7;
            "0.8" = packages.libcamera-0_8;
          }
          .${cameraABI}
            or (throw "zhiyu libcamera supports nixpkgs libcamera ABIs 0.7 and 0.8, found ${cameraABI}")
        else
          cameraBase;
      libcamera-0_7 = import ./libcamera.nix {
        base = cameraBase;
        source = sources."libcamera/0.7";
      };
      libcamera-0_8 = import ./libcamera.nix {
        base = cameraBase;
        source = sources."libcamera/0.8";
      };
      flasher = pkgs.callPackage ./flasher.nix { };
      default = defaultImages.zhiyu-images;
    };
in
{
  inherit packages mkInitramfs mkImages;
}
