// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ssAMMLiquidityFixture} from "test/ssAMMLiquidity.t.sol";
import {IGuarantor} from "src/interfaces/core/IGuarantor.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Vm} from "@forge-std/Vm.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {GuarantorLib} from "src/lib/GuarantorLib.sol";
import {MetaVifi} from "src/MetaVifi.sol";

/// @notice The Guarantor events the core's liquidity doors emit: who moved, by how many shares and which
/// legs. Every call goes through VifiKeeper and the real hook, so the owner is the keeper's caller, as in
/// production.
contract GuarantorLibEventsTest is ssAMMLiquidityFixture {
    using SafeCast for uint256;

    bytes32 internal constant LIQUIDITY_MODIFIED =
        keccak256("LiquidityModified(bytes32,address,int256,uint256,uint256)");
    bytes32 internal constant COOLDOWN_INITIATED = keccak256("CooldownInitiated(bytes32,address,uint256,uint256)");

    /// @dev What the logs of one call said, decoded.
    struct Modified {
        bytes32 ccy;
        address owner;
        int256 sharesDelta;
        uint256 ftAmount;
        uint256 fiatAmount;
    }

    /// @dev Whether the suite's currency lists the FT first in its ssAMM key. The fixture's currency sorts the FT
    /// second, and the subclass below flips it, so the legs are mapped both ways round.
    function _ftFirst() internal pure virtual returns (bool) {
        return false;
    }

    function test_currencyOrder_isTheOneTheSuiteRunsUnder() public view {
        assertEq(_ftIs0(id), _ftFirst(), "the ssAMM key lists the FT where the suite says");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Deposits                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A deposit logs the owner, the shares the book minted to them and both legs paid in.
    function test_addLiquidity_emitsLiquidityModified() public {
        (uint256 ftAmount, uint256 fiatAmount) = (JOIN, JOIN / 1e12);
        uint256 expected = _expectedShares(ftAmount, fiatAmount);
        _fund(bob, ftAmount, fiatAmount);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(id, bob, expected.toInt256(), ftAmount, fiatAmount);
        vm.prank(bob);
        uint256 shares = keeper.addLiquidity(id, ftAmount, fiatAmount, 1);

        assertEq(shares, expected, "not vacuous: the deposit minted what the maths says");
        assertEq(_ssamm(id).shares(bob), expected, "and bob holds exactly the logged shares");
    }

    /// @dev A second deposit by the same owner logs only the shares it minted, not their balance.
    function test_addLiquidity_logsTheMintedSharesNotTheBalance() public {
        uint256 first = _join(bob, JOIN);
        uint256 expected = _expectedShares(2 * JOIN, (2 * JOIN) / 1e12);
        _fund(bob, 2 * JOIN, (2 * JOIN) / 1e12);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(id, bob, expected.toInt256(), 2 * JOIN, (2 * JOIN) / 1e12);
        vm.prank(bob);
        uint256 second = keeper.addLiquidity(id, 2 * JOIN, (2 * JOIN) / 1e12, 1);

        assertEq(second, expected, "the second deposit minted what the maths says");
        assertEq(_ssamm(id).shares(bob), first + second, "the balance is the sum, the event is the delta");
    }

    /// @dev The Issuer's genesis seed goes through the same door, so it logs the Issuer as owner with the
    /// shares the pool minted, which are the pool's first D less the locked row.
    function test_createCurrency_genesisSeedEmitsLiquidityModifiedForTheIssuer() public {
        ViFiFactory.CurrencyParams memory p = _params("GHS", _deployHookFor(SSAMM_A));
        uint256 snap = vm.snapshotState();
        bytes32 ghs = _admit(p);
        (uint256 wF, uint256 rwaAmount) = factory.seedAmounts(ghs);
        uint256 seedShares = _ssamm(ghs).shares(issuer);
        (uint256 s0, uint256 s1) = _ssamm(ghs).wadScales();
        (uint256 x, uint256 y) = _ftIs0(ghs) ? (wF * s0, rwaAmount * s1) : (rwaAmount * s0, wF * s1);
        assertEq(
            seedShares,
            ssAMMMath.d(x, y, SSAMM_A) - SSAMM_MINIMUM_LIQUIDITY,
            "the seed is the first D, less the locked row"
        );
        vm.revertToState(snap);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(ghs, issuer, seedShares.toInt256(), wF, rwaAmount);
        assertEq(_admit(p), ghs, "the same currency is admitted the second time");
    }

    /// @dev A deposit refused for a short mint logs nothing. A reverted call leaves no log on chain whatever the order; this pins the emit after the check.
    function test_addLiquidity_refusedMintLogsNothing() public {
        uint256 expected = _expectedShares(JOIN, JOIN / 1e12);
        _fund(bob, JOIN, JOIN / 1e12);
        vm.recordLogs();
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(GuarantorLib.SharesBelowMinimum.selector, expected, type(uint256).max));
        keeper.addLiquidity(id, JOIN, JOIN / 1e12, type(uint256).max);
        assertEq(_count(vm.getRecordedLogs(), LIQUIDITY_MODIFIED), 0, "a reverted deposit leaves no event");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Cooldown                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The request logs the shares moved and the timestamp they mature, and moves no liquidity event.
    function test_requestRemoveLiquidity_emitsCooldownInitiated() public {
        uint256 shares = _join(bob, JOIN);
        uint256 asked = shares / 2;

        vm.recordLogs();
        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.CooldownInitiated(id, bob, asked, block.timestamp + SSAMM_TAU);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, asked);

        assertEq(unlockAt, block.timestamp + SSAMM_TAU, "not vacuous: the lock runs for tau");
        assertEq(_ssamm(id).unlockAt(bob), unlockAt, "and the hook recorded the logged time");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, COOLDOWN_INITIATED), 1, "one cooldown event");
        assertEq(_count(logs, LIQUIDITY_MODIFIED), 0, "and no liquidity event: shares only changed class");
    }

    /// @dev A second request logs its own shares and the restarted time, which covers the whole pending
    /// balance.
    function test_requestRemoveLiquidity_secondRequestLogsItsOwnSharesAndTheNewTime() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares / 4);
        vm.warp(block.timestamp + 1 days);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.CooldownInitiated(id, bob, shares / 2, block.timestamp + SSAMM_TAU);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares / 2);

        assertEq(_ssamm(id).pendingShares(bob), shares / 4 + shares / 2, "the hook holds both requests pending");
    }

    /// @dev The Issuer's genesis shares log the same event when the Issuer starts an exit.
    function test_requestRemoveLiquidity_logsTheIssuersGenesisShares() public {
        uint256 held = _ssamm(id).shares(issuer);
        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.CooldownInitiated(id, issuer, held, block.timestamp + SSAMM_TAU);
        vm.prank(issuer);
        keeper.requestRemoveLiquidity(id, held);
    }

    /// @dev A request for more than the owner holds reverts and logs nothing. A reverted call leaves no log on chain whatever the order; this pins the emit after the check.
    function test_requestRemoveLiquidity_refusedRequestLogsNothing() public {
        uint256 shares = _join(bob, JOIN);
        vm.recordLogs();
        vm.prank(bob);
        vm.expectRevert(ssAMMHook.InsufficientShares.selector);
        keeper.requestRemoveLiquidity(id, shares + 1);
        assertEq(_count(vm.getRecordedLogs(), COOLDOWN_INITIATED), 0, "a reverted request leaves no event");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Payouts                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The payout logs the pending shares burned, negative, and the legs the owner received.
    function test_removeLiquidity_emitsNegativeSharesAndThePaidLegs() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
        (uint256 expFt, uint256 expFiat) = _proRata(shares);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(id, bob, -shares.toInt256(), expFt, expFiat);
        vm.prank(bob);
        (uint256 ftOut, uint256 fiatOut) = keeper.removeLiquidity(id, 0, 0);

        assertEq(ftOut, expFt, "not vacuous: the FT leg is the pro rata slice");
        assertEq(fiatOut, expFiat, "and so is the fiat leg");
    }

    /// @dev Two requests are paid by one removal, which logs the whole pending balance.
    function test_removeLiquidity_logsAllPendingSharesOfTwoRequests() public {
        uint256 shares = _join(bob, JOIN);
        vm.startPrank(bob);
        keeper.requestRemoveLiquidity(id, shares / 3);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares / 3);
        vm.stopPrank();
        uint256 pending = (shares / 3) * 2;
        vm.warp(unlockAt);
        (uint256 expFt, uint256 expFiat) = _proRata(pending);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(id, bob, -pending.toInt256(), expFt, expFiat);
        vm.prank(bob);
        keeper.removeLiquidity(id, 0, 0);

        assertEq(_ssamm(id).shares(bob), shares - pending, "the active remainder stays and is not in the event");
    }

    /// @dev A payout before the cooldown reverts and logs nothing. A reverted call leaves no log on chain whatever the order; this pins the emit after the check.
    function test_removeLiquidity_lockedPayoutLogsNothing() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt - 1);
        vm.recordLogs();
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(ssAMMHook.CommitmentLocked.selector, unlockAt));
        keeper.removeLiquidity(id, 0, 0);
        assertEq(_count(vm.getRecordedLogs(), LIQUIDITY_MODIFIED), 0, "a reverted payout leaves no event");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The terminated book                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A claim burns active and pending shares together and logs their sum.
    function test_claimBook_logsActivePlusPendingShares() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares / 2);
        _terminate(id);
        (uint256 expFt, uint256 expFiat) = _proRata(shares);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(id, bob, -shares.toInt256(), expFt, expFiat);
        vm.prank(bob);
        (uint256 ftOut, uint256 fiatOut) = keeper.claimBook(id);

        assertEq(ftOut, expFt, "not vacuous: the claim paid the pro rata FT");
        assertEq(fiatOut, expFiat, "and the pro rata fiat");
    }

    /// @dev A claim with nothing pending logs the active shares.
    function test_claimBook_logsActiveSharesWhenNothingIsPending() public {
        uint256 shares = _join(bob, JOIN);
        _terminate(id);
        (uint256 expFt, uint256 expFiat) = _proRata(shares);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(id, bob, -shares.toInt256(), expFt, expFiat);
        vm.prank(bob);
        keeper.claimBook(id);
    }

    /// @dev A claim with everything pending logs the pending shares.
    function test_claimBook_logsPendingSharesWhenNothingIsActive() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares);
        _terminate(id);
        (uint256 expFt, uint256 expFiat) = _proRata(shares);

        vm.expectEmit(true, true, false, true, address(metaVifi));
        emit IGuarantor.LiquidityModified(id, bob, -shares.toInt256(), expFt, expFiat);
        vm.prank(bob);
        keeper.claimBook(id);
    }

    /// @dev A claim on a live currency reverts and logs nothing. A reverted call leaves no log on chain whatever the order; this pins the emit after the check.
    function test_claimBook_liveCurrencyLogsNothing() public {
        _join(bob, JOIN);
        vm.recordLogs();
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotTerminated.selector, id));
        keeper.claimBook(id);
        assertEq(_count(vm.getRecordedLogs(), LIQUIDITY_MODIFIED), 0, "a reverted claim leaves no event");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fuzz                              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev For any pair of legs the deposit logs exactly the hook's share change and the book's reserve change.
    function test_fuzz_addLiquidity_eventMatchesTheLedgers(uint256 ftSeed, uint256 fiatSeed) public {
        _depositAndCheck(ftSeed, fiatSeed);
    }

    /// @dev The same from a non-zero balance: the event carries the shares this deposit minted, not the
    /// balance the owner holds after it.
    function test_fuzz_addLiquidity_secondDepositLogsTheChangeNotTheBalance(
        uint256 firstSeed,
        uint256 ftSeed,
        uint256 fiatSeed
    ) public {
        uint256 held = _join(bob, bound(firstSeed, 1e15, 1e24));
        assertGt(held, 0, "not vacuous: bob already holds shares");
        _depositAndCheck(ftSeed, fiatSeed);
    }

    /// @dev One deposit by bob with fuzzed legs, and the event checked against the hook's share ledger and the
    /// book's reserves.
    function _depositAndCheck(uint256 ftSeed, uint256 fiatSeed) internal {
        uint256 ftAmount = bound(ftSeed, 1e15, 1e24);
        uint256 fiatAmount = bound(fiatSeed, ftAmount / 1e12 / 4 + 1, ftAmount / 1e12 * 4 + 1);
        ssAMMHook hook = _ssamm(id);
        _fund(bob, ftAmount, fiatAmount);
        uint256 sharesBefore = hook.shares(bob);
        (uint256 ftBefore, uint256 fiatBefore) = _legReserves(id);

        vm.recordLogs();
        vm.prank(bob);
        keeper.addLiquidity(id, ftAmount, fiatAmount, 1);
        Modified memory m = _decode(_one(vm.getRecordedLogs(), LIQUIDITY_MODIFIED));

        (uint256 ftAfter, uint256 fiatAfter) = _legReserves(id);
        assertEq(m.ccy, id, "the currency");
        assertEq(m.owner, bob, "the owner");
        assertGt(m.sharesDelta, 0, "a deposit is positive");
        assertEq(m.sharesDelta, (hook.shares(bob) - sharesBefore).toInt256(), "the share ledger's change");
        assertEq(m.ftAmount, ftAfter - ftBefore, "the book's FT change");
        assertEq(m.fiatAmount, fiatAfter - fiatBefore, "the book's fiat change");
    }

    /// @dev For any split of a position across two requests, the cooldown events carry the requested shares,
    /// and the payout logs the hook's pending balance and the legs that left the book.
    function test_fuzz_exit_eventsMatchTheLedgers(uint256 ftSeed, uint256 firstSeed, uint256 secondSeed) public {
        uint256 ftAmount = bound(ftSeed, 1e15, 1e24);
        uint256 shares = _join(bob, ftAmount);
        ssAMMHook hook = _ssamm(id);
        uint256 first = bound(firstSeed, 1, shares);
        uint256 second = bound(secondSeed, 0, shares - first);

        vm.recordLogs();
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, first);
        if (second != 0) {
            vm.prank(bob);
            unlockAt = keeper.requestRemoveLiquidity(id, second);
        }
        Vm.Log[] memory requests = vm.getRecordedLogs();
        assertEq(_count(requests, COOLDOWN_INITIATED), second == 0 ? 1 : 2, "one cooldown event per request");
        assertEq(_count(requests, LIQUIDITY_MODIFIED), 0, "and no liquidity event");
        (uint256 lastShares, uint256 lastUnlock) = _lastCooldown(requests);
        assertEq(lastShares, second == 0 ? first : second, "the last request's shares");
        assertEq(lastUnlock, unlockAt, "the restarted time");
        assertEq(lastUnlock, hook.unlockAt(bob), "which is the hook's clock");

        vm.warp(unlockAt);
        uint256 pending = hook.pendingShares(bob);
        assertEq(pending, first + second, "not vacuous: both requests are pending");
        (uint256 ftBefore, uint256 fiatBefore) = _legReserves(id);

        vm.recordLogs();
        vm.prank(bob);
        (uint256 ftOut, uint256 fiatOut) = keeper.removeLiquidity(id, 0, 0);
        Modified memory m = _decode(_one(vm.getRecordedLogs(), LIQUIDITY_MODIFIED));

        (uint256 ftAfter, uint256 fiatAfter) = _legReserves(id);
        assertEq(m.ccy, id, "the currency");
        assertEq(m.owner, bob, "the owner");
        assertEq(m.sharesDelta, -pending.toInt256(), "the pending shares burned");
        assertEq(m.ftAmount, ftBefore - ftAfter, "the book's FT change");
        assertEq(m.fiatAmount, fiatBefore - fiatAfter, "the book's fiat change");
        assertEq(m.ftAmount, ftOut, "the FT paid");
        assertEq(m.fiatAmount, fiatOut, "the fiat paid");
    }

    /// @dev For any split between active and pending, a claim logs the hook's whole share balance and the
    /// legs that left the book.
    function test_fuzz_claimBook_eventMatchesTheLedgers(uint256 ftSeed, uint256 pendingSeed) public {
        uint256 ftAmount = bound(ftSeed, 1e15, 1e24);
        uint256 shares = _join(bob, ftAmount);
        ssAMMHook hook = _ssamm(id);
        uint256 pendingAsked = bound(pendingSeed, 0, shares);
        if (pendingAsked != 0) {
            vm.prank(bob);
            keeper.requestRemoveLiquidity(id, pendingAsked);
        }
        _terminate(id);
        uint256 held = hook.shares(bob) + hook.pendingShares(bob);
        assertEq(held, shares, "not vacuous: the whole position is held across the two classes");
        (uint256 ftBefore, uint256 fiatBefore) = _legReserves(id);

        vm.recordLogs();
        vm.prank(bob);
        keeper.claimBook(id);
        Modified memory m = _decode(_one(vm.getRecordedLogs(), LIQUIDITY_MODIFIED));

        (uint256 ftAfter, uint256 fiatAfter) = _legReserves(id);
        assertEq(m.ccy, id, "the currency");
        assertEq(m.owner, bob, "the owner");
        assertEq(m.sharesDelta, -held.toInt256(), "active plus pending");
        assertEq(m.ftAmount, ftBefore - ftAfter, "the book's FT change");
        assertEq(m.fiatAmount, fiatBefore - fiatAfter, "the book's fiat change");
        assertEq(hook.shares(bob) + hook.pendingShares(bob), 0, "the owner holds nothing after");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Helpers                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _ftIs0(bytes32 ccy) internal view returns (bool) {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        return V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
    }

    /// @dev The book's reserves as (FT leg, fiat leg), whatever the currency order.
    function _legReserves(bytes32 ccy) internal view returns (uint256 ft, uint256 fiat) {
        (uint256 r0, uint256 r1) = _ssamm(ccy).reserves();
        return _ftIs0(ccy) ? (r0, r1) : (r1, r0);
    }

    /// @dev Both legs to owner, approved to the keeper.
    function _fund(address who, uint256 ftAmount, uint256 fiatAmount) internal {
        DataTypes.Currency memory c = metaVifi.currency(id);
        deal(address(c.ft), who, ftAmount);
        fundCNGN(who, fiatAmount);
        vm.startPrank(who);
        c.ft.approve(address(keeper), ftAmount);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatAmount);
        vm.stopPrank();
    }

    /// @dev A balanced deposit through the keeper, as in the liquidity suite.
    function _join(address who, uint256 ftAmount) internal returns (uint256 shares) {
        _fund(who, ftAmount, ftAmount / 1e12);
        vm.prank(who);
        shares = keeper.addLiquidity(id, ftAmount, ftAmount / 1e12, 1);
    }

    /// @dev The shares a deposit mints at the book's present state, from the pool's own rule: supply times
    /// the rise in D over D before.
    function _expectedShares(uint256 ftAmount, uint256 fiatAmount) internal view returns (uint256) {
        ssAMMHook hook = _ssamm(id);
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        (uint256 a0, uint256 a1) = _ftIs0(id) ? (ftAmount, fiatAmount) : (fiatAmount, ftAmount);
        uint256 dBefore = ssAMMMath.d(r0 * s0, r1 * s1, SSAMM_A);
        uint256 dAfter = ssAMMMath.d((r0 + a0) * s0, (r1 + a1) * s1, SSAMM_A);
        return Math.mulDiv(hook.totalShares() + hook.totalPending(), dAfter - dBefore, dBefore);
    }

    /// @dev What burning `shares` of the whole supply pays, as (FT, fiat), rounded down.
    function _proRata(uint256 shares) internal view returns (uint256 ft, uint256 fiat) {
        ssAMMHook hook = _ssamm(id);
        (uint256 rFt, uint256 rFiat) = _legReserves(id);
        uint256 supply = hook.totalShares() + hook.totalPending();
        return (Math.mulDiv(rFt, shares, supply), Math.mulDiv(rFiat, shares, supply));
    }

    function _count(Vm.Log[] memory logs, bytes32 topic0) internal view returns (uint256 n) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(metaVifi) && logs[i].topics[0] == topic0) n++;
        }
    }

    /// @dev The one core log with this topic, failing if there are none or several.
    function _one(Vm.Log[] memory logs, bytes32 topic0) internal view returns (Vm.Log memory found) {
        assertEq(_count(logs, topic0), 1, "exactly one such event from the core");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(metaVifi) && logs[i].topics[0] == topic0) found = logs[i];
        }
    }

    function _decode(Vm.Log memory log) internal pure returns (Modified memory m) {
        m.ccy = log.topics[1];
        m.owner = address(uint160(uint256(log.topics[2])));
        (m.sharesDelta, m.ftAmount, m.fiatAmount) = abi.decode(log.data, (int256, uint256, uint256));
    }

    /// @dev The shares and time of the last cooldown event the core logged.
    function _lastCooldown(Vm.Log[] memory logs) internal view returns (uint256 shares, uint256 unlockAt) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(metaVifi) && logs[i].topics[0] == COOLDOWN_INITIATED) {
                (shares, unlockAt) = abi.decode(logs[i].data, (uint256, uint256));
            }
        }
    }
}

/// @notice The whole suite again on a currency whose FT sorts below the rwaFiat, so the ssAMM key lists the FT as
/// currency0 and every leg is mapped the other way round.
/// @dev The order follows the token addresses and the FT's address follows the factory's nonce, so no name picks
/// it: names are tried until one comes up FT first.
contract GuarantorLibEventsFtFirstTest is GuarantorLibEventsTest {
    uint256 internal constant ORDER_TRIES = 12;

    function setUp() public override {
        super.setUp();
        for (uint256 i = 0; i < ORDER_TRIES; i++) {
            fundUSDC(lp, GENESIS_FLOAT);
            vm.startPrank(lp);
            IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
            metaVifi.putFloat(GENESIS_FLOAT);
            vm.stopPrank();
            bytes32 candidate = _admit(_params(string.concat("FZ", vm.toString(i)), _deployHookFor(SSAMM_A)));
            if (_ftIs0(candidate)) {
                id = candidate;
                return;
            }
        }
        revert("no currency came up with the FT first");
    }

    function _ftFirst() internal pure override returns (bool) {
        return true;
    }
}
