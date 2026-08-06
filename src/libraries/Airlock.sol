// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice The airlock's internal edge, partial: `DepthToHub` only.
/// @dev PARTIAL BY DESIGN. Spec 3.7.4 separates `reallocate(Reallocation[])`,
/// the Allocator-gated batch, from the internal edge
/// `_reallocate(passage, ccy, amount)` that "is also reached by the impairment
/// ladder (3.7.2), the recall, and genesis (7.1.1), so no or-core arm exists on
/// the external gate". **#51 owns the true implementation**: the external entry,
/// the gate matrix, Curator escalation, per-epoch caps, and the other four
/// passages. This library exists because the mark's forced-realization stage
/// needs P8 and #51 sits downstream of it through #49 - a cycle (#104).
///
/// A later caller must not assume the other four passages exist here. When #51
/// lands, this collapses into it rather than growing siblings.
library Airlock {
    uint256 internal constant WAD = 1e18;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     P8 - DepthToHub                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Pulls `r` USD of deployed depth back into the hub (P8, CM 5.3).
    /// @dev `balanced pull ∘ exercise-from-parked`, in that order and not the
    ///      other: the parked layer drains first because it sits one step from
    ///      USD, and the pool gives up nothing until parked R is exhausted.
    ///
    ///      The escrow row is `(-r, -r, 0, 0, +r | 0, 0)` - `S_U` and `S_R`
    ///      fall by `r`, `H_U` rises by it, `C_U` and `E_U` unchanged, so this
    ///      is a reclassification within the VFE and `M_U` never moves. The
    ///      fiat side is absent from that row and is not absent from the
    ///      mechanism: exercising R consumes commensurate fiat, which is what
    ///      keeps `P_R = S_F/S_R` still. A burn without it would reprice the
    ///      whole VFE.
    ///
    ///      NAV-neutral at every step, which is what makes it safe to invoke
    ///      mid-impairment: exercising `z` parked R consumes marks
    ///      `V_R(z) + V_F(z P_R) = z rho/D + z P_R/D = z` and yields exactly
    ///      `z` USD (CM 5.3, guard (a)).
    /// @param s The core's namespaced storage.
    /// @param ccy The currency whose depth is pulled.
    /// @param r The USD to raise, 18d. Also the R exercised, since S_R's units
    ///        are redeemable at par within S_U.
    function depthToHub(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 r) internal {
        DataTypes.VFE storage vfe = s.vfes[ccy];

        require(r != 0, Errors.AIRLOCK__ZeroAmount());

        uint256 sR = vfe.sR;
        uint256 pR = Math.mulDiv(Fiat.unwrap(vfe.sF), WAD, sR);

        // Step one, only if the parked layer cannot cover it: move a balanced
        // slice from the pool into the parked books. Supply-neutral - a
        // location move with no row of its own - and it preserves rho, hence
        // every mark that reads it.
        if (vfe.zR < r) {
            uint256 need = r - vfe.zR;
            uint256 xR = vfe.xR;
            uint256 yF = Fiat.unwrap(vfe.yF);

            // The bound reads the POOL, not the supply. Re-basing it onto X_R
            // is the seniority protection: on S_R it would inflate by exactly
            // Z_R and let a pull drain below the service reserve (CM Def. 8).
            uint256 removable = xR - VARQ.optimalR(xR, yF, pR, Fiat.unwrap(vfe.wF));
            require(need <= removable, Errors.AIRLOCK__RemovalBoundExceeded(ccy, need, removable));

            // The balanced slice, floored: the pool keeps the residue.
            uint256 f = Math.mulDiv(yF, need, xR);
            vfe.xR = xR - need;
            vfe.yF = Fiat.wrap(yF - f);
            vfe.zR = vfe.zR + need;
            vfe.zF = vfe.zF + Fiat.wrap(f);
        }

        // Step two: exercise `r` parked R against escrow at par, with its fiat
        // leg drawn from the parked books. Ceiled, so the fiat consumed is
        // never short of what the R redeemed is worth.
        uint256 fiatLeg = Math.mulDiv(r, pR, WAD, Math.Rounding.Ceil);
        uint256 parkedFiat = Fiat.unwrap(vfe.zF);
        require(fiatLeg <= parkedFiat, Errors.AIRLOCK__InsufficientParkedFiat(ccy, fiatLeg, parkedFiat));

        vfe.zR = vfe.zR - r;
        vfe.zF = Fiat.wrap(parkedFiat - fiatLeg);
        vfe.sR = sR - r;
        vfe.sF = vfe.sF - Fiat.wrap(fiatLeg);

        // The row itself. E_U is untouched: the USD moves between buckets.
        vfe.sU = vfe.sU - Dollars.wrap(r);
        vfe.hU = vfe.hU + Dollars.wrap(r);
    }
}
