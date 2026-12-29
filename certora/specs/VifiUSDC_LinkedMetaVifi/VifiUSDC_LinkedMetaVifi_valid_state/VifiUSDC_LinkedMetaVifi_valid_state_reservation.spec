// Linked to the core, the vault owes what open epochs owe, pays no epoch past its reserve, reserves match. Own file: its own joint setup.

import "VifiUSDC_LinkedMetaVifi_valid_state.spec";

// The vault's own valid state as its scene proved it, over the joint floor: the vault, the core real, its neighbours.
// UNSAFE: the vault's own valid state holds on the joint floor, unproven past the VifiUSDC scene
override function SETUP_FULL_VU(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCInvariants(e);
}

// UM-VS-06: a linked vault's outstanding obligation is what its open epochs owe.
use invariant outstandingObligationIsWhatOpenEpochsOwe;

// UM-VS-07: a linked vault's epoch never pays out more USDC than was reserved for it.
use invariant epochDeliversAtMostItsFunding;

// UM-VS-08: the core's reserve matches the unpaid funding of the bound vault's open epochs.
invariant coreReservationIsWhatOpenEpochsHoldFunded(env e)
    ghostMvAResU256 == VU_OPEN_RESERVATION_USUM()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); }
    // A method block replaces the generic block for its method, so it restates SETUP_FULL_VU.
    preserved redeem(uint256 shares, address receiver, address controller) with (env eFunc) {
        SETUP_FULL_VU(e, eFunc);
        require(VU_CLAIMER_ENTITLEMENT_FITS_THE_FUNDING_LEFT(controller),
            "UNSAFE: the claimer's pro rata share of each epoch fits its funding left (VifiUSDC._claimable)");
    }
    preserved withdraw(uint256 assets, address receiver, address controller) with (env eFunc) {
        SETUP_FULL_VU(e, eFunc);
        require(VU_CLAIMER_ENTITLEMENT_FITS_THE_FUNDING_LEFT(controller),
            "UNSAFE: the claimer's pro rata share of each epoch fits its funding left (VifiUSDC._claimable)");
    }
}
