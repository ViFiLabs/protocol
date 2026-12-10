// Sweeps from one saved state: a donation moves only the payout, a replay pays the same, both can complete. Own file: its own definitions.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_two_run_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// --- high_level ---

// SS-HL-47: a claim donation before a sweep moves only what the sweep pays out, never a Guarantor's book.
// NOTE: Two runs from one saved state, the first's persistent ghosts put back before another holder moves claims.
rule hlSsAClaimDonationBeforeASweepMovesOnlyItsPayout(env e, address to0, address to1, address donor, bool onZero,
    uint256 d, address holder)
{
    setupssAMMHookValidState(e);

    address poolManager = _ssAMMHook.poolManager();
    uint256 claimId = require_uint256(to_mathint(onZero ? ghostSsPoolKeyCurrencyZero : ghostSsPoolKeyCurrencyOne));
    require(donor != _ssAMMHook, "SCOPE: the donor is another holder of the claim");
    require(to0 != _ssAMMHook && to1 != _ssAMMHook, "SCOPE: the sweep pays out of the hook");
    saveSsTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 a0;
    uint256 a1;
    a0, a1 = _ssAMMHook.sweep(e, to0, to1);
    mathint r0A = ghostSsReserveZero128;
    mathint r1A = ghostSsReserveOne128;
    mathint sharesA = _ssAMMHook.totalShares(e);
    mathint pendingA = _ssAMMHook.totalPending(e);
    mathint holderA = _ssAMMHook.shares(e, holder);

    putBackSsTwoRunGhostsCVL();
    bool moved = transferERC6909CVL(poolManager, donor, _ssAMMHook, claimId, d);
    uint256 b0;
    uint256 b1;
    b0, b1 = _ssAMMHook.sweep(e, to0, to1) at init;

    assert(to_mathint(b0) == a0 + (onZero ? d : 0) && to_mathint(b1) == a1 + (onZero ? 0 : d)
        && ghostSsReserveZero128 == r0A && ghostSsReserveOne128 == r1A && _ssAMMHook.totalShares(e) == sharesA
        && _ssAMMHook.totalPending(e) == pendingA && _ssAMMHook.shares(e, holder) == holderA,
        "a donated claim is swept out whole and moves no book");
}

// SS-HL-48: a token donation before a sweep moves only what the sweep pays out, never a Guarantor's book.
// NOTE: Two runs from one saved state, the first's persistent ghosts put back before another holder sends tokens.
rule hlSsATokenDonationBeforeASweepMovesOnlyItsPayout(env e, address to0, address to1, address donor, bool onZero,
    uint256 d, address holder)
{
    setupssAMMHookValidState(e);

    address token = onZero ? ghostSsPoolKeyCurrencyZero : ghostSsPoolKeyCurrencyOne;
    require(donor != _ssAMMHook, "SCOPE: the donor is another holder of the token");
    require(to0 != _ssAMMHook && to1 != _ssAMMHook, "SCOPE: the sweep pays out of the hook");
    saveSsTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 a0;
    uint256 a1;
    a0, a1 = _ssAMMHook.sweep(e, to0, to1);
    mathint r0A = ghostSsReserveZero128;
    mathint r1A = ghostSsReserveOne128;
    mathint sharesA = _ssAMMHook.totalShares(e);
    mathint pendingA = _ssAMMHook.totalPending(e);
    mathint holderA = _ssAMMHook.shares(e, holder);

    putBackSsTwoRunGhostsCVL();
    bool moved = transferERC20CVL(token, donor, _ssAMMHook, d);
    uint256 b0;
    uint256 b1;
    b0, b1 = _ssAMMHook.sweep(e, to0, to1) at init;

    assert(to_mathint(b0) == a0 + (onZero ? d : 0) && to_mathint(b1) == a1 + (onZero ? 0 : d)
        && ghostSsReserveZero128 == r0A && ghostSsReserveOne128 == r1A && _ssAMMHook.totalShares(e) == sharesA
        && _ssAMMHook.totalPending(e) == pendingA && _ssAMMHook.shares(e, holder) == holderA,
        "a donated token is swept out whole and moves no book");
}

// SS-HL-49: replayed from one saved state, a sweep pays out exactly the same and leaves identical books.
// NOTE: The control of the two runs above: nothing moves between them, so only a ghost left unrestored could differ.
rule hlSsASweepRunAgainFromOneStatePaysTheSame(env e, address to0, address to1, address holder) {
    setupssAMMHookValidState(e);

    require(to0 != _ssAMMHook && to1 != _ssAMMHook, "SCOPE: the sweep pays out of the hook");
    saveSsTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 a0;
    uint256 a1;
    a0, a1 = _ssAMMHook.sweep(e, to0, to1);
    mathint r0A = ghostSsReserveZero128;
    mathint r1A = ghostSsReserveOne128;
    mathint sharesA = _ssAMMHook.totalShares(e);
    mathint pendingA = _ssAMMHook.totalPending(e);
    mathint holderA = _ssAMMHook.shares(e, holder);

    putBackSsTwoRunGhostsCVL();
    uint256 b0;
    uint256 b1;
    b0, b1 = _ssAMMHook.sweep(e, to0, to1) at init;

    assert(b0 == a0 && b1 == a1
        && ghostSsReserveZero128 == r0A && ghostSsReserveOne128 == r1A && _ssAMMHook.totalShares(e) == sharesA
        && _ssAMMHook.totalPending(e) == pendingA && _ssAMMHook.shares(e, holder) == holderA,
        "a sweep run again from the same state pays the same and moves the same books");
}

// --- reachability ---

// SS-RC-21: after a paying sweep, a claim donation and a sweep from the same saved state can go through.
// NOTE: The paths the two-run claim rule reaches past a first sweep that moved a persistent ghost.
rule rcSsAClaimDonationSweepCanFollowAPayingSweepFromOneState(env e, address to0, address to1, address donor,
    bool onZero, uint256 d)
{
    setupssAMMHookValidState(e);

    address poolManager = _ssAMMHook.poolManager();
    uint256 claimId = require_uint256(to_mathint(onZero ? ghostSsPoolKeyCurrencyZero : ghostSsPoolKeyCurrencyOne));
    require(donor != _ssAMMHook, "SCOPE: the donor is another holder of the claim");
    require(to0 != _ssAMMHook && to1 != _ssAMMHook, "SCOPE: the sweep pays out of the hook");
    saveSsTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 a0;
    uint256 a1;
    a0, a1 = _ssAMMHook.sweep(e, to0, to1);

    putBackSsTwoRunGhostsCVL();
    bool moved = transferERC6909CVL(poolManager, donor, _ssAMMHook, claimId, d);
    uint256 b0;
    uint256 b1;
    b0, b1 = _ssAMMHook.sweep(e, to0, to1) at init;

    satisfy(d > 0 && (a0 > 0 || a1 > 0), "a paying sweep leaves a claim donation and its sweep a path that returns");
}

// SS-RC-22: after a paying sweep, a token donation and a sweep from the same saved state can go through.
// NOTE: The paths the two-run token rule reaches past a first sweep that moved a persistent ghost.
rule rcSsATokenDonationSweepCanFollowAPayingSweepFromOneState(env e, address to0, address to1, address donor,
    bool onZero, uint256 d)
{
    setupssAMMHookValidState(e);

    address token = onZero ? ghostSsPoolKeyCurrencyZero : ghostSsPoolKeyCurrencyOne;
    require(donor != _ssAMMHook, "SCOPE: the donor is another holder of the token");
    require(to0 != _ssAMMHook && to1 != _ssAMMHook, "SCOPE: the sweep pays out of the hook");
    saveSsTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 a0;
    uint256 a1;
    a0, a1 = _ssAMMHook.sweep(e, to0, to1);

    putBackSsTwoRunGhostsCVL();
    bool moved = transferERC20CVL(token, donor, _ssAMMHook, d);
    uint256 b0;
    uint256 b1;
    b0, b1 = _ssAMMHook.sweep(e, to0, to1) at init;

    satisfy(d > 0 && (a0 > 0 || a1 > 0), "a paying sweep leaves a token donation and its sweep a path that returns");
}

// SS-RC-23: after a sweep that pays out, the same sweep from the same saved state can still go through.
// NOTE: The paths the control above reaches past a first sweep that moved a persistent ghost.
rule rcSsASweepCanRunAgainAfterAPayingSweepFromOneState(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    require(to0 != _ssAMMHook && to1 != _ssAMMHook, "SCOPE: the sweep pays out of the hook");
    saveSsTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 a0;
    uint256 a1;
    a0, a1 = _ssAMMHook.sweep(e, to0, to1);

    putBackSsTwoRunGhostsCVL();
    uint256 b0;
    uint256 b1;
    b0, b1 = _ssAMMHook.sweep(e, to0, to1) at init;

    satisfy(a0 > 0 || a1 > 0, "a paying sweep leaves the same sweep from the same state a path that returns");
}
