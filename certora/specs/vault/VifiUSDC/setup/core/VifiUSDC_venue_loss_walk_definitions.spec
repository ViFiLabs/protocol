// The steps of a walk from a new deployment to a venue loss nobody has marked: the clock, the placing and the loss.

import "VifiUSDC_solo.spec";
import "VifiUSDC_new_deployment_definitions.spec";

// The rest of a new vault: its first epoch's clock, no fee set yet and no request queued (VifiUSDCStorage's
// constructor), with the epoch length and cooldown of the client's config.toml, fourteen and seven days.
function requireNewVaultClockAndEmptyQueue(address user) {
    require(ghostVuEpochLength64 == 1209600 && ghostVuCooldown64 == 604800,
        "SCOPE: the example uses the deployed epoch length and cooldown");
    require(ghostVuEpochCutoffTime64[1] == ghostVuLastFeeAccrual64 + ghostVuEpochLength64
        && ghostVuEpochEligibleTime64[1] == ghostVuEpochCutoffTime64[1] + ghostVuCooldown64,
        "SCOPE: the constructor opens epoch one at the deploy time");
    require(ghostVuEntryFeeBps16 == 0 && ghostVuExitFeeBps16 == 0 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0 && ghostVuEpochExitFeeBps16[1] == 0 && ghostVuFeeDustWad256 == 0,
        "SCOPE: a new vault charges no fee until governance sets one");
    require(ghostVuControllerEpochsLength[user] == 0 && ghostVuClaimHead256[user] == 0,
        "SCOPE: nobody has asked a new vault for a redemption");
}

// Governance places idle USDC in a venue that takes it whole: the cash moves, the float and the NAV stay
// (MetaVifi.deployIdle).
function placeFloatInVenueCVL(address venue, uint256 amount) {
    address core = _VifiUSDC.metaVifiExt();
    require(venue != 0 && venue != core && venue != _VifiUSDC && venue != ghostMvCvlUsdc,
        "SCOPE: the venue is a contract of its own");
    safeTransferERC20CVL(ghostMvCvlUsdc, core, venue, amount);
    ghostMvCvlAycTotal256 = ghostMvCvlAycTotal256 + amount;
}

// The venue's value falls and nobody marks it: what the core owes stays, what it holds falls by the loss, so the
// unbooked loss rises by as much (WaterfallLib._residualAgainst).
function loseVenueValueCVL(uint256 loss) {
    require(to_mathint(loss) <= ghostMvCvlAycTotal256, "SCOPE: a venue loses at most what it holds");
    ghostMvCvlAycTotal256 = ghostMvCvlAycTotal256 - loss;
    ghostMvCvlResidual256 = ghostMvCvlResidual256 + loss;
}
