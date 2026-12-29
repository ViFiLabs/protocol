// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The held mint: a user mints vFiat through the core, waits until the reverse mark has decayed and the
/// reverse door re-opens at the pushed street price, then sells the vFiat back to the desk. The same-block and
/// shut-door sales return no more than was paid in. The re-opened door pays the pushed street price, so the sale
/// returns more than with the desk off, and its gain over the desk-off result of the same actions stays within a
/// stated share of the mint. The desk's cap on its effect on nav() clips the fills, so the 20,000 USDC mint no
/// longer returns more than was paid in
/// @dev Fork tests with the real core and desk at `gamma` 20 bps and a funded hub. Every size starts from one
/// snapshot. The sale is one second after the first second the door accepts the pushed price. The posted reverse
/// price sits above the oracle rate, so the door is open at the pushed price once the mark has decayed
contract OtcHeldMintTest is OtcDeskFixture {
    /// @dev What one run of the scenario returns
    struct Res {
        uint256 paid;
        uint256 out;
        uint256 hubPaid;
        uint256 hold;
    }

    uint256 internal constant BPS = 10_000;

    /// @dev The posted reverse price sits this far above the oracle rate, WAD
    uint256 internal constant DOOR_OFFSET = 5e18;

    /// @dev The launch rule posts the reverse price this many fees below the launch street price
    uint256 internal constant RULE_FEES_BELOW = 4;

    /// @dev The launch rule keeps the desk's capacity at a quarter of the provision
    uint256 internal constant RULE_CAPACITY = PROVISION / 4;

    /// @dev What an ordinary holder exits through the core before the launch-rule run, cNGN 6 dp
    uint256 internal constant RULE_EXIT_CNGN = 8_000_000e6;

    /// @dev An exact-out mint is funded at this multiple of the exact-in amount, so the router can pay whatever the
    /// swap leaves owing
    uint256 internal constant EXACT_OUT_FUNDING = 2;

    /// @dev How far an exact-out mint's price may sit from the exact-in amount it replays, as a WAD share
    uint256 internal constant EXACT_OUT_TOLERANCE = 0.001e18;

    /// @dev The seconds past the first accepted second at which the vFiat is sold
    uint256 internal constant SALE_SLACK = 1;

    /// @dev The most the gain over the desk-off result may be, as a share of the mint. The largest share measured
    /// is 1.144% (a 30,000 USDC mint); the rest is margin
    uint256 internal constant MAX_SHARE_BPS = 120;

    /// @dev The acceptance line for a loop over a 90-day window, as a share of the provision
    uint256 internal constant ACCEPTANCE_BPS = 50;

    /// @dev The smallest mint in the fuzz, USDC 6 dp
    uint256 internal constant MIN_MINT = 100e6;

    /// @dev What a sale through the open door paid over the same sale with the desk off, USDC 6 dp, as measured for
    /// a sale of the vFiat of a 500, 2,000, 5,000 and 10,000 USDC mint, rounded to the cent
    uint256 internal constant REVERSE_PREMIUM_500 = 0.24e6;
    uint256 internal constant REVERSE_PREMIUM_2_000 = 3.94e6;
    uint256 internal constant REVERSE_PREMIUM_5_000 = 26.11e6;
    uint256 internal constant REVERSE_PREMIUM_10_000 = 115.73e6;

    /// @dev The interloper's trade at mid-hold, USDC 6 dp
    uint256 internal constant INTERLOPER_USD = 2_000e6;

    uint8 internal constant NO_INTERLOPER = 0;
    uint8 internal constant INTERLOPER_EXPANDS = 1;
    uint8 internal constant INTERLOPER_EXITS = 2;

    address internal other = makeAddr("interloper");

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Keeps the rate source fresh across a long warp and moves one block on
    function _start() internal {
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        _roll(2);
    }

    function _roll(uint256 secs) internal {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + secs);
    }

    /// @dev The reverse price of the audited configuration, WAD
    function _auditedPrice() internal view returns (uint256) {
        return _oR(meta, id) + DOOR_OFFSET;
    }

    /// @dev The reverse price of the launch rule at the current street price, WAD
    function _rulePrice() internal view returns (uint256) {
        return Math.mulDiv(_street(id), 1e18 - RULE_FEES_BELOW * GAMMA_20BPS, 1e18, Math.Rounding.Ceil);
    }

    /// @dev The first second at which the door accepts a street price of s, given the observer's word
    function _reopenTime(uint256 s, DataTypes.OtcSnapshot memory w) internal pure returns (uint256) {
        uint256 accepted = Math.mulDiv(s, 1e18, 1e18 - GAMMA_20BPS);
        if (w.mark <= accepted) return w.markTime;
        return
            w.markTime + Math.mulDiv(w.mark - accepted, 1e18 * DECAY, uint256(w.mark) * GAMMA_20BPS, Math.Rounding.Ceil);
    }

    /// @dev Reverts to a snapshot and takes a fresh one at the same state, so the snapshot can be used again
    function _restore(uint256 snap) internal returns (uint256) {
        vm.revertToState(snap);
        return vm.snapshotState();
    }

    /// @dev The mint: exact-in of usdIn, or exact-out of fiatOut vFiat when fiatOut is nonzero
    function _mint(uint256 usdIn, uint256 fiatOut) internal returns (uint256 fiat, uint256 paid) {
        if (fiatOut == 0) return (_buy(usdIn), usdIn);
        fundUSDC(address(router), usdIn * EXACT_OUT_FUNDING);
        uint256 before = _usdcOf(address(router));
        fiat = router.expand(id, int256(fiatOut), address(router));
        paid = before - _usdcOf(address(router));
    }

    function _usdcOf(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    /// @dev Mints, waits until the door accepts the pushed price, lets an interloper act at mid-hold, then sells all
    /// the minted vFiat in a later block. The interloper is `INTERLOPER_EXPANDS` (an expansion of actUsd) or
    /// `INTERLOPER_EXITS` (an exit of the vFiat it bought for actUsd before the mint)
    function _scenario(uint256 usdIn, uint256 fiatOut, uint8 act, uint256 actUsd) internal returns (Res memory r) {
        uint256 otherFiat;
        if (act == INTERLOPER_EXITS) {
            fundUSDC(address(router), actUsd);
            otherFiat = router.expansion(id, actUsd, other);
            _roll(2);
        }
        uint256 fiat;
        (fiat, r.paid) = _mint(usdIn, fiatOut);
        uint256 tMint = vm.getBlockTimestamp();
        uint256 reopen = _reopenTime(_street(id), meta.otcSnapshot(id));

        if (act != NO_INTERLOPER) {
            vm.warp(tMint + (reopen - tMint) / 2);
            vm.roll(vm.getBlockNumber() + 1);
            if (act == INTERLOPER_EXPANDS) {
                fundUSDC(address(router), actUsd);
                router.expansion(id, actUsd, other);
            } else {
                IERC20 vFiat = IERC20(address(meta.currency(id).ft));
                vm.prank(other);
                vFiat.transfer(address(router), otherFiat);
                router.contraction(id, otherFiat, other);
            }
        }

        vm.warp(reopen + SALE_SLACK);
        vm.roll(vm.getBlockNumber() + 1);
        r.hold = vm.getBlockTimestamp() - tMint;
        uint256 hubBefore = _hU(id);
        r.out = _sell(fiat);
        uint256 hubAfter = _hU(id);
        r.hubPaid = hubBefore > hubAfter ? hubBefore - hubAfter : 0;
    }

    /// @dev The scenario with the reverse door posted at pRev, then again from the same state with the desk off
    function _pair(uint256 usdIn, uint256 fiatOut, uint256 pRev, uint8 act, uint256 actUsd)
        internal
        returns (Res memory on, Res memory off)
    {
        uint256 snap = vm.snapshotState();
        _post(0, pRev);
        on = _scenario(usdIn, fiatOut, act, actUsd);
        vm.revertToState(snap);
        off = _scenario(usdIn, fiatOut, act, actUsd);
    }

    /// @dev The desk-on result over the desk-off result of the same actions. The desk serves at spot, so it is
    /// never below
    function _gain(Res memory on, Res memory off) internal pure returns (uint256) {
        require(on.out >= off.out, "the desk-on result is below the desk-off result");
        return on.out - off.out;
    }

    /// @dev The launch rule's state: the hub cut to the rule's capacity and an ordinary holder's exit of the fiat
    function _enterTheLaunchRule() internal {
        meta.pullFromHub(id, HUB - RULE_CAPACITY);
        address holder = makeAddr("cngnHolder");
        fundCNGN(holder, RULE_EXIT_CNGN);
        vm.startPrank(holder);
        IERC20(Addresses.CNGN).approve(address(router), RULE_EXIT_CNGN);
        router.fiatToUsdc(id, RULE_EXIT_CNGN, 0, holder);
        vm.stopPrank();
        _roll(2);
    }

    function _assertWithinShare(Res memory on, Res memory off, uint256 usdIn) internal pure {
        assertLe(_gain(on, off) * BPS, usdIn * MAX_SHARE_BPS, "the gain is within its share of the mint");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The sale before and after                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Minting and selling the vFiat back in the same block returns no more than was paid in, and the desk
    /// fills nothing
    function test_heldMint_returnsNoMoreThanWasPaidInTheSameBlock() public {
        _start();
        _post(0, _auditedPrice());
        uint256 usdIn = 20_000e6;
        uint256 hubBefore = _hU(id);
        uint256 fiat = _buy(usdIn);
        uint256 out = _sell(fiat);
        assertEq(_hU(id), hubBefore, "the desk filled nothing");
        assertLe(out, usdIn, "the same-block sale returns no more than was paid in");
    }

    /// @dev One block after the mint the reverse mark has not decayed, so the door is shut and the sale goes
    /// through the ordinary exit
    function test_heldMint_returnsNoMoreThanWasPaidWhileTheDoorIsShut() public {
        _start();
        _post(0, _auditedPrice());
        uint256 usdIn = 20_000e6;
        uint256 hubBefore = _hU(id);
        uint256 fiat = _buy(usdIn);
        _nextBlock();
        uint256 out = _sell(fiat);
        assertEq(_hU(id), hubBefore, "the door is shut, so the desk filled nothing");
        assertLe(out, usdIn, "the shut-door sale returns no more than was paid in");
    }

    /// @dev Once the mark has decayed the door pays the pushed street price, but the desk's cap on its effect on
    /// nav() clips both the forward fill at the mint and the reverse fill at the sale. The 20,000 USDC round trip
    /// returns more than with the desk off and, with the cap on, less than was paid in; without the cap it returned
    /// more than was paid in
    function test_heldMint_returnsLessThanWasPaidButMoreThanDeskOffUnderTheCap() public {
        _start();
        uint256 usdIn = 20_000e6;
        (Res memory on, Res memory off) = _pair(usdIn, 0, _auditedPrice(), NO_INTERLOPER, 0);
        assertGt(on.hubPaid, 0, "the desk filled the sale");
        assertGt(on.hold, 1 days, "the door re-opened after a wait, not at once");
        assertEq(on.out, 19_967_558_581, "desk on: what the capped desk returns");
        assertLt(on.out, usdIn, "desk on: the cap leaves the sale below what was paid in");
        assertGt(on.out, off.out, "desk on: the sale still returns more than desk off");
        assertLt(off.out, usdIn, "desk off: the same trade loses");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The gain against the mint               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev From one snapshot per size, the gain over the desk-off result stays within its share of the mint for
    /// mints of 500 to 30,000 USDC
    function test_heldMint_gainStaysWithinItsShareOfTheMint() public {
        _start();
        uint256 pRev = _auditedPrice();
        uint256[7] memory sizes = [uint256(500e6), 1_000e6, 2_000e6, 5_000e6, 10_000e6, 20_000e6, 30_000e6];
        uint256 snap = vm.snapshotState();
        for (uint256 i = 0; i < sizes.length; i++) {
            snap = _restore(snap);
            (Res memory on, Res memory off) = _pair(sizes[i], 0, pRev, NO_INTERLOPER, 0);
            assertGt(on.hubPaid, 0, "not vacuous: the desk filled the sale");
            assertGt(_gain(on, off), 0, "not vacuous: the desk gains over desk off");
            _assertWithinShare(on, off, sizes[i]);
        }
    }

    /// @dev At the sizes where the premium of a sale through the open door over the ordinary exit was measured,
    /// the held mint's gain is at or under it
    function test_heldMint_gainIsAtOrUnderTheReversePremium() public {
        _start();
        uint256 pRev = _auditedPrice();
        uint256[4] memory sizes = [uint256(500e6), 2_000e6, 5_000e6, 10_000e6];
        uint256[4] memory premiums =
            [REVERSE_PREMIUM_500, REVERSE_PREMIUM_2_000, REVERSE_PREMIUM_5_000, REVERSE_PREMIUM_10_000];
        uint256 snap = vm.snapshotState();
        for (uint256 i = 0; i < sizes.length; i++) {
            snap = _restore(snap);
            (Res memory on, Res memory off) = _pair(sizes[i], 0, pRev, NO_INTERLOPER, 0);
            assertLe(_gain(on, off), premiums[i], "the gain is at or under the reverse premium at this size");
        }
    }

    /// @dev An exact-out mint of the vFiat a 20,000 USDC exact-in mint buys has the same bound
    function test_heldMint_exactOutMintStaysWithinItsShare() public {
        _start();
        uint256 pRev = _auditedPrice();
        uint256 usdIn = 20_000e6;
        uint256 snap = vm.snapshotState();
        (uint256 fiatOut,) = _mint(usdIn, 0);
        snap = _restore(snap);
        (Res memory on, Res memory off) = _pair(usdIn, fiatOut, pRev, NO_INTERLOPER, 0);
        assertGt(on.hubPaid, 0, "not vacuous: the desk filled the sale");
        assertApproxEqRel(on.paid, usdIn, EXACT_OUT_TOLERANCE, "the exact-out mint paid about the exact-in amount");
        assertLe(_gain(on, off) * BPS, on.paid * MAX_SHARE_BPS, "the gain is within its share of what was paid");
    }

    /// @dev Inside the launch rule (the reverse price four fees below the launch street price, the hub at a
    /// quarter of the provision) the gain of an 8,000 USDC held mint stays under the acceptance line
    function test_heldMint_insideTheLaunchRuleStaysUnderTheAcceptanceLine() public {
        _start();
        uint256 pRev = _rulePrice();
        _enterTheLaunchRule();
        uint256 usdIn = 8_000e6;
        (Res memory on, Res memory off) = _pair(usdIn, 0, pRev, NO_INTERLOPER, 0);
        assertGt(on.hubPaid, 0, "not vacuous: the desk filled the sale");
        assertGt(on.out, usdIn, "inside the rule the sale still returns more than was paid in");
        assertLt(off.out, usdIn, "desk off: the same trade loses");
        assertLe(_gain(on, off) * BPS, PROVISION * ACCEPTANCE_BPS, "the gain is at or under the acceptance line");
        _assertWithinShare(on, off, usdIn);
    }

    /// @dev From 100 USDC to the rule's capacity, the gain stays within its share of the mint, to one raw unit
    /// @dev Unoptimized, 1,000 runs took 3.28 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_heldMint_gainStaysWithinItsShareOfTheMint(uint256 usdIn) public {
        usdIn = bound(usdIn, MIN_MINT, RULE_CAPACITY);
        _start();
        (Res memory on, Res memory off) = _pair(usdIn, 0, _auditedPrice(), NO_INTERLOPER, 0);
        assertLe(on.out, off.out + usdIn * MAX_SHARE_BPS / BPS + 1, "the gain is within its share of the mint");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Other users' flow                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Another user's expansion at mid-hold lowers the street price again, so the door stays shut at the
    /// planned sale time and the desk-on result equals the desk-off result
    function test_heldMint_anExpansionMidHoldKeepsTheDoorShut() public {
        _start();
        uint256 usdIn = 20_000e6;
        (Res memory on, Res memory off) = _pair(usdIn, 0, _auditedPrice(), INTERLOPER_EXPANDS, INTERLOPER_USD);
        assertEq(on.hubPaid, 0, "the door stayed shut");
        assertEq(on.out, off.out, "desk on equals desk off");
        assertLt(on.out, usdIn, "the sale returns less than was paid in");
    }

    /// @dev Another user's exit at mid-hold raises the street price and the mark. The desk-on sale then returns
    /// less than in the undisturbed hold, and the gain over the desk-off result stays within its share of the mint
    function test_heldMint_anExitMidHoldCutsWhatTheSaleReturns() public {
        _start();
        uint256 pRev = _auditedPrice();
        uint256 usdIn = 20_000e6;
        uint256 snap = vm.snapshotState();
        (Res memory onClean,) = _pair(usdIn, 0, pRev, NO_INTERLOPER, 0);
        _restore(snap);
        (Res memory onExit, Res memory offExit) = _pair(usdIn, 0, pRev, INTERLOPER_EXITS, INTERLOPER_USD);
        assertGt(onExit.hubPaid, 0, "not vacuous: the desk filled the sale");
        assertEq(onExit.out, 19_922_362_846, "what the capped desk returns after the exit");
        assertLt(onExit.out, usdIn, "the cap leaves the sale below what was paid in");
        assertLt(onExit.out, onClean.out, "the sale returns less than in the undisturbed hold");
        _assertWithinShare(onExit, offExit, usdIn);
    }
}
