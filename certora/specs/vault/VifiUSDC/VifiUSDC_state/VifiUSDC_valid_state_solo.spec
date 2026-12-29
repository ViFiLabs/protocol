// The core's reserve matches the unpaid funding of the bound vault's priced epochs still open for claims. Own file: its own definitions.

import "VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_valid_state_solo_definitions.spec";

// VU-VS-38: if claimers' shares fit (assumed), the reserve matches the bound vault's open epochs' unpaid funding.
// NOTE: Proved on the whole rule's run at every call but withdraw, decided by a run of its own with mulDiv bracketed.
invariant reservationIsWhatOpenEpochsHoldFunded(env e)
    ghostMvCvlAResU256 == VU_OPEN_RESERVATION_USUM()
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
