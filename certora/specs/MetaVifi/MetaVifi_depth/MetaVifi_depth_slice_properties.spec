// What a depth removal asks of the pool, keeps in circulation and refuses. Own file: by topic only.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/depth/MetaVifi_depth_slice_definitions.spec";

// --- unit_tests ---

// MV-UT-10: a removal asks at most the pre-pull pool reserve less what an exit of all circulating fiat buys.
rule utMvRemoveDepthAsksAtMostThePoolReserveAWholeExitDoesNotNeed(env e, bytes32 id, uint256 rOut) {
    uint256 poolRedemption;
    uint256 poolFiat;
    poolRedemption, poolFiat = _AirlockDepth.poolReserves(id);
    mathint poolPart = mvDepthPoolPart(id, rOut);
    mathint wholeExit = mvDepthWholeExit(id, poolRedemption, poolFiat);

    _AirlockDepth.removeDepth(e, id, rOut);

    assert(poolPart > 0 => poolPart + wholeExit <= poolRedemption,
        "a pull leaves the pool what an exit of all circulating fiat buys");
}

// MV-UT-25: a depth removal keeps the fiat tokens in circulation, the supply less the PoolManager's and the parked
// ones: it moves the parked fiat by what it pulls from the pool less what it burns.
rule utMvRemoveDepthKeepsTheCirculatingFiat(env e, bytes32 id, uint256 rOut) {
    address ft = _AirlockDepth.fiatTokenOf(id);
    address rt = _AirlockDepth.redemptionTokenOf(id);
    address pm = _AirlockDepth.poolManagerOf(e);
    address currency0 = _AirlockDepth.vpammCurrency0Of(e, id);
    address currency1 = _AirlockDepth.vpammCurrency1Of(e, id);
    bool ftIsCurrency0 = _AirlockDepth.ftIsCurrency0Of(e, id);
    require(ft != rt,
        "TRUSTED: the factory makes both legs fresh, apart from each other (ViFiFactory.createCurrency)");
    require(pm != _AirlockDepth,
        "TRUSTED: the deployment wires the core to a PoolManager of its own (the constructor's poolManager_)");
    require(ftIsCurrency0 ? currency0 == ft && currency1 == rt : currency0 == rt && currency1 == ft,
        "TRUSTED: registration keys the vpAMM pool on the two legs, in the order ftIsCurrency0 names");
    mathint circulatingBefore = ghostERC20TotalSupply256[ft] - ghostERC20Balances128[ft][pm]
        - _AirlockDepth.parkedFiatOf(id);

    _AirlockDepth.removeDepth(e, id, rOut);

    assert(ghostERC20TotalSupply256[ft] - ghostERC20Balances128[ft][pm] - _AirlockDepth.parkedFiatOf(id)
        == circulatingBefore, "a depth removal keeps the fiat tokens in circulation");
}

// --- reachability ---

// MV-RC-15: a depth removal can pull redemption tokens from the pool past what the parked books cover.
// NOTE: The witness is found at one point, every pool at price one, block fields at zero, values no deployment holds.
rule rcMvRemoveDepthCanPullFromThePool(env e, bytes32 id, uint256 rOut) {
    uint256 poolRedemption;
    uint256 poolFiat;
    poolRedemption, poolFiat = _AirlockDepth.poolReserves(id);
    mathint poolPart = mvDepthPoolPart(id, rOut);
    mathint wholeExit = mvDepthWholeExit(id, poolRedemption, poolFiat);
    uint256 positionBefore = _AirlockDepth.positionRedemptionOf(id);

    _AirlockDepth.removeDepth(e, id, rOut);

    uint256 positionAfter = _AirlockDepth.positionRedemptionOf(id);

    satisfy(poolPart > 0 && wholeExit > 0 && positionAfter < positionBefore,
        "a removal can pull redemption tokens from the pool");
}

// --- reverts ---

// MV-RV-04: a depth removal refuses a pull from the pool above the residual depth.
rule rvMvRemoveDepthRefusesAPullAboveTheResidualDepth(env e, bytes32 id, uint256 rOut) {
    uint256 residual = _AirlockDepth.residualDepth(id);
    mathint poolPart = mvDepthPoolPart(id, rOut);
    bool aboveResidual = poolPart > to_mathint(residual);

    _AirlockDepth.removeDepth@withrevert(e, id, rOut);
    bool reverted = lastReverted;

    assert(aboveResidual => reverted, "a pool part over the residual depth stops the removal");
}
