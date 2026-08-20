# Deploy Scripts

Three scripts, one shared `Deploy` library (`script/helpers/Deploy.sol`) doing the actual construction. Every target below has a `-simulate` twin (same command, no `--broadcast`) - run that first.

## Deploying Core

```sh
make deploy-vifi-simulate
make deploy-vifi CHAIN_ID=8453
```

Governance and USDC are resolved from `config.toml` / `script/helpers/Addresses.sol` - nothing to pass in. Copy the `ViFiCore:` address the run prints; you need it for Router and Lens below.

## Deploying Router / Lens against a Core

Router and Lens each bind to a Core, passed as `CORE=<address>`. Use the address you just deployed for a fresh system, or an existing one to add a component to an already-live deployment:

```sh
make deploy-vifi-router-simulate CORE=0x... CHAIN_ID=8453
make deploy-vifi-router CORE=0x... CHAIN_ID=8453

make deploy-vifi-lens-simulate CORE=0x... CHAIN_ID=8453
make deploy-vifi-lens CORE=0x... CHAIN_ID=8453
```

Each `make` call is one `--slow` broadcast, so chaining them sequentially gives the same tx-ordering guarantee a single combined script would.

If you're pointing at an existing deployment rather than one you just ran, source the core address from that chain's committed record: `broadcast/DeployViFiCore.s.sol/<chainId>/run-latest.json`. Verify it's actually live before trusting it (`cast code <address> --rpc-url $RPC_URL`, or a block explorer) - a stale record from before a constructor change would still parse as an address but bind Router/Lens to a dead contract forever. The Router constructor cross-checks the core's USDC binding, but the Lens constructor only zero-checks (see `Deploy.sol`'s own comment) - a wrong-but-live address still binds silently there.

## What's not here yet

No currency registration flow. `registerCurrency` doesn't exist in `src/` (tracked as #36) - a freshly deployed Core has zero currencies and every currency-scoped call (`expansion`, `swap`, `vent`, ...) reverts until that lands. Planned shape mirrors the v1 MVP's `ProposeVFE.s.sol`: a PROPOSE step (proposer-signed) and an ACCEPT step (governance-signed), run separately.

## Signing

Every target signs through a foundry keystore, never a raw key: `--account $(VIFI_KEYSTORE_ACCOUNT_NAME) --password $(PASSWORD)`. `PASSWORD` and per-chain `RPC_BASE_SEPOLIA` / `RPC_BASE` come from `.env` (template: `.env.example`); `config.toml` is read-only to every script here (`fs_permissions` in `foundry.toml` enforces it). Pass extra `forge script` flags without disturbing the required ones via `EXTRA_FORGE_FLAGS="..."`.
