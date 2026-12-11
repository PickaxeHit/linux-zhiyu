{ pkgs, source }:
pkgs.buildPackages.runCommand "zhiyu-dtb"
  {
    nativeBuildInputs = [
      pkgs.buildPackages.stdenv.cc
      pkgs.buildPackages.dtc
    ];
  }
  ''
    mkdir "$out"
    cpp -nostdinc -I ${source.src}/include -undef -x assembler-with-cpp \
      -o board.dts ${../dts/lenovo-zhiyu.dts}
    dtc -I dts -O dtb -o "$out/lenovo-zhiyu.dtb" board.dts
  ''
