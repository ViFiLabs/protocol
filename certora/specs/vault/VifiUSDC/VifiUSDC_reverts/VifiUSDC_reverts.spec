// When the vault refuses a call: pauses, frozen venues, wrong callers, zero or excess amounts, bad settings. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-RV-01: during a protocol pause the vault refuses every deposit.
rule rvVuDepositRefusesWhileTheProtocolIsPaused(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(paused => reverted, "no deposit goes through while the protocol is paused");
}

// VU-RV-02: during a protocol pause the vault refuses every mint.
rule rvVuMintRefusesWhileTheProtocolIsPaused(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(paused => reverted, "no mint goes through while the protocol is paused");
}

// VU-RV-03: during a protocol pause the vault refuses every redemption request.
rule rvVuRequestRedeemRefusesWhileTheProtocolIsPaused(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(paused => reverted, "no redemption request is filed while the protocol is paused");
}

// VU-RV-04: during a protocol pause the vault refuses to price an epoch.
rule rvVuFulfillEpochRefusesWhileTheProtocolIsPaused(env e) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    fulfillEpoch@withrevert(e);
    bool reverted = lastReverted;

    assert(paused => reverted, "no epoch is priced while the protocol is paused");
}

// VU-RV-05: during a protocol pause the vault refuses to fund the settlement epoch.
rule rvVuFundRefusesWhileTheProtocolIsPaused(env e) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    fund@withrevert(e);
    bool reverted = lastReverted;

    assert(paused => reverted, "no epoch is funded while the protocol is paused");
}

// VU-RV-06: during a protocol pause the vault refuses every redemption claim.
rule rvVuRedeemRefusesWhileTheProtocolIsPaused(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    redeem@withrevert(e, shares, receiver, controller);
    bool reverted = lastReverted;

    assert(paused => reverted, "no claim is paid while the protocol is paused");
}

// VU-RV-07: during a protocol pause the vault refuses every withdrawal claim.
rule rvVuWithdrawRefusesWhileTheProtocolIsPaused(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    withdraw@withrevert(e, assets, receiver, controller);
    bool reverted = lastReverted;

    assert(paused => reverted, "no withdrawal is paid while the protocol is paused");
}

// VU-RV-08: paused or not, a share transfer fails exactly on a short balance or zero receiver.
rule rvVuTransferRefusesIffTheBalanceIsShortOrTheReceiverIsZero(env e, address to, uint256 amount) {
    setupVifiUSDCValidState(e);

    bool balanceShort = ghostERC20Balances128[_VifiUSDC][e.msg.sender] < to_mathint(amount);
    bool toZero = to == 0;

    transfer@withrevert(e, to, amount);
    bool reverted = lastReverted;

    assert(reverted <=> (balanceShort || toZero), "a holder moves shares it has to any nonzero address");
}

// VU-RV-09: setting an operator fails exactly when the caller names itself or the protocol pause holds.
rule rvVuSetOperatorRefusesIffTheCallerNamesItself(env e, address operator, bool approved) {
    setupVifiUSDCValidState(e);

    bool selfOperator = operator == e.msg.sender;
    bool paused = VU_PROTOCOL_PAUSED(e);

    setOperator@withrevert(e, operator, approved);
    bool reverted = lastReverted;

    assert(reverted <=> (selfOperator || paused), "any controller sets any operator but itself, outside the pause");
}

// VU-RV-10: a fee change is refused for a caller the governance does not allow at once.
rule rvVuSetFeesRefusesACallerTheGovernanceDoesNotAllow(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);

    bool notAllowed = !vuGovernanceAllows(e.msg.sender, sig:setFees(uint16, uint16, uint16, uint16).selector);

    setFees@withrevert(e, entry, exit, mgmt, perf);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows changes the fees");
}

// VU-RV-11: a fee change is refused when the entry fee is above its 100 bps ceiling.
rule rvVuSetFeesRefusesAnEntryFeeAboveItsCap(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);

    bool aboveCap = to_mathint(entry) > MAX_ENTRY_FEE_BPS_VU_CVL();

    setFees@withrevert(e, entry, exit, mgmt, perf);
    bool reverted = lastReverted;

    assert(aboveCap => reverted, "no entry fee above its ceiling is ever set");
}

// VU-RV-12: a fee change is refused when the exit fee is above its 100 bps ceiling.
rule rvVuSetFeesRefusesAnExitFeeAboveItsCap(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);

    bool aboveCap = to_mathint(exit) > MAX_EXIT_FEE_BPS_VU_CVL();

    setFees@withrevert(e, entry, exit, mgmt, perf);
    bool reverted = lastReverted;

    assert(aboveCap => reverted, "no exit fee above its ceiling is ever set");
}

// VU-RV-13: a fee change is refused when the management fee is above its 200 bps ceiling.
rule rvVuSetFeesRefusesAManagementFeeAboveItsCap(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);

    bool aboveCap = to_mathint(mgmt) > MAX_MGMT_FEE_BPS_VU_CVL();

    setFees@withrevert(e, entry, exit, mgmt, perf);
    bool reverted = lastReverted;

    assert(aboveCap => reverted, "no management fee above its ceiling is ever set");
}

// VU-RV-14: a fee change is refused when the performance fee is above its 2000 bps ceiling.
rule rvVuSetFeesRefusesAPerformanceFeeAboveItsCap(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);

    bool aboveCap = to_mathint(perf) > MAX_PERF_FEE_BPS_VU_CVL();

    setFees@withrevert(e, entry, exit, mgmt, perf);
    bool reverted = lastReverted;

    assert(aboveCap => reverted, "no performance fee above its ceiling is ever set");
}

// VU-RV-15: a retiming is refused for a caller the governance does not allow at once.
rule rvVuSetEpochTimingRefusesACallerTheGovernanceDoesNotAllow(env e, uint64 cooldown, uint64 epochLength) {
    setupVifiUSDCValidState(e);

    bool notAllowed = !vuGovernanceAllows(e.msg.sender, sig:setEpochTiming(uint64, uint64).selector);

    setEpochTiming@withrevert(e, cooldown, epochLength);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows retimes the epochs");
}

// VU-RV-16: a retiming is refused when the cooldown lies outside one to thirty days.
rule rvVuSetEpochTimingRefusesACooldownOutOfRange(env e, uint64 cooldown, uint64 epochLength) {
    setupVifiUSDCValidState(e);

    bool outOfRange = to_mathint(cooldown) < MIN_EPOCH_PARAM_VU_CVL()
        || to_mathint(cooldown) > MAX_EPOCH_PARAM_VU_CVL();

    setEpochTiming@withrevert(e, cooldown, epochLength);
    bool reverted = lastReverted;

    assert(outOfRange => reverted, "no cooldown outside one to thirty days is ever set");
}

// VU-RV-17: a retiming is refused when the epoch length lies outside one to thirty days.
rule rvVuSetEpochTimingRefusesAnEpochLengthOutOfRange(env e, uint64 cooldown, uint64 epochLength) {
    setupVifiUSDCValidState(e);

    bool outOfRange = to_mathint(epochLength) < MIN_EPOCH_PARAM_VU_CVL()
        || to_mathint(epochLength) > MAX_EPOCH_PARAM_VU_CVL();

    setEpochTiming@withrevert(e, cooldown, epochLength);
    bool reverted = lastReverted;

    assert(outOfRange => reverted, "no epoch length outside one to thirty days is ever set");
}

// VU-RV-18: a retiming is refused when the cooldown is longer than the epoch length.
rule rvVuSetEpochTimingRefusesACooldownLongerThanTheEpoch(env e, uint64 cooldown, uint64 epochLength) {
    setupVifiUSDCValidState(e);

    bool cooldownTooLong = cooldown > epochLength;

    setEpochTiming@withrevert(e, cooldown, epochLength);
    bool reverted = lastReverted;

    assert(cooldownTooLong => reverted, "no cooldown runs past the next cutoff");
}

// VU-RV-19: a redemption request for zero shares is refused.
rule rvVuRequestRedeemRefusesZeroShares(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool noShares = shares == 0;

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(noShares => reverted, "an empty redemption request is never filed");
}

// VU-RV-20: a redemption request is refused for a caller neither the shares' owner nor its operator.
rule rvVuRequestRedeemRefusesACallerNeitherTheOwnerNorItsOperator(env e, uint256 shares, address controller,
    address owner)
{
    setupVifiUSDCValidState(e);

    bool notAuthorized = e.msg.sender != owner && !ghostVuOperators[owner][e.msg.sender];

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(notAuthorized => reverted, "only an owner or its operator requests a redemption of its shares");
}

// VU-RV-21: a redemption claim is refused for a caller neither the user nor their operator.
rule rvVuRedeemRefusesACallerNeitherTheControllerNorItsOperator(env e, uint256 shares, address receiver,
    address controller)
{
    setupVifiUSDCValidState(e);

    bool notAuthorized = e.msg.sender != controller && !ghostVuOperators[controller][e.msg.sender];

    redeem@withrevert(e, shares, receiver, controller);
    bool reverted = lastReverted;

    assert(notAuthorized => reverted, "only a controller or its operator redeems its claim");
}

// VU-RV-22: a withdrawal claim is refused for a caller neither the user nor their operator.
rule rvVuWithdrawRefusesACallerNeitherTheControllerNorItsOperator(env e, uint256 assets, address receiver,
    address controller)
{
    setupVifiUSDCValidState(e);

    bool notAuthorized = e.msg.sender != controller && !ghostVuOperators[controller][e.msg.sender];

    withdraw@withrevert(e, assets, receiver, controller);
    bool reverted = lastReverted;

    assert(notAuthorized => reverted, "only a controller or its operator withdraws its claim");
}

// VU-RV-23: with the oldest unclaimed epoch at the cursor, redeeming over its claimable shares fails.
rule rvVuRedeemRefusesMoreThanTheClaimableShares(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    require(found && controllerEpochAt(e, controller, require_uint256(ghostVuClaimHead256[controller])) == head,
        "SCOPE: the head sits at the claim cursor; VU-RV-25 and VU-ST-09 carry the rest");
    bool aboveClaimable = shares > claimableExt(e, head, controller);

    redeem@withrevert(e, shares, receiver, controller);
    bool reverted = lastReverted;

    assert(aboveClaimable => reverted, "no claim takes more shares than the controller's funded share");
}

// VU-RV-24: a withdrawal is refused when the user's oldest unclaimed epoch owes nothing yet.
rule rvVuWithdrawRefusesAHeadEpochThatOwesNothing(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    bool owesNothing = found && ghostVuEpochObligation256[head] == 0;

    withdraw@withrevert(e, assets, receiver, controller);
    bool reverted = lastReverted;

    assert(owesNothing => reverted, "no withdrawal is paid from an epoch that owes nothing");
}

// VU-RV-25: a redemption is refused when the user has no request left that can pay.
rule rvVuRedeemRefusesAControllerWithNothingToClaim(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    bool nothingToClaim = !found;

    redeem@withrevert(e, shares, receiver, controller);
    bool reverted = lastReverted;

    assert(nothingToClaim => reverted, "a controller with nothing payable cannot redeem");
}

// VU-RV-26: pricing is refused when the settlement epoch is already priced.
rule rvVuFulfillEpochRefusesAnAlreadyPricedSettlementEpoch(env e) {
    setupVifiUSDCValidState(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    bool alreadyPriced = ghostVuEpochFulfilled[settlement];

    fulfillEpoch@withrevert(e);
    bool reverted = lastReverted;

    assert(alreadyPriced => reverted, "an epoch is never priced twice");
}

// VU-RV-27: pricing is refused before the settlement epoch's earliest fulfilment time.
rule rvVuFulfillEpochRefusesBeforeTheSettlementEpochIsEligible(env e) {
    setupVifiUSDCValidState(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    bool tooEarly = to_mathint(e.block.timestamp) < ghostVuEpochEligibleTime64[settlement];

    fulfillEpoch@withrevert(e);
    bool reverted = lastReverted;

    assert(tooEarly => reverted, "no epoch is priced before its cooldown has run");
}

// VU-RV-28: an epoch cannot be priced while an unresponsive yield venue is frozen.
rule rvVuFulfillEpochRefusesWhileAVenueIsFrozen(env e) {
    setupVifiUSDCValidState(e);

    bool frozen = ghostMvCvlAycFrozenHeld256 != 0;

    fulfillEpoch@withrevert(e);
    bool reverted = lastReverted;

    assert(frozen => reverted, "no epoch is priced while a venue is frozen");
}

// VU-RV-30: a deposit of zero assets is refused.
rule rvVuDepositRefusesZeroAssets(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool noAssets = assets == 0;

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(noAssets => reverted, "an empty deposit is never taken");
}

// VU-RV-31: a first deposit into a vault with no shares is refused below one USDC.
rule rvVuDepositRefusesAFirstDepositBelowOneUsdc(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool firstAndSmall = ghostERC20TotalSupply256[_VifiUSDC] == 0 && to_mathint(assets) < MIN_FIRST_DEPOSIT_VU_CVL();

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(firstAndSmall => reverted, "an empty vault opens only with at least one USDC");
}

// VU-RV-32: a deposit fails while an unresponsive yield venue is frozen.
rule rvVuDepositRefusesWhileAVenueIsFrozen(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool frozen = ghostMvCvlAycFrozenHeld256 != 0;

    deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(frozen => reverted, "no deposit is priced while a venue is frozen");
}

// VU-RV-33: a mint of zero shares is refused.
rule rvVuMintRefusesZeroShares(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool noShares = shares == 0;

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(noShares => reverted, "an empty mint is never taken");
}

// VU-RV-34: the redemption preview is refused for every caller and amount, as redemptions settle in epochs.
rule rvVuPreviewRedeemRefusesEveryCall(env e, uint256 shares) {
    setupVifiUSDCValidState(e);

    previewRedeem@withrevert(e, shares);
    bool reverted = lastReverted;

    assert(reverted, "an epoch redemption has no preview");
}

// VU-RV-35: the withdrawal preview is refused for every caller and amount, as withdrawals settle in epochs.
rule rvVuPreviewWithdrawRefusesEveryCall(env e, uint256 assets) {
    setupVifiUSDCValidState(e);

    previewWithdraw@withrevert(e, assets);
    bool reverted = lastReverted;

    assert(reverted, "an epoch withdrawal has no preview");
}

// VU-RV-36: a mint fails while an unresponsive yield venue is frozen.
rule rvVuMintRefusesWhileAVenueIsFrozen(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool frozen = ghostMvCvlAycFrozenHeld256 != 0;

    mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(frozen => reverted, "no mint is priced while a venue is frozen");
}

// VU-RV-39: a first mint is refused unless it charges at least one USDC.
rule rvVuMintRefusesAFirstMintBelowOneUsdc(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool firstMint = ghostERC20TotalSupply256[_VifiUSDC] == 0;

    uint256 assets = mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(firstMint && !reverted => to_mathint(assets) >= MIN_FIRST_DEPOSIT_VU_CVL(),
        "an empty vault opens only with at least one USDC");
}

// VU-RV-40: with the oldest unclaimed epoch at the cursor, withdrawing over its claimable shares fails.
// NOTE: Withdraw's last statement, its delivery, runs as a summary that never reverts or writes, so a refusal holds.
rule rvVuWithdrawRefusesMoreThanTheClaimableShares(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    require(found && controllerEpochAt(e, controller, require_uint256(ghostVuClaimHead256[controller])) == head,
        "SCOPE: head at the claim cursor; VU-ST-09 bounds the rest");
    mathint obligation = ghostVuEpochObligation256[head];
    mathint sharesNeeded = obligation == 0 ? 0
        : (assets * ghostVuEpochSharesRequested256[head] + obligation - 1) / obligation;
    bool aboveClaimable = obligation != 0 && sharesNeeded > to_mathint(claimableExt(e, head, controller));

    withdraw@withrevert(e, assets, receiver, controller);
    bool reverted = lastReverted;

    assert(aboveClaimable => reverted, "no withdrawal takes more shares than the controller's funded share");
}

// VU-RV-41: a redemption of zero shares is refused.
rule rvVuRedeemRefusesZeroShares(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    bool noShares = shares == 0;

    redeem@withrevert(e, shares, receiver, controller);
    bool reverted = lastReverted;

    assert(noShares => reverted, "an empty redemption is never paid");
}

// VU-RV-49: a redemption or withdrawal claim naming the vault as its receiver is refused.
rule rvVuAClaimRefusesTheVaultAsReceiver(env e, bool byShares, uint256 amount, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    bool vaultReceiver = receiver == currentContract;

    if (byShares) {
        redeem@withrevert(e, amount, receiver, controller);
    } else {
        withdraw@withrevert(e, amount, receiver, controller);
    }
    bool reverted = lastReverted;

    assert(vaultReceiver => reverted, "a claim never pays the vault itself");
}

// VU-RV-50: a deposit or a mint naming the vault itself as its receiver is refused.
rule rvVuADepositOrMintRefusesTheVaultAsReceiver(env e, bool byAssets, uint256 amount, address receiver) {
    setupVifiUSDCValidState(e);

    bool vaultReceiver = receiver == currentContract;

    if (byAssets) {
        deposit@withrevert(e, amount, receiver);
    } else {
        mint@withrevert(e, amount, receiver);
    }
    bool reverted = lastReverted;

    assert(vaultReceiver => reverted, "a deposit or a mint never mints to the vault itself");
}

// VU-RV-46: a redemption request naming the zero address as its controller is refused.
rule rvVuRequestRedeemRefusesTheZeroController(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool noController = controller == 0;

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(noController => reverted, "a request no controller can ever claim is never filed");
}
