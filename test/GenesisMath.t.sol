// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ORACLE_RATE_CEILING, ORACLE_RATE_FLOOR} from "src/oracle/OracleGateStorage.sol";
import {Errors} from "src/utils/Errors.sol";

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
        vm.expectRevert(Errors.GenesisMath__ZeroPremium.selector);
        this.constructExternal(D, OR, 0, 0);
    }

    /// @dev Errata E-10's other door: `I_R > 0` does not by itself guarantee `Y_F > 0` —
    /// `Y_F = I_R * X_R / 1e18` floors, so a 1-wei premium against a dust `X_R` (1e12 wad,
    /// createCurrency's scaling for a 1-unit USDC provision) floors `Y_F` to zero too,
    /// through a door `GenesisMath__ZeroPremium` does not guard. The construction is otherwise feasible
    /// (claims = wF only, well under f0), so nothing else refuses it — verified by mutation:
    /// deleting the guard makes `construct` return normally instead of reverting, which is
    /// exactly the gap `createCurrency` used to fall through before dying deep inside a v4
    /// callback on `Position.CannotUpdateEmptyPosition`.
    function test_construct_refusesAZeroPoolLeg() public {
        vm.expectRevert(Errors.GenesisMath__ZeroPoolLeg.selector);
        this.constructExternal(1e12, OR, 1, 0);
    }

    /// @dev Proposition 7(iii): Z_F >= 0 iff FMR <= 2*O_R*(1-zeta)/(1-zeta+iota).
    /// At zeta=0 that ceiling is 2*18/1.1 = 32.727..., so I_R = 20 (FMR = 38) must refuse.
    /// A bare `vm.expectRevert()` would also pass if the explicit feasibility check were
    /// deleted entirely and `zF = f0 - claims` underflowed instead (verified by mutation:
    /// deleting the check still reverts, via Panic(0x11), not this error) — so this pins
    /// the selector to prove the refusal is the deliberate GenesisMath__Infeasible check, not an
    /// accidental arithmetic revert.
    function test_construct_refusesAnInfeasiblePremium() public {
        vm.expectPartialRevert(Errors.GenesisMath__Infeasible.selector);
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
        uint256[10] memory provisions =
            [uint256(100e18), 100e18, 100e18, 100e18, 1e12, 1e12, 1e24, 1e18, 100e18, 100e18];
        uint256[10] memory oRs = [uint256(18e18), 18e18, 18e18, 18e18, 18e18, 18e18, 1e21, 5e17, 18e18, 18e18];
        uint256[10] memory iRs = [uint256(10e18), 10e18, 15e18, 16e18, 1, 1, 1e20, 2e17, 1, 20e18];
        uint256[10] memory zetas = [uint256(0), 0.05e18, 0, 0, 0, 0.5e18, 0.5e18, 0, 0, 0];

        for (uint256 i = 0; i < provisions.length; i++) {
            _assertMatchesReference(provisions[i], oRs[i], iRs[i], zetas[i]);
        }
    }

    /// @notice The feasibility cliff sits where the FLOORS put it, one WEI above the rational
    /// boundary, not a whole WAD above it. At Example 5's numbers (zeta = 0) Proposition
    /// 7(iii)'s boundary restates as 110*I_R + 180e18 <= 1800e18, so the exact rational root
    /// is I_R = 1620e18/110 = 14.727272...e18. Its integer floor is the last I_R admitted,
    /// parking Z_F at 80 WEI, and one wei more is refused.
    /// @dev CORRECTED FROM THE FIRST DRAFT, which pinned I_R = 15e18 as admitted with
    /// Z_F = 20e18. Run against the real contract, I_R = 15e18 REVERTS: claims = 1830e18
    /// against F_0 = 1800e18. The draft reused W_F = 280e18 from the I_R = 10e18 example
    /// (`test_example5_s0`) without re-deriving it for I_R = 15e18, missing that
    /// `W_F = iota*provision*(O_R+I_R)` depends on I_R through the FMR term, even though it
    /// is genuinely invariant in zeta (the claim `test_example5_s2...` makes correctly,
    /// above). Caught by running `forge test`, not by re-reading the arithmetic.
    function test_differential_theFeasibilityCliffSitsWhereTheFloorsPutIt() public {
        uint256 ceilingNumerator = 1620e18;
        uint256 lastFeasibleIR = ceilingNumerator / 110; // the rational root's integer floor
        uint256 firstInfeasibleIR = lastFeasibleIR + 1;

        // Admitted, one wei under the rational boundary's floor.
        GenesisMath.Genesis memory g = GenesisMath.construct(100e18, OR, lastFeasibleIR, 0);
        assertEq(g.yF, lastFeasibleIR * 100, "Y_F = I_R * X_R, exact: X_R/1e18 = 100 divides evenly");
        assertEq(g.zF, 80, "and the floors leave 80 WEI of F_0 parked, nowhere near a whole unit");
        _assertMatchesReference(100e18, OR, lastFeasibleIR, 0);

        // The first wei the floors refuse.
        vm.expectPartialRevert(Errors.GenesisMath__Infeasible.selector);
        this.constructExternal(100e18, OR, firstInfeasibleIR, 0);
        _assertMatchesReference(100e18, OR, firstInfeasibleIR, 0);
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
                    bytes4(reason) == Errors.GenesisMath__ZeroPoolLeg.selector,
                    "the reference's dust door is the contract's GenesisMath__ZeroPoolLeg"
                );
            } else {
                assertTrue(
                    bytes4(reason) == Errors.GenesisMath__Infeasible.selector,
                    "the reference's infeasibility door is the contract's GenesisMath__Infeasible"
                );
            }
        }
    }

    /// @dev The reference model over FFI, ABI-decoded as the seven words it prints.
    function _reference(uint256 p, uint256 o, uint256 i, uint256 z) internal returns (uint256[7] memory out) {
        string[] memory inputs = new string[](6);
        inputs[0] = "python3";
        inputs[1] = "test/differential/genesis_math.py";
        inputs[2] = vm.toString(p);
        inputs[3] = vm.toString(o);
        inputs[4] = vm.toString(i);
        inputs[5] = vm.toString(z);
        return abi.decode(vm.ffi(inputs), (uint256[7]));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Bounded fuzz                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    uint256 internal constant WAD = 1e18;
    uint256 internal constant USDC_TO_WAD = 1e12;
    /// @dev The largest provision the fuzz draws, USDC 6 dp: one billion dollars, far above any provision a launch uses
    uint256 internal constant MAX_PROVISION = 1e15;
    /// @dev The smallest provision whose genesis leaves the floors a margin to work in: 1e6 raw units is one dollar
    uint256 internal constant MIN_FEASIBLE_PROVISION = 1e6;
    /// @dev The largest buffer share the feasible region draws: half of the provision
    uint256 internal constant MAX_FEASIBLE_ZETA = 0.5e18;

    /// @notice Over the whole admitted rate range, a genesis either builds or refuses with one of its own two
    /// errors, never with an arithmetic panic. A refusal names its cause: a zero pool leg only when the seeded
    /// fiat floors to zero, infeasibility only when the seed and the Issuer's fiat exceed the mint. A build
    /// conserves the fiat mint and rounds every leg down.
    function test_fuzz_construct_buildsOrRefusesWithItsOwnErrors(
        uint256 provision,
        uint256 oR,
        uint256 iR,
        uint256 zeta
    ) public view {
        uint256 p = bound(provision, 1, MAX_PROVISION) * USDC_TO_WAD;
        oR = bound(oR, ORACLE_RATE_FLOOR + 1, ORACLE_RATE_CEILING - 1);
        iR = bound(iR, 1, ORACLE_RATE_CEILING - 1);
        zeta = bound(zeta, 0, WAD - 1);

        (bool ok, bytes4 sel, GenesisMath.Genesis memory g) = _tryConstruct(p, oR, iR, zeta);
        if (ok) {
            _assertBuilt(g, p, oR, iR, zeta);
        } else if (sel == Errors.GenesisMath__ZeroPoolLeg.selector) {
            uint256 xR = Math.mulDiv(WAD - zeta, p, WAD);
            assertEq(Math.mulDiv(iR, xR, WAD), 0, "a zero pool leg is refused only when the seeded fiat floors to zero");
        } else {
            assertEq(sel, Errors.GenesisMath__Infeasible.selector, "any other refusal is the infeasibility check");
            uint256 xR = Math.mulDiv(WAD - zeta, p, WAD);
            uint256 claims = Math.mulDiv(iR, xR, WAD) + Math.mulDiv(Math.mulDiv(GenesisMath.IOTA, p, WAD), oR + iR, WAD);
            assertGt(
                claims, Math.mulDiv(xR, oR, WAD), "infeasible only when the seed and the Issuer's fiat exceed the mint"
            );
        }
    }

    /// @notice In the region where the premium is under half the reference rate and the buffer under half the
    /// provision, a genesis of at least one dollar always builds
    function test_fuzz_construct_buildsInTheFeasibleRegion(uint256 provision, uint256 oR, uint256 iR, uint256 zeta)
        public
        view
    {
        (uint256 p, uint256 o, uint256 i, uint256 z) = _feasibleInputs(provision, oR, iR, zeta);
        (bool ok,, GenesisMath.Genesis memory g) = _tryConstruct(p, o, i, z);
        assertTrue(ok, "the feasible region builds");
        _assertBuilt(g, p, o, i, z);
    }

    /// @notice A larger provision never shrinks a leg of the genesis
    function test_fuzz_construct_isMonotoneInTheProvision(
        uint256 provision,
        uint256 extra,
        uint256 oR,
        uint256 iR,
        uint256 zeta
    ) public view {
        (uint256 p1, uint256 o, uint256 i, uint256 z) = _feasibleInputs(provision, oR, iR, zeta);
        uint256 p2 = bound(extra, p1, MAX_PROVISION * USDC_TO_WAD);
        (bool ok1,, GenesisMath.Genesis memory a) = _tryConstruct(p1, o, i, z);
        (bool ok2,, GenesisMath.Genesis memory b) = _tryConstruct(p2, o, i, z);
        assertTrue(ok1 && ok2, "both build in the feasible region");
        assertGe(b.xR, a.xR, "the seeded redemption tokens");
        assertGe(b.f0, a.f0, "the fiat mint");
        assertGe(b.yF, a.yF, "the pool's fiat");
        assertGe(b.wF, a.wF, "the Issuer's fiat");
        assertGe(b.cU, a.cU, "the buffer");
    }

    /// @notice A larger buffer share moves value from the seed to the buffer and leaves the Issuer's fiat alone
    function test_fuzz_construct_aLargerBufferShrinksTheSeedAndGrowsTheBuffer(
        uint256 provision,
        uint256 oR,
        uint256 iR,
        uint256 zeta1,
        uint256 zeta2
    ) public view {
        (uint256 p, uint256 o, uint256 i, uint256 z1) = _feasibleInputs(provision, oR, iR, zeta1);
        uint256 z2 = bound(zeta2, z1, MAX_FEASIBLE_ZETA);
        (bool ok1,, GenesisMath.Genesis memory a) = _tryConstruct(p, o, i, z1);
        (bool ok2,, GenesisMath.Genesis memory b) = _tryConstruct(p, o, i, z2);
        assertTrue(ok1 && ok2, "both build in the feasible region");
        assertLe(b.xR, a.xR, "the seed shrinks");
        assertLe(b.f0, a.f0, "so does the fiat mint");
        assertLe(b.yF, a.yF, "and the pool's fiat");
        assertGe(b.cU, a.cU, "the buffer grows");
        assertEq(b.wF, a.wF, "the Issuer's fiat does not depend on the buffer");
    }

    /// @notice A dearer premium never turns a refusal into a build: if a premium is refused as infeasible, every
    /// larger premium is too, and if a premium builds, every smaller one builds or floors the pool's fiat to zero
    function test_fuzz_construct_feasibilityIsMonotoneInThePremium(
        uint256 provision,
        uint256 oR,
        uint256 iR1,
        uint256 iR2,
        uint256 zeta
    ) public view {
        uint256 p = bound(provision, 1, MAX_PROVISION) * USDC_TO_WAD;
        oR = bound(oR, ORACLE_RATE_FLOOR + 1, ORACLE_RATE_CEILING - 1);
        uint256 low = bound(iR1, 1, 3 * oR);
        uint256 high = bound(iR2, low, 3 * oR);
        zeta = bound(zeta, 0, WAD - 1);

        (bool okLow, bytes4 selLow,) = _tryConstruct(p, oR, low, zeta);
        (bool okHigh, bytes4 selHigh,) = _tryConstruct(p, oR, high, zeta);
        if (!okLow && selLow == Errors.GenesisMath__Infeasible.selector) {
            assertFalse(okHigh, "a larger premium of an infeasible genesis does not build");
            assertEq(selHigh, Errors.GenesisMath__Infeasible.selector, "and is refused as infeasible");
        }
        if (okHigh) {
            assertTrue(
                okLow || selLow == Errors.GenesisMath__ZeroPoolLeg.selector,
                "a smaller premium of a built genesis builds"
            );
        }
    }

    /// @notice The Issuer's stake is a tenth of the provision rounded up, whatever the provision, so it never falls
    /// short of the fiat share genesis books for the Issuer
    function test_fuzz_issuerUsdc_isATenthRoundedUp(uint256 provision) public pure {
        assertEq(GenesisMath.issuerUsdc(provision), Math.ceilDiv(provision, 10), "a tenth, rounded up");

        uint256 usdc = provision % (MAX_PROVISION + 1);
        assertGe(
            GenesisMath.issuerUsdc(usdc) * USDC_TO_WAD,
            Math.mulDiv(GenesisMath.IOTA, usdc * USDC_TO_WAD, WAD),
            "covers the Issuer's genesis share"
        );
    }

    /// @notice The top of the admitted range builds without overflow: the largest provision at the highest rate
    /// with a premium of half of it, and at the lowest rate with the smallest premium that keeps a pool leg
    function test_construct_atTheTopOfTheAdmittedRange() public view {
        uint256 p = MAX_PROVISION * USDC_TO_WAD;
        uint256 oR = ORACLE_RATE_CEILING - 1;
        (bool ok,, GenesisMath.Genesis memory g) = _tryConstruct(p, oR, oR / 2, 0);
        assertTrue(ok, "builds at the largest provision and rate");
        _assertBuilt(g, p, oR, oR / 2, 0);

        oR = ORACLE_RATE_FLOOR + 1;
        (ok,, g) = _tryConstruct(p, oR, 2, 0);
        assertTrue(ok, "builds at the lowest rate");
        _assertBuilt(g, p, oR, 2, 0);
    }

    /// @dev Inputs inside the region where a genesis always builds: a provision of at least one dollar, a rate in
    /// the admitted range, a premium of at least 2 wei and under half the rate, and a buffer share of at most half
    function _feasibleInputs(uint256 provision, uint256 oR, uint256 iR, uint256 zeta)
        internal
        pure
        returns (uint256 p, uint256 o, uint256 i, uint256 z)
    {
        p = bound(provision, MIN_FEASIBLE_PROVISION, MAX_PROVISION) * USDC_TO_WAD;
        o = bound(oR, ORACLE_RATE_FLOOR + 1, ORACLE_RATE_CEILING - 1);
        i = bound(iR, 2, o / 2);
        z = bound(zeta, 0, MAX_FEASIBLE_ZETA);
    }

    function _tryConstruct(uint256 p, uint256 o, uint256 i, uint256 z)
        internal
        view
        returns (bool ok, bytes4 sel, GenesisMath.Genesis memory g)
    {
        try this.constructExternal(p, o, i, z) returns (GenesisMath.Genesis memory built) {
            return (true, bytes4(0), built);
        } catch (bytes memory reason) {
            return (false, bytes4(reason), g);
        }
    }

    /// @dev What every genesis that builds obeys: the fiat mint is seeded, owed or parked and nothing else, the
    /// provision is split into the seed and the buffer without gaining a wei, and each leg is its exact value
    /// rounded down
    function _assertBuilt(GenesisMath.Genesis memory g, uint256 p, uint256 oR, uint256 iR, uint256 zeta) internal pure {
        assertEq(g.f0, g.yF + g.wF + g.zF, "every fiat token minted is seeded, owed or parked");
        assertGt(g.yF, 0, "the pool has a fiat leg");
        assertLe(g.xR + g.cU, p, "the seed and the buffer never exceed the provision");
        assertGe(g.xR + g.cU + 1, p, "and lose at most one wei to rounding");

        _assertRoundedDown(g.xR, (WAD - zeta) * p, WAD, 0, "xR");
        _assertRoundedDown(g.cU, zeta * p, WAD, 0, "cU");
        _assertRoundedDown(g.f0, g.xR * oR, WAD, 0, "f0");
        _assertRoundedDown(g.yF, g.xR * iR, WAD, 0, "yF");
        // The Issuer's fiat is its exact value less the floor of its inner step and of its own
        _assertRoundedDown(g.wF, GenesisMath.IOTA * p * (oR + iR), WAD * WAD, (oR + iR) / WAD + 1, "wF");
    }

    /// @dev `value` is `numerator / denominator` rounded down: never above it, and short of it by at most `slack`
    function _assertRoundedDown(
        uint256 value,
        uint256 numerator,
        uint256 denominator,
        uint256 slack,
        string memory label
    ) internal pure {
        assertLe(value * denominator, numerator, string.concat(label, " is never above its exact value"));
        assertGt(
            (value + slack + 1) * denominator, numerator, string.concat(label, " is within a floor of its exact value")
        );
    }

    function constructExternal(uint256 p, uint256 o, uint256 i, uint256 z)
        external
        pure
        returns (GenesisMath.Genesis memory)
    {
        return GenesisMath.construct(p, o, i, z);
    }
}
