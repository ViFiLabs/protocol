// The scene of the lens's realization share beside the core's own raise, over one core.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../MetaVifi/setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// The lens, the raise, the loss both read and both capacity computations run as written on a free registry; the pool
// position's two legs, the exit root and the capacity formula answer both sides alike when asked alike.
using MetaVifiRaiseHarness as _MetaVifi;

methods {
    function _MetaVifi.raise() external returns (uint256, uint256);
    function _MetaVifi.impairmentResidual() external returns (uint256, uint256);
    function _MetaVifi.liquidCapacity(bytes32) external returns (uint256) envfree;
    function _MetaVifi.liquidCapacityTotal() external returns (uint256) envfree;
    function _MetaVifi.currencyAt(uint256) external returns (bytes32) envfree;
    function _MetaVifi.currencyCount() external returns (uint256) envfree;
    function _MetaVifi.adapterCount() external returns (uint256) envfree;
    function _MetaVifi.aU() external returns (uint256) envfree;
    function _MetaVifi.aResU() external returns (uint256) envfree;

    // SAFE: two free legs per pool key, side and owner, unchanged in a rule: no step here moves a pool
    function CoreLib.reservesOf(address poolManager, PoolIdLibrary.PoolKey memory key, bool ftIsCurrency0,
        address owner) internal returns (uint256, uint256)
        => lensShareReservesCVL(poolManager, key, ftIsCurrency0, owner);
    // SAFE: a free function of its six inputs that never refuses, so it covers every answer the formula gives
    function AirlockLib.capacityOf(uint256 zR, uint256 zF, uint256 rate, uint256 sRes, uint256 xR, uint256 yF)
        internal returns (uint256) => ghostLensShareCapacity(zR, zF, rate, sRes, xR, yF);
    // SAFE: free on each call: it only decides whether the raise closes currencies, after its pulls
    function WaterfallLib.exitEquity(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, address)
        external returns (uint256) => NONDET;

    // UNSAFE: a pull records its ask, writes nothing and never refuses
    function AirlockLib.removeDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32 id, uint256 rOut)
        external returns (uint256, uint256) => lensSharePullCVL(id, rOut);
    // UNSAFE: a termination run writes nothing
    function TerminationLib.runTermination(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        DataTypes.AycRegistry storage, mapping(address => uint256) storage, DataTypes.CoreContext memory ctx,
        bytes32) internal returns (uint256, uint256, uint256) => lensShareCloseCVL(ctx);
}

// The position's redemption and fiat legs, by the pool manager, the key's five fields, the fiat's side and the owner
persistent ghost ghostLensShareRedemptionLeg(address, address, address, uint24, int24, address, bool, address)
    returns uint256;
persistent ghost ghostLensShareFiatLeg(address, address, address, uint24, int24, address, bool, address)
    returns uint256;

// The capacity formula's answer, by the parked books, the rate, the depth left and the two legs
persistent ghost ghostLensShareCapacity(uint256, uint256, uint256, uint256, uint256, uint256) returns uint256;

// The raise's pulls and the free dollars they answer in sum; for each currency its first pull: whether there was one,
// its ask in redemption tokens and the dollars raised before it
persistent ghost mathint ghostLensSharePulls;
persistent ghost mathint ghostLensShareRaised;
persistent ghost mapping(bytes32 => bool) ghostLensShareAsked;
persistent ghost mapping(bytes32 => mathint) ghostLensShareFirstAsk;
persistent ghost mapping(bytes32 => mathint) ghostLensShareRaisedBefore;

function lensShareReservesCVL(address poolManager, PoolIdLibrary.PoolKey key, bool ftIsCurrency0, address owner)
    returns (uint256, uint256)
{
    return (
        ghostLensShareRedemptionLeg(poolManager, key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks,
            ftIsCurrency0, owner),
        ghostLensShareFiatLeg(poolManager, key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks,
            ftIsCurrency0, owner)
    );
}

function lensSharePullCVL(bytes32 id, uint256 rOut) returns (uint256, uint256) {
    uint256 rExercised;
    uint256 usdcToHub;
    if (!ghostLensShareAsked[id]) {
        ghostLensShareAsked[id] = true;
        ghostLensShareFirstAsk[id] = rOut;
        ghostLensShareRaisedBefore[id] = ghostLensShareRaised;
    }
    ghostLensShareRaised = ghostLensShareRaised + usdcToHub;
    ghostLensSharePulls = ghostLensSharePulls + 1;
    return (rExercised, usdcToHub);
}

// The float comes back as it went in, since the run writes nothing; the two other answers are free
function lensShareCloseCVL(DataTypes.CoreContext ctx) returns (uint256, uint256, uint256) {
    uint256 vaultTake;
    uint256 pastClaim;
    return (vaultTake, ctx.aU, pastClaim);
}

function setupLensRaiseShare(env e) {
    setupEnv(e);
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(e.msg.sender != _MetaVifi, "SCOPE: the core makes no call to the lens");
    require(_MetaVifi.currencyCount() <= 2, "UNSAFE: at most two registered currencies");
    require(_MetaVifi.adapterCount() <= 2, "UNSAFE: at most two listed venues");
    require(_MetaVifi.currencyCount() < 2 || _MetaVifi.currencyAt(0) != _MetaVifi.currencyAt(1),
        "SAFE: the core registers a currency once");
    ghostLensSharePulls = 0;
    ghostLensShareRaised = 0;
    require(forall bytes32 i. !ghostLensShareAsked[i], "SCOPE: the record of pulls starts empty");
}

// Whether the id is one of the registry's, which holds at most two here
function lensShareListedCVL(bytes32 id) returns bool {
    mathint n = _MetaVifi.currencyCount();
    return (n > 0 && id == _MetaVifi.currencyAt(0)) || (n > 1 && id == _MetaVifi.currencyAt(1));
}

// A venue's silence record as the core keeps it, so that reading the venues does not overflow
function setupLensShareVenueSilence(env e, address venue) {
    DataTypes.AdmissionParams params = _MetaVifi.admissionParams(e, venue);
    require(params.freezeWindow <= _MetaVifi.pauseMax(e), "PROVED: listedVenueFreezeWithinLongestPause");
    require(_MetaVifi.pauseMax(e) <= max_uint32, "SAFE: the constructor refuses a longest pause this wide");
    require(_MetaVifi.silentSince(e, venue) <= e.block.timestamp, "PROVED: venueSilenceNotAfterNow");
}
