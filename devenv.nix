{
  pkgs,
  lib,
  config,
  inputs,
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

  # https://devenv.sh/packages/
  packages = with pkgs; [
    wgsl-analyzer
    vulkan-loader
  ];

  # https://devenv.sh/languages/
  languages.zig = {
    enable = true;
    version = "0.17.1";
  };

  # https://devenv.sh/scripts/
  scripts.hello.exec = ''
    echo hello from $GREET
  '';

  # https://devenv.sh/basics/
  enterShell = ''
    hello         # Run scripts directly
    git --version # Use packages
  '';

  # https://devenv.sh/tasks/
  # tasks = {
  #   "myproj:setup".exec = "mytool build";
  #   "devenv:enterShell".after = [ "myproj:setup" ];
  # };

  # https://devenv.sh/tests/
  enterTest = ''
    echo "Running tests"
    git --version | grep --color=auto "${pkgs.git.version}"
  '';

  # https://devenv.sh/git-hooks/
  # git-hooks.hooks.shellcheck.enable = true;

  # See full reference at https://devenv.sh/reference/options/
}
