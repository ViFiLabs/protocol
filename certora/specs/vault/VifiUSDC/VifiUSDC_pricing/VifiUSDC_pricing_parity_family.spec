// Shares live, no time fee or revaluation, claims from idle USDC; no call dilutes and a deposit can go through. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so each function prices on the NAV read before it.
override function onMarkVifiKeeperCVL(env e) {
}

// --- high_level ---

// VU-HL-50: outside an upgrade, without time fees, revaluation or venue pulls, no call cuts share price over one unit.
// NOTE: With shares outstanding.
// NOTE: Every function is read, deposits, mints and pricing as their own rules read them; diluting is a fall in the
// share price past one unit. A claim runs with its arguments named, so that idle USDC covers what it draws.
// NOTE: Deposit and mint by their own rules, a join not prover-checked.
// PROVED: hlVuADepositNeverDilutesTheStayingHoldersByItsRounding, hlVuAMintNeverDilutesTheStayingHoldersByItsRoundings
rule hlVuNoCallLowersTheStayingHoldersSharePriceByMoreThanOneUnit(env e, method f, calldataarg args, uint256 amount,
    address receiver, address controller)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool inScope = ghostERC20TotalSupply256[_VifiUSDC] != 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;
    mathint before = sharePrice(e);
    uint256 idle = balanceOfERC20CVL(ghostMvCvlUsdc, _VifiUSDC.metaVifiExt());

    if (f.selector == sig:redeem(uint256, address, address).selector) {
        uint64 head;
        bool found;
        head, found = peekHeadExt(e, controller);
        require(idle >= settlementAssetsExt(e, head, amount),
            "SCOPE: the core's idle USDC covers the claim, so no venue is drawn on");
        redeem(e, amount, receiver, controller);
    } else if (f.selector == sig:withdraw(uint256, address, address).selector) {
        require(idle >= amount, "SCOPE: the core's idle USDC covers the claim, so no venue is drawn on");
        withdraw(e, amount, receiver, controller);
    } else {
        f(e, args);
    }

    assert(inScope => sharePrice(e) + 1 >= before, "no call dilutes the holders who stay");
}

// --- reachability ---

// VU-RC-42: with shares live, no time fee and a neutral mark, a deposit can go through.
rule rcVuWithSharesLiveAndNoTimeFeeADepositCanGoThrough(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool inScope = ghostERC20TotalSupply256[_VifiUSDC] != 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;

    uint256 shares = deposit(e, assets, receiver);

    satisfy(inScope && shares > 0, "a deposit goes through with shares live and no time fee");
}
