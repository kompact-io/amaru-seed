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
        releaseArch =
          if pkgs.stdenv.hostPlatform.isAarch64 then "aarch64"
          else if pkgs.stdenv.hostPlatform.isx86_64 then "x86_64"
          else throw "The devnet app requires Linux x86_64 or aarch64";
        amaruArchive = pkgs.fetchurl {
          url = "https://github.com/pragma-org/amaru/releases/download/v10.11.20261210/amaru-10.11.20261210-linux-${releaseArch}.tar.gz";
          hash =
            if releaseArch == "x86_64"
            then "sha256-V4cYu7dnfywzxhmBxhCVtLbX8FSGpHAlQcMryHh8XGE="
            else "sha256-EqklMCUfca3zdp6A4r1v4y9a93fa8JdrAAbe4Wkxns8=";
        };
        floeArchive = pkgs.fetchurl {
          url = "https://github.com/kompact-io/floe/releases/download/v0.1.2/floe-0.1.2-linux-${releaseArch}.tar.gz";
          hash =
            if releaseArch == "x86_64"
            then "sha256-AaqluKJNeOyhh6cmA9evjbtgZ5h9LSsErb9e2onL+40="
            else "sha256-reUuFaymPhbz+9XUHlV43LQlB0UhZEhBxL4x+HZVvvE=";
        };
        releaseBinary = { pname, version, src, binary, ... }:
          pkgs.stdenv.mkDerivation {
            inherit pname version src;
            nativeBuildInputs = [ pkgs.autoPatchelfHook ];
            buildInputs = [ pkgs.stdenv.cc.cc.lib ];
            sourceRoot = ".";
            installPhase = ''
              runHook preInstall
              install -Dm755 */bin/${binary} "$out/bin/${binary}"
              runHook postInstall
            '';
          };
        amaru = releaseBinary {
          pname = "amaru";
          version = "10.11.20261210";
          src = amaruArchive;
          binary = "amaru";
        };
        floe = releaseBinary {
          pname = "floe";
          version = "0.1.2";
          src = floeArchive;
          binary = "floe";
        };
        seedCommand = pkgs.writeShellApplication {
          name = "devnet-seed";
          runtimeInputs = [ pkgs.jq ];
          text = ''
            snapshots="$AMARU_SEED_OUT/snapshots/testnet_42"
            if [[ -f "$AMARU_SEED_OUT/profile.json" ]]; then
              if [[ -d "$AMARU_SEED_OUT/amaru-chain" &&
                    -d "$AMARU_SEED_OUT/amaru-ledger" &&
                    -f "$AMARU_SEED_OUT/era-history.json" &&
                    -f "$AMARU_SEED_OUT/tables/tvar" &&
                    -n "$(find "$snapshots" -maxdepth 1 -name '*.tar.zst' -print -quit 2>/dev/null)" ]]; then
                echo "Found an existing devnet seed in $AMARU_SEED_OUT; use a fresh output directory for each run" >&2
                exit 1
              fi
              echo "Found an incomplete devnet seed in $AMARU_SEED_OUT; refusing to overwrite it" >&2
              exit 1
            fi

            pool="$AMARU_SEED_POOL"
            mkdir -p "$pool"
            required=(kes.skey vrf.skey opcert.cert stake.vkey)
            present=0
            complete=1
            for key in "''${required[@]}"; do
              if [[ -e "$pool/$key" ]]; then
                present=$((present + 1))
              else
                complete=0
              fi
            done

            if (( present == 0 )); then
              umask 077
              ${amaru}/bin/amaru pool create \
                --network testnet_42 \
                --cold-signing-key "$pool/cold.skey" \
                --cold-verification-key "$pool/cold.vkey" \
                --counter "$pool/opcert.counter" \
                --payment-signing-key "$pool/faucet.skey" \
                --payment-verification-key "$pool/faucet.vkey" \
                --stake-signing-key "$pool/stake.skey" \
                --stake-verification-key "$pool/stake.vkey" \
                > "$pool/devnet-keys.json"
              ${amaru}/bin/amaru pool kes create \
                --signing-key "$pool/kes.skey" \
                --verification-key "$pool/kes.vkey"
              ${amaru}/bin/amaru pool vrf create \
                --signing-key "$pool/vrf.skey" \
                --verification-key "$pool/vrf.vkey"
              ${amaru}/bin/amaru pool cert create \
                --cert "$pool/opcert.cert" \
                --cold-signing-key "$pool/cold.skey" \
                --counter "$pool/opcert.counter" \
                --kes-period 0 \
                --kes-verification-key "$pool/kes.vkey"
            elif (( complete == 0 )); then
              echo "Pool directory has some but not all required keys; refusing to overwrite it: $pool" >&2
              exit 1
            fi

            if [[ -z "''${AMARU_SEED_ADDRESS:-}" ]]; then
              if [[ -f "$pool/devnet-keys.json" ]]; then
                AMARU_SEED_ADDRESS="$(jq -er '.payment_address' "$pool/devnet-keys.json")"
                export AMARU_SEED_ADDRESS
              else
                echo "Set AMARU_SEED_ADDRESS when using an existing pool key directory" >&2
                exit 1
              fi
            fi
            exec ${amaru-seed}/bin/amaru-seed \
              --pool "$pool" \
              --out "$AMARU_SEED_OUT" \
              --address "$AMARU_SEED_ADDRESS"
          '';
        };
        runAmaru = pkgs.writeShellApplication {
          name = "devnet-amaru";
          runtimeInputs = [ pkgs.jq ];
          text = ''
            profile="$AMARU_SEED_OUT/profile.json"
            mapfile -t globals < <(jq -r '
              .global_parameters | [
                "--consensus-security-param", .consensus_security_param,
                "--epoch-length-scale-factor", .epoch_length_scale_factor,
                "--active-slot-coeff-inverse", .active_slot_coeff_inverse,
                "--max-lovelace-supply", .max_lovelace_supply,
                "--slots-per-kes-period", .slots_per_kes_period,
                "--max-kes-evolution", .max_kes_evolution,
                "--system-start", .system_start
              ] | .[]
            ' "$profile")
            exec ${amaru}/bin/amaru node run \
              --network testnet_42 \
              --db-chain "$AMARU_SEED_OUT/amaru-chain" \
              --db-ledger "$AMARU_SEED_OUT/amaru-ledger" \
              --era-history "$AMARU_SEED_OUT/era-history.json" \
              --operator-cert "$AMARU_SEED_POOL/opcert.cert" \
              --operator-kes "$AMARU_SEED_POOL/kes.skey" \
              --operator-vrf "$AMARU_SEED_POOL/vrf.skey" \
              --peers-listen-on 127.0.0.1:3001 \
              --submit-api-listen-on 127.0.0.1:8090 \
              --tui false \
              "''${globals[@]}"
          '';
        };
        runFloe = pkgs.writeShellApplication {
          name = "devnet-floe";
          runtimeInputs = [ pkgs.coreutils pkgs.findutils ];
          text = ''
            # Floe's sync loop connects immediately, so wait until Amaru has
            # bound its peer listener instead of racing its process startup.
            until ${pkgs.bash}/bin/bash -c 'echo > /dev/tcp/127.0.0.1/3001' 2>/dev/null; do
              sleep 0.2
            done
            snapshot_dir="$AMARU_SEED_OUT/snapshots/testnet_42"
            archive_name="$(
              find "$snapshot_dir" -maxdepth 1 -name '*.tar.zst' -printf '%f\n' |
                sort -t. -k1,1n | tail -n 1
            )"
            test -n "$archive_name" || { echo "no devnet snapshot archives found" >&2; exit 1; }
            archive="$snapshot_dir/$archive_name"
            exec ${floe}/bin/floe run \
              --magic 42 \
              --db "$AMARU_SEED_OUT/floe.sqlite" \
              --seed "$archive" \
              --peer 127.0.0.1:3001 \
              --amaru-submit-api 127.0.0.1:8090 \
              --grpc 127.0.0.1:50051 \
              --http 127.0.0.1:18080 --http-json --http-cbor \
              --metrics 127.0.0.1:9100
          '';
        };
        devnetProcessCompose = pkgs.writeText "devnet-process-compose.yaml" ''
          version: "0.5"
          processes:
            seed:
              command: ${seedCommand}/bin/devnet-seed
              availability:
                restart: "no"
            amaru:
              command: ${runAmaru}/bin/devnet-amaru
              depends_on:
                seed:
                  condition: process_completed_successfully
              availability:
                restart: "no"
            floe:
              command: ${runFloe}/bin/devnet-floe
              depends_on:
                seed:
                  condition: process_completed_successfully
              availability:
                restart: "no"
        '';
        devnet = pkgs.writeShellApplication {
          name = "amaru-seed-devnet";
          runtimeInputs = [ pkgs.process-compose pkgs.jq ];
          text = ''
            export AMARU_SEED_OUT="''${AMARU_SEED_OUT:-$PWD/state}"
            export AMARU_SEED_POOL="''${AMARU_SEED_POOL:-$AMARU_SEED_OUT/pool}"
            mkdir -p "$AMARU_SEED_OUT"
            if [[ -t 0 && -t 1 ]]; then
              exec process-compose --config ${devnetProcessCompose}
            else
              echo "No interactive terminal detected; starting process-compose without its TUI." >&2
              exec process-compose --tui=false --config ${devnetProcessCompose}
            fi
          '';
        };
      in
      {
        packages.default = amaru-seed;
        packages.amaru-seed = amaru-seed;
        packages.amaru = amaru;
        packages.floe = floe;
        packages.devnet = devnet;
        apps.devnet = {
          type = "app";
          program = "${devnet}/bin/amaru-seed-devnet";
        };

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
