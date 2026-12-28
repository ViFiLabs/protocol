// Vault invariants: escrow, epochs' requests, claims, debts and reserves, fee and timing caps, user lists. Own file: the others import it.

import "../setup/VifiUSDC_base.spec";
import "../setup/VifiUSDC_definitions.spec";

// VU-VS-02: the vault's escrowed shares cover every share requested into an epoch not yet priced.
invariant escrowCoversEveryUnpricedRequest(env e)
    ghostERC20Balances128[_VifiUSDC][_VifiUSDC] >= ghostVuUnpricedSharesSum
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-03: no account is an operator of the vault's own address.
invariant vaultNamesNoOperator(env e)
    forall address o. !ghostVuOperators[_VifiUSDC][o]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-04: the vault's own address grants no share allowance.
invariant vaultGrantsNoShareAllowance(env e)
    forall address s. ghostERC20Allowances256[_VifiUSDC][_VifiUSDC][s] == 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-05: an epoch's requested total equals the sum of the shares each user requested into it.
invariant batchIsTheSumOfRequests(env e)
    forall uint64 ep. ghostVuEpochSharesRequested256[ep] == VU_REQUESTED_SUM(ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-06: a user never claims or clears more shares of an epoch than they requested.
invariant controllerClaimsAtMostItsRequest(env e)
    forall uint64 ep. forall address c. ghostVuClaimed256[ep][c] <= ghostVuRequested256[ep][c]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-07: an epoch's claimed total equals the sum of what its users claimed or cleared.
invariant epochClaimTotalIsTheSumOfClaims(env e)
    forall uint64 ep. ghostVuEpochClaimedShares256[ep] == VU_CLAIMED_SUM(ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-08: an epoch's claimed shares never exceed its requested shares.
invariant epochClaimTotalAtMostTheBatch(env e)
    forall uint64 ep. ghostVuEpochClaimedShares256[ep] <= ghostVuEpochSharesRequested256[ep]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-09: the vault's outstanding obligation equals what every priced epoch with shares left still owes.
invariant outstandingObligationIsWhatOpenEpochsOwe(env e)
    ghostVuOutstandingObligation256 == ghostVuOpenObligationSum
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-10: an epoch never pays out more USDC than reserved, if each claimer's share fits (assumed).
// NOTE: Proved on the whole rule's run at every call but withdraw, decided by a run of its own with mulDiv bracketed.
invariant epochDeliversAtMostItsFunding(env e)
    forall uint64 ep. ghostVuEpochDelivered256[ep] <= ghostVuEpochPaid256[ep]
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

// VU-VS-11: the protocol never reserves more for an epoch than the epoch owes.
invariant epochFundingAtMostItsObligation(env e)
    forall uint64 ep. ghostVuEpochPaid256[ep] <= ghostVuEpochObligation256[ep]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-12: an epoch not yet priced owes nothing.
invariant unpricedEpochOwesNothing(env e)
    forall uint64 ep. !ghostVuEpochFulfilled[ep] => ghostVuEpochObligation256[ep] == 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-13: an epoch not yet priced has had nothing reserved for it.
invariant unpricedEpochIsUnfunded(env e)
    forall uint64 ep. !ghostVuEpochFulfilled[ep] => ghostVuEpochPaid256[ep] == 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-14: an epoch not yet priced has paid out nothing.
invariant unpricedEpochDeliveredNothing(env e)
    forall uint64 ep. !ghostVuEpochFulfilled[ep] => ghostVuEpochDelivered256[ep] == 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-15: no share of an epoch not yet priced has been claimed or discharged.
invariant unpricedEpochHasNoClaims(env e)
    forall uint64 ep. !ghostVuEpochFulfilled[ep] => ghostVuEpochClaimedShares256[ep] == 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-16: the settlement epoch never runs ahead of the epoch open for requests.
invariant settlementEpochNotPastTheOpenEpoch(env e)
    ghostVuSettlementEpoch64 <= ghostVuEpochIndex64
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-17: every epoch from the first up to the settlement epoch, exclusive, is priced.
invariant everyEpochBeforeSettlementIsPriced(env e)
    forall uint64 ep. ep >= FIRST_EPOCH_VU_CVL() && ep < ghostVuSettlementEpoch64 => ghostVuEpochFulfilled[ep]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-18: a priced epoch is always earlier than the epoch open for requests.
invariant pricedEpochIsBeforeTheOpenEpoch(env e)
    forall uint64 ep. ghostVuEpochFulfilled[ep] => ep < ghostVuEpochIndex64
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-19: no epoch past the settlement epoch is priced.
invariant pricedEpochIsNotPastSettlement(env e)
    forall uint64 ep. ghostVuEpochFulfilled[ep] => ep <= ghostVuSettlementEpoch64
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-20: a priced settlement epoch still has shares left to claim.
invariant pricedSettlementEpochStillHasSharesToClaim(env e)
    forall uint64 ep. to_mathint(ep) == ghostVuSettlementEpoch64 && ghostVuEpochFulfilled[ep]
        => ghostVuEpochClaimedShares256[ep] < ghostVuEpochSharesRequested256[ep]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-21: an epoch the vault has not opened yet has no cutoff.
invariant unopenedEpochHasNoCutoff(env e)
    forall uint64 ep. ep > ghostVuEpochIndex64 => ghostVuEpochCutoffTime64[ep] == 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-22: the entry fee never exceeds its 100 bps ceiling.
invariant entryFeeWithinCap(env e)
    ghostVuEntryFeeBps16 <= MAX_ENTRY_FEE_BPS_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-23: neither the exit fee nor any epoch's kept exit rate exceeds 100 bps.
invariant exitFeeWithinCap(env e)
    ghostVuExitFeeBps16 <= MAX_EXIT_FEE_BPS_VU_CVL()
    && (forall uint64 ep. ghostVuEpochExitFeeBps16[ep] <= MAX_EXIT_FEE_BPS_VU_CVL())
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-24: the management fee never exceeds its 200 bps a year ceiling.
invariant managementFeeWithinCap(env e)
    ghostVuMgmtFeeBps16 <= MAX_MGMT_FEE_BPS_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-25: the performance fee never exceeds its 2000 bps ceiling.
invariant performanceFeeWithinCap(env e)
    ghostVuPerfFeeBps16 <= MAX_PERF_FEE_BPS_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-26: the cooldown is never shorter than one day.
invariant cooldownAtLeastMinimum(env e)
    ghostVuCooldown64 >= MIN_EPOCH_PARAM_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-27: the cooldown never exceeds the epoch length.
invariant cooldownAtMostEpochLength(env e)
    ghostVuCooldown64 <= ghostVuEpochLength64
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-28: the epoch length is never shorter than one day.
invariant epochLengthAtLeastMinimum(env e)
    ghostVuEpochLength64 >= MIN_EPOCH_PARAM_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-29: the epoch length never exceeds thirty days.
invariant epochLengthAtMostMaximum(env e)
    ghostVuEpochLength64 <= MAX_EPOCH_PARAM_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-30: no epoch becomes eligible for pricing before its request window closes.
invariant eligibilityNotBeforeCutoff(env e)
    forall uint64 ep. ghostVuEpochEligibleTime64[ep] >= ghostVuEpochCutoffTime64[ep]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-31: each opened epoch's cutoff is strictly later than the cutoff of the epoch before it.
invariant cutoffsStrictlyIncrease(env e)
    forall uint64 ep. forall uint64 next.
        to_mathint(next) == ep + 1 && ep >= FIRST_EPOCH_VU_CVL() && next <= ghostVuEpochIndex64
            => ghostVuEpochCutoffTime64[ep] < ghostVuEpochCutoffTime64[next]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-32: a user's list of epochs holding a request is strictly ascending.
invariant controllerEpochListAscends(env e)
    forall address c. forall uint256 i. forall uint256 j.
        to_mathint(j) == i + 1 && j < ghostVuControllerEpochsLength[c]
            => ghostVuControllerEpochsElements[c][i] < ghostVuControllerEpochsElements[c][j]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-33: with at most three entries, a user's list holds every epoch queued for them.
invariant queuedEpochIsListed(env e)
    // PROVER: true only in the bounded regime (two entries per list as a call starts, one push), over three positions.
    forall uint64 ep. forall address c.
        ghostVuEpochQueued[ep][c]
            => (ghostVuControllerEpochsLength[c] > 0 && ghostVuControllerEpochsElements[c][0] == ep)
                || (ghostVuControllerEpochsLength[c] > 1 && ghostVuControllerEpochsElements[c][1] == ep)
                || (ghostVuControllerEpochsLength[c] > 2 && ghostVuControllerEpochsElements[c][2] == ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-34: every epoch in a user's list of epochs is flagged as queued for that user.
invariant listedEpochIsQueued(env e)
    forall address c. forall uint256 i. forall uint64 ep.
        i < ghostVuControllerEpochsLength[c] && ghostVuControllerEpochsElements[c][i] == to_mathint(ep)
            => ghostVuEpochQueued[ep][c]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-35: a user's claim position never runs past the end of their list of epochs.
invariant claimHeadWithinList(env e)
    forall address c. ghostVuClaimHead256[c] <= ghostVuControllerEpochsLength[c]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-36: no epoch in a user's list is later than the epoch open for requests.
invariant listedEpochNotPastTheOpenEpoch(env e)
    forall address c. forall uint256 i.
        i < ghostVuControllerEpochsLength[c] => ghostVuControllerEpochsElements[c][i] <= ghostVuEpochIndex64
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-37: the time fee remainder carried between accruals stays below one USDC unit.
invariant feeRemainderBelowOneUsdcUnit(env e)
    ghostVuFeeDustWad256 < USDC_TO_WAD_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-39: the epoch open for requests is never below the first epoch.
invariant epochIndexAtLeastOne(env e)
    ghostVuEpochIndex64 >= FIRST_EPOCH_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-40: the settlement epoch is never below the first epoch.
invariant settlementEpochAtLeastOne(env e)
    ghostVuSettlementEpoch64 >= FIRST_EPOCH_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-41: an epoch queued for a user always holds requested shares.
invariant queuedEpochHasABatch(env e)
    forall uint64 ep. forall address c. ghostVuEpochQueued[ep][c] => ghostVuEpochSharesRequested256[ep] > 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-42: the token the vault moves as USDC is the asset it was built over.
invariant usdcImmutablesAgree()
    _VifiUSDC.usdcExt() == _VifiUSDC.asset()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) }

// VU-VS-43: the vault was built over a nonzero protocol address.
invariant coreIsNonzero()
    _VifiUSDC.metaVifiExt() != 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) }

// VU-VS-44: the vault's asset is a nonzero address.
invariant assetIsNonzero()
    _VifiUSDC.asset() != 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) }

// VU-VS-45: the vault was built over a nonzero governance.
invariant governanceIsNonzero()
    _VifiUSDC.governanceExt() != 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) }

// VU-VS-46: an epoch's unclaimed shares equal the sum of every user's unclaimed shares in it.
invariant epochRemainderIsTheSumOfUnclaimed(env e)
    forall uint64 ep. ghostVuEpochSharesRequested256[ep] - ghostVuEpochClaimedShares256[ep] == VU_UNCLAIMED_SUM(ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-47: an epoch never pays more than its claimed shares' pro-rata part of its debt.
invariant epochDeliversAtMostItsClaimsWorth(env e)
    forall uint64 ep. ghostVuEpochDelivered256[ep] * ghostVuEpochSharesRequested256[ep]
        <= ghostVuEpochClaimedShares256[ep] * ghostVuEpochObligation256[ep]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// VU-VS-48: a user's request into an epoch never exceeds that epoch's requested total.
invariant controllerRequestAtMostTheBatch(env e)
    forall uint64 ep. forall address c. ghostVuRequested256[ep][c] <= ghostVuEpochSharesRequested256[ep]
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }

// VU-VS-49: every epoch in a user's list of epochs holds requested shares.
invariant listedEpochHoldsABatch(env e)
    forall address c. forall uint256 i. forall uint64 ep.
        i < ghostVuControllerEpochsLength[c] && ghostVuControllerEpochsElements[c][i] == to_mathint(ep)
            => ghostVuEpochSharesRequested256[ep] > 0
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_VU(e, eFunc); } }
