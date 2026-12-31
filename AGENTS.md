# AGENTS.md - ViFi

> Working guide for this repository, for humans and AI agents alike: how we build here. It currently covers code style, testing, releases, deployment, and tooling, plus issue, commit, and pull-request hygiene; Resources, Technical Docs, and Specs are stubbed at the end and filled in as the project grows.

---

## Code Style

> The conventions every contract, script, and config file in this repo follows. Follow them so the whole codebase reads in one consistent voice. This is the source of truth for code style: when in doubt, match what is written here.

> **Scope.** Two buckets:
> - **Always apply** - naming, banners, NatSpec, element ordering, Solidity idioms, the separate `Errors.sol` / `DataTypes.sol` files, and all testing / script / config / Makefile / foundry.toml / CI conventions. This is the look and feel; it is non-negotiable.
> - **Apply only where the architecture calls for it** - the `src/` folder taxonomy, the architecture mechanics (section 14), and symbolic domain-math names (only when the protocol has a whitepaper model with named quantities). This is the skeleton; it follows whatever the contracts actually need.

### 0. Baseline

- **Language / compiler**: Foundry + Solidity. First-party protocol code pins the exact version `pragma solidity 0.8.30;`. Vendored, mock, and glue interface files may float (`^0.8.20` / `^0.8.30`).
  - **The v4 stack constrains what a `0.8.30` file may import.** v4-core's `PoolManager.sol` pins `0.8.26` *exactly*, and no single compiler satisfies both pins - so a `0.8.30` file can import v4's interfaces, types, and libraries (`^0.8.24` / `^0.8.0`) but **never the concrete `PoolManager`**. This is not a limitation in practice: first-party code depends on `IPoolManager`, not the implementation. A test or script harness that must deploy a real `PoolManager` floats `^0.8.26` instead; Foundry compiles both versions in one run. `solc` is therefore never pinned in `foundry.toml` (section 10) - the per-file pragma selects the compiler.
- **License**: every file begins with `// SPDX-License-Identifier: MIT` on line 1.
- **Dependencies**: OpenZeppelin utilities plus the Uniswap v4 stack the spec builds on. Do NOT import Solmate directly (it is transitive via v4-core), do NOT add Solady or a new math library, and implement protocol math in-house.
- **v4-periphery snapshot**: vendored as a git submodule at commit `363226d9e1e2180b67bf6857023dbaad751010c5` (`lib/v4-periphery`). Pure *libraries* may be imported directly (`Locker`, `QuoterRevert`); base *contracts* are never imported — first-party periphery code that names an upstream v4-periphery source descends from it instead, and each such header names the reference file and states ViFi's material differences. Keep the pin here instead of repeating it in Solidity headers.
- **Upgradeability**: default posture is immutable, constructor-configured contracts. The exceptions are the core, the oracle contracts and the three hooks, all upgraded through one timelock. The core (`MetaVifi`), `OracleGate` and `OracleZk` each run behind an `ERC1967Proxy` with OZ UUPS upgrades. Each hook (`ssAMMHook`, `VARQHook`, `vpAMMHook`) is a `BeaconProxy`, and one `HookBeacon` for each kind names the logic that all its proxies run. Use OZ `Initializable` / UUPS only for a contract actually deployed behind a proxy. An upgrade may only append storage.
- **Imports**: always named imports, `import {Symbol} from "path";`. First-party imports use absolute remapped paths (`import {Errors} from "src/utils/Errors.sol";`), not relative `../`. Dependency aliases: `@openzeppelin/`, `@openzeppelin-upgradeable/`, `@forge-std/`.

---

### 1. Directory taxonomy under `src/`

The core deployables sit at the `src/` root; everything else is grouped by domain. Each deployable is still paired with its own `<Contract>Storage.sol` base where the pattern (section 2) applies:

| Folder | Holds |
|--------|-------|
| `src/` (root) | The core deployables that drive the protocol lifecycle: `MetaVifi` (the core ledger), `VifiKeeper`, `ViFiFactory`, `VifiGovernance`, `ViFiLens` + `ViFiLensStorage`. |
| `src/hooks/` | Uniswap v4 hook contracts (`VARQHook`, `vpAMMHook`, `ssAMMHook`). |
| `src/tokens/` | Token implementations (`FT`, `RT`) and first-party abstract base contracts shared through inheritance (e.g. `SplitLeg`). |
| `src/math/` | Pure/stateless first-party math libraries (`ExitMath`, `GenesisMath`, `ssAMMMath`, `VARQMath`, `vpAMMMath`). |
| `src/lib/` | Domain logic libraries: those linked into `MetaVifi` (`AirlockLib`, `CoreLib`, `GuarantorLib`, `MintLib`, `OtcLib`, `TerminationLib`, `VARQLib`, `WaterfallLib`) and the proof parsing `OracleZk` uses (`ReclaimProofUtils`). |
| `src/ayc/` | AYC adapter contracts (`BaseAYCAdapter`, `ERC4626Adapter`, `SusdsAdapter`). |
| `src/vault/` | The vifiUSDC share vault (`VifiUSDC`, `VifiUSDCStorage`). |
| `src/oracle/` | Rate-source / oracle contracts, each with its storage base (`OracleGate` + `OracleGateStorage`, `OracleZk` + `OracleZkStorage`). |
| `src/interfaces/` | `I`-prefixed external interfaces. Nest third-party interfaces in a subfolder (e.g. `src/interfaces/stableswap/`). |
| `src/utils/` | Shared libraries and helpers (`Errors.sol`, `DataTypes.sol`). |
| `src/mocks/` | Testnet-only stand-ins. Self-label them as non-mainnet in a header comment. |

---

### 2. File-separation pattern (types and errors live in their own files)

- **`src/utils/Errors.sol`** - `library Errors`: every custom error for the whole protocol, grouped by contract scope with blank-line separators. No logic.
- **`src/utils/DataTypes.sol`** - `library DataTypes`: shared enums and structs (per-entity state, param bundles, swap params). May import interface types for typed fields.
- Concrete contracts `import {Errors}` and `import {DataTypes}` and use them directly.
- **`src/<Contract>Storage.sol`** - `abstract contract <Contract>Storage`: the state of ONE contract, which that contract inherits (`contract ViFiCore is ViFiCoreStorage, IViFiCore`). Splitting it out keeps the deployable reading as logic only. Storage bases are **per-contract**, never a single shared base that several contracts inherit. Declarations sit under a `Storage Variables` banner (section 4) and are **append-only**: new variables go at the end, existing ones are never reordered or removed. Where a contract's design calls for a namespaced-storage (ERC-7201) struct, that struct lives here too, following the spec's layout.
- **The constructor lives in the storage base whenever it assigns an `immutable`.** Solidity requires an immutable to be assigned in the constructor of the contract that DECLARES it, so a derived constructor cannot write one. The input validation moves there with it - that is also what keeps FRE-PI ordering (section 6) honest, since a `require` left in the derived constructor's body would run AFTER the base had already assigned.
- **Local scratch structs stay next to their consumer** (stack-depth workaround), named with suffixes: `...Locals`, `...Context`, `...Totals`, `...Params`, `...Quote`, `...Snapshot`, `...State`.

---

### 3. Naming conventions

| Identifier class | Rule | Example |
|------------------|------|---------|
| Mutable storage | camelCase unless the domain-math exception below applies; no prefix is required | `governance`, `entryFeeBps` |
| Immutable | `i_` + camelCase | `i_minter`, `i_parent` |
| Constant | `ALL_CAPS_SNAKE` (any visibility) | `MAX_BPS`, `PARAM_CHANGE_DELAY` |
| Constructor / `initialize` params | leading `_` + camelCase | `initialize(address _usdv, address _owner)` |
| Setter param mirroring/shadowing a storage or inherited name | leading `_` | `_alpha`, `_owner` (avoids shadowing `Ownable.owner`) |
| Ordinary function params & locals | bare camelCase | `pool`, `collector`, `currencyId` |
| Internal/private mutators & access guards | leading `_` | `_onlyGovernance`, `_mint`, `_updateHoldings` |
| Internal pure/view math getters | bare camelCase (documented exception) | `getOR`, `lambda`, `sqrt`, `getLpValuation` |
| Events | PascalCase, `indexed` on lookup keys (up to 3) | `event Expansion(bytes32 indexed currencyId, ...)` |
| Custom errors | `Scope__PascalCaseName`, centralized in `Errors.sol` | `VFE__TransferFailed()`, `VFE__SwapBalanceMismatch(uint256 reported, uint256 received)` |
| Shared structs / enums | PascalCase, in `DataTypes.sol` | `enum HoldingKind`, `struct CurrencyCoreDetails` |
| Interfaces | `I` prefix; small ones may be declared inline above the consumer | `IOracle`, inline `interface IUSDV is IERC20` |
| Mappings | prefer named-key syntax for complex maps | `mapping(bytes32 currencyId => address pool) public ...;` |
| Domain math quantities | camelCase mapping of the whitepaper symbol: base letter lowercased, subscript kept as a capital | `X_R -> xR`, `S_U -> sU`, `O_R -> oR`, `Y_F -> yF`; Greek spelled out (`gamma`, `lambda`, `tau`, `theta`, `rho`); superscripts fold in (`A^ss -> aSS`, `f^ss -> fSS`) |
| Pool tokens ssAMM / vpAMM / VARQ | verbatim, lowercase when opening a lowerCamel name, ALL_CAPS in constants | `ssAMMHook`, `IssAMMHook`, `vpAMMFeeUnsupported`, `minessAMMHook`; `ssammKey`, `vpammKey`; `SSAMM_HOOK_FLAGS`; TOML keys stay snake (`[currency.ssamm]`) |

**The one soft rule**: a leading `_` on a parameter is required for constructor/`initialize` params and for any param that would shadow or directly mirror a storage/inherited name; every other param stays bare camelCase.

**Number formatting**: underscore digit grouping (`10_000`, `1_000_000e6`); time via unit suffixes (`7 days`, `10 minutes`); annotate scaled literals and state with decimal/unit comments (`// 18d`, `// (6 decimals)`).

**Decimals & rounding**: annotate scale/units in comments and follow the spec's decimal domains; where a conversion rounds, round **favor-the-protocol** (the residue stays protocol-side).

---

### 4. Section banners (house visual style)

Separate every logical section with a decorative 3-line Unicode "cosmic" banner, 4-space indented, title centered:

```
/*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
/*                  Initializer ( for VFE )                  */
/*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
```

- The sparkle top/bottom lines are hand-tuned, not byte-identical everywhere. Keep the three-line shape and the centered title.
- Common section titles: `State variables`, `Structs Definitions`, `Event Definitions`, `Initializer ( for X )`, `External functions`, `User facing Getter functions`, `Modifiers Definition`, `Constant Variables`, `Storage Variables`, plus domain-specific sections (e.g. `Valuation Functions`, `Holdings Accounting`).
- **Contract-name figlet banner**: each top-level deployable contract opens (right after imports/pragma) with a large multi-line ASCII-art banner of its name inside a `/* ... */` block. Interface and library/util files do NOT get a figlet banner.
- Secondary dividers are allowed situationally: `/*====...====*/` boxed rules, `// ==== Section ==== //`, `// --- label ---`, and inline `// === STEP N: ... ===` markers inside long functions.

> Tooling note: `forge fmt` does not touch comment contents, so the Unicode banners are safe and never reformatted.

---

### 5. NatSpec

- **NatSpec lives in the interface, not the implementation.** Each contract has an `ISomething.sol` interface that carries the full per-function NatSpec. The implementation stays terse: a short `///` note only where behavior is non-obvious, plus inline `//` comments.
- **No `@author`, `@title`, or `@custom:` tags** - with one required exception: `@custom:storage-location erc7201:...` on an ERC-7201 storage struct (the standard mandates it).
- **`@inheritdoc` is the implementation's link back to its interface** (decision 2026-07-25). An external/public function implementing a documented interface member carries `/// @inheritdoc ISomething`, plus an implementation-only `@dev` where the contract does something the ABI should not describe (which ledger a write lands in, why a helper is split). It never restates the interface block, never substitutes for writing it, and is not used where the interface declares nothing - internals, overrides of a third-party base, and interface-less contracts keep the terse `///` note.
- **Interface function NatSpec**: `///` lines in the v4-core style - one short `@notice`, an `@dev` only for what a caller must know, and plain `@param` / `@return` lines with units. No backticks around symbols. Tag order: `@notice` then `@dev` (optional) then `@param` (in signature order) then `@return`.
- **Document all external/public functions densely on the interface.** `@dev` carries the usage context a caller needs, in plain words: no decision codes, doc or line references, issue numbers, maths symbols or derivations. For any function whose arguments or returns carry risk, the interface must state: **units/scale** (`[ray]`, `18d`, `bps`); the **sign convention** of signed quantities (e.g. `BalanceDelta` owed-to vs owed-by the caller); **manipulation surfaces** (inputs/returns that are attacker-influenced, oracle-derived, spot-price-based, or flash-loanable); and **explicit warnings on returns unsafe to act on directly** (e.g. a quote that must never be used as a settlement price). If a value can be gamed, say so at the ABI, not buried in the impl.
- **Tell a caller what they need, not how to push against it.** A comment has three jobs: a reader can check a function's intent from its description alone; nobody has to follow maths or find a document to understand it; and nobody gets a map of the code's weak points from it. State a limitation, tolerance or rounding residue only as far as a caller must know it to use the function safely (the warnings above stay). Do not explain where a bound is loose, which inputs bring a guard closest to failing, or how the quantities behind a function relate beyond what it computes. This never costs honesty: a comment never claims a function does something it does not.
- **Inline `//` comments state a fact in a few lines.** Explain an edge case in 2-4 lines: what the code does and what breaks if it changes. Never cite the spec: no `canon`, `.md` file, `file:line`, rule id, issue number, date, or test name. Say the fact in words and name a spec symbol by its code identifier. Start an unsettled design question with `Open:` and a deliberate departure from the spec with `Deviates:`, with no id or date. `make lint-comments` (`tooling/check_inline_comments.py`) enforces this on every file in `src/`.
- **Design decisions live in the tech specs, not in this repo.** A decision number in a comment (`D116`, `V3`) names a row of the decision register in [protocol_design_docs](https://github.com/ViFiLabs/protocol_design_docs): vificore-tech-spec section 13 and vifiusdc-tech-spec section 14. A new design decision goes into the owning tech spec through a docs PR, never into a design note here.

---

### 6. Contract-level patterns & ordering

- **Element ordering within a contract**: order by **protocol lifecycle, not by visibility**. Canonical top-to-bottom skeleton: `using` directives -> inline interfaces (if any) -> structs -> events -> constants -> storage -> modifiers -> constructor / `initialize` -> external/public **state-changing** functions in **protocol-lifecycle order** (the order a caller drives the system, e.g. `initialize` -> `deposit`/`mint` -> `swap` -> `settle`/`withdraw`) -> internal helpers (grouped by domain) -> **view / getter functions last** -> `fallback()` / `receive()` last of all. When a contract spans several domains, keep domain grouping inside the external block, but the spine is lifecycle order - not mutating-vs-view interleaving, and views are collected at the bottom rather than trailing each domain group.
- **Initialization**: an immutable contract is **constructor-configured** - no proxy, no initializer. The core, the oracle contracts and the hooks are behind proxies: the constructor of the logic sets the immutables and closes the initializer (`_disableInitializers()`), and `initialize` writes the storage a new proxy starts with. Use OZ `Initializable` + `initialize(...)` + `constructor() { _disableInitializers(); }` ONLY for a contract actually deployed behind a proxy. A `bool isInitialized` guard is acceptable for a non-upgradeable one-shot setup.
- **Access control**: use a role-gated base with named role modifiers, or OZ `AccessControlEnumerable` / `Ownable`, as the design calls for; permissionless/keeper entry points carry no gate. Custom modifiers delegate to an internal `_check()` (`modifier onlyX() { _onlyX(); _; }`) to shrink bytecode.
- **Errors over strings**: prefer `require(cond, Errors.X())` (0.8.26+ form) and `if (!cond) revert Errors.X();`. Reserve string-message reverts for mocks / low-level spots. Namespace mock revert strings (`"MockX: reason"`).
- **Reentrancy: strictly follow FRE-PI ordering (this replaces plain CEI).** In every state-changing function, order the body as:
  1. **F**unction - entry / signature (and any modifier gate).
  2. **R**equirements - all input validation and precondition checks up front (`require` / custom-error reverts).
  3. **E**ffects - all state mutations, completed BEFORE any external call.
  4. **I**nteractions - external calls (token transfers, callbacks) only after effects are settled.
  5. **P**rotocol-**I**nvariants - assert the protocol's invariants still hold at the end (e.g. `if (!_solvent()) revert Errors.X__SolvencyInvariantViolated();`).
  Add OZ `ReentrancyGuardUpgradeable` (`nonReentrant`) on core state-changing external entrypoints as defense-in-depth, but FRE-PI ordering is the primary guarantee, not the guard.
  - **Flash-accounting refinement of the P step.** In a lock design (the core), the invariant assertion moves to *lock close* (via a touched-currency set), not the primitive's end - mid-lock state is intentionally inconsistent. Direct (non-lock) calls still assert at function end.
- **Loops**: write the plain, readable form `for (uint256 i = 0; i < len; i++) { ... }`. Do NOT hand-roll the `unchecked { ++i }` micro-optimization; rely on a high `optimizer_runs` (section 10) to lower the loop instead. Readability of the hot path beats an increment trick the optimizer already performs.
- **`slither-disable-next-line` always carries a reason after a comma**: `//slither-disable-next-line uninitialized-state , set in constructor`. Add a rationale to every intentional disable.

---

### 7. Script / deployment conventions (`script/`)

Layout - actor folders, with a load-bearing `.s.sol` vs `.sol` distinction:

| Folder | Purpose | Suffix |
|--------|---------|--------|
| `script/prepare/` | Testnet external assets and feeds | `Prepare<Thing>.s.sol` |
| `script/deploy/` | Protocol and per-currency deployment scripts | `Deploy<Thing>.s.sol` |
| `script/propose/` | Safe batch generation without a signing key or broadcast | `Propose<Thing>.s.sol` |
| `script/helpers/` | Reusable wrappers imported by scripts (never run directly) | `<Thing>.sol` (no `.s`) |
| `script/interactions/` | LP and Issuer on-chain interactions | `<Thing>.s.sol` |
| `output/` (gitignored) | Disposable run reports written by deploy scripts | `*.json` |

**Deploy scripts are thin, untested shells.** All deploy logic (config resolution, deployment, post-deploy verification) lives in the shared `script/helpers/Deploy.sol` library the test suite exercises directly; the `.s.sol` script only adds broadcast, logging, and the run report. Tests never execute a script entry point, so scripts need no execution-context introspection (`vm.isContext`) - same factoring as aave-v4 (`src/deployments/` orchestration) and uniswap v4-periphery (`test/shared/Deploy.sol` helpers).

**Unified wrapper patterns** (three idioms):
1. Stateless `library` of pure/view script helpers. Single source of truth for the logic it wraps (deploy steps, timing, parsing). Consumed by scripts and tests alike.
2. Factory-function `library` that encapsulates a whole construction behind one overloaded function (a defaults arm + a full arm).
3. Constructor-executed deployer `contract`: does its work in the constructor, stashes results, exposes a getter; invoked inline as `(new XDeployer(...)).getX()`.

**Chain handling**:
- Operator addresses are resolved from `config.toml` (global, or keyed by chain id), never hardcoded per deploy. Chain binding lives at the invocation layer: the deploy recipe pins `--chain-id` from `CHAIN_ID=` (default Base Sepolia), which forge checks against the RPC; scripts stay chain-agnostic and read `block.chainid`. There is no Solidity chain registry beyond `Addresses.isMainnet`, which only gates `Addresses.reclaimVerifier`.
- `block.chainid` switches are used ONLY for immutable infra that genuinely differs per chain (factory addresses, verifier, mock-vs-real gating).
- Prefer a resolution-order fallback for infra: the official mapping in `Deploy.networkConfig` (over the constants in `script/helpers/Addresses.sol`) -> fresh deploy + configure.
- **Addresses are injected at deployment.** A contract under `src/` takes every third-party address it depends on as a constructor argument and never imports `Addresses`. The deploy helper supplies them: `Deploy.networkConfig` for an address that differs per chain, the `Addresses` constant for a venue that exists on one chain. Where a dependency reports its own parts, the constructor checks the arguments against them (a PSM3 names its own USDC and sUSDS).
- Avoid in-script forking as the default: only `createSelectFork` when NOT anvil / NOT test / NOT script context (Foundry treats in-script forking as multi-chain execution, which breaks linked libraries).

**Foundry idioms**:
- `run()` may return rich structs for test assertions.
- `setUp()` only on the main deploy script (reads config, resolves governance, optional fork, prints code sizes); simpler scripts do setup inline in `run()`.
- Broadcast with an explicit sender: `vm.startBroadcast(<sender>)` / `vm.stopBroadcast()` - never a raw private key.
- **Env vars are for secrets/RPC/mode only** (`vm.envString` for `RPC_<CHAIN>`, `PASSWORD`, `VFE_SCRIPT_MODE`). All addresses and numeric params come from TOML, not `vm.envAddress`/`vm.envUint`.
- Add test-hook setters (`setConfigToml`, `setCurrenciesToml`, `setCurveFactoryRegistryPath`) plus context guards (`isTestContext(vm)`, `isScriptContext(vm)`, `isBroadcastContext(vm)`) so scripts are unit-testable without files and skip forking in tests. File-writes gate on `isBroadcastContext` specifically (section 8).

**Post-deploy verification (hard convention)**:
- Guard every free input with a `require` that can actually fire: config values before broadcast, and operator-supplied dependency addresses at the deploy seam (a dependency's `code.length`, since a constructor only zero-checks). Do NOT re-assert what `new` already guarantees - a post-deploy readback of a constructor-set immutable can never fire and is dead weight that reads as a real threat model (section 11; the v4-periphery `01_PoolManager` shape is a fresh `new` with no guards at all). Deploy scripts still double as deployment self-tests; the requires just live where the inputs are free.
- Use short bare-label reasons for these asserts (`require(vault.asset() == asset, "asset")`), distinct from the `Scope__Error` production convention.

**Logging / output**:
- Use `console` from `@forge-std/console.sol` (not `console2`).
- Print each deployed address with a labeled `console.log`. Optionally emit a generated frontend-config blob (TypeScript `export const X_CONTRACT_ADDRESS`).
- Custom deterministic stringifiers `toAsciiString(address)` / `toHexString(bytes32)` for JSON/TS output (checksum-free, lowercase).

**Deployment audit trail (`broadcast/`)**:
- **Commit `run-latest.json` under `broadcast/`, and only it.** Foundry writes `broadcast/<Script>.s.sol/<chainId>/run-latest.json` on every broadcast; keep it in git as the per-chain record of exactly what was deployed, with what calldata, in what tx order - it is THE record: deployed addresses are read from here (or from the chain), never from the disposable `output/` run reports. The file is overwritten per deploy, so git history holds the full deployment sequence; the timestamped `run-<ms>.json` duplicates are gitignored (uniswap/v4-periphery pattern).
  - **Exception: a script more than one currency reuses.** `DeployCurrencyHooks.s.sol` runs once per currency, so `run-latest.json` alone only ever holds the last currency's hooks. Its Makefile recipe also archives each run to `broadcast/DeployCurrencyHooks.s.sol/<chainId>/<currency>.json`; commit that archive for every currency, not only `run-latest.json`.

---

### 8. Config conventions (`config.toml` + `output/`)

- **TOML for human-edited config; disposable JSON run reports for script output.** The two live in different directories so fs_permissions enforce the split: `config.toml` sits at the repo root under a read-only grant, run reports under a read-write grant on `output/`. Foundry permits an access if *any* granted path covers it, so the human file must stay outside every read-write directory.
- **Placement rule: config is what we control.** A value belongs in `config.toml` only if ViFi decides it and an operator may legitimately retune it per deployment or environment without a code change: `[governance.<CHAIN_ID>]` (the Safes that hold each role), `[treasury_adapter.<CHAIN_ID>].address`, future protocol params. Values we do *not* decide are facts, not config, and live in Solidity - where the compiler checksums addresses and a typo'd name is a build error instead of a silent lookup miss:
  - Canonical third-party contract addresses (USDC etc.): constants in `script/helpers/Addresses.sol`, named `<THING>_<CHAIN>`, each with a block-explorer link comment, only for chains the Makefile's `RPC_URL_<id>` table covers. Scripts and tests read them; `src/` never does (section 7, chain handling).
  - Chain ids: passed to deploy recipes as `CHAIN_ID=` and pinned via `--chain-id`, which forge checks against the RPC. No Solidity chain registry (the one exception is named in section 7).

  When adding a value, ask who sets it: fixed by a third party -> Solidity constant; a ViFi decision an operator tunes -> `config.toml`; produced by a deploy -> the committed `broadcast/` artifact (plus a disposable `output/` run report), never either of the first two.
- Parsers tolerate multiple `config.toml` key shapes (`.<id>`, `._<id>`, `.<name>`) for backward compat.
- Large integers are stored as quoted decimal strings (TOML int limits); parse with a `parseTomlUint` -> `parseDecimalUint(parseTomlString(...))` fallback.
- **Scripts never round-trip TOML.** `vm.writeToml` rebuilds the document from its parsed values and silently strips **every comment in the file**, so `config.toml` is hand-edited and **read-only to scripts** - enforced by the fs_permissions layout above. Machine-written output goes to `output/`, which has no comments to lose. Where a script genuinely must extend the TOML (e.g. appending a `[[currencies]]` block), read the file and `vm.writeFile` the original text plus the addition; never reach for a cheatcode that reserializes the document.
- **The committed record of a deployment is the `broadcast/` artifact forge writes** - what was deployed, with what calldata, confirmed on-chain. Run reports under `output/` (`<thing>.chain_<chainId>.json`) are disposable logs of the last run, written unconditionally (dry runs included) precisely because they are gitignored and authoritative for nothing. Never read a deployed address from `output/`.

---

### 9. Makefile

- Terse recipe-per-op, env-driven; recipes prefixed `@`, grouped by concern with blank-line separators. Robust bash in multi-line recipes: `set -euo pipefail`, `trap cleanup EXIT`.
- Chain ids, tool paths, and script knobs are `?=` variables at the top, so every one of them is override-able from the environment (`BASE_SEPOLIA_CHAIN_ID ?= 84532`, `VIFI_SENDER ?= $(shell cast wallet address ...)`).
- **Target naming**: `<verb>-<subject>[-test][-simulate]`, chain-agnostic. The target chain is a parameter, not part of the name: `make deploy-vifi CHAIN_ID=<id>` (default Base Sepolia), with the RPC resolved from the `RPC_URL_<id>` table and a `check-rpc` guard refusing unconfigured chains. Simulate/broadcast pairs differ only by `--broadcast`. Mode threaded via env prefix on the recipe (`@VFE_SCRIPT_MODE=PROPOSE $(FORGE) script ...`).
- Standard `forge script` flags: `--account deployer --password $(PASSWORD) --disable-block-gas-limit --slow --delay 100 --rpc-url ... --broadcast --chain-id ...`. Keystore account auth, not raw keys.

---

### 10. foundry.toml / format

> The committed `foundry.toml` is the source of truth for the build itself. What follows is the reasoning behind it, which must survive any edit to it.

- **Never pin `solc` globally** - the per-file pragma selects the compiler. See the v4 import constraint in section 0 for why.
- **`optimizer_runs = 200`.** Core contracts are deployed once and interacted with forever, so runtime gas normally dominates deploy cost - but MetaVifi sits against the EIP-170 24,576-byte wall, and everything at or above 100,000 runs emits byte-identical code (measured 2026-08-18; see the `[profile.default]` comment in `foundry.toml`). The previous 44,444,444 bought nothing over 100k while costing 6 KB against that hard limit; the runtime price of the drop stays under 2% on every measured path, and under 0.1% on the core primitives. This margin is a one-time buyback, not a repeatable lever - the next size pressure is deliberate surface reduction (`Extsload`, section 14; tracked for the core's computed getters in #143), not a further optimizer drop.
- **`evm_version = "cancun"`** - the core relies on EIP-1153 transient storage for flash accounting.
- **`allow_internal_expect_revert = true`** so revert-shape fuzz tests (section 13) can `vm.expectRevert` on reverts thrown from internal library calls.
- **`bytecode_hash = "none"`** only when deploying via CREATE2 at a mined salt (deterministic initcode across machines); otherwise leave the default. This repo sets it: the hooks deploy at mined salts in the scripts and in every fork fixture, and the default ipfs hash covers nested-lib remappings that carry the absolute checkout path, so each CI checkout mined different hook addresses and gas snapshots and token-order-sensitive tests flaked between builds.
- **Profiles escalate depth; only `nightly` changes the seed.** `default` -> `pr` -> `ci` -> `nightly` raise fuzz `runs` and invariant `depth`. `default`, `pr` and `ci` share one **fixed `seed`**, mirrored in `.env` as `FOUNDRY_FUZZ_SEED` - keep the two in sync, so every gate run is reproducible and only depth changes. `nightly` takes a fresh seed per run, the build's Unix timestamp, so successive nights explore new inputs; the log prints it, and `FOUNDRY_PROFILE=nightly FOUNDRY_FUZZ_SEED=<seed>` reproduces a failure (decision 2026-10-19). `ci` is sized to finish well inside the merge gate's timeout: a fuzz test runs on one thread, so the slowest single test sets the wall time. A test too expensive for a profile's run count takes a per-profile inline cap (`/// forge-config: pr.fuzz.runs = N`) with the measurement that justifies it. Select with `FOUNDRY_PROFILE=`; `debug` drops `via_ir` for fast local iteration.
- **Pin dependencies.** Commit `foundry.lock` to freeze submodule revisions; reuse a dependency's transitive submodules via remappings rather than re-installing duplicates (solmate is reused from v4-core - never install or import it directly).
- **Remappings live in `foundry.toml`, not `remappings.txt`.**
- **Formatter is `forge fmt` (no `scopelint`).** It is a formatter, not a naming linter, so mutable-storage camelCase, `i_`, domain-math, and `ALL_CAPS` pass untouched. `wrap_comments` stays **off** so the banners (section 4) survive byte-for-byte. CI enforces `forge fmt --check`.

---

### 11. CI/CD

> `pr.yml` (light gate, on `pull_request`) and `merge.yml` (heavy fuzz/invariant profile, on push to the default branch) are committed. What follows is what must stay true of them.

- **Coverage is a hard gate, not advisory: 95% of `src/` lines** (`script/`, `test/`, and `src/mocks` excluded). The 5% is slack for lines that are reachable in production but impractical to trigger in a test - not a budget to spend. its a relaxed gate for 5% of code paths but ideally we must aim for 100%.
- **Never reach a branch by fabricating a state the contract under test cannot be in.** Etching oversized code onto a contract the EVM just deployed, or forcing a value its constructor already rejects, proves nothing: that guard cannot fire in production, so **delete the guard rather than test it**. A guard earns its place only if a call can plausibly succeed while violating it. The test is reachability, not which cheatcode was used - mocking an external dependency that really can misbehave is required, not discouraged (section 13).
- **Coverage is a regression tripwire, not a quality measure.** It cannot see a missing assertion - an `emit` line counts as covered with or without `vm.expectEmit`. Assertions stay a review responsibility.
- **`forge fmt --check` MUST run and fail the build on any drift** (guarantees `forge fmt` was run).
- **Protocol events live in the interface slice that owns them.** `tooling/check_event_surface.py` MUST run in pre-commit and both build gates; every first-party event declaration under `src/` (excluding `src/mocks/`) sits in an `interface` under `src/interfaces/`, next to the functions that emit it - the v4-core pattern, where `IProtocolFees` declares the fee events and `IERC6909Claims` the claim events. The core's slices live in `src/interfaces/core/`, and `IMetaVifi` is the umbrella that inherits them all and declares no event of its own. The tool enforces the location, the `interface` kind and the empty umbrella; that an event sits in the slice whose functions emit it stays a review check.
- **Custom errors live in `src/utils/Errors.sol`.** `tooling/check_errors_surface.py` MUST run in pre-commit and both build gates; every first-party `error` declaration under `src/` (excluding `src/mocks/`) sits in `library Errors` as `Scope__PascalCaseName`, grouped by the contract that raises it, and no contract, library or hook declares an error of its own. A library that reverts for the core raises a `Core__` error, not another contract's. The tool enforces the location and the `Scope__Name` shape; that an error sits in the right scope stays a review check.
- **The core's storage layout only grows.** `tooling/check_storage_layout.py` MUST run in both build gates against `tooling/storage_layout.json`. A pull request that removes or moves a row of that file is a storage break.
- **Gas / bytecode snapshots as a merge gate.** Use Foundry's built-in `vm.snapshotGasLastCall("label")` on every user-facing entrypoint and `vm.snapshotValue("<contract> bytecode size", address(x).code.length)` on each deployable, and commit the resulting `snapshots/*.json`. With `FORGE_SNAPSHOT_CHECK=true`, any gas or size drift fails CI, so a regression is a review artifact rather than a production surprise. The bytecode-size snapshot doubles as a **hard 24 KB (24_576-byte) deployability gate** - a contract that grows past the EVM limit fails here, not at deploy time. If a contract is near the limit, prefer `Extsload`/`Exttload`-style external storage reads (section 14) over adding view getters.
- **Tests run `--isolate`**: each top-level call becomes its own transaction, which is what makes the gas accounting behind those snapshots accurate.
- **The Foundry toolchain is pinned to an exact version, never `stable` / floating** - gas snapshots are meaningless if the toolchain drifts underneath them. Bump it deliberately, in its own PR, and re-record the snapshots in the same change. If Vyper deps are ever added, pin the Vyper version and compile it before tests.
- Fork tests get RPC-URL secrets injected; in-progress runs are cancelled via `concurrency`.

---

### 12. Gotchas that keep the codebase clean

- **Spelling**: identifiers, errors, and comments use correct English (`Privileges`, `separating`, `Violated`). A misspelled identifier becomes permanent once other code and tests depend on it, so get it right the first time.
- **ALL_CAPS is for `constant` / `immutable`**: give a mutable storage variable an ALL_CAPS name only when there is a concrete reason it cannot be `constant` (for example a set-once value kept in storage to minimize deployment bytecode). When you do, add a `slither-disable` comment explaining why.
- **Define shared constants once**: chain ids and other cross-file constants live in a single helper/library and are imported everywhere - never duplicate them across a script and its helper.
- **Deprecate by annotation, not deletion.** When a public constant, action/command code, function selector, or enum value becomes unsafe or superseded, keep it in place and mark it: `/// @notice DEPRECATED: <reason> - use <replacement> instead.` Deleting a value silently shifts every value after it (enum ordinals, action IDs, packed selectors) and breaks integrators and any stored calldata. Keep the slot, warn on it.

---

### 13. Testing

> Where anything below conflicts with the official Foundry testing documentation, **the Foundry docs win.** These are conventions layered on top of standard Foundry testing, not a replacement for it.

**Structure**
- **`test/` mirrors `src/` 1:1.** Every library, value type, and contract gets its own `*.t.sol` at the mirrored path (`src/utils/Oracle.sol` -> `test/utils/Oracle.t.sol`). Do not dump unrelated units into one mega-test.
- Because Foundry cannot call `internal` library functions directly, give each internal library a thin wrapper contract (in `test/utils/`) that exposes its functions, and exercise the wrapper. The same wrapper is what you feed to fuzzers.

**Naming**
- `test_<function>_<condition>` for units (`test_deposit_revertsIfPaused`), `test_fuzz_<function>_<condition>` for fuzz, `test_<function>_gas` for a function whose sole job is to run the happy path once and record a gas snapshot. Keep names descriptive enough to read the suite as a spec.

**Shared harness**
- Provide a single `test/utils/Deployers.sol` (or similar) inherited by most tests, exposing canonical constants and params plus a **ladder of setup functions** you pick a rung from: `deployFreshCore()` -> `deployCoreAndPeriphery()` -> `deployMintAndApprove()` -> `deployEverythingWithLiquidity()`. A test should reach a working system in one call.

**Real actor / router harnesses**
- Test the real callback and settlement paths, not a mocked shortcut. Deploy actual caller/router contracts that implement the real callbacks (`unlockCallback`, receiver hooks) and drive approvals, transfers, and settlement through them - `vm.prank` alone does not exercise approval + callback + caller-identity logic.
- **One adversarial mock per trust boundary.** For every external-call boundary, commit a mock that abuses it: a reentrant caller, a callback that reverts, a fee-on-transfer / rebasing token, a hook/subscriber that returns wrong data. If a boundary can misbehave, there is a mock that makes it.

**Three complementary test layers**
1. **Boundary vectors + revert-shape tests.** Hand-write the edge cases (0, 1, MAX, first/last actor, empty/full state) and, for invalid inputs, fuzz the whole parameter struct while asserting the **exact** custom error per invalid region, then assert the success branch (this needs `allow_internal_expect_revert = true`, section 10). Tests may call other tests as setup - they compose.
2. **Domain-aware bounded fuzz builders.** Turn unbounded fuzz inputs into *valid protocol states* with a reusable builder library (e.g. `test/utils/Fuzzers.sol`) that `bound`s ticks/amounts/prices into the legal range and rounds to protocol granularity. **Bound, do not `vm.assume`** - assumptions throw away runs; bounds keep them. Reserve `vm.assume` for genuinely degenerate cases.
3. **Differential oracle.** Where the protocol has an off-chain reference for its math (whitepaper model, Python sim, TS SDK quoter), cross-check the on-chain result against it over FFI and assert agreement within a stated tolerance. This is the layer that catches fixed-point / rounding drift between the contract and the model that priced it. (`ffi = true` is already set in section 10.)

**Determinism**
- Fuzzing uses a **fixed seed** (section 10): `FOUNDRY_FUZZ_SEED` in `.env` plus a matching `seed` in the fuzz profile. Local and gate runs are reproducible by default; those profiles vary the run *count*, never the seed. The scheduled `nightly` profile is the one exception: it draws a new seed each run and logs it, so a failure reproduces from the logged seed.
- A fork-backed invariant suite pins one `targetSender`. Foundry's default draws a fresh random sender per call, and on a fork each new sender is an uncached archive read, enough to draw rate limits. Handlers never read `msg.sender`; an actor a handler needs is chosen from a fuzzed seed instead.
- A test opens a fork by its `foundry.toml` name (`vm.createSelectFork("base", ...)`, `"base_sepolia"`), never by URL: the retry settings that ride out a rate-limited node apply only to a name.

---

### 14. Architecture mechanics (apply where the design calls for it)

> Structural patterns, not style; each is optional and scoped. The core's own architecture is defined by the tech spec - the bullets below are when to reach for each pattern in a new contract.

- **Thin external orchestrator + domain libraries.** Keep the deployable contract as a thin policy/lifecycle layer (access control, ordering, invariant checks, external calls) and push math and accounting into focused, independently testable libraries. The orchestrator stays readable and lifecycle policy stays visible; the hard logic gets unit- and fuzz-tested in isolation.
- **External storage reads over getter sprawl (`Extsload` / `Exttload`).** When a contract is near the size limit or exposes lots of state, expose raw slot reads (`extsload(bytes32 slot)` / `extsload(bytes32 startSlot, uint256 n)`, plus `exttload` for transient storage) and reconstruct structs in a lens/periphery library instead of writing dozens of view getters. Trades ABI ergonomics for bytecode headroom; document the storage layout callers must assume.
- **Quote / simulation via revert.** For read-only quoting that must never commit state, simulate the operation and return the answer *as a revert* carrying a **distinct** error (`error QuoteResult(uint256 amount);`). The caller catches it, checks the selector to separate "here is your quote" from "the simulation genuinely failed", and decodes the payload. Nothing can be accidentally committed, and a real failure is never mistaken for a quote. Pair with the interface warning from section 5 that the quote is not a settlement price.
- **Assembly custom-error throwing on hot paths (optional).** Errors are still declared centrally in `Errors.sol` (section 2). On a *proven-hot* revert path you may throw the declared error via an assembly helper (`Selector.revertWith(arg)`, storing selector + args in scratch space) instead of `require`/`revert`, to save ~40-90 gas. This is an opt-in optimization for hot paths only; the default everywhere else stays `require(cond, Errors.X())` (section 6). If you make an external call that can bubble a revert, consider ERC-7751-style rewrapping so the failure names which target and selector failed.

---

### 15. Quick self-check before committing

- [ ] Mutable storage uses camelCase without a mandatory prefix; `i_` / `ALL_CAPS` naming is correct for immutables and constants.
- [ ] New custom errors added to `Errors.sol` as `Scope__Name`, not inline require strings.
- [ ] Shared structs/enums in `DataTypes.sol`; local scratch structs suffixed `Locals`/`Context`/etc.
- [ ] New contract's state declared in its own `<Contract>Storage.sol` base and inherited, append-only; the constructor lives there if it assigns an immutable.
- [ ] Each new section wrapped in the 3-line cosmic banner; new deployable contract has a figlet banner.
- [ ] NatSpec on the interface (not the impl), tags `@notice` -> `@dev` -> `@param` -> `@return`, none of `@author`/`@title`/`@custom:`; the impl carries `@inheritdoc` for interface members and a terse `///` note otherwise, never a restatement of the interface block; risky functions state units, sign convention, manipulation surface, and unsafe-to-trust returns.
- [ ] Dependencies limited to OZ + the v4 stack (no direct Solmate/Solady, no new math lib); contracts immutable/constructor-configured unless deployed behind a proxy.
- [ ] State-changing functions follow FRE-PI ordering; `nonReentrant` on core entrypoints.
- [ ] Members ordered by protocol lifecycle (external state-changing in lifecycle order; internal helpers, then view getters, last); plain `for` loops, no manual `unchecked { ++i }`.
- [ ] New public constants / enum values / action codes deprecated by annotation, never deleted (no silent ordinal shifts).
- [ ] New library/type/contract has a mirrored `*.t.sol`; edge cases + bounded fuzz added, and an adversarial mock exists for any new external-call boundary.
- [ ] Hot paths and each deployable have `snapshotGasLastCall` / `snapshotValue` snapshots committed; bytecode under 24 KB; `src/` passes the 95% coverage gate, with no branch reached by fabricating an impossible state.
- [ ] First-party file pins `0.8.30`; SPDX MIT line 1; named imports with absolute remapped paths; `forge fmt` run.
- [ ] New addresses read from TOML config, not env vars; env only for RPC/secrets/mode.
- [ ] New deploy op has a `<verb>-<subject>` Makefile target (chain via `CHAIN_ID=`) with a `-simulate` twin, guards its free inputs with `require`s, and commits its `broadcast/` artifact; a governed call is written as a Safe batch, not broadcast.
- [ ] Intentional slither disables carry a `, reason` comment.

---

## Issues

> How work gets ticketed. The issue body is the contract for a change; the PR that closes it links back with `Resolves #<n>`.

- **Creating issues** - use the `create-issue` skill (`/create-issue`; agents load `.claude/skills/create-issue/SKILL.md`) whenever filing a GitHub issue. It defines the required body: exactly four sections, in order - **Motivation** (the issue's place in the larger scope of the protocol), **Tasks** (the definition of done, as checkboxes), **Out of scope** (the boundary of what this issue should attempt, and where each excluded item lives instead), **Testing methodology** (the test-suite additions this type of change requires, or an explicit one-line "no additional automated testing needed" justification). Bodies stay minimal and ground themselves in live backlinks to the upstream tech-spec and core-maths documents (URL scheme in the skill) rather than restating them.
- **Issue titles** - same Conventional Commit grammar and allowed types/scopes as commit messages and PR titles (see **Commits & pull requests** below).

## Commits & pull requests

> How changes land. Commit messages are gated locally by pre-commit; pull requests follow the same grammar, so the change *type* lives in metadata rather than in a description checkbox.

- **Commit messages** - Conventional Commits, enforced by the `commit-msg` hook (`.pre-commit-config.yaml`, wired by `make install`). That file is the source of truth for the allowed **types** (the conventional defaults: `feat`, `fix`, `build`, `chore`, `ci`, `docs`, `perf`, `refactor`, `revert`, `style`, `test`) and the allowed **scopes** (`core`, `vfe`, `vpamm`, `ssamm`, `guarantor`, `vault`, `oracle`, `ayc`, `governance`). Scope is optional; when present it MUST be one of those. Breaking changes take a `!` before the colon (`feat(vfe)!: ...`) or a `BREAKING CHANGE:` footer.
- **Creating pull requests** - use the `create-pr` skill (`/create-pr`; agents load `.claude/skills/create-pr/SKILL.md`) whenever opening a pull request. It defines the title grammar (a valid Conventional Commit, same allowed types/scopes as commits, one primary type per PR), how to fill `.github/pull_request_template.md` (**Motivation**, **Changes**, **Invariants / protocol maths**, **Audit readiness**, **Tests**), and the rule that code and its canonical docs never drift - a formula or invariant that changes gets its doc updated in the same PR. The title is checked on every PR by CI (`.github/workflows/checks.yml`), which runs the same tool against it that the `commit-msg` hook runs against commit messages.

## Audit readiness

> `AUDIT_READINESS.md` is the entry document for auditors. The PRs that change what it says keep it current, the same rule as code and canon docs.

- **Update it in the same PR.** A PR that changes a claim in it updates that claim: the scope (section 5), a role, door or delay (section 6), a protocol risk or rwaFiat rule (section 7), a known caveat (section 8), how an invariant is enforced (section 9), an external dependency (section 10) or an open item (section 15). A PR that closes a section 15 item removes its row.
- **Measurements are a snapshot.** nSLOC, test counts, coverage, bytecode size and tool results describe the commit pinned in the Status line. They are re-measured when the commit is re-pinned, not in every PR.
- **Every code review checks it.** Before approving, the reviewer reads the diff against sections 5 to 10 and 15, and either confirms the doc still holds or asks for the update. A new caveat found in review is filed as an issue or added to section 8.
- **Status changes only by PR.** The Status line says ready only in a PR that re-pins the commit, re-measures sections 3, 4 and 12, and closes every High item in section 15.

## Remediating audit findings

> The bar for a fix PR that answers an audit or review report. A fix without proof is not closed.

- **One outcome per finding.** Each finding is either fixed, or accepted with the loss bounded. A bounded acceptance states the bound and has a fuzz test that checks the bound.
- **One regression test per finding.** The test fails on the old code and passes on the fix. The remediation report links each finding to its test.
- **Commit a remediation report.** The report lists every finding, its outcome, the fix commit and the test. Keep it in the repo, not only in the PR text.
- **Close the remediation report when the auditor's review ends.** It records what the auditor reviewed. A later change to a finding (a new fix, a reversed ruling, a renamed test, tests added to a bounded acceptance) goes into a separate log in `audit/` (for Cyfrin, `audit/POST_CYFRIN_CHANGES.md`), in the same PR as the change. The report is corrected only where it misstates what the auditor reviewed.
- **Stress the boundary that the finding touched.** For a token boundary, run an adversarial token matrix: fee on transfer (recipient tax and sender surcharge), blacklist and rebase. For a loop or queue, add a stress case at the stated maximum size (for example 100 items) and record its gas.
- **Add stateful invariant campaigns** for each property that a finding broke. A campaign must finish with 0 reverts in its handlers.
- **Redo the gas benchmarks.** Re-run the snapshots after the fixes and commit the new values.
- **Keep the PR reviewable.** Use small commits, one per finding or per test group. Tests may be most of the diff, but `src/` changes stay minimal.

---

## CI

> Heavy gates run on AWS CodeBuild (protocol#5 decision); minor scripts - not tests, not builds - run as GitHub Actions workflows, with Actions billing supported for them. CodeBuild gates are webhook-driven projects reading buildspecs from this repo; commit statuses post through the CodeConnections GitHub app, so no tokens are involved.

- `protocol-pr-gate` (`buildspecs/pr.yml`) - every PR: pinned Foundry, `forge build --sizes`, `forge fmt --check`, the event-surface, error-surface, inline-comment and storage-layout checks, and `pr`-profile tests with `FORGE_SNAPSHOT_CHECK`.
- `protocol-merge-gate` (`buildspecs/merge.yml`) - push to `main`: the same build, format, event-surface, error-surface, inline-comment and storage-layout checks, plus the `ci` fuzz/invariant profile, sized to finish inside the 60-minute timeout.
- `protocol-nightly-fuzz` (`buildspecs/nightly.yml`) - nightly on `main`, from an EventBridge Scheduler schedule that starts a batch build: the deep `nightly` profile on a fresh seed. It skips when `main` has not moved since the last green nightly, and a red night re-runs the next night on a new seed. It gates nothing, so a failure is reported by notification, not by blocking a merge.
- **The PR, merge and nightly gates run as batch builds of three shards** on BUILD_GENERAL1_LARGE, set by the `batch:` block in each buildspec. Compiled as one `via_ir` solc job, the whole suite needs more memory than LARGE's 15.7 GB, and XLARGE would bill 4.5 times as much for a compile that runs on one core. `tooling/ci/shard_tests.py` deals every `*.t.sol` file into exactly one shard, and each shard runs `forge test --match-path` over its slice, which compiles only those files and what they import (10.4 to 12.0 GB peak per shard on 30 December 2026 at `039e36d3`, up from about 7 GB on 4 December in protocol#425; the highest is 81% of a LARGE container's memory, so add a shard to each buildspec's `batch:` block before a peak reaches the limit). The PR and merge gates report one aggregated status per batch, so a commit is never green on one shard alone. Each snapshot file belongs to one test contract, so each shard checks the snapshots its own tests write. A nightly shard skips when that same shard was green on the current `main`.
- **Whether a gate starts a batch is set in AWS, and `tooling/ci/codebuild_gates.py` checks it.** A webhook or schedule that starts a plain build ignores the `batch:` block and runs the whole suite as one shard on the project's default compute type. `python3 tooling/ci/codebuild_gates.py check` exits 1 unless each of the three gates has a batch configuration (one LARGE build per shard in its buildspec, one aggregated status), is started as a batch (the webhook's build type for the PR and merge gates; the schedule's `startBuildBatch` target for the nightly, whose role needs `codebuild:StartBuildBatch`) and defaults to BUILD_GENERAL1_LARGE. `apply` prints and runs the AWS CLI commands that close each difference (`--dry-run` prints only, `--gate pr` limits it to one gate). Run `check` after any change to a gate's project, webhook or schedule, and after a change to the number of shards in a buildspec.
- `protocol-coverage` (`buildspecs/coverage.yml`) - every PR: `forge coverage` with a hard 95% line floor over `src/` (`test/`, `script/` and `src/mocks/` filtered out, the same files as `make coverage`).
- The three CodeBuild projects run on `aws/codebuild/standard:7.0` (Ubuntu 22.04). Foundry's `anvil` needs glibc 2.35, and `foundryup` fails the install when `anvil -V` cannot run, so the image must ship glibc 2.35 or newer; Amazon Linux 2023 ships 2.34. The image is set on each project in AWS, not in this repo.
- Each project caches to S3 (`vifi-codebuild-cache-<account>-eu-west-1/<project>`): the toolchain, the fork RPC cache and forge's compile cache, per the `cache:` block in each buildspec. Persisted fuzz and invariant failures are never cached, so a run stays reproducible from the seed alone.
- A PR build first stops its own project's older in-progress builds of the same PR (`tooling/ci/stop_superseded_builds.sh`), so only the latest push spends minutes. In a batch, shard 0 stops the older batches instead, never a sibling shard. The `codebuild-protocol-ci` role holds `codebuild:ListBuildsForProject`, `BatchGetBuilds`, `StopBuild`, `ListBuildBatchesForProject`, `BatchGetBuildBatches` and `StopBuildBatch` on the projects for it. Merge-gate runs are never stopped.
- The `/aws/codebuild/protocol-*` log groups keep 30 days. Older failures are diagnosed by re-running the build, not from the log.
- `checks` (`.github/workflows/checks.yml`) - every PR: the conventional PR-title check, same scopes as the commit-lint hook.
- `certora` (`.github/workflows/certora.yml`) - every PR, and every push to `main`, that touches `src/` or `certora/`: the `certora/munged/check_*.py` scripts, which fail when a source with a patched copy has moved. Manual runs (`workflow_dispatch`) submit Certora configurations to Certora's cloud with the `CERTORAKEY` repository secret: a folder or `.conf` under `certora/confs/` (default `certora/confs/oracle/OracleZk`; `certora/confs` is the whole suite, 1128 configurations). Low memory (default on) runs a 32 GB heap and 2 parallel splits. The free cloud tier caps prover minutes per month, so a whole-suite run is a deliberate choice.
- `release-please` (`.github/workflows/release-please.yml`) - push to `main`: opens or updates the release PR, and publishes the release when that PR merges (see **Releases** below).
- Deferred pending GitHub write-back (protocol#5 decision): the coverage PR comment.

---

## Releases

> How a version gets cut. Releases are derived from the commit history, never hand-written: the same Conventional Commit grammar that gates commits and PR titles decides the version bump and the changelog entry.

- **release-please owns versions and the changelog.** Every push to `main` re-computes the pending release. The result is a standing release PR titled `chore: release X.Y.Z` that bumps `.release-please-manifest.json` and `version.txt` and writes the entries into `CHANGELOG.md`. Merging it tags the merge commit `vX.Y.Z` and publishes the GitHub release. The only other tag is a release-candidate tag `vX.Y.Z-rc.N`, cut by hand from a PR branch to rehearse its code on Base Sepolia (see **Deployments**).
- **The changelog is commit-granular.** We merge rather than squash, so each releasable commit on a merged branch becomes its own entry. `feat` (Features), `fix` (Bug Fixes), `perf` (Performance) and `revert` (Reverts) are published; the remaining types are hidden from the changelog but still released against. Breaking changes (`!` or a `BREAKING CHANGE:` footer) always appear.
- **Pre-1.0, a breaking change bumps the minor.** `bump-minor-pre-major` holds the major at 0 while the protocol is unaudited, so `feat(vfe)!:` moves `0.1.0` to `0.2.0`, not `1.0.0`. Removing that setting is the deliberate act of declaring a 1.0 line.
- **Settings live in `release-please-config.json`**, the current version in `.release-please-manifest.json`, mirrored in `version.txt` for readers that want the bare string. Edit the config, never the version files by hand.
- **Deploy only from a release tag.** See **Deployments** below for the rule and the flow.

---

## Deployments

> How an official deployment happens. The tag says what code shipped; the `broadcast/` record says what it produced; the Safes own everything after genesis.

- **Deploy only from a release tag.** release-please tags the merge commit of its release PR on `main` as `vX.Y.Z`; that commit is the only thing an official deployment runs. Never the release-please branch (untagged, and not the shipped code), never an untagged `main` commit, a feature branch or an arbitrary hash. The exceptions are the release-candidate tag and the security fix below.
- **A release-candidate tag rehearses unmerged code on Base Sepolia.** Cut `vX.Y.Z-rc.N` from the PR branch and deploy from that tag, so every deploy still comes from a tag. `X.Y.Z` is the version of the open release PR and `N` counts from 1; push the tag without a GitHub release. Its `broadcast/` record goes on a `deploy/vX.Y.Z-rc.N-84532` branch, which is pushed and kept but never merged: it holds unmerged code, so it must not reach `main`. Never run an rc tag on Base mainnet.
- **Exception:** a security fix for any upgradeable contract may be built from a private commit. Tag and publish it after the upgrade executes.
- **Everything a deploy reads is in the tag.** `config.toml`, `config/*.config.toml`, and any testnet mock addresses they name are committed before the release is cut. A deploy that needs a config edit needs a new release, not an edit on the deploy branch.
- **The record comes after the tag, on a branch cut from it.** `git switch -c deploy/vX.Y.Z-<chainId> vX.Y.Z`, then `git submodule update --init --recursive` and a clean tree; run the deploy (`script/README.md`); commit `broadcast/<Script>.s.sol/<chainId>/run-latest.json` and `deployments/<chainId>.md` as `chore: record vX.Y.Z deployment on <chainId>`; open a PR into `main` and merge it (not squash), so the record's parent is the tag. The record cannot live in the tagged commit itself: the addresses do not exist until the tagged code is deployed. forge writes the commit hash into every `run-latest.json`, which ties the record back to the tag.
- **The record is post-deployment data, and the tag's release notes carry its addresses.** The `broadcast/` record and `deployments/<chainId>.md` that land on `main` through the record PR belong to the tag they name, but they appear in the NEXT release's tree, never in the tag's own. The tag's deployment addresses live in that tag's GitHub release notes, in a `Deployment: <chain> (<chainId>)` section that is edited in place after each deploy step (genesis, the role delays, each currency, the float). The v0.2.1 release is the model. A release-candidate tag has no GitHub release, so its record branch is its only record.
- **Any key deploys; governance is Safes.** Genesis seats the deploy key in every role, wires the protocol once, and sweeps every role to `[governance.<chainId>]` in the same broadcast, after which the deploy key holds nothing. The deploy key cannot be the Curator, Allocator, or Guardian holder. Currency admission is a Curator Safe batch (Safe Transaction Builder JSON written to `output/safe/<chainId>/`), recorded by its Safe and on-chain transaction hashes in `deployments/<chainId>.md`. A delayed Curator schedules and later executes from the same Safe.
- **Use the `deploy-release` skill** (`/deploy-release`; agents load `.claude/skills/deploy-release/SKILL.md`) for the whole flow.

## Resources · Technical Docs · Specs

_Stubs, filled in as the project grows: deployed addresses / dashboards / links (Resources); architecture and mechanism write-ups (Technical Docs); formal invariants and parameter tables (Specs)._
