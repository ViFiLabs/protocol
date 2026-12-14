// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BackingBound} from "test/BackingBound.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {PendingLossFixture} from "test/PendingLossWindow.t.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {AYC_ROUNDING_DUST, MetaVifi, PULL_ROUNDINGS_PER_CURRENCY, USDC_TO_WAD} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Two live currencies over a Morpho venue that loses and recovers, driven through the real core, keeper and
/// vault. Every action is bounded to what the core accepts, and any revert the design does not name counts as a
/// handler revert, which fails the campaign. The ghosts keep what the invariants cannot read back from the core: the
/// state before a mark, to judge what the mark did
contract PendingLossHandler is Test {
    uint256 internal constant WINDOW = 7 days;
    // A write-down opens this long before the venue's freeze window ends
    uint256 internal constant WRITE_DOWN_LEAD = 1 days;
    uint256 internal constant MAX_WARP = 9 days;
    uint256 internal constant MAX_FEE_VOLUME = 25_000e6;
    // The expansion the opening script uses to place a loss of a few hundred USDC through fees, USDC (6 decimals)
    uint256 internal constant PRELUDE_FEE_VOLUME = 70_000e6;
    // The remainder a small impairment leaves, which that expansion places at the vault's share of its fee
    uint256 internal constant SMALL_REMAINDER = 100e6;
    uint8 internal constant CAUSE_RECOVERY = 1;
    uint8 internal constant CAUSE_TOP_UP = 2;
    uint8 internal constant CAUSE_FEES = 3;
    bytes4 internal constant PRICE_UNDEFINED = bytes4(keccak256("Vault__PriceUndefined()"));
    uint256 internal constant DEPOSIT = 1_000e6;
    uint256 internal constant MIN_REFILL = 300_000e6;
    uint256 internal constant MAX_REFILL = 700_000e6;
    // How far under the equity an impairment keeps the loss, and how far past it a deliberate close goes, in bps of
    // the equity
    uint256 internal constant ROOM_BPS = 50;
    uint256 internal constant PAST_BPS = 200;
    // The decision to close reads the books after the mark's own pulls; this is the slack, in raw units, between the
    // handler's read of the equity before the call and the core's
    uint256 internal constant EQUITY_MARGIN = 1e6;

    MetaVifi internal meta;
    ViFiLens internal lens;
    VifiUSDC internal vault;
    VifiKeeper internal keeper;
    ERC4626Adapter internal adapter;
    TestSwapper internal router;
    bytes32[] internal ids;
    address internal depositor = makeAddr("handlerDepositor");
    IERC20 internal usdc = IERC20(Addresses.USDC);
    IERC4626 internal morpho = IERC4626(Addresses.MORPHO_PRIME_USDC);

    // A venue loss or a USDC transfer, with no mark after it: the books and the record may disagree until one runs
    bool public dirty;
    // The venue's valuation reverts: the mark finds it silent
    bool public silent;
    // The venue answered again at its watermark after a write-down: no venue sits below its watermark
    bool internal answered;
    // What last moved the books under an open record, for the mark after it to attribute
    uint8 internal lastCause;
    // A mark that closed a currency left the loss inside the float's claim: it is booked by the next mark
    bool public coveredAfterClose;

    bool public closedEarly;
    bool public lapsedSurvived;
    bool public bookedBeyondBacking;
    // A mark found the whole unbooked loss inside the vault claim and left some of it unbooked
    bool public claimLeftUnbooked;
    bool public refusedWithoutALoss;
    bool public acceptedWithALoss;
    uint256 public handlerReverts;
    bytes4 public lastRevert;
    uint256 public impairs;
    uint256 public writeDowns;
    uint256 public keptThroughAnAnswer;
    uint256 public opened;
    uint256 public kept;
    uint256 public closedByWindow;
    uint256 public closedByEquity;
    uint256 public closedByGovernance;
    uint256 public clearedByRecovery;
    uint256 public clearedByTopUp;
    uint256 public clearedByFees;
    uint256 public refusedDeposits;
    uint256 public refusedByPrice;
    uint256 public acceptedDeposits;
    uint256 public marks;
    uint256 public warps;

    struct Pre {
        uint256 since;
        uint256 unbooked;
        uint256 ceiling;
        uint256 booked;
        uint256 closed;
        uint256 claim;
        bool lapsed;
    }

    constructor(
        MetaVifi _meta,
        VifiUSDC _vault,
        VifiKeeper _keeper,
        ERC4626Adapter _adapter,
        TestSwapper _router,
        bytes32[] memory _ids
    ) {
        meta = _meta;
        lens = new ViFiLens(_meta);
        vault = _vault;
        keeper = _keeper;
        adapter = _adapter;
        router = _router;
        ids = _ids;
    }

    /*  reads  */

    function unbooked() public view returns (uint256) {
        uint256 booked = BackingBound.mU(meta, ids);
        uint256 held = BackingBound.valueAum(meta);
        return booked > held ? booked - held : 0;
    }

    // The loss the record ignores: two raw units for each registered currency, the allowance of the claim gates
    function allowance() public view returns (uint256) {
        return PULL_ROUNDINGS_PER_CURRENCY * ids.length;
    }

    function booked() public view returns (uint256) {
        return BackingBound.mU(meta, ids);
    }

    // The vault claim stands in front of the raise: a mark that raises places only the loss past it, and the part
    // inside it waits for the next mark
    function vaultClaim() public view returns (uint256) {
        return _vaultClaim();
    }

    // The unbooked loss past the vault claim: what a raise can leave unplaced, which is what keeps the record open
    function unplaced() public view returns (uint256) {
        uint256 loss = unbooked();
        uint256 claim = _vaultClaim();
        return loss > claim ? loss - claim : 0;
    }

    function closedCount() public view returns (uint256 n) {
        for (uint256 i = 0; i < ids.length; i++) {
            if (meta.currency(ids[i]).terminated) n++;
        }
    }

    function liveCount() public view returns (uint256) {
        return ids.length - closedCount();
    }

    function _firstLive() internal view returns (bytes32 id, bool found) {
        for (uint256 i = 0; i < ids.length; i++) {
            if (!meta.currency(ids[i]).terminated) return (ids[i], true);
        }
    }

    // The unreserved float plus each live currency's hub, vault fee book and headroom
    function _vaultClaim() internal view returns (uint256 claim) {
        claim = meta.aU() - meta.aResU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + c.sU - c.rt.totalSupply() / USDC_TO_WAD;
        }
    }

    // The loss a currency closes past: the unreserved float plus the live currencies' exit-value equity
    function _ceiling() internal view returns (uint256) {
        return meta.nav() / USDC_TO_WAD - meta.aResU();
    }

    function _pre() internal view returns (Pre memory p) {
        p.since = meta.pendingLossSince();
        p.unbooked = unbooked();
        p.ceiling = _ceiling();
        p.booked = booked();
        p.closed = closedCount();
        p.claim = _vaultClaim();
        p.lapsed = p.since != 0 && block.timestamp > p.since + WINDOW && p.unbooked > allowance();
    }

    function _selector(bytes memory reason) internal pure returns (bytes4 s) {
        if (reason.length >= 4) s = bytes4(reason);
    }

    /*  the actions  */

    // The venue's silence is a mock, which outlives the state a campaign run reverts to. Every action puts the mock
    // back to what the handler's own flag says, so a run never starts from the last run's silence
    modifier synced() {
        _sync();
        _;
    }

    function _sync() internal {
        if (silent) {
            vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        } else {
            vm.clearMockedCalls();
        }
    }

    function _venueLoss(uint256 loss) internal {
        uint256 shares = Math.min(morpho.previewWithdraw(loss), IERC20(address(morpho)).balanceOf(address(adapter)));
        vm.prank(address(adapter));
        IERC20(address(morpho)).transfer(address(0xdead), shares);
    }

    /// @dev A venue loss that takes the unbooked loss to about a target set by the kind: 0 a loss the pools raise in
    /// full, 1 and 2 a loss the pools cannot raise that the equity covers, 3 a loss past the equity, 4 a loss the
    /// pools cannot raise by a few hundred dollars. Of the band between what the pools raise and what the equity
    /// covers, the seed picks a tenth
    function impair(uint256 kind, uint256 seed) public {
        if (liveCount() == 0 || silent) return;
        uint256 claim = _vaultClaim();
        uint256 lo = claim + lens.liquidCapacityTotal();
        uint256 ceiling = _ceiling();
        uint256 hi = ceiling - ceiling * ROOM_BPS / 10_000;
        uint256 target;
        kind = kind % 5;
        if (kind == 0) target = claim + bound(seed, 1, lens.liquidCapacityTotal() + 1) / 2;
        else if (kind == 3) target = ceiling + ceiling * PAST_BPS / 10_000;
        else if (kind == 4) target = lo + SMALL_REMAINDER;
        else if (hi > lo + 1) target = lo + (hi - lo) * (1 + seed % 9) / 10;
        else return;
        // The backing may stand above the books, by gain no mark has booked: the loss eats that slack first
        uint256 booked_ = booked();
        uint256 held = BackingBound.valueAum(meta);
        uint256 gap = booked_ > held ? booked_ - held : 0;
        if (target <= gap) return;
        uint256 loss = booked_ >= held ? target - gap : target + (held - booked_);
        if (loss >= adapter.valuationInUSDC()) return;
        _venueLoss(loss);
        impairs++;
        dirty = true;
    }

    function impairAny(uint256 kind, uint256 seed) external synced {
        impair(kind, seed);
    }

    /// @dev The venue recovers by up to what is unbooked, or by none of it: a partial recovery leaves a loss
    function recover(uint256 seed) external synced {
        uint256 loss = unbooked();
        if (loss == 0) return;
        uint256 amount = bound(seed, 1, loss + loss / 4);
        Pre memory p = _pre();
        deal(address(usdc), address(this), amount, true);
        usdc.approve(address(morpho), amount);
        morpho.deposit(amount, address(adapter));
        dirty = true;
        if (p.since != 0) lastCause = CAUSE_RECOVERY;
    }

    /// @dev The venue takes new deposits, as it does when the protocol deploys more float to it: a loss the pools
    /// could not raise needs a venue worth more than the vault's claim, and this keeps the campaign supplied with
    /// one. The gain it adds is booked by the next mark
    function refill(uint256 seed) public synced {
        uint256 amount = bound(seed, MIN_REFILL, MAX_REFILL);
        deal(address(usdc), address(this), amount, true);
        usdc.approve(address(morpho), amount);
        morpho.deposit(amount, address(adapter));
        dirty = true;
    }

    /// @dev USDC sent to the core: it counts as backing at once and books nothing
    function topUp(uint256 seed) external synced {
        uint256 loss = unbooked();
        if (loss == 0) return;
        uint256 amount = bound(seed, 1, loss + loss / 4);
        uint256 since = meta.pendingLossSince();
        deal(address(usdc), address(meta), usdc.balanceOf(address(meta)) + amount, true);
        dirty = true;
        if (since != 0) lastCause = CAUSE_TOP_UP;
    }

    /// @dev Fee income: an expansion of a live currency, paying the vault's share of its fee into the books
    function feeIncome(uint256 seed) external synced {
        _feeIncome(bound(seed, 1_000e6, MAX_FEE_VOLUME));
    }

    function _feeIncome(uint256 volume) internal {
        (bytes32 id, bool found) = _firstLive();
        if (!found) return;
        deal(address(usdc), address(router), volume, true);
        uint256 since = meta.pendingLossSince();
        try router.expansion(id, volume, address(this)) {}
        catch {
            handlerReverts++;
        }
        dirty = true;
        if (since != 0) lastCause = CAUSE_FEES;
    }

    /// @dev Time passes, and the venue accrues interest with it, which can end a loss without any call to the core
    function warp(uint256 seed) external synced {
        vm.warp(block.timestamp + bound(seed, 1 hours, MAX_WARP));
        warps++;
        dirty = true;
    }

    /// @dev The venue goes silent, or answers again. Answering again, it is worth what the Curator wrote it down to,
    /// or its own value when the seed is odd
    function silence(uint256 seed) external synced {
        dirty = true;
        if (!silent) {
            silent = true;
            _sync();
            return;
        }
        silent = false;
        _sync();
        uint256 mark_ = meta.aycMarked(address(adapter));
        uint256 value = adapter.valuationInUSDC();
        if (seed % 2 == 0 && writeDowns != 0 && value > mark_) {
            _venueLoss(value - mark_);
            answered = true;
        }
    }

    /// @dev The Curator writes the silent venue down so that the loss is in the band the pools cannot raise and the
    /// equity covers. It acts only once a mark has stamped the silence and the write-down is open
    function writeDown(uint256 seed) external synced {
        if (!silent || liveCount() == 0) return;
        uint256 stamped = meta.silentSince(address(adapter));
        if (
            stamped == 0
                || block.timestamp < stamped + meta.admissionParams(address(adapter)).freezeWindow - WRITE_DOWN_LEAD
        ) return;
        uint256 lo = _vaultClaim() + lens.liquidCapacityTotal();
        uint256 hi = _ceiling() - _ceiling() * ROOM_BPS / 10_000;
        if (hi <= lo + 1) return;
        uint256 target = lo + (hi - lo) * (1 + seed % 9) / 10;
        uint256 now_ = unbooked();
        uint256 mark_ = meta.aycMarked(address(adapter));
        if (target <= now_ || target - now_ >= mark_) return;
        Pre memory p = _pre();
        // The write-down makes the loss: judge the close against the loss it leaves, not the books before it
        p.unbooked = target;
        // The write-down raises only when its own fall passes the vault claim. Inside the claim it books the fall
        // and leaves any older unbooked loss, and its record, to the next mark
        bool raises = target - now_ > _vaultClaim();
        p.lapsed = raises && p.since != 0 && block.timestamp > p.since + WINDOW;
        try keeper.writeDown(address(adapter), mark_ - (target - now_), bytes32("evidence")) {}
        catch {
            handlerReverts++;
            return;
        }
        writeDowns++;
        dirty = true;
        _judge(p, false);
    }

    /// @dev The mark, the keeper's own call: it judges what the mark did against the state before it
    function mark() external synced {
        Pre memory p = _pre();
        try keeper.markYield() {}
        catch {
            handlerReverts++;
            return;
        }
        marks++;
        dirty = false;
        _judge(p, false);
        // A loss that sits wholly inside the vault claim is booked by the mark itself: it never waits for the next
        if (p.unbooked > allowance() && p.unbooked <= p.claim && unbooked() > allowance()) claimLeftUnbooked = true;
        if (answered && p.since != 0 && meta.pendingLossSince() == p.since) keptThroughAnAnswer++;
        answered = false;
    }

    /// @dev realizeForLoss is the other way into the raise. It reverts by name while the vault's claim covers the loss
    function realize() external synced {
        dirty = true;
        Pre memory p = _pre();
        try keeper.realizeForLoss() {}
        catch (bytes memory reason) {
            if (_selector(reason) != Errors.Core__ForcedRealizationNotRequired.selector) handlerReverts++;
            return;
        }
        _judge(p, false);
    }

    /// @dev A governance close of the first live currency: the Guardian co-signs and the Curator declares
    function declare() external synced {
        (bytes32 id, bool found) = _firstLive();
        if (!found) return;
        Pre memory p = _pre();
        try meta.cosignTermination(id) {}
        catch {
            handlerReverts++;
            return;
        }
        try keeper.declareTermination(id) {}
        catch {
            handlerReverts++;
            return;
        }
        closedByGovernance++;
        dirty = true;
        _judge(p, true);
    }

    /// @dev A deposit refuses while a loss is pending and goes through when none is. The vault reads the books, so
    /// it agrees with a loss that no mark has seen yet
    function deposit() external synced {
        if (silent) return; // a silent venue closes the vault's price doors by another gate
        (,, bool lossMarked) = meta.vaultLiquidity();
        deal(address(usdc), depositor, DEPOSIT, true);
        vm.startPrank(depositor);
        usdc.approve(address(vault), DEPOSIT);
        try vault.deposit(DEPOSIT, depositor) {
            acceptedDeposits++;
            if (!lossMarked) acceptedWithALoss = true;
        } catch (bytes memory reason) {
            if (_selector(reason) == Errors.Vault__LossNotMarked.selector) {
                refusedDeposits++;
                if (lossMarked) refusedWithoutALoss = true;
            } else if (_selector(reason) == PRICE_UNDEFINED) {
                // No live currency and no float: the vault has nothing to price a share against
                refusedByPrice++;
            } else {
                handlerReverts++;
                lastRevert = _selector(reason);
            }
        }
        vm.stopPrank();
    }

    /// @dev What a mark, a raise or a close did, against the state before it. A currency closes only when the loss
    /// passed the equity or had stood past the window, and a loss past the window does not survive the call
    function _judge(Pre memory p, bool governed) internal {
        uint256 closedNow = closedCount() - p.closed;
        uint256 since = meta.pendingLossSince();
        uint256 after_ = unbooked();

        if (!governed && closedNow != 0) {
            if (p.lapsed) closedByWindow++;
            if (p.unbooked > p.ceiling) closedByEquity++;
            if (!p.lapsed && p.unbooked + EQUITY_MARGIN < p.ceiling) closedEarly = true;
        }
        // The loss was pending past the window with a currency live: after the call it is booked, or every currency
        // is closed
        if (!governed && p.lapsed && p.closed < ids.length && closedNow == 0 && since != 0) lapsedSurvived = true;

        // The call booked no claim the backing does not carry
        uint256 now_ = booked();
        if (now_ > p.booked && now_ > BackingBound.valueAum(meta) + AYC_ROUNDING_DUST) bookedBeyondBacking = true;

        if (!governed) {
            coveredAfterClose = closedNow != 0 && after_ > allowance();
            if (p.since != 0 && since == p.since) kept++;
            if (p.since != 0 && since == 0 && closedNow == 0) {
                if (lastCause == CAUSE_RECOVERY) clearedByRecovery++;
                if (lastCause == CAUSE_TOP_UP) clearedByTopUp++;
                if (lastCause == CAUSE_FEES) clearedByFees++;
            }
            lastCause = 0;
            if (p.since == 0 && since != 0) opened++;
        } else {
            coveredAfterClose = after_ > allowance();
        }
    }

    /// @dev The opening script, run once at setUp so every path is driven whatever the campaign draws: a record
    /// opened, kept and closed by the window, closed by the equity, ended by a recovery, by USDC sent to the core and
    /// by fee income, a governance close, and a deposit refused and accepted
    function prelude() external {
        this.deposit(); // accepted: nothing pending
        // A pending loss: opened, kept inside the window, then closed past it
        this.impairAny(1, 0);
        this.deposit(); // refused: the loss is pending
        this.mark();
        this.warp(1 days);
        this.mark();
        vm.warp(meta.pendingLossSince() + WINDOW + 1);
        this.mark();
        this.mark();
        // A second pending loss, ended by a recovery
        this.refill(0);
        this.mark();
        this.impairAny(1, 1);
        this.mark();
        this.recover(type(uint256).max);
        this.mark();
        // A third, ended by USDC sent to the core
        this.refill(1);
        this.mark();
        this.impairAny(2, 2);
        this.mark();
        this.topUp(type(uint256).max);
        this.mark();
        // A fourth, ended by fee income
        this.refill(2);
        this.mark();
        this.impairAny(4, 0);
        this.mark();
        _feeIncome(PRELUDE_FEE_VOLUME);
        this.mark();
        this.deposit();
        // A write-down of a silent venue leaves a remainder, the venue answers at its written-down value so that no
        // venue sits below its watermark, and the record survives the mark that books nothing and then closes a
        // currency past the window
        this.refill(7);
        this.mark();
        this.silence(0);
        this.mark();
        vm.warp(meta.silentSince(address(adapter)) + 6 days);
        this.writeDown(3);
        this.silence(0);
        this.mark();
        vm.warp(meta.pendingLossSince() + WINDOW + 1);
        this.mark();
        this.mark();
        // A fifth waits, and governance closes the currency
        this.refill(3);
        this.mark();
        this.impairAny(1, 5);
        this.mark();
        this.declare();
        this.mark();
    }
}

/// @notice The pending-loss record, its window and the forced close, under any order of losses, recoveries, transfers,
/// fee income, marks, closes and time. The invariants read the ghosts and the core
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
/// forge-config: pr.invariant.runs = 60
/// forge-config: pr.invariant.depth = 60
/// forge-config: ci.invariant.runs = 100
/// forge-config: ci.invariant.depth = 80
contract PendingLossWindowInvariantTest is PendingLossFixture {
    // Five live currencies: the opening script closes two of them, one by the window and one by governance, and
    // the campaign runs on the other three. Governance closes are the opening script's alone, so that the campaign
    // keeps live currencies to run on
    uint256 internal constant CURRENCIES = 5;

    PendingLossHandler internal handler;

    function setUp() public override {
        super.setUp();
        fundUSDC(lp, (CURRENCIES - 1) * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), (CURRENCIES - 1) * PROVISION);
        vault.deposit((CURRENCIES - 1) * PROVISION, lp);
        vm.stopPrank();
        id = _open("NGN");
        _open("NGN2");
        _open("NGN3");
        _open("NGN4");
        _open("NGN5");
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));

        handler = new PendingLossHandler(meta, vault, keeper, adapter, router, ids);
        governance.grantRole(governance.GUARDIAN_ROLE(), address(handler), 0);
        governance.grantRole(governance.CURATOR_ROLE(), address(handler), 0);
        handler.prelude();

        // The loss, the mark and the venue's refill are listed twice or more, since a pending loss needs all
        // three in order, and then time and a second mark
        bytes4[] memory selectors = new bytes4[](18);
        selectors[0] = PendingLossHandler.impairAny.selector;
        selectors[1] = PendingLossHandler.impairAny.selector;
        selectors[2] = PendingLossHandler.recover.selector;
        selectors[3] = PendingLossHandler.topUp.selector;
        selectors[4] = PendingLossHandler.feeIncome.selector;
        selectors[5] = PendingLossHandler.warp.selector;
        selectors[6] = PendingLossHandler.warp.selector;
        selectors[7] = PendingLossHandler.mark.selector;
        selectors[8] = PendingLossHandler.mark.selector;
        selectors[9] = PendingLossHandler.mark.selector;
        selectors[10] = PendingLossHandler.realize.selector;
        selectors[11] = PendingLossHandler.deposit.selector;
        selectors[12] = PendingLossHandler.refill.selector;
        selectors[13] = PendingLossHandler.refill.selector;
        selectors[14] = PendingLossHandler.silence.selector;
        selectors[15] = PendingLossHandler.silence.selector;
        selectors[16] = PendingLossHandler.writeDown.selector;
        selectors[17] = PendingLossHandler.writeDown.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("invariantSender"));
    }

    /// @dev The opening script drove every path, so the campaign never runs without one of them
    function test_prelude_drivesEveryPath() public view {
        assertGt(handler.impairs(), 0, "a venue loss was made");
        assertGt(handler.opened(), 0, "a record was opened");
        assertGt(handler.kept(), 0, "a record was kept by a mark");
        assertGt(handler.closedByWindow(), 0, "the window closed a currency");
        assertGt(handler.closedByGovernance(), 0, "governance closed a currency");
        assertGt(handler.clearedByRecovery(), 0, "a recovery ended a record");
        assertGt(handler.clearedByTopUp(), 0, "USDC sent to the core ended a record");
        assertGt(handler.clearedByFees(), 0, "fee income ended a record");
        assertGt(handler.writeDowns(), 0, "a silent venue was written down");
        assertGt(handler.keptThroughAnAnswer(), 0, "a mark that books nothing kept the record");
        assertGt(handler.refusedDeposits(), 0, "a deposit was refused on a pending loss");
        assertGt(handler.acceptedDeposits(), 0, "a deposit was accepted with none pending");
        assertEq(handler.handlerReverts(), 0, "no action reverted");
    }

    /// @dev A currency closes only when the loss passed the equity or had stood past the window
    function invariant_noCurrencyClosesBeforeItsLossPassesTheEquityOrTheWindow() public view {
        assertFalse(handler.closedEarly(), "a mark closed a currency inside the window with the equity covering");
    }

    /// @dev A loss pending past the window does not survive a mark or a raise while a currency is live
    function invariant_aLossPastTheWindowIsClosedOnTheNextRaise() public view {
        assertFalse(handler.lapsedSurvived(), "a loss past the window stood after a mark");
    }

    /// @dev No mark, raise or close books a claim that the backing does not carry
    function invariant_noCallBooksAClaimBeyondTheBacking() public view {
        assertFalse(handler.bookedBeyondBacking(), "a call booked a claim beyond the backing");
    }

    /// @dev After a mark the record is open exactly while more than the allowance is unbooked. A close leaves what is
    /// left inside the float's claim, which the next mark books
    function invariant_afterAMarkTheRecordFollowsTheBooks() public view {
        // A silent venue counts at its watermark, which can stand under its real value: the books look unbacked
        if (handler.silent() || handler.dirty() || handler.coveredAfterClose()) return;
        // The record tracks what no claim of the vault stands in front of: a mark that raises leaves the part inside
        // the claim for the next mark
        assertEq(
            meta.pendingLossSince() != 0,
            handler.unplaced() > handler.allowance(),
            "the record disagrees with the books after a mark"
        );
    }

    /// @dev I7: with no loss pending after a mark, the books are backed
    function invariant_i7BackingHoldsOnceNothingIsPending() public view {
        if (handler.silent() || handler.dirty() || handler.coveredAfterClose() || meta.pendingLossSince() != 0) return;
        assertLe(
            handler.booked(),
            BackingBound.valueAum(meta) + handler.vaultClaim() + handler.allowance(),
            "the books exceed the backing by more than the vault claim"
        );
    }

    /// @dev A mark books a loss that sits wholly inside the vault claim: only a raise leaves part of it to the next mark
    function invariant_aMarkBooksALossInsideTheVaultClaim() public view {
        assertFalse(handler.claimLeftUnbooked(), "a mark left a loss inside the vault claim unbooked");
    }

    /// @dev The vault refuses entries exactly while a loss above the dust is unbooked, and the record never opens
    /// without one at a mark
    function invariant_theVaultRefusesOnlyWhileALossStands() public view {
        assertFalse(handler.refusedWithoutALoss(), "a deposit was refused with nothing unbooked");
        assertFalse(handler.acceptedWithALoss(), "a deposit was accepted with a loss unbooked");
    }

    /// @dev R and F location, for every currency, whatever the raise and the closes did
    function invariant_locationsHold() public view {
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            assertEq(c.rt.totalSupply(), c.xR + c.zR, "R location: supply is the pool and the parked book");
            assertGe(c.ft.balanceOf(address(meta)), c.zF, "F location: the core holds the parked fiat");
            assertEq(VpammReads.ledgerFailure(c, IPoolManager(Addresses.POOL_MANAGER)), "", "the vpAMM ledger");
        }
    }

    /// @dev The window is fixed at deployment, and a record, when open, never lies in the future
    function invariant_theWindowIsFixedAndTheRecordIsInThePast() public view {
        assertEq(meta.pendingLossWindow(), 7 days, "the window moved");
        assertLe(meta.pendingLossSince(), block.timestamp, "the record lies in the future");
    }

    function invariant_noActionReverted() public view {
        assertEq(handler.handlerReverts(), 0, vm.toString(bytes32(handler.lastRevert())));
    }
}
