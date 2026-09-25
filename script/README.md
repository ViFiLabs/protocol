# Deployment runbook

How the system is deployed, component by component, on Base mainnet (`8453`) and Base Sepolia
(`84532`). The steps are numbered in the order they must run. Each section briefs one step: what
it deploys, what it reads, and what it refuses.

Chain binding lives here, not in Solidity. Every recipe takes `CHAIN_ID=<id>`, resolves the RPC
from the `RPC_URL_<id>` table, and passes `--chain-id`, which forge checks against the RPC.
`CHAIN_ID` defaults to Base Sepolia. Env vars hold RPC URLs, the keystore password, and nothing
else; operator parameters come from `config.toml`; the protocol's third-party addresses are
Solidity constants in `src/Addresses.sol` (see `docs/sepolia-recon.md` for how each was verified),
selected per network (see "Per-chain addresses" below); what a currency pairs against is keyed by
chain id in that currency's TOML.

## Per-chain addresses

Two kinds of address differ between chains, and each has one home.

**The protocol's**, in `script/helpers/Deploy.sol`. `Deploy.networkConfig(chainId)` names the USDC,
PoolManager, PositionManager and AYC vault a network rents, with zero where it rents none, and
`Deploy.resolve` applies one rule to each argument a step takes:

| The network config... | The argument (`USDC=`, `VAULT=`) must be | Resolves to |
|---|---|---|
| maps the dependency | unset | the network's address |
| leaves it zero | set | the argument |

Either mismatch is refused before a transaction is sent, and the result must hold code. Base
mainnet maps everything, so it takes no arguments. Base Sepolia maps only the v4 PoolManager and
PositionManager, so it takes both, which are step 0 mocks. Circle's Sepolia USDC is deliberately
unmapped: its faucet cannot fund the provision. A chain with no network config gets an empty one
and is refused at the PoolManager check. Adding a network is one more branch in `networkConfig`.

**The currency's**, in `config/ngn.config.toml`. A `[currency.<chainId>]` table carries what the
currency pairs against on that chain and the rate assumptions stated against it: `rwa` (the rwaFiat
leg), `oracle` (the NGN/USD aggregator), and `premium` / `oracle_open`. The currency-global
`[currency]` table carries the rest, including `currency_name`, which both legs' metadata and the
registry id derive from. A chain with no table is refused before anything deploys. Adding a chain is
one more table.

## At a glance

| # | Step | Script | Chain | Leaves behind |
|---|---|---|---|---|
| 0 | Mocks | `00_SepoliaMocks.s.sol` | chains renting none of the four (84532) | mock USDC, feed, rwaFiat leg, AYC vault |
| 1 | Genesis | `DeployVifi.s.sol` | both | libraries, `VifiGovernance`, `MetaVifi`, the vpAMM door, `ViFiFactory`, `VifiKeeper`, `vifiUSDC` |
| 2 | Fund the float | Makefile `fund-float` (two `cast` sends) | both | USDC in `A_U`, callable by the core |
| 3 | Enrol AYC | `02_EnrollAYC.s.sol` | both | `ERC4626Adapter`, bound once and permanently |
| 4 | Create currency | `03_CreateCurrency.s.sol` | both | FT, RT, both pools (ssAMM at its configured `tau`, VARQ, D107), vpAMM position, the Issuer's genesis Guarantor shares |
| 5 | Issuer leg | Makefile `mint-rwa-fiat` (testnet), the Issuer's approval of `VifiKeeper` | both | the rwaFiat step 4 seeds with; run BEFORE step 4 |
| 7 | The lens | `04_Lens.s.sol` | both | `ViFiLens`, the named read layer over the live core |

Step 0 has no mainnet counterpart. Steps 1 to 7 run on both chains; the only per-chain inputs are
the addresses resolved from the chain or the committed records, plus the testnet overrides each
step lists.

## Prerequisites

1. Foundry at the pinned version, and `git submodule update --init --recursive`.
2. A keystore account (`--account vifi`, password in `PASSWORD`) whose address equals
   `config.toml`'s `[owner].address`. Every numbered script refuses any other sender before
   broadcasting (`"script broadcaster is not owner"`).
3. **The signer must be the configured Admin, `[governance].admin`.** The core records no
   deployer: every gated door asks `VifiGovernance`, which step 1 deploys. Step 1's calls after
   that (`bindMetaVifi`, `bindFactory`, `bindKeeper`, `setFactory`, `setFloatStrategy`) are all
   the Admin's and all once-only, and it refuses any other signer before broadcasting
   (`"script broadcaster is not governance admin"`).

   The later steps call doors that belong to other roles but check the signer only against
   `[owner].address`: `setAdapter` (step 3) and `VifiKeeper.createCurrency` (step 4) are the
   Curator's. They work only because the committed `config.toml`
   appoints one address to every role (caveat 7 in `DESIGN-governance.md`). They also call the
   Curator's doors directly, so they need `[governance.delays].curator = 0`. A Curator with a
   delay is refused (`NotAuthorized`) and has to `schedule` then `execute` through
   `VifiGovernance`, which no script does.
4. **Testnet appoints one address to every role; production does not.** The committed
   `config.toml` names one EOA as Admin, Owner, Curator, Allocator and Guardian. Production expects
   separate holders, with the Admin and Owner as timelock or multisig contracts (caveat 1 in
   `DESIGN-governance.md`), and nothing on-chain checks either. An EOA Admin or Owner acts
   instantly, and the Guardian cannot cancel what it does.
5. ETH for gas on the target chain. Measured on Sepolia: about 0.0002 ETH for steps 0 and 1
   together.
6. On mainnet, USDC for the float, at least the provision plus the `zeta` buffer (100,000 USDC
   with the committed `config/ngn.config.toml`). On testnet no USDC is needed: step 0 mints a
   million to the signing account.

## Step 0, mocks (Base Sepolia only)

```
make deploy-mocks-simulate CHAIN_ID=84532 CURRENCY=ngn
make deploy-mocks          CHAIN_ID=84532 CURRENCY=ngn
```

Deploys the four dependencies Base Sepolia does not have: `MockUSDC` (6 dp, open mint, mints a
million to the signing account), `MockAggregator` for the NGN/USD feed (8 dp, opens at 75,576,
`autoRefresh` so it never goes stale), `MockFiat` for the rwaFiat leg (cNGN, 6 dp, open mint, mints
a starter balance to the signing account), and `MockERC4626`, a plain OpenZeppelin vault over the
mock USDC as the AYC venue.

Refuses a chain whose network config maps a real USDC or AYC vault (so Base mainnet), and any
sender but `[owner].address`. Prints `USDC=` and `VAULT=`, which are steps 1's and 3's arguments,
and the `rwa` / `oracle` pair to record in `config/ngn.config.toml`'s `[currency.<chainId>]` table,
which step 4 reads. The mocks are testnet-only by
construction: the open mints and the settable answer are exactly what makes them unusable
elsewhere.

## Step 1, genesis

```
make deploy-vifi-simulate CHAIN_ID=84532 USDC=<MockUSDC>   # or 8453
make deploy-vifi          CHAIN_ID=84532 USDC=<MockUSDC>
```

Deploys, in one broadcast: the six delegatecalled libraries, `VifiGovernance` (the role table),
`MetaVifi` (the singleton core), the vpAMM door (`VpammHook`, D108, mined with the core's own
address), `ViFiFactory` bound to it, `VifiKeeper` (D104, the sole non-swap lock opener, bound to
`KEEPER_ROLE`), and `MetaVifiFloatStrategy`, which is the `vifiUSDC` an LP deposits into, bound
to the core.

`VifiGovernance` comes first because the core takes its address as a constructor immutable and
cannot be re-pointed. Its constructor appoints the five holders from `[governance]`, and
`bindMetaVifi`, `bindFactory` and `bindKeeper` then write the role-to-selector table before any
gated call. `VifiKeeper` itself comes after the factory, since its constructor reads
`meta.governance()` and `meta.poolManager()` off the core and takes the factory directly.

`USDC=` is the escrow asset, resolved by the per-chain rule: unset on Base mainnet (Circle's USDC),
step 0's `MockUSDC` on Base Sepolia, which is what lets the testnet fund a mainnet-sized provision.
A Sepolia run without it is refused rather than bound to Circle's testnet USDC. USDC is the escrow
asset and never a pool leg, so the pools are unaffected either way.

The libraries come first and need no flag. `MetaVifi` carries thirty-four link-time placeholders,
so it cannot be deployed unlinked; forge predeploys the libraries by CREATE2 through the
deterministic-deployment proxy and patches the addresses in, which is why no `--libraries` flag
appears anywhere. A redeploy reuses the same addresses. Pinning a wrong address via `--libraries`
is refused by `Deploy.checkLibraryLinks`.

Guards, all before the first transaction: sender equals `[owner].address` and
`[governance].admin`; the escrow asset resolves and holds code; the network's PoolManager and
PositionManager hold code; Yearn's TokenizedStrategy singleton holds code; all six libraries are
linked. Reads `[owner].address`, `[governance]`, `[governance.delays]`, `[governance.windows]`,
`[governance.caps]`, `[core].rr_max` and `[fees].max_gamma`.

## Step 2, fund the float

```
make fund-float-simulate CHAIN_ID=84532 STRATEGY=<vifiUSDC>
make fund-float          CHAIN_ID=84532 STRATEGY=<vifiUSDC>
```

Two `cast send`s, because the ERC-4626 deposit moves the asset with `transferFrom`: an approve
for the strategy, then `deposit(assets, receiver)`. The asset is read off the strategy itself
(`asset()`), so the approve cannot target another token, and the shares go to the signing account,
which must hold the USDC. `STRATEGY` is the `vifiUSDC` address step 1 printed, from this chain's
committed broadcast record. `FLOAT_AMOUNT` defaults to 100,000 USDC and takes a raw 6-dp integer
(`100000000000`).

The `-simulate` twin sends nothing: it reads the asset, the sender's balance, the current
allowance and the vault's `maxDeposit`, prints the shares the deposit would mint, and refuses a
deposit the wallet or the vault cannot take.

Required before step 4: `createCurrency` draws the whole provision out of the float. Not required
before step 3. On testnet the USDC is the mock step 0 minted to the signing account; on mainnet,
from wherever the LP holds it.

## Step 3, enrol the AYC venue

```
make enroll-ayc CORE=<MetaVifi> CHAIN_ID=8453
make enroll-ayc CORE=<MetaVifi> CHAIN_ID=84532 VAULT=<MockERC4626>
```

Deploys `ERC4626Adapter` over the venue and binds it with `setAdapter` in the same broadcast.

`VAULT=` follows the per-chain rule: unset on Base mainnet (`Addresses.MORPHO_PRIME_USDC`), the
step 0 mock on Base Sepolia. The adapter's asset is read off
the core, and its constructor refuses a vault whose `asset()` is not that USDC, so a mismatched
vault fails at construction rather than at the first deposit.

**Warning: `deployIdle` can freeze swap exits.** `contraction` and the OTC reverse leg pay out of
the core's idle USDC only (D110) and revert `InsufficientIdle` when it is short, and nothing in this
build moves USDC back from the venue into idle. Deploying the idle balance stops every FT to USDC
exit until USDC reaches the core again. Keep enough idle for expected exits until the vault
vertical lands the idle floor and the refill door.

`setAdapter` is one-shot: a second call reverts and there is no re-point. It is the Curator's
door, so the signer must hold the Curator role with no execution delay (see Prerequisites). Reads
`[owner].address` and `[ayc].max_gain_bps`.

## Step 4, create the currency

```
make create-currency-simulate KEEPER=<VifiKeeper> CHAIN_ID=8453
make create-currency          KEEPER=<VifiKeeper> CHAIN_ID=8453
make create-currency          KEEPER=<VifiKeeper> CHAIN_ID=84532
```

Deploys `ChainlinkRateSource` over the chain's `oracle` and, each at its own mined CREATE2 salt,
`SSAMMHook` (at `[currency.ssamm] commitment_lock`, `tau`, D117) and `VarqHook` (D107), then calls
`keeper.createCurrency`. That call registers the currency through the bound `ViFiFactory` and, in
the same lock, seeds the genesis Guarantor leg (D116): it deploys the vFiat (the FT) and the RT,
opens both pools, mints the vpAMM position itself — the core calls `PoolManager.modifyLiquidity`
directly at salt `0`, full range, inside the same lock (D109); there is no PositionManager call
and no NFT — mints the Issuer's `W_F` of vFiat and draws the provision from the float, then pulls
the Issuer's matching rwaFiat and deposits both for the Issuer's genesis Guarantor shares (step 5).

`VifiKeeper.createCurrency` is the Curator's door, so the signer must hold the Curator role with
no execution delay (see Prerequisites). Reads `[owner].address` and `[oracle].max_age`, the rate
source's staleness bound, from `config.toml`.

The `-simulate` twin is the currency-file validator: it echoes every resolved value and runs
`GenesisMath`'s refusals (a zero premium, an infeasible premium) before anything is deployed. Run
it first. A float short of the provision reverts `DrawExceedsMax` here, in simulation, and an
Issuer allowance short of the genesis rwa amount reverts `"issuer approval"` before either hook is
deployed (`Deploy.previewSeedRwaAmount` mirrors `ViFiFactory.seedAmounts`'s formula; the currency
has no `id` yet for `seedAmounts` itself to read).

`KEEPER` is the only other argument: `VifiKeeper.factory` and `.metaVifi` are its own public
immutables, so the factory and the core are read off it rather than passed separately. The
currency is `CURRENCY`, a name selecting `config/<CURRENCY>.config.toml` with the shared schema,
defaulting to `ngn`. `config/ngn.config.toml` is the currency on every chain, and its
`[currency.<chainId>]` table is what it pairs against here: on Base mainnet cNGN and Chainlink's
`NGN / USD`, on Base Sepolia the step 0 `MockFiat` and `MockAggregator`. Both chains provision
100,000 USDC; the testnet float holds the mock, so it carries the mainnet figure. Both table
addresses must hold code, which is checked before the broadcast since no compiler checksums a TOML
value.

## Step 5, the Issuer's leg

Run this BEFORE step 4. `VifiKeeper.createCurrency` seeds the ssAMM inside the lock that registers
the currency (D116): the core keeps the genesis `W_F` of vFiat it mints, and the keeper pulls the
value-matched rwaFiat, `W_F / 10^(18 - decimals)`, from the Issuer onto the core, then deposits
both for the Issuer's genesis Guarantor shares. So the Issuer must hold that rwaFiat and have
approved `VifiKeeper` for it before registration; without either, `createCurrency` reverts.
`ViFiFactory.seedAmounts(id)` reports both amounts for a registered currency.

`W_F` is about a tenth of the provision priced at the parallel rate
(`iota * provision * (O_R + I_R) / 1e18`), so it is 13.89M cNGN for NGN and 33.28M cCOP for COP,
NOT the 100,000 USDC provision (that is the escrow leg, `Delta^gen_U`). The step 0 starter mint
does not cover it. On testnet, top the Issuer up from the mock's open mint:

```
make mint-rwa-fiat CHAIN_ID=84532 RWA_FIAT=<MockFiat> RWA_FIAT_AMOUNT=<W_F / 10^(18 - decimals)>
```

`mint-rwa-fiat` is testnet-only: it calls the mock's open `mint`. On mainnet the Issuer funds the
leg from their own cNGN balance, and no target mints for them.

The genesis shares are ordinary Guarantor shares: the Issuer leaves through
`VifiKeeper.requestRemoveLiquidity` and, after the commitment lock `tau`
(`[currency.ssamm] commitment_lock`), `VifiKeeper.removeLiquidity` (D117).

## Step 7, the read lens

```
make deploy-lens-simulate CORE=<MetaVifi> CHAIN_ID=84532
make deploy-lens          CORE=<MetaVifi> CHAIN_ID=84532
```

Deploys `ViFiLens` over the live core: the named read layer the frontend and the tests consume
(the spec's StateView pattern). Every getter is a live read over the core's own public surface -
`aU()`, `currency(id)` - so the lens assumes no storage layout and writes nothing to the core.

No core-side binding and no owner gate: the lens is unprivileged, stateless and replaceable, so
any account may deploy it and a redeploy supersedes the old one with no core change. Consumers
pin it by address. `CORE` is the only input, refused (codeless) before the broadcast; the one
live read the script makes through the lens is the self-test that can fire.

## Adding a currency (a second VFE)

The live system takes further currencies without a redeploy. A currency is one TOML plus one
registration call against the already-bound factory; the core appends it to its registry and
nothing else is rewired.

1. **Deploy the fiat leg and feed** (Base Sepolia only; a real chain already has them). The NGN
   mocks are per currency, so a second currency needs its own pair:

   ```
   make deploy-currency-mocks-simulate CHAIN_ID=84532 CURRENCY=cop
   make deploy-currency-mocks          CHAIN_ID=84532 CURRENCY=cop
   ```

   The fiat name, symbol and decimals, and the feed's opening answer, all come from the currency
   file; the script prints the two addresses to copy into the `[currency.84532]` `rwa` / `oracle`
   keys.

2. **Fund the float** for the new provision, the way step 2 does. `createCurrency` draws the whole
   provision from `A_U`, so the float must hold it first.

3. **Register**, with the currency's TOML:

   ```
   make create-currency-simulate CURRENCY=cop KEEPER=<VifiKeeper> CHAIN_ID=84532
   make create-currency          CURRENCY=cop KEEPER=<VifiKeeper> CHAIN_ID=84532
   ```

4. The Issuer's leg (step 5) is funded and approved BEFORE this registration, which seeds it.

`CURRENCY` defaults to `ngn`, so the existing targets are unchanged, and one name selects the
whole file: `config/<CURRENCY>.config.toml`. `test/AddCurrency.t.sol` rehearses the whole flow
against the deployed Sepolia system on a fork.

## Post-deployment smoke test

There is no deployed swap entry to smoke-test yet. `expansion` and `contraction` are permissionless
and run inside the caller's own v4 lock, paying through `IVarqCallback` (D105). The VARQ pool that
lets a stock Universal Router walk the two-hop route lands with the VARQ hook, and this section is
rewritten with it.

## Integrator notes

- Settle first for a direct FT to USDC sell. `VarqHook` takes the swap's input out of the
  PoolManager inside `beforeSwap`, before a swap-first router settles it. For FT the PoolManager
  holds only the vpAMM's `Y_F` plus the ssAMM's FT, so a swap-first trade larger than that reverts.
  Settling the FT by its explicit amount before the swap (v4 router `SETTLE` ahead of the swap rather
  than `SETTLE_ALL` after it) has no such bound.

## Rented against mocked

| Dependency | Base mainnet (8453) | Base Sepolia (84532) |
|---|---|---|
| USDC | Circle USDC | `MockUSDC` from step 0, so the float holds 100,000 |
| Uniswap v4 PoolManager, PositionManager | rented | rented |
| Yearn vault factory, TokenizedStrategy singleton | rented | rented, same addresses |
| Deterministic-deployment proxy (CREATE2) | canonical | canonical, same address |
| cNGN, the rwaFiat leg | the real token | `MockFiat` |
| NGN/USD feed | Chainlink `NGN / USD` | `MockAggregator` |
| AYC venue | Morpho Steakhouse Prime USDC | `MockERC4626` over the mock USDC |
| USDS, sUSDS, PSM3 | live, used by `SusdsAdapter` (no script deploys it) | absent, dropped |

`docs/sepolia-recon.md` records the evidence for every row and the reasons for each substitution.

## Where a deployed address lives

The committed record is `broadcast/<Script>.s.sol/<chainId>/run-latest.json`: what was deployed,
with what calldata, in what order. Read upstream addresses (`CORE=`, `FACTORY=`, `KEEPER=`) from
there or from the chain. Reports under `output/` are disposable logs of the last run and are never a
source of truth. On-chain, `MetaVifi.currency(id)` answers the whole registry entry, including
`vpammKey`, the vpAMM's `PoolKey` — the core holds that position itself, at salt `0`, full range
(D109), so there is no NFT and no `tokenId` to look up.

### Per-chain deployed index

`deployments/<chainId>.md` carries the human-readable index for a chain (`deployments/84532.md`
for Base Sepolia): every core contract, and for each supported currency its currency id and its
per-currency contracts (rwaFiat, oracle, rate source, hook, FT, RT). It is an index only;
`broadcast/` above stays the authority.

## Config keys

| File | Key | Read by | Meaning |
|---|---|---|---|
| `config.toml` | `[owner].address` | every step | the signing key every script checks; must equal `[governance].admin` |
| `config.toml` | `[governance]` `admin`, `owner`, `curator`, `allocator`, `guardian` | step 1 | the five role holders; the committed file names one address for all five |
| `config.toml` | `[governance.delays]` `curator`, `grant` | step 1 | the Curator's execution delay; the delay before any new appointment takes effect |
| `config.toml` | `[governance.windows]` `admission_execution`, `pause_max`, `defend_window` | step 1 | how long a scheduled call stays executable; the longest single Guardian pause; the period the Allocator's defend cap is measured over |
| `config.toml` | `[governance.caps].defend_cap_bps` | step 1 | the share of `E_U` the Allocator may spend on defends per window |
| `config.toml` | `[governance.todo]` | nothing | an index of settings governance will own, with their issues; not configuration |
| `config.toml` | `[fees].max_gamma` | step 1 | the factory's ceiling on a currency's fee rate `gamma`, WAD |
| `config.toml` | `[oracle].max_age` | step 4 | canon's `tau_stale`: how old a rate print may be before the rate source refuses it |
| `config.toml` | `[core].rr_max` | step 1 | canon's `RR^max`, WAD; `convertExcessHeadroom` harvests above it |
| `config.toml` | `[ayc].max_gain_bps` | step 3 | ceiling on a venue's reported gain over its cost basis |
| `config.toml` | `[ayc].susds_max_premium_bps` | nothing here | belongs to `SusdsAdapter`, which no script deploys |
| `config/ngn.config.toml` | `[currency]` `currency_name` | step 4 | the NGN code, which both legs' metadata and the registry id derive from |
| `config/ngn.config.toml` | `[currency]` `issuer`, `theta_min`, `genesis`, `fee`, `ssamm`, `vpamm` | step 4 | the currency, the same on every chain |
| `config/ngn.config.toml` | `[currency.rwaFiat]` `name`, `symbol`, `decimals` | steps 0, 0b | the rwaFiat leg's metadata, for the testnet mock deploy |
| `config/ngn.config.toml` | `[currency.<chainId>]` `rwa`, `oracle`, `premium`, `oracle_open` | steps 0, 0b, 4 | what it pairs against and its rate assumptions on that chain |
| `.env` | `RPC_BASE`, `RPC_BASE_SEPOLIA`, `PASSWORD` | recipes | infra and secrets only |

`config.toml` and the currency files are hand-edited and read-only to scripts: `vm.writeToml`
would strip every comment in them, so no script writes them.
