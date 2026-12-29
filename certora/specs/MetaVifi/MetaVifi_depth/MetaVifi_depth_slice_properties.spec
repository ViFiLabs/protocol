// What a depth removal asks of the pool, keeps in circulation and refuses, and that the parked books pay first. Own file: by topic only.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/depth/MetaVifi_depth_slice_definitions.spec";

// --- high_level ---

// MV-HL-157: a depth removal never asks the pool for RT a whole exit would buy.
rule hlMvRemoveDepthAsksAtMostThePoolReserveAWholeExitDoesNotNeed(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepth.poolManagerOf(e));
    uint256 poolRedemption;
    uint256 poolFiat;
    poolRedemption, poolFiat = _AirlockDepth.poolReserves(id);
    mathint poolPart = mvDepthPoolPart(id, rOut);
    mathint wholeExit = mvDepthWholeExit(id, poolRedemption, poolFiat);

    _AirlockDepth.removeDepth(e, id, rOut);

    assert(poolPart > 0 => poolPart + wholeExit <= poolRedemption,
        "a pull leaves the pool what an exit of all circulating fiat buys");
}

// MV-HL-170: a depth removal leaves the FT outside the pool and parked book as it was.
rule hlMvRemoveDepthKeepsTheCirculatingFiat(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepth.poolManagerOf(e));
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

// MV-HL-190: a depth removal the parked books cover leaves the core's pool position as it was.
rule hlMvRemoveDepthTheParkedBooksCoverLeavesThePool(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepth.poolManagerOf(e));
    mathint poolPart = mvDepthPoolPart(id, rOut);
    uint256 positionBefore = _AirlockDepth.positionRedemptionOf(id);

    _AirlockDepth.removeDepth(e, id, rOut);

    assert(poolPart == 0 => _AirlockDepth.positionRedemptionOf(id) == positionBefore,
        "the pool keeps its position when the parked books pay the removal");
}

// --- reachability ---

// MV-RC-15: a depth removal can pull RT from the pool past what the parked books cover.
// NOTE: The witness is found at one point, every pool at price one, block fields at zero, values no deployment holds.
rule rcMvRemoveDepthCanPullFromThePool(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepth.poolManagerOf(e));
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

// MV-RV-04: a depth removal refuses to pull more from the pool than the residual depth.
rule rvMvRemoveDepthRefusesAPullAboveTheResidualDepth(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepth.poolManagerOf(e));
    uint256 residual = _AirlockDepth.residualDepth(id);
    mathint poolPart = mvDepthPoolPart(id, rOut);
    bool aboveResidual = poolPart > to_mathint(residual);

    _AirlockDepth.removeDepth@withrevert(e, id, rOut);
    bool reverted = lastReverted;

    assert(aboveResidual => reverted, "a pool part over the residual depth stops the removal");
}
