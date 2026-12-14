{
  description = "Genesis seeder for a private Amaru devnet";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    crane.url = "github:ipetkov/crane";
    flake-utils.url = "github:numtide/flake-utils";
    fenix.url = "github:nix-community/fenix";
  };

  outputs = { self, nixpkgs, crane, flake-utils, fenix, ... }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        rustToolchain = fenix.packages.${system}.fromToolchainFile {
          file = ./rust-toolchain.toml;
          sha256 = "sha256-4tVculdY3V8y3xTF1+3hswYp29EbyiIYYwmuh9/xKAs=";
        };
        craneLib = (crane.mkLib pkgs).overrideToolchain rustToolchain;
        src = craneLib.cleanCargoSource ./.;
        commonArgs = {
          inherit src;
          strictDeps = true;
          pname = "amaru-seed";
          version = "0.1.0";
          cargoLock = ./Cargo.lock;
          nativeBuildInputs = [ pkgs.pkg-config ];
          buildInputs = [ pkgs.llvmPackages.libclang.lib ];
          LIBCLANG_PATH = "${pkgs.llvmPackages.libclang.lib}/lib";
        };
        cargoArtifacts = craneLib.buildDepsOnly commonArgs;
        amaru-seed = craneLib.buildPackage (commonArgs // {
          inherit cargoArtifacts;
          cargoExtraArgs = "--locked";
        });
      in
      {
        packages.default = amaru-seed;
        packages.amaru-seed = amaru-seed;

        checks = {
          inherit amaru-seed;
          fmt = craneLib.cargoFmt { inherit src; };
          clippy = craneLib.cargoClippy (commonArgs // {
            inherit cargoArtifacts;
            cargoClippyExtraArgs = "--all-targets -- --deny warnings";
          });
        };

        devShells.default = craneLib.devShell {
          checks = self.checks.${system};
          # jemalloc 5.3's configure probes use -Werror and fail when Nix's
          # _FORTIFY_SOURCE warning is emitted by debug (-O0) builds.
          NIX_HARDENING_ENABLE = "";
          LIBCLANG_PATH = "${pkgs.llvmPackages.libclang.lib}/lib";
          packages = [
            pkgs.rust-analyzer
            pkgs.cargo-release
            pkgs.pkg-config
            pkgs.llvmPackages.libclang
          ];
        };
      });
}
