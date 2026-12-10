// Entry file for the two-run claims, one residual per draw and mulDiv bracketed. Own file: its own draw model and mulDiv summary.

import "VifiUSDC_two_run_claims.spec";
import "../setup/core/VifiUSDC_two_run_claims_table_definitions.spec";

// Runs the six two-run claims rules on the fixed code: the core model's draw on one residual per state, as drawFloat
// reads it, and each mulDiv one bracketed quotient per operands. It states each rule as written.

// The scene's neighbour models, bound at every setup (the rules' spec's, restated here).
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws (the rules' spec's, restated here).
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

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products, one value per operands
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result = ghostVuMulDivQuotient(numerator, multiplier, denominator, roundingUp);
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}

// NOTE: The control of the two runs, as written, on one residual per state, its mulDiv one quotient per operands.
use rule hlVuARedemptionRunAgainFromOneStatePaysTheSame;

// NOTE: The rule as written, on one residual per state, its mulDiv one quotient per operands.
use rule rcVuAnotherControllersRedeemCanFollowAPaidRedeemFromOneState;

// NOTE: The rule as written, on one residual per state, its mulDiv one quotient per operands.
use rule rcVuAnotherControllersWithdrawalCanFollowAPaidWithdrawalFromOneState;

// NOTE: The control's twin, as written, on one residual per state, its mulDiv one quotient per operands.
use rule rcVuARedemptionCanRunAgainAfterAPaidOneFromOneState;
