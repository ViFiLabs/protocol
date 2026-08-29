// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Computes booked NAV and enforces the valuation identities that must
/// hold whenever ViFiCore closes a mutation session.
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using Valuations for CoreStorage` - never `using ... for *`. I1-I5 and the
/// currently enumerable I9 leaf are live; I6-I8 and I10 remain explicitly
/// deferred to the operation and storage tickets documented below.
library Valuations {
    uint256 internal constant WAD = 1e18;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      NAV Valuation                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Returns D = S_F / S_R + Y_F / X_R in WAD scale, flooring
    /// each ratio independently and returning zero for an empty supply.
    function denominator(DataTypes.VFE storage vfe) internal view returns (uint256 d) {
        uint256 sR = vfe.sR;
        if (sR == 0) return 0;

        (d,) = _denominatorAndRho(vfe, sR, vfe.xR);
    }

    /// @dev Computes D and rho from one snapshot; callers establish a nonzero
    /// S_R, and both ratios floor independently. An empty pool takes rho's zero
    /// continuation: `Y_F / X_R` tends to nothing as the pool drains, so D
    /// collapses to P_R. Every reader reaches that boundary through this one
    /// expression, where three hand-derivations once disagreed by two units.
    function _denominatorAndRho(DataTypes.VFE storage vfe, uint256 sR, uint256 xR)
        private
        view
        returns (uint256 d, uint256 rho)
    {
        uint256 pR = Math.mulDiv(Fiat.unwrap(vfe.sF), WAD, sR);
        rho = xR == 0 ? 0 : Math.mulDiv(Fiat.unwrap(vfe.yF), WAD, xR);
        d = pR + rho;
    }

    /// @dev Marks the four NAV_LP reserve legs independently; W_F is excluded
    /// as a senior fiat claim and added separately by I5.
    function _markedReserves(DataTypes.VFE storage vfe, uint256 d, uint256 rho) private view returns (uint256 marked) {
        marked = Math.mulDiv(vfe.xR, rho, d) + Math.mulDiv(Fiat.unwrap(vfe.yF), WAD, d)
            + Math.mulDiv(Fiat.unwrap(vfe.zF), WAD, d) + Math.mulDiv(vfe.zR, rho, d);
    }

    /// @dev Returns the seven booked Vault-claim terms for one VFE. Every
    /// division floors; B_U, V_F(W_F), and T_U are senior claims
    /// and deliberately absent. A terminated VFE with no redemption supply
    /// retains only its three USD bucket terms.
    function navLP(DataTypes.VFE storage vfe) internal view returns (Dollars result) {
        uint256 sR = vfe.sR;
        // S_R's 18d R units are redeemable at par within S_U, so C_U subtracts
        // them one-for-one in USD terms (core-maths section 7).
        Dollars redeemableAtPar = Dollars.wrap(sR);
        result = vfe.qU + (vfe.sU - redeemableAtPar) + vfe.hU;
        if (sR == 0) return result;

        // A live supply priced against a zero denominator has no NAV. Reverting
        // matches I5 at the same boundary; returning the USD buckets alone
        // would hand the vault a price silently missing its reserve legs.
        (uint256 d, uint256 rho) = _denominatorAndRho(vfe, sR, vfe.xR);
        if (d == 0) revert Errors.VFC__NavDenominatorZero(sR);

        result = result + Dollars.wrap(_markedReserves(vfe, d, rho));
    }

    /// @dev Returns singleton float plus every registered VFE's booked NAV_LP;
    /// adapter and live token balances are excluded because NAV is ledger-based.
    function nav(DataTypes.CoreStorage storage s) internal view returns (Dollars result) {
        result = s.aU;
        uint256 len = s.currencyIds.length;
        for (uint256 i = 0; i < len; i++) {
            result = result + navLP(s.vfes[s.currencyIds[i]]);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Invariant Checks                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Rejects a touched currency unless every measurable standing
    /// identity holds at lock close. Evaluates I1 through I5 in dependency
    /// order, then I9. All sums use
    /// Solidity checked arithmetic: an overflow is itself a broken ledger and
    /// intentionally panics rather than reporting a fabricated operand. I5 may
    /// rely on the successful I2 and I3 checks immediately before it. I9 reads
    /// the running `xSynF` aggregate because wrapper books are not enumerable;
    /// I10 waits for the proxy in #53.
    function check(DataTypes.CoreStorage storage s, bytes32 ccy) internal view {
        DataTypes.VFE storage vfe = s.vfes[ccy];

        uint256 eU = Dollars.unwrap(vfe.eU);
        uint256 escrowSum =
            Dollars.unwrap(vfe.sU) + Dollars.unwrap(vfe.qU) + Dollars.unwrap(vfe.bU) + Dollars.unwrap(vfe.hU);
        if (eU != escrowSum) revert Errors.VFC__I1EscrowMismatch(ccy, eU, escrowSum);

        uint256 sF = Fiat.unwrap(vfe.sF);
        uint256 fiatSum = Fiat.unwrap(vfe.wF) + Fiat.unwrap(vfe.yF) + Fiat.unwrap(vfe.zF);
        if (sF != fiatSum) revert Errors.VFC__I2FiatConservation(ccy, sF, fiatSum);

        uint256 sR = vfe.sR;
        uint256 redemptionSum = vfe.xR + vfe.zR;
        if (sR != redemptionSum) revert Errors.VFC__I3RedemptionLocation(ccy, sR, redemptionSum);

        // S_R's 18d R units are redeemable at par within S_U, so the
        // denomination crossing is deliberate (core-maths section 7).
        Dollars redeemableAtPar = Dollars.wrap(sR);
        if (!(vfe.sU >= redeemableAtPar)) {
            revert Errors.VFC__I4HeadroomNegative(ccy, Dollars.unwrap(vfe.sU), sR);
        }

        _checkRedemptionCoverage(vfe, ccy, sR);

        // I9, the modality checksum (CM 5.7): circulating fiat splits into the
        // tokenized leaf and the book-entry leaf, `W_F = W^tkn_F + sum_w
        // X^syn_F(w)`. The second term is the running aggregate, since `books`
        // is not enumerable; a swap moves value between the two leaves and
        // must leave the total still.
        uint256 wF = Fiat.unwrap(vfe.wF);
        uint256 leaves = Fiat.unwrap(vfe.wTknF) + Fiat.unwrap(vfe.xSynF);
        if (wF != leaves) revert Errors.VFC__I9ModalityChecksum(ccy, wF, leaves);
    }

    /// @dev Enforces I5 within its derived fixed-point rounding band. A zero
    /// S_R has no valuation denominator, so the prior
    /// I2/I3 checks reduce I5 to a raw emptiness proof: S_F == 0 proves all
    /// three fiat legs are zero, while I3 proves both R legs are zero. A live
    /// S_R requires a WAD-representable denominator.
    function _checkRedemptionCoverage(DataTypes.VFE storage vfe, bytes32 ccy, uint256 sR) private view {
        if (sR == 0) {
            // I2 has already proved sF is the sum of the three fiat legs, and
            // I3 proved both R legs are zero. With no denominator, sF is the
            // diagnostic checksum: all five raw coverage legs must be empty.
            // Consequently, #54 must unwind fiat before S_R reaches zero;
            // otherwise claimLocked correctly rejects that resting state.
            uint256 fiatLegs = Fiat.unwrap(vfe.sF);
            if (fiatLegs != 0) revert Errors.VFC__I5CoverageDrift(ccy, fiatLegs, 0, 0);
            return;
        }

        // The empty pool reaches this path too, and its drift can now stand up
        // to two units higher: the deleted branch took one floor over the fiat
        // sum where the marked sum below takes three separate floors. That is
        // well inside the band, and it is the rounding the live pool has always
        // used.
        (uint256 d, uint256 rho) = _denominatorAndRho(vfe, sR, vfe.xR);
        if (d == 0) revert Errors.VFC__I5CoverageDrift(ccy, 0, sR, 0);

        uint256 marked = _markedReserves(vfe, d, rho) + Math.mulDiv(Fiat.unwrap(vfe.wF), WAD, d);
        uint256 tolerance = _coverageTolerance(sR, d);
        uint256 drift = marked > sR ? marked - sR : sR - marked;
        if (drift > tolerance) revert Errors.VFC__I5CoverageDrift(ccy, marked, sR, tolerance);
    }

    /// @dev Bounds I5's integer drift by ceil(S_R / D) + 6.
    ///
    /// The band is small because I2 and I3 have already passed when this runs,
    /// and together they collapse the marked sum to an identity. Substituting
    /// S_F = W_F + Y_F + Z_F and S_R = X_R + Z_R gives
    /// `marked = (S_R * rho + S_F * WAD) / D`, and since `P_R = S_F * WAD / S_R`
    /// and `D = P_R + rho`, that is `S_R * (P_R + rho) / (P_R + rho) = S_R`
    /// exactly in reals. D therefore cancels: its quantization error cannot
    /// move the result, because D divides a numerator D helped build.
    ///
    /// What survives is only what does not cancel: `ceil(S_R / D)` for the
    /// floored P_R and rho reaching the marks, and 6 for the individual
    /// mulDiv floors in the sum.
    ///
    /// An earlier form added `ceil(2 * S_F * WAD / D^2)` for D's sensitivity.
    /// That term is the one the cancellation above removes, and it is not
    /// harmless slack: it scales as D^-2 against this band's D^-1, so at a
    /// small P_R + rho it exceeds the real band by orders of magnitude and
    /// would admit a genuine coverage break.
    function _coverageTolerance(uint256 sR, uint256 d) private pure returns (uint256) {
        return Math.ceilDiv(sR, d) + 6;
    }

    /// @dev Once-per-close global checkpoint, including empty touched sets.
    /// I7 remains blocked until #42 supplies the adapter registry,
    /// valuation interface, and settlement-asset binding. The seam is called
    /// unconditionally now so float-only mutations cannot bypass it later.
    ///
    /// For #81, the relationship this seam will assert: the V_F and V_R marks
    /// sit inside M_U, reached as NAV_LP -> the Vault claim -> M_U
    /// (CM Prop. 8/9). M_U is the protocol's total claimable USD, so it is a
    /// global sum over currencies and cannot be asserted per touched currency
    /// the way I1-I5 are - which is why it belongs here rather than in `check`.
    function checkGlobal(DataTypes.CoreStorage storage) internal view {}

    /// @notice Asserts I6: a removal left the pool holding its service reserve.
    /// @dev The bound is CM Def. 8, footnote 2: a removal must not take `X_R`
    /// below the reserve the pool needed to serve `W_F` when the removal was
    /// priced. The removing operation calls this once its effects have landed.
    /// Contraction is not a standing close identity, so this must never be
    /// folded into the per-currency close checkpoint.
    ///
    /// **`requiredR` is a before-image, and it has to be.** Read on the
    /// post-state alone, `X_R >= x(X_R, Y_F, P_R, W_F)` is a theorem rather
    /// than a check: writing the root as `(a - s) / 2 P_R` with
    /// `a = W_F + Y_F + m` and `m = P_R X_R`, the claim `a - s <= 2 m` squares
    /// to `4 Y_F m >= 0`, which holds for every state. The root falls with the
    /// pool it is measured on, so the post-state can never witness the breach.
    /// The caller passes the root it priced the removal against, exactly as
    /// #41 will supply I8's before-image.
    ///
    /// A zero `requiredR` is the removal that took nothing from the pool: the
    /// parked layer covered it, or the pool was already drained. Neither
    /// leaves anything for the bound to bind on.
    function checkRemovalBound(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 requiredR) internal view {
        uint256 xR = s.vfes[ccy].xR;
        if (xR < requiredR) revert Errors.VFC__I6RemovalBound(ccy, xR, requiredR);
    }

    /// @dev Operation-scoped I8 seam. #41 supplies the before-image and call
    /// site; Guarantor ownership
    /// remains blocked on #43/#44, so no passing zero-data assertion lives here.
    function checkStableRow(DataTypes.CoreStorage storage, bytes32) internal view {}
}
