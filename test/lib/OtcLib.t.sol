// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {OtcLibHarness, RateSourceStub, NoSharesStub} from "test/utils/OtcLibHarness.sol";
import {PricePoolStub, SupplyStub} from "test/utils/OtcProbe.sol";

/// @notice The OTC library's observer and door checks on a stubbed pool, where the street price is set to the
/// wei: the 10 bps band edge, the reverse mark's raise, decay and rounding, and the saturation edge
/// @dev No fork. The street price is the protocol rate, 2000, plus the stubbed vpAMM price. The rate source
/// reports the protocol rate, so the mint price equals the street price and the core is never crossed
contract OtcLibTest is Test {
    uint256 internal constant Q96 = 1 << 96;
    uint256 internal constant Q192 = 1 << 192;

    /// @dev The protocol rate: 2,000 fiat supply over one redemption token
    uint256 internal constant PROTOCOL_RATE = 2_000e18;
    uint256 internal constant GAMMA = 0.002e18; // 20 bps
    uint256 internal constant HUB = 1_000_000e6;

    /// @dev The band, in bps of the block's price, and the mark's decay period, as the desk is built with them
    uint256 internal constant TAU_BPS = 10;
    uint256 internal constant DECAY = 7 days;

    /// @dev A street price of 2,001 and one of 3,000. Both are multiples of 1,000, so 10 bps of either is whole
    uint256 internal constant S_LOW = 2_001e18;
    uint256 internal constant S_HIGH = 3_000e18;

    uint256 internal constant FIAT_IN = 1_000_000e18;

    /// @dev The stub supplies are scaled by this, with the rate unchanged, so the circulating fiat is above any
    /// fill the tests try; the desk's cap refuses a fill larger than the fiat in circulation
    uint256 internal constant SUPPLY_SCALE = 1e12;

    PricePoolStub internal pm;
    OtcLibHarness internal harness;
    RateSourceStub internal rates;
    NoSharesStub internal hook;
    SupplyStub internal ft;
    SupplyStub internal rt;
    uint256 internal nonce;

    function setUp() public {
        vm.warp(1_000_000_000);
        vm.roll(100);
        pm = new PricePoolStub();
        harness = new OtcLibHarness(address(pm));
        pm.setPriceSlot(harness.poolStateSlot());
        rates = new RateSourceStub(PROTOCOL_RATE);
        hook = new NoSharesStub();
        ft = new SupplyStub(PROTOCOL_RATE * SUPPLY_SCALE);
        rt = new SupplyStub(1e18 * SUPPLY_SCALE);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A fresh currency with both doors posted at one wei, so the posted price never binds
    function _newCurrency() internal returns (bytes32 ccy) {
        ccy = bytes32(++nonce);
        harness.seed(ccy, address(ft), address(rt), address(rates), address(hook), GAMMA, HUB, 1, 1);
    }

    /// @dev The vpAMM price the stub reports for a given raw price: the core's own two-step rounding
    function _raw(uint256 sqrtPriceX96) internal pure returns (uint256) {
        return Math.mulDiv(Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96), 1e18, Q96);
    }

    /// @dev Sets the stub so the street price reads exactly s: the smallest sqrt price whose raw price is s less
    /// the protocol rate
    function _setStreet(bytes32 ccy, uint256 s) internal {
        uint256 target = s - PROTOCOL_RATE;
        uint256 guess = Math.sqrt(Math.mulDiv(target, Q192, 1e18));
        uint256 lo = guess - guess / 1_000;
        uint256 hi = guess + guess / 1_000 + 1;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (_raw(mid) >= target) hi = mid;
            else lo = mid + 1;
        }
        pm.setSqrtPrice(SafeCast.toUint160(lo));
        assertEq(harness.street(ccy), s, "the stub reads the street price exactly");
    }

    function _nextBlock() internal {
        vm.roll(block.number + 1);
    }

    /// @dev The block's first touch records s0, the street price then moves to sLive, and a reverse fill is
    /// tried in the same block. Returns the fiat filled
    function _reverseAfterMove(uint256 s0, uint256 sLive) internal returns (uint256 filled) {
        bytes32 ccy = _newCurrency();
        _setStreet(ccy, s0);
        harness.observe(ccy);
        _setStreet(ccy, sLive);
        (filled,) = harness.tryReverse(ccy, FIAT_IN);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The in-block band (F1)                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A door fills while the live price is within 10 bps of the block's, both ways, and shuts one wei past
    function test_band_tenBpsIsOpenAndOneWeiPastItIsShut() public {
        uint256 edge = S_HIGH * TAU_BPS / 10_000;
        assertEq(edge * 10_000, S_HIGH * TAU_BPS, "not vacuous: ten bps of the block's price is a whole number");

        assertGt(_reverseAfterMove(S_HIGH, S_HIGH + edge - 1), 0, "one wei inside ten bps, up");
        assertGt(_reverseAfterMove(S_HIGH, S_HIGH + edge), 0, "exactly ten bps, up");
        assertEq(_reverseAfterMove(S_HIGH, S_HIGH + edge + 1), 0, "one wei past ten bps, up");
        assertEq(_reverseAfterMove(S_HIGH, S_HIGH + S_HIGH * 11 / 10_000), 0, "eleven bps, up");

        assertGt(_reverseAfterMove(S_HIGH, S_HIGH - edge + 1), 0, "one wei inside ten bps, down");
        assertGt(_reverseAfterMove(S_HIGH, S_HIGH - edge), 0, "exactly ten bps, down");
        assertEq(_reverseAfterMove(S_HIGH, S_HIGH - edge - 1), 0, "one wei past ten bps, down");
        assertEq(_reverseAfterMove(S_HIGH, S_HIGH - S_HIGH * 11 / 10_000), 0, "eleven bps, down");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The reverse mark                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A touch after the block's first still raises the mark, and stamps its time, while the block's
    /// price stays the first touch's
    function test_observer_raisesTheMarkOnALaterTouchInTheBlock() public {
        bytes32 ccy = _newCurrency();
        _setStreet(ccy, S_LOW);
        harness.observe(ccy);
        DataTypes.OtcSnapshot memory w = harness.snapshotOf(ccy);
        assertEq(w.mark, S_LOW, "not vacuous: the first touch set the mark");

        uint256 later = vm.getBlockTimestamp() + 100;
        vm.warp(later);
        uint256 sUp = S_LOW + S_LOW / 100;
        _setStreet(ccy, sUp);
        harness.observe(ccy);
        w = harness.snapshotOf(ccy);
        assertEq(w.mark, sUp, "the later touch raised the mark");
        assertEq(w.markTime, later, "and stamped its time");
        assertEq(w.sBlock, S_LOW, "the block's price is still the first touch's");
    }

    /// @dev A price equal to the decayed mark is not a new high: the mark and its time stay. One wei above it is
    function test_observer_aPriceAtTheDecayedMarkIsNotANewHigh() public {
        bytes32 ccy = _newCurrency();
        _setStreet(ccy, S_HIGH);
        harness.observe(ccy);
        uint256 t0 = vm.getBlockTimestamp();

        // After one decay period the mark has fallen by one fee exactly.
        uint256 decayed = S_HIGH - S_HIGH * GAMMA / 1e18;
        assertEq(decayed, 2_994e18, "not vacuous: the decayed mark is a whole number");
        vm.warp(t0 + DECAY);
        _nextBlock();
        _setStreet(ccy, decayed);
        harness.observe(ccy);
        DataTypes.OtcSnapshot memory w = harness.snapshotOf(ccy);
        assertEq(w.mark, S_HIGH, "a price at the decayed mark leaves the mark");
        assertEq(w.markTime, t0, "and its time");

        _setStreet(ccy, decayed + 1);
        harness.observe(ccy);
        w = harness.snapshotOf(ccy);
        assertEq(w.mark, decayed + 1, "one wei above it is a new high");
        assertEq(w.markTime, t0 + DECAY, "stamped now");
    }

    /// @dev The decay cut rounds down, so the decayed mark is never under its exact value. 1001 x 20 bps over half
    /// a period is 1.001 of cut, which takes one unit off
    function test_markEff_cutRoundsDown() public {
        uint32 markTime = SafeCast.toUint32(vm.getBlockTimestamp() - DECAY / 2);
        assertEq(OtcLib.markEff(1001, markTime, GAMMA), 1000);
    }

    /// @dev For any mark, fee and age, the cut is the exact product floored: never above it, and less than one
    /// unit under it. A mark the cut exhausts is zero
    function test_fuzz_markEff_cutFloorsTheExactProduct(uint96 mark, uint32 elapsed, uint256 gamma) public {
        gamma = bound(gamma, 1, 0.05e18);
        elapsed = uint32(bound(elapsed, 0, 3_650 days));
        uint32 markTime = SafeCast.toUint32(vm.getBlockTimestamp() - elapsed);

        uint256 scale = 1e18 * DECAY;
        uint256 exactCut = uint256(mark) * gamma * elapsed; // over scale
        uint256 got = OtcLib.markEff(mark, markTime, gamma);
        if (exactCut >= uint256(mark) * scale) {
            assertEq(got, 0, "a fully decayed mark is zero");
        } else {
            uint256 cut = mark - got;
            assertLe(cut * scale, exactCut, "the cut never exceeds the exact product");
            assertGt((cut + 1) * scale, exactCut, "and is the largest whole number that does not");
        }
    }

    /// @dev The reverse door needs the block's price at or above the decayed mark less one fee, rounded up. At
    /// a mark of 3000e18 + 1 the exact threshold is 2994e18 + 0.998 of a wei, so 2994e18 is shut and the next wei opens
    function test_reverse_theMarkFloorRoundsUpAgainstTheFill() public {
        uint256 high = S_HIGH + 1;
        assertGt(_markThenFall(high, 2_994e18 + 1), 0, "a block price at the rounded-up threshold fills");
        assertEq(_markThenFall(high, 2_994e18), 0, "one wei under it is shut");
    }

    /// @dev A fresh currency whose mark is set at `high`, then a next block, with no time passing, whose first
    /// touch is at `low`, and a reverse fill tried there
    function _markThenFall(uint256 high, uint256 low) internal returns (uint256 filled) {
        bytes32 ccy = _newCurrency();
        _setStreet(ccy, high);
        harness.observe(ccy);
        _nextBlock();
        _setStreet(ccy, low);
        (filled,) = harness.tryReverse(ccy, FIAT_IN);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The saturation edge                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A street price at the word's maximum saturates the block's snapshot, and the door never fills against
    /// it even though the live price sits inside the band. One wei under the maximum is an ordinary price
    function test_saturation_aBlockAtTheMaximumNeverFills() public {
        uint256 big = 1e30;
        bytes32 shut = _newCurrency();
        _setStreet(shut, OtcLib.SATURATED);
        (uint256 filled,) = harness.tryReverse(shut, big);
        assertEq(harness.snapshotOf(shut).sBlock, OtcLib.SATURATED, "not vacuous: the snapshot saturated");
        assertEq(filled, 0, "a saturated block never fills");

        bytes32 open = _newCurrency();
        _setStreet(open, OtcLib.SATURATED - 1);
        (filled,) = harness.tryReverse(open, big);
        assertEq(harness.snapshotOf(open).sBlock, OtcLib.SATURATED - 1, "one under the maximum is kept as it is");
        assertGt(filled, 0, "and fills");
    }
}
