// Funding and pricing reserve what the vault records paid, fees reach the manager, and claims can fall short. Own file: by topic only.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_real_start_definitions.spec";

// --- high_level ---

// UM-HL-01: a funding call reserves in the protocol exactly what the vault newly records as paid.
rule hlUmFundReservesExactlyWhatTheEpochsRecordPaid(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    mathint reservedBefore = ghostMvAResU256;
    mathint paidBefore = umPaidAtAndAfter(settlement);

    _VifiUSDC.fund(e);

    assert(ghostMvAResU256 - reservedBefore == umPaidAtAndAfter(settlement) - paidBefore,
        "the core sets aside exactly the funding the vault books for redeemers");
}

// UM-HL-02: pricing an epoch reserves in the protocol exactly what the vault newly records as paid.
rule hlUmFulfillEpochReservesExactlyWhatTheEpochsRecordPaid(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    mathint reservedBefore = ghostMvAResU256;
    mathint paidBefore = umPaidAtAndAfter(settlement);

    _VifiUSDC.fulfillEpoch(e);

    assert(ghostMvAResU256 - reservedBefore == umPaidAtAndAfter(settlement) - paidBefore,
        "a priced batch is funded only from float the core sets aside for it");
}

// UM-HL-03: funding credits the manager with exactly the fees it clears from the vault's queue.
rule hlUmFundBooksIntoThePurseExactlyTheFeesItClears(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    mathint purseBefore = ghostMvTU256;
    mathint queuedBefore = ghostVuPendingFees256;

    _VifiUSDC.fund(e);

    assert(ghostMvTU256 - purseBefore == queuedBefore - ghostVuPendingFees256,
        "a fee leaves the vault's queue only into the manager's purse");
}

// --- reachability ---

// UM-RC-01: funding the settlement epoch can move the reserved cash through the protocol's own code.
rule rcUmFundingReachesTheCoresReservation(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    mathint reservedBefore = _MetaVifi.aResU(e);

    _VifiUSDC.fund(e);

    satisfy(_MetaVifi.aResU(e) != reservedBefore, "funding can change the reservation the core itself stores");
}

// UM-RC-02: a user can receive less than the amount their claim booked.
// NOTE: The witness is found at loop bound 1 under mulDiv's division-free bracket, a path at every bound.
rule rcUmAClaimCanBePaidShortByAVenuesFriction(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    require(receiver != _VifiUSDC && receiver != _MetaVifi && !AYC_VENUE_STAND_IN(receiver),
        "SCOPE: the receiver is outside the vault, core and venues");

    address usdc = _VifiUSDC.asset();
    mathint receivedBefore = ghostERC20Balances128[usdc][receiver];

    uint256 assets = _VifiUSDC.redeem(e, shares, receiver, controller);

    satisfy(ghostERC20Balances128[usdc][receiver] - receivedBefore < to_mathint(assets),
        "a redeemer can receive a little less than the claim when a venue pays");
}

// UM-RC-03: a funding call can credit the manager with a queued fee.
// NOTE: The example's start is not real: the float is 2^256 - 8 and the settlement epoch is past the open one. The
// code cannot hold it.
rule rcUmFundingCanBookAQueuedFeeIntoThePurse(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    mathint purseBefore = _MetaVifi.tU(e);

    _VifiUSDC.fund(e);

    satisfy(_MetaVifi.tU(e) > purseBefore, "funding can move a queued manager fee into the purse");
}

// --- reverts ---

// UM-RV-01: an epoch cannot be priced while another protocol operation is still running.
rule rvUmFulfillEpochRefusesInsideACoreDoor(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    umStartInsideACoreDoor();

    _VifiUSDC.fulfillEpoch@withrevert(e);
    bool reverted = lastReverted;

    assert(reverted, "no batch is priced while a core door is still running");
}

// UM-RV-02: the vault's live net asset value cannot be read while another protocol operation runs.
rule rvUmLiveNavRefusesInsideACoreDoor(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    umStartInsideACoreDoor();

    _VifiUSDC.liveNav@withrevert(e);
    bool reverted = lastReverted;

    assert(reverted, "the holders' NAV gives no answer while a core door runs");
}
