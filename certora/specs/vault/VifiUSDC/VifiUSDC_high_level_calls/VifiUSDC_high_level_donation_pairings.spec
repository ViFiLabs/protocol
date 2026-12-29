// The share price and NAV under a donation, and a preview under the price. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- high_level ---

// VU-HL-104: USDC sent straight to the vault leaves the share price as it was.
rule hlVuUsdcSentToTheVaultLeavesTheSharePrice(env e, address holder, uint256 amount) {
    setupVifiUSDCValidState(e);
    address usdc = _VifiUSDC.asset();

    mathint priceBefore = sharePrice(e);

    safeTransferERC20CVL(usdc, holder, _VifiUSDC, amount);

    mathint priceAfter = sharePrice(e);

    assert(priceAfter == priceBefore, "USDC given to the vault prices no share higher");
}

// VU-HL-105: shares sent straight to the vault leave the holders' net asset value as it was.
rule hlVuSharesSentToTheVaultLeaveTheHoldersNav(env e, uint256 shares) {
    setupVifiUSDCValidState(e);

    mathint navBefore = liveNav(e);

    transfer(e, _VifiUSDC, shares);

    mathint navAfter = liveNav(e);

    assert(navAfter == navBefore, "shares given to the vault move no holder's NAV");
}
