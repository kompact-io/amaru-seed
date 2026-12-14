# amaru-seed

Writes the genesis of a private Amaru chain, so a client can test against a
network it controls, with a funded wallet, and without a faucet.

## Why this exists

Amaru can forge blocks but has no way to start a chain from nothing: it needs a ledger db,
a chain db with an anchor, and a pool that holds stake. This tool creates those databases
and a funded genesis output, so downstream projects can start a devnet without reimplementing
the setup against internals that change.

Give it a pool's keys and an address; it writes everything `amaru node run` needs, and a
`profile.json` with what a client needs to build transactions (protocol parameters, anchor,
and the funded output).

It is a standalone crate because it depends on Amaru's ledger and store crates, and is
meant to live with Amaru.

## Use

```sh
amaru pool create --network testnet_42 \
  --cold-signing-key pool/cold.skey --cold-verification-key pool/cold.vkey \
  --counter pool/opcert.counter \
  --stake-signing-key pool/stake.skey --stake-verification-key pool/stake.vkey \
  --payment-signing-key pool/pay.skey --payment-verification-key pool/pay.vkey
# prints the payment address; also make kes.skey, vrf.skey, opcert.cert
# (`amaru pool kes|vrf|cert create`) in pool/

amaru-seed --pool pool --out state --address addr_test1...
```

## Run the seeder with Nix

The `devnet` app runs the seeder, then starts pinned Amaru and Floe releases
under process-compose. With no configuration, it generates dedicated test-only
pool and faucet keys under `./state/pool`, then uses the generated faucet
address:

```sh
nix run .#devnet
```

Override the output directory with `AMARU_SEED_OUT`. Existing pool keys can be
used by setting `AMARU_SEED_POOL` and `AMARU_SEED_ADDRESS`. Generated keys are
private files local to the devnet directory; they are only for this test
network. The seeder refuses to overwrite existing generated stores or profile
files.

The default faucet payment keys are `state/pool/faucet.skey` and
`state/pool/faucet.vkey`; `state/pool/devnet-keys.json` contains the generated
payment address. If you set `AMARU_SEED_OUT`, the default pool directory is
`$AMARU_SEED_OUT/pool` instead. Keep these test-only signing keys private.

Amaru listens for peers on `127.0.0.1:3001` and exposes transaction submission
on `127.0.0.1:8090`. Floe serves HTTP on `127.0.0.1:18080`, gRPC on
`127.0.0.1:50051`, and health/metrics on `127.0.0.1:9100`. Floe seeds from the
highest-slot snapshot archive before syncing from Amaru.

`state/` then holds `amaru-chain/`, `amaru-ledger/`, `era-history.json`, `profile.json`,
`tables/tvar`, and three archives under `snapshots/testnet_42/`. Each archive is named
`<slot>.<hash>.tar.zst` and contains the matching `tables/tvar` plus its synthetic
bootstrap block. The three points are the ends of epochs 1, 2, and 3; each table contains
the seeded funded output. The direct stores remain available for `amaru node run`.
`profile.json`'s `global_parameters` are Amaru's flags.

These compact archives are for consumers that seed from the UTxO table (such as
Floe's ingest path); they are not full Cardano ledger-state snapshots accepted by
`amaru node bootstrap`.

The address gets one output (`--lovelace`, a billion ADA by default) of a synthetic
transaction, reported as `genesis_output`. Spend it to split the funds.

## Constraints

- Network magic 42, Conway, 1 s slots, active slot coefficient 1/2, k = 10.
- The chain is anchored to start now, and Amaru can only forge on it for a while. Seed a
  fresh one per run.
- Building needs libclang (rocksdb's bindgen).

## Tests

`cargo test` writes a seed and reads it back, checking that the generated database and
profile are usable.
