// With no shares and no net assets, each smallest USDC unit converts to 10^12 share units. Own file: by topic only.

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

// VU-UT-10: with no shares and no net assets, each smallest USDC unit converts to 10^12 share units.
rule utVuAnEmptyVaultCountsATrillionShareUnitsPerRawUnit(env e, uint256 assets) {
    setupVifiUSDCValidState(e);

    bool empty = ghostERC20TotalSupply256[_VifiUSDC] == 0;
    mathint holdersNav = liveNav(e);

    mathint shares = convertToShares(e, assets);

    assert(empty && holdersNav == 0 => shares == assets * 1000000000000,
        "an empty vault prices one raw unit at 1e12 share units");
}
