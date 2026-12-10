// Entry file for the two-run claims, the draw reading one residual per state. Own file: its own draw model.

import "VifiUSDC_two_run_claims.spec";

// Runs the two-run redemption control on the fixed code with the core model's draw reading one residual per state, as
// the core's drawFloat does. It states its rule as written.

// The scene's neighbour models, bound at every setup (the rule's spec's, restated here).
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws (the rule's spec's, restated here).
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// The core model's drawFloat word for word but its dust test, which reads the scene's one impairment residual, the one
// maxDraw reads, as MetaVifi.drawFloat reads _impairmentResidual for both.
override function mvDrawFloatCVL(env e, address core, uint256 amount) returns uint256 {
    if (to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256) {
        revert("ProtocolPaused");
    }
    mathint residual = ghostMvCvlResidual256;
    mathint tolerated = to_mathint(amount) > MV_CVL_MAX_DRAW() && residual <= AYC_ROUNDING_DUST_MV_CVL()
        && to_mathint(amount) <= ghostMvCvlAU256 ? amount - MV_CVL_MAX_DRAW() : 0;
    if (to_mathint(amount) > MV_CVL_MAX_DRAW() && tolerated == 0) {
        revert("DrawExceedsMax");
    }

    mathint float = ghostMvCvlAU256 - amount;
    mathint release = to_mathint(amount) < ghostMvCvlAResU256 ? to_mathint(amount) : ghostMvCvlAResU256;
    mathint reserved = ghostMvCvlAResU256 - release;

    mathint deliverable = amount - tolerated;
    uint256 idle = balanceOfERC20CVL(ghostMvCvlUsdc, core);
    uint256 topUp;
    uint256 friction;
    mathint pulls;
    if (to_mathint(idle) < deliverable) {
        require(idle + topUp >= deliverable,
            "SCOPE: the venue loop returns only once idle USDC covers the amount (AycLib.fund)");
        require(pulls >= 1 && pulls <= deliverable - idle && pulls <= ghostMvCvlAdapterCount256
            && friction <= 2 * pulls,
            "UNSAFE: pull count and cost, unproven past the venue scenes");
    } else {
        require(topUp == 0 && friction == 0,
            "SAFE: binds a zero top up and friction, as no venue is asked");
        require(pulls == 0, "SAFE: no venue is asked, so no pull is counted");
    }
    ghostMvCvlDrawPulls256 = pulls;

    mathint free = float > reserved ? float - reserved : 0;
    mathint absorbed = to_mathint(friction) < free ? to_mathint(friction) : free;
    require(friction - absorbed <= deliverable,
        "ASSERT: the checked subtraction refuses a friction past the amount (MetaVifi.drawFloat)");
    uint256 delivered = require_uint256(deliverable - (friction - absorbed));

    ghostMvCvlAU256 = float - absorbed;
    ghostMvCvlAResU256 = reserved;
    if (topUp != 0) {
        bool minted = mintERC20CVL(ghostMvCvlUsdc, core, topUp);
    }
    safeTransferERC20CVL(ghostMvCvlUsdc, core, e.msg.sender, delivered);
    return delivered;
}

// NOTE: The rule as written, the draw's dust test on one residual per state.
use rule hlVuARedemptionRunAgainFromOneStatePaysTheSame;
