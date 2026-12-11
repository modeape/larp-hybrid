{ pkgs, ... }:
{
  packages = [
    pkgs.stdenv.cc
    pkgs.cargo-xwin
    # Unwrapped clang avoids injecting Linux glibc headers into clang-cl while
    # keeping stdenv.cc (cc) available for host build.rs and proc-macro crates.
    pkgs.llvmPackages_latest.clang-unwrapped
    pkgs.llvmPackages_latest.lld
    pkgs.llvmPackages_latest.llvm
    pkgs.directx-shader-compiler
    pkgs.umu-launcher
    pkgs.winetricks
    pkgs.cabextract
    pkgs.curl
    pkgs.shellcheck
  ];

  scripts = {
    larp-build = {
      description = "Cross-compile larp.exe and replacement DXIL shaders";
      exec = ''exec "$DEVENV_ROOT/linux/build.sh" "$@"'';
    };
    larp-setup = {
      description = "Initialize Proton prefix, native d3dcompiler_47.dll, and DLSS links";
      exec = ''exec "$DEVENV_ROOT/linux/setup.sh" "$@"'';
    };
    larp-run = {
      description = "Launch the title via larp.exe under Proton";
      exec = ''exec "$DEVENV_ROOT/linux/run.sh" "$@"'';
    };
    larp-check = {
      description = "Lint Linux scripts and print local setup status";
      exec = ''
        bash -n "$DEVENV_ROOT"/linux/*.sh "$DEVENV_ROOT"/linux/tests/*.sh
        shellcheck -s bash "$DEVENV_ROOT"/linux/*.sh "$DEVENV_ROOT"/linux/tests/*.sh
        "$DEVENV_ROOT/linux/tests/reexec-in-nix.sh"
        "$DEVENV_ROOT/linux/tests/proton-selection.sh"
        "$DEVENV_ROOT/linux/setup.sh" --check
      '';
    };
  };

  enterShell = ''
    export RUSTUP_TOOLCHAIN="''${RUSTUP_TOOLCHAIN:-1.98.1}"
  '';
}
