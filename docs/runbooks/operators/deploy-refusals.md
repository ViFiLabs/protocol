# Deploy and admission refusals

**For:** proposers, the engineers who run the deploy and admission flow in [`script/README.md`](../../../script/README.md).
**You need:** a checkout of this repository and the step you are running open next to this page.
**Checked against:** `main` at `7334d05`. Every message below was copied from the code named in its section.

Each row has the message or error name, the cause and the fix. A script refusal stops the run before a transaction is sent. A `make` or `tooling/` refusal starts with `error:`. A script message is a bare label, and forge prints it as the revert reason. A name with brackets is a custom error. This page does not list the refusals of the AYC venue recipes (`deploy-ayc-adapter`, `deploy-susds-adapter` and the `propose-*` recipes other than the admission). Nobody has run the drills at the end of the page on a live chain.

## Every recipe

Source: `Makefile`, `tooling/check_inputs.py`.

| Message | Cause | Fix |
|---|---|---|
| `error: <NAME> is not the shape it must have (value not shown)` | An address, salt, name, nonce, URL, amount or path in the environment does not match its pattern. The tool never prints the value. | Check the value of `<NAME>`: an address is `0x` and 40 hex digits, a salt is digits only, `CURRENCY` is lower case. |
| `error: no RPC for chain id <id> — set RPC_URL_<id> (or the matching RPC_<CHAIN> var in .env)` | The `RPC_URL_<id>` table has no entry for `CHAIN_ID`. | Set the RPC variable in `.env`, or pass the right `CHAIN_ID`. |
| `error: PASSWORD is unset - export the keystore password for the signing account in this shell` | A deploy recipe ran with no `PASSWORD`. | Export `PASSWORD` for the deploy keystore account. |
| `error: could not read the sender address off the keystore - check VIFI_ACCOUNT and PASSWORD` | `cast wallet address` failed for the deploy account. | Check the keystore name (`VIFI_ACCOUNT`, `deployer` by default) and the password. |
| `error: LP_PASSWORD is unset` | `fund-float` ran with no `LP_PASSWORD`. | Export `LP_PASSWORD`, even when it equals `PASSWORD`. |
| `error: could not read LP_ACCOUNT` | The LP keystore or its password is wrong. | Check `LP_ACCOUNT` and `LP_PASSWORD`. |
| `error: FLOAT_AMOUNT unset - raw 6 dp USDC, above the sum of the provisions by the entry fee and the float buffer (script/README.md, Step 4)` | `fund-float` ran with no amount. | Pass `FLOAT_AMOUNT` in raw 6 dp USDC. |
| `error: CORE unset - pass CORE=<core proxy address, the ERC1967Proxy over MetaVifi> (this chain's record: broadcast/DeployVifi.s.sol/<id>/run-latest.json)` | The recipe needs `CORE` and got none. | Take the `ERC1967Proxy` whose first constructor argument is the `MetaVifi` logic. |
| `error: KEEPER unset - pass KEEPER=<VifiKeeper address> (...)` | The recipe needs `KEEPER` and got none. | Take `VifiKeeper` from the genesis record. |
| `error: GOVERNANCE unset - pass GOVERNANCE=<VifiGovernance address> (...)` | A rebind or retune ran with no `GOVERNANCE`. | Take `VifiGovernance` from the genesis record. |
| `error: ORACLE_GATE unset - pass ORACLE_GATE=<OracleGate proxy address> (...)` | A rebind or retune ran with no `ORACLE_GATE`. | Take the `ERC1967Proxy` whose first constructor argument is the `OracleGate` logic. |
| `error: PERMIT_DEADLINE unset - pass the unix time the Issuer's seed permit expires, later than the Curator's delay` | `sign-issuer-permit` ran with no deadline. | Pass `PERMIT_DEADLINE` as unix seconds. |
| `error: <KEY> <value> is not the <Name> in the record (<address>)` | `CORE`, `KEEPER`, `ORACLE_GATE`, `LP_VAULT` or `GOVERNANCE` is not the address in this chain's genesis record. | Take the address from `broadcast/DeployVifi.s.sol/<chainId>/run-latest.json`. |

## `check-release` and `check-build`

Source: `tooling/check_release.py`, `tooling/build_digest.py`. Every broadcast recipe runs these first. On Base Sepolia the rows from the tag to the forge version (the first eight) are warnings, printed as `warning: <message>`. On every other chain they are errors. The rest are errors on every chain.

| Message | Cause | Fix |
|---|---|---|
| `no vX.Y.Z release tag is reachable from HEAD` | HEAD has no `vX.Y.Z` tag behind it. A release-candidate tag `vX.Y.Z-rc.N` gives this message too: a warning on Base Sepolia, an error on Base mainnet. | Check out the release tag. For an rc rehearsal on Base Sepolia, check by hand that `git describe --tags --exact-match` prints the rc tag. |
| `HEAD differs from <tag> outside the deploy records` | HEAD has a change in a path other than `broadcast`, `deployments` or `output`. | Deploy from the tag, or from a record commit on top of it. |
| `<tag> is not on origin/main` | The tag is not an ancestor of `origin/main`. | Deploy a tag that release-please cut on `main`. |
| `origin/main is not available to check the tag against: run `git fetch origin --tags`` | The checkout has no `origin/main`. | Run `git fetch origin --tags`. |
| `working tree is not clean (tracked edits or untracked files outside the record paths)` | A file outside `broadcast`, `deployments` and `output` has changed. | Commit, remove or stash the change, in the way your checkout allows. |
| `submodule <name> is not checked out: run git submodule update --init --recursive`, `submodule <name> is not at its pinned commit`, `submodule <name> has local changes` | A dependency differs from its pin. | Run `git submodule update --init --recursive` and remove local edits. |
| `<n> .sol files in <where> are CRLF in the working tree (first: <file>); ...` | A CRLF checkout builds other bytecode and other CREATE2 addresses. | Run `git config core.autocrlf input` and check the files out again. |
| `forge is <version>, buildspecs pin <version>` | The forge on the path is not the pinned one. | Install the pinned version. |
| `environment variable <NAME> can change the build or the linking; unset it` | A `FOUNDRY_*` or `DAPP_*` variable is set. | Unset it. `FOUNDRY_FUZZ_SEED` is the only one allowed. |
| `.env line <n> is not a plain NAME=value line (make reads this file as code)`, `.env line <n> sets <NAME>, which can change the build or the linking` | A `.env` line has `$`, a backtick, a trailing backslash, or sets a `FOUNDRY_*` or `DAPP_*` name. | Rewrite the line. The message shows the line number only. |
| `foundry.toml line <n> sets <key>, which pins unchecked addresses` | `foundry.toml` or `~/.foundry/foundry.toml` sets `libraries` or `create2_deployer`. | Remove the key. |
| `Base mainnet needs RELEASE_COMMIT=<40-hex commit from the release PR>` | A mainnet broadcast has no `RELEASE_COMMIT`. | Pass the commit from the release PR. |
| `the release commit is <a>, not the expected <b>` | The tag commit differs from `RELEASE_COMMIT`. | Check out the tag the release PR names. |
| `error: Base mainnet needs BUILD_DIGEST, the digest the merge gate printed` | A mainnet run has no `BUILD_DIGEST`. | Pass the `build digest:` line of the merge gate for this commit. |
| `error: this build is <a>, the merge gate built <b>` | The local build differs from the merge gate's build of the same commit. | Rebuild from a clean tree on the pinned toolchain, and do not broadcast until the digests match. |
| `expected one build artifact for <name> in out/, found <n>: run make compile` | `out/` holds none or several artifacts for a contract. | Run `make compile`. |

## `prepare-sepolia-mocks` and `prepare-sepolia-fiat`

Source: `script/prepare/PrepareSepoliaMocks.s.sol`, `script/prepare/PrepareSepoliaFiat.s.sol`, `script/helpers/Deploy.sol`, `script/helpers/ScriptUtils.sol`.

| Message | Cause | Fix |
|---|---|---|
| `chain rents the real dependencies` | The chain's network config maps a USDC or an AYC venue (Base mainnet). The mocks have an open mint. | Run these steps on Base Sepolia only. |
| `currency config` | `config/<CURRENCY>.config.toml` does not exist. | Pass an existing `CURRENCY`. |
| `fiat decimals` | `[currency.rwaFiat].decimals` is 0 or above 18. | Fix the currency file. |
| `genesis_rate range` | `[zk_oracle].genesis_rate` is not above 1e18 and below 100000e18. | Fix the currency file. |
| `buffer` | `[currency.genesis].buffer` is 1e18 or more. | Fix the currency file. |

## `deploy-vifi`

Source: `script/deploy/DeployVifi.s.sol`, `script/helpers/Deploy.sol`, `src/MetaVifi.sol`, `src/VifiGovernance.sol`, `src/utils/Errors.sol`. All the script messages come before the first transaction.

| Message | Cause | Fix |
|---|---|---|
| `usdc: unmapped on this chain, pass it` | Base Sepolia maps no USDC and `USDC=` is empty. | Pass the `MockUSDC` from `prepare-sepolia-mocks`. |
| `usdc: mapped on this chain, drop the argument` | Base mainnet maps its USDC and `USDC=` is set. | Remove `USDC=`. |
| `usdc` | The resolved USDC has no code. | Pass the deployed `MockUSDC` of this chain. |
| `governance: no table for this chain` | `config.toml` has no `[governance.<chainId>]`. | Add the table. |
| `governance: no <role> for this chain` | A holder key is missing in the table. | Add the key. |
| `governance: zero holder` | A holder is the zero address. `[governance.8453]` keeps zero placeholders until the Safes exist. | Fill in the five Safe addresses before a mainnet deploy. |
| `governance admin`, `governance owner`, `governance guardian` | The Admin, the Owner or the Guardian address has no code, or is a key with EIP-7702 delegation code. | Use a Safe. A key cannot hold these roles. |
| `deployer is admin`, `deployer is owner`, `deployer is curator`, `deployer is allocator`, `deployer is guardian` | The signing key is also a configured holder. | Use a deploy key that no holder uses. |
| `poolmanager` | The chain's PoolManager has no code, or the chain has no network config. | Check `CHAIN_ID` and the RPC. |
| `permit2` | Permit2 has no code on this chain. | Use a chain that has Permit2. |
| `ayclib`, `airlocklib`, `waterfalllib`, `terminationlib`, `otclib`, `guarantorlib`, `varqlib`, `mintlib` | A linked library has no code. This happens after a manual `--libraries` pin. | Run the recipe with no `--libraries` flag. |
| `entry fee floor`, `exit fee floor` | `[vault_fees].entry_bps` or `exit_bps` is below the depth floor. | Raise the fee in `config.toml`. |
| `Core__PauseMaxOutOfRange(uint256 pauseMax)` | `[governance.windows].pause_max` is zero or above the compiled ceiling. | Fix the value in `config.toml`. |
| `AYC__RampOutOfRange(uint256 initialBps, uint256 stepBps, uint256 ceilingBps, uint256 window)` | A `[ayc.ramp]` key is missing (it reads as 0) or out of range. | Set all four keys. |
| `Governance__ExpirationOutOfRange(uint32 expiration)` | `[governance.windows].admission_execution` is zero or above 7 days. | Fix the value. |
| `Governance__ZeroAppointment()` | A role holder is the zero address at the constructor. | Fill in the table. The script label `governance: zero holder` usually stops it first. |

## `verify-genesis`

Source: `tooling/verify_deployment.py`. It exits non-zero and prints each `error:` line. Lines that start with `note:` are facts to read, not refusals. `check-upgrade` and the `check-*` recipes run the same tool, so they print these lines too.

| Message | Cause | Fix |
|---|---|---|
| `error: no record at broadcast/DeployVifi.s.sol/<chain>/run-latest.json` | No genesis record in this checkout. | Check out the record branch or deploy genesis. |
| `error: record names no commit that this checkout has`, `error: record was not built from an ancestor of HEAD` | The record's commit is missing or is not behind HEAD. | Fetch the tags, or use a checkout that contains the record's commit. |
| `error: record has pending transactions: the broadcast did not finish`, `error: record has transactions without receipts: the broadcast did not finish`, `error: record has a failed transaction` | The genesis broadcast stopped part way or a transaction failed. | Resume it as in "If genesis stops part way" in `script/README.md`. |
| `error: record belongs to another chain` | A transaction in the record has another chain id. | Use the record of this `CHAIN_ID`. |
| `error: record lacks <names>: deploy the current genesis first` | The record misses a contract or library the current build deploys. It is the record of an older release, or the last genesis run stopped before it sent anything. | See "If genesis stops part way" in `script/README.md` to find out if the run sent anything. Then deploy the current genesis from a release tag. |
| `error: record deploys <name> more than once`, `error: record must hold exactly one <name> deployment with arguments` | The record is not one genesis. | Use the record of one complete genesis. |
| `error: RPC chain does not match CHAIN_ID` | The RPC serves another chain. | Fix the RPC variable. |
| `error: Base mainnet needs two different RPCs: pass --rpc twice (CHECK_RPC_URL_8453 in make)` | A mainnet check has one provider. | Set `CHECK_RPC_URL_8453` to a provider of another company. |
| `error: the RPCs disagree on <name> ...` | The two providers answer differently at one block. | Do not go on. Find out which provider is wrong. |
| `error: chain read failed: cast <command> ...` (a check group can put its name before it, such as `error: roles: chain read failed: ...`) | A `cast` read failed. | Check the RPC. If the command is `cast logs`, the endpoint refused the block range: pass `LOG_QUERY_SIZE=200` for a public endpoint, or use a paid provider. |
| `error: <name> <address> has no code` | A recorded contract has no code. | The record or the chain is wrong. Do not fund the set. |
| `error: <name> <address>: code is <n> bytes, the build is <m>`, `error: <name> <address>: code differs from the build at byte <n>`, `error: <name> <address>: library does not hold its own address` | The deployed code is not this build's code. For a logic contract: not what the build's constructor returns with the addresses of the record and the numbers of `config.toml`. | Check out the commit that built it and run `make compile`. Do not queue or use logic that still differs. |
| `error: <name> <address>: the constructor of this build returns no code there. It reverts, or the RPC takes no state override` | The tool could not run the constructor of the logic contract. | Use an RPC whose `eth_call` takes a state override. If it does, `config.toml` holds a value that the constructor refuses. |
| `error: <name> <address>: an immutable holds another value in one of its places` | The code is not what a compiler writes. | Do not use the set, and do not queue that logic. |
| `error: <name>: the receipt of <hash> created <a>, the record says <b>`, `error: <name>: the transaction <hash> did not succeed` | A recorded creation did not happen as the record says. | The record is wrong. Do not use the set. |
| `error: <label> is <actual>, the record says <expected>` | A pointer (`core.factory()`, `core.keeper()`, `keeper.metaVifi()` and others) names another contract. | The set is not wired as genesis wires it. Do not fund a new set. |
| `error: record deploys two proxies over the logic at <address>`, `error: record has no proxy over <name>: deploy the current genesis first`, `error: the <name> proxy's construction must create one contract, the <name> proxy` | The record's proxies are not those of one genesis. | Use the record of one complete genesis from a release tag. |
| `error: the vault's cooldown_seconds is <n>, config.toml gives <m>` (or `epoch_length_seconds`) | `verify-genesis` found an epoch timing other than `[vault_epochs]`. | Right after genesis, do not fund the set. If the Curator retuned the timing later, `config.toml` must carry the new values. |
| `error: the vault's name() is empty`, `error: the vault's symbol() is empty` | The vault proxy answers without a share name or symbol. | Do not use the set. |
| `error: <proxy>'s initialized version is 0, expected 1` | A proxy was not initialized. | Do not use the set. |
| `error: factory.vpammHook() is <address>, which the beacon <beacon> does not list` | The vpAMM hook that the factory names is not a proxy of the vpAMM beacon. | Do not use the set. |
| `error: receipts: the CREATE2 transaction <hash> was not sent to <address>` | A recorded `CREATE2` did not go through the deterministic deployer. | The record is wrong. Do not use the set. |
| `error: <label> is <actual>, the pinned <CONSTANT> in script/helpers/Addresses.sol is <expected>` | The core's USDC (Base only), PoolManager or the keeper's Permit2 is not the pinned address. | The set rents a look-alike dependency. Do not fund it. |
| `error: <name> <address> holds <address> as an immutable, which the wiring does not give it`, `error: <name> <address> does not hold <address> as an immutable` | An immutable of the keeper or of a beacon differs from the wiring. | Do not use the set. |
| `error: <label>: <address> holds an immutable with bits above an address` | An immutable of the keeper or of a beacon is not an address or a small number. | Do not use the set. |
| `error: OracleGate.<door> maps to role <n>, not the Curator's <role>` | A gate door maps to another role. The Guardian's door has the same form. | The genesis binding is wrong. Do not use the set. |
| `error: <holder-key> <address> does not hold <ROLE>` | A configured holder lacks its role. | The sweep did not finish. Resume genesis. |
| `error: the deploy key <address> still holds <ROLE>` | The sweep did not revoke the deploy key. | Resume genesis. Until then the key can change everything. |
| `error: governance changed in <hash>, which is not a genesis transaction or a Safe execution` | An account other than genesis or a configured Safe changed governance. | Treat the set as compromised. |
| `error: <address> holds role <n>, and the config does not give it that role` | The events leave an account with a role the config does not give it. | Treat the set as compromised. |
| `error: governance events: the RPC gave no role grant of VifiGovernance since genesis: its answer is not complete`, `error: timelock events: the RPC gave no role grant of TimelockController since genesis: its answer is not complete` | The provider returned no event history or a part of it. | Use a provider that serves the logs since the genesis block. |
| `error: proof requests: the RPC gave no event of OracleZk since genesis: its answer is not complete` | The provider returned no event history of `OracleZk`. | Use a provider that serves the logs since the genesis block. |
| `error: OracleZk proof request of <currency> is <address>, the pinned <CONSTANT> in script/helpers/Addresses.sol is <expected>` | A bound request names a verifier other than the pinned Reclaim verifier. | Rebind the request through the Curator. |

## `check-upgrade`

Source: `tooling/verify_deployment.py` with `--upgrade`. It also prints every refusal of `verify-genesis`.

| Message | Cause | Fix |
|---|---|---|
| `error: CORE unset ...`, `error: UPGRADE unset ...` | An input is missing. | Pass both. |
| `error: UPGRADE is not the shape it must have (value not shown)`, `error: UPGRADE names <name> twice` | `UPGRADE` has another shape, a name that no upgrade reaches, data for a hook, or one name twice. | Write it as `<Name>:<logic>[:<data>],...`, with the names in [Upgrade the core](upgrade-the-core.md#check-before-you-queue). |
| `error: the data of <name> calls another upgrade` | `<data>` starts with the selector of `upgradeToAndCall` or `upgradeTo`. | Give the last logic contract in `UPGRADE`, and pass only the migration call as `<data>`. |
| `error: planned operation: the RPC gave no role grant of TimelockController since genesis: its answer is not complete`, `error: the planned operation <id> waits on the timelock, and the RPC gave no CallScheduled of it: its answer is not complete` | The provider did not return the timelock's events. | Use a provider that serves the logs since the genesis block. Do not rely on this run. |
| `error: <name> already runs <address>` | The proxy or beacon already holds the planned logic. | Remove that entry. |
| `error: operation <id> waits on the timelock and calls <address>: cancel it first` | Another queued operation touches a contract of this upgrade, or the timelock. It never expires. | Cancel it with the Owner or Guardian Safe. A batch that was queued with another salt or data is also such an operation. |
| `error: storage layout against <ref>: <change>` | The new build moves, retypes or removes a stored value of that release. | Do not queue it. Fix the source. |
| `error: storage layout: <ref> has no tooling/storage_layout.json, so its layout cannot be compared` | The genesis release or a later tag is older than the layout file. | Compare the layouts by hand with `tooling/check_storage_layout.py --against`. |

## `deploy-upgrade`, `propose-upgrade` and `propose-cancel-upgrade`

Source: `script/deploy/DeployUpgrade.s.sol`, `script/propose/ProposeUpgrade.s.sol`, `script/helpers/Deploy.sol`. `propose-upgrade` first prints every refusal of `check-upgrade`.

| Message | Cause | Fix |
|---|---|---|
| `error: CORE unset ...`, `error: TARGETS unset ...`, `error: OPERATION unset ...` | An input is missing. | Pass it. |
| `nothing was sent: every logic is deployed already, so there is no record to archive` | Each proxy logic of this build sits at `START_SALT` already. | Use the record of the run that deployed it, or pass another `START_SALT`. |
| `logic is not this build's CREATE2 deployment` | A logic address does not come from this checkout, from the live arguments and `START_SALT` on. | Run from the tag that deployed it, with the printed `START_SALT`. If it still fails, do not queue that address. |
| `logic not live` | After the simulated execute, a proxy or beacon does not hold the logic of its `UPGRADE` entry. | Give each contract one entry, with its last logic. Do not queue a batch that this refuses. |
| `upgrader changed` | The simulated execute moved the upgrader. | Do not queue it. A move follows [Move the upgrader](upgrade-the-core.md#move-the-upgrader). |
| `operation not pending` | `OPERATION` is not queued, or it ran already. | Read the id from the timelock's `CallScheduled` event. |
| Another revert from the simulation | The queue or the execute fails for the Safe in `config.toml`. | Read the error. Do not queue the upgrade. |

## `approve-issuer`

Source: `script/interactions/ApproveIssuer.s.sol`, `script/helpers/Deploy.sol`, `script/helpers/ScriptUtils.sol`. The script checks the USDC leg first, and the seed leg second. It mints nothing on any chain. It sends and signs nothing, and loads no keystore: it writes the Issuer's two calls to a file, and the Issuer sends them from its own wallet.

| Message | Cause | Fix |
|---|---|---|
| `issuer balance` | The Issuer holds less than the exact USDC stake or the exact seed. The message does not say which leg. | Read both balances with `cast call <token> "balanceOf(address)(uint256)" <Issuer>`. The deploy key transfers the missing amount (the funding step in `script/README.md`). |
| `issuer` | The `issuer` of the chain's table is the zero address. | Set `issuer` in `[currency.<chainId>]`. |
| `issuer: not set for this chain` | The chain's table has no `issuer`. A top-level `issuer` under `[currency]` is not read. | Add `issuer` to `[currency.<chainId>]`. |
| `rwa` | The `rwa` of the chain's table has no code. | Record the mock address of step 0 in `[currency.<chainId>]`. |
| `currency: no table for this chain` | The currency file has no `[currency.<chainId>]`. | Add the table. |
| `currency config` | The currency file does not exist. | Pass an existing `CURRENCY`. |
| `usdc: unmapped on this chain, pass it`, `usdc: mapped on this chain, drop the argument`, `usdc` | `USDC=` follows the rule of `deploy-vifi`. | See the `deploy-vifi` rows. |
| `rwaFiat is the core USDC` | The currency's `rwa` is the USDC token. | Fix the currency file. |
| `genesis_rate range` | `[zk_oracle].genesis_rate` is outside its admitted range. | Fix the currency file. |

## `sign-issuer-permit`

Source: `script/interactions/SignIssuerPermit.s.sol`, `script/helpers/Deploy.sol`, `script/helpers/ScriptUtils.sol`. The script sends and signs nothing, and loads no keystore. It writes the permit with an empty `signature` and the typed data the Issuer signs in its own wallet.

| Message | Cause | Fix |
|---|---|---|
| `keeper`, `ssamm hook`, `varq hook` | The address has no code. | Pass the `VifiKeeper` and the two hooks `deploy-currency-hooks` printed. |
| `deadline` | `PERMIT_DEADLINE` is not later than the block time. | Pass a later unix time. It must also outlast the Curator's delay. |
| `ssamm beacon code`, `ssamm logic code`, `varq beacon code`, `varq logic code` | A beacon of the factory, or the logic the beacon runs, is not this checkout's build for this core. | Check out the release tag that the live beacon and logic were built from. Do not sign for code you cannot rebuild. |
| `ssamm hook proxy`, `varq hook proxy` | The address is not a proxy that the factory's beacon for that hook deployed. | Pass the address `deploy-currency-hooks` printed. |
| `ssamm hook params` | The proxy does not hold the amplification and the commitment lock of the currency file. The beacon ran another logic when the proxy was deployed. | Run `deploy-currency-hooks` again. It passes over this proxy and prints a new salt. |
| `ssamm hook address`, `varq hook address` | The CREATE2 address recomputed from the salt differs from the one passed. | Pass the matching address and salt, `SSAMM_SALT` and `VARQ_SALT`. Do not sign for an address you cannot recompute. |
| `typed data digest` | The typed data the script built does not hash to the permit's digest, so no file is written. | Do not sign. The script and the Permit2 digest disagree, which is a bug: report it. |

## `deploy-currency-hooks`

Source: `script/deploy/DeployCurrencyHooks.s.sol`, `script/helpers/Deploy.sol`.

| Message | Cause | Fix |
|---|---|---|
| `keeper`, `core`, `rwa` | The address has no code. | Check `KEEPER` and the currency file. |
| `commitment_lock` | `[currency.ssamm].commitment_lock` is outside the compiled range. | Fix the currency file before the mine, because the factory refuses it only after the deploy. |
| `poolmanager` | The chain has no PoolManager. | Check `CHAIN_ID`. |
| `no hook salt in HOOK_MINE_LIMIT` | The mine found no salt in its search limit. | Run the recipe again. |

## `propose-currency-admission`

Source: `script/propose/ProposeCurrencyAdmission.s.sol`, `script/helpers/Deploy.sol`, `script/helpers/ScriptUtils.sol`. The script sends nothing and writes no batch when it refuses. It simulates every call as the Curator Safe, and a revert in the simulation comes out as it was thrown.

| Message | Cause | Fix |
|---|---|---|
| `keeper`, `oracle zk`, `rwa` | The address has no code. | Check `KEEPER` and the currency file. |
| `ssamm beacon code`, `ssamm logic code`, `ssamm hook proxy`, `ssamm hook address`, `ssamm hook params`, `varq beacon code`, `varq logic code`, `varq hook proxy`, `varq hook address` | The hook check of `sign-issuer-permit`, run again. | See the `sign-issuer-permit` rows. |
| `ssamm hook bound`, `varq hook bound`, `ssamm pool bound`, `varq pool bound` | The hook already serves a currency or a pool. | Run `deploy-currency-hooks` again. It passes over a proxy that a currency uses, and prints new addresses and salts. |
| `currency already registered on the gate` | The gate already holds this currency's rate. | The currency is admitted, or an admission half ran. Check `OracleGate` before you go on. |
| `float short of the vault leg: run fund-float` | `deployableFloat()` is below 90% of the provision. | Fund the float (`fund-float`) with more than the provision, because the entry fee and the buffer come out of the deposit. |
| `issuer permit: run sign-issuer-permit` | `output/permits/<chainId>/<currency>.json` does not exist. | Run `sign-issuer-permit`. |
| `rwaFiat is the core USDC` | The `rwa` is the USDC token. | Fix the currency file. |
| `issuer USDC balance: run approve-issuer`, `issuer rwa balance: run approve-issuer` | The Issuer holds less than the stake or the seed. | Transfer the missing amount to the Issuer. |
| `issuer USDC approval: run approve-issuer`, `issuer approval: run approve-issuer` | The Permit2 allowance is below the stake or the seed. A later `approve-issuer` of the same Issuer replaces the USDC allowance. | Run `approve-issuer` again for this currency. If another currency of the same Issuer also waits for its admission, approve the sum of the stakes (`script/README.md`, step 5). |
| `issuer permit below the USDC stake: run sign-issuer-permit`, `issuer permit below the seed: run sign-issuer-permit` | The signed caps are below the amounts the admission pulls. | Sign the permit again. |
| `issuer permit expires before admission: re-sign it later-dated` | The deadline is not later than the block time plus the Curator's delay. | Run `sign-issuer-permit` with a later `PERMIT_DEADLINE`. |
| `issuer permit nonce spent: run sign-issuer-permit` | An earlier version of the permit was redeemed, or the nonce was invalidated. | Check whether the currency is admitted. If it is not, the nonce was spent by hand: use a new keeper (a new genesis). |
| `issuer permit signature: run sign-issuer-permit` | The signature is empty or not valid for these parameters, this `genesis_rate` and this deadline. The script always writes an empty `signature`, so an account Issuer's file has none until the Issuer signs and the operator pastes it. A second run of `sign-issuer-permit` empties it again. | Run `sign-issuer-permit` again if a parameter changed. The Issuer signs the new `<currency>.typed-data.json` in its own wallet, and the operator pastes the signature into `<currency>.json`. A Safe pastes the Safe's signature, or approves the digest on-chain and leaves it empty. |
| `empty curator batch` | The batch has no call. | Check the currency file. |
| `curator has no permission` | The Curator cannot call a target of the batch, now or after a delay. | Read `canCall` for the Curator on each target. `verify-genesis` checks the gate doors. |
| `mixed curator delays` | The three calls have different delays. | Read `canCall` for the Curator on each target. |
| `trusted_url_prefix`, `request_parameters empty`, `request url`, `request method`, `rate extraction`, `date extraction`, `max_source_age`, `date_format`, `currency_name` | A `[zk_oracle]` or `[currency]` value does not fit the proof request. | Fix the currency file as `script/README.md` ("Rebinding a proof request") says. |
| `genesis_rate range`, `oracle timing` | `genesis_rate` is outside the admitted range, or `tau_m + tau_o` plus the one-hour activation delay is above `tau_stale`. | Fix the currency file. |
| `currency: no table for this chain` | The currency file has no `[currency.<chainId>]`. | Add the table. |
| `UnsupportedChain(uint256 chainId)` | The chain is neither Base nor Base Sepolia, so there is no Reclaim verifier. | Use a supported `CHAIN_ID`. |

## The Curator Safe executes the batch

Source: `src/oracle/OracleGate.sol`, `src/ViFiFactory.sol`, `src/VifiKeeper.sol`, `src/utils/Errors.sol`, OpenZeppelin `AccessManager`, Permit2. These come from the chain, from the schedule, the execute batch or the direct batch.

| Error | Cause | Fix |
|---|---|---|
| `AccessManagerNotReady(bytes32 operationId)` | The execute batch ran before the Curator delay ended. | Wait for the `delay seconds` the proposal printed. |
| `AccessManagerExpired(bytes32 operationId)` | The execute batch ran after the execution window. | Schedule it again with a new proposal. |
| `AccessManagerNotScheduled(bytes32 operationId)` | The schedule batch did not run, was cancelled by the Guardian, or already executed. | Run the proposal and the schedule batch again. |
| `AccessManagerAlreadyScheduled(bytes32 operationId)` | The schedule batch ran twice. | Go to the execute batch. |
| `Oracle__NotAuthorized(address caller, bytes4 selector)` (the gate), `Keeper__NotAuthorized(address caller, bytes4 selector)` (`VifiKeeper`), `AccessManagerUnauthorizedCall(address caller, address target, bytes4 selector)` (`VifiGovernance`) | The sender is not the Curator Safe, or the Curator has a delay and called the target directly. | Send from the configured Curator Safe. When the Curator has a delay, use the schedule and execute pair. |
| `OracleGate__CurrencyAlreadyRegistered(bytes32 currencyId)` | The gate already has this currency. | The admission ran, or half of it did. Read `OracleGate` before you go on. |
| `OracleGate__BadGenesisRate()` | `genesis_rate` is outside 1e18 to 100000e18, both ends excluded. | Fix the currency file and propose again. |
| `Factory__HookNotProxy(address hook)` | The ssAMM or VARQ hook is not a proxy that the factory's beacon for it deployed. | Deploy the hooks with `deploy-currency-hooks` and propose again. |
| `Factory__OracleGateRequired()` | The rate is zero or stale when `createCurrency` runs, or the rate source is not the factory's gate. | Execute the batch as one transaction. After a long delay, check the rate is not stale and propose again. |
| `Factory__ProofRequestUnbound()` | The proof request is not bound for the currency. | Execute all three calls in one transaction. |
| `Factory__AmplificationMismatch(uint256 signed, uint256 hook)`, `Factory__CommitmentLockTooLong(uint256 commitmentLock)` | A hook's amplification differs from the signed one, or its commitment lock is above the 90-day ceiling. | Deploy the hooks again from the current currency file. |
| `Keeper__IssuerStakeShort(uint256 expected, uint256 received)` | Permit2 moved less USDC than the stake (a fee on transfer). | Check the USDC token. |
| `Keeper__GenesisDilutesVault(uint256 navBefore, uint256 navAfter)` | The genesis would lower the vault's NAV. | Do not execute. Check the currency file's `premium` and `buffer`. |
| `SignatureExpired(uint256 signatureDeadline)` | Permit2 saw the permit after its deadline. | Sign a permit with a later `PERMIT_DEADLINE` and propose again. |
| `InvalidNonce()` | Permit2 already spent the permit's nonce. Another version of the permit was redeemed, or the nonce was invalidated by hand. | Check whether the currency is admitted. |
| `InvalidSigner()`, `InvalidContractSignature()` | The signature does not match the signer (EOA), or the Safe Issuer's EIP-1271 check failed. | Sign again with the right account, or have the Safe approve the digest. |

## The six drills of issue 346

Each drill is covered by a row above. The drills have not run on a live chain. When they run, record the transaction hashes in `deployments/84532.md`.

| Drill | Refusal to expect |
|---|---|
| An account that is not the Issuer sends the two approvals | `issuer USDC approval: run approve-issuer` at the proposal, because the allowance is on the sender and the Issuer's own is zero |
| An expired permit | `issuer permit expires before admission: re-sign it later-dated` at the proposal, `SignatureExpired(uint256)` at the execute batch |
| A re-signed permit | The earlier version stays valid. After one is redeemed, `issuer permit nonce spent: run sign-issuer-permit` at the proposal and `InvalidNonce()` at the execute batch |
| A stale `genesis_rate`, cancelled by the Guardian | No script refusal, because a proposal cannot see the rate days later. After the cancel, the execute batch gives `AccessManagerNotScheduled(bytes32)` |
| A front-run hook retry | No refusal. The beacon returns the proxy that the other sender deployed, and a rerun finds it again while it is unbound |
| A second currency of the same Issuer | `issuer USDC approval: run approve-issuer` when the later approval set a lower allowance than the earlier stake, or `issuer balance` when the stake is not funded |
