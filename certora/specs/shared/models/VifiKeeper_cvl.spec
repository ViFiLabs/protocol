// VifiKeeper's markYield as the vault calls it before a price: recorded, may refuse, moves nothing here.

methods {
    // SAFE: the keeper's refusals and the core's are drawn as one free verdict per call, a superset of the real ones
    // SAFE: the answer is free; the vault discards it (VifiUSDC._markBeforePricing).
    // SCOPE: the entry answers every unresolved markYield call; one resolved onto a compiled core runs its code
    function _.markYield() external with (env e)
        => markYieldVifiKeeperCVL(e, calledContract) expect uint256 UNRESOLVED;
}

// The keeper this model stands for: the address the core names, bound by the setup.
persistent ghost address ghostVifiKeeperAddress;

// The marks asked so far, which number each call.
persistent ghost mathint ghostVifiKeeperMarkCalls {
    init_state axiom ghostVifiKeeperMarkCalls == 0;
    // SAFE: a count of calls is never negative
    axiom ghostVifiKeeperMarkCalls >= 0;
}

// Whether the mark numbered n refuses, and the yield it reports. Free.
persistent ghost mapping(mathint => bool) ghostVifiKeeperMarkRefuses;

persistent ghost mapping(mathint => uint256) ghostVifiKeeperMarkYield;

// Who asked the latest mark, and of which address.
persistent ghost address ghostVifiKeeperLastMarkCaller;

persistent ghost address ghostVifiKeeperLastMarkCallee;

// How many marks left the core as it was: the effect a scene with the core real holds fixed.
persistent ghost mathint ghostVifiKeeperNeutralMarks {
    init_state axiom ghostVifiKeeperNeutralMarks == 0;
    // SAFE: a count of calls is never negative
    axiom ghostVifiKeeperNeutralMarks >= 0;
}

function markYieldVifiKeeperCVL(env e, address keeper) returns uint256 {
    mathint call = ghostVifiKeeperMarkCalls;
    if (ghostVifiKeeperMarkRefuses[call]) {
        revert("the keeper's mark refuses");
    }
    ghostVifiKeeperMarkCalls = call + 1;
    ghostVifiKeeperLastMarkCaller = e.msg.sender;
    ghostVifiKeeperLastMarkCallee = keeper;
    onMarkVifiKeeperCVL(e);
    return ghostVifiKeeperMarkYield[call];
}

// What the mark does to the core. Here the core is left as it was; a scene running the core as a model overrides
// this to redraw the values the mark moves (the NAV the vault prices at).
function onMarkVifiKeeperCVL(env e) {
    ghostVifiKeeperNeutralMarks = ghostVifiKeeperNeutralMarks + 1;
}

// Binds the model to the keeper the core names and numbers this rule's marks from zero.
function setupVifiKeeperModel(address keeper, address core, address vault) {
    require(keeper != 0 && keeper != core && keeper != vault,
        "TRUSTED: the deploy binds VifiKeeper, its own contract, as the core's keeper (Deploy.keeper)");
    require(ghostVifiKeeperAddress == keeper, "TRUSTED: the vault's keeper() is the VifiKeeper this model stands for");
    require(ghostVifiKeeperMarkCalls == 0 && ghostVifiKeeperNeutralMarks == 0,
        "SCOPE: the counts are the model's own bookkeeping, started at zero in each rule");
}

// Whether the latest mark was asked of the keeper this model stands for.
definition VIFI_KEEPER_MARKED_ON_KEEPER() returns bool = ghostVifiKeeperLastMarkCallee == ghostVifiKeeperAddress;
