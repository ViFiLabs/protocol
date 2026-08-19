# Deploy Scripts

Four scripts, one shared `Deploy` library (`script/helpers/Deploy.sol`) doing the actual construction. Every target below has a `-simulate` twin (same command, no `--broadcast`) - run that first.

## Fresh system

```sh
make deploy-vifi-system-simulate
make deploy-vifi-system CHAIN_ID=8453
```

Deploys Core, Router, and Lens in one run (`script/DeployViFiSystem.s.sol`). Governance and USDC are resolved from `config.toml` / `script/helpers/Addresses.sol`, same as every other script here - nothing to pass in.

## Adding a component to an existing deployment

Router and Lens each bind to an already-deployed Core, passed as `CORE=<address>`:

```sh
make deploy-vifi-router CORE=0x... CHAIN_ID=8453
make deploy-vifi-lens CORE=0x... CHAIN_ID=8453
```

Source the address from that chain's committed record: `broadcast/DeployViFiCore.s.sol/<chainId>/run-latest.json` (or `DeployViFiSystem.s.sol`'s, if the core came from a system deploy). Both constructors verify the core is live before deploying against it - a dead or wrong address fails fast, not silently.

Core itself has no dependency and deploys alone the same way, without `CORE=`:

```sh
make deploy-vifi CHAIN_ID=8453
```

## After deploying

`broadcast/` is the committed audit trail - never hand-edited, never read by a script as input. For downstream consumers (frontend, other services), regenerate the clean summary instead:

```sh
make export-abi                          # abi/*.json - gitignored, rebuild from src/ any time
make export-deployment CHAIN_ID=8453     # deployments/8453.json - committed, real addresses
```

`export-deployment` reads whichever script's broadcast record is most recent per contract, so it doesn't matter whether Core/Router/Lens came from `deploy-vifi-system` or the individual targets.

## What's not here yet

No currency registration flow. `registerCurrency` doesn't exist in `src/` (tracked as #36) - a freshly deployed Core has zero currencies and every currency-scoped call (`expansion`, `swap`, `vent`, ...) reverts until that lands. Planned shape mirrors the v1 MVP's `ProposeVFE.s.sol`: a PROPOSE step (proposer-signed) and an ACCEPT step (governance-signed), run separately.

## Signing

Every target signs through a foundry keystore, never a raw key: `--account $(VIFI_KEYSTORE_ACCOUNT_NAME) --password $(PASSWORD)`. `PASSWORD` and per-chain `RPC_BASE_SEPOLIA` / `RPC_BASE` come from `.env` (template: `.env.example`); `config.toml` is read-only to every script here (`fs_permissions` in `foundry.toml` enforces it).
