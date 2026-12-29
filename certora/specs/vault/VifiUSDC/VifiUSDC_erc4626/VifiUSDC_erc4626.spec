// The ERC-4626 face: limits at zero under a pause, deposits and mints moving exact amounts, conversions, payouts. Own file: by topic only.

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

// ERC4626-01: while the protocol pause holds, the vault reports that no assets can be deposited.
// "MUST return a limited value if receiver is subject to some deposit limit."
rule maxDepositIsZeroWhileTheProtocolIsPaused(env e, address receiver) {
    setupVifiUSDCValidState(e);

    bool paused = to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256;

    uint256 limit = maxDeposit(e, receiver);

    assert(paused => limit == 0, "no deposit is offered while the protocol is paused");
}

// ERC4626-02: while the protocol pause holds, the vault reports that no shares can be minted.
// "MUST return a limited value if receiver is subject to some mint limit."
rule maxMintIsZeroWhileTheProtocolIsPaused(env e, address receiver) {
    setupVifiUSDCValidState(e);

    bool paused = to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256;

    uint256 limit = maxMint(e, receiver);

    assert(paused => limit == 0, "no mint is offered while the protocol is paused");
}

// ERC4626-03: while the protocol pause holds, the vault reports that no assets can be withdrawn.
// "MUST return a limited value if owner is subject to some withdrawal limit or timelock."
rule maxWithdrawIsZeroWhileTheProtocolIsPaused(env e, address controller) {
    setupVifiUSDCValidState(e);

    bool paused = to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256;

    uint256 limit = maxWithdraw(e, controller);

    assert(paused => limit == 0, "no withdrawal is offered while the protocol is paused");
}

// ERC4626-04: while the protocol pause holds, the vault reports that no shares can be redeemed.
// "MUST return a limited value if owner is subject to some withdrawal limit or timelock."
rule maxRedeemIsZeroWhileTheProtocolIsPaused(env e, address controller) {
    setupVifiUSDCValidState(e);

    bool paused = to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256;

    uint256 limit = maxRedeem(e, controller);

    assert(paused => limit == 0, "no redemption is offered while the protocol is paused");
}

// ERC4626-05: reading the withdrawal limit never fails.
// "MUST NOT revert."
rule maxWithdrawNeverReverts(env e, address controller) {
    setupVifiUSDCValidState(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    requireInvariant listedEpochHoldsABatch(e);

    maxWithdraw@withrevert(e, controller);

    assert(!lastReverted, "the withdrawal limit is always readable");
}

// ERC4626-06: reading the redemption limit never fails.
// "MUST NOT revert."
rule maxRedeemNeverReverts(env e, address controller) {
    setupVifiUSDCValidState(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    requireInvariant listedEpochHoldsABatch(e);

    maxRedeem@withrevert(e, controller);

    assert(!lastReverted, "the redemption limit is always readable");
}

// ERC4626-07: a deposit credits the receiver with exactly the shares it reports.
// "Deposit `assets` underlying tokens and send the corresponding number of vault shares (`shares`) to `receiver`."
rule depositSendsTheReturnedSharesToTheReceiver(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    mathint sharesBefore = ghostERC20Balances128[_VifiUSDC][receiver];

    uint256 shares = deposit(e, assets, receiver);

    assert(ghostERC20Balances128[_VifiUSDC][receiver] - sharesBefore == to_mathint(shares),
        "the receiver gets exactly the shares the deposit reports");
}

// ERC4626-08: a deposit takes exactly the deposited assets from the caller.
// "Deposit `assets` underlying tokens and send the corresponding number of vault shares (`shares`) to `receiver`."
rule depositTakesExactlyTheAssetsFromTheCaller(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    address usdc = _VifiUSDC.asset();
    require(e.msg.sender != _VifiUSDC.metaVifiExt(),
        "SCOPE: the caller is read apart from the core the deposit forwards the USDC to");

    mathint heldBefore = ghostERC20Balances128[usdc][e.msg.sender];

    deposit(e, assets, receiver);

    assert(heldBefore - ghostERC20Balances128[usdc][e.msg.sender] == to_mathint(assets),
        "the depositor pays exactly the assets it deposits");
}

// ERC4626-09: a mint credits the receiver with exactly the shares asked.
// "Mints exactly `shares` vault shares to `receiver` in exchange for `assets` underlying tokens."
rule mintSendsExactlyTheSharesToTheReceiver(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    mathint sharesBefore = ghostERC20Balances128[_VifiUSDC][receiver];

    mint(e, shares, receiver);

    assert(ghostERC20Balances128[_VifiUSDC][receiver] - sharesBefore == to_mathint(shares),
        "the receiver gets exactly the shares it minted");
}

// ERC4626-10: a mint takes exactly the assets it reports from the caller.
// "Mints exactly `shares` vault shares to `receiver` in exchange for `assets` underlying tokens."
rule mintTakesTheReturnedAssetsFromTheCaller(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    address usdc = _VifiUSDC.asset();
    require(e.msg.sender != _VifiUSDC.metaVifiExt(),
        "SCOPE: the caller is read apart from the core the mint forwards the USDC to");

    mathint heldBefore = ghostERC20Balances128[usdc][e.msg.sender];

    uint256 assets = mint(e, shares, receiver);

    assert(heldBefore - ghostERC20Balances128[usdc][e.msg.sender] == to_mathint(assets),
        "the minter pays exactly the assets the mint reports");
}

// ERC4626-11: the share conversion does not depend on who asks.
// "MUST NOT show any variations depending on the caller."
rule convertToSharesIsCallerAgnostic(env e, env eOther, uint256 assets) {
    setupVifiUSDCValidState(e);
    require(eOther.block.timestamp == e.block.timestamp && eOther.block.number == e.block.number
        && eOther.msg.value == 0, "SAFE: the two calls differ only in their caller");

    uint256 asked = convertToShares(e, assets);
    uint256 askedByOther = convertToShares(eOther, assets);

    assert(asked == askedByOther, "every caller is quoted the same shares");
}

// ERC4626-12: the asset conversion does not depend on who asks.
// "MUST NOT show any variations depending on the caller."
rule convertToAssetsIsCallerAgnostic(env e, env eOther, uint256 shares) {
    setupVifiUSDCValidState(e);
    require(eOther.block.timestamp == e.block.timestamp && eOther.block.number == e.block.number
        && eOther.msg.value == 0, "SAFE: the two calls differ only in their caller");

    uint256 asked = convertToAssets(e, shares);
    uint256 askedByOther = convertToAssets(eOther, shares);

    assert(asked == askedByOther, "every caller is quoted the same assets");
}

// ERC4626-13: a redemption pays its receiver the reported assets, less at most 10 smallest USDC units.
// "Burns exactly shares from owner and sends assets of underlying tokens to receiver."
rule redeemPaysTheReceiverTheAssetsLessAtMostTheFriction(env e, uint256 shares, address receiver,
    address controller)
{
    setupVifiUSDCValidState(e);
    address usdc = _VifiUSDC.asset();
    require(receiver != _VifiUSDC.metaVifiExt(),
        "SCOPE: the receiver is read apart from the core the payout is drawn from");

    mathint receivedBefore = ghostERC20Balances128[usdc][receiver];

    uint256 assets = redeem(e, shares, receiver, controller);

    assert(ghostERC20Balances128[usdc][receiver] - receivedBefore >= assets - MAX_CLAIM_FRICTION_VU_CVL(),
        "a claimant loses at most ten units to venue rounding");
}

// ERC4626-14: a withdrawal pays its receiver the asked assets, less at most 10 smallest USDC units.
// "Burns shares from owner and sends exactly assets of underlying tokens to receiver."
rule withdrawPaysTheReceiverTheAssetsLessAtMostTheFriction(env e, uint256 assets, address receiver,
    address controller)
{
    setupVifiUSDCValidState(e);
    address usdc = _VifiUSDC.asset();
    require(receiver != _VifiUSDC.metaVifiExt(),
        "SCOPE: the receiver is read apart from the core the payout is drawn from");

    mathint receivedBefore = ghostERC20Balances128[usdc][receiver];

    withdraw(e, assets, receiver, controller);

    assert(ghostERC20Balances128[usdc][receiver] - receivedBefore >= assets - MAX_CLAIM_FRICTION_VU_CVL(),
        "a withdrawal loses at most ten units to venue rounding");
}

// ERC4626-25: while a request can pay, the redemption limit never passes what the next redemption accepts.
// "MUST NOT be higher than the actual maximum that would be accepted (it should underestimate if necessary)."
rule maxRedeemNeverPassesWhatTheClaimAccepts(env e, address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint available = claimableExt(e, ep, controller);

    mathint limit = maxRedeem(e, controller);

    assert(found => limit <= available, "the reported limit fits within what the claim takes");
}

// ERC4626-22: while a request can pay, the withdrawal limit never passes what the next withdrawal accepts.
// "MUST NOT be higher than the actual maximum that would be accepted (it should underestimate if necessary)."
rule maxWithdrawNeverPassesWhatTheClaimAccepts(env e, address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint available = claimableExt(e, ep, controller);

    mathint limit = maxWithdraw(e, controller);

    assert(found => limit * ghostVuEpochSharesRequested256[ep] <= available * ghostVuEpochObligation256[ep],
        "the reported limit fits within what the claim takes");
}
