// The contract alias, methods entries, cuts and helpers of the MetaVifi raise slice spec, which imports this file.

// Own scene over the core's forced realization: MetaVifi._raise and _forceTermination run as written on a free
// registry, with WaterfallLib, AycLib and the venue model real; the pull, the capacity and a termination run are cut.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
using MetaVifiRaiseHarness as _MetaVifiRaise;

methods {
    function _MetaVifiRaise.raise() external returns (uint256, uint256);
    function _MetaVifiRaise.forceTermination(bytes32) external;
    function _MetaVifiRaise.impairmentResidual() external returns (uint256, uint256);
    function _MetaVifiRaise.liquidCapacity(bytes32) external returns (uint256) envfree;
    function _MetaVifiRaise.liquidCapacityTotal() external returns (uint256) envfree;
    function _MetaVifiRaise.realizationShare(bytes32) external returns (uint256);
    function _MetaVifiRaise.currencyAt(uint256) external returns (bytes32) envfree;
    function _MetaVifiRaise.isTerminated(bytes32) external returns (bool) envfree;

    // UNSAFE: a pull records its ask, writes nothing and never refuses
    function AirlockLib.removeDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32 id, uint256 rOut)
        external returns (uint256, uint256) => raiseSlicePullCVL(id, rOut);
    // UNSAFE: one free capacity per currency per rule, kept through a pull
    function AirlockLib.liquidCapacity(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32 id)
        external returns (uint256) => raiseSliceCapacityCVL(id);
    // UNSAFE: a termination run records its currency and writes nothing
    function MetaVifi._runTermination(bytes32 id, uint256 lockedD, bool chosen) internal returns (uint256)
        => raiseSliceCloseCVL(id);
    function TerminationLib.runTermination(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        DataTypes.AycRegistry storage, mapping(address => uint256) storage, DataTypes.CoreContext memory ctx,
        bytes32 id, uint256 lockedD, bool chosen) internal returns (uint256, uint256, uint256)
        => raiseSliceLibCloseCVL(ctx, id);
}

// The call's pulls in order, numbered from a count a rule zeroes before its call: each pull's currency, its ask in
// redemption tokens and the free dollars it answers.
persistent ghost mathint ghostRaiseSlicePulls;

persistent ghost mapping(mathint => bytes32) ghostRaiseSlicePullId;

persistent ghost mapping(mathint => mathint) ghostRaiseSlicePullAsk;

persistent ghost mapping(mathint => mathint) ghostRaiseSlicePullRaised;

// Never written, so every read of one currency's capacity in a rule agrees.
// NOTE: Unlowered in pass 1 and the closing checks, on which no rule asserts.
persistent ghost mapping(bytes32 => uint256) ghostRaiseSliceCapacity;

// Whether a termination run was entered; a rule clears it before its call.
persistent ghost bool ghostRaiseSliceClosed;

function raiseSlicePullCVL(bytes32 id, uint256 rOut) returns (uint256, uint256) {
    mathint pullNo = ghostRaiseSlicePulls;
    uint256 rExercised;
    uint256 usdcToHub;
    ghostRaiseSlicePullId[pullNo] = id;
    ghostRaiseSlicePullAsk[pullNo] = rOut;
    ghostRaiseSlicePullRaised[pullNo] = usdcToHub;
    ghostRaiseSlicePulls = pullNo + 1;
    return (rExercised, usdcToHub);
}

function raiseSliceCapacityCVL(bytes32 id) returns uint256 {
    return ghostRaiseSliceCapacity[id];
}

function raiseSliceCloseCVL(bytes32 id) returns uint256 {
    ghostRaiseSliceClosed = true;
    uint256 vaultTake;
    return vaultTake;
}

// The same run where the raise's closing loop meets it, inside TerminationLib: the same record, and the float handed
// back as it came, and no loss left past the claim, since the run writes nothing.
function raiseSliceLibCloseCVL(DataTypes.CoreContext ctx, bytes32 id) returns (uint256, uint256, uint256) {
    uint256 vaultTake = raiseSliceCloseCVL(id);
    return (vaultTake, ctx.aU, 0);
}

// A terminated currency's capacity reads zero, as AirlockLib.liquidCapacity answers it, for the first three registry
// slots and the given id; a termination run writes nothing here, so the flags hold through a call.
function setupMvRaiseSlice(bytes32 id) {
    bytes32 c0 = _MetaVifiRaise.currencyAt(0);
    bytes32 c1 = _MetaVifiRaise.currencyAt(1);
    bytes32 c2 = _MetaVifiRaise.currencyAt(2);
    require(!_MetaVifiRaise.isTerminated(c0) || ghostRaiseSliceCapacity[c0] == 0,
        "SAFE: a terminated currency's capacity is zero");
    require(!_MetaVifiRaise.isTerminated(c1) || ghostRaiseSliceCapacity[c1] == 0,
        "SAFE: a terminated currency's capacity is zero");
    require(!_MetaVifiRaise.isTerminated(c2) || ghostRaiseSliceCapacity[c2] == 0,
        "SAFE: a terminated currency's capacity is zero");
    require(!_MetaVifiRaise.isTerminated(id) || ghostRaiseSliceCapacity[id] == 0,
        "SAFE: a terminated currency's capacity is zero");
}
