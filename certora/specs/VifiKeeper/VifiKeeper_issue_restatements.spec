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

// The vpAMM's sqrt price as addDepth's band check computes it from the hook's price pair.
persistent ghost uint160 ghostVkBandPrice;

methods {
    // SAFE: the price of the hook's pair answered by any value, the code's among them
    function vpAMMMath.sqrtPriceX96Of(uint256 reserve0, uint256 reserve1) internal returns (uint160)
        => vkBandPriceCVL();
}

function vkBandPriceCVL() returns uint160 {
    return ghostVkBandPrice;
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

    bool outside = ghostVkBandPrice < minSqrtPriceX96 || ghostVkBandPrice > maxSqrtPriceX96;
    assert(outside => reverted, "depth is added only while the pool's price sits in the band");
}
