// The contract alias, methods entries, cuts and helpers of the MetaVifi raise slice whose termination run writes.

// The raise and its closing checks run as written on a free registry, WaterfallLib, AycLib and the venue model real;
// the pull and the capacity are cut, and a termination run is its close alone, written on the core's own books.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
import "MetaVifi_raise_slice_close_upgrade_surface.spec";

using MetaVifiRaiseCloseHarness as _MetaVifiRaise;

methods {
    function _MetaVifiRaise.raise() external returns (uint256, uint256);
    function _MetaVifiRaise.forceTermination(bytes32) external;
    function _MetaVifiRaise.impairmentResidual() external returns (uint256, uint256);
    function _MetaVifiRaise.liquidCapacity(bytes32) external returns (uint256) envfree;
    function _MetaVifiRaise.liquidCapacityTotal() external returns (uint256) envfree;
    function _MetaVifiRaise.currencyAt(uint256) external returns (bytes32) envfree;
    function _MetaVifiRaise.isTerminated(bytes32) external returns (bool) envfree;

    // UNSAFE: a pull records its ask, writes nothing and never refuses
    function AirlockLib.removeDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32 id, uint256 rOut)
        external returns (uint256, uint256) => raiseSlicePullCVL(id, rOut);
    // UNSAFE: one free capacity per currency per rule, kept through a pull
    function AirlockLib.liquidCapacity(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32 id)
        external returns (uint256) => raiseSliceCapacityCVL(id);
    // UNSAFE: a termination run is its close alone; the pull and the exercise before it are cut
    function MetaVifi._runTermination(bytes32 id) internal returns (uint256) => raiseSliceWritingCloseCVL(id);
    function TerminationLib.runTermination(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        DataTypes.AycRegistry storage, mapping(address => uint256) storage, DataTypes.CoreContext memory,
        bytes32 id) internal returns (uint256, uint256, uint256) => raiseSliceLibWritingCloseCVL(id);
}

// The call's first pull, its currency and its ask in redemption tokens, and how many pulls ran; a rule zeroes the count
// before its call.
persistent ghost mathint ghostRaiseSlicePulls;

persistent ghost bytes32 ghostRaiseSliceFirstPullId;

persistent ghost mathint ghostRaiseSliceFirstPullAsk;

// Never written, so every read of one currency's capacity in a rule agrees.
persistent ghost mapping(bytes32 => uint256) ghostRaiseSliceCapacity;

// Whether a termination run was entered, and for which currency; a rule clears what it reads before its call.
persistent ghost bool ghostRaiseSliceClosed;

persistent ghost mapping(bytes32 => bool) ghostRaiseSliceClosedOf;

function raiseSlicePullCVL(bytes32 id, uint256 rOut) returns (uint256, uint256) {
    if (ghostRaiseSlicePulls == 0) {
        ghostRaiseSliceFirstPullId = id;
        ghostRaiseSliceFirstPullAsk = rOut;
    }
    ghostRaiseSlicePulls = ghostRaiseSlicePulls + 1;
    uint256 rExercised;
    uint256 usdcToHub;
    return (rExercised, usdcToHub);
}

function raiseSliceCapacityCVL(bytes32 id) returns uint256 {
    return ghostRaiseSliceCapacity[id];
}

// The run records its currency and closes it through the harness's copied close lines, which write the core's books,
// at the holders' FT and a locked rate read off the currency's own books.
function raiseSliceWritingCloseCVL(bytes32 id) returns uint256 {
    ghostRaiseSliceClosed = true;
    ghostRaiseSliceClosedOf[id] = true;
    env eClose;
    DataTypes.Currency c = _MetaVifiRaise.currency(eClose, id);
    mathint ftSupply = ghostERC20TotalSupply256[c.ft];
    mathint rtSupply = ghostERC20TotalSupply256[c.rt];
    uint256 poolFt = _MetaVifiRaise.poolFiatOf(eClose, id);
    uint256 wF;
    uint256 lockedD;
    require(to_mathint(wF) == ftSupply - poolFt - c.zF, "SCOPE: the holders' FT as terminate reads it");
    require(rtSupply > 0 && to_mathint(lockedD) == ftSupply * 10^18 / rtSupply,
        "SCOPE: the rate locked at pR, below pR plus rho");
    return _MetaVifiRaise.sliceClose(eClose, id, wF, lockedD);
}

// The same run where the raise's closing loop meets it, inside TerminationLib: the close writes the core's float, and
// the run hands that float back, as the library's own run returns the float its caller writes back; the loss past
// the claim free, as the raise ignores it.
function raiseSliceLibWritingCloseCVL(bytes32 id) returns (uint256, uint256, uint256) {
    uint256 vaultTake = raiseSliceWritingCloseCVL(id);
    env eFloat;
    uint256 pastClaim;
    return (vaultTake, _MetaVifiRaise.aU(eFloat), pastClaim);
}

// A terminated currency's capacity reads zero, as AirlockLib.liquidCapacity answers it, for the first three registry
// slots and the given id.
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
