// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice `deployIdle` leaves at least `floatBufferFloor()` of idle USDC in the core, with or without an open
/// redemption reservation, and the venue's exposure cap keeps binding first.
/// @dev The dollars a fulfilled epoch reserves are idle USDC like any other, so they may be deployed. Whether they
/// may sit in a venue is an open question, and these tests pin only what the code does today.
contract AycBufferFloorTest is ForkFixture {
    bytes4 internal constant FLOOR_BREACHED = bytes4(keccak256("AYC__BufferFloorBreached(uint256,uint256,uint256)"));

    uint256 internal constant DEPOSIT = 10_000e6;
    uint256 internal constant CAP = 6_000e6;
    uint256 internal constant FLOOR_DIVISOR = 100;

    MetaVifi internal metaVifi;
    ViFiLens internal lens;
    VifiUSDC internal vault;
    /// @dev Capped at CAP, so the cap binds before the floor.
    FaultyAYCAdapter internal capped;
    /// @dev Capped far above the float, so only the floor binds.
    FaultyAYCAdapter internal wide;
    uint256 internal shares;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        lens = _deployLens(metaVifi);
        capped = new FaultyAYCAdapter(address(metaVifi), Addresses.USDC);
        wide = new FaultyAYCAdapter(address(metaVifi), Addresses.USDC);
        _listAboveTheRamp(
            metaVifi,
            address(capped),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        _listAboveTheRamp(
            metaVifi,
            address(wide),
            DataTypes.AdmissionParams(
                OPEN_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);
        vault = newVault(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));

        fundUSDC(lp, DEPOSIT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        shares = vault.deposit(DEPOSIT, lp);
        vm.stopPrank();
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(metaVifi));
    }

    /// @dev Queues `part` of the shares and prices the epoch, which reserves the matching dollars.
    function _reserve(uint256 part) internal {
        vm.prank(lp);
        vault.requestRedeem(part, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
    }

    function _expectFloorRefusal(uint256 idle, uint256 amount, uint256 floor_) internal {
        vm.expectRevert(abi.encodeWithSelector(FLOOR_BREACHED, idle, amount, floor_));
    }

    function _expectCapRefusal(FaultyAYCAdapter venue, uint256 amount, uint256 cap) internal {
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYC__ExposureCapExceeded.selector, address(venue), venue.principal(), amount, cap
            )
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The ruled bound                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_setUp_floorIsOnePercentOfTheFloat() public view {
        assertEq(metaVifi.aU(), DEPOSIT, "the vault's dollars are the float");
        assertEq(lens.floatBufferFloor(), DEPOSIT / FLOOR_DIVISOR, "and the floor is one percent of the NAV");
        assertEq(_idle(), DEPOSIT, "all of it is idle");
    }

    /// @dev Cap 6,000, floor 100, 4,000 reserved: the cap binds first and the deposit leaves 4,000 idle, above the
    /// floor.
    function test_deployIdle_deploysUpToTheCapWhileAnEpochIsOpen() public {
        _reserve(shares * 4 / 10);
        assertEq(metaVifi.aResU(), 4_000e6, "fixture: a fulfilled epoch holds 4,000");
        uint256 floor_ = lens.floatBufferFloor();

        metaVifi.deployIdle(address(capped), CAP);

        assertEq(capped.principal(), CAP, "the venue took the whole cap");
        assertEq(_idle(), DEPOSIT - CAP, "and the rest is idle");
        assertGe(_idle(), floor_, "above the floor");
        assertEq(metaVifi.aResU(), 4_000e6, "the reservation is unchanged");
    }

    /// @dev The ruled bound: with an open reservation, a deposit may take idle USDC down to the floor and no lower.
    /// 9,500 are reserved, only 500 are unreserved, and 9,900 still deploy: the reserved dollars are not held back.
    function test_deployIdle_takesIdleDownToTheFloorExactly() public {
        _reserve(shares * 95 / 100);
        assertEq(metaVifi.aResU(), 9_500e6, "fixture: a fulfilled epoch holds 9,500");
        uint256 floor_ = lens.floatBufferFloor();
        uint256 idle = _idle();

        metaVifi.deployIdle(address(wide), idle - floor_);

        assertEq(_idle(), floor_, "idle USDC sits exactly on the floor");
        assertEq(metaVifi.aResU(), 9_500e6, "and the reservation stayed whole");
        assertGe(metaVifi.maxDraw(), metaVifi.aResU(), "the float still covers it");
    }

    /// @dev One raw unit past the bound is refused with the idle balance, the amount and the floor.
    function test_deployIdle_refusesOneUnitBelowTheFloor() public {
        _reserve(shares * 95 / 100);
        uint256 floor_ = lens.floatBufferFloor();
        uint256 idle = _idle();
        uint256 aUBefore = metaVifi.aU();

        _expectFloorRefusal(idle, idle - floor_ + 1, floor_);
        metaVifi.deployIdle(address(wide), idle - floor_ + 1);

        assertEq(_idle(), idle, "no USDC moved");
        assertEq(metaVifi.aU(), aUBefore, "and the float is untouched");
        assertEq(wide.principal(), 0);
    }

    /// @dev A second deployment cannot spend the floor the first one left.
    function test_deployIdle_aSecondDeploymentCannotSpendTheFloor() public {
        uint256 floor_ = lens.floatBufferFloor();
        metaVifi.deployIdle(address(wide), DEPOSIT - floor_ - 1e6);

        _expectFloorRefusal(floor_ + 1e6, 1e6 + 1, floor_);
        metaVifi.deployIdle(address(wide), 1e6 + 1);

        metaVifi.deployIdle(address(wide), 1e6);
        assertEq(_idle(), floor_, "the last deposit stops on the floor");
    }

    /// @dev Without a reservation the same bound holds.
    function test_deployIdle_refusesTheWholeFloatWithNoReservation() public {
        _expectFloorRefusal(DEPOSIT, DEPOSIT, lens.floatBufferFloor());
        metaVifi.deployIdle(address(wide), DEPOSIT);
    }

    /// @dev A donation to the core adds room by exactly its amount.
    function test_deployIdle_aDonationRaisesTheRoomByItsAmount() public {
        uint256 floor_ = lens.floatBufferFloor();
        deal(Addresses.USDC, address(metaVifi), DEPOSIT + 7e6);

        metaVifi.deployIdle(address(wide), DEPOSIT + 7e6 - floor_);

        assertEq(_idle(), floor_);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The exposure cap, unchanged               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One unit over the cap is refused by the cap while the floor still has room.
    function test_deployIdle_capStillRefusesOneUnitOver() public {
        _expectCapRefusal(capped, CAP + 1, CAP);
        metaVifi.deployIdle(address(capped), CAP + 1);

        metaVifi.deployIdle(address(capped), CAP - 1);
        _expectCapRefusal(capped, 2, CAP);
        metaVifi.deployIdle(address(capped), 2);
        metaVifi.deployIdle(address(capped), 1);
        assertEq(capped.principal(), CAP);
    }

    /// @dev A deposit that breaks both bounds is refused by the cap, so the cap check fires first.
    function test_deployIdle_theCapIsCheckedBeforeTheFloor() public {
        _expectCapRefusal(capped, DEPOSIT, CAP);
        metaVifi.deployIdle(address(capped), DEPOSIT);
    }

    /// @dev The hub push bound is still the unreserved float less the floor.
    function test_deployableFloat_isStillTheUnreservedFloatLessTheFloor() public {
        _reserve(shares * 4 / 10);
        assertEq(metaVifi.deployableFloat(), lens.unreservedFloat() - lens.floatBufferFloor());
        assertEq(metaVifi.deployableFloat(), DEPOSIT - 4_000e6 - DEPOSIT / FLOOR_DIVISOR);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Fuzz                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Over any reservation size and three deployments into the two venues, idle USDC never ends below the
    /// floor. Each region reverts with its own exact error: the cap first, then the floor.
    function test_fuzz_deployIdle_neverLeavesIdleBelowTheFloor(
        uint256 reserveSeed,
        uint256 first,
        uint256 second,
        uint256 third
    ) public {
        reserveSeed = bound(reserveSeed, 0, DEPOSIT);
        if (reserveSeed != 0) _reserve(Math.mulDiv(shares, reserveSeed, DEPOSIT));
        uint256 floor_ = lens.floatBufferFloor();

        _deployAndCheck(wide, bound(first, 0, DEPOSIT), OPEN_CAP, floor_);
        _deployAndCheck(capped, bound(second, 0, DEPOSIT), CAP, floor_);
        _deployAndCheck(wide, bound(third, 0, DEPOSIT), OPEN_CAP, floor_);

        assertGe(_idle(), floor_, "idle USDC never ends below the floor");
    }

    function _deployAndCheck(FaultyAYCAdapter venue, uint256 amount, uint256 cap, uint256 floor_) internal {
        uint256 idle = _idle();
        uint256 principal = venue.principal();
        if (amount > cap || principal > cap - amount) {
            _expectCapRefusal(venue, amount, cap);
        } else if (idle < amount || idle - amount < floor_) {
            _expectFloorRefusal(idle, amount, floor_);
        }
        metaVifi.deployIdle(address(venue), amount);
    }
}
