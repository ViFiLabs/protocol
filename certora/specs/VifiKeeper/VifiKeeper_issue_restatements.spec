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

// The first state word a call reads from the pool manager: addDepth's price band check reads the vpAMM pool's slot0
// there (StateLibrary.getSlot0) before any other call. Persistent, so the reading survives a reverted call.
persistent ghost bool ghostVkBandWordRead;

persistent ghost bytes32 ghostVkBandWord;

hook Sload bytes32 word _UnlockRelay.words[KEY bytes32 slot] {
    if (!ghostVkBandWordRead) {
        ghostVkBandWordRead = true;
        ghostVkBandWord = word;
    }
}

// slot0's word from its price, the low 160 bits (StateLibrary.getSlot0), and the fields above it. Every word is
// one such pair, so a rule that names both as free arguments reads every word.
function vkSlot0Word(uint160 price, uint96 above) returns bytes32 {
    return to_bytes32(require_uint256(to_mathint(price) + to_mathint(above) * 2^160));
}

// --- reverts ---

// VK-RV-06: the keeper refuses to add depth while the pool's price is outside the caller's band.
// NOTE: The keeper's own control (VifiKeeper.addDepth, Keeper__PoolPriceOutOfBand), a band the Allocator
// chooses; the core's own addDepth (MV-HL-252c) has no band.
rule rvVkAddDepthRefusesAPoolPriceOutsideItsBand(env e, bytes32 id, uint256 usdcFromHub,
    uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96, uint160 price, uint96 above) {
    setupVifiKeeper(e);
    require(!ghostVkBandWordRead, "SCOPE: binds the price word to this call's first pool read");

    _VifiKeeper.addDepth@withrevert(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);
    bool reverted = lastReverted;

    bool read = ghostVkBandWordRead && ghostVkBandWord == vkSlot0Word(price, above);
    bool outside = price < minSqrtPriceX96 || price > maxSqrtPriceX96;
    assert(read && outside => reverted, "depth is added only while the pool's price sits in the band");
}
