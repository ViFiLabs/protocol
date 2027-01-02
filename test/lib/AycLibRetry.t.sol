// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";

import {Test} from "@forge-std/Test.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";

import {AYC_FUND_RETRIES} from "src/lib/AycLib.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {Errors} from "src/utils/Errors.sol";

import {AycLibHarness} from "test/utils/AycLibHarness.sol";

import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";

import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";

/// @dev Two venues over one market: while the later one pays, the market moves under the earlier one. The later
/// venue's `_withdraw` calls back here, and the armed venue then stops answering or is left worth nothing
contract SharedMarketHarness is AycLibHarness {
    FaultyAYCAdapter internal starved;
    bool internal empties;

    constructor(IERC20 _usdc, DataTypes.RampParams memory _ramp) AycLibHarness(_usdc, _ramp) {}

    function arm(FaultyAYCAdapter venue, bool leaveItEmpty) external {
        starved = venue;
        empties = leaveItEmpty;
    }

    function reenter() external {
        if (empties) starved.lose(i_usdc.balanceOf(address(starved)));
        else starved.setUnreadable(true);
    }
}

/// @notice `AycLib.fund` asks a venue that refused its pull once more, after the later venues have paid
/// @dev Both venues hold 100 USDC unless a test says otherwise, and nothing is idle, so every payout comes
/// from the venues. A venue that reports zero while its real liquidity is below its value is the Morpho
/// Vaults V2 shape.
contract AycLibRetryTest is Test {
    AdapterAssetMock internal asset;
    SharedMarketHarness internal metaVifi;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;
    uint256 internal constant CAP = 100e6;

    // The reason a refusal carries is the first four bytes of the venue's revert, here the Error(string) selector
    bytes internal constant EXCEEDS_LIQUIDITY = hex"08c379a0";

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new SharedMarketHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 2 * CAP);
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.listAdapter(
            address(second),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.deployIdle(address(second), CAP);
        assertEq(asset.balanceOf(address(metaVifi)), 0, "nothing idle");
    }

    /// @dev The first venue reports zero and can really pay `liquid`. The second pays what it reports.
    function _partlyLiquid(uint256 firstLiquid, uint256 secondLiquid) internal {
        first.setLiquidityCap(firstLiquid);
        first.setLiquidityReport(0);
        second.setLiquidityCap(secondLiquid);
    }

    function _expectCannotPay(uint256 idle, uint256 owed, bytes memory reason) internal {
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, idle, owed, reason));
    }

    function _expectWithdrawals(FaultyAYCAdapter venue, uint64 count) internal {
        vm.expectCall(address(venue), abi.encodeWithSelector(BaseAYCAdapter.withdrawExact.selector), count);
    }

    /// @dev The second venue holds only 50 and pays all of it. The first can pay 60 but reports zero, so
    /// the first ask for 100 is refused. After the second venue has paid, the first is asked for the 50
    /// that are left.
    function test_fund_retriesAVenueThatRefusedTheWholeShortfall() public {
        second.lose(CAP / 2);
        metaVifi.setMarked(address(second), CAP / 2);
        _partlyLiquid(60e6, type(uint256).max);

        assertEq(metaVifi.fund(CAP), 0);

        assertEq(asset.balanceOf(address(metaVifi)), CAP);
        assertEq(first.principal(), CAP / 2, "the retry paid 50");
        assertEq(second.principal(), 0, "the second venue paid all it held");
        assertEq(metaVifi.aycMarked(address(first)), CAP / 2);
        assertEq(metaVifi.aycMarked(address(second)), 0);
    }

    function test_fund_retriesAVenueThatOverstatedItsLiquidity() public {
        second.lose(CAP / 2);
        metaVifi.setMarked(address(second), CAP / 2);
        first.setLiquidityCap(60e6);
        first.setLiquidityReport(type(uint256).max / 2);

        metaVifi.fund(CAP);

        assertEq(asset.balanceOf(address(metaVifi)), CAP);
        assertEq(first.principal(), CAP / 2);
        assertEq(second.principal(), 0);
    }

    /// @dev The retry pays through the same settle helper as the first ask: the watermark follows the value
    /// consumed, and a pull above the watermark is carried as pending gain. The first venue's watermark
    /// is set to 20, so 30 of the 50 it pays on the retry are carried.
    function test_fund_retryBooksThroughTheSettleHelper() public {
        second.lose(CAP / 2);
        metaVifi.setMarked(address(second), CAP / 2);
        metaVifi.setMarked(address(first), 20e6);
        _partlyLiquid(60e6, type(uint256).max);

        metaVifi.fund(CAP);

        assertEq(metaVifi.aycMarked(address(first)), 0, "the watermark fell by the value consumed");
        assertEq(metaVifi.pendingGain(), 30e6, "the part above the watermark is carried");
    }

    /// @dev The friction of the retry pull is returned with the rest.
    function test_fund_retryReturnsItsFriction() public {
        second.lose(CAP / 2);
        metaVifi.setMarked(address(second), CAP / 2);
        _partlyLiquid(60e6, type(uint256).max);
        first.setWithdrawalLoss(2);

        assertEq(metaVifi.fund(CAP), 2);
        assertEq(first.principal(), CAP / 2, "the basis follows the 50 paid");
        assertEq(metaVifi.aycMarked(address(first)), CAP / 2 - 2, "the watermark follows the 52 consumed");
    }

    /// @dev Two venues that both report zero while only partly liquid: nothing is paid on the first pass,
    /// the shortfall is unchanged, and there is no retry. This limit stays.
    function test_fund_twoZeroReportingPartlyLiquidVenuesStillRevert() public {
        first.setLiquidityCap(60e6);
        first.setLiquidityReport(0);
        second.setLiquidityCap(40e6);
        second.setLiquidityReport(0);

        _expectWithdrawals(first, 1);
        _expectWithdrawals(second, 1);
        _expectCannotPay(0, 90e6, EXCEEDS_LIQUIDITY);
        metaVifi.fund(90e6);
    }

    /// @dev The retry goes to the venue that refused, after a later venue has paid its part. The first can pay 60
    /// and reports zero, so the 80 asked of it is refused, and the second pays its 30: the 50 left fits the first
    function test_fund_retriesTheRefusedVenueAfterALaterVenuePaidItsPart() public {
        first.setLiquidityCap(60e6);
        first.setLiquidityReport(0);
        second.setLiquidityCap(30e6);

        _expectWithdrawals(first, 2);
        _expectWithdrawals(second, 1);
        metaVifi.fund(80e6);

        assertEq(asset.balanceOf(address(metaVifi)), 80e6);
        assertEq(first.principal(), CAP - 50e6, "the first venue paid the 50 left");
        assertEq(second.principal(), CAP - 30e6);
    }

    /// @dev A retry that is still above the refused venue's liquidity reverts, and the venue is asked
    /// once more, not again and again.
    function test_fund_aRetryAboveTheRefusedVenuesLiquidityRevertsAfterOneAsk() public {
        _partlyLiquid(60e6, 30e6);

        _expectWithdrawals(first, 2);
        _expectWithdrawals(second, 1);
        _expectCannotPay(30e6, CAP, EXCEEDS_LIQUIDITY);
        metaVifi.fund(CAP);
    }

    /// @dev The first venue refuses, and by the time the second has paid the first no longer answers. It is not
    /// asked to pay again, and the payout fails with the reason of its one real refusal
    function test_fund_aRefusedVenueThatGoesSilentBeforeTheRetryKeepsItsRefusalReason() public {
        _partlyLiquid(60e6, 30e6);
        second.setReentry(false, true);
        metaVifi.arm(first, false);

        _expectWithdrawals(first, 1);
        _expectWithdrawals(second, 1);
        _expectCannotPay(30e6, CAP, EXCEEDS_LIQUIDITY);
        metaVifi.fund(CAP);
    }

    /// @dev The same, with the first venue left worth nothing: there is nothing to ask it for
    function test_fund_aRefusedVenueLeftEmptyBeforeTheRetryKeepsItsRefusalReason() public {
        _partlyLiquid(60e6, 30e6);
        second.setReentry(false, true);
        metaVifi.arm(first, true);

        _expectWithdrawals(first, 1);
        _expectWithdrawals(second, 1);
        _expectCannotPay(30e6, CAP, EXCEEDS_LIQUIDITY);
        metaVifi.fund(CAP);
    }

    /// @dev A venue that refuses on friction is emptied in one full pull on the first ask. The retry does not
    /// repeat that full pull: it asks for the shortfall once and reports the refusal.
    function test_fund_theRetryDoesNotTryTheFullPull() public {
        asset.mint(address(first), 10e6);
        first.setWithdrawalLoss(3);
        first.setLiquidityReport(0);
        second.setLiquidityCap(30e6);

        // The first ask: the part pull and then the full pull. The retry: the part pull only.
        _expectWithdrawals(first, 3);
        _expectCannotPay(30e6, CAP, abi.encodePacked(Errors.AYCAdapter__WithdrawFrictionExceeded.selector));
        metaVifi.fund(CAP);
    }

    /// @dev A payout that the first pass pays makes no extra venue call: each venue is read and asked once.
    function test_fund_aPayoutTheFirstVenueCoversMakesOneVenueCall() public {
        vm.expectCall(address(first), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), 1);
        vm.expectCall(address(first), abi.encodeWithSelector(BaseAYCAdapter.withdrawableNow.selector), 1);
        _expectWithdrawals(first, 1);
        _expectWithdrawals(second, 0);
        vm.expectCall(address(second), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), 0);

        metaVifi.fund(60e6);
    }

    function test_fund_aPayoutThatNeedsTwoVenuesMakesOneCallToEach() public {
        first.setLiquidityCap(60e6);
        first.setLiquidityReport(60e6);

        vm.expectCall(address(first), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), 1);
        vm.expectCall(address(second), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), 1);
        _expectWithdrawals(first, 1);
        _expectWithdrawals(second, 1);

        metaVifi.fund(CAP);
        assertEq(first.principal(), 40e6);
        assertEq(second.principal(), 60e6);
    }

    /// @dev A refused venue is not asked again when the later venue covers the whole shortfall.
    function test_fund_aRefusedVenueIsNotAskedAgainOnceALaterVenueCoversTheShortfall() public {
        _partlyLiquid(60e6, CAP);

        vm.expectCall(address(first), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), 1);
        _expectWithdrawals(first, 1);
        _expectWithdrawals(second, 1);

        metaVifi.fund(CAP);
        assertEq(second.principal(), 0);
        assertEq(first.principal(), CAP);
    }

    function test_constants_theRetryIsOneAsk() public pure {
        assertEq(AYC_FUND_RETRIES, 1);
    }

    /// @dev Gas of a payout the first venue covers, measured around the call. Reported, not pinned.
    function test_fund_gasOfAOnePassPayout() public {
        uint256 gasBefore = gasleft();
        metaVifi.fund(60e6);
        emit log_named_uint("fund gas, one venue pays", gasBefore - gasleft());
    }

    /// @dev Gas of a payout the first venue refuses and the second covers, which the first pass pays.
    function test_fund_gasOfAPayoutWithARefusalAndNoRetry() public {
        _partlyLiquid(60e6, CAP);
        uint256 gasBefore = gasleft();
        metaVifi.fund(CAP);
        emit log_named_uint("fund gas, refusal and no retry", gasBefore - gasleft());
    }

    /// @dev Gas of the retry path: the refusal, the second venue's part payment, and the retry.
    function test_fund_gasOfTheRetryPath() public {
        second.lose(CAP / 2);
        metaVifi.setMarked(address(second), CAP / 2);
        _partlyLiquid(60e6, type(uint256).max);
        uint256 gasBefore = gasleft();
        metaVifi.fund(CAP);
        emit log_named_uint("fund gas, retry path", gasBefore - gasleft());
    }

    /// @dev Against a model of the walk: the first venue reports zero, the second reports its real
    /// liquidity. The payout succeeds exactly when the model says, and every raw unit is conserved.
    function test_fuzz_fund_matchesTheWalkModel(uint256 firstLiquidSeed, uint256 secondLiquidSeed, uint256 amountSeed)
        public
    {
        uint256 firstLiquid = bound(firstLiquidSeed, 0, CAP);
        uint256 secondLiquid = bound(secondLiquidSeed, 0, CAP);
        uint256 amount = bound(amountSeed, 1, 2 * CAP);
        _partlyLiquid(firstLiquid, secondLiquid);

        uint256 idle;
        bool refused;
        // First ask of the first venue: it is asked for the shortfall capped at its value, and reports zero.
        uint256 pull1 = amount < CAP ? amount : CAP;
        if (pull1 <= firstLiquid) idle += pull1;
        else refused = true;
        bool secondPaid;
        if (idle < amount) {
            uint256 need = amount - idle;
            uint256 pull2 = need < CAP ? need : CAP;
            if (secondLiquid != 0 && pull2 > secondLiquid) pull2 = secondLiquid;
            if (pull2 <= secondLiquid) {
                idle += pull2;
                secondPaid = true;
            }
        }
        if (idle < amount && refused && secondPaid) {
            uint256 need = amount - idle;
            uint256 pull3 = need < CAP ? need : CAP;
            if (pull3 <= firstLiquid) idle += pull3;
        }

        if (idle >= amount) {
            metaVifi.fund(amount);
            assertEq(asset.balanceOf(address(metaVifi)), idle, "the model's idle");
        } else {
            vm.expectPartialRevert(Errors.Core__VenueCannotPay.selector);
            metaVifi.fund(amount);
        }
        assertEq(
            asset.balanceOf(address(metaVifi)) + asset.balanceOf(address(first)) + asset.balanceOf(address(second)),
            2 * CAP,
            "no USDC is created or lost"
        );
    }

    /// @dev The retry is checked against the refused venue's own caps before it runs: the refused venue is asked for
    /// 80, refuses, a heavy venue then pays 30 and spends most of the gas, and the 1,371,429 gas the retry of the 50
    /// left needs is gone, so the payout reverts as a whole. With more gas the same payout succeeds
    function test_fund_theRetryIsCheckedBeforeItRuns() public {
        // A registry of its own: the refused venue and a heavy payer, the most the bound admits with room
        AycLibHarness own = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        FaultyAYCAdapter refused = new FaultyAYCAdapter(address(own), address(asset));
        GasScriptedVenue heavy = new GasScriptedVenue(address(own), address(asset));
        asset.mint(address(own), 2 * CAP);
        own.listAdapter(
            address(refused),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        own.listAdapter(
            address(heavy),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        own.deployIdle(address(refused), CAP);
        own.deployIdle(address(heavy), CAP);
        refused.setLiquidityCap(60e6);
        refused.setLiquidityReport(0);
        heavy.setLiquidityCap(30e6);
        heavy.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        heavy.script(IBaseAYCAdapter.withdrawableNow.selector, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        heavy.script(IBaseAYCAdapter.withdrawExact.selector, GasScriptedVenue.Mode.Spend, TEST_WRITE_GAS - 60_000);
        bytes memory data = abi.encodeCall(own.fund, (80e6));

        uint256 snap = vm.snapshotState();
        (bool ok, bytes memory ret) = address(own).call{gas: 2_600_000}(data);
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector);
        (uint256 available, uint256 required) = abi.decode(_tail(ret), (uint256, uint256));
        assertEq(required, 1_371_429, "the retry of one venue: two reads and one pull, times 64/63");
        assertLt(available, required);
        vm.revertToState(snap);

        (ok,) = address(own).call{gas: 3_500_000}(data);
        assertTrue(ok, "with the gas the retry needs the payout is paid");
        assertEq(asset.balanceOf(address(own)), 80e6);
    }

    function _tail(bytes memory ret) internal pure returns (bytes memory out) {
        out = new bytes(ret.length - 4);
        for (uint256 i = 0; i < out.length; i++) {
            out[i] = ret[i + 4];
        }
    }
}
