// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The bound of Cyfrin #38 on the pinned Base fork, with the real PSM3 and Morpho Prime: any holder can
/// empty PSM3's USDC pocket, and while it is empty sUSDS refuses the pull `fund` asks of it, so the caller of a
/// payout chooses whether sUSDS pays. The choice moves no value, because each pull is neutral for the venue it
/// lands on within `AYC_WITHDRAW_FRICTION_MAX`, and a payout that the venues ahead of sUSDS cannot cover reverts
/// with `Core__VenueCannotPay`
/// @dev The pocket is emptied the way a holder would: a swap of sUSDS for USDC through PSM3's own `swapExactOut`.
/// The swapper's sUSDS is a plain token balance set with `deal`, and nothing in PSM3 or the core is written. The
/// core is the real one and the share vault is this contract, which draws from the float
contract AYCSusdsPocketForkTest is ForkFixture {
    uint256 internal constant FLOAT = 400_000e6;
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;
    uint256 internal constant SUSDS_DEPLOYED = 30_000e6;
    // The venue listed second is bound by the ramp's initial share of the AUM, which is 20,000e6 on this float
    uint256 internal constant PRIME_DEPLOYED = 15_000e6;
    uint256 internal constant MAX_PULL = 14_000e6;
    // sUSDS and Prime each take at most one pull in the payouts below
    uint256 internal constant PULLS = 2;

    IERC20 internal constant USDC = IERC20(Addresses.USDC);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    MetaVifi internal meta;
    SusdsAdapter internal susds;
    ERC4626Adapter internal prime;
    address internal swapper = makeAddr("pocketSwapper");

    /// @dev What a venue shows before and after a payout
    struct Venue {
        uint256 live;
        uint256 marked;
        uint256 principal;
    }

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(address(this));
        fundUSDC(address(this), FLOAT);
        USDC.approve(address(meta), type(uint256).max);
        meta.putFloat(FLOAT);
        meta.setKeeper(address(this));
        susds = new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
        prime = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
    }

    /// @dev Lists the venues in the order asked and funds them. The venue listed first is exempt from the ramp
    function _fund(bool susdsFirst) internal {
        if (susdsFirst) {
            _list(address(susds), type(uint256).max);
            _list(address(prime), PRIME_DEPLOYED);
        } else {
            _list(address(prime), type(uint256).max);
            _list(address(susds), PRIME_DEPLOYED);
        }
        meta.deployIdle(address(susds), susdsFirst ? SUSDS_DEPLOYED : PRIME_DEPLOYED);
        meta.deployIdle(address(prime), PRIME_DEPLOYED);
    }

    function _list(address venue, uint256 cap) internal {
        meta.listAdapter(
            venue,
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    /// @dev Swaps sUSDS for USDC through PSM3 until the pocket holds `left`, as any holder of sUSDS can
    function _drainPocketTo(uint256 left) internal {
        uint256 held = susds.withdrawableNow();
        if (held <= left) return;
        uint256 out = held - left;
        uint256 maxIn = PSM.previewSwapExactOut(Addresses.SUSDS, Addresses.USDC, out);
        deal(Addresses.SUSDS, swapper, maxIn);
        vm.startPrank(swapper);
        IERC20(Addresses.SUSDS).approve(Addresses.PSM3, maxIn);
        PSM.swapExactOut(Addresses.SUSDS, Addresses.USDC, out, maxIn, swapper, 0);
        vm.stopPrank();
        assertEq(susds.withdrawableNow(), left, "fixture: the pocket holds what was left in it");
    }

    function _read(BaseAYCAdapter venue) internal view returns (Venue memory v) {
        v.live = venue.valuationInUSDC();
        v.marked = meta.aycMarked(address(venue));
        v.principal = venue.principal();
    }

    function _idle() internal view returns (uint256) {
        return USDC.balanceOf(address(meta));
    }

    /// @dev The change in what a venue shows over its watermark, which a neutral pull leaves alone
    function _gapMoved(Venue memory before, Venue memory afterPull) internal pure returns (uint256) {
        int256 was = int256(before.live) - int256(before.marked);
        int256 now_ = int256(afterPull.live) - int256(afterPull.marked);
        return uint256(was > now_ ? was - now_ : now_ - was);
    }

    /*  the payout skips sUSDS  */

    /// @dev With the pocket empty, sUSDS is listed ahead of Prime and refuses its pull, so Prime pays the whole of it.
    /// sUSDS keeps its position, its basis and its watermark to the unit, and Prime's pull is neutral
    function test_payout_skipsSusdsWhileThePocketIsEmpty() public {
        _fund(true);
        _drainPocketTo(0);
        uint256 amount = _idle() + 5_000e6;
        Venue memory susdsBefore = _read(susds);
        Venue memory primeBefore = _read(prime);
        uint256 balanceBefore = USDC.balanceOf(address(this));

        meta.drawFloat(amount);

        Venue memory susdsAfter = _read(susds);
        Venue memory primeAfter = _read(prime);
        assertEq(susdsAfter.live, susdsBefore.live, "sUSDS paid nothing");
        assertEq(susdsAfter.marked, susdsBefore.marked, "its watermark did not move");
        assertEq(susdsAfter.principal, susdsBefore.principal, "nor its basis");
        assertGe(primeBefore.live - primeAfter.live, 5_000e6, "Prime paid the pull");
        assertLe(primeBefore.live - primeAfter.live, 5_000e6 + AYC_WITHDRAW_FRICTION_MAX, "within the friction bound");
        assertLe(_gapMoved(primeBefore, primeAfter), AYC_WITHDRAW_FRICTION_MAX, "and Prime's pull is neutral");
        assertEq(meta.pendingGain(), 0, "nothing is carried");
        assertEq(USDC.balanceOf(address(this)) - balanceBefore, amount, "the caller is paid the whole amount");
    }

    /// @dev The pocket holds anything from nothing to twice the pull. Whichever of the two venues pays, each pull is
    /// neutral for its venue within AYC_WITHDRAW_FRICTION_MAX, and the venues give up no more than the payout plus
    /// that friction for each pull
    /// @dev Unoptimized, 1,000 runs took 3.88 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_payout_everyPullIsNeutralWhateverThePocketHolds(
        uint256 pullSeed,
        uint256 leftSeed,
        bool susdsFirst
    ) public {
        uint256 pull = bound(pullSeed, 1e6, MAX_PULL);
        _fund(susdsFirst);
        _drainPocketTo(bound(leftSeed, 0, 2 * pull));
        uint256 amount = _idle() + pull;
        Venue memory susdsBefore = _read(susds);
        Venue memory primeBefore = _read(prime);
        uint256 valueBefore = _idle() + susdsBefore.live + primeBefore.live;
        uint256 balanceBefore = USDC.balanceOf(address(this));

        meta.drawFloat(amount);

        Venue memory susdsAfter = _read(susds);
        Venue memory primeAfter = _read(prime);
        uint256 paid = USDC.balanceOf(address(this)) - balanceBefore;
        uint256 valueAfter = _idle() + susdsAfter.live + primeAfter.live;
        assertEq(paid, amount, "the caller is paid the whole amount");
        assertLe(valueBefore - valueAfter, paid + PULLS * AYC_WITHDRAW_FRICTION_MAX, "the payout moves no value");
        assertLe(_gapMoved(susdsBefore, susdsAfter), AYC_WITHDRAW_FRICTION_MAX, "the sUSDS pull is neutral");
        assertLe(_gapMoved(primeBefore, primeAfter), AYC_WITHDRAW_FRICTION_MAX, "the Prime pull is neutral");
        assertEq(meta.pendingGain(), 0, "nothing is carried");
    }

    /*  a payout the venues ahead cannot cover  */

    /// @dev The planned order: Prime first, sUSDS second. The payout asks for more than idle USDC and Prime hold, so it
    /// needs sUSDS, whose pocket is empty. It reverts with Core__VenueCannotPay and the books stay as they were
    function test_payout_revertsWhenTheVenuesAheadCannotCoverAndThePocketIsEmpty() public {
        _fund(false);
        _drainPocketTo(0);
        uint256 idle = _idle();
        Venue memory primeBefore = _read(prime);
        Venue memory susdsBefore = _read(susds);
        uint256 amount = idle + primeBefore.live + 1_000e6;

        (bool ok, bytes memory ret) = address(meta).call(abi.encodeCall(MetaVifi.drawFloat, (amount)));

        assertFalse(ok, "the payout reverts");
        assertEq(bytes4(ret), Errors.Core__VenueCannotPay.selector, "with Core__VenueCannotPay");
        bytes memory args = new bytes(ret.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = ret[i + 4];
        }
        (uint256 idleAtRevert, uint256 owed,) = abi.decode(args, (uint256, uint256, bytes));
        assertEq(owed, amount, "it names the amount owed");
        assertApproxEqAbs(
            idleAtRevert, idle + primeBefore.live, AYC_WITHDRAW_FRICTION_MAX, "and what Prime paid before"
        );
        assertEq(_read(prime).live, primeBefore.live, "the revert undid Prime's pull");
        assertEq(_read(susds).live, susdsBefore.live, "and left sUSDS alone");
    }

    /// @dev CONTROL. The same payout with the pocket full is paid, so the empty pocket is what makes it revert
    function test_control_theSamePayoutIsPaidWhileThePocketHolds() public {
        _fund(false);
        Venue memory primeBefore = _read(prime);
        uint256 amount = _idle() + primeBefore.live + 1_000e6;
        console.log("pocket (raw USDC)", susds.withdrawableNow());
        assertGt(susds.withdrawableNow(), 1_000e6, "fixture: the pocket can pay the rest");

        uint256 balanceBefore = USDC.balanceOf(address(this));
        meta.drawFloat(amount);
        assertEq(USDC.balanceOf(address(this)) - balanceBefore, amount, "the caller is paid");
    }
}
