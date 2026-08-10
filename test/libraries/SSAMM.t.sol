// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, stdError} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SSAMM} from "src/libraries/SSAMM.sol";
import {SSAMMHarness} from "test/utils/SSAMMHarness.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The StableSwap solvers: the invariant, the counter-leg root, and the
/// exact-input row built on them.
/// @dev Properties only. The golden vectors and the high-precision differential
/// wait on the `A^ss` and `f^ss` scale ruling (G-48), because a vector asserts
/// what a stored `1000` means while these assert what the curve does whatever
/// it means. The members are `internal pure`, so the suite calls them directly
/// rather than through a wrapper.
contract SSAMMTest is Test {
    /// @dev Curve's own default, carried by the spec as the registration value.
    uint256 internal constant A = 1000;
    uint256 internal constant TOTAL_BPS = 10_000;

    /// @dev The fuzz operates on books a peg can actually produce. StableSwap's
    /// Newton is stiff far from balance, and a book whose legs differ by orders
    /// of magnitude is not a stable pool that drifted, it is one that has failed
    /// - arbitrage against the peg is what holds the ratio near one. The
    /// boundary itself is asserted below rather than avoided.
    uint256 internal constant MIN_LEG = 1_000e18;
    uint256 internal constant MAX_LEG = 1_000_000_000e18;
    /// @dev The widest imbalance the fuzz explores: a hundred to one, far past
    /// anything a live peg sustains.
    uint256 internal constant MAX_SKEW = 10;

    /// @dev Both Newton loops stop at `|x - prev| <= 1`, and `computeY` inherits
    /// `computeD`'s wei, so the contract sits a small constant off a
    /// fully-converged root. Measured rather than guessed: over the bounded
    /// domain below the worst observed drift is 2 wei (a tolerance of 1 fails),
    /// so this is that doubled - loose enough not to be brittle, tight enough
    /// that a real divergence still trips it.
    uint256 internal constant TOL = 4;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      the invariant D                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev At the peg the curve degenerates to the sum: a balanced book has
    /// `D = sum(reserves)` exactly, for any amplification. This is the one
    /// point where StableSwap has a closed form, so it pins the iteration's
    /// fixed point without needing a reference.
    function test_computeD_balancedBookIsTheSum() public pure {
        assertEq(SSAMM.computeD(1_000e18, 1_000e18, A), 2_000e18, "balanced D is the sum");
        assertEq(SSAMM.computeD(7e18, 7e18, A), 14e18, "and at any depth");
    }

    /// @dev The invariant is symmetric in its two legs; nothing about the
    /// solver may prefer the synthetic side.
    function test_fuzz_computeD_isSymmetric(uint256 x, uint256 y) public pure {
        x = bound(x, MIN_LEG, MAX_LEG);
        y = bound(y, x / MAX_SKEW + 1, x * MAX_SKEW);

        // Symmetric up to a wei: `dP` divides by one leg then the other, so
        // flooring makes the order observable. It cannot leak into pricing,
        // because `outFor` always passes the legs in the book's own order
        // whichever way the trade runs.
        assertApproxEqAbs(SSAMM.computeD(x, y, A), SSAMM.computeD(y, x, A), 1, "D is leg-symmetric to a wei");
    }

    /// @dev An empty book has no invariant to solve; the solver says so rather
    /// than diverging.
    function test_computeD_emptyBookIsZero() public pure {
        assertEq(SSAMM.computeD(0, 0, A), 0);
    }

    /// @dev Adding depth cannot shrink the invariant.
    function test_fuzz_computeD_isMonotonicInDepth(uint256 x, uint256 y, uint256 add) public pure {
        x = bound(x, MIN_LEG, MAX_LEG);
        y = bound(y, x / MAX_SKEW + 1, x * MAX_SKEW);
        // Depth is added within the peg band; past it the iteration has no
        // root to be monotonic about, which the edge test below pins.
        add = bound(add, 1, x);

        assertGe(SSAMM.computeD(x + add, y, A), SSAMM.computeD(x, y, A), "depth cannot shrink D");
    }

    /// @dev The solver's domain has an edge and it fails loudly at it. Far from
    /// balance the integer iteration can enter a two-cycle, stepping between
    /// adjacent values without ever landing inside its own tolerance - a trait
    /// of Curve's own form, and unreachable for a book a peg holds together.
    /// Reverting is the correct answer: a half-solved invariant would price
    /// every later swap against a curve that does not exist. The edge is not
    /// monotonic in the leg ratio, so it is pinned by a witness rather than a
    /// threshold: `1e30 / 1e12` converges while this, a narrower ratio, does not.
    function test_computeD_revertsRatherThanReturningAHalfSolvedRoot() public {
        vm.expectRevert(Errors.SSAMM__DidNotConverge.selector);
        this.computeDExternal(1e30, 1e19, A);
    }

    /// @dev Library members are internal; the trampoline gives `expectRevert` a
    /// call frame to catch.
    function computeDExternal(uint256 x, uint256 y, uint256 aSS) external pure returns (uint256) {
        return SSAMM.computeD(x, y, aSS);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    the counter-leg root                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The solver's defining property: fixing one leg at its current value
    /// returns the other, because that point is already on the curve. Newton
    /// lands within its own one-wei tolerance.
    function test_fuzz_computeY_recoversTheStandingLeg(uint256 x, uint256 y) public pure {
        x = bound(x, MIN_LEG, MAX_LEG);
        y = bound(y, x / MAX_SKEW + 1, x * MAX_SKEW);

        uint256 d = SSAMM.computeD(x, y, A);

        // Absolutely, not relatively. Both solvers stop within a wei of their
        // own root, so the round trip carries a wei and not a fraction - and a
        // relative bound is the one form that cannot say so. The `1e6` this
        // replaces read as tight and was not: `maxPercentDelta` is 18-decimal,
        // so it admitted 1e9 wei at MIN_LEG and 1e15 at MAX_LEG, a thousandth
        // of a token.
        assertApproxEqAbs(SSAMM.computeY(x, d, A), y, 1, "the standing leg is on the curve");
    }

    /// @dev More of one leg means less of the other: the curve slopes downward
    /// everywhere, which is what makes a swap a swap.
    function test_fuzz_computeY_fallsAsTheInputLegGrows(uint256 x, uint256 y, uint256 add) public pure {
        x = bound(x, MIN_LEG, MAX_LEG);
        y = bound(y, x / MAX_SKEW + 1, x * MAX_SKEW);
        add = bound(add, 1e12, MAX_LEG);

        uint256 d = SSAMM.computeD(x, y, A);

        assertLe(SSAMM.computeY(x + add, d, A), SSAMM.computeY(x, d, A), "the counter leg falls");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   the solver's domain                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The seed `D` sits below the root once the input leg empties, and
    /// Newton then overshoots by an amount nothing bounds. The boundary was
    /// bisected on #100: at `D = 2e24` the iterate leaves a word just under
    /// `xNew = 734_501`. It leaves through a named error rather than a panic,
    /// which is the property `computeD`'s edge already had and its twin did not.
    function test_computeY_revertsNamedWhereTheIterateWouldOverflow() public {
        vm.expectPartialRevert(Errors.SSAMM__CounterLegOutOfRange.selector);
        this.computeYExternal(734_500, 2e24, A);
    }

    /// @dev One wei the other side of that boundary the solver still answers,
    /// and the answer is on the curve. The guard bounds the iterate; it does
    /// not narrow the domain Curve's own form reaches.
    function test_computeY_answersImmediatelyAboveTheBoundary() public view {
        uint256 y = SSAMM.computeY(734_501, 2e24, A);
        assertApproxEqAbs(SSAMM.computeD(734_501, y, A), 2e24, 1, "the answer is on the curve");
    }

    /// @dev Past the width the fixed point can carry, the refusal is named too:
    /// `c` leaves a word before the loop runs once, so it is checked before it
    /// is formed.
    function test_computeY_revertsNamedBeyondTheRepresentableLeg() public {
        vm.expectPartialRevert(Errors.SSAMM__CounterLegOutOfRange.selector);
        this.computeYExternal(1, 1e30, A);
    }

    /// @dev An empty input leg has no finite counter leg, and says so rather
    /// than dividing by zero.
    function test_computeY_revertsOnAnEmptyInputLeg() public {
        vm.expectRevert(Errors.SSAMM__EmptyInputLeg.selector);
        this.computeYExternal(0, 1e24, A);
    }

    /// @dev No invariant is no curve, so there is no leg to stand on it. The
    /// mirror of `computeD`'s empty book, and the branch #100's coverage gap
    /// first pointed at.
    function test_computeY_zeroInvariantIsZero() public pure {
        assertEq(SSAMM.computeY(1_000e18, 0, A), 0);
    }

    /// @dev The square and the sum are bounded separately because either can be
    /// the half that fails. Here the square fits a word on its own and the
    /// numerator does not once `c` is added, which the second bound is what
    /// catches.
    function test_computeY_revertsWhenTheSumLeavesAWordButTheSquareDoesNot() public {
        uint256 d = type(uint128).max; // the seed passes the first bound exactly

        vm.expectPartialRevert(Errors.SSAMM__CounterLegOutOfRange.selector);
        this.computeYExternal(1e40, d, A);
    }

    function computeYExternal(uint256 xNew, uint256 d, uint256 aSS) external pure returns (uint256) {
        return SSAMM.computeY(xNew, d, aSS);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       the swap row                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The property the stable pool exists for: at the peg, with depth far
    /// above the trade, the output is within a hair of the input.
    function test_outFor_isNearParAtThePeg() public pure {
        uint256 amountIn = 1_000e18;
        uint256 out = SSAMM.outFor(1_000_000e18, 1_000_000e18, A, 0, true, amountIn);

        assertApproxEqRel(out, amountIn, 1e15, "within 0.1% of par");
        assertLt(out, amountIn, "but never above it");
    }

    /// @dev The curve can never pay out more than the leg it draws from, at any
    /// size: the last unit of depth is unreachable, which is what stops a book
    /// being drained by one trade.
    function test_fuzz_outFor_neverDrainsTheOutputLeg(uint256 amountIn) public pure {
        uint256 reserve = 1_000_000e18;
        amountIn = bound(amountIn, 1e12, 1e30);

        uint256 out = SSAMM.outFor(reserve, reserve, A, 0, true, amountIn);

        assertLt(out, reserve, "the output leg survives any input");
    }

    /// @dev The fee comes off the output and stays in the book, so a fee-bearing
    /// book pays out strictly less than a free one; the difference is what
    /// raises the Guarantor share value.
    function test_outFor_feeReducesTheOutputAndStaysInTheBook() public pure {
        uint256 amountIn = 1_000e18;
        uint256 free = SSAMM.outFor(1_000_000e18, 1_000_000e18, A, 0, true, amountIn);
        uint256 charged = SSAMM.outFor(1_000_000e18, 1_000_000e18, A, 30, true, amountIn);

        assertLt(charged, free, "the fee reduces the payout");
        // Exactly the skim, and the skim ceils. The tolerance this replaces was
        // slack over a floored quotient, which stopped being the right quantity
        // when the fee took its residue for the book - so it was hiding a wei
        // of drift rather than absorbing one.
        assertEq(free - charged, Math.mulDiv(free, 30, TOTAL_BPS, Math.Rounding.Ceil), "by the fee rate");
    }

    /// @dev The one rounding site this row is free to choose sends its residue
    /// to the book. An indivisible skim is kept, not handed over: the payout is
    /// what a ceiled fee leaves, never what a floored one would have.
    function test_fuzz_outFor_theIndivisibleFeeAccruesToTheBook(uint256 amountIn) public pure {
        uint256 reserve = 1_000_000e18;
        amountIn = bound(amountIn, 1e12, reserve / 10);
        uint256 fee = 30;

        uint256 free = SSAMM.outFor(reserve, reserve, A, 0, true, amountIn);
        uint256 charged = SSAMM.outFor(reserve, reserve, A, fee, true, amountIn);

        // `free` is the raw `dy`, so the two roundings can be compared directly
        // against it rather than against a re-derived quantity.
        uint256 flooredSkim = (free * fee) / TOTAL_BPS;
        uint256 ceiledSkim = flooredSkim * TOTAL_BPS == free * fee ? flooredSkim : flooredSkim + 1;

        assertEq(charged, free - ceiledSkim, "the payout is not what a ceiled skim leaves");
        assertLe(charged, free - flooredSkim, "flooring would have paid the caller more");
    }

    /// @dev Trading more never returns less.
    function test_fuzz_outFor_isMonotonicInInput(uint256 amountIn, uint256 add) public pure {
        amountIn = bound(amountIn, 1e12, 1e26);
        add = bound(add, 1e12, 1e26);

        uint256 less = SSAMM.outFor(1_000_000e18, 1_000_000e18, A, 4, true, amountIn);
        uint256 more = SSAMM.outFor(1_000_000e18, 1_000_000e18, A, 4, true, amountIn + add);

        assertGe(more, less, "more in, never less out");
    }

    /// @dev Both directions price on the same curve, so a balanced book quotes
    /// the same either way.
    function test_outFor_isDirectionSymmetricAtThePeg() public pure {
        uint256 amountIn = 5_000e18;
        uint256 synToRwa = SSAMM.outFor(1_000_000e18, 1_000_000e18, A, 4, true, amountIn);
        uint256 rwaToSyn = SSAMM.outFor(1_000_000e18, 1_000_000e18, A, 4, false, amountIn);

        assertEq(synToRwa, rwaToSyn, "a balanced book has no preferred direction");
    }

    /// @dev The wei `dy` hands the book floors the smallest input to a zero
    /// payout, at any depth and any amplification. The row refuses to settle
    /// there (`SSAMM__ZeroOutput`); this pins where the curve itself turns over.
    function test_outFor_smallestInputPricesToNothing() public pure {
        uint256 leg = 1_000_000e18;

        assertEq(SSAMM.outFor(leg, leg, 1000, 0, true, 1), 0, "one wei buys nothing");
        assertGt(SSAMM.outFor(leg, leg, 1000, 0, true, 2), 0, "two wei is the smallest priced trade");
    }

    /// @dev The fee ceiling is why `f_ss` is bounded at registration rather than
    /// trusted: at TOTAL_BPS the skim consumes the whole payout, and the trade
    /// would settle for nothing however large it is. #36 carries the guard.
    function test_outFor_aFullFeeConsumesThePayout() public pure {
        uint256 leg = 1_000_000e18;

        assertEq(SSAMM.outFor(leg, leg, 1000, 10_000, true, 1_000e18), 0, "the fee took all of it");
        assertGt(SSAMM.outFor(leg, leg, 1000, 100, true, 1_000e18), 0, "at the 100 BPS ceiling it pays");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    the join's price                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    bytes32 internal constant WRAPPER = bytes32(uint256(uint160(address(0x1234))));

    function _book(uint256 xSyn, uint256 yRwa, uint256 sG) internal returns (SSAMMHarness h) {
        h = new SSAMMHarness();
        h.seedBook(CCY, WRAPPER, xSyn, yRwa, sG, 1000);
    }

    /// @dev A proportional deposit: half the standing shares buys half of each
    /// reserve, exactly, when the split divides.
    function test_join_proportionalDepositIsExact() public {
        SSAMMHarness h = _book(1_000_000e18, 1_000_000e18, 1_000e18);

        (uint256 syn, uint256 rwa) = h.join(CCY, WRAPPER, 500e18);

        assertEq(syn, 500_000e18, "the synthetic leg is half the reserve");
        assertEq(rwa, 500_000e18, "and so is the rwa leg");
    }

    /// @dev An imbalanced book still charges each leg its own proportion, so a
    /// joiner cannot enter cheaply on the thin side.
    function test_join_chargesEachLegItsOwnProportion() public {
        SSAMMHarness h = _book(1_200_000e18, 800_000e18, 1_000e18);

        (uint256 syn, uint256 rwa) = h.join(CCY, WRAPPER, 100e18);

        assertEq(syn, 120_000e18, "a tenth of the deep leg");
        assertEq(rwa, 80_000e18, "a tenth of the thin one");
    }

    /// @dev Rounding is the protocol's, not the entrant's: an indivisible split
    /// costs the extra wei rather than handing it over. The standing Guarantors
    /// keep the residue, which is the direction every other row rounds.
    function test_join_roundsUpAgainstTheEntrant() public {
        // 1 share out of 3 against a reserve of 10: exact is 3.33.
        SSAMMHarness h = _book(10, 10, 3);

        (uint256 syn, uint256 rwa) = h.join(CCY, WRAPPER, 1);

        assertEq(syn, 4, "ceiled, not floored");
        assertEq(rwa, 4, "on both legs");
    }

    /// @dev Cooling shares are rent-inactive but still pool-active, so their
    /// reserves back the price a joiner is quoted. Leaving them out of the
    /// denominator would overcharge every entrant for the length of a cooldown.
    function test_join_pricesAgainstCoolingSharesToo() public {
        SSAMMHarness h = _book(1_000e18, 1_000e18, 500e18);
        h.seedCooling(CCY, WRAPPER, 500e18);

        (uint256 syn,) = h.join(CCY, WRAPPER, 100e18);

        assertEq(syn, 100e18, "the cooling half was left out of the price");
    }

    /// @dev The entrant never pays less than the proportional share, at any
    /// size or skew. This is the property the ceiling exists for.
    function test_fuzz_join_neverUnderchargesTheEntrant(uint256 xSyn, uint256 yRwa, uint256 total, uint256 shares)
        public
    {
        xSyn = bound(xSyn, 1e18, 1e30);
        yRwa = bound(yRwa, 1e18, 1e30);
        total = bound(total, 1e18, 1e30);
        shares = bound(shares, 1, total);
        SSAMMHarness h = _book(xSyn, yRwa, total);

        (uint256 syn, uint256 rwa) = h.join(CCY, WRAPPER, shares);

        assertGe(syn * total, xSyn * shares, "the synthetic leg undercharged");
        assertGe(rwa * total, yRwa * shares, "the rwa leg undercharged");
    }

    /// @dev And never overcharges by more than the wei the ceiling adds, so
    /// "favors the protocol" cannot drift into a hidden fee.
    function test_fuzz_join_overchargesByAtMostOneWei(uint256 xSyn, uint256 yRwa, uint256 total, uint256 shares)
        public
    {
        xSyn = bound(xSyn, 1e18, 1e30);
        yRwa = bound(yRwa, 1e18, 1e30);
        total = bound(total, 1e18, 1e30);
        shares = bound(shares, 1, total);
        SSAMMHarness h = _book(xSyn, yRwa, total);

        (uint256 syn, uint256 rwa) = h.join(CCY, WRAPPER, shares);

        assertLe(syn - (xSyn * shares) / total, 1, "the synthetic leg drifted");
        assertLe(rwa - (yRwa * shares) / total, 1, "the rwa leg drifted");
    }

    /// @dev Genesis is the inverse: it has no standing price to take, so it
    /// takes the legs and derives the shares as the book's invariant.
    function test_seed_opensAtTheBooksInvariant() public {
        SSAMMHarness h = _book(0, 0, 0);

        assertEq(h.seedPrice(CCY, WRAPPER, 1_000e18, 1_000e18), 2_000e18, "a balanced opening is the sum");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   differential oracle                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Against the MSML reference model carried at 60 digits (AGENTS 13,
    /// layer 3). Both sides bind `Ann = A n^n`, so what this measures is
    /// fixed-point and Newton drift, never a convention gap - the gap the
    /// contract carried until the model was consulted.
    function _reference(uint256 x, uint256 y, uint256 aSS, uint256 fSS, bool synToRwa, uint256 amountIn)
        internal
        returns (uint256)
    {
        string[] memory cmd = new string[](7);
        cmd[0] = "python3";
        cmd[1] = "test/differential/stable_swap.py";
        cmd[2] = vm.toString(x);
        cmd[3] = vm.toString(y);
        cmd[4] = vm.toString(aSS);
        cmd[5] = vm.toString(fSS);
        cmd[6] = vm.toString(synToRwa ? uint256(1) : uint256(0));
        string[] memory full = new string[](8);
        for (uint256 i = 0; i < 7; i++) {
            full[i] = cmd[i];
        }
        full[7] = vm.toString(amountIn);
        return abi.decode(vm.ffi(full), (uint256));
    }

    function test_outFor_differentialAtTheReferenceBook() public {
        uint256 x = 1_200_000e18;
        uint256 y = 800_000e18;

        uint256 ref = _reference(x, y, 1000, 0, true, 100_000e18);
        uint256 sol = SSAMM.outFor(x, y, 1000, 0, true, 100_000e18);

        assertApproxEqAbs(sol, ref, TOL, "the skewed book drifted from the model");
    }

    function test_fuzz_outFor_differential(uint256 x, uint256 y, uint256 amountIn, bool synToRwa) public {
        x = bound(x, MIN_LEG, MAX_LEG);
        y = bound(y, x / MAX_SKEW == 0 ? 1 : x / MAX_SKEW, x * MAX_SKEW);
        amountIn = bound(amountIn, 1e15, (synToRwa ? x : y) / 10);

        uint256 ref = _reference(x, y, 1000, 30, synToRwa, amountIn);
        uint256 sol = SSAMM.outFor(x, y, 1000, 30, synToRwa, amountIn);

        assertApproxEqAbs(sol, ref, TOL, "drifted from the model");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            gas                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The pricing path both directions share: one `computeD` and one
    /// `computeY`, which is where the iteration cost lives.
    function test_outFor_gas() public {
        this.outForExternal(1_000_000e18, 1_000_000e18, 1000, 0, true, 1_000e18);
        vm.snapshotGasLastCall("outFor (balanced book, no fee)");
    }

    function outForExternal(uint256 xSyn, uint256 yRwa, uint256 aSS, uint256 fSS, bool synToRwa, uint256 amountIn)
        external
        pure
        returns (uint256)
    {
        return SSAMM.outFor(xSyn, yRwa, aSS, fSS, synToRwa, amountIn);
    }
}
