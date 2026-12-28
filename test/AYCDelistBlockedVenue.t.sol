// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {PausableRedeemVault} from "test/utils/AdversarialVaults.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {DelistVenueFixture} from "test/utils/DelistVenueFixture.sol";

/// @notice A venue the core has emptied whose vault refuses redemptions while the adapter holds shares worth real
/// USDC. Runs on a local chain and needs no RPC. The real core and the real `ERC4626Adapter` are used, and the venue
/// is emptied through the core's own payout path, so its basis, watermark and valuation are all zero. Any address can
/// then send the adapter shares. The sweep cannot redeem them, and a failed sweep does not stop the delisting: the
/// venue leaves the registry, `AdapterSweepFailed` names the reason, and the shares stay in the adapter until a
/// relisting and a second delisting redeem them to the core
contract AYCDelistBlockedVenueTest is DelistVenueFixture {
    // The first four bytes of the revert data of `require(cond, "text")`
    bytes4 internal constant ERROR_STRING = bytes4(keccak256("Error(string)"));
    // A deposit under the listing bound of the core's USDC, a gain ceiling above the gift, and the vault's rounding
    uint256 internal constant DEPOSIT = 100e6;
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant ROUNDING = 2;

    PausableRedeemVault internal vault;
    ERC4626Adapter internal adapter;

    function setUp() public override {
        _setUpCore();
        vault = new PausableRedeemVault(USDC_TOKEN);
        adapter = _emptyVenue(IERC4626(address(vault)));
    }

    /// @dev A gift to the adapter of an emptied venue does not stop the delisting while the venue's redemptions
    /// are off
    function test_delistAdapter_delistsAPausedVenueAndLeavesTheGiftInTheAdapter() public {
        _gift(vault, address(adapter), GIFT);
        assertEq(IBaseAYCAdapter(address(adapter)).valuationInUSDC(), 0, "the valuation still reads zero");
        assertGt(vault.previewRedeem(vault.balanceOf(address(adapter))), 0, "the balance is worth USDC");
        vault.setPaused(true);
        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));

        vm.recordLogs();
        _delist(address(adapter));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(meta.adapterCount(), 0, "the venue is delisted although it cannot redeem");
        assertEq(aycValueOf(meta), 0, "and the registry reads zero");
        assertEq(vault.balanceOf(address(adapter)), GIFT, "the gift stays in the adapter");
        assertEq(USDC_TOKEN.balanceOf(address(meta)), idleBefore, "and the core received nothing");
        (address failed, bytes4 reason) = _sweepFailed(logs);
        assertEq(failed, address(adapter), "the event names the adapter");
        assertEq(reason, ERROR_STRING, "and carries the first four bytes of the vault's revert");
        bytes32[] memory topics = _coreTopics(logs);
        assertEq(topics.length, 2, "the core emits the delisting and the failed sweep");
        assertEq(topics[0], DELISTED_TOPIC);
        assertEq(topics[1], SWEEP_FAILED_TOPIC);
        assertEq(_count(topics, SWEPT_TOPIC), 0, "a failed sweep does not report a payment");
    }

    /// @dev The remedy: once the venue pays again, the Curator lists the same adapter at a zero cap and delists it,
    /// and the sweep redeems the gift to the core as idle USDC
    function test_delistAdapter_aRelistingAndASecondDelistingRecoverTheGift() public {
        _gift(vault, address(adapter), GIFT);
        vault.setPaused(true);
        _delist(address(adapter));
        assertEq(vault.balanceOf(address(adapter)), GIFT, "the gift waits in the adapter");

        vault.setPaused(false);
        _list(address(adapter), _params(0));
        assertEq(meta.adapterCount(), 1, "the adapter is listed again at a zero cap");
        assertEq(IBaseAYCAdapter(address(adapter)).valuationInUSDC(), 0, "and counts nothing");
        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));
        vm.recordLogs();
        _delist(address(adapter));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(meta.adapterCount(), 0, "the second delisting goes through");
        assertEq(USDC_TOKEN.balanceOf(address(meta)) - idleBefore, GIFT, "and the sweep returns the gift to the core");
        assertEq(vault.balanceOf(address(adapter)), 0, "no share is left");
        assertEq(meta.aycMarked(address(adapter)), 0, "no watermark is set");
        assertEq(IBaseAYCAdapter(address(adapter)).principal(), 0, "and no basis");
        bytes32[] memory topics = _coreTopics(logs);
        assertEq(_count(topics, SWEPT_TOPIC), 1, "the payment is reported");
        assertEq(_count(topics, SWEEP_FAILED_TOPIC), 0, "and nothing failed");
    }

    /// @dev The relisting that recovers a gift keeps a zero cap, and at a zero cap the Allocator cannot deposit
    function test_delistAdapter_aRelistingAtAZeroCapTakesNoDeposit() public {
        _gift(vault, address(adapter), GIFT);
        vault.setPaused(true);
        _delist(address(adapter));
        vault.setPaused(false);
        _list(address(adapter), _params(0));

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(adapter), 0, 1, 0));
        meta.deployIdle(address(adapter), 1);
    }

    /// @dev Why the relisting takes no deposit: a deposit gives the adapter a basis, and the stranded gift then
    /// reads as venue value above that basis, up to the gain ceiling, where it read zero before
    function test_delistAdapter_aDepositIntoTheRelistedVenueMakesTheGiftReadAsGain() public {
        _gift(vault, address(adapter), GIFT);
        vault.setPaused(true);
        _delist(address(adapter));
        vault.setPaused(false);
        // The listing bound is a share of the core's USDC, which the emptied venue left at zero
        fundUSDC(address(this), PRINCIPAL);
        meta.putFloat(PRINCIPAL);
        _list(
            address(adapter),
            DataTypes.AdmissionParams(
                DEPOSIT, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        assertEq(IBaseAYCAdapter(address(adapter)).valuationInUSDC(), 0, "before a deposit the gift reads zero");

        meta.deployIdle(address(adapter), DEPOSIT);

        assertEq(IBaseAYCAdapter(address(adapter)).principal(), DEPOSIT, "the deposit is the basis");
        assertApproxEqAbs(
            IBaseAYCAdapter(address(adapter)).valuationInUSDC(),
            DEPOSIT + GIFT,
            ROUNDING,
            "and the gift reads as value above it"
        );
    }

    /// @dev Control: the same state with redemptions open delists and sweeps the gift to the core
    function test_delistAdapter_delistsAndSweepsTheGiftWhileTheVenueCanRedeem() public {
        _gift(vault, address(adapter), GIFT);
        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));
        vm.recordLogs();
        _delist(address(adapter));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(meta.adapterCount(), 0, "the delisting went through");
        assertEq(USDC_TOKEN.balanceOf(address(meta)) - idleBefore, GIFT, "and the sweep returned the gift");
        bytes32[] memory topics = _coreTopics(logs);
        assertEq(_count(topics, SWEPT_TOPIC), 1, "the payment is reported");
        assertEq(_count(topics, SWEEP_FAILED_TOPIC), 0, "and nothing failed");
    }

    /// @dev A venue with redemptions off and no gift delists, since the sweep has nothing to redeem
    function test_delistAdapter_delistsAPausedVenueThatHoldsNoShares() public {
        vault.setPaused(true);
        vm.recordLogs();
        _delist(address(adapter));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(meta.adapterCount(), 0, "the paused venue delists");
        bytes32[] memory topics = _coreTopics(logs);
        assertEq(_count(topics, SWEPT_TOPIC), 1, "the sweep paid nothing");
        assertEq(_count(topics, SWEEP_FAILED_TOPIC), 0, "and did not fail");
    }

    /// @dev One share unit worth one raw USDC unit does not block the delisting, so the gift costs a sender its
    /// unit for nothing. The venue delists and the unit stays in the adapter
    function test_delistAdapter_aGiftOfOneRawUnitDoesNotBlockAPausedVenue() public {
        uint256 shares = _gift(vault, address(adapter), 1);
        assertEq(shares, 1, "one share unit");
        assertEq(vault.previewRedeem(shares), 1, "worth one raw USDC unit");
        vault.setPaused(true);

        _delist(address(adapter));
        assertEq(meta.adapterCount(), 0, "the venue is delisted");
        assertEq(vault.balanceOf(address(adapter)), 1, "and the unit stays in the adapter");
    }
}

/// @notice The same state through the Curator's real delay. Every test above runs again with each Curator door
/// scheduled and executed after the delay, and one more counts what the recovery of a gift costs the Curator
contract AYCDelistBlockedVenueDelayedTest is AYCDelistBlockedVenueTest {
    uint32 internal constant CURATOR_DELAY = 2 days;

    address internal curator = makeAddr("curator");
    uint256 internal delayedOperations;

    function _deployCore() internal override returns (MetaVifi metaVifi) {
        governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: curator,
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: CURATOR_DELAY, grant: CURATOR_DELAY}),
            1 days
        );
        metaVifi = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        Addresses.USDC,
                        Addresses.POOL_MANAGER,
                        RR_MAX,
                        address(governance),
                        PAUSE_MAX,
                        DEFEND_WINDOW,
                        DEFEND_CAP_BPS,
                        _terminationParams(),
                        address(this)
                    )
                ),
                _rampParams()
            )
        );
        governance.bindMetaVifi(address(metaVifi));
    }

    function _list(address venue, DataTypes.AdmissionParams memory params) internal override {
        _asCurator(abi.encodeCall(MetaVifi.listAdapter, (venue, params)));
    }

    function _delist(address venue) internal override {
        _asCurator(abi.encodeCall(MetaVifi.delistAdapter, (venue)));
    }

    function _asCurator(bytes memory data) internal {
        vm.prank(curator);
        governance.schedule(address(meta), data, 0);
        vm.warp(vm.getBlockTimestamp() + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), data);
        delayedOperations++;
    }

    /// @dev After the delisting that left the gift behind, the recovery is two Curator operations, a listing and a
    /// delisting, each after the delay
    function test_delistAdapter_recoveringAGiftTakesTwoDelayedCuratorOperations() public {
        _gift(vault, address(adapter), GIFT);
        vault.setPaused(true);
        _delist(address(adapter));
        vault.setPaused(false);
        uint256 operationsBefore = delayedOperations;
        uint256 startedAt = vm.getBlockTimestamp();
        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));

        _list(address(adapter), _params(0));
        _delist(address(adapter));

        assertEq(delayedOperations - operationsBefore, 2, "a listing and a delisting");
        assertEq(vm.getBlockTimestamp() - startedAt, 2 * CURATOR_DELAY, "each after the delay");
        assertEq(USDC_TOKEN.balanceOf(address(meta)) - idleBefore, GIFT, "and the core holds the gift");
        assertEq(meta.adapterCount(), 0);
    }
}
