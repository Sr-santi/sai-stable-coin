# SAI stable coin

An educational reconstruction of a Collateralized Debt Position (CDP) stablecoin, rebuilt contract by contract from MakerDAO's [DSS](https://github.com/sky-ecosystem/dss) (Multi-Collateral Dai) with descriptive names in place of the original ones.

## Contracts

| Contract | DSS original | Role |
|---|---|---|
| `CDPEngine` | `vat` | Core accounting: collateral types, vaults (CDPs), debt, coin balances. |
| `GemJoin` | `join` (GemJoin) | Moves ERC-20 collateral in and out of the engine. |
| `CoinJoin` | `join` (DaiJoin) | Mints and burns the stablecoin against internal balances. |
| `Jug` | `jug` | Stability fee: per-second interest accrued on each collateral type (`drip`). |
| `Pot` | `pot` | Savings rate: deposit the stablecoin and earn interest. |
| `Spotter` | `spot` | Reads the collateral price feed and sets the safe price with the liquidation ratio. |
| `LiquidationEngine` | `dog` | Starts liquidations of unsafe vaults and sends them to auction. |
| `lib/Auth`, `lib/CircuitBreaker`, `lib/Math` | `wards`, `live`/`cage`, DSS math | Access control, emergency stop, WAD/RAY/RAD fixed-point math. |

Each file links the DSS source it follows. Licence: AGPL-3.0-or-later, as the original.

## Build

Needs [Foundry](https://book.getfoundry.sh/).

```sh
git clone --recurse-submodules https://github.com/Sr-santi/sai-stable-coin.git
cd sai-stable-coin
forge build
```

There are no tests yet.

## Next

- Tests for each module and an end-to-end open-vault → drip → liquidate flow.
- `Spotter`: a price feed with a fallback oracle.
- A dashboard that tracks collateral health and warns owners when a vault nears liquidation (likely via an indexer).
