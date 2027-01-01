## Table of Contents

- [What is formal verification?](#what-is-formal-verification)
- [What is the Certora Prover?](#what-is-the-certora-prover)
- [What inputs is the contract checked against?](#what-inputs-is-the-contract-checked-against)
- [What is the biggest difficulty in formal verification?](#what-is-the-biggest-difficulty-in-formal-verification)
- [How I set up a contract](#how-i-set-up-a-contract)
  - [What one run is](#what-one-run-is)
  - [Two forms of every contract](#two-forms-of-every-contract)
  - [Joint scenes](#joint-scenes)
  - [Harnessing instead of editing the source](#harnessing-instead-of-editing-the-source)
  - [Patched copies](#patched-copies)
  - [Excluding external functions](#excluding-external-functions)
  - [Summarizing external calls in CVL](#summarizing-external-calls-in-cvl)
  - [Modelling the tokens in CVL](#modelling-the-tokens-in-cvl)
  - [Summarizing internal calls in CVL](#summarizing-internal-calls-in-cvl)
  - [Mirroring storage into ghosts](#mirroring-storage-into-ghosts)
  - [The EVM environment](#the-evm-environment)
  - [Pinning one currency](#pinning-one-currency)
  - [Bounding the sets a property speaks of](#bounding-the-sets-a-property-speaks-of)
  - [Bounding every loop](#bounding-every-loop)
  - [Tagging every assumption](#tagging-every-assumption)
- [How I set up a valid state](#how-i-set-up-a-valid-state)
- [Rules and invariants](#rules-and-invariants)
- [Rule categories](#rule-categories)
  - [Valid State](#valid-state)
  - [Variable Transitions](#variable-transitions)
  - [State Transitions](#state-transitions)
  - [High Level](#high-level)
  - [Unit Tests](#unit-tests)
  - [ERC4626](#erc4626)
  - [Reachability](#reachability)
  - [Reverts](#reverts)
  - [Access Control](#access-control)
- [Mutation testing](#mutation-testing)
- [How to run one configuration](#how-to-run-one-configuration)

### What is formal verification?

Start with fuzzing, for comparison. A fuzzer deploys the contracts on a virtual node and calls their external
functions again and again with generated arguments. After each call it looks at what changed in storage and at what
the call returned.

Formal verification (FV) deploys nothing and executes nothing. The prover takes two inputs:

- the compiled bytecode of the contracts under verification
- a specification that says what must be true of them

It turns both into one mathematical model and proves that the specification holds for that bytecode. Where it does
not hold, the prover returns a counterexample: the inputs and the path that break it.

The specification is written in CVL, the Certora Verification Language, as rules and invariants. A rule checks what
calls do. An invariant is a claim about storage that must hold in every state.
[Rules and invariants](#rules-and-invariants) shows both.

### What is the Certora Prover?

The Certora Prover has four parts.

- `certora-cli`, a Python application. It compiles the contracts and sends them, with the specification, either to
  Certora's servers or to a prover installed locally.
- The prover itself, an [open-source application](https://github.com/Certora/CertoraProver) with pluggable SMT
  solvers. It turns the bytecode and the specification into a mathematical model and searches it for violations.
- The servers. The SMT solvers need a lot of CPU and memory.
- The report. On Certora's servers every run gets a web report, with the execution trace behind each violation.

The open-source prover alone is enough to check a result. The verification's own page,
[`certora/VIFI-FV.md`](../certora/VIFI-FV.md), names the prover version it used. This document calls that page the
index.

### What inputs is the contract checked against?

Start with what an isolated contract can receive as input at all.

- the EVM environment: block data, transaction data and the message (`msg.sender`, `msg.value`, `block.number`,
  `block.timestamp` and the rest)
- the storage the contract starts from
- what its calls to other contracts return
- the arguments of its external functions

The prover checks each of them over its full range at once: a `uint256` argument stands for every value from `0` to
`max_uint256`.

Like a fuzzer, the prover works through the contract's external functions. The difference lies before each call. The
prover havocs every input above, which reads as filling it with all possible values at once.

### What is the biggest difficulty in formal verification?

Working over every possible input at once is the prover's strength. It is also the source of the biggest difficulty:
**false positive** violations. A rule comes back violated, and not because of a bug. The prover walked a path the
contract never reaches in real operation, and reported what it found there.

The answer is to narrow the inputs with `require`, which tells the prover exactly which values to consider. There are
two ways to go about it.

The first is to narrow head-on. Run the rule, see why it broke, add a constraint and run it again, until it stops
breaking. The constraints pile up at the top of the rule. By the time the call happens, a reader can no longer tell
what is still being checked.

The second is the way I work by default. Before writing any rule, I state how the storage should behave and prove each
statement as an invariant. The proved invariants then set up the **valid state** that later rules start from.
What is left inside a rule is the rule's own logic. The pile of requires becomes one call, here
`setupOracleGateFixedValidState(e)`. What those lines would have assumed lives in invariants that were proved once and are
shared by every rule built on them
([`OracleGate_properties_fixed_activation.spec`](../certora/specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L79-L96)).

```solidity
// OG-ST-03a: a new live print's clock starts at the current block or at its matured deadline.
rule stOgALivePrintIsStampedWithTheBlockTimeOrItsDeadline(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint deadlineBefore = ghostOgPendingDeadline64;
    bool maturedBefore = ogMaturedCVL(e);

    f(e, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint acceptedAtAfter = ghostOgAcceptedAt64;

    assert(publishedAfter != publishedBefore
        => acceptedAtAfter == to_mathint(e.block.timestamp) || (maturedBefore && acceptedAtAfter == deadlineBefore),
        "a new live print is stamped with the block time, or with its deadline when it activates");
}
```

How to read it. `OG-ST-03a` is the rule's id on the index. `method f` with `calldataarg args` stands for any external
function called with any arguments, and `filtered` leaves out the functions the setup excludes. A `mathint` is an
integer that cannot overflow. A `ghost...` variable is a CVL copy of a storage field, as
[Mirroring storage into ghosts](#mirroring-storage-into-ghosts) shows. A print is a signed price update. `ogMaturedCVL`
says whether a waiting print's delay has passed.

Names follow one scheme. Each scene has a two-letter code, for example OG for OracleGate, MV for MetaVifi, VU for
VifiUSDC and SS for ssAMMHook. A rule's id is the code, the category and a number. Its name starts
with the category and the code (`stOg...`). A ghost that mirrors a number ends in the field's width in bits
(`ghostOgAcceptedAt64`). A definition often carries the code, at its end (`EXCLUDED_FUNCTION_OG`) or its start
(`MV_HELD_ONLY_BY`). A CVL function that answers a call ends in `CVL`.

### How I set up a contract

To cut down the false positives that have nothing to do with the logic under check, I build a **setup** for each
contract. A setup is a set of assumptions and trade-offs, packed behind one setup function. A **scene** is the set of
contracts the prover compiles for one run, with the setup that narrows them. The index explains scenes under
[Setup Scenes](../certora/VIFI-FV.md#setup-scenes). Under Properties, each scene's section on the index carries a short
card that sums up its setup, under labels such as Scope, Models, Premises and Bounds.

#### What one run is

A run is a conf file. It says which contracts compile and which spec is checked against which of them. It also says
how a neighbour, a compiled contract that the verified one calls, is wired into an address field, and which rules run.
A parametric rule is checked against each function it walks, one at a time. It walks the external functions of the
contracts the conf names under `parametric_contracts`, except those its conf or its filter leaves out. The flags every
run shares sit in one base conf that the others
override ([`_base.conf`](../certora/confs/_base.conf)), and `prover_args` and `max_concurrent_rules` tune the solver
for one run. This run checks the core, MetaVifi, and its StableSwap hook, ssAMMHook, together
([`valid_state.conf`](../certora/confs/MetaVifi_LinkedssAMMHook/valid_state.conf)).

```json
{
    "override_base_config": "certora/confs/_base.conf",
    "loop_iter": "4",
    "files": [
        "certora/harnesses/MetaVifiHarness.sol",
        "certora/harnesses/ssAMMHookHarness.sol",
        "certora/harnesses/HelperCVL.sol",
        "certora/harnesses/AycVenueStandIn.sol",
        "certora/harnesses/AycVenueStandIn.sol:AycVenueStandInB"
    ],
    "link": [
        "ssAMMHookHarness:i_core=MetaVifiHarness"
    ],
    "verify": "MetaVifiHarness:certora/specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec",
    "rule": [
        "rentDebtWithinEarnedAtTheCoreIndex",
        "thetaClockReadsTheLiveTheta",
        "coreLeavesTheHookNoFtAllowance",
        "coreLeavesTheHookNoFiatAllowance",
        "activeSharesSumToTheTotalWithTheRealCore",
        "lockedRowHeldExactlyWhileThePoolHasSharesWithTheRealCore",
        "belowFloorImpliesOpenBreachWithTheRealHook"
    ],
    "exclude_method": [
        "expansion(bytes32,int256,address,bytes)",
        "contraction(bytes32,int256,address,bytes)"
    ],
    "msg": "MetaVifi_LinkedssAMMHook valid state, every external function of the scene but the two swaps",
    "max_concurrent_rules": 1,
    "prover_args": [
        "-depth 20 -splitParallel true -dontStopAtFirstSplitTimeout true"
    ],
    "parametric_contracts": [
        "MetaVifiHarness",
        "ssAMMHookHarness"
    ]
}
```

#### Two forms of every contract

A contract appears in a run in one of two forms: the real compiled bytecode, or a lighter model standing in for it.
The contract being verified is always real. A neighbour is written once as a model and reused by every run that calls
it. The core, MetaVifi, is real in its own runs
([`valid_state_ledger.conf`](../certora/confs/MetaVifi/MetaVifi_state_ledger/valid_state_ledger.conf)). It is a CVL model in the vault's
solo run, the scene that compiles the vault alone
([`VifiUSDC_solo.spec`](../certora/specs/vault/VifiUSDC/setup/core/VifiUSDC_solo.spec#L1-L6)). The model answers in CVL
the core's functions its callers reach
([`MetaVifi_cvl.spec`](../certora/specs/MetaVifi/setup/core/MetaVifi_cvl.spec#L4-L21)).

Each entry reads like this. A call to the function on any contract (`_.`) is answered by the CVL function after `=>`,
which returns the type after `expect`. `UNRESOLVED` keeps the entry to calls whose receiver the run does not compile.
Where an entry has `with (env e)`, the answer gets the call's environment, and `calledContract` is the address called.
The first word of each entry's comment is a tag; [Tagging every assumption](#tagging-every-assumption) says what
each means.
Where the comments below mention a hook, they mean one of
the protocol's Uniswap v4 hooks.

```solidity
// The core as a CVL model: custodian functions run over the float, reservation and fee purse; keeper functions record.
// markYield has no entry: the keeper model answers that selector.
methods {
    // SAFE: a view of the venue's stored parameters; it never reverts (MetaVifi.admissionParams)
    function _.admissionParams(address venue) external
        => mvAdmissionParamsCVL(venue) expect (DataTypes.AdmissionParams) UNRESOLVED;
    // SAFE: a view of the venue's stored maxGainBps; it never reverts (MetaVifi.gainCeilingBps)
    function _.gainCeilingBps(address venue) external
        => require_uint256(ghostMvCvlMaxGainBps256[venue]) expect uint256 UNRESOLVED;

    // SAFE: a getter of the factory governance binds once (MetaVifi.factory, MetaVifi.setFactory)
    function _.factory() external => ghostMvCvlFactory expect address UNRESOLVED;

    // SAFE: a getter of the rent accumulator; it never reverts (MetaVifi.rentIndex)
    function _.rentIndex(bytes32 id) external => mvRentIndexCVL(id) expect uint256 UNRESOLVED;

    // UNSAFE: drops CurrencyTerminated, and UnknownCurrency, never met on the id the hook is bound to
    function _.syncTheta(bytes32 id) external => mvSyncThetaCVL(id) expect void UNRESOLVED;
```

A model can also be a small Solidity contract. A revert raised inside a CVL summary is never seen by a caller's `try`
and `catch`. So where the core catches a yield venue's refusal, the venue is a compiled stand-in whose refusals the
core's catch branches do see ([`AycVenueStandIn.sol`](../certora/harnesses/AycVenueStandIn.sol#L6-L12)).

#### Joint scenes

A property that has to see both sides of a call gets a run where the neighbour is real too. Such a joint scene is
named `A_LinkedB`. Its conf compiles both contracts and links the address field one of them calls through. In the conf
above, the hook's `metaVifi` field points at the compiled core, so the hook's calls into the core run the core's
own code. The index lists the joint scenes under
[Verification Scope](../certora/VIFI-FV.md#verification-scope), and its
[Setup Scenes](../certora/VIFI-FV.md#setup-scenes) names the core's library functions that stay models even there.

#### Harnessing instead of editing the source

No verification run edits a file under `src/`. A thin contract inherits from the audited one and exposes what a rule
has to read: internal state with no getter, or an internal derivation. Each harness function forwards to the real
internal code over real storage, so the harness adds no arithmetic and no storage of its own
([`MetaVifiHarness.sol`](../certora/harnesses/MetaVifiHarness.sol#L39-L45)).

```solidity
    // The vpAMM position's fiat leg at the live price, as CoreLib.reserves reads it; zero for an unregistered id,
    // so an invariant can read it in every state.
    function poolFiatOf(bytes32 id) external view returns (uint256 yF) {
        DataTypes.Currency storage c = currencies[id];
        if (address(c.ft) == address(0)) return 0;
        (, yF) = CoreLib.reserves(poolManager, c);
    }
```

#### Patched copies

Where the prover cannot read a source file as written, the scene compiles a patched copy of it from `certora/munged/`.
Two files are patched. OracleZk's `publishRate` accepts a proof only from the `http` provider, and the source checks that by comparing
keccak256 hashes. The prover's hash of the provider's bytes never equals the constant the compiler folds for
`keccak256("http")`. So the OracleZk scenes compile a copy that compares the bytes instead
([`OracleZk.sol`](../certora/munged/oracle/OracleZk.sol#L199-L203)). Every changed or added line is marked `// FV:`.
A script in that folder rebuilds the copy from the source and checks that nothing else differs
([`check_oracle_zk.py`](../certora/munged/check_oracle_zk.py)).

```solidity
    // FV: helper added for the specification; it accepts exactly the providers the hash compare of publishRate does
    function _isHttp(string memory p) internal pure returns (bool) { // FV: the provider is "http"
        bytes memory b = bytes(p); // FV: the provider's bytes
        return b.length == 4 && b[0] == "h" && b[1] == "t" && b[2] == "t" && b[3] == "p"; // FV: byte compare
    } // FV: end of the helper
```

OtcLib is patched too, and every scene that builds OtcLib compiles its copy. The desk keeps its per-currency totals in a struct at a storage slot the client's code computes at run time,
`keccak256(abi.encode(uint256(keccak256("vifi.storage.OtcLib")) - 1)) & ~bytes32(uint256(0xff))`. The prover's storage analysis cannot place a slot computed that way,
and then refuses every hooked rule that reaches the observer word. The copy writes the slot as its value, in two lines marked `// FV:`
([`OtcLib.sol`](../certora/munged/lib/OtcLib.sol#L96-L97)); `certora/confs/_base.conf` maps `src/lib/OtcLib.sol` to it, so every scene that builds OtcLib reads the copy.
A script in that folder rebuilds the copy from the source and checks that nothing else differs
([`check_otc_lib.py`](../certora/munged/check_otc_lib.py)).

#### Excluding external functions

An external function can be left out of a scene for several reasons.

- It does not change state. Parametric rules and invariants are about how state changes, so read-only functions are
  dropped everywhere
  ([`EXCLUDED_FUNCTION_MV`](../certora/specs/MetaVifi/setup/MetaVifi_base.spec#L26-L28)).

```solidity
definition EXCLUDED_FUNCTION_MV(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;
```

- It runs in another configuration of the scene. The core's valid state is proven on a baseline configuration and on
  a variant. The baseline leaves out the mark, loss and termination functions, and the variant runs them over library
  models, as the index's MetaVifi section says. `NONDET DELETE` takes a function out of the scene, so no parametric
  rule calls it
  ([`MetaVifi_baseline_cuts.spec`](../certora/specs/MetaVifi/setup/core/MetaVifi_baseline_cuts.spec#L3-L11)).

```solidity
// UNSAFE: the baseline's valid-state configurations exclude expansion and contraction; no invariant checked across them
methods {
    // UNSAFE: markYield, writeDown, realizeForLoss and both termination functions leave the baseline scene
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;
}
```

- The prover cannot finish with it. The core's own invariants leave out its two swap functions, expansion and
  contraction: with them in, the prover's check did not finish within its time and memory limits. The core's
  parametric transition rules leave them out as well. The joint scene of the core and the stable-swap hook walks
  expansion for its own invariants, and no shipped rule walks contraction.

- It runs in a sibling conf. The core-and-hook conf above leaves `expansion` and `contraction` out with
  `exclude_method`. A sibling conf checks the same invariants over `expansion` alone
  ([`valid_state_expansion.conf`](../certora/confs/MetaVifi_LinkedssAMMHook/valid_state_expansion.conf)).

Whatever the reason, the trade-off is the same. A parametric rule walks only the functions its conf and its filter
leave in, and it says nothing about the others. The rules of the conf above, for one, never walk `contraction`:
their conf leaves it out
([`valid_state.conf`](../certora/confs/MetaVifi_LinkedssAMMHook/valid_state.conf#L24-L27)). The index names,
for each scene and category, the functions its parametric rules leave out.

#### Summarizing external calls in CVL

Every extra contract compiled into a run makes each rule slower, so a neighbour is answered by a few lines of CVL
instead. No scene compiles the Uniswap v4 PoolManager: every caller meets it through CVL answers. An answer that drops
something carries a tag saying what it drops, here the PoolManager's refusal of a call made outside an open lock
([`PoolManager_cvl.spec`](../certora/specs/shared/models/PoolManager_cvl.spec#L9-L20)).

```solidity
methods {
    // UNSAFE: drops ManagerLocked, so a sync outside an open lock is answered as inside one
    function _.sync(CurrencyLibrary.Currency currency) external
        => syncPoolManagerCVL(calledContract, currency) expect void UNRESOLVED;

    // UNSAFE: drops ManagerLocked and NonzeroNativeValue
    function _.settle() external with (env e)
        => settlePoolManagerCVL(calledContract, e.msg.sender, e.msg.value) expect uint256 UNRESOLVED;

    // UNSAFE: drops ManagerLocked
    function _.take(CurrencyLibrary.Currency currency, address to, uint256 amount) external with (env e)
        => takePoolManagerCVL(calledContract, e.msg.sender, currency, to, amount) expect void UNRESOLVED;
```

#### Modelling the tokens in CVL

The protocol moves USDC, the rwaFiat tokens, sUSDS and each currency's FT and RT. Compiling a real ERC20 into every
run costs more than it is worth, so balances, allowances and supply live in CVL
([`erc20.spec`](../certora/specs/shared/tokens/erc20.spec#L1-L7)). The price is an assumption: a token that charges a
fee or rebases is out of scene.

```solidity
// UNSAFE: a fee-charging or rebasing token is out of scene

// Every external entry below is UNRESOLVED, so it answers only a call whose receiver no conf compiles (USDC, rwaFiat,
// sUSDS, FT, RT). A compiled contract with the same selectors, the vault share above all, runs its own code.
methods {
    function _.balanceOf(address account) external
        => balanceOfERC20CVL(calledContract, account) expect uint256 UNRESOLVED;
```

FT and RT are ERC20s with one difference: only their own core may mint and burn them. Their model keeps that refusal
([`SplitLeg_cvl.spec`](../certora/specs/shared/tokens/SplitLeg_cvl.spec#L18-L26)).

```solidity
function mintSplitLegCVL(address leg, address caller, address to, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core mints");
    require(mintERC20CVL(leg, to, amount), "ASSERT: the leg's mint succeeds");
}

function burnSplitLegCVL(address leg, address caller, address from, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core burns");
    require(burnERC20CVL(leg, from, amount), "ASSERT: the leg's burn succeeds");
}
```

In a model, a `require` stands where the real code would revert: the path ends there, as the transaction would. The
ASSERT tag marks such a line. It assumes nothing that the modelled code does not enforce itself.

#### Summarizing internal calls in CVL

Internal calls are summarized too, where the prover cannot get through the real code. OpenZeppelin's `Math.mulDiv`
works on a 512-bit product. Its summary returns the exact floor of the full product and keeps every refusal of the
library ([`math.spec`](../certora/specs/shared/math.spec#L1-L10)). The reentrancy guard's transient storage is a ghost
row per contract
([`ReentrancyGuardTransient_cvl.spec`](../certora/specs/shared/models/ReentrancyGuardTransient_cvl.spec#L1-L13)). In
the core's scenes several library functions are models as well; each scene's card on the index names them under
Models.

```solidity
// OpenZeppelin Math answered by the exact integer each function returns; every library refusal stays.
methods {
    // SAFE: the floor of x times y over the denominator, over the full product; it reverts as the library panics
    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator) internal returns (uint256)
        => mulDivDownCVL(x, y, denominator);

    // SAFE: the same floor, one up on Ceil or Expand with a remainder; it reverts as the library and its checked add do
    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator, Math.Rounding rounding) internal returns (uint256)
        => mulDivOzRoundingCVL(x, y, denominator, rounding);
```

#### Mirroring storage into ghosts

Storage a rule reads is mirrored into a CVL ghost through storage hooks
([`VifiUSDC_storage.spec`](../certora/specs/vault/VifiUSDC/setup/core/VifiUSDC_storage.spec#L61-L73)).

- reading a storage variable becomes a much shorter expression
- a contract call cannot sit inside a quantifier (`forall`), and a ghost can
- a hook is the place to narrow the range a variable may take

These storage hooks are CVL's own, not the protocol's Uniswap v4 hooks. A load hook (`Sload`) ties every read of the
field to the ghost, and a store hook (`Sstore`) copies every write into it. `init_state axiom` gives the ghost its
value right after the constructor, and an `axiom` holds in every state. `persistent` keeps the ghost's value when a
call reverts or when the prover havocs storage at an unknown call.

```solidity
// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostVuEpochIndex64 {
    init_state axiom ghostVuEpochIndex64 == 0;
    axiom ghostVuEpochIndex64 >= 0 && ghostVuEpochIndex64 <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.epochIndex {
    require(require_uint64(ghostVuEpochIndex64) == val, "SAFE: binds the read to the open epoch");
}

hook Sstore _VifiUSDC.epochIndex uint64 val {
    ghostVuEpochIndex64 = val;
}
```

#### The EVM environment

- the contract is never its own caller, and the sender is never the zero address
- block times are under 2^32, narrower than stored times (an `UNSAFE` premise), and the block is past genesis
  ([`setupEnv`](../certora/specs/shared/env.spec#L4-L9))
- where a rule uses two environments, they share the block, the time, the sender and the value
  ([`requireSameEnv`](../certora/specs/shared/env.spec#L11-L16))

```solidity
function setupEnv(env e) {
    require(e.msg.sender != 0 && e.msg.sender != currentContract, "SAFE: a real sender, never zero or the contract");
    require(e.block.timestamp >= MIN_BLOCK_TIMESTAMP() && e.block.timestamp < MAX_BLOCK_TIMESTAMP(),
        "UNSAFE: block times under 2^32, narrower than stored times");
    require(e.block.number != 0, "SAFE: a block past genesis");
}
```

#### Pinning one currency

In the core, a currency is a row keyed by its id. Almost no property reasons about two currencies at once, yet every
extra key costs the prover a great deal of work. So the setup pins two unknown but fixed ids
([`MetaVifi_base.spec`](../certora/specs/MetaVifi/setup/MetaVifi_base.spec#L43-L54)), and two yield venues the same
way ([`MetaVifi_base.spec`](../certora/specs/MetaVifi/setup/MetaVifi_base.spec#L56-L68)). Neither id is zero: an id
is the hash of a currency name, and id zero holds the global pause. By default the two ids are required to be equal,
so the core holds one currency
([`setupMetaVifiCurrencyIdFold`](../certora/specs/MetaVifi/setup/currency/MetaVifi_currency_single.spec#L923-L932)). The
second id is used only by the properties about two currencies, which run on configurations of their own.

```solidity
// SCOPE: two pinned symbolic currency ids stand for any
persistent ghost bytes32 ghostMvCurrencyIdOne {
    // TRUSTED: an id is the hash of a currency name (ViFiFactory.createCurrency); the global pause copy sits at zero
    axiom ghostMvCurrencyIdOne != to_bytes32(0);
}
persistent ghost bytes32 ghostMvCurrencyIdTwo {
    // TRUSTED: an id is the hash of a currency name (ViFiFactory.createCurrency); the global pause copy sits at zero
    axiom ghostMvCurrencyIdTwo != to_bytes32(0);
}

definition VALID_CURRENCY(bytes32 id) returns bool =
    id == ghostMvCurrencyIdOne || id == ghostMvCurrencyIdTwo;
```

#### Bounding the sets a property speaks of

Some properties speak of every member of a set: every holder of a token, every registered currency, every listed
venue. Such a property is written out over the members one by one, so each set has a fixed bound. A token's holders
are bounded in the token model ([`MAX_ERC20_USERS`](../certora/specs/shared/tokens/erc20.spec#L32-L42)), and every
write of a vault share balance must name one of them
([`VifiUSDC_storage.spec`](../certora/specs/vault/VifiUSDC/setup/core/VifiUSDC_storage.spec#L21-L26)). The core bounds its
currencies and its venues the same way
([`MAX_CURRENCY_IDS`](../certora/specs/MetaVifi/setup/MetaVifi_base.spec#L32-L38)). A bug that shows only with one
more holder, currency or venue is not caught. Where a scene has bounds, its card on the index lists them.

```solidity
// Maximum number of distinct ERC20 account addresses in the bounded set.
definition MAX_ERC20_USERS() returns mathint = 5;

// Return true when address is an existing ERC20 account
definition ERC20_ACCOUNT_BOUNDS(address token, address account) returns bool =
    ghostErc20AccountsValues[token][0] == account
    || ghostErc20AccountsValues[token][1] == account
    || ghostErc20AccountsValues[token][2] == account
    || ghostErc20AccountsValues[token][3] == account
    || ghostErc20AccountsValues[token][4] == account
    ;
```

#### Bounding every loop

Every loop is unrolled a fixed number of times, and the paths that would need more iterations are assumed away
([`_base.conf`](../certora/confs/_base.conf#L5-L6)). The base conf sets the default, and a conf raises it where its
run needs more. A scene's card on the index gives the bound its runs use. The core's walks over its
currencies and venues end inside the bound: every conf unrolls at least once more than those lists can hold. This is
the plainest gap in the method: what a further iteration would do is never explored.

```json
    "optimistic_loop": true,
    "loop_iter": "3",
```

#### Tagging every assumption

Every `require`, and every summary that narrows, carries a tag saying why the narrowing is allowed. A reader can tell
an assumption that excludes nothing real from one that knowingly drops reachable states. The index defines the tags
under [Types of Assumptions](../certora/VIFI-FV.md#types-of-assumptions). In short:

- **SAFE**: excludes no state the code can reach.
- **SCOPE**: fixes what the scene analyses and loses nothing inside it, such as two pinned ids standing for any two.
- **UNSAFE**: a deliberate cut of paths this scene does not account for, made for tractability, a tool limit, or a
  fact only another scene proves.
- **TRUSTED**: excludes only what a trusted party or contract outside the scene prevents, such as a misconfiguration.
- **ASSERT**: not an assumption but a stand-in for a revert the modelled code performs.

This is the vault's setup ([`setupVifiUSDC`](../certora/specs/vault/VifiUSDC/setup/VifiUSDC_base.spec#L85-L103)).

```solidity
function setupVifiUSDC(env e) {
    setupEnv(e);
    setupBoundariesVifiUSDC();
    setupERC20();
    setupReentrancyGuardTransient(_VifiUSDC);
    require(_VifiUSDC.reentrancyGuardWord() == 0,
        "SCOPE: transient storage is clear at a transaction's start");
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(_VifiUSDC.asset() != _VifiUSDC,
        "TRUSTED: the deployed asset is USDC, a contract other than the vault");
    require(ghostVuEpochIndex64 >= FIRST_EPOCH_VU_CVL() && ghostVuSettlementEpoch64 >= FIRST_EPOCH_VU_CVL(),
        "PROVED: epochIndexAtLeastOne, settlementEpochAtLeastOne");
    require(ghostVuEpochIndexAtStart64 == ghostVuEpochIndex64
        && ghostVuSettlementEpochAtStart64 == ghostVuSettlementEpoch64
        && ghostVuHighWaterMarkAtStart256 == ghostVuHighWaterMark256
        && ghostVuLastFeeAccrualAtStart64 == ghostVuLastFeeAccrual64,
        "SAFE: binds the cursors and marks as the call begins");
    setupVifiUSDCModels();
}
```

Like ASSERT, two more labels are not assumptions. `PROVED:` restates an invariant already proved, in the same scene as above
or on a neighbour's own scene where that neighbour is only a model
([`OracleZk_cvl.spec`](../certora/specs/oracle/OracleZk/setup/OracleZk_cvl.spec#L34-L38)). `PROVER:` marks a line
written for the prover's sake, such as a property spelled out over a bounded set because a contract call cannot sit
inside a `forall` ([`MetaVifi_valid_state.spec`](../certora/specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L81-L83)). The
card under each scene's name on the index sums up its narrowings.

### How I set up a valid state

A storage variable almost always has values it will never hold in real life. The first job is to rule those out, so
the prover does not report a violation from a state the contract can never reach.

The second job is not to go too far. If a narrowing rules out a state the contract can reach, the prover still reports
the rule as proved. It is then proved about a smaller world than the real one, and the result looks exactly like a
real proof.

So instead of assuming, I take one narrow claim about storage and prove it, as an invariant
([`VifiUSDC_valid_state.spec`](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L6-L9)).

```solidity
// VU-VS-02: the vault's escrowed shares cover every share requested into an epoch not yet priced.
invariant escrowCoversEveryUnpricedRequest(env e)
    ghostERC20Balances128[_VifiUSDC][_VifiUSDC] >= ghostVuUnpricedSharesSum
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }
```

Once the claim is proved, any rule can pull it in with `requireInvariant` and tell the prover that storage looks like
that. The difference from a plain `require` is the whole point: this is no longer an assumption, it is a state that
was proved. The vault's list of proved invariants starts like this, and the few plain `require` lines in it carry
their tags
([`requireVifiUSDCInvariants`](../certora/specs/vault/VifiUSDC/setup/VifiUSDC_definitions.spec#L3-L12)).

```solidity
function requireVifiUSDCInvariants(env e) {
    require(ghostERC20TotalSupply256[_VifiUSDC] == ghostVuShareBalanceTotal,
        "TRUSTED: OpenZeppelin ERC20 keeps the share supply equal to the sum of share balances, outside the audit");
    requireInvariant escrowCoversEveryUnpricedRequest(e);
    requireInvariant vaultNamesNoOperator(e);
    requireInvariant vaultGrantsNoShareAllowance(e);
    requireInvariant batchIsTheSumOfRequests(e);
    requireInvariant controllerClaimsAtMostItsRequest(e);
    requireInvariant epochClaimTotalIsTheSumOfClaims(e);
    requireInvariant epochClaimTotalAtMostTheBatch(e);
```

A rule then starts from one call
([`setupVifiUSDCValidState`](../certora/specs/vault/VifiUSDC/setup/VifiUSDC_definitions.spec#L59-L62)).

```solidity
function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
}
```

Most scenes get a valid state the same way. The index lists a scene's invariants first, under its Valid State heading.
Most rules start from that state; a rule that needs less pulls in only what it uses.

### Rules and invariants

A specification has two primitives: a rule and an invariant.

A rule has three blocks: a precondition, a call and an assertion
([`ssAMMHook_variable_transitions.spec`](../certora/specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L58-L69)).

```solidity
// SS-VT-04: an owner's banked rent falls only in a rent settlement.
rule vtSsBankedRentFallsOnlyWhenSettled(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    mathint bankedBefore = ghostSsRentPendingOf256[owner];

    f(e, args);

    assert(ghostSsRentPendingOf256[owner] < bankedBefore => f.selector == sig:settleRent(address).selector,
        "banked rent is only ever paid down, never dropped");
}
```

The call above is `f`, not a named function. That makes the rule parametric, as [What one run is](#what-one-run-is)
defines it. A function added to the contract later is walked without touching the rule, unless the rule's conf or
filter names the functions it walks.

An invariant is the same thing packed tighter. The claim is assumed first, then any external function is called, then
the claim is checked again. The prover also proves it in the state the constructor leaves behind
([`OracleGate_valid_state.spec`](../certora/specs/oracle/OracleGate/OracleGate_valid_state.spec#L13-L16)).

```solidity
// OG-VS-02: a registered currency's band never exceeds the widest band the gate allows.
invariant registeredBandAtMostMaximum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardBandBps64 <= _OracleGate.BAND_BPS_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }
```

Which one to write is one question. If the claim is about a state that must hold at every moment, it is an invariant.
If it is about how something is allowed to change, it is a rule. Either way, every `assert` and every `satisfy`
carries a message in plain words.

### Rule categories

To keep the suite readable, every rule belongs to a category. The index defines them under
[Types of Properties](../certora/VIFI-FV.md#types-of-properties): the categories of the
[official Certora methodology](https://github.com/Certora/Tutorials/blob/master/06.Lesson_ThinkingProperties/Categorizing_Properties.pdf),
with ERC4626, Reachability, Reverts and Access Control added. In a parametric category every rule is parametric, in
the sense of [What one run is](#what-one-run-is). Every rule carries an id in the comment above it: the scene's code,
the category's code and a number. The index lists every rule under its id. A rule's own name starts with the category too (`vt`, `st`, `hl`, `ut`, `rc`, `rv`, `ac`), while an invariant
carries a plain name.

#### Valid State

Parametric: the invariants of the [section above](#how-i-set-up-a-valid-state). This is the one category the others
depend on: a rule pulls in the invariants it needs instead of assuming the same thing again.

#### Variable Transitions

Parametric, and about one variable at a time: what its before and after may be on any call. A time that never moves
back, a total that only grows, a field written once
([`OracleGate_properties.spec`](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L27-L41)).

```solidity
// OG-VT-03: every call leaves a currency's last acceptance time at or after its old value.
rule vtOgAcceptanceTimeNeverDecreases(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);
    requireInvariant acceptanceNotAfterNow(e);

    mathint acceptedAtBefore = ghostOgAcceptedAt64;

    f(eFunc, args);

    mathint acceptedAtAfter = ghostOgAcceptedAt64;

    assert(acceptedAtAfter >= acceptedAtBefore, "the last acceptance time never moves back");
}
```

#### State Transitions

Parametric: the moves between valid states, how a valid state may change and in what order. Here the accepted rate
moves only together with a newly accepted print
([`OracleGate_properties.spec`](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L284-L299)).

```solidity
// OG-ST-06: a registered currency's rate changes only when a new price update is accepted.
rule stOgRateMovesOnlyWithANewPrint(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint rateBefore = ghostOgAcceptedRate128;
    mathint publishedBefore = ghostOgAcceptedPublishedAt64;

    f(e, args);

    mathint rateAfter = ghostOgAcceptedRate128;
    mathint publishedAfter = ghostOgAcceptedPublishedAt64;

    assert(rateAfter != rateBefore => publishedAfter != publishedBefore,
        "the accepted rate moves only with a newly accepted print");
}
```

#### High Level

What a whole call has to leave behind. Here a poke accepts a price update only when it was signed after the last
accepted one
([`OracleGate_properties.spec`](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L353-L364)).

```solidity
// OG-HL-01: the oracle accepts only price updates signed after the last accepted one.
rule hlOgAcceptedPrintIsNewerThanTheLastAccepted(env e) {
    setupOracleGateValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint printPublishedAt = ogPrintPublishedAt();

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(accepted => printPublishedAt > publishedBefore, "poke accepts only a newer print");
}
```

#### Unit Tests

The exact result of one named computation: the storage a setter writes, the value a view or a math library derives,
and the direction it rounds. Here a deposit into a yield venue raises the value of the adapter's shares by at least
its USDC less two raw units; the index lists this rule under High Level
([`ERC4626Adapter_properties_deposit_two_units.spec`](../certora/specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit_two_units.spec#L16-L26)).

```solidity
// EA-HL-15a: a deposit raises the shares' value by at least its USDC less two raw units.
rule hlAyADepositRaisesTheSharesValueByItsUsdcLessTwoUnits(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint grossBefore = grossValueOfTheAdaptersShares();

    _ERC4626Adapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(grossAfter >= grossBefore + usdcIn - 2,
        "the value the deposit buys falls at most two raw units short of its USDC");
}
```

#### ERC4626

The vault share's EIP-4626 conformance, where ViFi follows the standard.

These rules are in work and not yet in this folder.

#### Reachability

The opposite question: not that something never happens, but that it can. `satisfy` asks the prover for one path that
reaches the state, and the rule fails when there is none. This is what catches a setup narrowed so far that the states
the other rules talk about are gone. Here OracleGate can bind a currency's proof request, in the proof store, to a
new verifier
([`OracleZk_properties.spec`](../certora/specs/oracle/OracleZk/OracleZk_properties.spec#L255-L266)).

```solidity
// OZ-RC-01: a currency's proof request can be rebound by OracleGate to another verifier.
rule rcOzTheGateCanRebindTheVerifier(env e, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    address verifierBefore = ghostOzProofRequestVerifier;

    _OracleZk.registerProofRequest(e, ghostOzCurrencyId, request);

    address verifierAfter = ghostOzProofRequestVerifier;

    satisfy(verifierAfter != verifierBefore, "the gate can name a new verifier for a currency");
}
```

#### Reverts

What a call must refuse, and what it must never refuse. `@withrevert` lets the call fail without ending the rule, and
`lastReverted` says whether it did, so the assertion can name the conditions one by one. Here `setBandBps` fails
exactly when the caller is refused, or the band is past the caps or above the move budget
([`OracleGate_properties_fixed_band_check.spec`](../certora/specs/oracle/OracleGate/OracleGate_properties_fixed_band_check.spec#L34-L48)).

```solidity
// OG-RV-11a: a band change fails exactly when unauthorized, out of range or above the budget.
rule rvOgSetBandBpsRevertsIffRefusedOutsideTheCapsOrAboveTheBudget(env e, uint64 value) {
    setupOracleGateFixedValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setBandBps(bytes32, uint64).selector);
    bool withinCaps = ogGuardWithinCaps(value, ghostOgGuardMoveBudgetBps64, ghostOgGuardTauO64, ghostOgGuardTauM64,
        ghostOgGuardTauStale64);
    bool aboveBudget = to_mathint(value) > ghostOgGuardMoveBudgetBps64;

    _OracleGate.setBandBps@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(reverted <=> (!allowed || !withinCaps || aboveBudget),
        "setBandBps fails exactly on a refused caller, a band past the caps or a band above the budget");
}
```

#### Access Control

Parametric: for each piece of state, the callers that may move it. The assertion reads backwards, from the effect to
the authority: the state moved, so the caller was allowed to move it. For the gate the authority is the governance,
which answers for a caller and a function. Here a proof request reaches the gate's OracleZk only through a function the
governance allows the caller
([`OracleGate_properties.spec`](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L1080-L1095)).

```solidity
// OG-AC-01: outside an upgrade, a proof request reaches OracleZk only through a call the governance allows.
rule acOgOnlyTheGovernanceBindsAProofRequest(env e, method f, calldataarg args, bytes32 anyId)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    address zk = _OracleGate.zk();
    bool allowed = ogGovernanceAllows(e.msg.sender, f.selector);
    mathint bindsBefore = ghostOzCvlRegisterCount[zk][anyId];

    f(eFunc, args);

    mathint bindsAfter = ghostOzCvlRegisterCount[zk][anyId];

    assert(bindsAfter != bindsBefore => allowed, "only a caller the governance allows binds a proof request");
}
```

### Mutation testing

A rule can be written so that it never fails and never finds anything. A narrowing that went too far, or a rule that
has gone vacuous, both look the same from the outside: a green line in the report. So a green rule is not evidence on
its own, and the rule itself has to be tested. Not every rule here was. The index's Mutations column shows a Killed
or Survived mark for a rule tested this way on the present code, and a dash for one with no mutant result there.

The prover's own sanity check asks whether a rule's body can be reached at all. Breaking the contract on purpose asks
more: whether the rule notices a real fault.

That deliberate break is a mutation: one fault, planted in one place, aimed at the rule that should notice it
([`VifiUSDC #302`](../certora/mutations/VifiUSDC/302.sol)). Here the entry fee rounds down instead of up, so a
deposit can pay less than its fee rate asks. The rule `hlVuADepositChargesAtLeastItsEntryFeeRate` turns red: it says
that with no time fee, a deposit charges at least its full entry fee rate. The index gives this rule a Killed mark.

```diff
     function _entryFee(uint256 assets) internal view returns (uint256) {
-        return Math.mulDiv(assets, entryFeeBps, BPS, Math.Rounding.Ceil);
+        return Math.mulDiv(assets, entryFeeBps, BPS); // MUTATION: the entry fee rounds down again
     }
```

A mutation says two things at once. It shows the rule works, and it says out loud which bug the rule was written to
find. A kill counts only when the rule is proved on the real code and violated on the mutant, both on the present
code. Every mutant's entry carries the command that reproduces it. For that one run, the script swaps the mutant
file over the real source and runs the rule's configuration. Then it puts the original file back.

```bash
./certora/mutations/run_mutation.sh VifiUSDC 302
```

On a local run, the script's exit code is nonzero when a rule was violated on the mutant and also when the run itself
failed, so read each rule's verdict in the output. A cloud run returns as soon as the job is submitted, so read the
rule's verdict on the mutant in the job's report.

The mutants live in [`mutations/`](../certora/mutations), one folder per mutated contract, as the index's
[Mutation Testing](../certora/VIFI-FV.md#mutation-testing) table lists them.

### How to run one configuration

1. Install the Certora Prover as the index describes under
   [Reproducing the Results](../certora/VIFI-FV.md#reproducing-the-results).
2. Go to the root of this repository, the folder that holds `src/` and `certora/`.
3. Run one configuration, for example:

```bash
certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf
```

4. When the run ends, compare each rule's result with its status on the index. The index's
   [Properties](../certora/VIFI-FV.md#properties) legend says what each status means.

How to read a run's output: a rule's verdict is the line under its own name. Unless a configuration turns the
prover's sanity check off, the prover adds one to each rule, `<rule>-rule_not_vacuous`, and lists it under «Failures
summary» when it reads violated. That is the good case: some path reaches the rule's body, and the run still ends «No
errors found by Prover!». A rule whose check holds is vacuous: no path reaches its body, and the prover reports it as a
failed sanity check.

The configurations ask for a large machine. The index's
[Running the Suites](../certora/VIFI-FV.md#running-the-suites) says which settings to lower first on a workstation.
