# Deployment runbook

How the system is deployed, component by component, on Base mainnet (`8453`) and Base Sepolia
(`84532`). The steps are numbered in the order they must run. Each section briefs one step: what
it deploys, what it reads, and what it refuses.

Chain binding lives here, not in Solidity. Every recipe takes `CHAIN_ID=<id>`, resolves the RPC
from the `RPC_URL_<id>` table, and passes `--chain-id`, which forge checks against the RPC.
`CHAIN_ID` defaults to Base Sepolia. Env vars hold RPC URLs, the keystore password, and nothing
else; operator parameters come from `config.toml`; third-party addresses are Solidity constants
in `src/Addresses.sol` (see `docs/sepolia-recon.md` for how each was verified).

## At a glance

| # | Step | Script | Chain | Leaves behind |
|---|---|---|---|---|
| 0 | Mocks | `00_SepoliaMocks.s.sol` | 84532 only | mock USDC, feed, fiat leg, AYC vault |
| 1 | Genesis | `DeployVifi.s.sol` | both | libraries, `MetaVifi`, `ViFiFactory`, `vifiUSDC` |
| 2 | Fund the float | none (LP deposit) | both | USDC in `A_U`, callable by the core |
| 3 | Enrol AYC | `02_EnrollAYC.s.sol` | both | `ERC4626Adapter`, bound once and permanently |
| 4 | Create currency | `03_CreateCurrency.s.sol` | both | FT, RT, both pools, vpAMM position, Issuer `W_F` |
| 5 | Issuer leg | none (Issuer calls `seedCurrencyStableLeg`) | both | genesis Guarantor shares |

Step 0 has no mainnet counterpart. Steps 1 and 3 to 5 run on both chains; the only per-chain
inputs are the addresses the scripts resolve themselves, plus `USDC=`, `VAULT=`, `FIAT=` and
`FEED=` on the testnet.

## Prerequisites

1. Foundry at the pinned version, and `git submodule update --init --recursive`.
2. A keystore account (`--account vifi`, password in `PASSWORD`) whose address equals
   `config.toml`'s `[owner].address`. That key becomes the core's permanent `deployer`: every
   one-shot binder (`setFactory`, `setFloatStrategy`, `setRouter`, `setAdapter`) is gated on it,
   and the scripts refuse (`"sender"`) before broadcasting anything if it does not match.
3. ETH for gas on the target chain. Measured on Sepolia: about 0.0002 ETH for steps 0 and 1
   together.
4. On mainnet, USDC for the float, at least the provision plus the `zeta` buffer (100,000 USDC
   with the committed `config/ngn.config.toml`). On testnet no USDC is needed: step 0 mints a
   million to the deployer, which is what removes Circle's 20 USDC faucet cap from the sequence.

## Step 0, mocks (Base Sepolia only)

```
make deploy-mocks-simulate CHAIN_ID=84532
make deploy-mocks          CHAIN_ID=84532
```

Deploys the four dependencies Base Sepolia does not have: `MockUSDC` (6 dp, open mint, mints a
million to the deployer), `MockAggregator` for the NGN/USD feed (8 dp, opens at 75,576,
`autoRefresh` so it never goes stale), `MockFiat` for the fiat leg (cNGN, 6 dp, open mint, mints a
starter balance to the deployer), and `MockERC4626`, a plain OpenZeppelin vault over the mock USDC
as the AYC venue.

Refuses any chain but `84532` and any sender but `[owner].address`. Prints `USDC=`, `VAULT=`,
`FIAT=` and `FEED=`, which are steps 1's, 3's and 4's arguments. The mocks are testnet-only by
construction: the open mints and the settable answer are exactly what makes them unusable
elsewhere.

## Step 1, genesis

```
make deploy-vifi-simulate CHAIN_ID=84532 USDC=<MockUSDC>   # or 8453
make deploy-vifi          CHAIN_ID=84532 USDC=<MockUSDC>
```

Deploys, in one broadcast: the three delegatecalled libraries, `MetaVifi` (the singleton core),
`ViFiFactory` bound to it, and `MetaVifiFloatStrategy`, which is the `vifiUSDC` an LP deposits
into, bound to the core.

`USDC=` is the escrow asset and the one address a testnet overrides: leave it unset to use the
chain's rented USDC, pass step 0's `MockUSDC` to fund a mainnet-sized provision without the
faucet. USDC is the escrow asset and never a pool leg, so the pools are unaffected either way. A
mainnet run refuses a supplied asset.

The libraries come first and need no flag. `MetaVifi` carries eleven link-time placeholders, so
it cannot be deployed unlinked; forge predeploys the libraries by CREATE2 through the
deterministic-deployment proxy and patches the addresses in, which is why no `--libraries` flag
appears anywhere. A redeploy reuses the same addresses. Pinning a wrong address via `--libraries`
is refused by `Deploy.checkLibraryLinks`.

Guards, all before the first transaction: sender equals `[owner].address`; the escrow asset, the
PoolManager and the PositionManager hold code on the resolved chain; Yearn's TokenizedStrategy
singleton holds code; the three libraries are linked. Reads `[owner].address` and `[core].rr_max`.

## Step 2, fund the float

No script, because this is an LP's transaction and the deployer has no reason to hold the
capital. The only door into `A_U` is `putFloat`, which is `onlyFloatStrategy`, so the deposit is
`deposit(assets, receiver)` on the strategy step 1 printed as `vifiUSDC`.

Required before step 4: `createCurrency` draws the whole provision out of the float. Not required
before step 3. On testnet the USDC is the mock step 0 minted to the deployer; on mainnet, from
wherever the LP holds it.

## Step 3, enrol the AYC venue

```
make enroll-ayc CORE=<MetaVifi> CHAIN_ID=8453
make enroll-ayc CORE=<MetaVifi> CHAIN_ID=84532 VAULT=<MockERC4626>
```

Deploys `ERC4626Adapter` over the venue and binds it with `setAdapter` in the same broadcast.

Venue resolution is per chain: Base mainnet uses `Addresses.MORPHO_PRIME_USDC` and refuses a
supplied `VAULT=`; Base Sepolia requires the mock from step 0. The adapter's asset is read off
the core, and its constructor refuses a vault whose `asset()` is not that USDC, so a mismatched
vault fails at construction rather than at the first deposit.

`setAdapter` is one-shot: a second call reverts and there is no re-point. Reads
`[owner].address` and `[ayc].max_gain_bps`.

## Step 4, create the currency

```
make create-currency-simulate FACTORY=<ViFiFactory> CHAIN_ID=8453
make create-currency          FACTORY=<ViFiFactory> CHAIN_ID=8453
make create-currency          FACTORY=<ViFiFactory> CHAIN_ID=84532 FIAT=<MockFiat> FEED=<MockAggregator>
```

Deploys `ChainlinkRateSource` over the feed and `SSAMMHook` at its mined CREATE2 salt, then calls
`factory.createCurrency`. That call deploys the FT and the RT, opens both pools, mints the vpAMM
position through the PositionManager, sends the Issuer their `W_F` and draws the provision from
the float.

The `-simulate` twin is the currency-file validator: it echoes every resolved value and runs
`GenesisMath`'s refusals (a zero premium, an infeasible premium) before anything is deployed. Run
it first. A float short of the provision reverts `DrawExceedsMax` here, in simulation.

Both the fiat leg and the feed are resolved per chain: the mainnet constants refuse supplied
addresses, the testnet requires the mocks. The currency file is resolved per chain too:
`config/ngn.config.toml` on 8453 and `config/ngn.sepolia.config.toml` on 84532, and both
provision 100,000 USDC; the testnet float holds the mock, so it carries the mainnet figure.

## Step 5, the Issuer's leg

`ViFiFactory.seedCurrencyStableLeg(id)` is `onlyIssuer`: it pulls the Issuer's `W_F` and an
equal-value amount of the fiat leg, and deposits both as the genesis Guarantor shares. No deploy
script runs it, because the Issuer pays it and the deployer does not hold their tokens. On
testnet the Issuer needs cNGN from the mock's open `mint`; on mainnet they need the real token.

## The router

`01_Router.s.sol` is a skeleton whose `run()` reverts `NotImplemented`. `createCurrency` does not
need the router, so the sequence above stands without it.

## Rented against mocked

| Dependency | Base mainnet (8453) | Base Sepolia (84532) |
|---|---|---|
| USDC | Circle USDC | `MockUSDC` from step 0: Circle's faucet caps at 20, and the float holds 100,000 |
| Uniswap v4 PoolManager, PositionManager | rented | rented |
| Yearn vault factory, TokenizedStrategy singleton | rented | rented, same addresses |
| Deterministic-deployment proxy (CREATE2) | canonical | canonical, same address |
| cNGN, the fiat leg | the real token | `MockFiat` |
| NGN/USD feed | Chainlink `NGN / USD` | `MockAggregator` |
| AYC venue | Morpho Steakhouse Prime USDC | `MockERC4626` over the mock USDC |
| USDS, sUSDS, PSM3 | live, used by `SusdsAdapter` (no script deploys it) | absent, dropped |

`docs/sepolia-recon.md` records the evidence for every row and the reasons for each substitution.

## Where a deployed address lives

The committed record is `broadcast/<Script>.s.sol/<chainId>/run-latest.json`: what was deployed,
with what calldata, in what order. Read upstream addresses (`CORE=`, `FACTORY=`) from there or
from the chain. Reports under `output/` are disposable logs of the last run and are never a
source of truth. On-chain, `MetaVifi.currency(id)` answers the whole registry entry, including
the position's `tokenId`.

## Config keys

| File | Key | Read by | Meaning |
|---|---|---|---|
| `config.toml` | `[owner].address` | every step | the signing key, and the core's permanent `deployer` |
| `config.toml` | `[core].rr_max` | step 1 | canon's `RR^max`, WAD; `convertExcessHeadroom` harvests above it |
| `config.toml` | `[ayc].max_gain_bps` | step 3 | ceiling on a venue's reported gain over its cost basis |
| `config.toml` | `[ayc].susds_max_premium_bps` | nothing here | belongs to `SusdsAdapter`, which no script deploys |
| `config/ngn.config.toml` | whole file | step 4 on 8453 | the NGN currency, mainnet-sized |
| `config/ngn.sepolia.config.toml` | whole file | step 4 on 84532 | the same currency, over the mock USDC |
| `.env` | `RPC_BASE`, `RPC_BASE_SEPOLIA`, `PASSWORD` | recipes | infra and secrets only |

`config.toml` and the currency files are hand-edited and read-only to scripts: `vm.writeToml`
would strip every comment in them, so no script writes them.
