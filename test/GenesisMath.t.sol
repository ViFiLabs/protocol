// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";

/// @notice CM section 5.8 Example 5 is the acceptance test: canon states the expected
/// construction, so this suite checks our arithmetic against the document that defines it.
/// Pure — no fork, no RPC.
contract GenesisMathTest is Test {
    uint256 constant D = 100e18; // provision
    uint256 constant OR = 18e18; // official rate
    uint256 constant IR = 10e18; // declared parallel premium; FMR = 28

    function test_example5_s0() public pure {
        GenesisMath.Genesis memory g = GenesisMath.construct(D, OR, IR, 0);
        assertEq(g.xR, 100e18, "X_R");
        assertEq(g.f0, 1800e18, "F_0");
        assertEq(g.yF, 1000e18, "Y_F");
        assertEq(g.wF, 280e18, "W_F");
        assertEq(g.zF, 520e18, "Z_F");
        assertEq(g.cU, 0, "C_U");
        // k = X_R * Y_F = 1e5 in canon's units
        assertEq(g.xR * g.yF / 1e18 / 1e18, 100_000, "k");
    }

    /// @dev Canon's coverage identity: every marked leg sums to exactly S_R.
    /// D = P_R + rho = O_R + I_R = 28; V_R(X_R) = X_R*rho/D, V_F(x) = x/D.
    /// Both terms floor independently (integer division), so the reconstructed sum can land
    /// up to 1 wei short per floored term — 2 wei total, never more, and this is the precise
    /// cost of representing Proposition 1's exact rational identity in integer arithmetic.
    /// At canon's Example 5 values the sum floors to 99999999999999999999, one wei short of
    /// X_R's 100000000000000000000 — verified by direct computation, not assumed.
    function test_example5_coverageIdentityHoldsExactly() public pure {
        GenesisMath.Genesis memory g = GenesisMath.construct(D, OR, IR, 0);
        uint256 dMark = OR + IR;
        uint256 vR = g.xR * IR / dMark; // rho = I_R
        uint256 covered = vR + (g.yF + g.zF + g.wF) * 1e18 / dMark;
        assertApproxEqAbs(covered, g.xR, 2, "coverage must equal S_R, to two floors");
    }

    function test_example5_s2_bufferMovesValueWithoutChangingTheIssuerLeg() public pure {
        GenesisMath.Genesis memory g = GenesisMath.construct(D, OR, IR, 0.05e18);
        assertEq(g.xR, 95e18, "X_R scales with (1-zeta)");
        assertEq(g.yF, 950e18, "Y_F");
        assertEq(g.wF, 280e18, "W_F is invariant in zeta");
        assertEq(g.zF, 480e18, "Z_F");
        assertEq(g.cU, 5e18, "C_U");
    }

    function test_construct_revertsOnZeroPremium() public {
        vm.expectRevert(GenesisMath.ZeroPremium.selector);
        this.constructExternal(D, OR, 0, 0);
    }

    /// @dev Errata E-10's other door: `I_R > 0` does not by itself guarantee `Y_F > 0` —
    /// `Y_F = I_R * X_R / 1e18` floors, so a 1-wei premium against a dust `X_R` (1e12 wad,
    /// createCurrency's scaling for a 1-unit USDC provision) floors `Y_F` to zero too,
    /// through a door `ZeroPremium` does not guard. The construction is otherwise feasible
    /// (claims = wF only, well under f0), so nothing else refuses it — verified by mutation:
    /// deleting the guard makes `construct` return normally instead of reverting, which is
    /// exactly the gap `createCurrency` used to fall through before dying deep inside a v4
    /// callback on `Position.CannotUpdateEmptyPosition`.
    function test_construct_refusesAZeroPoolLeg() public {
        vm.expectRevert(GenesisMath.ZeroPoolLeg.selector);
        this.constructExternal(1e12, OR, 1, 0);
    }

    /// @dev Proposition 7(iii): Z_F >= 0 iff FMR <= 2*O_R*(1-zeta)/(1-zeta+iota).
    /// At zeta=0 that ceiling is 2*18/1.1 = 32.727..., so I_R = 20 (FMR = 38) must refuse.
    /// A bare `vm.expectRevert()` would also pass if the explicit feasibility check were
    /// deleted entirely and `zF = f0 - claims` underflowed instead (verified by mutation:
    /// deleting the check still reverts, via Panic(0x11), not this error) — so this pins
    /// the selector to prove the refusal is the deliberate Infeasible check, not an
    /// accidental arithmetic revert.
    function test_construct_refusesAnInfeasiblePremium() public {
        vm.expectPartialRevert(GenesisMath.Infeasible.selector);
        this.constructExternal(D, OR, 20e18, 0);
    }

    function constructExternal(uint256 p, uint256 o, uint256 i, uint256 z)
        external
        pure
        returns (GenesisMath.Genesis memory)
    {
        return GenesisMath.construct(p, o, i, z);
    }
}
