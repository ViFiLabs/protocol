// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {BackingBound} from "test/BackingBound.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ExitMath} from "src/math/ExitMath.sol";

/// @notice One caller that expands, then marks the yield, in a single transaction. The expansion runs in its
/// own lock inside the swapper and the mark opens a fresh lock inside the keeper
contract ExpandThenMark {
    function strike(TestSwapper router, VifiKeeper keeper, bytes32 id, uint256 usdcIn) external {
        router.expansion(id, usdcIn, address(this));
        keeper.markYield();
    }
}

/// @notice An AYC loss past the vault claim, on a currency whose exit-value equity covers it, in front of a
/// pool the caller can move. The core decides a forced termination on that equity, so a VARQ trade before the
/// mark cannot close the currency; a loss the pool cannot raise at once stays pending
abstract contract ForcedTerminationFixture is ForkFixture {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PAD = PROVISION / 50;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    // A fee rate that charges: 20 bps, USDC (WAD)
    uint256 internal constant FEE_20_BPS = 0.002e18;

    struct Probe {
        uint256 capacity0;
        uint256 capacity1;
        uint256 claim0;
        uint256 claim1;
    }

    MetaVifi internal meta;
    ViFiLens internal lens;
    VifiUSDC internal vault;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    TestSwapper internal router;
    bytes32 internal id;
    bytes32[] internal ids;

    function setUp() public virtual override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vault = newVault(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, PROVISION + PAD);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), PROVISION + PAD);
        vault.deposit(PROVISION + PAD, lp);
        vm.stopPrank();
        // last, so the fixture deploys every other contract at the address it did before the lens existed
        lens = _deployLens(meta);
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    function _openNgn() internal {
        id = _open("NGN");
        // Every idle dollar goes to the venue, so a venue loss is what opens the shortfall
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    // Admits a currency at 20 bps and records it for the books the helpers below sum
    function _open(string memory name) internal returns (bytes32 cid) {
        cid = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: name,
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor(name),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: FEE_20_BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        ids.push(cid);
    }

    // What the ledger stages of the loss can absorb before the raise, USDC (6 decimals)
    function _vaultClaim() internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return meta.aU() + c.hU + c.qU + _cU(meta, id);
    }

    // The loss the core would terminate a currency past: the unreserved float plus the live currency's escrow
    // and fee book less the exit value of its circulating fiat, USDC (6 decimals). nav() carries the whole
    // float, so the reservation is taken back out
    function _lossCeiling() internal view returns (uint256) {
        return meta.nav() / USDC_TO_WAD - meta.aResU();
    }

    // The books less the backing, floored at zero, USDC (6 decimals)
    function _unbooked() internal view returns (uint256) {
        uint256 booked = BackingBound.mU(meta, ids);
        uint256 backing = BackingBound.valueAum(meta);
        return booked > backing ? booked - backing : 0;
    }

    // Reprices the venue so the books exceed the backing by exactly residual, USDC (6 decimals)
    function _impair(uint256 residual) internal {
        uint256 gross = BackingBound.mU(meta, ids) - _idle() - residual;
        vm.mockCall(
            address(adapter.vault()), abi.encodeWithSelector(IERC4626.previewRedeem.selector), abi.encode(gross)
        );
    }

    function _lossMarked() internal view returns (bool marked) {
        (,, marked) = meta.vaultLiquidity();
    }

    // Measures the liquid capacity and the vault claim before and after an expansion, then undoes it
    function _probe(uint256 usdcIn) internal returns (Probe memory p) {
        p.capacity0 = lens.liquidCapacityTotal();
        p.claim0 = _vaultClaim();

        uint256 snap = vm.snapshotState();
        fundUSDC(address(router), usdcIn);
        router.expansion(id, usdcIn, address(this));
        p.capacity1 = lens.liquidCapacityTotal();
        p.claim1 = _vaultClaim();
        vm.revertToState(snap);
    }

    // A loss between the two states the probe reports: the honest capacity covers it, the shrunken one does not
    function _windowLoss(Probe memory p) internal pure returns (uint256) {
        return (p.capacity1 + p.claim1 + p.capacity0 + p.claim0) / 2;
    }

    function _expandThenMark(uint256 usdcIn) internal {
        ExpandThenMark marker = new ExpandThenMark();
        fundUSDC(address(router), usdcIn);
        marker.strike(router, keeper, id, usdcIn);
    }
}

contract ForcedTerminationExitEquityTest is ForcedTerminationFixture {
    uint256 internal constant EXPAND_IN = 25_000e6;
    // The oracle rate under the genesis rate, in bps of it: one percent under
    uint256 internal constant ORACLE_ONE_PERCENT_UNDER = 9_900;
    bytes32 internal constant NGN_ORACLE_ID = keccak256("NGN");
    // The expansion size the shift is measured at, USDC (6 decimals)
    uint256 internal constant OFF_PARITY_EXPAND_IN = 100_000e6;
    // The measured ceiling shift beyond the fee, USDC (6 decimals), and the band the pin allows
    int256 internal constant OFF_PARITY_DRIFT = -129_064_155;
    uint256 internal constant OFF_PARITY_TOLERANCE = 10_000;
    // The widest oracle offset the stated band covers, in bps of the genesis rate: twenty percent
    uint256 internal constant OFF_PARITY_MAX_OFFSET_BPS = 2_000;
    uint256 internal constant BPS = 10_000;
    // The stated shift beyond the fee at that offset, 100,000 USDC provision at 20 bps, USDC (6 decimals)
    uint256 internal constant OFF_PARITY_MAX_BELOW = 3_203_790_000;
    uint256 internal constant OFF_PARITY_MAX_ABOVE = 2_122_960_000;
    // The stated ceiling on the shift as a share of the provision, in bps: 3.2%, plus the rounding of the figure
    uint256 internal constant OFF_PARITY_MAX_PROVISION_BPS = 321;

    function setUp() public override {
        super.setUp();
        _openNgn();
    }

    // The loss is placed in the window the expansion opens, and the premise that the exit-value equity
    // covers it is asserted, so the tests below read as "coverable, therefore live"
    function _impairInTheWindow(uint256 usdcIn) internal returns (uint256 residual) {
        Probe memory p = _probe(usdcIn);
        assertLt(p.capacity1 + p.claim1, p.capacity0 + p.claim0, "the expansion opens a window for the loss");
        residual = _windowLoss(p);
        assertGt(residual, p.claim0, "a loss sits past the vault claim");
        assertLe(residual - p.claim0, p.capacity0, "the honest capacity covers the loss");
        assertGt(residual - p.claim1, p.capacity1, "the shrunken capacity does not");
        assertLe(residual, _lossCeiling(), "the exit-value equity covers the loss");
        _impair(residual);
    }

    // The sequence of the audit's proof of concept with the assertions inverted: the same loss, marked right
    // after an expansion in an earlier lock of the same transaction, leaves the currency live
    function test_markYield_rightAfterAnExpansionLeavesTheCurrencyLive() public {
        uint256 residual = _impairInTheWindow(EXPAND_IN);

        uint256 snap = vm.snapshotState();
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the honest mark keeps the currency live");
        assertTrue(_lossMarked(), "the honest raise places the whole loss");
        vm.revertToState(snap);

        _expandThenMark(EXPAND_IN);
        assertFalse(meta.currency(id).terminated, "the mark after the expansion keeps the currency live");
        assertGt(_unbooked(), 0, "the part the pool could not raise stays pending");
        assertLt(_unbooked(), residual, "the pool raised what it could");
        assertFalse(_lossMarked(), "a pending loss is not marked");
    }

    // The same sequence with the expansion one block before the mark
    function test_markYield_oneBlockAfterAnExpansionLeavesTheCurrencyLive() public {
        _impairInTheWindow(EXPAND_IN);

        fundUSDC(address(router), EXPAND_IN);
        router.expansion(id, EXPAND_IN, address(this));
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
        keeper.markYield();

        assertFalse(meta.currency(id).terminated, "the mark one block later keeps the currency live");
        assertGt(_unbooked(), 0, "the part the pool could not raise stays pending");
    }

    // The same sequence through the keeper's permissionless realizeForLoss
    function test_realizeForLoss_afterAnExpansionRaisesWhatItCanAndTerminatesNothing() public {
        _impairInTheWindow(EXPAND_IN);

        fundUSDC(address(router), EXPAND_IN);
        router.expansion(id, EXPAND_IN, address(this));
        uint256 capacity = lens.liquidCapacityTotal();
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();

        assertFalse(meta.currency(id).terminated, "nothing closes");
        assertGt(realized, 0, "the pool raised what it could");
        assertLe(realized, capacity, "within the liquid capacity");
        assertGt(unmet, 0, "the rest is pending");
    }

    // The expansion sizes the audit swept, at 20 bps, each placed in its own window
    function _sweep(uint256 usdcIn) internal {
        vm.clearMockedCalls();
        uint256 snap = vm.snapshotState();
        _impairInTheWindow(usdcIn);
        _expandThenMark(usdcIn);
        assertFalse(meta.currency(id).terminated, "the expansion before the mark closed the currency");
        vm.revertToState(snap);
    }

    function test_markYield_sweepOfExpansionSizesKeepsTheCurrencyLive() public {
        uint256[5] memory sizes = [uint256(5_000e6), 10_000e6, 25_000e6, 50_000e6, 100_000e6];
        for (uint256 i = 0; i < sizes.length; i++) {
            _sweep(sizes[i]);
        }
    }

    // A loss the equity does not cover still closes the currency
    function test_markYield_terminatesWhenTheLossPassesTheExitEquity() public {
        uint256 ceiling = _lossCeiling();
        _impair(ceiling + 1_000e6);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "a loss past the equity closes the currency");
    }

    // The decision sits at the equity: a loss of exactly the ceiling leaves the currency live
    function test_markYield_aLossOfExactlyTheEquityLeavesTheCurrencyLive() public {
        _impair(_lossCeiling());
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "a loss the equity just covers closes nothing");
        assertGt(_unbooked(), 0, "the unraised part is pending");
    }

    // After an expansion, a loss past the new ceiling closes the currency and a loss at it does not, so the
    // ceiling moves by what the expansion added (the vault fee share) and nothing else
    function test_markYield_theCeilingMovesByTheFeeAnExpansionPays() public {
        uint256 before_ = _lossCeiling();
        fundUSDC(address(router), EXPAND_IN);
        router.expansion(id, EXPAND_IN, address(this));
        uint256 fee = meta.currency(id).qU;
        assertGt(fee, 0, "the expansion paid a fee");
        assertEq(_lossCeiling(), before_ + fee, "the exit-value equity moves by the vault fee share");
    }

    // The exit value of the circulating fiat rounds up to a whole USDC unit, so the equity rounds down. The
    // equity is built here from the pool's own balances, and a loss at it leaves the currency live while one unit
    // past it closes the currency. Rounding the exit value down instead puts the threshold one unit higher
    function test_markYield_theEquityRoundsTheExitValueUp() public {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 pooledFt = _vpammFt(meta, id);
        uint256 circulatingFt = c.ft.totalSupply() - c.ft.balanceOf(address(meta)) - pooledFt;
        uint256 exitR =
            ExitMath.optimalR(circulatingFt, c.rt.balanceOf(Addresses.POOL_MANAGER), pooledFt, _pR(meta, id));
        assertGt(exitR % USDC_TO_WAD, 0, "the exit value is not a whole USDC unit, so the rounding direction counts");

        uint256 equity = c.sU + c.hU + c.qU - Math.ceilDiv(exitR, USDC_TO_WAD);
        uint256 threshold = meta.aU() - meta.aResU() + equity;
        assertEq(_lossCeiling(), threshold, "the core reads the exit value rounded up");

        uint256 snap = vm.snapshotState();
        _impair(threshold);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "a loss at the threshold leaves the currency live");
        vm.revertToState(snap);

        vm.clearMockedCalls();
        _impair(threshold + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "a loss one unit past the threshold closes the currency");
    }

    // The fee-share claim above holds at an oracle rate equal to the protocol rate. With the oracle one percent
    // under it, the first expansion re-prices the protocol rate and the ceiling falls by about 129 USDC more than
    // the fee adds on a 100,000 USDC expansion. This pins that shift, so a change to it shows as a test failure
    function test_markYield_offParityTheCeilingMovesByMoreThanTheFee() public {
        _mockOracleRate(address(oracleGate), NGN_ORACLE_ID, NGN_GENESIS_RATE * ORACLE_ONE_PERCENT_UNDER / 10_000);
        uint256 ceilingBefore = _lossCeiling();
        uint256 feeBefore = meta.currency(id).qU;
        fundUSDC(address(router), OFF_PARITY_EXPAND_IN);
        router.expansion(id, OFF_PARITY_EXPAND_IN, address(this));
        uint256 fee = meta.currency(id).qU - feeBefore;
        assertEq(fee, OFF_PARITY_EXPAND_IN * FEE_20_BPS / 1e18, "the vault takes the whole 20 bps fee here");

        int256 drift = int256(_lossCeiling()) - int256(ceilingBefore) - int256(fee);
        assertApproxEqAbs(drift, OFF_PARITY_DRIFT, OFF_PARITY_TOLERANCE, "the ceiling falls by more than the fee adds");
    }

    // Moves the oracle rate by offsetBps off the genesis rate, expands, and returns how far the ceiling moved
    // past the fee the expansion paid the vault, USDC (6 decimals)
    function _offParityDrift(bool below, uint256 offsetBps, uint256 usdcIn) internal returns (int256 drift) {
        uint256 rate = below ? NGN_GENESIS_RATE * (BPS - offsetBps) / BPS : NGN_GENESIS_RATE * (BPS + offsetBps) / BPS;
        _mockOracleRate(address(oracleGate), NGN_ORACLE_ID, rate);
        uint256 ceilingBefore = _lossCeiling();
        uint256 feeBefore = meta.currency(id).qU;
        fundUSDC(address(router), usdcIn);
        router.expansion(id, usdcIn, address(this));
        uint256 fee = meta.currency(id).qU - feeBefore;
        assertApproxEqAbs(fee, usdcIn * FEE_20_BPS / 1e18, 1, "the vault takes the whole 20 bps fee, rounded up");
        drift = int256(_lossCeiling()) - int256(ceilingBefore) - int256(fee);
    }

    // The shift the off-parity expansion adds beyond the fee stays inside the figures stated at the edges of the
    // range: at any oracle offset up to twenty percent and any expansion from 100,000 to 300,000 USDC, an oracle
    // under the genesis rate lowers the ceiling by no more than the stated figure at twenty percent under, and an
    // oracle over it raises the ceiling by no more than the stated figure at twenty percent over. The shift has the
    // sign of the offset, and the stated bound is a share of the provision, about 3.2% at most
    function test_fuzz_markYield_offParityTheCeilingShiftStaysInsideTheStatedBand(
        uint256 offsetSeed,
        uint256 expandSeed,
        bool below
    ) public {
        uint256 offsetBps = bound(offsetSeed, 1, OFF_PARITY_MAX_OFFSET_BPS);
        uint256 usdcIn = bound(expandSeed, OFF_PARITY_EXPAND_IN, 3 * OFF_PARITY_EXPAND_IN);
        int256 drift = _offParityDrift(below, offsetBps, usdcIn);

        int256 slack = int256(OFF_PARITY_TOLERANCE);
        if (below) {
            assertLe(drift, slack, "an oracle under the genesis rate never raises the ceiling beyond the fee");
            assertGe(
                drift,
                -int256(OFF_PARITY_MAX_BELOW) - slack,
                "the fall stays inside the figure stated at twenty percent under"
            );
        } else {
            assertGe(drift, -slack, "an oracle over the genesis rate never lowers the ceiling beyond the fee");
            assertLe(
                drift,
                int256(OFF_PARITY_MAX_ABOVE) + slack,
                "the rise stays inside the figure stated at twenty percent over"
            );
        }
        uint256 magnitude = drift < 0 ? uint256(-drift) : uint256(drift);
        assertLe(
            magnitude * BPS, PROVISION * OFF_PARITY_MAX_PROVISION_BPS, "the shift stays inside 3.2% of the provision"
        );
    }

    // The float set aside for a redemption already priced does not stand behind a loss: a loss of the
    // unreserved float plus the equity closes nothing, and a thousand dollars more closes the currency
    function test_markYield_theReservedFloatDoesNotCountTowardTheEquity() public {
        uint256 queued = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        vault.fund();
        assertGt(meta.aResU(), 0, "a priced redemption holds float in reserve");

        uint256 ceiling = _lossCeiling();
        assertEq(ceiling + meta.aResU(), meta.nav() / USDC_TO_WAD, "the ceiling leaves the reservation out");
        uint256 snap = vm.snapshotState();
        _impair(ceiling);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "a loss the unreserved float and the equity cover closes nothing");
        vm.revertToState(snap);

        vm.clearMockedCalls();
        _impair(ceiling + 1_000e6);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the reservation does not absorb the loss");
    }

    // A fuzz over the loss and the expansion: the currency closes only when the loss passes the equity the
    // core reads at the mark. The loss is kept clear of the ceiling by a margin, since the raise itself moves
    // both sides by the dollars it writes down
    function test_fuzz_markYield_terminatesOnlyWhenTheLossPassesTheExitEquity(uint256 expandSeed, uint256 lossSeed)
        public
    {
        uint256 usdcIn = bound(expandSeed, 1_000e6, 150_000e6);
        fundUSDC(address(router), usdcIn);
        router.expansion(id, usdcIn, address(this));
        uint256 ceiling = _lossCeiling();
        uint256 claim = _vaultClaim();
        uint256 margin = ceiling / 100;

        // A loss either side of the ceiling, from just past the vault claim to a twentieth above it
        uint256 residual = lossSeed % 2 == 0
            ? bound(lossSeed >> 1, claim + 1, ceiling)
            : bound(lossSeed >> 1, ceiling + margin, ceiling + ceiling / 20);
        _impair(residual);
        keeper.markYield();

        assertEq(
            meta.currency(id).terminated,
            residual > ceiling,
            "the currency closes exactly when the loss passes the equity"
        );
    }

    // No sequence of VARQ trades that ends where it started can turn a loss the currency survives into a
    // termination: the round trip pays fees into the vault's book and moves nothing else the decision reads
    function test_fuzz_markYield_aVarqRoundTripBeforeTheMarkCannotCauseATermination(
        uint256 expandSeed,
        uint256 lossSeed
    ) public {
        uint256 usdcIn = bound(expandSeed, 1_000, 150_000) * 1e6; // whole dollars
        uint256 ceiling = _lossCeiling();
        uint256 residual = bound(lossSeed, _vaultClaim() + 1, ceiling + ceiling / 20);
        _impair(residual);

        uint256 snap = vm.snapshotState();
        keeper.markYield();
        bool baseline = meta.currency(id).terminated;
        vm.revertToState(snap);

        fundUSDC(address(router), usdcIn);
        uint256 ftOut = router.expansion(id, usdcIn, address(router));
        try router.contraction(id, ftOut, address(router)) returns (uint256) {}
        catch (bytes memory reason) {
            // A full unwind can fall a few wei short of its exercise when the swap crosses a tick bitmap word
            // (ViFi #373), so that size has no round trip to test
            bytes4 shortfall = bytes4(keccak256("Core__ExerciseShortfall(uint256,uint256)"));
            assertEq(bytes4(_unwrapHookRevert(reason)), shortfall, "the unwind failed for another reason");
            return;
        }
        keeper.markYield();

        assertTrue(!meta.currency(id).terminated || baseline, "a round trip closed a currency the plain mark kept");
    }

    // Three round trips of 25,000 before the mark, at a loss the equity just covers, leave the currency live
    function test_markYield_threeVarqRoundTripsBeforeTheMarkLeaveTheCurrencyLive() public {
        _impair(_lossCeiling());
        for (uint256 i = 0; i < 3; i++) {
            fundUSDC(address(router), 25_000e6);
            uint256 ftOut = router.expansion(id, 25_000e6, address(router));
            router.contraction(id, ftOut, address(router));
        }
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "round trips closed a currency whose equity covers the loss");
    }
}

/// @notice How long a pending loss keeps the vault's share operations refused, and whether holding the vpAMM
/// price down keeps them refused longer. The numbers are logged for the issue
contract ForcedTerminationPendingLossTest is ForcedTerminationFixture {
    uint256 internal constant EXPAND_IN = 100_000e6;
    // What a repeated mark may still raise from rounding left in the capacity, raw USDC units
    uint256 internal constant PENDING_DRIFT = 10;
    address internal depositor = makeAddr("depositor");

    function setUp() public override {
        super.setUp();
        _openNgn();
    }

    function _refusedBy(address who, uint256 assets) internal returns (bool refused) {
        fundUSDC(who, assets);
        vm.startPrank(who);
        IERC20(Addresses.USDC).approve(address(vault), assets);
        try vault.deposit(assets, who) returns (uint256) {
            refused = false;
        } catch (bytes memory reason) {
            refused = reason.length >= 4 && bytes4(reason) == Errors.Vault__LossNotMarked.selector;
            assertTrue(refused, "a deposit reverted for another reason");
        }
        vm.stopPrank();
    }

    // A loss the pool cannot raise at once, with the equity covering it: the vault refuses share operations for
    // as long as it stays pending, and a call to the keeper or the passing of time inside the pending-loss window
    // does not end it. Past the window the raise closes the currency (test/PendingLossWindow.t.sol)
    function test_pendingLoss_keepsShareOperationsRefusedUntilItIsPlaced() public {
        uint256 ceiling = _lossCeiling();
        _impair(ceiling - 1_000e6);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");
        assertFalse(_lossMarked(), "the unraised part leaves the loss unmarked");
        assertEq(vault.maxDeposit(depositor), 0, "the vault takes no deposit");
        assertTrue(_refusedBy(depositor, 1_000e6), "deposit refused");

        // A holder can still queue an exit, but no epoch is priced while the loss waits
        uint256 queued = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.fulfillEpoch();
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.setFees(25, 25, 0, 0);

        uint256 pending = _unbooked();
        // Each wait keeps the loss inside the window that opened at the first mark: the epoch wait above and these
        // add up to under seven days
        uint256[3] memory waits = [uint256(1 hours), 1 days, 3 days];
        for (uint256 i = 0; i < waits.length; i++) {
            vm.warp(block.timestamp + waits[i]);
            keeper.markYield();
            assertApproxEqAbs(
                _unbooked(), pending, PENDING_DRIFT, "time and further marks do not place the pending loss"
            );
            assertFalse(_lossMarked(), "still unmarked");
            assertTrue(_refusedBy(depositor, 1_000e6), "still refused");
            console.log("pending after wait (s)", waits[i], "refused, unbooked", _unbooked());
        }

        // The venue recovering ends it
        vm.clearMockedCalls();
        keeper.markYield();
        assertTrue(_lossMarked(), "a recovery clears the pending loss");
        assertFalse(_refusedBy(depositor, 1_000e6), "deposit accepted again");
    }

    // A redemption already priced and funded before the loss waits while a remainder is pending: the epoch cannot
    // be claimed and no new epoch is priced, but a new request is accepted. USDC sent to the core for the pending
    // amount marks the loss and releases the claim
    function test_pendingLoss_blocksAClaimOnAnEpochPricedBeforeTheLoss() public {
        uint256 queued = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        vault.fund();
        assertGt(vault.claimableRedeemRequest(1, lp), 0, "the priced epoch is claimable before the loss");

        _impair(_lossCeiling() - 1_000e6);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");
        uint256 pending = _unbooked();
        assertGt(pending, 1, "a remainder is pending");
        (uint256 reserved, uint256 backing,) = meta.vaultLiquidity();
        assertLt(backing, reserved, "the float no longer covers the reservation");
        assertEq(vault.maxRedeem(lp), 0, "the priced claim pays nothing");
        assertEq(vault.claimableRedeemRequest(1, lp), 0, "the priced epoch reads as unclaimable");
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__ExceedsClaimable.selector, queued, 0));
        vault.redeem(queued, lp, lp);

        // A new request is accepted but no epoch is priced
        uint256 later = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(later, lp, lp);
        (, uint64 nextEligible,,,,) = vault.epochAt(2);
        vm.warp(nextEligible);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.fulfillEpoch();

        // Sending the pending amount to the core marks the loss and releases the claim
        fundUSDC(address(meta), _idle() + pending); // sets the balance, so the idle buffer floor stays
        assertTrue(_lossMarked(), "the loss is marked");
        assertGt(vault.maxRedeem(lp), 0, "the priced claim is payable again");
        uint256 claimable = vault.maxRedeem(lp);
        vm.prank(lp);
        vault.redeem(claimable, lp, lp);
    }

    // A loss the honest pool raises in full is marked at once, so no freeze opens. The same loss behind an
    // expansion the caller holds leaves a remainder pending and the vault refused. Unwinding the expansion does
    // not place it, since the raise has spent the parked fiat the capacity is sized from; fee income places it,
    // dollar for dollar, and so does a recovery of the venue
    function test_pendingLoss_aHeldExpansionLeavesARemainderThatOutlivesIt() public {
        Probe memory p = _probe(EXPAND_IN);
        _impair(_windowLoss(p));

        uint256 snap = vm.snapshotState();
        keeper.markYield();
        assertTrue(_lossMarked(), "honest: the raise places the whole loss, no freeze");
        assertFalse(_refusedBy(depositor, 1_000e6), "honest: deposits stay open");
        vm.revertToState(snap);

        fundUSDC(address(router), EXPAND_IN);
        uint256 ftOut = router.expansion(id, EXPAND_IN, address(router));
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the currency stays live");
        assertFalse(_lossMarked(), "held: a remainder is pending");
        uint256 held = _unbooked();

        vm.warp(block.timestamp + 6 days);
        keeper.markYield();
        assertApproxEqAbs(_unbooked(), held, PENDING_DRIFT, "held for six days, nothing changes");
        assertTrue(_refusedBy(depositor, 1_000e6), "held: refused after six days");

        // The caller lets go of the price: the contraction fee is the only dollars it adds
        router.contraction(id, ftOut, address(router));
        keeper.markYield();
        uint256 unwound = _unbooked();
        assertLt(unwound, held, "the contraction fee placed some of it");
        assertFalse(_lossMarked(), "unwound: the rest is still pending");
        assertEq(lens.liquidCapacityTotal(), 0, "the raise spent the capacity, so nothing more is raised");
        assertTrue(_refusedBy(depositor, 1_000e6), "unwound: still refused");

        // Fee income from other trades places the rest, at the vault's share of the fee
        uint256 volume = 25_000e6;
        fundUSDC(address(router), volume);
        router.expansion(id, volume, address(this));
        keeper.markYield();
        assertApproxEqAbs(
            unwound - _unbooked(), volume * FEE_20_BPS / 1e18, PENDING_DRIFT, "an expansion places its vault fee share"
        );

        // A recovery of the venue ends it at once
        vm.clearMockedCalls();
        keeper.markYield();
        assertTrue(_lossMarked(), "a recovery clears the pending loss");
        assertFalse(_refusedBy(depositor, 1_000e6), "deposits reopen");
        console.log("capacity honest / held", p.capacity0, p.capacity1);
        console.log("pending held / after unwind", held, unwound);
    }
}

/// @notice The close decision over a registry of two live currencies, and over one that already holds a closed
/// entry
contract ForcedTerminationTwoCurrenciesTest is ForcedTerminationFixture {
    bytes32 internal second;

    function setUp() public override {
        super.setUp();
        fundUSDC(lp, PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), PROVISION);
        vault.deposit(PROVISION, lp);
        vm.stopPrank();
        id = _open("NGN");
        second = _open("NGN2");
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    // What the ledger stages of the loss can absorb, summed over the live currencies, USDC (6 decimals)
    function _vaultClaimAll() internal view returns (uint256 claim) {
        claim = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    function _declare(bytes32 cid) internal {
        address guardian = makeAddr("guardian");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        vm.prank(guardian);
        meta.cosignTermination(cid);
        address curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        vm.prank(curator);
        keeper.declareTermination(cid);
    }

    // Float reserved for a struck epoch: a priced redemption, funded, whose dollars stay in the float
    function _reserve() internal {
        uint256 queued = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        vault.fund();
    }

    // The view asks each currency for what the raise asks of it while float is reserved. The loss is below the
    // reserved float, so a view that counted the reservation in the claim would find no loss and revert
    function test_realizationShare_isTheRaisesDemandWhileFloatIsReserved() public {
        _reserve();
        uint256 pastClaim = 5_000e6;
        assertGt(meta.aResU(), pastClaim, "the reservation is larger than the loss");
        _impair(_vaultClaimAll() - meta.aResU() + pastClaim);

        uint256 shareFirst = lens.realizationShare(id);
        uint256 shareSecond = lens.realizationShare(second);
        assertGt(shareFirst, 0, "the first currency is asked for something");
        assertGt(shareSecond, 0, "and so is the second");
        uint256 sweep = pastClaim - shareFirst - shareSecond;
        assertLt(sweep, 3, "what the shares leave is rounding dust");

        uint256 supplyFirst = meta.currency(id).rt.totalSupply();
        uint256 supplySecond = meta.currency(second).rt.totalSupply();
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();

        assertEq(realized, pastClaim, "the raise places the loss");
        assertEq(unmet, 0, "with nothing left over");
        assertEq((supplySecond - meta.currency(second).rt.totalSupply()) / USDC_TO_WAD, shareSecond, "second share");
        assertEq(
            (supplyFirst - meta.currency(id).rt.totalSupply()) / USDC_TO_WAD, shareFirst + sweep, "first share + dust"
        );
    }

    // A loss past one currency's equity and the float, but inside both currencies' equity, closes neither
    function test_markYield_aLossPastOneEquityButInsideBothClosesNothing() public {
        // Past what the pools can raise, so that a close would follow if the equity did not cover it
        uint256 loss = _vaultClaimAll() + lens.liquidCapacityTotal() + 1_000e6;
        assertGt(loss, meta.aU() + (meta.nav() / USDC_TO_WAD - meta.aU()) / 2, "past one currency's equity");
        assertLt(loss, _lossCeiling(), "inside both");
        _impair(loss);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the first stays live");
        assertFalse(meta.currency(second).terminated, "the second stays live");
        assertGt(_unbooked(), 0, "the unraised part is pending");
    }

    // A loss past both equities closes a currency
    function test_markYield_aLossPastBothEquitiesClosesTheFirst() public {
        _impair(_lossCeiling() + 1_000e6);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the first is closed");
    }

    // A closed entry's books are the holders' and no longer count: the ceiling is the live currency's alone
    function test_markYield_aClosedCurrencyDoesNotCountTowardTheEquity() public {
        _declare(id);
        assertTrue(meta.currency(id).terminated, "the first is closed");
        uint256 ceiling = _lossCeiling();

        uint256 snap = vm.snapshotState();
        _impair(ceiling);
        keeper.markYield();
        assertFalse(meta.currency(second).terminated, "a loss the live currency's equity covers closes nothing");
        vm.revertToState(snap);

        vm.clearMockedCalls();
        _impair(ceiling + 1_000e6);
        keeper.markYield();
        assertTrue(meta.currency(second).terminated, "a loss past the live currency's equity closes it");
    }
}

/// @notice The float a forced close of every currency leaves behind while part of it is reserved for a
/// redemption already priced. The raise runs in a library that takes the float by value and returns it, so the
/// reservation and the order of the events are read off the core after one mark. The raise reports after the
/// closes and the rent write-down, since what it reports as unmet is known only then
contract ForcedTerminationReservedFloatTest is ForcedTerminationFixture {
    function setUp() public override {
        super.setUp();
        fundUSDC(lp, 3 * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), 3 * PROVISION);
        vault.deposit(3 * PROVISION, lp);
        vm.stopPrank();
        _open("NGN");
        _open("NGN2");
        _open("NGN3");
        id = ids[0];
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    // A redemption priced and funded: its dollars stay in the float as the reservation
    function _reserve() internal {
        uint256 queued = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        vault.fund();
    }

    // A loss that takes every unreserved dollar and passes the equity closes all three currencies, each through
    // its own final mark. A loss is still unbooked at the end, so each later mark wrote the float an earlier
    // close paid in down to nothing, and the float that ends the call is the reservation plus the take of the
    // last close. The loss is cut by two reservations, which leaves less than one reservation unbooked: a final
    // mark that left the reservation out of the claims would see no loss for the later closes and keep their floats
    function test_markYield_aForcedCloseOfEveryCurrencyKeepsTheReservationAndTheEventOrder() public {
        _reserve();
        uint256 reserved = meta.aResU();
        assertGt(reserved, 0, "a priced redemption holds float in reserve");

        // All but one USDC of the venue's value, less two reservations
        uint256 loss = BackingBound.mU(meta, ids) - _idle() - 1e6 - 2 * reserved;
        assertGt(loss, _lossCeiling(), "past the equity");
        assertGt(loss, meta.aU() - reserved, "past the whole unreserved float");
        _impair(loss);

        vm.recordLogs();
        keeper.markYield();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256 realizedAt = type(uint256).max;
        uint256 lastTerminatedAt;
        uint256 terminatedLogs;
        uint256 lastTake;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics.length == 0) continue;
            if (logs[i].topics[0] == IRealizer.Realized.selector) {
                assertEq(realizedAt, type(uint256).max, "one raise, one Realized");
                realizedAt = i;
            } else if (logs[i].topics[0] == ITerminator.Terminated.selector) {
                (,, lastTake) = abi.decode(logs[i].data, (uint256, uint256, uint256));
                terminatedLogs++;
                lastTerminatedAt = i;
            }
        }

        for (uint256 i = 0; i < ids.length; i++) {
            assertTrue(meta.currency(ids[i]).terminated, "every currency is closed");
        }
        assertEq(terminatedLogs, ids.length, "one Terminated per currency");
        assertGt(realizedAt, lastTerminatedAt, "the raise reports after every close, once its unmet is known");

        assertEq(meta.aResU(), reserved, "the reservation is not written down");
        assertGe(meta.aU(), meta.aResU(), "the float still covers the reservation");
        assertGt(lastTake, 0, "the last close pays the float");
        assertGt(_unbooked(), 0, "a loss is still unbooked");
        assertLt(_unbooked(), reserved, "and it is smaller than the reservation");
        assertEq(meta.aU(), reserved + lastTake, "the float is the reservation plus the last take");
    }
}
