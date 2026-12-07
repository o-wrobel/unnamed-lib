{
  pkgs,
  lib,
  ...
}:

{
  # https://devenv.sh/basics/
  env =
    let
      ld_path =
        with pkgs;
        lib.makeLibraryPath [
          glfw
          vulkan-loader
          libGL
          libx11
          libxcursor
          libxrandr
          libxi
          libxkbcommon
          wayland
        ];
    in
    {
      LD_LIBRARY_PATH = ld_path;
      LIBRARY_PATH = ld_path;
      ZIG_BUILD_ERROR_STYLE = "minimal";
    };

  packages = with pkgs; [
    wgsl-analyzer
    vulkan-loader
  ];

  languages.zig = {
    enable = true;
    version = "0.17.1";
  };
}
