# Deployment runbook

How the system is deployed, component by component, on Base mainnet (`8453`) and Base Sepolia
(`84532`). The steps are numbered in the order they must run. Each section briefs one step: what
it deploys, what it reads, and what it refuses.

Chain binding lives here, not in Solidity. Every recipe takes `CHAIN_ID=<id>`, resolves the RPC
from the `RPC_URL_<id>` table, and passes `--chain-id`, which forge checks against the RPC.
`CHAIN_ID` defaults to Base Sepolia. Env vars hold RPC URLs, the keystore password, and nothing
else; operator parameters come from `config.toml` and the currency files.

## Per-chain addresses

Two kinds of address differ between chains, and each has one home.

**The protocol's**, in `script/helpers/Deploy.sol`, over the constants in `src/utils/Addresses.sol`
(`docs/sepolia-recon.md` records how each was verified). `Deploy.networkConfig(chainId)` names the USDC,
PoolManager and AYC vault a network rents, with zero where it rents none, and
`Deploy.resolve` applies one rule to each argument a step takes:

| The network config... | The argument (`USDC=`, `VAULT=`) must be | Resolves to |
|---|---|---|
| maps the dependency | unset | the network's address |
| leaves it zero | set | the argument |

Either mismatch is refused before a transaction is sent, and the result must hold code. Base
mainnet maps everything, so it takes no arguments. Base Sepolia maps only the v4 PoolManager,
so it takes both, which are step 0 mocks. Circle's Sepolia USDC is deliberately
unmapped: its faucet cannot fund the provision. A chain with no network config gets an empty one
and is refused at the PoolManager check. Adding a network is one more branch in `networkConfig`.

**The currency's**, in `config/<currency>.config.toml`. A `[currency.<chainId>]` table carries what the
currency pairs against on that chain: `rwa` (the rwaFiat leg) and `premium`. The currency-global
`[currency]` table carries the rest, including `currency_name`, which both legs' metadata and the
registry id derive from. A chain with no table is refused before anything deploys. Adding a chain is
one more table.

## At a glance

| # | Step | Script | Chain | Leaves behind |
|---|---|---|---|---|
| 0 | Mocks | `00_SepoliaMocks.s.sol` | Base Sepolia | mock USDC, rwaFiat leg, AYC vault |
| 1 | Genesis | `DeployVifi.s.sol` | both | libraries, `VifiGovernance`, `MetaVifi`, the vpAMM door, `ViFiFactory`, `VifiKeeper`, `vifiUSDC` |
| 2 | Fund the float | Makefile `fund-float` (two `cast` sends) | both | USDC in `A_U`, callable by the core |
| 3 | Enrol AYC | `02_EnrollAYC.s.sol` | both | `ERC4626Adapter`, bound once and permanently |
| 3a | zk oracle | `DeployOracleGate.s.sol` (once per chain), `RegisterOracle.s.sol` then `BindProofRequest.s.sol` (once per currency) | both | one `OracleGate` and its `OracleZk` per chain, Curator selector bindings, currency admission at its genesis rate, then its proof request |
| 4 | Issuer leg | Makefile `mint-rwa-fiat` (testnet), the Issuer's exact approval of `VifiKeeper` | both | the rwaFiat step 5 seeds with |
| 5 | Create currency | `03_CreateCurrency.s.sol` | both | FT, RT, both pools (ssAMM at its configured `tau`), vpAMM position, the Issuer's genesis Guarantor shares |
| 6 | The router | `01_Router.s.sol` | both | `ViFiRouter`, bound one-shot; unlocks the user routes |
| 7 | The lens | `04_Lens.s.sol` | both | `ViFiLens`, the named read layer over the live core |

## Prerequisites

1. Foundry at the pinned version, and `git submodule update --init --recursive`.
2. A keystore account (`--account vifi`, password in `PASSWORD`) whose address equals
   `config.toml`'s `[owner].address`. Every numbered script refuses any other sender before
   broadcasting (`"script broadcaster is not owner"`).
3. **The signer must be the configured Admin, `[governance].admin`.** The core records no
   deployer: every gated door asks `VifiGovernance`, which step 1 deploys. Step 1's calls after
   that (`bindMetaVifi`, `bindKeeper`, `setFactory`, `setKeeper`, `setFloatStrategy`) are all
   the Admin's and all once-only, and it refuses any other signer before broadcasting
   (`"script broadcaster is not governance admin"`).

   The later steps call doors that belong to other roles but check the signer only against
   `[owner].address`: `setAdapter` (step 3) and `VifiKeeper.createCurrency` (step 5) are the
   Curator's, and
   `setRouter` (step 6) is the Admin's. They work only because the committed `config.toml`
   appoints one address to every role (caveat 7 in `DESIGN-governance.md`). They also call the
   Curator's doors directly, so they need `[governance.delays].curator = 0`. `register-oracle` and
   `bind-proof-request` (step 3a) are the same: they check the signer against
   `[governance].curator` and call the gate directly. A Curator with a delay is refused
   (`NotAuthorized`). It has to `schedule` the same call on `VifiGovernance`, wait the delay, then
   `execute` it; no recipe does that for it.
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

Deploys three dependencies Base Sepolia does not have: `MockUSDC` (6 dp, open mint, mints a
million to the signing account), `MockFiat` for the rwaFiat leg (cNGN, 6 dp, open mint, mints
a starter balance to the signing account), and `MockERC4626`, a plain OpenZeppelin vault over the
mock USDC as the AYC venue.

Refuses a chain whose network config maps a real USDC or AYC vault (so Base mainnet): the open
mints make the mocks testnet-only. Prints `USDC=` and `VAULT=`, which are steps 1's and 3's
arguments, and the `rwa` address to record in the currency file's `[currency.<chainId>]` table,
which step 5 reads.

## Step 1, genesis

```
make deploy-vifi-simulate CHAIN_ID=84532 USDC=<MockUSDC>   # or 8453
make deploy-vifi          CHAIN_ID=84532 USDC=<MockUSDC>
```

Deploys, in one broadcast: the five external libraries that carry part of `MetaVifi`'s own logic
(`AirlockLib`, `WaterfallLib`, `OtcLib`, `TerminationLib`, `GuarantorLib`), `VifiGovernance` (the role table),
`MetaVifi` (the singleton core), the vpAMM door (`vpAMMHook`, D108, mined with the core's own
address), `ViFiFactory` bound to it, `VifiKeeper` (D104, the sole non-swap lock opener, bound to
the core by the one-shot `setKeeper`, D112), and `MetaVifiFloatStrategy`, which is the `vifiUSDC` an LP deposits into, bound
to the core.

`VifiGovernance` comes first because the core takes its address as a constructor immutable and
cannot be re-pointed. Its constructor seats the deploy key in all five roles, so `bindMetaVifi`
and `bindKeeper` can write the role-to-selector table before any gated call. `VifiKeeper` itself
comes after the factory, since its constructor reads `meta.governance()` and `meta.poolManager()`
off the core and takes the factory directly. The last calls of the broadcast hand each role to its
`[governance]` holder.

`USDC=` is the escrow asset, resolved by the per-chain rule: step 0's `MockUSDC` on Base Sepolia,
which lets the testnet fund a mainnet-sized provision. USDC is never a pool leg, so the pools are
unaffected either way.

The libraries come first and need no flag. `MetaVifi` carries 29 link-time placeholders, one per
call site into the five libraries, so
it cannot be deployed unlinked; forge predeploys the libraries by CREATE2 through the
deterministic-deployment proxy and patches the addresses in, which is why no `--libraries` flag
appears anywhere. A redeploy reuses the same addresses. Pinning a wrong address via `--libraries`
is refused by `Deploy.checkLibraryLinks`.

Guards, all before the first transaction (the signer is covered in Prerequisites): the escrow
asset resolves and holds code; the network's PoolManager holds code; Yearn's TokenizedStrategy
singleton holds code; the five libraries are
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

Required before step 5: `createCurrency` draws the whole provision out of the float. Not required
before step 3.

## Step 3, enrol the AYC venue

```
make enroll-ayc CORE=<MetaVifi> CHAIN_ID=8453
make enroll-ayc CORE=<MetaVifi> CHAIN_ID=84532 VAULT=<MockERC4626>
```

Deploys `ERC4626Adapter` over the venue and binds it with `setAdapter` in the same broadcast.

`VAULT=` follows the per-chain rule (`Addresses.MORPHO_PRIME_USDC` on Base mainnet). The
adapter's asset is read off
the core, and its constructor refuses a vault whose `asset()` is not that USDC, so a mismatched
vault fails at construction rather than at the first deposit.

`setAdapter` is one-shot: a second call reverts and there is no re-point. It is the Curator's
door (see Prerequisites). Reads `[ayc].max_gain_bps`.

## Step 3a, zk oracle

Many currencies, one oracle pair per chain: every currency on a chain is admitted to the same
`OracleGate`, which applies each currency's own rate guard, and the gate's `OracleZk` verifies
Reclaim proofs for all of them. Each currency's oracle values live in its own
`config/<currency>.config.toml` `[zk_oracle]` table, and each key there carries a comment with its
meaning and allowed range. KES, BRL and TTD have oracle-only files until their VFEs are configured.
The off-chain feeder (`vifi-oraclezk-feeder`) creates the Reclaim proofs and submits them.

```
make deploy-oracle-simulate   CORE=<MetaVifi> CHAIN_ID=84532
make deploy-oracle            CORE=<MetaVifi> CHAIN_ID=84532
make register-oracle-simulate ORACLE_GATE=<OracleGate> CURRENCY=ngn CHAIN_ID=84532
make register-oracle          ORACLE_GATE=<OracleGate> CURRENCY=ngn CHAIN_ID=84532
# then, with the feeder's request in the currency file (the shipped files carry them):
make bind-proof-request-simulate ORACLE_GATE=<OracleGate> CURRENCY=ngn CHAIN_ID=84532
make bind-proof-request          ORACLE_GATE=<OracleGate> CURRENCY=ngn CHAIN_ID=84532
```

- `deploy-oracle` runs once per chain, signed by the Admin. It reads the core's `governance()`, so
  the gate answers to the same `VifiGovernance` as the core, and binds `registerCurrency`,
  `bindProofRequest`, and every guard setter to the Curator.
- `register-oracle` admits a currency at its `genesis_rate` with its guard, once. The genesis rate
  is a governance decision, so it needs no proof and no request JSON.
- `bind-proof-request` binds the proof request: the chain's official Reclaim verifier,
  `trusted_url_prefix`, and the hash of `request_parameters`. Only a proof of that exact request can
  publish, so nobody can prove a different number from the same site. Each currency file carries
  the feeder's fixed request, printed by its `print-request-params.js`; a change of one space is a
  different request. Until this call, `OracleZk` refuses every publish for the currency and the gate
  holds the genesis rate. When a bank changes its API, update the feeder's request, paste the new
  line, and run `bind-proof-request` again to replace the request.

Both are needed before step 5: the factory refuses a currency whose proof request is not bound
(`Factory__ProofRequestUnbound`), because no proof could ever move its rate.

Both per-currency targets are immediate Curator calls (see Prerequisites), and the gate refuses
any other caller in simulation. The core reads the gate through `IRateSource`: `rate(id)` is the
last accepted rate, and `isStale(id)` switches funding to `lambda = 1` once no print has been
accepted for `tau_stale`.

Once the request is bound, anyone holding a valid proof publishes with `OracleZk.publishRate`,
which also calls the gate's permissionless `poke(id)`. After a Curator retune, anyone can call
`poke(id)` to judge the latest published print again.

## Step 4, the Issuer's leg

Run this before step 5. `VifiKeeper.createCurrency` seeds the ssAMM inside the lock that registers
the currency (D116): the core keeps the genesis `W_F` of vFiat it mints, and the keeper pulls the
value-matched rwaFiat, `W_F / 10^(18 - decimals)`, from the Issuer onto the core, then deposits
both for the Issuer's genesis Guarantor shares. So the Issuer must hold that rwaFiat and have
approved `VifiKeeper` for it before registration; without either, `createCurrency` reverts.

`W_F` is about a tenth of the provision priced at the parallel rate
(`iota * provision * (O_R + I_R) / 1e18`), so it is 15.66M cNGN for NGN and 40.92M cCOP for COP
at the shipped genesis rates, NOT the 100,000 USDC provision (that is the escrow leg,
`Delta^gen_U`). The exact raw amount is
what step 5's simulate twin prints as `genesis seed rwa:` (it computes it with
`Deploy.previewSeedRwaAmount`, which mirrors `ViFiFactory.seedAmounts` before the currency has an
`id`), and the twin then reverts `"issuer approval"` until the approval below is in place. Once the
currency is registered, `ViFiFactory.seedAmounts(id)` reports the same figure.

1. **Fund the Issuer.** The step 0 starter mint does not cover the leg. On testnet, top the Issuer up
   from the mock's open mint:

   ```
   make mint-rwa-fiat CHAIN_ID=84532 RWA_FIAT=<MockFiat> RWA_FIAT_AMOUNT=<genesis seed rwa>
   ```

   `mint-rwa-fiat` is testnet-only: it calls the mock's open `mint`. On mainnet the Issuer funds
   the leg from their own cNGN balance, and no target mints for them.

2. **Approve `VifiKeeper` for exactly that amount**, from the Issuer's account:

   ```
   cast send <rwaFiat> "approve(address,uint256)" <VifiKeeper> <genesis seed rwa> --account <issuer> --rpc-url <rpc-url>
   ```

   **Approve the exact amount, never a standing or maximum allowance.** `createCurrency` pulls from
   whatever address the Curator names as the Issuer, using whatever allowance that address has
   given `VifiKeeper`, so any surplus can be pulled into another currency's genesis shares and
   locked there for `tau`. The same applies to Guarantors approving `VifiKeeper` for
   `addLiquidity`. The rate is read again at broadcast, so run step 5's simulate twin immediately
   before the broadcast; if the rate moved and the amount changed, re-approve the new figure.
   Replacing the allowance with the Issuer's direct consent is #235.

The genesis shares are ordinary Guarantor shares: the Issuer leaves through
`VifiKeeper.requestRemoveLiquidity` and, after the commitment lock `tau`
(`[currency.ssamm] commitment_lock`), `VifiKeeper.removeLiquidity` (D117).

## Step 5, create the currency

```
make create-currency-simulate KEEPER=<VifiKeeper> ORACLE_GATE=<OracleGate> CHAIN_ID=8453
make create-currency          KEEPER=<VifiKeeper> ORACLE_GATE=<OracleGate> CHAIN_ID=8453
make create-currency          KEEPER=<VifiKeeper> ORACLE_GATE=<OracleGate> CHAIN_ID=84532
```

Deploys `ssAMMHook` (at `[currency.ssamm] commitment_lock`, `tau`, D117) through the canonical
CREATE2 proxy at its mined salt, then calls `keeper.createCurrency` with the registered
`OracleGate`. That call registers the currency through the bound `ViFiFactory` and, in the same
lock, seeds the genesis Guarantor leg (D116): it deploys the vFiat (the FT) and the RT, opens both
pools, mints the vpAMM position itself (the core calls `PoolManager.modifyLiquidity` directly at
salt `0`, full range, D109; there is no NFT), mints the Issuer's `W_F` of vFiat and draws the
provision from the float, then pulls the Issuer's matching rwaFiat and deposits both for the
Issuer's genesis Guarantor shares (step 4). The report records the gate and its `OracleZk`.
`VifiKeeper.createCurrency` is the Curator's door (see Prerequisites).

The gate must have admitted the currency, have its proof request bound, and not be stale for it. Registration counts as the first
accepted print, so the gate stays fresh for `tau_stale` after it (3 days in the shipped files).
Create the currency inside that window, or after the gate accepts a proof.

The `-simulate` twin is the currency-file validator: it echoes every resolved value and runs
`GenesisMath`'s refusals (a zero premium, an infeasible premium) before anything is deployed. Run
it first. A float short of the provision reverts `DrawExceedsMax` here, in simulation, and an
Issuer allowance short of the genesis rwa amount reverts `"issuer approval"` before the hook is
deployed (`Deploy.previewSeedRwaAmount` mirrors `ViFiFactory.seedAmounts`'s formula; the currency
has no `id` yet for `seedAmounts` itself to read).

`KEEPER` and `ORACLE_GATE` are required; the factory is read off the keeper
(`VifiKeeper.factory` is its own public immutable). `CURRENCY` selects
`config/<CURRENCY>.config.toml` and defaults to `ngn`. The fiat leg must hold code, which is checked
before the broadcast since no compiler checksums a TOML value. Both chains provision 100,000 USDC.

## Step 6, the router

```
make deploy-router-simulate CORE=<MetaVifi> CHAIN_ID=84532
make deploy-router          CORE=<MetaVifi> CHAIN_ID=84532
```

Deploys `ViFiRouter` and calls the one-shot, Admin-gated `MetaVifi.setRouter` in the same
broadcast, so the signer must be the Admin (see Prerequisites). It can run any time after step 1
and is independent of steps 2 to 5, but it is the only door for user flows: `expansion` and
`contraction` are `onlyRouter`, so until it is bound nothing can mint or exit and `usdcToFiat` /
`fiatToUsdc` are unreachable.

No per-currency wiring follows it. The core approves the router inside each `expansion` and
`contraction` (`src/MetaVifi.sol:1056`, `:1181`), so a currency created before the router existed
works as soon as the binding lands. The routes themselves are permissionless: a test round trip is
one `cast send` each way, with `minFiatOut` / `minUsdcOut` as the only caller-chosen bounds.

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

1. **Deploy the fiat leg** (Base Sepolia only). A second currency needs its own fiat token:

   ```
   make deploy-currency-mocks-simulate CHAIN_ID=84532 CURRENCY=cop
   make deploy-currency-mocks          CHAIN_ID=84532 CURRENCY=cop
   ```

   The fiat name, symbol, and decimals come from the currency file. Copy the printed
   address into the `[currency.84532]` `rwa` key.

2. **Fund the float** for the new provision, the way step 2 does. `createCurrency` draws the whole
   provision from `A_U`, so the float must hold it first.

3. **Admit it to the chain's oracle gate** with `register-oracle` (step 3a) and the currency's TOML.
   The chain's gate already exists after the first currency; do not run `deploy-oracle` again.
   Then run `bind-proof-request` for it with the feeder's request in the file; step 5 refuses a
   currency without it.

4. **Fund and approve the Issuer's leg** for the new currency, the way step 4 does: run the
   registration's simulate twin below for the `genesis seed rwa:` figure, then approve `VifiKeeper`
   for exactly that amount from the Issuer's account (on testnet, `mint-rwa-fiat` it first).

5. **Create the currency**, step 5, with `CURRENCY=cop`.


## Post-deployment smoke test

After a currency's book is seeded, exercise both routes once with a small amount and record the
result in `deployments/<chainId>.md`'s round-trip table. It proves the router, the vpAMM and the
ssAMM are wired for that currency, end to end.

```
RPC=<rpc-url>; OWNER=<signer>; ROUTER=<ViFiRouter>
USDC=<the escrow asset>; RWA=<the currency's rwaFiat>; ID=<currency id>
MAX=0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff

cast send $USDC  "approve(address,uint256)" $ROUTER $MAX --account vifi --rpc-url $RPC
cast call $ROUTER "usdcToFiat(bytes32,uint256,uint256,address)(uint256)" $ID 500000000 0 $OWNER --from $OWNER --rpc-url $RPC   # reads fiatOut
cast send $ROUTER "usdcToFiat(bytes32,uint256,uint256,address)" $ID 500000000 0 $OWNER --account vifi --rpc-url $RPC
cast send $RWA   "approve(address,uint256)" $ROUTER $MAX --account vifi --rpc-url $RPC
cast send $ROUTER "fiatToUsdc(bytes32,uint256,uint256,address)" $ID <fiatOut> 0 $OWNER --account vifi --rpc-url $RPC
```

`500000000` is 500 USDC at 6 dp and `0` is the output floor, which a real run replaces with a
bound. The exit returns `500000000` less the ssAMM's and the exit's own rounding, one raw unit on
the deployments here. The USDC approve is once per chain; each currency needs one more, for its
`rwaFiat`. The router approves the FT to the core itself.

## Rented against mocked

| Dependency | Base mainnet (8453) | Base Sepolia (84532) |
|---|---|---|
| USDC | Circle USDC | `MockUSDC` from step 0, so the float holds 100,000 |
| Uniswap v4 PoolManager | rented | rented |
| Yearn vault factory, TokenizedStrategy singleton | rented | rented, same addresses |
| Deterministic-deployment proxy (CREATE2) | canonical | canonical, same address |
| cNGN, the rwaFiat leg | the real token | `MockFiat` |
| AYC venue | Morpho Steakhouse Prime USDC | `MockERC4626` over the mock USDC |
| Reclaim verifier | canonical Base verifier | canonical Base Sepolia verifier |
| USDS, sUSDS, PSM3 | live, used by `SusdsAdapter` (no script deploys it) | absent, dropped |

`docs/sepolia-recon.md` records the evidence for every row and the reasons for each substitution.

## Where a deployed address lives

The committed record is `broadcast/<Script>.s.sol/<chainId>/run-latest.json`: what was deployed,
with what calldata, in what order. Read upstream addresses (`CORE=`, `FACTORY=`) from there or
from the chain. Reports under `output/` are disposable logs of the last run and are never a
source of truth. On-chain, `MetaVifi.currency(id)` answers the whole registry entry, including
`vpammKey`, the key of the position the core holds directly (D109).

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
| `config.toml` | `[core].rr_max` | step 1 | canon's `RR^max`, WAD; `convertExcessHeadroom` harvests above it |
| `config.toml` | `[ayc].max_gain_bps` | step 3 | ceiling on a venue's reported gain over its cost basis |
| `config.toml` | `[ayc].susds_max_premium_bps` | nothing here | belongs to `SusdsAdapter`, which no script deploys |
| `config/ngn.config.toml` | `[currency]` `currency_name` | step 5 | the NGN name, which both legs' metadata and the registry id derive from |
| `config/ngn.config.toml` | `[currency]` `issuer`, `theta_min`, `genesis`, `fee`, `ssamm` (incl. `commitment_lock`, `tau`), `vpamm` | step 5 | the currency, the same on every chain |
| `config/ngn.config.toml` | `[currency.rwaFiat]` `name`, `symbol`, `decimals` | steps 0, 0b | the rwaFiat leg's metadata, for the testnet mock deploy |
| `config/ngn.config.toml` | `[currency.<chainId>]` `rwa`, `premium` | steps 0, 0b, 5 | fiat leg and premium for each chain |
| `config/<CURRENCY>.config.toml` | `[zk_oracle]` `trusted_url_prefix`, `request_parameters`, `genesis_rate`, `band_bps`, `move_budget_bps`, `tau_o`, `tau_m`, `tau_stale` | step 3a | genesis rate and gate policy (`register-oracle`); the proof request (`bind-proof-request`, which the Curator can rerun) |
| `Makefile` | `ORACLE_GATE` | steps 3a and 5 | the chain's gate, which `deploy-oracle` prints, for `register-oracle`, `bind-proof-request`, and `create-currency` |
| `.env` | `RPC_BASE`, `RPC_BASE_SEPOLIA`, `PASSWORD` | recipes | infra and secrets only |

`config.toml` and the currency files are hand-edited and read-only to scripts: `vm.writeToml`
would strip every comment in them, so no script writes them.
