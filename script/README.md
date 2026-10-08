# Deployment runbook

How the system is deployed, component by component, on Base Sepolia (`84532`), and on Base mainnet
(`8453`) once its governance Safes and currency tokens exist. The steps are numbered in the order they
must run. Each section briefs one step: what it deploys, what it reads, and what it refuses.

Official deployments run only from a release tag, and their record is committed afterwards on a
branch cut from it: see AGENTS.md "Deployments" and the `deploy-release` skill.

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
so it takes both, which are the step 0 mocks. Circle's Sepolia USDC is deliberately
unmapped: its faucet cannot fund the provision. A chain with no network config gets an empty one
and is refused at the PoolManager check. Adding a network is one more branch in `networkConfig`.

**The currency's**, in `config/<currency>.config.toml`. A `[currency.<chainId>]` table carries what the
currency pairs against on that chain: `rwa` (the rwaFiat leg) and `premium`. The currency-global
`[currency]` table carries the rest, including `currency_name`, which both legs' metadata and the
registry id derive from. A chain with no table is refused before anything deploys. Adding a chain is
one more table.

## Who does what

Three parties, and a step belongs to exactly one of them.

- **The deployer**, any keystore account. It runs genesis, which wires everything that is bound
  once, and sweeps every governance role to the Safes in the same broadcast; after that it holds no
  role. It also sends the permissionless steps: each currency's hooks, and the testnet float.
- **The Issuer**, the currency file's `issuer` (the deployer's address today). It approves
  `VifiKeeper` for exactly its genesis seed; admission pulls it and gives it the genesis Guarantor
  shares.
- **The Curator Safe**, `[governance.<chainId>].curator`. It admits each currency: a Transaction
  Builder batch that `prepare-currency` writes, which the Safe imports, signs and executes.

The other four roles are Safes too (`config.toml`); genesis needs none of their signatures.

## At a glance

| # | Step | Who | Target | Leaves behind |
|---|---|---|---|---|
| 0 | Mocks (Base Sepolia only) | deployer | `deploy-mocks`, `deploy-currency-mocks` | mock USDC, AYC vault, one rwaFiat per currency |
| 1 | Genesis | deployer | `deploy-vifi USDC= VAULT=` | libraries, `VifiGovernance`, `MetaVifi`, vpAMM door, `ViFiFactory`, `VifiKeeper`, `vifiUSDC`, `ERC4626Adapter` (bound), `OracleGate` + `OracleZk` (Curator doors mapped); every role on its Safe |
| 2 | The read lens | anyone | `deploy-lens CORE=` | `ViFiLens` |
| 3 | Fund the float | any LP | `fund-float STRATEGY= FLOAT_AMOUNT=` | USDC in `A_U` for every provision |
| 4 | The Issuer's approval, per currency | Issuer | `approve-issuer KEEPER= CURRENCY=` | an exact allowance to `VifiKeeper` |
| 5 | Hooks and the Curator batch, per currency | deployer | `prepare-currency KEEPER= ORACLE_GATE= CURRENCY=` | the ssAMM and VARQ hooks; `output/safe/<chainId>/<currency>-register-bind-create.curator.json` |
| 6 | Admission, per currency | Curator Safe | Safe{Wallet} → Transaction Builder, or a proposal in the Safe's queue | the currency: gate registration, proof request, FT, RT, three pools, genesis shares |
| — | Rebind a proof request | Curator Safe | `bind-proof-request ORACLE_GATE= CURRENCY=` | `output/safe/<chainId>/<currency>-rebind-proof-request.curator.json` |

The shipped currencies, their provisions and the Issuer's exact seed at each `genesis_rate`:

| Currency | File | Provision | `O_R` → `O_R + I_R` | Seed (`approve-issuer`) |
|---|---|---|---|---|
| NGN | `config/ngn.config.toml` | 100,000 USDC | 1,329 → 1,395.45 | 13,954,500 cNGN (`13954500e6`, 6 dp) |
| COP | `config/cop.config.toml` | 185,000 USDC | 3,306 → 3,471.3 | 64,219,050 cCOP (`64219050e6`, 6 dp) |
| TTD | `config/ttd.config.toml` | 250,000 USDC | 6.8 → 8.3 | 207,500 cTTD (`207500e18`) |
| ARS | `config/ars.config.toml` | 100,000 USDC | 1,540 → 1,600 | 16,000,000 cARS (`16000000e18`) |

Together they draw **635,000 USDC** from the float. The seed is `W_F = 0.1 * provision * (O_R + I_R)`
at the rwaFiat's own decimals; `test/CurrencyAdmission.t.sol` pins every figure against what
genesis actually pulls. ARS's oracle request is a provisional draft against BCRA's API (see its
file); it must match what the zk feeder prints before ARS is admitted.

## Prerequisites

1. Foundry at the pinned version, and `git submodule update --init --recursive`.
2. A keystore account (`--account vifi`, password in `PASSWORD`). Any account may run genesis and
   the permissionless steps; `approve-issuer` must be signed by the currency file's `issuer`.
3. `[governance.<chainId>]` in `config.toml` names the five holders. Genesis refuses a chain with no
   table, a zero holder, and an Admin or Owner with no code (they are expected to be multisigs).
4. `[governance.delays].curator = 0` for currency admission. The batch calls the Curator's doors
   directly; `prepare-currency` refuses a Curator on a delay (`"curator delay"`), whose calls would
   have to be scheduled first, a path not built yet. Genesis itself works at any Curator delay: the
   deploy key is seated without one, and the sweep hands the configured delay to the Curator Safe.
5. ETH for gas: the deployer's, and one Curator Safe signer's to execute each batch.
6. Each currency's `[currency.<chainId>].rwa` holds code. On Base Sepolia that is the step 0 mock,
   recorded in the file before the release is tagged.
7. On mainnet, USDC for the float, at least the sum of the provisions you are about to admit. On
   testnet no USDC is needed: step 0 mints a million to the signing account.

## Step 0, mocks (Base Sepolia only)

```
make deploy-mocks          CHAIN_ID=84532 CURRENCY=ngn   # MockUSDC, the cNGN MockFiat, MockERC4626
make deploy-currency-mocks CHAIN_ID=84532 CURRENCY=cop   # one more MockFiat per further currency
```

Each has a `-simulate` twin. The fiat name, symbol and decimals come from the currency file, so
cTTD and cARS are 18 dp; cNGN (the real Base cNGN's width) and the reused cCOP are 6 dp. The mints are open, so a
chain whose network config maps a real USDC or AYC vault is refused. Record each printed `rwa` in the
currency file's `[currency.84532]` table. Live on Base Sepolia today: `MockUSDC`
`0x7b0517D2fef353BeD26Dbe012cd7b0F089C48563`, `MockERC4626` `0x8d54c28C9bC204456c54C33e7e0304e1Ab0EbfC5`,
and 6-dp cNGN `0x40177725C6a68f33F483D1D702aC4aA6A9c0BFa2`.

## Step 1, genesis

```
make deploy-vifi-simulate CHAIN_ID=84532 USDC=<MockUSDC> VAULT=<MockERC4626>
make deploy-vifi          CHAIN_ID=84532 USDC=<MockUSDC> VAULT=<MockERC4626>
```

One broadcast, in the order the dependencies force (`Deploy.genesis`):

1. the six external libraries, predeployed by forge through CREATE2 (no `--libraries` flag; see the
   header of `DeployVifi.s.sol`);
2. `VifiGovernance`, with the signing key seated in all five roles;
3. `MetaVifi`, which takes the governance address as an immutable;
4. the vpAMM door, `vpAMMHook`, mined against the core's address (D108): one hook for every
   currency's vpAMM, admitting only the core;
5. `ViFiFactory(core, max_gamma, door)`, which checks the door's bits and core;
6. `bindMetaVifi`, the core's selector-to-role table, then the one-shot `setFactory`;
7. `VifiKeeper`, `bindKeeper` (its Curator and Allocator doors) and the one-shot `setKeeper` (D112);
8. `VifiUSDC` (vifiUSDC, the ERC-7540 share vault) and the one-shot `setVault`;
9. `ERC4626Adapter` over the vault and the one-shot `setAdapter`: one venue, forever;
10. `OracleGate`, whose constructor deploys `OracleZk`, and `bindOracleGate`, which maps its
    registration, proof-request and guard doors to the Curator;
11. `sweepRoles`: each role granted to its Safe (the Curator's delay carried), the deploy key
    revoked, Admin last.

Every pointer bound here is bound once, by the deployer, because it is part of the protocol existing
at all; every later governed call is a Safe's. Guards before the first transaction: the governance
table (above), the escrow asset and AYC vault resolve and hold code, the PoolManager holds code, and
the libraries are linked. Also reads `[vault_fees]` and `[vault_epochs]`, the Curator's two vifiUSDC
parameter rows, which `bindVaultGovernance` writes before the sweep.

Read the addresses from `broadcast/DeployVifi.s.sol/<chainId>/run-latest.json`.

## Step 2, the read lens

```
make deploy-lens-simulate CORE=<MetaVifi> CHAIN_ID=84532
make deploy-lens          CORE=<MetaVifi> CHAIN_ID=84532
```

Deploys `ViFiLens` over the live core: the named read layer the frontend and the tests consume.
Every getter is a live read over the core's public surface, so the lens assumes no storage layout.
It is unprivileged, stateless and replaceable: any account may deploy it and a redeploy supersedes
the old one. `CORE` is the only input, refused if codeless. It needs no currency to exist:
every getter reads the core live, so currencies admitted later appear in it as they land, and it
goes out straight after genesis.

## Step 3, fund the float

```
make fund-float-simulate CHAIN_ID=84532 STRATEGY=<vifiUSDC> FLOAT_AMOUNT=635000000000
make fund-float          CHAIN_ID=84532 STRATEGY=<vifiUSDC> FLOAT_AMOUNT=635000000000
```

Two `cast send`s: approve the strategy for its own `asset()`, then `deposit(assets, receiver)`, with
the shares to the signer. The simulate twin sends nothing and refuses a deposit the wallet or the
vault cannot take. Every admission draws its whole provision out of the float, so fund the sum of the
provisions you are about to admit (635,000 USDC for the four above).

## Step 4, the Issuer's approval

```
make approve-issuer-simulate CHAIN_ID=84532 KEEPER=<VifiKeeper> CURRENCY=ttd
make approve-issuer          CHAIN_ID=84532 KEEPER=<VifiKeeper> CURRENCY=ttd
```

Signed by the file's `issuer`; anyone else is refused. It approves `VifiKeeper` for exactly the
seed at `genesis_rate` (`Deploy.seedAmountAtGenesis`), which is exact because the admission batch
registers the gate and creates the currency in one transaction. On a chain whose network config maps
no USDC (the testnet mocks) a short balance is minted first; anywhere else it is refused.

**Never approve more.** `createCurrency` pulls from whichever address the Curator names as the
Issuer, so a surplus allowance can seed a currency its owner did not choose (#235, which replaces
the allowance with the Issuer's direct consent).

## Step 5, prepare the admission

```
make prepare-currency-simulate CHAIN_ID=84532 KEEPER=<VifiKeeper> ORACLE_GATE=<OracleGate> CURRENCY=ttd
make prepare-currency          CHAIN_ID=84532 KEEPER=<VifiKeeper> ORACLE_GATE=<OracleGate> CURRENCY=ttd
```

Refused by name, before anything is deployed: a Curator Safe that does not hold the role or holds it
on a delay; a currency the gate already knows; a float short of the provision (run step 3); an
Issuer allowance short of the seed (run step 4); an `rwa` with no code.

Then it deploys the currency's two hooks through the CREATE2 proxy, each at a mined salt (a v4 hook's
permissions are its address bits): `ssAMMHook` at the file's `commitment_lock` (`tau`, D117) and
`VARQHook` (D107). It builds the batch, simulates it as the Curator against the state the broadcast
left, and writes `output/safe/<chainId>/<currency>-register-bind-create.curator.json`. Import only that file: the
simulate twin deploys nothing, so its batch names hooks that do not exist, and it writes it to
`<currency>-register-bind-create.curator.simulate.json` instead, never over the real one.

Re-running supersedes an unexecuted batch: the mine skips occupied addresses, so it deploys fresh
hooks and writes a new file. Only one batch can ever execute, since the id is refused on reuse.

## Step 6, the Curator Safe admits the currency

The batch is three calls, executed as one Safe transaction:

1. `OracleGate.registerCurrency(id, genesis_rate, guard)`: admits the currency to the gate and
   starts its staleness clock;
2. `OracleGate.bindProofRequest(id, request)`: the Reclaim verifier, `trusted_url_prefix` and the
   hash of `request_parameters`, so only a proof of that exact request can move the rate;
3. `VifiKeeper.createCurrency(params)`: registers the currency through the factory, deploys FT and
   RT, opens the ssAMM, VARQ and vpAMM pools, mints the core's vpAMM position (D109), draws the
   provision from the float, and seeds the Issuer's genesis Guarantor shares from its approval (D116).

One transaction, so there is no window between registration and creation for the gate to go stale,
and the seed is exactly what step 4 approved.

**Importing a batch.** In Safe{Wallet}, open the Curator Safe → Apps → Transaction Builder → drag in
the JSON. Check each decoded call against the list above: the targets are the `OracleGate` and
`VifiKeeper` from the genesis record, and the id is `keccak256("<CODE>")`. Create the batch and sign;
a second signer confirms (2 of 3); any signer executes and pays the gas. Record the Safe transaction
hash in `deployments/<chainId>.md`. `MetaVifi.navLP(id)` is non-zero once it has executed.

## Rebinding a proof request

When a bank changes its API, update the feeder's request, paste the new `request_parameters` line
into the currency file, and run:

```
make bind-proof-request ORACLE_GATE=<OracleGate> CURRENCY=ngn CHAIN_ID=84532
```

It sends nothing. It simulates `bindProofRequest` as the Curator and writes
`output/safe/<chainId>/<currency>-rebind-proof-request.curator.json` for the Curator Safe; the new request
replaces the old one. Anyone holding a valid proof then publishes with `OracleZk.publishRate`, which
calls the gate's permissionless `poke(id)`.

## Adding a currency

The live system takes further currencies without a redeploy. A currency is one file plus steps 0
(testnet), 3, 4, 5 and 6: copy `config/ttd.config.toml`, set its name, rwaFiat, provision, per-chain
`rwa` and `premium` (`I_R` = parallel - official, inside `GenesisMath`'s `I_R <= (2/3) * O_R` at
zeta = 0.5), and its `[zk_oracle]` table from the feeder. KES and BRL carry oracle values only.

## Post-deployment smoke test

There is no ViFi router. A trade is a two-hop v4 path in one unlock, and any v4 router can walk
it: USDC to fiat is the VARQ pool (`MetaVifi.currency(id).varqKey`, USDC to FT) then the ssAMM
(`ssammKey`, FT to rwaFiat); fiat to USDC is the reverse. After a currency's book is seeded, send
one small trade each way through the chain's stock Universal Router and record the result in
`deployments/<chainId>.md`'s round-trip table. It proves the VARQ pool, the vpAMM and the ssAMM
are wired for that currency, end to end.

- Approve Permit2 for USDC and the rwaFiat, then `Permit2.approve(token, UniversalRouter, ...)`.
- Quote with the chain's `V4Quoter.quoteExactInput` over the same path, and pass the quote as
  `amountOutMinimum`.
- `UniversalRouter.execute` with one `V4_SWAP` whose actions are `[SETTLE, SWAP_EXACT_IN,
  TAKE_ALL]` (or `[SWAP_EXACT_IN, SETTLE_ALL, TAKE_ALL]`). `test/UniversalRouter.t.sol` has the
  exact encoding, including the four-field `ExactInputParams` the deployed router decodes.

Exact-out works the same way, with `V4Quoter.quoteExactOutput` and `SWAP_EXACT_OUT`: the output
is exact and the input is rounded up, at most a few raw units over the least (D120).

## Integrator notes

- Settle first for a direct FT to USDC swap. `VARQHook` takes the swap's input out of the
  PoolManager inside `beforeSwap`, before a swap-first router settles it. For FT the PoolManager
  holds only the vpAMM's `Y_F` plus the ssAMM's FT, so a swap-first trade larger than that reverts.
  Settling the FT by its explicit amount before the swap (v4 router `SETTLE` ahead of the swap
  rather than `SETTLE_ALL` after it) has no such bound. The two-hop fiat to USDC route is
  unaffected: its FT is the ssAMM hop's output, which the PoolManager already holds.

## Rented against mocked

| Dependency | Base mainnet (8453) | Base Sepolia (84532) |
|---|---|---|
| USDC | Circle USDC | `MockUSDC` from step 0, open mint, so the float can hold every provision |
| Uniswap v4 PoolManager | rented | rented |
| (none) | — | vifiUSDC is first-party; the LP vault is no longer rented |
| Deterministic-deployment proxy (CREATE2) | canonical | canonical, same address |
| rwaFiat legs | cNGN, the real token (6 dp); others not yet | `MockFiat` per currency: cNGN and cCOP 6 dp, cTTD and cARS 18 dp |
| AYC venue | Morpho Steakhouse Prime USDC | `MockERC4626` over the mock USDC |
| Reclaim verifier | canonical Base verifier | canonical Base Sepolia verifier |
| USDS, sUSDS, PSM3 | live, used by `SusdsAdapter` (no script deploys it) | absent, dropped |

`docs/sepolia-recon.md` records the evidence for every row and the reasons for each substitution.

## Where a deployed address lives

The committed record is `broadcast/<Script>.s.sol/<chainId>/run-latest.json`: what was deployed,
with what calldata, in what order. Read upstream addresses (`CORE=`, `KEEPER=`, `ORACLE_GATE=`, `STRATEGY=`) from there or
from the chain. Reports under `output/` are disposable logs of the last run and are never a
source of truth. On-chain, `MetaVifi.currency(id)` answers the whole registry entry, including
`vpammKey`, the key of the position the core holds directly (D109).

### Per-chain deployed index

`deployments/<chainId>.md` carries the human-readable index for a chain (`deployments/84532.md`
for Base Sepolia): every core contract, and for each supported currency its currency id and its
per-currency contracts (rwaFiat, hooks, FT, RT) and the Safe transaction that admitted it. It is an
index only; `broadcast/` above stays the authority. A Safe's own transactions are not in `broadcast/`,
which is why their hashes are recorded there.

## Config keys

| File | Key | Read by | Meaning |
|---|---|---|---|
| `config.toml` | `[governance.<chainId>]` `admin`, `owner`, `curator`, `allocator`, `guardian` | steps 1, 5, rebind | the five role holders on that chain, Safes; genesis sweeps every role to them |
| `config.toml` | `[governance.delays]` `curator`, `grant` | step 1 | the Curator's execution delay (must be 0 for the direct batch); the delay before any new appointment takes effect |
| `config.toml` | `[governance.windows]` `admission_execution`, `pause_max`, `defend_window` | step 1 | how long a scheduled call stays executable; the longest single Guardian pause; the period the Allocator's defend cap is measured over |
| `config.toml` | `[governance.caps].defend_cap_bps` | step 1 | the share of `E_U` the Allocator may spend on defends per window |
| `config.toml` | `[governance.todo]` | nothing | an index of settings governance will own, with their issues; not configuration |
| `config.toml` | `[fees].max_gamma` | step 1 | the factory's ceiling on a currency's fee rate `gamma`, WAD |
| `config.toml` | `[core].rr_max` | step 1 | canon's `RR^max`, WAD; `convertExcessHeadroom` harvests above it |
| `config.toml` | `[termination]` | step 1 | the theta band and the cure window |
| `config.toml` | `[ayc].max_gain_bps` | step 1 | ceiling on a venue's reported gain over its cost basis |
| `config.toml` | `[ayc].susds_max_premium_bps` | nothing here | belongs to `SusdsAdapter`, which no script deploys |
| `config/<currency>.config.toml` | `[currency]` `currency_name`, `issuer`, `theta_min`, `genesis`, `fee`, `ssamm` (incl. `commitment_lock`), `vpamm` | steps 4, 5 | the currency, the same on every chain |
| `config/<currency>.config.toml` | `[currency.rwaFiat]` `name`, `symbol`, `decimals` | step 0 | the rwaFiat mock's metadata |
| `config/<currency>.config.toml` | `[currency.<chainId>]` `rwa`, `premium` | steps 4, 5 | fiat leg and `I_R` on that chain |
| `config/<currency>.config.toml` | `[zk_oracle]` `trusted_url_prefix`, `request_parameters`, `genesis_rate`, `band_bps`, `move_budget_bps`, `tau_o`, `tau_m`, `tau_stale` | steps 4, 5, rebind | the genesis rate, the gate's guard, and the proof request |
| `Makefile` | `USDC`, `VAULT`, `KEEPER`, `ORACLE_GATE`, `STRATEGY`, `FLOAT_AMOUNT`, `CURRENCY` | recipes | addresses from the genesis record, and per-run knobs |
| `.env` | `RPC_BASE`, `RPC_BASE_SEPOLIA`, `PASSWORD` | recipes | infra and secrets only |

`config.toml` and the currency files are hand-edited and read-only to scripts: `vm.writeToml`
would strip every comment in them, so no script writes them.
