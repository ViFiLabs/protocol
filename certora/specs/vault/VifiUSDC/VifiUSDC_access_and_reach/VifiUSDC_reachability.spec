// What can happen in the vault: buy, mint, request, price, fund, claim, clear dust, change fees, also when paused. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reachability_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-RC-01: a depositor can buy shares at the updated valuation.
// NOTE: Shown with USDC unpaused.
rule rcVuADepositorCanBuyShares(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    uint256 shares = deposit(e, assets, receiver);

    satisfy(shares > 0, "a depositor buys shares at a marked price");
}

// VU-RC-02: a minter can mint shares at the updated valuation.
// NOTE: Shown with USDC unpaused.
rule rcVuAMinterCanMintShares(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    uint256 assets = mint(e, shares, receiver);

    satisfy(assets > 0, "a minter pays for new shares at a marked price");
}

// VU-RC-03: a share owner can file a redemption request naming who will claim it.
rule rcVuAnOwnerCanRequestARedemption(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    uint256 requestId = requestRedeem(e, shares, controller, owner);
    uint64 ep = require_uint64(requestId);

    satisfy(ghostVuRequested256[ep][controller] > 0, "an owner files a redemption request for a controller");
}

// VU-RC-04: the settlement epoch can be priced by a caller holding no governance role.
rule rcVuAStrangerCanPriceTheSettlementEpoch(env e) {
    setupVifiUSDCValidState(e);
    require(forall bytes4 s. !VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _VifiUSDC, s),
        "SCOPE: the caller holds no governance role at the vault");

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);

    fulfillEpoch(e);

    satisfy(ghostVuEpochFulfilled[settlement], "a caller with no role prices the settlement epoch");
}

// VU-RC-05: a priced settlement epoch can be funded by a caller holding no governance role.
rule rcVuAStrangerCanFundThePricedSettlementEpoch(env e) {
    setupVifiUSDCValidState(e);
    require(forall bytes4 s. !VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _VifiUSDC, s),
        "SCOPE: the caller holds no governance role at the vault");

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    mathint fundedBefore = ghostVuEpochPaid256[settlement];

    fund(e);

    satisfy(ghostVuEpochPaid256[settlement] > fundedBefore, "a caller with no role funds the priced epoch");
}

// VU-RC-06: a user can redeem their funded share of an epoch.
// NOTE: Shown with USDC unpaused.
rule rcVuAControllerCanRedeemItsFundedShare(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    mathint paidOutBefore = ghostVuEpochDelivered256[head];

    redeem(e, shares, receiver, controller);

    satisfy(ghostVuEpochDelivered256[head] > paidOutBefore, "a controller is paid its funded share");
}

// VU-RC-07: a user can withdraw assets from their funded share of an epoch.
// NOTE: Shown with USDC unpaused.
rule rcVuAControllerCanWithdrawItsFundedShare(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    mathint paidOutBefore = ghostVuEpochDelivered256[head];

    withdraw(e, assets, receiver, controller);

    satisfy(ghostVuEpochDelivered256[head] > paidOutBefore, "a controller withdraws from its funded share");
}

// VU-RC-08: a caller that is neither the user nor their operator can clear the user's dust requests.
rule rcVuAStrangerCanClearAControllersDust(env e, address controller) {
    setupVifiUSDCValidState(e);
    require(e.msg.sender != controller && !ghostVuOperators[controller][e.msg.sender],
        "SCOPE: the caller is neither the controller nor its operator");

    mathint headBefore = ghostVuClaimHead256[controller];

    clearDust(e, controller);

    satisfy(ghostVuClaimHead256[controller] > headBefore, "spent requests are discharged past the cursor");
}

// VU-RC-09: a redemption can move settlement on to the next epoch.
// NOTE: Shown with USDC unpaused.
rule rcVuARedemptionCanMoveSettlementOn(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    mathint settlementBefore = ghostVuSettlementEpoch64;

    redeem(e, shares, receiver, controller);

    satisfy(ghostVuSettlementEpoch64 > settlementBefore, "a redemption moves settlement on");
}

// VU-RC-10: with the performance fee off, a caller the governance allows can turn it on with setFees.
rule rcVuTheGovernanceCanSwitchAPerformanceFeeOn(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: the fee is off before the call, so the change switches it on");
    require(perf != 0, "SCOPE: the witness sets a fee that is switched on");

    setFees(e, entry, exit, mgmt, perf);

    satisfy(ghostVuPerfFeeBps16 == to_mathint(perf), "the governance switches a performance fee on");
}

// VU-RC-12: while the protocol pause holds, a holder can still transfer its shares.
rule rcVuAHolderCanTransferSharesWhileTheProtocolIsPaused(env e, address to, uint256 amount) {
    setupVifiUSDCValidState(e);
    require(to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256, "SCOPE: the witness runs under the pause");
    require(to != e.msg.sender, "SCOPE: the witness moves shares to another holder");

    mathint heldBefore = ghostERC20Balances128[_VifiUSDC][to];

    transfer(e, to, amount);

    satisfy(ghostERC20Balances128[_VifiUSDC][to] > heldBefore, "a holder moves shares while the protocol is paused");
}

// VU-RC-13: a redemption can move a user's claim position past a fully claimed request.
// NOTE: Shown with USDC unpaused.
rule rcVuAClaimCanMoveTheControllersCursorOn(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    mathint headBefore = ghostVuClaimHead256[controller];

    redeem(e, shares, receiver, controller);

    satisfy(ghostVuClaimHead256[controller] > headBefore, "a claim walks the cursor past a spent request");
}

// VU-RC-14: while the protocol is paused, a caller can still clear a user's dust requests.
rule rcVuACallerCanClearAControllersDustWhileTheProtocolIsPaused(env e, address controller) {
    setupVifiUSDCValidState(e);
    require(to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256, "SCOPE: the witness runs under the pause");

    mathint headBefore = ghostVuClaimHead256[controller];

    clearDust(e, controller);

    satisfy(ghostVuClaimHead256[controller] > headBefore, "dust is discharged while the protocol is paused");
}

// VU-RC-16: with the vault funded and a loss unrecorded, a redemption can empty another user's claim.
rule rcVuAClaimUnderAnUnmarkedLossCanZeroAnotherControllersClaim(env e, uint256 shares, address receiver,
    address controller, address other, uint64 ep)
{
    setupVifiUSDCValidState(e);
    require(ghostMvCvlResidual256 != 0, "SCOPE: a loss awaits its mark");
    require(VU_FLOAT_COVERS_THE_RESERVATION(), "SCOPE: claims are open before the call");
    require(other != controller, "SCOPE: the witness reads a controller other than the claimant");
    require(claimableExt(e, ep, other) > 0, "SCOPE: the other controller has a claim open before the call");

    redeem(e, shares, receiver, controller);

    satisfy(claimableExt(e, ep, other) == 0, "a claim under an unmarked loss shuts another claimant out");
}

// VU-RC-17: while the protocol pause holds, a caller can still open the next epoch.
rule rcVuACallerCanOpenTheNextEpochWhileTheProtocolIsPaused(env e) {
    setupVifiUSDCValidState(e);
    require(to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256, "SCOPE: the witness runs under the pause");

    mathint openBefore = ghostVuEpochIndex64;

    rollOpenEpoch(e);

    satisfy(ghostVuEpochIndex64 > openBefore, "a new epoch opens while the protocol is paused");
}

// VU-RC-18: while an unresponsive venue is frozen, an owner can still file a redemption request.
rule rcVuAnOwnerCanRequestARedemptionWhileAVenueIsFrozen(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);
    require(ghostMvCvlAycFrozenHeld256 > 0, "SCOPE: the witness runs while a silent venue is frozen");

    uint256 requestId = requestRedeem(e, shares, controller, owner);
    uint64 ep = require_uint64(requestId);

    satisfy(ghostVuRequested256[ep][controller] > 0, "an owner files a redemption request while a venue is frozen");
}

// VU-RC-19: while an unresponsive venue is frozen, a user can still redeem their funded share.
rule rcVuAControllerCanRedeemWhileAVenueIsFrozen(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);
    require(ghostMvCvlAycFrozenHeld256 > 0, "SCOPE: the witness runs while a silent venue is frozen");

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    mathint paidOutBefore = ghostVuEpochDelivered256[head];

    redeem(e, shares, receiver, controller);

    satisfy(ghostVuEpochDelivered256[head] > paidOutBefore,
        "a controller is paid its funded share while a venue is frozen");
}
