// The vault and its core as their constructors leave them: nothing deposited, owed, lost, frozen or paused.

import "VifiUSDC_solo.spec";
import "VifiUSDC_fixed_core_views_definitions.spec";

// The first epoch is open, no share exists and nobody is owed anything (VifiUSDCStorage's constructor).
function requireNewlyDeployedVault() {
    require(ghostVuEpochIndex64 == 1 && ghostVuSettlementEpoch64 == 1,
        "SCOPE: the constructor opens epoch one and settles from it");
    require(ghostERC20TotalSupply256[_VifiUSDC] == 0 && ghostVuOutstandingObligation256 == 0
        && ghostVuPendingFees256 == 0 && ghostVuHighWaterMark256 == 0,
        "SCOPE: a new vault has no shares, no debts, no fees and no high mark");
}

// The core holds no float, no currency and no venue, and nobody has paused it (MetaVifi's constructor).
function requireNewlyDeployedCore() {
    require(ghostMvCvlAU256 == 0 && ghostMvCvlAResU256 == 0 && ghostMvCvlTU256 == 0 && ghostMvCvlNavRest256 == 0
        && ghostMvCvlResidual256 == 0,
        "SCOPE: a new core has an empty float, no currency's books and no loss");
    require(ghostMvCvlAycTotal256 == 0 && ghostMvCvlAycFrozenHeld256 == 0,
        "SCOPE: a new core lists no venue, so none is frozen");
    require(ghostMvCvlPausedUntil256 == 0 && !ghostVuFvTerminationPending && !ghostVuFvTerminationReverts,
        "SCOPE: a new core is not paused and has no currency to terminate");
}
