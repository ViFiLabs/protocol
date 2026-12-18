// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice A proof holder who fills the OTC desk on both sides of its own oracle print never profits. The attacker
/// is the router: it buys, publishes a real signed print through `OracleZk.publishRate`, then sells everything it
/// holds. The desk's fills read the core's street price and the mint-price cap, never the printed rate alone, so a
/// print moves neither the street price nor the reverse fill price
/// @dev Fork tests with the real core, gate, `OracleZk` and desk at `gamma` 20 bps and a funded hub. Every case
/// asserts the attacker's USDC change is at most zero. The fixed vectors also assert the hub's USDC does not fall,
/// without asserting it is unchanged: when the reverse door stays shut the fiat leaves through VARQ and the hub keeps
/// what the forward leg booked. The fuzz does not assert it, since a large fill can lower the hub's USDC with or
/// without a print
contract OtcPrintSandwichTest is OtcDeskFixture {
    /// @dev What one run of the scenario returns. Amounts are 6 dp USDC unless named otherwise
    struct Out {
        int256 pnl;
        int256 hubDelta;
        uint256 fwdFilled;
        uint256 revFilled;
        uint256 rateBefore;
        uint256 rateAfter;
        uint256 streetBefore;
        uint256 streetAfter;
    }

    /// @dev When the print lands relative to the two legs
    enum Timing {
        SameBlock,
        AcrossDelay
    }

    uint256 internal constant BPS = 10_000;

    /// @dev The USDC a forward fill books for `usdIn`, net of the 20 bps fee, as a share of the input
    uint256 internal constant NET_OF_FEE_BPS = 9_980;

    /// @dev The share of a both-doors round trip that is lost to the two fees, in parts per million
    uint256 internal constant ROUND_TRIP_LOSS_PPM = 3_996;

    /// @dev Rounding slack, 6 dp, allowed on the exact fee arithmetic
    uint256 internal constant DUST = 10;

    uint256 internal constant ATTACK_IN = 3_000e6;

    function setUp() public override {
        super.setUp();
        _bindTestWitness(id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _publish(uint256 rate) internal {
        OracleZk(oracleGate.zk()).publishRate(id, _testRateProof(id, rate, uint32(vm.getBlockTimestamp())));
    }

    function _usdc(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    function _scaled(uint256 rate, uint256 moveBps, bool up) internal pure returns (uint256) {
        return up ? rate * (BPS + moveBps) / BPS : rate * (BPS - moveBps) / BPS;
    }

    /// @dev Publishes a print in a fresh block, waits out the activation delay, commits it with a poke and moves on
    function _printAndCommit(uint256 rate) internal {
        _nextBlock();
        _publish(rate);
        vm.warp(vm.getBlockTimestamp() + oracleGate.ACTIVATION_DELAY() + 1);
        vm.roll(block.number + 1);
        oracleGate.poke(id);
        assertEq(oracleGate.rate(id), rate, "the print is live");
        assertFalse(oracleGate.isPending(id), "the print is committed");
        _nextBlock();
    }

    /// @dev One attack. The Allocator posts both doors as a percent of the street price; the attacker buys `usdIn`
    /// through the core, the print lands, and the attacker sells everything it holds. `moveBps` is the print's size
    function _attack(uint256 pctFwd, uint256 pctRev, uint256 usdIn, uint256 moveBps, bool up, Timing timing)
        internal
        returns (Out memory o)
    {
        o.streetBefore = _street(id);
        _post(o.streetBefore * pctFwd / 100, o.streetBefore * pctRev / 100);
        o.rateBefore = oracleGate.rate(id);
        uint256 newRate = _scaled(o.rateBefore, moveBps, up);

        fundUSDC(address(router), usdIn);
        uint256 funded = _usdc(address(router));
        uint256 hU0 = _hU(id);

        router.expansion(id, usdIn, address(router));
        uint256 hU1 = _hU(id);
        o.fwdFilled = hU1 > hU0 ? hU1 - hU0 : 0;

        if (timing == Timing.AcrossDelay) {
            _printAndCommit(newRate);
        } else {
            _publish(newRate);
            // a print that moves the rate waits for the activation delay; a zero-move print goes live at once
            if (moveBps != 0) {
                assertTrue(oracleGate.isPending(id), "a rate-moving print published in the block is pending");
                assertEq(oracleGate.rate(id), o.rateBefore, "a pending print prices nothing");
            }
        }
        o.rateAfter = oracleGate.rate(id);
        o.streetAfter = _street(id);

        uint256 hU2 = _hU(id);
        // a reverse fill that the door refuses falls through to the VARQ exit, so the sale itself does not revert
        router.contraction(id, _ftOf(address(router)), address(router));
        uint256 hU3 = _hU(id);
        o.revFilled = hU2 > hU3 ? hU2 - hU3 : 0;

        o.pnl = int256(_usdc(address(router))) - int256(funded);
        o.hubDelta = int256(hU3) - int256(hU0);
    }

    /// @dev The attacker never profits and the hub's USDC never falls
    function _assertNoProfitHubNotPaid(Out memory o) internal pure {
        assertLe(o.pnl, 0, "the attacker does not profit");
        assertGe(o.hubDelta, 0, "the hub's USDC does not fall");
    }

    /// @dev Down prints of 1, 6 and 9.99 percent around a round trip, over three blocks and the activation delay.
    /// The no-profit check runs for every size before the stricter fee check, so a failure names the profit first
    function _acrossDelayDownPrints(uint256 pctFwd, uint256 pctRev) internal {
        uint256[3] memory moves = [uint256(100), 600, 999];
        for (uint256 i = 0; i < moves.length; i++) {
            uint256 snap = vm.snapshotState();
            Out memory o = _attack(pctFwd, pctRev, ATTACK_IN, moves[i], false, Timing.AcrossDelay);
            _assertNoProfitHubNotPaid(o);
            assertEq(o.streetAfter, o.streetBefore, "the print left the street price alone");
            assertLt(o.rateAfter, o.rateBefore, "the print is a down print");
            vm.revertToState(snap);
        }
        for (uint256 i = 0; i < moves.length; i++) {
            uint256 snap = vm.snapshotState();
            Out memory o = _attack(pctFwd, pctRev, ATTACK_IN, moves[i], false, Timing.AcrossDelay);
            _assertBothDoorsFilled(o, ATTACK_IN);
            vm.revertToState(snap);
        }
    }

    /// @dev Both doors filled the whole input: the round trip lost exactly the two fees whatever the print did,
    /// and the hub is back where it started
    function _assertBothDoorsFilled(Out memory o, uint256 usdIn) internal pure {
        assertApproxEqAbs(o.fwdFilled, usdIn * NET_OF_FEE_BPS / BPS, DUST, "forward leg booked the net input");
        assertApproxEqAbs(o.revFilled, o.fwdFilled, DUST, "reverse leg returned the booked USDC");
        assertApproxEqAbs(o.pnl, -int256(usdIn * ROUND_TRIP_LOSS_PPM / 1_000_000), DUST, "two fees lost");
        assertGe(o.hubDelta, 0, "the hub's USDC does not fall");
        assertLe(o.hubDelta, int256(DUST), "the hub is back where it started");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        What a print does                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A committed down print lowers the mint-price cap and leaves the street price where it was, so the
    /// forward price follows the cap and the reverse price does not move
    function test_publishRate_committedDownPrint_movesMintPriceNotStreet() public {
        uint256 street = _street(id);
        uint256 mint = _mintPrice(id);
        _printAndCommit(_scaled(oracleGate.rate(id), 600, false));
        assertEq(_street(id), street, "the street price is unchanged");
        assertLt(_mintPrice(id), mint, "the mint price falls with the print");
        assertLt(_mintPrice(id), _street(id), "the core is uncrossed");
    }

    /// @dev A committed up print lifts the mint-price cap above the street price, which crosses the core
    function test_publishRate_committedUpPrint_crossesCore() public {
        uint256 street = _street(id);
        _printAndCommit(_scaled(oracleGate.rate(id), 600, true));
        assertEq(_street(id), street, "the street price is unchanged");
        assertGt(_mintPrice(id), _street(id), "the core is crossed");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Round trips around a print              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Buy, print and sell in one block. The print is pending, so the desk is shut for the sale
    function test_publishRate_sameBlockPrint_neverProfits() public {
        uint256[3] memory moves = [uint256(100), 600, 999];
        for (uint256 i = 0; i < moves.length; i++) {
            uint256 snap = vm.snapshotState();
            Out memory o = _attack(50, 50, ATTACK_IN, moves[i], false, Timing.SameBlock);
            _assertNoProfitHubNotPaid(o);
            assertApproxEqAbs(o.fwdFilled, ATTACK_IN * NET_OF_FEE_BPS / BPS, DUST, "forward leg booked");
            assertEq(o.revFilled, 0, "the desk is shut while the print is pending");
            vm.revertToState(snap);
        }
    }

    /// @dev Buy, wait out the activation delay with a poke, sell. Both doors fill, and the loss is the two fees at
    /// every print size
    function test_publishRate_acrossDelay_downPrint_losesTwoFees() public {
        _acrossDelayDownPrints(50, 50);
    }

    /// @dev The same with the doors posted at the launch rule: forward at the street, reverse at 99 percent of it
    function test_publishRate_acrossDelay_launchRulePosts_losesTwoFees() public {
        _acrossDelayDownPrints(100, 99);
    }

    /// @dev An up print crosses the core: the reverse door shuts, the sale runs through VARQ and the hub keeps the
    /// forward leg's USDC
    function test_publishRate_acrossDelay_upPrint_neverProfits() public {
        Out memory o = _attack(50, 50, ATTACK_IN, 600, true, Timing.AcrossDelay);
        _assertNoProfitHubNotPaid(o);
        assertEq(o.streetAfter, o.streetBefore, "the print left the street price alone");
        assertEq(o.revFilled, 0, "the crossed core shuts the reverse door");
    }

    /// @dev A size the nav bound clips: the desk fills part of the forward leg and VARQ takes the rest
    function test_publishRate_acrossDelay_clippedSize_neverProfits() public {
        Out memory o = _attack(50, 50, 10_000e6, 600, false, Timing.AcrossDelay);
        _assertNoProfitHubNotPaid(o);
        assertLt(o.fwdFilled, 10_000e6 * NET_OF_FEE_BPS / BPS, "the nav bound clipped the forward fill");
    }

    /// @dev The mirror: the forward door is off, the attacker mints through VARQ at the old rate, the print lands,
    /// and the attacker sells to the reverse door
    function test_publishRate_varqMintThenDownPrint_neverProfits() public {
        Out memory o = _attack(0, 50, ATTACK_IN, 600, false, Timing.AcrossDelay);
        _assertNoProfitHubNotPaid(o);
        assertEq(o.fwdFilled, 0, "the forward door is off");
    }

    /// @dev Exact-out on both legs: 4,000,000 fiat out on the forward leg, 2,800 USDC out on the reverse leg, and the
    /// remaining fiat sold exact-in
    function test_publishRate_exactOutLegs_acrossDownPrint_neverProfits() public {
        uint256 street = _street(id);
        _post(street / 2, street / 2);
        fundUSDC(address(router), 6_000e6);
        uint256 funded = _usdc(address(router));
        uint256 hU0 = _hU(id);

        uint256 fiatOut = router.expand(id, int256(4_000_000e18), address(router));
        assertEq(fiatOut, 4_000_000e18, "exact fiat out");

        _printAndCommit(_scaled(oracleGate.rate(id), 600, false));

        uint256 usdcOut = router.contract_(id, int256(2_800e6), address(router));
        assertEq(usdcOut, 2_800e6, "exact USDC out");
        uint256 left = _ftOf(address(router));
        if (left > 0) router.contraction(id, left, address(router));

        assertLe(int256(_usdc(address(router))) - int256(funded), 0, "the attacker does not profit");
        assertGe(int256(_hU(id)) - int256(hU0), 0, "the hub's USDC does not fall");
    }

    /// @dev The print size, direction, fill size and door posts are fuzzed. Only the attacker's result is asserted:
    /// with a large fill the nav bound sends the rest through VARQ and the reverse door can buy that fiat back at the
    /// street price, which lowers the hub's USDC with or without a print
    /// @dev Unoptimized, 1,000 runs took 3.66 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_publishRate_acrossDelay_neverProfits(
        uint256 moveBps,
        bool up,
        uint256 usdIn,
        uint256 pctFwd,
        uint256 pctRev
    ) public {
        moveBps = bound(moveBps, 1, 999);
        usdIn = bound(usdIn, 100e6, 10_000e6);
        pctFwd = bound(pctFwd, 50, 150);
        pctRev = bound(pctRev, 50, 150);
        Out memory o = _attack(pctFwd, pctRev, usdIn, moveBps, up, Timing.AcrossDelay);
        assertLe(o.pnl, 0, "the attacker does not profit");
    }
}
