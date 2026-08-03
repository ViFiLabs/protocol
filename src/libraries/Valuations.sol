// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Valuations - NAV, coverage, the Slippage Wall, and the I1-I10
/// identity checks the post-hook asserts (spec 5).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using Valuations for CoreStorage` - never `using ... for *`. Bodies land
/// with their tickets: invariant assert suite I1-I10 #33, nav #34 / #37.
library Valuations {
    uint256 internal constant WAD = 1e18;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      NAV Valuation                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The WAD-scaled valuation denominator
    /// D = S_F / S_R + Y_F / X_R (CM Definition 4).
    /// @dev Each ratio floors independently. Empty reserve legs return zero.
    /// This standalone seam is retained for #33 invariant checks, #37
    /// maintenance analysis, and direct Definition 4 tests. `navLP` uses the
    /// shared helper below so deriving D does not recompute rho.
    function denominator(DataTypes.VFE storage vfe) internal view returns (uint256 d) {
        uint256 sR = vfe.sR;
        uint256 xR = vfe.xR;
        if (sR == 0 || xR == 0) return 0;

        (d,) = _denominatorAndRho(vfe, sR, xR);
    }

    function _denominatorAndRho(DataTypes.VFE storage vfe, uint256 sR, uint256 xR)
        private
        view
        returns (uint256 d, uint256 rho)
    {
        uint256 pR = Math.mulDiv(Fiat.unwrap(vfe.sF), WAD, sR);
        rho = Math.mulDiv(Fiat.unwrap(vfe.yF), WAD, xR);
        d = pR + rho;
    }

    /// @notice The seven booked Vault-claim terms for one VFE (CM section 7).
    /// @dev Every division floors. B_U, V_F(W_F), and T_U are senior claims
    /// and deliberately absent. A terminated VFE with an empty reserve leg
    /// retains only its three USD bucket terms. Registration and lifecycle
    /// transitions must keep every live valuation denominator nonzero and
    /// representable at WAD scale, and preserve S_R <= S_U. Checked C_U
    /// subtraction intentionally reverts on a broken ledger.
    function navLP(DataTypes.VFE storage vfe) internal view returns (Dollars result) {
        uint256 sR = vfe.sR;
        uint256 xR = vfe.xR;
        // S_R's 18d R units are redeemable at par within S_U, so C_U subtracts
        // them one-for-one in USD terms (core-maths section 7).
        Dollars redeemableAtPar = Dollars.wrap(sR);
        result = vfe.qU + (vfe.sU - redeemableAtPar) + vfe.hU;
        if (sR == 0 || xR == 0) return result;

        (uint256 d, uint256 rho) = _denominatorAndRho(vfe, sR, xR);
        uint256 marked = Math.mulDiv(xR, rho, d) + Math.mulDiv(Fiat.unwrap(vfe.yF), WAD, d)
            + Math.mulDiv(Fiat.unwrap(vfe.zF), WAD, d) + Math.mulDiv(vfe.zR, rho, d);

        result = result + Dollars.wrap(marked);
    }

    /// @notice The singleton float plus every registered VFE's booked NAV_LP.
    function nav(DataTypes.CoreStorage storage s) internal view returns (Dollars result) {
        result = s.aU;
        uint256 len = s.currencyIds.length;
        for (uint256 i = 0; i < len; i++) {
            result = result + navLP(s.vfes[s.currencyIds[i]]);
        }
    }

    /// @notice The close-assert seam: called by the checkpoint for every
    /// touched currency when the lock transitions open to closed (spec 5.1).
    /// @dev Deliberately empty: the I1-I10 identity bodies land with #33
    /// (this ticket wires the checkpoint only, per #24's out-of-scope). The
    /// signature is final: storage first, per the #15 receiver convention.
    /// I7 will bind custody to M_U. Of `nav()`'s terms, M_U contains aU and
    /// each VFE's qU, cU = sU - sR, and hU; the four V_F/V_R marks are equity
    /// valuation terms, not custody liabilities. This seam, unlike `nav()`,
    /// may consult token and adapter balances when the invariant bodies land.
    function check(DataTypes.CoreStorage storage, bytes32) internal view {}
}
