// A deposit or a mint whose accrual bills both time fees and lowers the NAV can go through. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_pricing_parity_split_definitions.spec";
import "../setup/pricing/VifiUSDC_pricing_parity_accrual_definitions.spec";

// The pricing parity rules' deposit and mint functions at the NAV the time-fee accrual leaves, one call each.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so the accrual reads the NAV the state before the call holds.
override function onMarkVifiKeeperCVL(env e) {
}

// --- reachability ---

// VU-RC-47: a deposit whose accrual bills both time fees and lowers the NAV can go through.
// NOTE: The paths of the deposit rule above on which both time fees move the price it strikes.
rule rcVuADepositWhoseAccrualBillsBothTimeFeesCanGoThrough(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    mathint n = liveNav(e);
    mathint s = ghostERC20TotalSupply256[_VifiUSDC];
    mathint mgmt = vuPpAccrualMgmtWad(e, n);
    mathint perf = vuPpAccrualPerfWad(n, s, mgmt);
    mathint nPrime = vuPpNavAfterAccrual(e, n, s);

    deposit(e, assets, receiver);

    satisfy(mgmt > 0 && perf > 0 && nPrime < n,
        "a deposit whose accrual bills both time fees and lowers the NAV goes through");
}

// VU-RC-48: a mint whose accrual bills both time fees and lowers the NAV can go through.
// NOTE: The paths of the mint rule above on which both time fees move the price it strikes.
rule rcVuAMintWhoseAccrualBillsBothTimeFeesCanGoThrough(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    mathint n = liveNav(e);
    mathint s = ghostERC20TotalSupply256[_VifiUSDC];
    mathint mgmt = vuPpAccrualMgmtWad(e, n);
    mathint perf = vuPpAccrualPerfWad(n, s, mgmt);
    mathint nPrime = vuPpNavAfterAccrual(e, n, s);

    mint(e, shares, receiver);

    satisfy(mgmt > 0 && perf > 0 && nPrime < n,
        "a mint whose accrual bills both time fees and lowers the NAV goes through");
}
