// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice VARQ - expansion and contraction, the rates, funding lambda, the exit
/// quadratic, and the vpAMM (spec 3.1-3.2); propagates the vFiat proxy ERC-20
/// `Transfer` on the mint/burn it performs (spec 6.3).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using VARQ for CoreStorage` - never `using ... for *`. Bodies land with their tickets.
library VARQ {
    /// @dev 1e18 fixed-point one, and the BPS denominator for the fee split.
    uint256 internal constant WAD = 1e18;
    uint256 internal constant TOTAL_BPS = 10_000;

    /// @notice The expansion primitive (spec 3.1, CM 5.1): USDC in, fee off the
    ///         top, both legs minted at their rates, the minted R swapped
    ///         forward, all resulting fiat to the caller.
    /// @dev Every quantity is 18d. The row, verbatim from CM 5.1:
    ///      fee `Delta_U = Delta^in_U (1 - gamma)`; mint `Delta_R = Delta_U lambda`
    ///      and `Delta_F = Delta_U O_R`; forward swap
    ///      `Delta^swap_F = Y_F Delta_R / (X_R + Delta_R)`; the caller receives
    ///      `Delta_F + Delta^swap_F`. `S_F` grows only by the mint, because the
    ///      swap leg moves fiat from `Y_F` to `W_F` rather than issuing it (I2).
    /// @dev Rounding favors the protocol at every step: the fee ceils, both
    ///      mints floor, and the swap output floors. Less R minted leaves a
    ///      larger buffer; less fiat out is less the caller receives.
    /// @return outF The fiat delivered to the caller, 18d.
    function expansion(DataTypes.CoreStorage storage s, bytes32 ccy, Dollars grossIn) internal returns (Fiat outF) {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        uint256 gross = Dollars.unwrap(grossIn);

        // Requirements: an unpriced currency cannot mint a fiat leg.
        require(vfe.oR != 0, Errors.VARQ__NoRate());

        // Fee first (CM 5.1), ceiled so the protocol never under-collects.
        uint256 fee = (gross * vfe.config.gamma + TOTAL_BPS - 1) / TOTAL_BPS;
        uint256 dU = gross - fee;
        uint256 alpha = (fee * vfe.config.alphaShare) / TOTAL_BPS;

        // The two mints. Delta_R carries the funding split; Delta_F does not,
        // since the fiat leg mints at the oracle rate however lambda resolves.
        uint256 dR = issuance(vfe, dU);
        uint256 dF = fiatMint(dU, vfe.oR);

        // The forward swap: the minted R never leaves the core, it lands in
        // the pool and buys the caller additional fiat (CM 5.0).
        uint256 swapF = vfe.xR + dR == 0 ? 0 : (Fiat.unwrap(vfe.yF) * dR) / (vfe.xR + dR);

        // An entry that mints nothing still books the caller's dollar into
        // escrow. Both legs floor, so a sub-parity rate against a drained pool
        // can land there. Zero in for zero out stays a priced no-op; a non-zero
        // commitment returning nothing does not.
        require(gross == 0 || dF + swapF != 0, Errors.VARQ__ZeroOutput());

        // Effects. Supplies, then the pool, then the buckets and the escrow.
        vfe.sU = vfe.sU + Dollars.wrap(dU);
        vfe.sR = vfe.sR + dR;
        vfe.sF = vfe.sF + Fiat.wrap(dF);
        vfe.xR = vfe.xR + dR;
        vfe.yF = vfe.yF - Fiat.wrap(swapF);
        vfe.qU = vfe.qU + Dollars.wrap(alpha);
        vfe.bU = vfe.bU + Dollars.wrap(fee - alpha);
        vfe.eU = vfe.eU + grossIn;

        // Holdings are deliberately NOT booked here: `wF` and its `wTknF`
        // mirror land at take time, when the caller's positive delta clears
        // through `mint` (spec 5.1). Booking them here would double-count `wF`
        // against that mint and break I2 and I9 at lock close.
        outF = Fiat.wrap(dF + swapF);
    }

    /// @notice The contraction primitive (spec 3.2, CM 5.2): vFiat in, the exit
    ///         split at the quadratic root, the pool leg swapped in reverse, the
    ///         exercise leg redeemed at par, the fee skimmed off the USD out.
    /// @dev Every quantity is 18d. The row, verbatim from CM 5.2: the split
    ///      `Delta^opt_R = x(Delta^exit_F)` (Def. 7, the #23 root); the reverse
    ///      swap `Delta^swap_F = Y_F Delta^opt_R / (X_R - Delta^opt_R)`; the
    ///      redemption `Delta_U = Delta^opt_R` at nominal par (Def. 3); the
    ///      refund `Delta^ref_F = (Delta^exit_F - Delta^swap_F) - Delta^opt_R P_R`;
    ///      and the terminal skim `Delta^out_U = Delta_U (1 - gamma)`. Only the
    ///      exercised fiat leaves supply, never the whole exit: the swap leg
    ///      moves fiat into `Y_F` rather than retiring it (the A.1 erratum).
    /// @dev Rate-neutral by construction (CM Prop. 5): `S_F` and `S_R` fall in
    ///      the ratio `P_R`, so the rate the remaining holders sit at is
    ///      untouched and no funding state moves - the row's `Delta C_U` is 0.
    /// @dev Holdings are not booked here: `wF` unbooks at settle time, when the
    ///      caller's vFiat debt clears through `burn` (spec 5.1). Booking it
    ///      here would double-count against that burn and break I2 and I9.
    /// @dev Rounding favors the protocol at every step: the root floors, the
    ///      swap output floors, the exercised leg floors, and the fee ceils.
    ///      The residual those floors leave is protocol dust, swept to `zF`
    ///      (G-29) rather than refunded; the root's postcondition
    ///      `consumed(x) <= Delta^exit_F` is what makes it non-negative, and a
    ///      mis-solved root underflows here rather than sweeping user fiat.
    /// @return outU The USD owed to the caller after the skim, 18d.
    function contraction(DataTypes.CoreStorage storage s, bytes32 ccy, Fiat exitF) internal returns (Dollars outU) {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        uint256 exit = Fiat.unwrap(exitF);

        // Requirements: nothing is redeemable against an empty redemption
        // supply, and P_R is undefined there.
        require(vfe.sR != 0, Errors.VARQ__NoRedemption());

        // P_R prices the exercise leg and scales the quadratic's root; at zero
        // the root is undefined, exactly as the oracle rate is for an entry.
        uint256 pR = (Fiat.unwrap(vfe.sF) * WAD) / vfe.sR;
        require(pR != 0, Errors.VARQ__NoRate());

        // CM Lemma 2 gives exactly one root in (0, X_R) for any positive exit,
        // and Lemma 3 that it is strictly increasing from x(0) = 0. Integer
        // flooring breaks that near the origin, so the root can come back zero.
        uint256 optR = optimalR(vfe.xR, Fiat.unwrap(vfe.yF), pR, exit);

        // The two legs the split pays for: fiat into the pool for R, then that
        // R exercised at P_R. Both floor, so the consumed total never exceeds
        // the exit and the difference is the dust.
        uint256 swapF = optR == 0 ? 0 : (Fiat.unwrap(vfe.yF) * optR) / (vfe.xR - optR);
        uint256 exercised = (optR * pR) / WAD;

        // G-29 sweeps dust to `zF`, and dust is what flooring left behind. The
        // guard is on what the exit consumed, not on the root: a drained pool
        // or an exit under the smallest priced one floors the root to zero, and
        // a sub-parity P_R can floor both legs even at optR = 1. In every one of
        // those the swept amount would be the whole commitment rather than a
        // residual, which is the rule applied outside its domain. Guarding here
        // is what makes `refundF < exit` hold for every accepted exit.
        require(exit == 0 || swapF + exercised != 0, Errors.VARQ__ZeroOutput());

        uint256 refundF = exit - swapF - exercised;

        // The fee is terminal, on the USD leg, ceiled so the protocol never
        // under-collects (CM Remark 4: the swap and the quadratic are fee-free).
        uint256 fee = (optR * vfe.config.gamma + TOTAL_BPS - 1) / TOTAL_BPS;
        uint256 alpha = (fee * vfe.config.alphaShare) / TOTAL_BPS;

        // Effects. Supplies, then the pool, then the buckets and the escrow.
        vfe.sU = vfe.sU - Dollars.wrap(optR);
        vfe.sR = vfe.sR - optR;
        vfe.sF = vfe.sF - Fiat.wrap(exercised);
        vfe.xR = vfe.xR - optR;
        vfe.yF = vfe.yF + Fiat.wrap(swapF);
        vfe.zF = vfe.zF + Fiat.wrap(refundF);
        vfe.qU = vfe.qU + Dollars.wrap(alpha);
        vfe.bU = vfe.bU + Dollars.wrap(fee - alpha);

        outU = Dollars.wrap(optR - fee);
        vfe.eU = vfe.eU - outU;
    }

    /// @notice The R issued for a post-fee input under the funding rule, its
    ///         budget constraint, and the equilibrium crossing (CM Def. 6,
    ///         I2-I3, Cor. 2).
    /// @dev The active instance is `lambda = FR^n` at `n = 1`, so `lambda = FR`;
    ///      `n` is Curator-set per currency and now has a storage home
    ///      (`VFE.params.fundingN`, #49), but nothing writes it and the general
    ///      form is unimplemented, so only the active instance is served. The
    ///      field is read by whichever ticket lands the curve.
    ///      I1 (same-side coupling) is structural in `lambda = FR`: `FR < 1`
    ///      throttles issuance and grows `C_U`, `FR > 1` subsidizes and spends it.
    ///      I3 (the crossing): the frozen lambda holds only up to
    ///      `Delta^eq_U = (S_F - O_R S_R) / (O_R (lambda - 1))`, the input that
    ///      lands `P_R' = O_R`; there lambda re-evaluates once, to 1, and the
    ///      remainder mints unsubsidized and rate-preserving at equilibrium.
    ///      Both signs split: strengthening at `min(Delta^eq, Delta^cap)`,
    ///      devaluation at `Delta^eq` alone - its throttle grows the purse, so
    ///      no budget is in play. Overshoot through the oracle is therefore
    ///      impossible on either side: for any `dU >= Delta^eq`, `P_R' = O_R`
    ///      in reals. At `n = 1` the quotient collapses to `Delta^eq = S_R`
    ///      exactly (numerator and denominator share the factor `P_R - O_R`),
    ///      which is what the code binds; the general form returns with `n`.
    ///      I2 (budget) binds only the spending direction: with `FR > 1` and
    ///      the purse at or within `epsilon` of empty, issuance is unsubsidized
    ///      outright. Every floor under-mints, and the lambda leg multiplies at
    ///      most `min(dU, S_R)`, so the products stay bounded for any `dU`.
    /// @dev The zero-supply branch is the shared funding rule's genesis case;
    /// `Lifecycle._seedPool` is its first production caller.
    function issuance(DataTypes.VFE storage vfe, uint256 dU) internal view returns (uint256) {
        if (vfe.sR == 0) return dU; // no rate to measure against: lambda = 1
        // Past tau_stale with no accepted print the currency prices unsubsidized
        // (OracleGate spec section 4). The rate is kept; only lambda is clamped.
        if (block.timestamp > uint256(vfe.oRTimestamp) + uint256(vfe.config.gateConfig.tauStale)) return dU;

        // lambda = FR = P_R / O_R, with P_R = S_F / S_R. Both floors shave
        // lambda down, which under-mints R on every branch below.
        uint256 pR = (Fiat.unwrap(vfe.sF) * WAD) / vfe.sR;
        uint256 lambda = (pR * WAD) / vfe.oR;
        if (lambda == WAD) return dU; // at equilibrium already: one leg at par

        // Delta^eq (Cor. 2): exact at n = 1, so the crossing point itself
        // contributes no rounding. Restore the general quotient with `n`.
        uint256 dEq = vfe.sR;

        if (lambda < WAD) {
            // devaluation: the throttle grows C_U, so no budget is in play and
            // the split point is the crossing alone (I3).
            if (dU <= dEq) return (dU * lambda) / WAD;
            return (dEq * lambda) / WAD + (dU - dEq); // remainder at par
        }

        uint256 cU = Dollars.unwrap(vfe.sU) - vfe.sR;
        // the epsilon-floor pause: an empty purse buys nothing (I2)
        if (cU <= (vfe.sR / 1e9)) return dU;

        // strengthening: lambda holds to the earlier of the budget wall
        // C_U / (lambda - 1) and the crossing (I2 wedge I3); past it, par.
        uint256 cap = (cU * WAD) / (lambda - WAD);
        uint256 split = cap < dEq ? cap : dEq;
        if (dU <= split) return (dU * lambda) / WAD;
        return (split * lambda) / WAD + (dU - split);
    }

    /// @notice The fiat mint leg at the oracle rate, floored (CM 5.1).
    /// @dev One arithmetic for both minting sites. `expansion` mints against
    ///      its post-fee `dU`; the P7 airlock passage takes no fee and mints
    ///      against the gross hub amount - the operand differs, the operation
    ///      does not. `mulDiv` rather than `dU * oR / WAD` so a large
    ///      provision against a high-rate currency cannot panic on an
    ///      intermediate the result would have fitted.
    function fiatMint(uint256 dU, uint256 oR) internal pure returns (uint256) {
        return Math.mulDiv(dU, oR, WAD);
    }

    /// @notice Exit-quadratic root (CM Def. 7): the optimal split of exit fiat between the pool
    ///         leg and the exercise leg.
    /// @dev Args `(xR, yF, pR, dF)`, all 18d WAD - the two reserves, the redemption price, and the
    ///      exit fiat. Spec 3.2:
    ///      `((dF + yF + pR*xR) - sqrt((dF + yF + pR*xR)^2 - 4*pR*xR*dF)) / (2*pR)`.
    ///      Rounds DOWN to at most the exact root, so the caller's floored legs sum to at most
    ///      `dF` and its residual subtraction cannot underflow. The chain: `m = pR*xR/1e18`
    ///      floors (safe - the root is nondecreasing in `m`, since `sqrt(disc) >= |a - 2*dF|`);
    ///      the discriminant uses the cancellation-free identity
    ///      `disc = (yF + m - dF)^2 + 4*yF*dF`, exactly `a^2 - 4*m*dF` in integers and
    ///      constructively positive (CM Lemma 2 with no runtime branch); the square root CEILS
    ///      (a larger subtrahend pushes the root down); the final division floors. Underflow in
    ///      `a - s` is impossible: `disc <= a^2` exactly, so `s <= a`. Outside the sane domain
    ///      (inputs near 2^128) checked math reverts; `pR = 0` reverts on the division.
    function optimalR(uint256 xR, uint256 yF, uint256 pR, uint256 dF) internal pure returns (uint256) {
        uint256 m = (pR * xR) / 1e18;
        uint256 a = dF + yF + m;
        uint256 d = yF + m > dF ? yF + m - dF : dF - yF - m;
        uint256 disc = d * d + 4 * yF * dF;
        uint256 s = sqrt(disc);
        if (s * s < disc) s++;
        return ((a - s) * 1e18) / (2 * pR);
    }

    /// @notice Integer square root of `x`, floored: the greatest `r` such that `r * r <= x`.
    /// @dev Babylonian iteration from above: the initial guess `x/2 + 1` bounds `sqrt(x)` for
    ///      `x >= 4` (AM-GM), every iterate stays an upper bound, and the sequence strictly
    ///      decreases until it crosses the floor, at which point the loop exits with the
    ///      previous iterate - the floor. `x < 4` short-circuits (0 -> 0, else 1).
    function sqrt(uint256 x) internal pure returns (uint256 z) {
        if (x < 4) return x == 0 ? 0 : 1;
        z = x;
        uint256 y = x / 2 + 1;
        while (y < z) {
            z = y;
            y = (x / y + y) / 2;
        }
    }
}
