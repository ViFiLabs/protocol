// The keeper's price band on a depth addition. Own file: new rules only.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_properties_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// The pair the hook's priceReserves answers, legs 0 and 1, and the sqrt price of a pair as a function of both legs.
persistent ghost mapping(uint256 => uint256) ghostVkPair;
persistent ghost ghostVkPriceOf(uint256, uint256) returns uint160;

methods {
    // SAFE: the pair and its price are any values, the code's among them. The hook and pool asked are not checked
    function _.priceReserves(PoolIdLibrary.PoolId id) external => vkPairCVL() expect (uint256, uint256) UNRESOLVED;
    function vpAMMMath.sqrtPriceX96Of(uint256 r0, uint256 r1) internal returns (uint160) => ghostVkPriceOf(r0, r1);
}
function vkPairCVL() returns (uint256, uint256) {
    return (ghostVkPair[0], ghostVkPair[1]);
}

// --- reverts ---

// VK-RV-06: the keeper refuses to add depth while the pool's price is outside the caller's band.
// NOTE: The keeper's own control (VifiKeeper.addDepth, Keeper__PoolPriceOutOfBand), a band the Allocator
// chooses; the core's own addDepth (MV-HL-252c) has no band.
rule rvVkAddDepthRefusesAPoolPriceOutsideItsBand(env e, bytes32 id, uint256 usdcFromHub,
    uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    _VifiKeeper.addDepth@withrevert(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);
    bool reverted = lastReverted;
    uint160 price = ghostVkPriceOf(ghostVkPair[0], ghostVkPair[1]);
    bool outside = price < minSqrtPriceX96 || price > maxSqrtPriceX96;
    assert(outside => reverted, "depth is added only while the pool's price sits in the band");
}
