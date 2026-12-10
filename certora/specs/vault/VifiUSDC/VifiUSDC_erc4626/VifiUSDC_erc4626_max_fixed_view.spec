// The deposit and mint limits read zero while deposits are closed and unbounded while they are open. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_fixed_core_views_definitions.spec";

// The deposit and mint limits restated for the fixed code: the core answers vaultLiquidity as the fixed view does, so
// a residual of at most the dust is no loss awaiting its mark, and the termination gate the fix adds closes deposits.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SAFE: the fix's termination gate, its answer and its revert free ghosts (MetaVifi.terminationPending)
override function vuCoreTerminationPendingCVL() returns bool {
    return vuFvTerminationPendingCVL();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The fixed core's vaultLiquidity in place of the model's audited one: a residual of at most the dust is priced as
// none and leaves the loss marked (MetaVifi.vaultLiquidity).
override function mvVaultLiquidityCVL() returns (uint256, uint256, bool) {
    mathint priced = VU_FV_LOSS_UNMARKED() ? ghostMvCvlResidual256 : 0;
    mathint payableFloat = priced >= ghostMvCvlAU256 ? 0 : ghostMvCvlAU256 - priced;
    mathint backing = payableFloat < ghostMvCvlAResU256 ? payableFloat : ghostMvCvlAResU256;
    return (require_uint256(ghostMvCvlAResU256), require_uint256(backing), !VU_FV_LOSS_UNMARKED());
}

// --- erc4626 ---

// ERC4626-16a: a frozen venue, an unmarked loss above the dust, a pending termination or no price closes deposits.
// "MUST return a limited value if receiver is subject to some deposit limit."
rule maxDepositIsZeroWhileDepositsAreClosedOnTheFixedViews(env e, address receiver) {
    setupVifiUSDCValidState(e);

    bool frozen = ghostMvCvlAycFrozenHeld256 > 0;
    bool lossUnmarked = VU_FV_LOSS_UNMARKED();
    bool terminationPending = ghostVuFvTerminationPending;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint holdersNav = liveNav(e);
    bool priceUndefined = ghostERC20TotalSupply256[_VifiUSDC] != 0 ? holdersNav == 0 : MV_CVL_NAV_WAD() < senior;

    uint256 limit = maxDeposit(e, receiver);

    assert(frozen || lossUnmarked || terminationPending || priceUndefined => limit == 0,
        "no deposit is offered while deposits are closed");
}

// ERC4626-17a: a frozen venue, an unmarked loss above the dust, a pending termination or no price closes mints.
// "MUST return a limited value if receiver is subject to some mint limit."
rule maxMintIsZeroWhileDepositsAreClosedOnTheFixedViews(env e, address receiver) {
    setupVifiUSDCValidState(e);

    bool frozen = ghostMvCvlAycFrozenHeld256 > 0;
    bool lossUnmarked = VU_FV_LOSS_UNMARKED();
    bool terminationPending = ghostVuFvTerminationPending;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint holdersNav = liveNav(e);
    bool priceUndefined = ghostERC20TotalSupply256[_VifiUSDC] != 0 ? holdersNav == 0 : MV_CVL_NAV_WAD() < senior;

    uint256 limit = maxMint(e, receiver);

    assert(frozen || lossUnmarked || terminationPending || priceUndefined => limit == 0,
        "no mint is offered while deposits are closed");
}

// ERC4626-20a: while deposits are open and no termination is pending, the deposit limit is unbounded.
// "MUST return 2 ** 256 - 1 if there is no limit on the maximum amount of assets that may be deposited."
rule maxDepositIsUnboundedWhileDepositsAreOpenOnTheFixedViews(env e, address receiver) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);
    bool frozen = ghostMvCvlAycFrozenHeld256 > 0;
    bool lossUnmarked = VU_FV_LOSS_UNMARKED();
    bool terminationPending = ghostVuFvTerminationPending;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint holdersNav = liveNav(e);
    bool priceUndefined = ghostERC20TotalSupply256[_VifiUSDC] != 0 ? holdersNav == 0 : MV_CVL_NAV_WAD() < senior;

    uint256 limit = maxDeposit(e, receiver);

    assert(!paused && !frozen && !lossUnmarked && !terminationPending && !priceUndefined => limit == max_uint256,
        "an open vault offers deposits without any limit");
}

// ERC4626-21a: while deposits are open and no termination is pending, the mint limit is unbounded.
// "MUST return 2 ** 256 - 1 if there is no limit on the maximum amount of shares that may be minted."
rule maxMintIsUnboundedWhileDepositsAreOpenOnTheFixedViews(env e, address receiver) {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);
    bool frozen = ghostMvCvlAycFrozenHeld256 > 0;
    bool lossUnmarked = VU_FV_LOSS_UNMARKED();
    bool terminationPending = ghostVuFvTerminationPending;
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint holdersNav = liveNav(e);
    bool priceUndefined = ghostERC20TotalSupply256[_VifiUSDC] != 0 ? holdersNav == 0 : MV_CVL_NAV_WAD() < senior;

    uint256 limit = maxMint(e, receiver);

    assert(!paused && !frozen && !lossUnmarked && !terminationPending && !priceUndefined => limit == max_uint256,
        "an open vault offers mints without any limit");
}
