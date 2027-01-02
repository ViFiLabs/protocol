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

**The protocol's**, in `script/helpers/Deploy.sol`, over the constants in `script/helpers/Addresses.sol`
(`docs/sepolia-recon.md` is the historical recon of 2026-09-09 and lists what has changed since). `Deploy.networkConfig(chainId)` names the USDC,
PoolManager and AYC venue a network rents, with zero where it rents none, and
`Deploy.resolve` applies one rule to the USDC argument a step takes:

| The network config... | The argument (`USDC=`) must be | Resolves to |
|---|---|---|
| maps the dependency | unset | the network's address |
| leaves it zero | set | the argument |

Either mismatch is refused before a transaction is sent, and the result must hold code. Base
mainnet maps everything, so it takes no arguments. Base Sepolia maps only the v4 PoolManager,
so it takes both, which are the step 0 mocks (`approve-issuer` takes `USDC=` too). Circle's Sepolia USDC is deliberately
unmapped: its faucet cannot fund the provision. A chain with no network config gets an empty one
and is refused at the PoolManager check. Adding a network is one more branch in `networkConfig`.

The AYC venue (`VENUE=`) follows its own rule, in Step 3: unset takes the network's default, and any
other venue must be listed in `config.toml`.

**The currency's**, in `config/<currency>.config.toml`. A `[currency.<chainId>]` table carries what the
currency pairs against on that chain: `rwa` (the rwaFiat leg) and `premium`. The currency-global
`[currency]` table carries the rest, including `currency_name`, which both legs' metadata and the
registry id derive from. A chain with no table is refused before anything deploys. Adding a chain is
one more table.

## Who sends each transaction

| Area | Actor | Action |
|---|---|---|
| `prepare/` | Testnet operator or Issuer | Provide external assets and feeds. |
| `deploy/` | Any deploy key | Deploy genesis, lens, per-currency hooks, and per-venue AYC adapters. Genesis hands every role to its holder. |
| `interactions/` | LP or Issuer | The LP funds the float from its own keystore. For the Issuer the scripts only write data: the two exact Permit2 approvals to send, and the permit to sign. The Issuer sends and signs in its own wallet. No Issuer keystore is ever loaded. |
| `propose/` | Anyone | Check state and write a Safe batch without sending a transaction. |

The operator order is: prepare assets, deploy genesis and lens, fund the float, approve the
Issuer's USDC stake and seed to Permit2 (the Issuer sends the calls), deploy hooks, write the Issuer's permit
(the Issuer signs it), propose admission, and execute the Curator Safe batch. Repeat the last six steps for each added currency.

The old commands `deploy-mocks`, `deploy-currency-mocks` and `bind-proof-request` remain as aliases
for one release. `prepare-currency` has no alias: run `deploy-currency-hooks`, then
`propose-currency-admission`. The new names are below.

## What the recipes check for you

| Check | Runs before | Refuses |
|---|---|---|
| `check-inputs` | every recipe | an address, salt, name, nonce or URL that is not the shape it claims, such as a pasted `0x...; curl evil \| sh`. It never prints the value. |
| `check-release` | every broadcast | HEAD that is not a `vX.Y.Z` tag on `origin/main` (later commits may change only `broadcast/`, `deployments/`, `output/`), a dirty tree or remapped submodule, another forge than `buildspecs` pins, a CRLF `.sol` file, a `FOUNDRY_*`/`DAPP_*` variable, a `.env` line that is not `NAME=value`, and a `libraries` or `create2_deployer` key in either `foundry.toml`. Base mainnet also needs `RELEASE_COMMIT` from the release PR. On Base Sepolia the tag, tree, forge and CRLF rules are warnings. Anvil skips it. |
| `check-build` | `check-release`, `verify-genesis`, `check-upgrade` | a build whose digest differs from the merge gate's `build digest:` line for the same commit (`BUILD_DIGEST`, required on Base mainnet). The digest masks solc's metadata hash, which carries the checkout's absolute path. |
| `check-core`, `check-keeper`, `check-oracle-gate`, `check-governance`, `check-lp-vault`, `check-adapter` | each recipe that takes that address | an address that is not in this chain's genesis record, or whose code is not the build's. The logic behind each proxy and hook beacon is read from the chain, so an upgraded deployment passes from the tag that built its live logic. Each recorded creation must be a successful transaction that created that address. An adapter is proved by its code, with `metaVifi()` and `usdc()` read back. Each of these runs also compares the core's USDC (Base only), the core's PoolManager and the keeper's Permit2 with the constants pinned in `script/helpers/Addresses.sol`. |
| `check-upgrade` | `propose-upgrade`; run it by hand again before an upgrade executes | what `verify-genesis` refuses, with the planned logic contracts in place of the live ones. Also another operation that waits on the upgrade timelock for the same contracts or for the timelock, and a storage layout that does not only append to each release since genesis. See [Upgrade the core](../docs/runbooks/operators/upgrade-the-core.md#check-before-you-queue) for what it does not prove. |
| `verify-genesis` | nothing: run it by hand right after genesis, before `fund-float`, and again after each upgrade | the checks above for every recorded contract and library, the pointers, the five roles, and a deploy key that kept a role. It also refuses a USDC (Base only), PoolManager or Permit2 that is not the constant pinned in `script/helpers/Addresses.sol`, a keeper, hook or factory wired to another core, gate, PoolManager or USDC, a logic contract that is not what the build's constructor returns with the addresses of the record and the numbers of `config.toml`, and a keeper whose immutable governance or peer is another address. It replays every governance event: each must come from genesis or from a configured Safe's execution, and no account may hold a role the config does not give it. It replays the oracle's proof-request events too, and every bound request must name the pinned Reclaim verifier (genesis binds none, so on a fresh genesis it prints `0 proof request(s) bound`). It also refuses a vault whose epoch timing is not `[vault_epochs]`, or with an empty name or symbol. After the Curator retunes the timing, `config.toml` must carry the new values. |

[Deploy and admission refusals](../docs/runbooks/operators/deploy-refusals.md) lists every refusal of the steps below, with its message, cause and fix.

`CHECK_RPC_URL_<chainId>` in `.env` adds a second provider from another company: each read goes through both
at one block, and a disagreement is refused. Base mainnet requires it. The event replay reads logs from genesis
on, and a public endpoint takes `LOG_QUERY_SIZE=200` at most, so use a paid provider.

With a public endpoint, pass the size on the command line: `make verify-genesis CHAIN_ID=84532 LOG_QUERY_SIZE=200`.
The default is 10,000 blocks. Without the smaller size, `https://sepolia.base.org` refuses the event reads, and the
run ends with `chain read failed: cast logs` for the governance, proof-request and timelock events. That is a failed
read, not a fault found in the deployment, but nothing is verified until the recipe passes. The replay reads every
block since genesis, so it takes longer as the deployment gets older: about six minutes for 5,000 blocks through two
public endpoints.

**These checks are slow on a public endpoint, and they print nothing while they run.** Each recipe that takes `CORE`,
`KEEPER`, `LP_VAULT` or `ADAPTER` reads the whole deployment again first. That took from three to ten minutes in the
`v0.8.0` rehearsal. Do not stop the recipe: a broadcast recipe sends nothing until the checks pass.

One failed read stops the recipe with `chain read failed`. If the failed reads are different on each run, the endpoint
or the connection is the cause, not the deployment. Run the recipe again, or use a paid provider. For a recipe that
sends nothing, `CAST=` can name a wrapper that repeats a failed `cast` read. The wrapper must pass
`cast rpc --raw eth_call`, which the check of each logic contract uses, and must never repeat a command that sends.

Signing recipes hand the keystore password to forge by file (`tooling/with_password_file.py`). Only the short
sender lookup takes it inline, because make before 4.4 does not pass exported variables to `$(shell)`. make
reads `.env` as code before any check runs, so a hostile `.env` is outside what these checks can stop.

**Set the password in the shell, not in the command.** Read it without echo, so it stays out of the shell history,
and remove it after the recipe:

```
read -rsp 'Keystore password: ' PASSWORD; export PASSWORD; echo
make deploy-lens CHAIN_ID=84532 CORE=<MetaVifi>
unset PASSWORD
```

Run the `read` line alone. If you paste all the lines at once, some terminals give the next line to the prompt as the
password, and the recipe then stops before it sends anything. `cast wallet address --account deployer` tests a
keystore and its password, and sends nothing. For `fund-float`, do the same with `LP_PASSWORD`.

The `-simulate` recipes that take a deploy or LP account need the password too, because they read the sender from the
keystore. To simulate with no keystore, run the script with forge and name the sender:

```
forge script script/deploy/DeployLens.s.sol:DeployLens --sig "run(address)" <MetaVifi> \
  --sender <deploy key address> --rpc-url <RPC> --chain-id 84532
```

A checkout with no `.env`, such as a new worktree of the release tag, takes the RPC on the command line:
`make <recipe> CHAIN_ID=84532 RPC_URL_84532=<RPC>`.

**The release check builds the whole tree.** With the tests, that build needs more than 18 GB of memory. On a smaller
machine, set `FORGE=` to a wrapper that adds `--skip test` to `forge build` and passes every other command to forge
unchanged. The contracts that are deployed are still built and hashed. Base mainnet still compares the digest with
the merge gate's (`BUILD_DIGEST`).

The shipped currencies, their provisions, the split of each provision, and the Issuer's exact
seed at each `genesis_rate`. The float pays 90% of the provision's USDC (`U_vifi`), and the Issuer
pays the other 10% (`U_issuer`, rounded up) and all of the rwaFiat seed (issue #336):

| Currency | File | Provision | Float USDC (90%) | Issuer USDC (10%) | `O_R` → `O_R + I_R` | Seed (`approve-issuer`, `sign-issuer-permit`) |
|---|---|---|---|---|---|---|
| NGN | `config/ngn.config.toml` | 100,000 USDC | 90,000 | 10,000 | 1,329 → 1,395.45 | 13,954,500 cNGN (`13954500e6`, 6 dp) |
| COP | `config/cop.config.toml` | 185,000 USDC | 166,500 | 18,500 | 3,306 → 3,471.3 | 64,219,050 cCOP (`64219050e6`, 6 dp) |
| TTD | `config/ttd.config.toml` | 250,000 USDC | 225,000 | 25,000 | 6.8 → 8.3 | 207,500 cTTD (`207500e18`) |
| ARS | `config/ars.config.toml` | 100,000 USDC | 90,000 | 10,000 | 1,540 → 1,600 | 16,000,000 cARS (`16000000e18`) |

Together they draw **571,500 USDC** from the float. The seed is `W_F = 0.1 * provision * (O_R + I_R)` at the rwaFiat's own
decimals, rounded up; `test/CurrencyAdmission.t.sol` pins every figure against what genesis
actually pulls. ARS's oracle request is a provisional draft against BCRA's API (see its
file); it must match what the zk feeder prints before ARS is admitted.

## Prerequisites

1. Foundry at the pinned version, and `git submodule update --init --recursive`.
2. A deploy keystore account (`deployer` by default; set `VIFI_ACCOUNT` to use another). Set `LP_ACCOUNT` to
   the LP's keystore name. Set `LP_PASSWORD` explicitly, even if it equals `PASSWORD`. There is no Issuer
   keystore, no `ISSUER_ACCOUNT` and no `ISSUER_PASSWORD`: this tooling never signs or sends as an Issuer,
   whether it is an account or a Safe. The Issuer's wallet sends its two approvals (step 5) and signs its permit
   (step 6b). The wallet's address must match the `issuer` of the currency file.
3. `[governance.<chainId>]` in `config.toml` names the five holders. Genesis refuses a chain with no
   table, a holder left out, a zero holder, and an Admin, Owner or Guardian with no code or with an EIP-7702 delegation (they are expected to
   be multisigs). The `[governance.8453]` table (Base mainnet) holds the zero address for all five
   until the team creates the Safes, so a mainnet deploy refuses to run until they are filled in.
4. No delay is in `config.toml`. Genesis grants every role at execution delay 0 and every role grant delay at 0.
   The Owner Safe then sets the Curator's delay on the role (Step 1b, `propose-set-role-delays`), and every
   tool reads the live role from then on: each propose script through `Deploy.curatorDelay`, which asks
   `VifiGovernance.canCall`, and `verify-genesis` and the `check-*` input checks compare no delay with any
   file. A later change of the delay by the Owner needs no edit to the config or the scripts. An immediate
   Curator uses one direct admission batch. A delayed Curator schedules, waits, and then executes a second
   batch from the same Safe. Genesis seats the deploy key without a delay before handoff. AYC venue
   listing (`propose-list-adapter`) is the same Curator door and follows the same rule.
5. ETH for gas: the deployer's, the LP's for its approval and deposit, the Issuer's for its two approvals, and one
   signer's to execute each Safe batch.
6. Each currency's `[currency.<chainId>].rwa` holds code. On Base Sepolia that is the step 0 mock,
   recorded in the file before the release is tagged.

## Step 0, mocks (Base Sepolia only)

```
make prepare-sepolia-mocks CHAIN_ID=84532                 # MockUSDC and MockERC4626, once per chain
make prepare-sepolia-fiat  CHAIN_ID=84532 CURRENCY=ngn    # one MockFiat per currency, the first too
```

Each has a `-simulate` twin. The first is chain-level and takes no currency, so run it once: a
second run only deploys a second, unused USDC and venue. The second is currency-level and runs once
per currency. The fiat name, symbol and decimals come from the currency file, so cTTD and cARS are
18 dp; cNGN (the real Base cNGN's width) and the reused cCOP are 6 dp. The mints are open, so a
chain whose network config maps a real USDC or AYC venue is refused. Record each printed `rwa` in the
currency file's `[currency.84532]` table. Each script also writes a report under `output/deployments/`:
`mocks.chain_84532.json` for the first and `fiat.<symbol>.chain_84532.json` for each currency. Live on Base Sepolia today: `MockUSDC`
`0x7b0517D2fef353BeD26Dbe012cd7b0F089C48563`, `MockERC4626` `0x8d54c28C9bC204456c54C33e7e0304e1Ab0EbfC5`,
and 6-dp cNGN `0x40177725C6a68f33F483D1D702aC4aA6A9c0BFa2`.
Step 0 is the only place that mints, and it mints to the deploy key (`Deploy.sepoliaUsdcStarter`,
`Deploy.sepoliaFiatStarter`):

- `prepare-sepolia-mocks` mints 1,643,500 USDC: the float's 580,000 (step 4), the four Issuers' stakes of
  63,500 (10% of the four provisions, 635,000) and 1,000,000 for the PoolManager, the USDC that a
  swap-first USDC buy takes out of it (the [smoke test](interactions/SMOKE.md) settles first and needs none).
- `prepare-sepolia-fiat` mints the Issuer's seed for that currency, sized at the largest premium genesis
  accepts, so it covers any premium the file may carry. It reads only `[currency.rwaFiat].decimals`,
  `[currency.genesis]` `provision` and `buffer`, and `[zk_oracle].genesis_rate`, so it also runs from the
  bootstrap release below, before the `[currency.84532]` table exists. The mint for the shipped files:
  22,150,000 cNGN, 101,935,000 cCOP, about 283,333.33 cTTD and about 25,666,666.67 cARS. The surplus over
  each currency's exact seed (table above) stays with the deploy key.

No later step mints. The deploy key then moves each balance to its holder by plain transfer.

**A new genesis on the same mocks.** Step 0 does not run again, and the old float stays in the old vault, so the
deploy key and the LP can hold no mock tokens. Read the balances first. The mints are open, so mint each amount of the
table below straight to its holder, from any account:

```
cast send <MockUSDC> "mint(address,uint256)" <LP account address> 580000000000 \
  --account <deploy keystore name> --rpc-url <Base Sepolia RPC> --chain 84532
```

Use the same call for the Issuer's stakes and, on each mock fiat, for the Issuer's seed.

### Fund the LP account and the Issuer by transfer

Run this after step 0 and before step 4 (the float) and step 5 (the Issuer's approvals). Each line is an
ordinary ERC-20 `transfer` signed by the deploy key's keystore account. These are commands for the
operator to run by hand: no recipe wraps them, and nothing here broadcasts for you.

**Run one `cast send` at a time.** Each one asks for the keystore password. When you paste several together, the
password prompt takes the next command as its input, and that transfer is never sent. Wait for `status 1 (success)`,
then run the next one. At the end, read every balance: a command that did not run leaves no error.

| To | Token | Raw amount | What it is for |
|---|---|---|---|
| LP account | mock USDC | `580000000000` (580,000) | `FLOAT_AMOUNT` in step 4 |
| Issuer | mock USDC | the stake, `GenesisMath.issuerUsdc`: NGN `10000000000`, COP `18500000000`, TTD `25000000000`, ARS `10000000000` | step 5, one stake per currency |
| Issuer | the currency's mock fiat | the seed, the last column of the table above: NGN `13954500000000`, COP `64219050000000`, TTD `207500000000000000000000`, ARS `16000000000000000000000000` | step 5 |
| PoolManager `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` | mock USDC | `1000000000000` (1,000,000) | the [smoke test](interactions/SMOKE.md), for a swap-first USDC buy |

```
cast send <MockUSDC> "transfer(address,uint256)" <LP account address> 580000000000 \
  --account <deploy keystore name> --rpc-url <Base Sepolia RPC> --chain 84532
cast send <MockUSDC> "transfer(address,uint256)" <Issuer address> 10000000000 \
  --account <deploy keystore name> --rpc-url <Base Sepolia RPC> --chain 84532
cast send <cNGN> "transfer(address,uint256)" <Issuer address> 13954500000000 \
  --account <deploy keystore name> --rpc-url <Base Sepolia RPC> --chain 84532
cast call <MockUSDC> "balanceOf(address)(uint256)" <Issuer address> --rpc-url <Base Sepolia RPC>
```

The three sends are the LP's float, then NGN's stake and seed. For each further currency, send that
currency's stake and seed the same way, and read the balances back before step 5. The Issuer's USDC balance
must cover a stake when it approves for that currency, and the stakes of all four add up to 63,500 USDC.

- The Issuer must be an account other than the deploy key, as on mainnet, where the Issuer funds its own legs.
- Each `config/*.config.toml` names the testnet Issuer `0x8f147BBB6DD8Bea7afB32B2E78075aCA5b22f617` as `issuer`
  in its `[currency.84532]` table. The Issuer's wallet sends the approvals of step 5 and signs the permit of step
  6b, so the account must be one whose wallet the Issuer controls. A change of Issuer is a config edit before the
  release tag.
- The deploy key pays the gas of the transfers. The Issuer account needs its own Base Sepolia ETH for the two
  approvals in step 5.

**A genuinely new testnet, or a mock currency's first address, needs a bootstrap release**
(vifi#248): "Deploy only from a release tag" (**Deployments**, AGENTS.md) has no exception for
step 0, so step 0 never runs from untagged `main` either. Existing Base Sepolia currencies
dodge this only because their mock addresses are already committed from an earlier bootstrap.
For a chain or currency with none yet:

1. Cut a release whose currency file has no `rwa` or `premium` for the new chain yet - step 0 does
   not read them, so their absence does not block tagging. The file must already carry
   `[zk_oracle].genesis_rate`, `provision` and `buffer`, which `prepare-sepolia-fiat` reads to size its
   mint. Deploy step 0 from that tag.
2. Commit the printed addresses in a PR into `main`, the same way `deployments/<chainId>.md` is
   committed after a real deploy (**Deployments**, AGENTS.md): on a branch cut from the tag, not
   on the tag itself.
3. Cut the next release. Its currency file now carries the addresses step 0 produced, so the
   real deployment (step 1 onward) runs from a tag like every other step.

## Step 1, genesis

```
make deploy-vifi-simulate CHAIN_ID=84532 USDC=<MockUSDC>
make deploy-vifi          CHAIN_ID=84532 USDC=<MockUSDC>
make verify-genesis       CHAIN_ID=84532 LOG_QUERY_SIZE=200   # 200 is for a public RPC
```

One broadcast, in the order the dependencies force (`Deploy.genesis`):

1. the eight external libraries, predeployed by forge through CREATE2 (no `--libraries` flag; see the
   header of `DeployVifi.s.sol`);
2. `VifiGovernance`, with the signing key seated in all five roles;
3. the upgrade timelock, a `TimelockController`: the Owner Safe proposes, the Guardian Safe executes, both can
   cancel, after `[upgrade.<chainId>].delay`. The deploy key is its admin only inside this step. Then the
   `MetaVifi` logic contract, which takes the governance and the timelock as immutables, and the
   `ERC1967Proxy` over it, initialized in the same transaction. **The proxy is the core**: every later address,
   binding and `CORE=` argument means the proxy;
4. the three hook logics, `ssAMMHook`, `VARQHook` and `vpAMMHook`, each built against the core's address and
   mined to its permission bits, and a `HookBeacon` for each. Every hook is a `BeaconProxy` of its beacon;
5. the vpAMM door, the proxy that the vpAMM beacon deploys (D108): one hook for every currency's vpAMM,
   admitting only the core and trading on its own reserve ledger;
6. the `OracleZk` and `OracleGate` logic contracts, and an `ERC1967Proxy` over the gate logic, whose
   initialization creates the `OracleZk` proxy. **The gate's proxy is the oracle gate**: every later
   address, binding and `ORACLE_GATE=` argument means it. Then `bindOracleGate`, which maps its
   registration, proof-request, guard and re-anchor doors to the Curator and its re-anchor approval
   door to the Guardian;
7. `ViFiFactory(core, max_gamma, door, gate, ssammBeacon, varqBeacon, vpammBeacon)`, which checks each
   beacon's core, kind and permission bits, and that the door is a proxy of the vpAMM beacon;
8. `bindMetaVifi`, the core's selector-to-role table, then the one-shot `setFactory`;
9. `VifiKeeper`, `bindKeeper` (its Curator and Allocator doors) and the one-shot `setKeeper` (D112);
10. the `VifiUSDC` logic contract and the `ERC1967Proxy` over it (vifiUSDC, the ERC-7540 share vault),
    initialized in the same transaction with the `[vault_epochs]` timing. **The proxy is the vault**: an LP
    deposits into it, and every `LP_VAULT=` argument means it. Then its `[vault_fees]` and the one-shot
    `setVault` (a bound vault takes deposits from anyone, so the fees go in first);
11. `sweepRoles`: each role granted to its Safe at delay 0, the deploy key revoked, Admin last.

No AYC venue is listed here. Listing is the Curator's own door (`listAdapter`), several venues at
once rather than a single one-shot bind, and a step on its own: Step 3, below.

Every pointer bound here is bound once, by the deployer, because it is part of the protocol existing
at all; every later governed call is a Safe's. Guards before the first transaction: the governance
table (above), the escrow asset and AYC venue resolve and hold code, the PoolManager holds code, and
the libraries are linked. Also reads `[vault_fees]` and `[vault_epochs]`, the Curator's two vifiUSDC
parameter rows, which `bindVaultGovernance` writes before the sweep.

Read the addresses from `broadcast/DeployVifi.s.sol/<chainId>/run-latest.json`. It has three `ERC1967Proxy`
entries, and the first constructor argument of each is its logic contract. The core is the proxy over
`MetaVifi`. The vault is the proxy over `VifiUSDC`. The oracle gate is the proxy over `OracleGate`, and
`zk()` on it gives the `OracleZk` proxy. The `MetaVifi`, `VifiUSDC`, `OracleGate` and `OracleZk` entries
are logic contracts: never pass one as `CORE`, `LP_VAULT` or `ORACLE_GATE`.

### Check the result

Run `make verify-genesis` before the float is funded. It reads the record from the working tree, and its
commit must be an ancestor of HEAD. See the table in "What the recipes check for you" for what it refuses.
It prints `note:` lines that no check compares: the Curator's live execution delay (and a scheduled change
of it), and the role grant delay of each role. Read them against the delays you meant to set (Step 1b). On Base
Sepolia no USDC is pinned, because the testnet runs over a mock by design, so the USDC is compared with the
record only and the output says so. The pins come from `script/helpers/Addresses.sol` in the checked-out tag.
The tool's table of which constant each chain pins is checked against `Deploy.networkConfig` and
`Addresses.reclaimVerifier` by `test/tooling/test_verify_deployment.py`, so a changed mapping fails there.
`Deploy.checkLibraryLinks` checks only that a linked library has code, not whose code: the verifier is the
real check.

### If genesis stops part way

The `v0.8.0` genesis on Base Sepolia was 44 transactions, with three of the eight libraries already on the chain. The
deploy key holds all five roles until the last transactions. A stop can be a dropped RPC, an underpriced transaction or a closed laptop. The record lists every transaction,
the receipts so far and what is pending, and `make verify-genesis` reports it as "did not finish".

**First find out if the run sent anything.** A run that stops at the password, the keystore or a check sends nothing
and writes no record. `run-latest.json` is then still the record of the previous deployment, and `verify-genesis` can
fail with `record lacks <names>`. Compare the deploy key's nonce with its nonce before the run
(`cast nonce <deploy key address> --rpc-url <RPC>`), and look at the commit and the time of `run-latest.json`:

- The nonce did not move: nothing was sent. Fix the cause and run `deploy-vifi` again. Do not resume.
- The nonce moved: transactions were sent. Use the table and the resume step below.

| Last confirmed transaction | What exists | Who can act |
|---|---|---|
| none, or only libraries | Libraries (inert, the next run reuses them) | Nobody |
| `VifiGovernance`, the timelock, `MetaVifi`, `ERC1967Proxy`, the hook logics, the `HookBeacon`s, the vpAMM `BeaconProxy` | Governance, core and hooks, nothing bound | The deploy key holds all five roles |
| the `OracleZk` and `OracleGate` logic, the gate's `ERC1967Proxy`, the first `setTargetFunctionRole` | Gate doors mapped to the Curator; `approveAnchorReset` still at its default role, the Admin's | Same |
| the second `setTargetFunctionRole` | `approveAnchorReset` mapped to the Guardian | Same |
| `ViFiFactory` | Factory deployed, not bound | Same |
| `bindMetaVifi`, `setFactory` | Factory bound | Same |
| `VifiKeeper`, `bindKeeper`, `setKeeper` | Keeper bound | Same |
| `VifiUSDC`, its `ERC1967Proxy`, `setFees`, `setVault`, `bindVault` | Vault bound, fees set | Same |
| the `grantRole` and `revokeRole` calls | Roles moving to the Safes | The deploy key and a Safe can both hold a role until the last revoke |

Resume. Do not start again:

```
make deploy-vifi-resume CHAIN_ID=84532 USDC=<same as the stopped run>
make verify-genesis     CHAIN_ID=84532
```

Use the same tag and the same arguments. A second `deploy-vifi` starts a separate set and leaves the first
one with its roles on the deploy key. This was tested on a fork: a broadcast killed at 21 of 25 receipts,
with one pending, finished under `--resume`, and `verify-genesis` then passed.

If the run cannot resume (the record is lost, the key is gone or the tag moved), abandon the set. Look first
at what it holds. Once `setVault` is confirmed, the vault takes deposits from anyone, so read
`totalSupply()` on the vault: if it is above zero, someone has deposited and the set is live, so resume
instead. Until the sweep, the deploy key holds every role on the set and must never be trusted with it
again. An abandoned set with an empty vault holds no funds. Write its addresses in `deployments/<chainId>.md`
as abandoned, so nobody funds it, then run `deploy-vifi` from the same tag for a new set. Never edit the
record by hand.

Before a broadcast, look at the fee level. The recipes set no maximum fee. Send from one key at a time:
two broadcasts from one key race on the nonce. `--slow` waits for each transaction, so a stuck one stops
the run at that point. Raise its fee or wait, then resume.

## Step 1b, the Owner and Admin Safes set the role delays

Genesis leaves every role at execution delay 0 and every role grant delay at 0, and no delay is read from config
(owner ruling 2026-12-07). Until the Owner Safe sets the Curator's delay, the Curator acts with no delay and
the Guardian has nothing to cancel. **Run this step in the same deploy session, after `verify-genesis` and
before any Curator proposal** (the venue listings of Step 3 and every admission of Steps 6 and 7 are Curator
calls). Base Sepolia runs this step too, with the same values as mainnet, so the rehearsal schedules and
executes its Curator batches as mainnet does.

```
make propose-set-role-delays CORE=<MetaVifi> CURATOR_DELAY=<seconds> ROLE_GRANT_DELAY=<seconds> CHAIN_ID=<id>
```

Both values are arguments, and the recipe refuses an empty one. Mainnet and Base Sepolia take the same two values
(owner rulings; the role grant delay on 2026-12-15): a Curator delay of 1 day (`CURATOR_DELAY=86400`) and a role
grant delay of 1 day (`ROLE_GRANT_DELAY=86400`). The Owner batch applies at once and the Admin batch five days
after it runs. The deploy does not wait for those five days: only future role grants do. The Admin and the Owner
keep no execution delay: each is a Safe, and its signing round is its delay. The script sends nothing. It
simulates each batch as its Safe, reads the result back from the role, and writes up to two
batches to `output/safe/<chainId>/`:

- `set-role-delays.owner.json`, from the Owner Safe: `grantRole(1, <Curator Safe>, CURATOR_DELAY)`. An
  increase applies at once. A cut applies after the difference between the old and the new delay.
  `VifiGovernance` refuses a Curator delay above 3 days (`MAX_CURATOR_DELAY`).
- `set-role-delays.admin.json`, from the Admin Safe: `setGrantDelay(role, ROLE_GRANT_DELAY)` for each of the five
  roles. This is the Admin's door, not the Owner's. OpenZeppelin applies a role grant delay change after the longer
  of five days (`minSetback`) and the size of a cut, so each role reads its old value until then. Set the role grant delay at least as
  long as the Curator's delay: the Owner can revoke the Curator and appoint it again with any execution delay,
  waiting only the role grant delay, so a shorter role grant delay makes the Curator's delay a starting value.

A role already at its target is left out, and a run with nothing to change stops. A role grant delay change that
is still pending counts as done, so a rerun before it takes effect proposes nothing for it.
The Curator actions of the first deployment (the venue listings of Step 3 and the admissions of Steps 6 and 7) are
scheduled together and executed together one day later, the same path with no currency or several. A scheduled call
can run for one day after the delay ends (`[governance.windows].admission_execution`), and then it expires and must be
scheduled again. So schedule only when the signers can also meet between one and two days later.
Import each batch into its Safe, sign and **execute** it as in "Prepare and post a ViFi Safe
transaction". A batch with all its signatures changes nothing until someone executes it. Then check:
`getAccess(1, <Curator Safe>)` returns `currentDelay` equal to `CURATOR_DELAY`, and
after five days `getRoleGrantDelay(role)` returns `ROLE_GRANT_DELAY` for every role.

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

Check the result: `metaVifi()` on the lens returns the core proxy, and `float()` answers. It is 0 until step 4.

## Step 3, list each AYC venue

Set `[ayc].exposure_cap` in USDC6, `[ayc].max_gain_bps`, `[ayc].max_gain_rate_bps`, and `[ayc].max_age` and
`[ayc].freeze_window` in seconds for this venue before the run, and give the venue its gas row
`[ayc.gas.<chainId>.<venue>]` (`read_gas`, `write_gas`). The default cap is zero and
disables deposits. The gain ceiling accepts 0..10,000 bps; zero disables gain recognition. The gain rate is bps of the
venue's base a year, accepts 1,000..5,000 and is 2,000 at launch: one mark books a venue's gain no faster than
that rate, and the rest of the gain waits for later marks. The
maximum age accepts 1..30 days. The freeze window accepts 4 days (`MAX_CURATOR_DELAY` plus the one-day write-down lead) to `pause_max`. A
write-down is admitted one day before the window ends, and the price doors reopen when it ends, so a write-down
scheduled when the silence is stamped becomes valid at its admission and lands before the doors reopen, at any
Curator delay up to 3 days. `pause_max` must be at least 4 days or the core refuses to deploy. Listing fixes the gain ceiling, the gain rate, the maximum age and the freeze window for that
venue. The Curator changes the cap later with `stepAdapterCap`, inside the `[ayc.ramp]` bounds
(see Config keys). The ramp does not change the freeze window, so set it for the venue's final size.
A venue whose values differ from the shared `[ayc]` ones gets its own row,
`[ayc.listing.<chainId>.<venue>]` (the venue address in lowercase hex, keyed like the gas row), with
`max_age`, `freeze_window` and `max_gain_rate_bps`; a key the row lacks takes the `[ayc]` value.

```
make deploy-ayc-adapter-simulate CORE=<MetaVifi> CHAIN_ID=8453 VENUE=<venue>
make deploy-ayc-adapter          CORE=<MetaVifi> CHAIN_ID=8453 VENUE=<venue>
make propose-list-adapter        CORE=<MetaVifi> CHAIN_ID=8453 ADAPTER=<adapter>
```

Run once per venue. A venue is the ERC-4626 contract that earns the yield. It is not vifiUSDC, the
LP share vault. `deploy-ayc-adapter` deploys an `ERC4626Adapter` over `VENUE` (any key, like
`deploy-currency-hooks`). The zero address uses the network default (Morpho on Base mainnet). Any
other `VENUE` must be listed in `[ayc.venues.<chainId>].approved` in `config.toml`, because the
adapter gives its venue an unlimited USDC approval: a new venue is a reviewed release. A venue must
have code, settle in the core's USDC token, and take a deposit at par: `previewDeposit(1e6)` must return at
least `1e6`, so a share unit is worth at most one raw USDC. A venue that charges a deposit or withdrawal fee is
not supported. `propose-list-adapter` refuses an adapter whose core
is not `CORE` or whose venue is neither the default nor listed. `VAULT=` still works as an alias
for `VENUE=` for one release.

### The second venue, sUSDS

Morpho Prime is the default venue and lists first. sUSDS is the second venue: a `SusdsAdapter` that
buys sUSDS with USDC and sells it back through Sky's PSM3. Both settle in the same transaction. Deploy
and list it after Prime, on Base mainnet only (Sky has no Base Sepolia deployment):

```
make deploy-susds-adapter-simulate CORE=<MetaVifi> CHAIN_ID=8453
make deploy-susds-adapter          CORE=<MetaVifi> CHAIN_ID=8453
make propose-list-adapter          CORE=<MetaVifi> CHAIN_ID=8453 ADAPTER=<adapter>
```

`deploy-susds-adapter` takes no `VENUE`: the deploy helper gives the adapter Base's USDC, sUSDS and PSM3, and
its constructor refuses a PSM3 that names other tokens, so there is no venue address to approve. Any key deploys, like `deploy-ayc-adapter`, and the broadcast record is committed the
same way. The adapter's premium bound is `[ayc].susds_max_premium_bps`. The script refuses a zero or
too-loose bound, a chain other than Base mainnet, a core over another USDC, and a bound the live rate has
already passed, which would refuse every deposit. `propose-list-adapter` accepts either adapter. It names an
sUSDS adapter by its unlimited PSM3 approvals and reads its gas row and its listing row under the sUSDS
address.

sUSDS lists with its own values, in `[ayc.listing.8453.<sUSDS address>]`:

| Key | Value | Why |
|---|---|---|
| `max_age` | 2,592,000 (30 days) | The longest the core admits. Sky relays the rate about every 14 days, so the venue goes stale after about two missed relays. |
| `freeze_window` | 345,600 (4 days) | The shortest the core admits. The freeze guards against a lending venue that hides bad debt. sUSDS does not lend, and a stale price is a late relay, not a loss. |

The core emits `AdapterPriceAging` for a trusted venue once its price age reaches 70% of `max_age`, which
is 21 days for sUSDS. That is nine days before the venue goes silent, so watch for the event and
check that the rate has been relayed. A relay reopens the vault's price doors at once, whatever is left of
the freeze window (see [Write down or remove a silent yield venue](../docs/runbooks/operators/write-down-a-silent-venue.md)).

The second listing is bound by the ramp, not by the first-listing exemption: the core refuses an
`exposure_cap` above `[ayc.ramp].initial_bps` of its AUM (idle USDC plus the priced AYC total, rounded down).
So the proposal does not pass `[ayc].exposure_cap` as it is. From the second listing on, the cap in the batch
is the smaller of `[ayc].exposure_cap` and that bound, read from the core at the block the proposal runs, and
the proposal prints a `WARNING:` line when it holds the cap below the configured one. No value is set by hand:
a core with 1 million USDC of AUM lists sUSDS at 50,000 USDC, and one with 10 million or more at the configured
500,000 USDC. The venue's cap then rises with `propose-step-adapter-cap`, inside the ramp. The first listing in
the core's life skips the ramp and takes the configured cap. For a delayed Curator the execute batch runs up
to the Curator delay later; if AUM fell in between, the core refuses it, and the proposal is run again.

The proposal also enforces what the order needs. It refuses an sUSDS adapter while no venue is listed,
because the first listing takes the ramp exemption at the full cap and would put sUSDS first in the payment
order: list Morpho Prime first. It refuses a deployed sUSDS adapter whose premium bound is not
`[ayc].susds_max_premium_bps`, since the core would accept any bound.

The premium bound runs out. The adapter refuses every deposit once sUSDS is priced more than the bound above
par, and withdrawals keep working. At the shipped 2,000 bps that is a rate of 1.2: about 685 days after
2026-12-06 (around 2028-10-22) at the 3.80% savings rate read that day, if the rate holds (an estimate; Sky
moves it). Watch the premium against the bound. Before it passes, run `deploy-susds-adapter` with a new
`[ayc].susds_max_premium_bps` from a release tag, list the new adapter, and let the Curator close the old
one (`propose-step-adapter-cap` to a cap of 0, then `propose-delist-adapter` once it is empty). The core lists
at most four venues.

`propose-list-adapter` checks the deployed `ADAPTER`, simulates `listAdapter` as the configured
`[governance].curator`, and writes its Safe batch; it sends no transaction, like
`propose-currency-admission`. An immediate Curator gets `list-adapter.<adapter>.curator.json`.
A delayed Curator gets `list-adapter.<adapter>.schedule.curator.json` and
`list-adapter.<adapter>.execute.curator.json`, exactly like currency admission (Step 7): import
and execute the schedule batch, wait for the delay, then import and execute the execute batch,
from the same Safe.

Venues remain listed, including empty and zero-cap venues, until the Curator delists them
(issue #263):

```
make propose-delist-adapter      CORE=<MetaVifi> CHAIN_ID=8453 ADAPTER=<adapter>
```

`propose-delist-adapter` simulates `delistAdapter` as the configured `[governance].curator` and
refuses a venue that still holds value or a watermark, or whose valuation read fails, and an open venue
that still has a basis. An empty venue (principal and watermark zero) whose valuation read fails is not refused:
the batch retires it for good with nothing swept, and the shares gifted to it stay in the adapter for
`recoverRetiredVenue`. A closed venue that answers zero with a basis left (its watermark at most the core's rounding
reserve) is not refused: the batch retires it for good. Its shares and basis stay in the adapter and the address can
never be listed again. The Curator can redeem the shares later with `recoverRetiredVenue`, which pays only once the
adapter's value reads above zero again. What it redeems lands in the core as idle USDC, slack outside `nav()`: the
loss the books already took is final, and the recovery books nothing. The proposal prints a `WARNING:` line when the adapter's
`principal()` is not zero. It writes `delist-adapter.<adapter>.curator.json`, or the `.schedule.curator.json` and
`.execute.curator.json` pair for a delayed Curator, and sends no transaction.

The Curator moves a listed venue's exposure cap and raises its gas caps with `stepAdapterCap` (issue #113). A cut
always passes, but a step to zero closes the venue for good: it reopens only after the venue is emptied, delisted and
listed again, and the proposal prints a warning for it. A closed venue that is delisted with a basis left is retired
and never reopens. A raise must fit the `[ayc.ramp]` bounds. Each venue's read and
withdrawal gas caps are set at listing from that venue's own row, `[ayc.gas.<chainId>.<venue>]` in `config.toml` (the
venue address in lowercase hex, the contract the adapter wraps); a venue with no row is refused by name. Each cap is
about twice the heaviest call measured for that venue at the pinned block and at the chain head, rounded up to the next
10,000: Morpho Prime 280,000 gas for reads and 690,000 for withdrawals, sUSDS 70,000 and 260,000. A venue that needs more gas than its cap reads as silent
or refuses until the cap is raised. At twice its measured use a venue sits at about half of its cap. The gas monitor
(`test/AYCGasMonitor.t.sol`, run at the chain head with `VIFI_FORK_LATEST=true`) warns at 60% of a cap and fails at 75%,
so a venue's cost can grow by about a fifth before the warning, by half before the failure and to double before the
cap bites. Raise the cap with `stepAdapterCap` when the warning shows; the raise waits the Curator delay, and until it
lands the venue stays silent or refuses. A gas cap never falls, stays inside the compiled range (reads 50,000 to
1,200,000 gas, withdrawals 150,000 to 3,000,000), and the venue set must still fit one transaction. A listing leaves
room for that: `listAdapter` refuses a fifth venue, and refuses a venue set whose vault path to a mark does not fit
one transaction with every venue at its full caps, or in which some venue could not have its gas caps doubled inside
one. At the launch caps the pair is listed with that room and two more venues at the sUSDS caps fit behind it, four
in all; a second venue at Prime's caps is refused for room. A gas
raise does not touch the ramp and works on a closed venue:

```
make propose-step-adapter-cap    CORE=<MetaVifi> CHAIN_ID=8453 ADAPTER=<adapter> CAP=<usdc6>
make propose-step-adapter-cap    CORE=<MetaVifi> CHAIN_ID=8453 ADAPTER=<adapter> READ_GAS=<gas> WRITE_GAS=<gas>
```

An unset `CAP` leaves the exposure cap, and an unset `READ_GAS` or `WRITE_GAS` leaves that gas cap. Set at least one. A
call that changes nothing fails.

`propose-step-adapter-cap` simulates the step as the configured Curator and refuses a raise the ramp forbids, a lower
or out-of-range gas cap, or a venue set that would not fit one transaction. It writes
`step-adapter-cap.<adapter>.curator.json`, or the `.schedule.curator.json` and `.execute.curator.json` pair for a
delayed Curator, and sends no transaction. The gas bound is checked again when the call runs, so a listing that lands
between scheduling and execution can make a scheduled raise revert.

The Curator moves a live currency's theta floor with `setThetaMin`. Theta is the currency's ssAMM pool invariant over its
invariant at genesis, and the floor is a fraction of that genesis invariant: 10% by default (`theta_min` in the currency
file), inside the 1% to 50% band in `[termination]`. The change waits the Curator delay and the Guardian can cancel it
while it waits. The core refuses an unknown or terminated currency and a floor outside the band. A floor above the
currency's theta now starts a breach when the call lands and shuts the vault's share gate while it stands; a termination still
needs a full grace window of net breach. The proposal prints a warning for it:

```
make propose-set-theta-min    CORE=<MetaVifi> CHAIN_ID=8453 CURRENCY_NAME=NGN THETA_MIN=<wad>
```

`propose-set-theta-min` simulates the change as the configured Curator, prints the old floor, the new floor and theta
now, and writes `set-theta-min.<currency>.curator.json`, or the `.schedule.curator.json` and `.execute.curator.json`
pair for a delayed Curator. It sends no transaction, so it has no broadcast twin.

The Curator sets a live currency's fee split with `setAlphaBps`. `ALPHA_BPS` is the vault's share of the fee in basis
points, from 0 to 10,000, and the Guarantors' rent takes the rest while the currency has live Guarantor shares (with none, the vault takes the
whole fee); `alpha_bps` in the currency file is only the value at admission. The change waits the Curator delay and the Guardian can cancel it while it waits. The core refuses an unknown
or terminated currency and a value above 10,000. Only fees booked after the call use the new split: the rent and the
vault's share already booked stay as they are.

```
make propose-set-alpha-bps    CORE=<MetaVifi> CHAIN_ID=8453 CURRENCY_NAME=NGN ALPHA_BPS=<bps>
```

`propose-set-alpha-bps` simulates the change as the configured Curator, prints the old and the new split, and writes
`set-alpha-bps.<currency>.curator.json`, or the `.schedule.curator.json` and `.execute.curator.json` pair for a delayed
Curator. It sends no transaction, so it has no broadcast twin.

The Curator watches each venue's gas against its caps. `test/AYCGasMonitor.t.sol` measures, for the launch venues,
the cold callee-frame gas of `valuationInUSDC`, `priceUpdatedAt`, `withdrawableNow` and `principal` against the read
cap, and of `withdrawExact` at a small, a near-full and a full pull against the withdrawal cap. The post-build step of
`buildspecs/nightly.yml` runs it every night against the latest Base block, and it can be run by hand:

```
VIFI_FORK_LATEST=true RPC_BASE=<base rpc> forge test --isolate --match-path test/AYCGasMonitor.t.sol -vv
```

It logs every ratio, prints a warning at 60% of a cap and fails above 75%. Raise the cap with `stepAdapterCap` at the
warning, because the raise waits the Curator delay. An `AdapterUnreadable` event for an honest venue and a
`Core__VenueCannotPay` revert are alerts too.

Deposits use `deployIdle(venue, amount)`.
Payments visit every listed venue in listing order.

## Step 4, fund the float

```
make fund-float-simulate CHAIN_ID=84532 LP_VAULT=<vifiUSDC> FLOAT_AMOUNT=580000000000 LP_ACCOUNT=<lp>
make fund-float          CHAIN_ID=84532 LP_VAULT=<vifiUSDC> FLOAT_AMOUNT=580000000000 LP_ACCOUNT=<lp>
```

`FLOAT_AMOUNT` has no default, and the sum of the provisions is not enough. The vault's entry fee
(`[vault_fees].entry_bps`) comes out of the deposit, and the core keeps a buffer, so the float an
admission can draw (`min(maxDraw(), deployableFloat())`) is below the deposit. Measured on a Base
Sepolia fork with a 25 bps fee: a deposit of 100,000 USDC left 99,740 USDC drawable, and 102,000
left 100,727. `test/CurrencyAdmission.t.sol` funds 700,000 USDC for the four currencies'
635,000. `propose-currency-admission` refuses a short float by name and writes no batch.

`FundFloat.s.sol` checks the LP balance and `maxDeposit`, approves the strategy for the exact
amount, and deposits. It gives the shares to the LP. The simulate form
sends no transaction. On Base Sepolia the LP account holds the float's USDC from the transfer in step 0
("Fund the LP account and the Issuer by transfer"); nothing here mints. Each admission draws 90% of its provision's USDC from this float (`U_vifi`).
The float must also stay above the buffer floor (`navL() / 100`) and the vault takes its entry fee
(`entry_bps` in `config.toml`, 25 bps) out of the deposit, so the four shipped currencies need at
least 571,500 / 0.99 / 0.9975 = 578,720 USDC. `580000000000` is the figure above, and
`test/CurrencyAdmission.t.sol` admits all four from it.

## Step 5, the Issuer's approvals to Permit2

```
make approve-issuer CHAIN_ID=84532 CURRENCY=ttd USDC=<mock USDC>
```

The script sends nothing and signs nothing, and no one needs a key to run it. It writes the two calls
that the file's `issuer` for the chain (`[currency.<chainId>]`) sends from its own wallet.
(`approve-issuer-simulate` still works as an alias of `approve-issuer`.) The calls approve Uniswap's canonical Permit2
(`0x000000000022D473030F116dDEE9F6B43aC78BA3`) for two exact amounts: the USDC stake
(`GenesisMath.issuerUsdc`, 10% of the provision) and the rwaFiat seed at `genesis_rate`
(`Deploy.seedAmountAtGenesis`). Both are exact because the admission batch registers the gate and
creates the currency in one transaction. It mints nothing, on any chain: a balance of either token
below its amount is refused (`issuer balance`) before anything is sent or written, Base Sepolia
included. On Base Sepolia the Issuer holds both from the transfers after step 0 ("Fund the LP account
and the Issuer by transfer"). `USDC=` names the mock on a chain whose network config maps no USDC, and
is refused where one is mapped. It needs no hooks, so it can run any time before admission.

**An account Issuer** gets `output/issuer/<chainId>/<currency>-approve-permit2.json`:

```json
{"chainId":"84532","issuer":"0x...","transactions":[
  {"to":"<USDC>","value":"0","data":"0x095ea7b3..."},
  {"to":"<rwaFiat>","value":"0","data":"0x095ea7b3..."}]}
```

The script prints each `to` and `data` too. The Issuer sends the two transactions from its own wallet, in
this order, each with `value` 0, and confirms both allowances on-chain before the proposal runs
(`cast call <token> "allowance(address,address)(uint256)" <issuer> 0x000000000022D473030F116dDEE9F6B43aC78BA3`).
An Issuer with a browser wallet can load this file in the Issuer page (`tooling/issuer/index.html`), which
decodes both calls and sends them. See [Approve Permit2 and sign the admission permit in a
browser](../docs/runbooks/issuers/approve-and-sign-in-the-browser.md).

**A Safe Issuer** gets the same two calls as a Transaction Builder batch,
`output/safe/<chainId>/<currency>-approve-permit2.issuer.json`, after the same balance check on the
Safe's own balances. The Safe's owners import that batch and execute it before the proposal runs.

**One USDC allowance serves every currency of an Issuer.** `approve` sets the allowance, it does
not add to it, so approving a second currency before the first is admitted lowers the first's
allowance to the second's stake. Admit a currency before running `approve-issuer` for the next one
of the same Issuer, or approve the sum yourself. `propose-currency-admission` checks the allowance
at proposal time only.

To admit two currencies of one Issuer together, approve the sum of their USDC stakes. No recipe writes that file:

1. Run `approve-issuer` for each currency.
2. Encode the sum, for example 20,000 USDC for NGN and ARS:
   `cast calldata "approve(address,uint256)" 0x000000000022D473030F116dDEE9F6B43aC78BA3 20000000000`.
3. Put that `data` in the first call, the USDC one, of each currency's file. Leave the second call as it is.
4. The Issuer sends the calls. Read the USDC allowance after the last one: it must be the sum.

Until both currencies are admitted, the Issuer must not move the tokens or send another approval.

**The approvals alone move nothing** (#235). `VifiKeeper.createCurrency` pulls the stake and the
seed only through Permit2, against the Issuer's own signature over the exact currency (step 6b). A
Curator who names an address that never signed, or changes any parameter after it did, is refused.

## Step 6, deploy hooks, sign the permit and propose admission

```
make deploy-currency-hooks-simulate CHAIN_ID=84532 KEEPER=<VifiKeeper> CURRENCY=ttd
make deploy-currency-hooks          CHAIN_ID=84532 KEEPER=<VifiKeeper> CURRENCY=ttd
make sign-issuer-permit CHAIN_ID=84532 KEEPER=<VifiKeeper> CURRENCY=ttd SSAMM_HOOK=<address> VARQ_HOOK=<address> SSAMM_SALT=<salt> VARQ_SALT=<salt> PERMIT_DEADLINE=<unix seconds>
make propose-currency-admission CHAIN_ID=84532 KEEPER=<VifiKeeper> CURRENCY=ttd SSAMM_HOOK=<address> VARQ_HOOK=<address> SSAMM_SALT=<salt> VARQ_SALT=<salt>
```

**6b, the Issuer's permit** (issue #235, issue #336). The Issuer signs one Permit2
`PermitBatchWitnessTransferFrom` for the USDC stake and the rwaFiat seed, in that order. Its
witness is the whole `CurrencyParams` the admission registers, hook addresses included, and
the file's `genesis_rate`, so it runs after `deploy-currency-hooks`. The recipe name is old: it signs
nothing and sends no transaction, for any Issuer. It writes two files under `output/permits/<chainId>/`, and
`propose-currency-admission` reads the first. Both commands use the OracleGate pinned by the core's factory.

- `<currency>.json` is the permit: `keeper`, `currencyName`, `ssammHook`, `varqHook`, `usdcAmount`, `rwaAmount`,
  `nonce`, `deadline`, `digest` and `signature`. The script leaves `signature` empty (`0x`).
- `<currency>.typed-data.json` is the typed data to sign, in the `eth_signTypedData_v4` shape: `types` (with
  `EIP712Domain`), `primaryType` (`PermitBatchWitnessTransferFrom`), `domain` (Permit2 on this chain) and
  `message`. Its EIP-712 hash is the `digest` in the permit. The script checks this before it writes, and the
  console prints the digest.

- **The hooks are recomputed before anything is signed.** The script rebuilds each hook's CREATE2
  address from the first-party initcode, the currency file and the salt `deploy-currency-hooks`
  printed (`SSAMM_SALT`, `VARQ_SALT`), and refuses to sign when either differs from `SSAMM_HOOK` or
  `VARQ_HOOK`. Both hooks are proxies, so an address does not fix the code. The script also compares
  each of the factory's two beacons, and each beacon's logic, with this checkout's build, and reads
  the amplification and the commitment lock from the ssAMM proxy. This check is what ties the Issuer's
  signature to first-party hooks. The Issuer runs it on its own machine, from a clean checkout of
  the release tag, and does not rely on the Curator's proposal for it.
- **The amounts** are two caps, `usdcAmount` and `rwaAmount`. Genesis pulls exactly
  `GenesisMath.issuerUsdc` of USDC and `ViFiFactory.seedAmounts` of rwaFiat. The USDC is first, so
  it is on the core before the rwaFiat token's `transferFrom` runs.
- **The genesis rate** is signed because the batch, not the params, sets it on the gate. A batch
  that registers another rate is refused, even when its seed fits the cap.
- **The nonce** is derived from the keeper, currency and chain (`Deploy.issuerPermitNonce`), so
  every version of the permit signs the same bit, and at most one version can seed the currency.
  A fresh genesis's keeper signs under a bit no earlier admission spent.
- **Re-signing does not revoke.** After a re-sign (a later deadline, re-mined hooks), the earlier
  version stays valid until one version is redeemed or the earlier deadline passes. Keep
  `PERMIT_DEADLINE` short. Do not invalidate the nonce in Permit2 by hand: that also blocks
  every later re-sign through this keeper.
- **`PERMIT_DEADLINE`** must outlast the Curator's delay: a delayed Curator redeems the permit only
  when the execute batch runs. The proposal reads the delay from the live Curator role and refuses
  a deadline inside it.
- **The Issuer signs in its own wallet.** The operator hands the Issuer `<currency>.typed-data.json`. An
  account Issuer opens it in its wallet and signs it with `eth_signTypedData_v4`, with the wallet on the
  chain of the file. A Safe Issuer's owners sign it as a Safe message. The operator pastes the signature (65
  bytes, `0x` and 130 hex digits) into the `signature` field of `<currency>.json`. A Safe that approved the
  digest on-chain (`SignMessageLib`) leaves the field empty. Permit2 checks an account by ECDSA and a Safe
  through EIP-1271. The Issuer checks the `message` against its own run of the script before it signs: the
  script recomputes both hooks, so the two runs agree only if the hooks are the first-party ones.
- **An account Issuer can sign in the Issuer page** (`tooling/issuer/index.html`): it loads `<currency>.json` and
  `<currency>.typed-data.json`, shows every field, calls `eth_signTypedData_v4` and returns the permit with the
  `signature` filled in. See [Approve Permit2 and sign the admission permit in a
  browser](../docs/runbooks/issuers/approve-and-sign-in-the-browser.md).
- **A run replaces both files and empties `signature`.** Paste the signature after the last run. The
  proposal refuses an empty or stale signature for an account Issuer (`issuer permit signature`).

The signature then rides in the Curator batch's calldata. That is harmless: only the Curator-gated
`createCurrency` can redeem it, for exactly these parameters and this rate, once.

Record both hook addresses and both salts from the broadcast; the proposal and the Issuer's
permit script each recompute each hook's CREATE2 address from its salt and refuse a mismatch
(vifi#245), so the salt is as required as the address. A Curator batch written by hand skips the
proposal's check, so a hand-built admission repeats it first. The proposal also checks the hooks' code, permission bits and unused
pool binding, the float, the Issuer's Permit2 approvals and balances for both tokens and its
permit (signature over these params and `genesis_rate`, both caps, unspent nonce, deadline past the
Curator delay), fiat code, the gate, and
Curator permission. It simulates every Safe call and writes the batch in `output/safe/<chainId>/`.
The proposal sends no transaction. Run it again with the same hook addresses and salts when state changes.
The console output gives the Safe, chain ID, call targets and arguments, source commit, and a hash
of the protocol and currency config text. The batch description carries the same source commit and
config hash: signers compare them with this output, so an older import is not executed by mistake.

**A copied hook deploy does not revert `deploy-currency-hooks`.** Each hook is a proxy of its beacon, and
the beacon returns the proxy it already has at that salt. Nobody but the core's factory can open a pool on
either hook, so the front-runner cannot bind it. Both salt searches start from the currency's name, so a
rerun finds an unbound proxy again. A search passes over a proxy that a currency already uses,
and an ssAMM proxy that holds other parameters, so read the printed salts.

**Every currency reuses `DeployCurrencyHooks`, so `broadcast/DeployCurrencyHooks.s.sol/<chainId>/
run-latest.json` is overwritten by the next currency's run** (vifi#247). `deploy-currency-hooks`
also archives it to `broadcast/DeployCurrencyHooks.s.sol/<chainId>/<currency>.json` in the same
recipe; commit that archive for every currency, not only the last one's `run-latest.json`.

An immediate Curator gets `<currency>-admission.curator.json`. A delayed Curator gets
`<currency>-admission.schedule.curator.json` and
`<currency>-admission.execute.curator.json`. The execute batch contains the three admission
calls in one Safe transaction through `VifiGovernance.execute`.

## Step 7, the Curator Safe admits the currency

The batch is three calls, executed as one Safe transaction:

1. `OracleGate.registerCurrency(id, genesis_rate, guard)`: admits the currency to the gate and
   starts its staleness clock;
2. `OracleGate.bindProofRequest(id, request)`: the Reclaim verifier, `trusted_url_prefix` and the
   hash of `request_parameters`, so only a proof of that exact request can move the rate;
3. `VifiKeeper.createCurrency(params, permit)`: registers the currency through the factory, deploys FT and
   RT, opens the ssAMM, VARQ and vpAMM pools, seeds the vpAMM hook's reserve ledger (D109), draws the
   vault leg of the provision from the float, pulls the Issuer's USDC stake and seeds its genesis
   Guarantor shares through its one signed Permit2 batch permit (D116, issue #235, issue #336).

One transaction, so there is no window between registration and creation for the gate to go stale,
and the seed is exactly what step 5 approved and step 6b signed for.

**Importing a batch.** In Safe{Wallet}, open the Curator Safe → Apps → Transaction Builder → drag in
the JSON. Check each decoded call against the list above: the direct targets are `OracleGate` and
`VifiKeeper` from the genesis record, and the id is `keccak256("<CODE>")`. Delayed batches target
`VifiGovernance`; check each nested target and calldata against the same list. Create the batch. Before each
signer signs, run `make safe-tx-hash CHAIN_ID=<id> BATCH=output/safe/<id>/<name>.json SAFE_NONCE=<nonce the
app shows>` from a checkout that is not the Safe app's computer if you can. The device must show the same
domain hash, message hash or safeTxHash: if one differs, do not sign, because a compromised Safe app can show
the right batch and send another transaction to the device. Then sign; a second signer confirms (2 of 3); any
signer executes and pays the gas. For a delayed Curator,
import and execute the schedule batch, wait for the delay the proposal printed (`delay seconds`, read from
the live Curator role), then import and execute the execute batch from the same Safe. Before execution, check that the scheduled `genesis_rate` is
still the approved opening rate against the current oracle source. If it is stale, do not execute:
cancel the scheduled calls, update the currency file, run the proposal again with the same hooks,
and schedule the new calldata. Simulation at proposal time does not check the rate days later.
The hook addresses are public for the whole delay. Only the core's factory can open a pool on
either hook, so nobody can strand them before the execute batch runs.
Record both Safe and on-chain transaction hashes, the chain ID,
each target, created addresses, and the observed result in `deployments/<chainId>.md`.
`MetaVifi.navLP(id)` is non-zero once admission has executed. Check the money too: `aU()` fell by the
currency's float USDC in the table above, the core's USDC balance rose by its Issuer USDC, and
`navL()` did not change.

## Retuning an oracle guard

Update the currency file's `[zk_oracle]` guard values and generate the Curator Safe proposal.

```
make propose-retune-oracle-guard ORACLE_GATE=<OracleGate> GOVERNANCE=<VifiGovernance> CURRENCY=ngn CHAIN_ID=84532
```

Both admission and retune proposals require `tau_m + tau_o + ACTIVATION_DELAY <= tau_stale`,
where `ACTIVATION_DELAY` is the gate's one-hour wait before an accepted print goes live. The
retune applies all guard values together through `setGuard`.

## Rebinding a proof request

When a bank changes its API, update the feeder's request, paste the new `request_parameters` line
into the currency file, and run:

```
make propose-rebind-proof-request ORACLE_GATE=<OracleGate> GOVERNANCE=<VifiGovernance> CURRENCY=ngn CHAIN_ID=84532
```

Use the `VifiGovernance` address from the same genesis record as `ORACLE_GATE`. The gate does not
expose its governance address, so the script cannot check this pair before simulation. A wrong
governance address causes the gate call in simulation to revert. It sends nothing. It checks the
Curator permission and simulates the rebind. An immediate
Curator gets one direct batch; a delayed Curator gets schedule and execute batches. The new
request replaces the old one. Record both transactions for a delayed call. Anyone holding a
valid proof then publishes with `OracleZk.publishRate`, which calls the gate's `poke(id)`.

A request must capture the source's observation date as `date` next to `rate`, with a pattern
that matches any date (no date written into the request), or `publishRate` reverts for every
proof. The currency file also states how the source writes that date and how old it may be:

| Key in `[zk_oracle]` | Meaning |
|---|---|
| `date_format` | `month_name` reads `Month-DD-YYYY` (`December-04-2026`). `iso` reads `YYYY-MM-DD`, optionally followed by `T` or a space and a time, which is ignored (`2026-12-05T00:00:00.000`). |
| `max_source_age` | The oldest source observation a print may carry, in seconds: from 1 day up to 14 days (`MIN_SOURCE_AGE` and the gate's longest `tau_stale`). A date has a one-day resolution, so a shorter value, such as an age written in days instead of seconds, is refused. Take it from the source's own history of dates: the longest gap between two dates, the source's publication lag and a margin. |

`OracleZk` refuses a proof with no date, a date that does not match the format, a date after the
claim, or a date more than `max_source_age` old at the publishing block. The refused proof reverts,
so a stalled source shows up as failed feeder runs, and as `isStale` (which shuts the OTC desk and
raises the alert) `tau_stale` after the last print the gate accepted. `resolveProofRequest` refuses a
currency file with no `date` capture, an unknown `date_format` or a missing or out-of-range
`max_source_age`, so such a file cannot be admitted or rebound. Today NGN, ARS, COP and BRL carry a
policy of 8 days each. The NGN value is confirmed. The ARS, COP and BRL values are drafts: measure the
source's publication lag again before that currency is admitted. TTD carries a date capture but no age, because its endpoint serves only the latest quote and
there is no history to set the age from, and KES carries no date capture; both are refused until they
do.

The COP table is reloaded about 55 minutes before the next date begins, so a proof signed between about
23:00 and 00:00 UTC carries a date after its signed time and reverts. Do not schedule the COP feed in that
window.

**Moving the NGN feed to the date request.** The `OracleZk` that reads the date is new code. An
`OracleZk` that the gate's constructor deployed has no upgrade path, so a chain that runs the earlier
build keeps ignoring the date. A new deployment from this build binds the new `request_parameters`, format and age
at admission. One feeder `sources.js` serves every chain, so the order matters: a feeder that prints
the new NGN line while a chain still binds the old one stops sending for that chain, because it
compares the proof's request hash with the bound hash first. The date rule is enforced only on a gate
deployed from this build. Do these in order:

1. Change only the NGN regex in the feeder's `sources.js`, so `print-request-params.js` prints exactly
   the NGN `request_parameters` line in `config/ngn.config.toml`. The pattern reads `ratedate` and then
   `weightedAvgRate` in each record, so `ratedate` must precede `weightedAvgRate` in the record, as it
   does in the bank's response.
2. Add the new errors to `ORACLE_ERROR_ABI` in the feeder's `feeder.js`
   (`OracleZk__ObservationDateNotInProof`, `OracleZk__ObservationAfterClaim`,
   `OracleZk__SourceObservationTooOld`, `OracleZk__SourceAgeOutOfRange`,
   `OracleZk__ClaimEpochNotCurrent` (already missing before this change) and
   `ReclaimProofUtils__MalformedDate`), so a refused proof is logged by name. The feeder's
   `PrintAccepted` ABI has four fields and a gate from this build emits five, and its `REJECT_REASONS`
   list stops at `MOVE_BUDGET`; align both in the same edit (not run against such a gate).
3. Rebind Sepolia NGN with one Curator Safe transaction that calls the OLD `bindProofRequest`. Do not
   use `make propose-rebind-proof-request` from this build or from `v0.2.0`. This build changes the
   selector (`0xcd50a65b` to `0x623c95a7`, because the request struct gained the format and the age),
   and the Sepolia gate has only the old one. At `v0.2.0` the make target runs `check-oracle-gate`
   first, which runs `tooling/verify_deployment.py`, and that tool refuses the Sepolia record (`record
   lacks AycLib, VifiUSDC: deploy the current genesis first`), so the target never reaches its script.
   The Sepolia gate was created by `DeployVifi.s.sol` at `f9d22d1`. Its address is the `OracleGate`
   entry of `broadcast/DeployVifi.s.sol/84532/run-latest.json` (also `deployments/84532.md`):
   `0xd0354b1bB6914235bc7aCF19BB5355D667146fBc`. The old signature is the one in `v0.2.0`'s
   `IOracleGate` and `DataTypes`: `bindProofRequest(bytes32,(address,string,bytes32))`, with the struct
   `(verifier, trustedUrlPrefix, parametersHash)`. Build the call data with the verifier and prefix the
   gate binds now (read them first) and the new hash:

   ```
   GATE=0xd0354b1bB6914235bc7aCF19BB5355D667146fBc
   NGN=$(cast keccak NGN)
   ZK=$(cast call $GATE "zk()(address)" --rpc-url https://sepolia.base.org)
   cast call $ZK "proofRequests(bytes32)(address,string,bytes32)" $NGN --rpc-url https://sepolia.base.org
   cast keccak "$(grep '^request_parameters' config/ngn.config.toml | sed "s/^request_parameters = '//; s/'\$//")"
   cast calldata "bindProofRequest(bytes32,(address,string,bytes32))" $NGN "(<verifier>,<prefix>,<hash>)"
   ```

   Run the `cast keccak` line from this build's checkout: it must print
   `0x27ad8771a6f94f303593c23bf41780f8952fb07f8ce110d8b8d73a118125a24f`, the hash the feeder prints, and
   that value is `<hash>`. On 2026-12-07 the gate bound verifier `0xF90085f5Fd1a3bEb8678623409b3811eCeC5f6A5`
   (`Addresses.RECLAIM_VERIFIER_BASE_SEPOLIA`), prefix `https://www.cbn.gov.ng/` and hash
   `0xa3b2d6461acbf148def5d33d01551c46d72b4b3f635c946251127b2efda326e2` for NGN. Send the Safe
   transaction from the Curator Safe (`curator` in `config.toml` `[governance.84532]`) to the gate, with the call data and no value. The
   Sepolia governance lets the Curator call selector `0xcd50a65b` with no delay (`canCall` is `(true,
   0)`, and it is `(false, 0)` for `0x623c95a7`), so the call runs at once. An `eth_call` of the same
   call data from the Curator Safe returns without a revert [read-only check, 2026-12-07]. Record the
   Safe transaction hash and the on-chain hash in `deployments/84532.md`. Until the rebind lands the
   Sepolia NGN feed is stopped, and the feeder cannot do this step.
4. Check the bound hash, then one live proof. On Sepolia, read the bound request back with
   `cast call $ZK "proofRequests(bytes32)(address,string,bytes32)" $NGN --rpc-url https://sepolia.base.org`
   (same `ZK` and `NGN` as step 3): the third value must be `0x27ad8771...a24f`. Then run the feeder once
   for NGN, confirm the `publishRate` transaction lands, and read `RatePublished`: it has no `observedAt`, because the old gate ignores the date. That
   shows the new request and the print path work, not the date rule. On a gate deployed from this build,
   `RatePublished` carries `observedAt`, the bank's latest date at 00:00 UTC.

ARS, COP and BRL follow the same order when their feeder lines change; each must print the line in its
own currency file.

## Re-anchoring the oracle after a large step

`OracleGate.poke` refuses a print that is more than the band from the live rate, and the band is
at most 25%. When the official source steps further, no guard lets the print through, and the
currency turns stale after `tau_stale`. The reset needs two signers. The Guardian Safe approves the
currency and the price range with `OracleGate.approveAnchorReset(id, minPrint, maxPrint)`. The
Curator Safe then adopts the proven print with `OracleGate.resetAnchor(id, minPrint, maxPrint)`.
Neither call moves the rate alone. An approval covers one currency and one exact range, is used
once, and lapses after `RESET_APPROVAL_LAPSE` (7 days).

1. Set the range `[minPrint, maxPrint]` (fiat per USD, 18 decimals) to hold every rate both Safes
   accept, including the drift during the Curator delay. Both calls carry the same range. The reset
   reverts if the stored print is outside the range.
2. The Guardian Safe sends `approveAnchorReset(id, minPrint, maxPrint)` and the proposer waits for its
   `AnchorResetApproved` event. The Guardian acts at once. A later approval for the same currency
   replaces the earlier one, so a Guardian that changes its mind approves the range 0 to 0, which no
   print lies in, and the Curator's call then reverts. That withdrawal emits `AnchorResetApproved`
   with `minPrint` and `maxPrint` both 0: a monitor must read that as a withdrawal, not an approval.
   An approval is kept per currency, not per signer, so it survives a change of Guardian or Curator:
   after a handover the new Guardian reads `resetApproval(id)` for each currency and withdraws any
   standing approval it did not give.
3. A delayed Curator schedules the call on `VifiGovernance` and waits the Curator delay. The Guardian
   can cancel it in that time. The approval must still stand when the call executes, so approve
   after the Curator schedules, or inside the 7 days before the execution.
4. Execute in one Safe transaction (one batch): first `OracleZk.publishRate(id, <fresh official
   proof>)`, then `VifiGovernance.execute(<OracleGate>, <resetAnchor calldata>)`. An immediate Curator
   calls `resetAnchor` directly in the second step. The reset adopts the print stored when it
   executes, not when it was scheduled. Anyone can publish a proof during the delay, and an older
   reading in band of the live rate makes a bare execute revert. The proof published in the same
   transaction is the print the reset adopts. Without a standing approval for the currency and
   the range, the call reverts with `OracleGate__ResetNotApproved`,
   `OracleGate__ResetApprovalExpired` or `OracleGate__ResetApprovalRangeMismatch`. A successful
   reset uses the approval up. A reset that reverts leaves it in place.
5. The reset waits the one-hour activation delay. The gate serves it from its deadline, and the OTC
   desk stays shut until someone calls `poke(id)`. A newer fresh print in that hour is refused with
   `PENDING_RESET` (`OUT_OF_RANGE` if it lies outside the admitted rates) and stays stored. The reset charges the window's whole move budget for ordinary
   prints; another co-signed reset can move the rate in that window after its own delay. If the reset
   executes in the window's last hour, the charge expires before the reset goes live. Do not rebind
   the proof request in that hour: a rebind deletes the reset and keeps its charge.
6. Record the Safe and on-chain transaction hashes of both Safes and the adopted rate (the
   `AnchorResetApproved` and `AnchorReset` events) in `deployments/<chainId>.md`.

## Upgrading a contract

Run these from the new release tag, in this order. [Upgrade a contract](../docs/runbooks/operators/upgrade-the-core.md) has the steps around them.

| Recipe | What it does |
|---|---|
| `deploy-upgrade-simulate`, `deploy-upgrade` (`CORE`, `TARGETS`, `START_SALT`) | Deploys new logic for the targets, with arguments from the live core and `config.toml`, and copies the forge record. |
| `check-upgrade` (`CORE`, `UPGRADE`) | Runs the deployment check with the planned logic in place. |
| `propose-upgrade` (`CORE`, `UPGRADE`, `START_SALT`) | Runs that check, proves each logic address and writes the Owner Safe and Guardian Safe batches. |
| `propose-cancel-upgrade` (`CORE`, `OPERATION`) | Writes the batches that cancel a queued upgrade. |

## Adding a currency

The live system takes further currencies without a redeploy. A currency is one file plus steps 0
(testnet), 4, 5, 6 and 7: copy `config/ttd.config.toml`, set its name, rwaFiat, provision, per-chain
`rwa` and `premium` (`I_R` = parallel - official, inside `GenesisMath`'s `I_R <= (2/3) * O_R` at
zeta = 0.5), and its `[zk_oracle]` table from the feeder. KES and BRL carry oracle values only.

Check the rwaFiat token before the Curator names it. The code assumes that the token delivers the
full amount on every transfer, does not rebase and has 18 decimals or fewer, and nothing enforces this
on-chain. Read the token's code for fees, burns, rebasing and transfer hooks, and move a small amount
on a fork. `test/RwaFiat.t.sol` runs these checks for cNGN and is the template. Record the result in
`deployments/<chainId>.md` with the admission.

## Post-deployment smoke test

After a currency's book is seeded, send one small trade each way through the chain's stock Universal Router and record the round trip. The steps, the expected result of each, and the router and quoter addresses are in [`script/interactions/SMOKE.md`](interactions/SMOKE.md).

## Integrator notes

- Set a trade's minimum output, or maximum input, from a quote read before you sign, never from the
  oracle rate. See the [smoke test](interactions/SMOKE.md).
- Settle first for a direct vFiat to USDC swap and for a USDC buy. `VARQHook` takes the swap's input
  out of the PoolManager inside `beforeSwap`, before a swap-first router settles it.
  - For vFiat the PoolManager holds only the vpAMM's `Y_F` plus the ssAMM's vFiat, so a swap-first
    trade larger than that reverts. Settling the vFiat by its explicit amount before the swap (v4
    router `SETTLE` ahead of the swap rather than `SETTLE_ALL` after it) has no such bound. The
    two-hop rwaFiat to USDC route is unaffected: its vFiat is the ssAMM hop's output, which the
    PoolManager already holds.
  - For a USDC buy, exact-in or exact-out, the input is USDC. A swap-first route reverts when the
    PoolManager holds less USDC than the swap's USDC input. The PoolManager's USDC is the balance of
    every pool on it, so no integrator can rely on it. The stock `V4Quoter` has the same limit: it
    runs the swap without settling first, so an exact-in quote and an exact-out quote both revert in
    the same state. No stock quoter avoids it. To price a buy then, simulate the settle-first route below
    from an address that can pay the USDC it settles; for exact-out, that address settles an
    `amountInMaximum` it can pay and reads the USDC taken back. Exact-in: `SETTLE` the USDC amount,
    then `SWAP_EXACT_IN`, then `TAKE_ALL` the output. Exact-out: `SETTLE` `amountInMaximum` first,
    then `SWAP_EXACT_OUT`, then `TAKE_ALL` the output and `TAKE_ALL` the USDC to take back the unused
    part, all in the same unlock. The trade then charges the quote, and the unused USDC returns to
    the buyer. `test/UniversalRouter.t.sol` pins both routes and both quote failures.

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
| USDS, sUSDS, PSM3 | live, used by `SusdsAdapter` (`deploy-susds-adapter`) | absent, dropped |

`docs/sepolia-recon.md` records the evidence of 2026-09-09 and the reasons for the substitutions. Its banner lists what has changed since. `Deploy.networkConfig` is the current rule.

## Where a deployed address lives

The committed record is `broadcast/<Script>.s.sol/<chainId>/run-latest.json`: what was deployed,
with what calldata, in what order. Read upstream addresses (`CORE=`, `KEEPER=`, `ORACLE_GATE=`, `LP_VAULT=`) from there or
from the chain. `CORE`, `LP_VAULT` and `ORACLE_GATE` are proxies, not the logic entries. Reports under `output/` are disposable logs of the last run and are never a
source of truth. On-chain, `MetaVifi.currency(id)` answers the whole registry entry, including
`vpammKey`, the key of the vpAMM pool, whose reserves the hook's ledger holds (D109).

### Per-chain deployed index

`deployments/<chainId>.md` carries the human-readable index for a chain (`deployments/84532.md`
for Base Sepolia): every core contract, and for each supported currency its currency id and its
per-currency contracts (rwaFiat, hooks, FT, RT) and the Safe transaction that admitted it. It is an
index only; `broadcast/` above stays the authority. A Safe's own transactions are not in `broadcast/`,
which is why their hashes are recorded there.

## Config keys

| File | Key | Read by | Meaning |
|---|---|---|---|
| `config.toml` | `[governance.<chainId>]` `admin`, `owner`, `curator`, `allocator`, `guardian` | steps 1, 3, 6, rebind | the five role holders on that chain, Safes; genesis sweeps every role to them |
| `config.toml` | `[governance.windows]` `admission_execution`, `pause_max`, `defend_window`, `pending_loss_window` | step 1 | how long a scheduled call stays executable; the longest single Guardian pause; the period the Allocator's defend cap is measured over; how long a loss above the claim gates' rounding allowance may stay unbooked before the raise closes currencies to book it (7 days, compiled range 1 to 30 days) |
| `config.toml` | `[governance.caps].defend_cap_bps` | step 1 | the share of `E_U` the Allocator may spend on defends per window |
| `config.toml` | `[governance.todo]` | nothing | an index of settings governance will own, with their issues; not configuration |
| `config.toml` | `[fees].max_gamma` | step 1 | the factory's ceiling on a currency's fee rate `gamma`, WAD |
| `config.toml` | `[core].rr_max` | step 1 | canon's `RR^max`, WAD; `convertExcessHeadroom` harvests above it |
| `config.toml` | `[termination]` | step 1 | the theta floor's band (1% to 50% of genesis) and the grace window |
| `config.toml` | `[ayc].exposure_cap`, `[ayc].max_gain_bps`, `[ayc].max_gain_rate_bps`, `[ayc].max_age`, `[ayc].freeze_window`, and `read_gas`, `write_gas` in `[ayc.gas.<chainId>.<venue>]` | step 3 | principal cap in USDC6 at listing (later moved by `stepAdapterCap`), gain ceiling and gain rate in bps, maximum price age and freeze window in seconds, and the read and withdrawal gas caps (later raised by `stepAdapterCap`) of each venue, one row for each venue |
| `config.toml` | `[ayc.ramp]` `initial_bps`, `step_bps`, `ceiling_bps`, `window` | step 1 | the cap ramp as shares of AUM, and the seconds between two raises of one venue; all four are required, a missing key parses to 0 and the genesis reverts `AYC__RampOutOfRange` |
| `config.toml` | `max_age`, `freeze_window`, `max_gain_rate_bps` in `[ayc.listing.<chainId>.<venue>]` | step 3 | one venue's own age and freeze window, in seconds, and gain rate, in bps a year, in place of the shared `[ayc]` values; the shipped row is sUSDS's |
| `config.toml` | `[ayc].susds_max_premium_bps` | step 3, `deploy-susds-adapter` | how far above par sUSDS may be priced before the sUSDS adapter refuses a deposit, bps |
| `config/<currency>.config.toml` | `[currency]` `currency_name`, `theta_min`, `genesis`, `fee`, `ssamm` (incl. `commitment_lock`), `vpamm` | steps 5, 6 | the currency, the same on every chain; `theta_min` is its first theta floor, a WAD fraction of the genesis invariant |
| `config/<currency>.config.toml` | `[currency.rwaFiat]` `name`, `symbol`, `decimals` | step 0 | the rwaFiat mock's metadata |
| `config/<currency>.config.toml` | `[currency.<chainId>]` `rwa`, `premium`, `issuer` | steps 5, 6 | fiat leg, `I_R` and the Issuer on that chain; any non-zero address, an account or a Safe |
| `config/<currency>.config.toml` | `[zk_oracle]` `trusted_url_prefix`, `request_parameters`, `genesis_rate`, `band_bps`, `move_budget_bps`, `tau_o`, `tau_m`, `tau_stale` | steps 5, 6, rebind | the genesis rate, the gate's guard, and the proof request |
| `Makefile` | `USDC`, `VAULT`, `KEEPER`, `ORACLE_GATE`, `GOVERNANCE`, `LP_VAULT`, `FLOAT_AMOUNT`, `CURRENCY`, `SSAMM_HOOK`, `VARQ_HOOK`, `PERMIT_DEADLINE` | recipes | addresses from the genesis and hook records, and per-run values |
| `.env` | `RPC_BASE`, `RPC_BASE_SEPOLIA`, `CHECK_RPC_URL_<chainId>`, `PASSWORD`, `LP_PASSWORD` | recipes | RPC URLs and account passwords only |

`config.toml` and the currency files are hand-edited and read-only to scripts: `vm.writeToml`
would strip every comment in them, so no script writes them.
