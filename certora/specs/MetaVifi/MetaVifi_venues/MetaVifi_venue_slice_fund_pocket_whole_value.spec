// A payout the first venue refuses in part is paid from its whole value. Own file: its own gas hook and stand-ins.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_fixed_definitions.spec";
import "../setup/venues/MetaVifi_venue_slice_fund_pocket_whole_value_definitions.spec";

// The core's fund as written, over two venue stand-ins whose own USDC bounds their pay and which may refuse a part
// below their counted value with the adapter's friction error.

// --- reverts ---

// MV-RV-244a: a payout completes if the first venue refuses a part but holds its whole value.
// NOTE: After the refusal the core asks the same venue for its whole counted value; the rest stays idle in the core.
rule rvMvAPayoutRefusedInPartIsPaidFromTheVenuesWholeValue(env e, uint256 amount) {
    setupMvVenueSliceFixed(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    require(e.msg.value == 0, "SCOPE: fund is a library call of the core; its harness wrapper takes no ether");
    require(mvGasCoversTheFirstVenuesAsk(), "SCOPE: the gas left covers the first venue's first ask");
    require(mvFirstVenueRefusesAPartAndHoldsItsValue(amount),
        "SCOPE: the case, the first venue refuses a part and holds its whole value");
    mathint value = _AycVenueA.valuationAt(_AycVenueA.stateCount());

    _WaterfallMark.fund@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(!reverted && to_mathint(_AycVenueA.lastAsked()) == value,
        "the payout goes through, paid from the first venue's whole value");
}

// --- reachability ---

// MV-RC-211a: a payout can complete after the first venue refuses a part.
rule rcMvAPayoutCanCompleteAfterTheFirstVenueRefusesAPart(env e, uint256 amount) {
    setupMvVenueSliceFixed(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    bool refusesPart = mvFirstVenueRefusesAPartAndHoldsItsValue(amount);
    uint256 withdrawalsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    satisfy(refusesPart && _AycVenueB.withdrawCalls() == withdrawalsBefore,
        "a payout completes from the first venue alone after it refused a part");
}
