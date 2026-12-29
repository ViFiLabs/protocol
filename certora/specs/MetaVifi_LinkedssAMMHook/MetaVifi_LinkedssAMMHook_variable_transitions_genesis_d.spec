// The genesis D is written once, by the seed deposit, as the pool's D after it. Own file: its genesis D hooks.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// The core's genesis D of each currency, and the count of writes to it, as the core's storage holds them.
persistent ghost mapping(bytes32 => mathint) ghostMsGenesisDOf256 {
    init_state axiom forall bytes32 i. ghostMsGenesisDOf256[i] == 0;
}

persistent ghost mapping(bytes32 => mathint) ghostMsGenesisDWrites {
    init_state axiom forall bytes32 i. ghostMsGenesisDWrites[i] == 0;
}

hook Sload uint256 val _MetaVifi.genesisDOf[KEY bytes32 id] {
    require(require_uint256(ghostMsGenesisDOf256[id]) == val, "SAFE: binds the read to the currency's genesis D");
}

hook Sstore _MetaVifi.genesisDOf[KEY bytes32 id] uint256 val {
    ghostMsGenesisDOf256[id] = val;
    ghostMsGenesisDWrites[id] = ghostMsGenesisDWrites[id] + 1;
}

// --- variable_transitions ---

// MS-VT-02: only a deposit with no genesis D recorded writes one, at most once a call.
// NOTE: The first deposit a pool takes is the Issuer's seed (MetaVifi.addLiquidity); a recorded genesis D is never
// written again.
// UNSAFE: the genesis D rules leave both swaps out; we lose a swap that writes it
rule vtMsOnlyTheSeedDepositWritesTheGenesisDOnce(env e, method f, calldataarg args, bytes32 id)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);
    mathint genesisBefore = ghostMsGenesisDOf256[id];
    mathint writesBefore = ghostMsGenesisDWrites[id];

    f(e, args);

    mathint writes = ghostMsGenesisDWrites[id] - writesBefore;
    assert(writes <= 1, "a call writes the genesis D at most once");
    assert(writes != 0 => genesisBefore == 0 && MS_DEPOSIT(f),
        "only a deposit writes the genesis D, and only while none is recorded");
}

// MS-VT-02a: the genesis D a call writes is the stable pool's D after it.
// UNSAFE: the genesis D rules leave both swaps out; we lose a swap that writes it
rule vtMsTheGenesisDWrittenIsThePoolsDAfterTheDeposit(env e, method f, calldataarg args, bytes32 id)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);
    mathint writesBefore = ghostMsGenesisDWrites[id];

    f(e, args);

    mathint writes = ghostMsGenesisDWrites[id] - writesBefore;
    uint256 d = readDSsAMMMathCVL(require_uint256(ghostSsReserveZero128 * ghostSsWadScaleZero64),
        require_uint256(ghostSsReserveOne128 * ghostSsWadScaleOne64), _ssAMMHook.amplification());
    assert(writes != 0 && id == ghostSsCurrencyId => ghostMsGenesisDOf256[id] == d,
        "the genesis D written is the pool's D after the deposit");
}

// --- reachability ---

// MS-RC-25: the seed deposit records a nonzero genesis D.
// NOTE: In its example the block number is 1; the seed deposit never reads it.
rule rcMsTheSeedDepositRecordsAGenesisD(env e, address owner, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    bytes32 id = ghostSsCurrencyId;
    mathint genesisBefore = ghostMsGenesisDOf256[id];
    mathint writesBefore = ghostMsGenesisDWrites[id];

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);

    satisfy(genesisBefore == 0 && ghostMsGenesisDWrites[id] != writesBefore && ghostMsGenesisDOf256[id] != 0,
        "the seed deposit records a nonzero genesis D");
}
