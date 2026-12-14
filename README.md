# amaru-devnet-seed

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

amaru-devnet-seed --pool pool --out state --address addr_test1...
```

`state/` then holds `amaru-chain/`, `amaru-ledger/`, `era-history.json` and `profile.json`.
Start Amaru on the databases, forging with the pool's keys. `profile.json`'s
`global_parameters` are Amaru's flags.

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
