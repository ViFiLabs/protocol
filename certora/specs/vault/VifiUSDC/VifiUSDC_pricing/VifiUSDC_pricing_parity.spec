// Deposits and mints round-trip each other, and a deposit replays alike from one saved state. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_two_run_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so each function prices on the NAV read before it.
override function onMarkVifiKeeperCVL(env e) {
}

// VU-HL-45: minting the shares a deposit of some assets gives costs at most those assets.
// NOTE: Both calls from one saved state, the first's persistent ghosts put back; the mark books nothing: one NAV.
rule hlVuMintingADepositsSharesCostsAtMostTheDeposit(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 shares = deposit(e, assets, receiver);
    putBackVuTwoRunGhostsCVL();
    uint256 cost = mint(e, shares, receiver) at init;

    assert(cost <= assets, "minting a deposit's shares costs no more than the deposit");
}

// VU-HL-46: depositing what a mint of some shares costs gives at least those shares.
// NOTE: Both calls from one saved state, the first's persistent ghosts put back; the mark books nothing: one NAV.
rule hlVuDepositingAMintsCostGivesAtLeastItsShares(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 cost = mint(e, shares, receiver);
    putBackVuTwoRunGhostsCVL();
    uint256 got = deposit(e, cost, receiver) at init;

    assert(got >= shares, "depositing a mint's cost buys no fewer shares than the mint");
}

// VU-HL-49: two runs of a deposit from one state mint exactly the same shares.
// NOTE: The control of the parity rules' two runs: nothing moves between them, so only an unrestored ghost differs.
rule hlVuADepositRunAgainFromOneStateMintsTheSame(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 first = deposit(e, assets, receiver);
    putBackVuTwoRunGhostsCVL();
    uint256 again = deposit(e, assets, receiver) at init;

    assert(again == first, "a deposit run again from the same state mints the same shares");
}

// --- reachability ---

// VU-RC-32: after a deposit, minting the same shares from the same saved state can succeed.
// NOTE: The paths the deposit and mint parity rule reaches past a first call that moved a persistent ghost.
rule rcVuAMintOfADepositsSharesCanFollowItFromOneState(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 shares = deposit(e, assets, receiver);
    putBackVuTwoRunGhostsCVL();
    uint256 cost = mint(e, shares, receiver) at init;

    satisfy(shares > 0, "a deposit that mints shares leaves the mint of those shares a path that returns");
}

// VU-RC-33: after a mint, depositing what it charged from the same saved state can succeed.
// NOTE: The paths the mint and deposit parity rule reaches past a first call that moved a persistent ghost.
rule rcVuADepositOfAMintsCostCanFollowItFromOneState(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 cost = mint(e, shares, receiver);
    putBackVuTwoRunGhostsCVL();
    uint256 got = deposit(e, cost, receiver) at init;

    satisfy(cost > 0, "a mint that charges assets leaves the deposit of that charge a path that returns");
}

// VU-RC-34: once a deposit has minted shares, replaying it from the saved state can still succeed.
// NOTE: The paths the control above reaches past a first call that moved a persistent ghost.
rule rcVuADepositCanRunAgainAfterOneThatMintsFromOneState(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    saveVuTwoRunGhostsCVL();
    storage init = lastStorage;

    uint256 first = deposit(e, assets, receiver);
    putBackVuTwoRunGhostsCVL();
    uint256 again = deposit(e, assets, receiver) at init;

    satisfy(first > 0, "a deposit that mints shares leaves the same deposit from the same state a path that returns");
}
