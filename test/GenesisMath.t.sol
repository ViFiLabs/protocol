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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Differential oracle                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Differential oracle for `construct` (test/differential/genesis_math.py).
    /// Every field is a rational floor, so the reference is EXACT integer arithmetic on
    /// fractions rather than a 50-digit approximation, and it re-derives each field from
    /// the canon definitions and floors once per canon step rather than replaying the
    /// Solidity op order: a swapped operand, the historical seeding at O_R instead of
    /// I_R, or a floor moved between steps disagrees on some input below. The grid holds
    /// both sides of the feasibility cliff, the sharpest rounding surface the
    /// construction has — see the cliff test under it.
    function test_differential_construct_matchesTheReference() public {
        uint256[10] memory provisions = [
            uint256(100e18),
            100e18,
            100e18,
            100e18,
            1e12,
            1e12,
            1e24,
            1e18,
            100e18,
            100e18
        ];
        uint256[10] memory oRs = [
            uint256(18e18),
            18e18,
            18e18,
            18e18,
            18e18,
            18e18,
            1e21,
            5e17,
            18e18,
            18e18
        ];
        uint256[10] memory iRs = [
            uint256(10e18),
            10e18,
            15e18,
            16e18,
            1,
            1,
            1e20,
            2e17,
            1,
            20e18
        ];
        uint256[10] memory zetas = [
            uint256(0),
            0.05e18,
            0,
            0,
            0,
            0.5e18,
            0.5e18,
            0,
            0,
            0
        ];

        for (uint256 i = 0; i < provisions.length; i++) {
            _assertMatchesReference(provisions[i], oRs[i], iRs[i], zetas[i]);
        }
    }

    /// @notice The feasibility cliff sits where the FLOORS put it, one whole-wei premium
    /// above the rational boundary. At Example 5's numbers Proposition 7(iii)'s boundary
    /// is 1620/110 = 14.727e18, yet the construction admits I_R = 15e18 (the floored
    /// claims sum to 1780e18 against F_0 = 1800e18) and refuses 16e18 (1880e18 against
    /// the same F_0). One wei of premium moves 100e18 wei of Y_F, so the cliff is a
    /// hundred-to-one step, not an edge a premium can be nudged across one wei at a
    /// time — and both sides of it are pinned against the reference, which puts the
    /// cliff in exactly the same place.
    function test_differential_theFeasibilityCliffSitsWhereTheFloorsPutIt() public {
        // Admitted, and above the rational boundary.
        GenesisMath.Genesis memory g = GenesisMath.construct(100e18, OR, 15e18, 0);
        assertEq(g.yF, 1500e18, "Y_F = I_R * X_R floors to the whole 1500");
        assertEq(g.zF, 20e18, "and the floors leave exactly 20 of F_0 parked");
        _assertMatchesReference(100e18, OR, 15e18, 0);

        // The first whole-wei premium the floors refuse.
        vm.expectPartialRevert(GenesisMath.Infeasible.selector);
        this.constructExternal(100e18, OR, 16e18, 0);
        _assertMatchesReference(100e18, OR, 16e18, 0);
    }

    /// @dev One grid cell: the reference decides, the construction is checked against
    /// its decision, field by field when it builds and by selector when it refuses.
    function _assertMatchesReference(uint256 p, uint256 o, uint256 i, uint256 z) internal {
        uint256[7] memory want = _reference(p, o, i, z);

        try this.constructExternal(p, o, i, z) returns (GenesisMath.Genesis memory g) {
            assertEq(want[6], 0, "the reference admits what the construction built");
            assertEq(g.xR, want[0], "X_R");
            assertEq(g.f0, want[1], "F_0");
            assertEq(g.yF, want[2], "Y_F");
            assertEq(g.wF, want[3], "W_F");
            assertEq(g.zF, want[4], "Z_F");
            assertEq(g.cU, want[5], "C_U");
        } catch (bytes memory reason) {
            assertFalse(want[6] == 0, "the construction refused an input the reference admits");
            if (want[6] == 1) {
                assertTrue(
                    bytes4(reason) == GenesisMath.ZeroPoolLeg.selector,
                    "the reference's dust door is the contract's ZeroPoolLeg"
                );
            } else {
                assertTrue(
                    bytes4(reason) == GenesisMath.Infeasible.selector,
                    "the reference's infeasibility door is the contract's Infeasible"
                );
            }
        }
    }

    /// @dev The reference model over FFI, ABI-decoded as the seven words it prints.
    function _reference(uint256 p, uint256 o, uint256 i, uint256 z)
        internal
        returns (uint256[7] memory out)
    {
        string[] memory inputs = new string[](6);
        inputs[0] = "python3";
        inputs[1] = "test/differential/genesis_math.py";
        inputs[2] = vm.toString(p);
        inputs[3] = vm.toString(o);
        inputs[4] = vm.toString(i);
        inputs[5] = vm.toString(z);
        return abi.decode(vm.ffi(inputs), (uint256[7]));
    }

    function constructExternal(uint256 p, uint256 o, uint256 i, uint256 z)
        external
        pure
        returns (GenesisMath.Genesis memory)
    {
        return GenesisMath.construct(p, o, i, z);
    }
}
