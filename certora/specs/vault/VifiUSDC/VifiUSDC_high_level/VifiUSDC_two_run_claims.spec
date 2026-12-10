// From one saved state, while idle USDC covers them, claims pay the same rerun or after another user's. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_two_run_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- high_level ---

// VU-HL-48: while idle USDC covers it, a redemption rerun from one saved state goes through and pays as before.
// NOTE: The control of the two runs above: nothing moves between them. It cuts a claim paid in part by a venue,
// where the core model draws the friction afresh per call.
rule hlVuARedemptionRunAgainFromOneStatePaysTheSame(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt()) >= ghostMvCvlAResU256,
        "SCOPE: the core's idle USDC covers every reservation");
    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt()) >= settlementAssetsExt(e, head, shares),
        "SCOPE: the core's idle USDC covers the claim, so no venue is drawn on");
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 first = redeem@withrevert(e, shares, receiver, controller) at init;
    bool paidFirst = !lastReverted;

    putBackVuTwoRunGhostsCVL();
    uint256 again = redeem@withrevert(e, shares, receiver, controller) at init;
    bool paidAgain = !lastReverted;

    assert(paidAgain == paidFirst && (paidFirst => again == first),
        "a redemption run again from the same state goes through as before and pays the same");
}

// --- reachability ---

// VU-RC-29: while idle USDC covers both claims, a redemption can pay the same after another user's.
// NOTE: The paths the two-run redemption rule reaches past a first claim that moved a persistent ghost. It cuts a
// claim paid in part by a venue, where the core model draws the friction afresh per call.
rule rcVuAnotherControllersRedeemCanFollowAPaidRedeemFromOneState(env e, env eOther, uint256 shares,
    address receiver, address controller, uint256 otherShares, address otherReceiver, address other)
{
    setupVifiUSDCValidState(e);
    setupVifiUSDCValidState(eOther);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(eOther.block.timestamp == e.block.timestamp, "SCOPE: the other claim lands in this claim's block");
    require(other != controller, "SCOPE: the earlier claim is another controller's");
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt()) >= ghostMvCvlAResU256,
        "SCOPE: the core's idle USDC covers every reservation");
    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    uint64 otherHead;
    bool otherFound;
    otherHead, otherFound = peekHeadExt(eOther, other);
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt())
        >= settlementAssetsExt(e, head, shares) + settlementAssetsExt(eOther, otherHead, otherShares),
        "SCOPE: the core's idle USDC covers both claims, so no venue is drawn on");
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 alone = redeem(e, shares, receiver, controller) at init;

    putBackVuTwoRunGhostsCVL();
    redeem(eOther, otherShares, otherReceiver, other) at init;
    uint256 second = redeem(e, shares, receiver, controller);

    satisfy(alone > 0 && second == alone, "a paid redemption leaves the other's claim and mine a path that pays");
}

// VU-RC-30: while idle USDC covers both claims, a withdrawal can pay the same after another user's.
// NOTE: The paths the two-run withdrawal rule reaches past a first claim that moved a persistent ghost. It cuts a
// claim paid in part by a venue, where the core model draws the friction afresh per call.
rule rcVuAnotherControllersWithdrawalCanFollowAPaidWithdrawalFromOneState(env e, env eOther, uint256 assets,
    address receiver, address controller, uint256 otherAssets, address otherReceiver, address other)
{
    setupVifiUSDCValidState(e);
    setupVifiUSDCValidState(eOther);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(eOther.block.timestamp == e.block.timestamp, "SCOPE: the other claim lands in this claim's block");
    require(other != controller, "SCOPE: the earlier claim is another controller's");
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt()) >= ghostMvCvlAResU256,
        "SCOPE: the core's idle USDC covers every reservation");
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt()) >= assets + otherAssets,
        "SCOPE: the core's idle USDC covers both claims, so no venue is drawn on");
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 alone = withdraw(e, assets, receiver, controller) at init;

    putBackVuTwoRunGhostsCVL();
    withdraw(eOther, otherAssets, otherReceiver, other) at init;
    uint256 second = withdraw(e, assets, receiver, controller);

    satisfy(alone > 0 && second == alone, "a paid withdrawal leaves the other's claim and mine a path that pays");
}

// VU-RC-31: while idle USDC covers the claim, a paid redemption can be paid again from one saved state.
// NOTE: The paths the control above reaches past a first claim that moved a persistent ghost. It cuts a claim paid
// in part by a venue, where the core model draws the friction afresh per call.
rule rcVuARedemptionCanRunAgainAfterAPaidOneFromOneState(env e, uint256 shares, address receiver,
    address controller)
{
    setupVifiUSDCValidState(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt()) >= ghostMvCvlAResU256,
        "SCOPE: the core's idle USDC covers every reservation");
    uint64 head;
    bool found;
    head, found = peekHeadExt(e, controller);
    require(balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt()) >= settlementAssetsExt(e, head, shares),
        "SCOPE: the core's idle USDC covers the claim, so no venue is drawn on");
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 first = redeem(e, shares, receiver, controller) at init;

    putBackVuTwoRunGhostsCVL();
    uint256 again = redeem(e, shares, receiver, controller) at init;

    satisfy(first > 0 && again == first, "a paid redemption leaves the same redemption from the same state a path");
}
