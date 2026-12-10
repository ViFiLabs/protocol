// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PayoutFrictionBase, FrictionHarness} from "test/PayoutFriction.t.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {BackingBound} from "test/BackingBound.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR, USDC_TO_WAD} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice Two fee-bearing currencies on a venue that burns 0 to 2 raw units on each part pull, driven through every
/// payout door with the float whole, reserved, drawn and gone. A payout that pulls from the venue is run twice from
/// the same state, with and without the venue's loss, so the books it moves for the friction are read off the
/// difference. The ghosts keep what the invariants cannot read back from the core
contract PayoutFrictionHandler is Test {
    enum Door {
        Collect,
        Rent,
        Contraction,
        ClaimFiat
    }

    struct Cur {
        uint256 sU;
        uint256 hU;
        uint256 qU;
        uint256 bU;
        uint256 sLossU;
        bool closed;
    }

    struct Snap {
        uint256 aU;
        uint256 aResU;
        uint256 tU;
        uint256 idle;
        uint256 mU;
        uint256 backing;
        Cur[2] cur;
    }

    /// @dev The most a venue's part pull may burn above its payment, by the adapters' own bound
    uint256 internal constant MAX_LOSS = 2;
    uint256 internal constant MIN_FIAT = 1e22;
    uint256 internal constant PRELUDE_PURSE = 1_000e6; // 6d
    uint256 internal constant PRELUDE_COLLECT = 200e6; // 6d
    uint256 internal constant PRELUDE_REFILL = 3_000e6; // 6d
    bytes4 internal constant FRICTION_EXCEEDS = bytes4(keccak256("Core__FrictionExceedsFloat(uint256,uint256)"));

    FrictionHarness internal meta;
    FaultyAYCAdapter internal venue;
    TestSwapper internal swapper;
    VifiKeeper internal keeper;
    IERC20 internal usdc = IERC20(Addresses.USDC);
    address internal admin;
    address internal vault;
    address internal issuer;
    address internal guardian;
    address internal curator;
    address internal feeTo = makeAddr("frictionFeeTo");
    bytes32[2] internal ids;
    address[2] internal holders;

    uint256 public loss;

    bool public protectedMoved;
    bool public frictionUnbooked;
    bool public stageOrderBroken;
    bool public wrongRefusal;
    bool public drawTouchedBooks;
    uint256 public handlerReverts;
    uint256 public refusals;
    uint256 public paid;
    uint256 public floatHits;
    uint256 public hubHits;
    uint256 public feeHits;
    uint256 public headroomHits;
    uint256[4] public doorRuns;
    uint256[4] public paidByDoor;

    constructor(
        FrictionHarness _meta,
        FaultyAYCAdapter _venue,
        TestSwapper _swapper,
        VifiKeeper _keeper,
        address[5] memory who, // admin, vault, issuer, guardian, curator
        bytes32[2] memory _ids,
        address[2] memory _holders
    ) {
        meta = _meta;
        venue = _venue;
        swapper = _swapper;
        keeper = _keeper;
        admin = who[0];
        vault = who[1];
        issuer = who[2];
        guardian = who[3];
        curator = who[4];
        ids = _ids;
        holders = _holders;
    }

    /*  reads  */

    function _snap() internal view returns (Snap memory s) {
        s.aU = meta.aU();
        s.aResU = meta.aResU();
        s.tU = meta.tU();
        s.idle = usdc.balanceOf(address(meta));
        bytes32[] memory list = new bytes32[](2);
        list[0] = ids[0];
        list[1] = ids[1];
        s.mU = BackingBound.mU(meta, list);
        s.backing = BackingBound.valueAum(meta);
        for (uint256 i = 0; i < 2; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            s.cur[i] = Cur(c.sU, c.hU, c.qU, c.bU, c.sLossU, c.terminated);
        }
    }

    function _free(Snap memory s) internal pure returns (uint256) {
        return s.aU > s.aResU ? s.aU - s.aResU : 0;
    }

    function unbooked() public view returns (bool) {
        Snap memory s = _snap();
        return s.mU > s.backing;
    }

    /// @dev What a friction can reach now: the unreserved float and each live currency's hub, vault fee book and
    /// headroom
    function _capacity() internal view returns (uint256 total) {
        Snap memory s = _snap();
        total = _free(s);
        for (uint256 i = 0; i < 2; i++) {
            if (s.cur[i].closed) continue;
            DataTypes.Currency memory c = meta.currency(ids[i]);
            total += c.hU + c.qU + (c.sU - c.rt.totalSupply() / USDC_TO_WAD);
        }
    }

    function _refusalOf(bytes memory reason) internal pure returns (bool) {
        // A contraction's refusal comes back wrapped by the PoolManager, so the selector is searched for
        if (reason.length < 4) return false;
        for (uint256 i = 0; i + 4 <= reason.length; i++) {
            bytes4 word = bytes4(reason[i]) | (bytes4(reason[i + 1]) >> 8) | (bytes4(reason[i + 2]) >> 16)
                | (bytes4(reason[i + 3]) >> 24);
            if (word == FRICTION_EXCEEDS) return true;
        }
        return false;
    }

    /*  the comparison between a run and its control  */

    /// @dev The run differs from its control by the friction the venue charged, booked on the float and the live
    /// stages in order, and by nothing else: the reservation, the purse, every rent and cut book, a closed
    /// currency's books and the idle USDC are the same
    function _compare(Snap memory ctl, Snap memory run, uint256 maxLoss) internal {
        if (ctl.backing < run.backing || ctl.backing - run.backing > maxLoss) {
            frictionUnbooked = true;
            return;
        }
        uint256 friction = ctl.backing - run.backing;
        if (run.aResU != ctl.aResU || run.tU != ctl.tU || run.idle != ctl.idle) protectedMoved = true;
        uint256 stageSum;
        uint256 hubSum;
        uint256 feeSum;
        uint256 headSum;
        for (uint256 i = 0; i < 2; i++) {
            Cur memory c = ctl.cur[i];
            Cur memory r = run.cur[i];
            if (r.bU != c.bU || r.sLossU != c.sLossU) protectedMoved = true;
            if (c.closed) {
                if (r.hU != c.hU || r.qU != c.qU || r.sU != c.sU) protectedMoved = true;
                continue;
            }
            if (r.hU > c.hU || r.qU > c.qU || r.sU > c.sU) {
                protectedMoved = true;
                return;
            }
            hubSum += c.hU - r.hU;
            feeSum += c.qU - r.qU;
            headSum += c.sU - r.sU;
        }
        if (run.aU > ctl.aU) {
            protectedMoved = true;
            return;
        }
        uint256 floatSum = ctl.aU - run.aU;
        stageSum = hubSum + feeSum + headSum;
        if (floatSum + stageSum != friction || ctl.mU - run.mU != friction) frictionUnbooked = true;
        if (run.mU > run.backing) frictionUnbooked = true;
        if (floatSum != 0) floatHits++;
        if (stageSum != 0 && _free(run) != 0) stageOrderBroken = true;
        if (hubSum != 0) hubHits++;
        if (feeSum != 0) {
            feeHits++;
            for (uint256 i = 0; i < 2; i++) {
                if (!run.cur[i].closed && run.cur[i].hU != 0) stageOrderBroken = true;
            }
        }
        if (headSum != 0) {
            headroomHits++;
            for (uint256 i = 0; i < 2; i++) {
                if (!run.cur[i].closed && (run.cur[i].hU != 0 || run.cur[i].qU != 0)) stageOrderBroken = true;
            }
        }
    }

    /// @dev Runs a door with the venue's loss at zero and at the campaign's loss from one state, and compares. The
    /// run stays; the control is undone. A refusal is legal only when the capacity cannot cover the worst friction
    function _race(Door door, uint256 idx, uint256 amount) internal {
        uint256 l = loss;
        uint256 capacity = _capacity();
        uint256 snapId = vm.snapshotState();
        venue.setWithdrawalLoss(0);
        (bool okCtl,, uint256 paidCtl) = _exec(door, idx, amount);
        Snap memory ctl = _snap();
        vm.revertToState(snapId);

        (bool okRun, bool refused, uint256 paidRun) = _exec(door, idx, amount);
        Snap memory run = _snap();
        // The revert undid this handler's counters, so everything below writes after it.
        doorRuns[uint256(door)]++;
        if (!okCtl) {
            handlerReverts++;
            return;
        }
        if (!okRun) {
            if (refused) {
                refusals++;
                if (capacity >= l) wrongRefusal = true;
            } else {
                handlerReverts++;
            }
            return;
        }
        paid += paidRun;
        paidByDoor[uint256(door)] += paidRun;
        if (paidRun != paidCtl) frictionUnbooked = true;
        _compare(ctl, run, l);
    }

    /// @dev One door call. Returns whether it paid, whether it refused over friction, and what it paid
    function _exec(Door door, uint256 idx, uint256 amount) internal returns (bool ok, bool refused, uint256 out) {
        bytes memory reason;
        if (door == Door.Collect) {
            vm.prank(admin);
            try meta.collectManagerFee(feeTo, amount) {
                return (true, false, amount);
            } catch (bytes memory r) {
                reason = r;
            }
        } else if (door == Door.Rent) {
            try meta.claimRent(ids[idx], issuer) returns (uint256 p) {
                return (true, false, p);
            } catch (bytes memory r) {
                reason = r;
            }
        } else if (door == Door.Contraction) {
            try swapper.contraction(ids[idx], amount, feeTo) returns (uint256 p) {
                return (true, false, p);
            } catch (bytes memory r) {
                reason = r;
            }
        } else {
            vm.prank(holders[idx]);
            try meta.claimFiat(ids[idx], amount) returns (uint256 p) {
                return (true, false, p);
            } catch (bytes memory r) {
                reason = r;
            }
        }
        return (false, _refusalOf(reason), 0);
    }

    function _live(uint256 seed) internal view returns (bool found, uint256 idx) {
        idx = seed % 2;
        if (!meta.currency(ids[idx]).terminated) return (true, idx);
        idx = 1 - idx;
        return (!meta.currency(ids[idx]).terminated, idx);
    }

    /*  the doors  */

    function collect(uint256 seed) external {
        uint256 purse = meta.tU();
        if (purse == 0) return;
        _race(Door.Collect, 0, bound(seed, 1, purse));
    }

    function _collect(uint256 amount) internal {
        uint256 purse = meta.tU();
        _race(Door.Collect, 0, amount < purse ? amount : purse);
    }

    function _fiatOf(uint256 idx) internal view returns (uint256) {
        return meta.currency(ids[idx]).ft.balanceOf(holders[idx]);
    }

    function claimRent(uint256 seed) external {
        _race(Door.Rent, seed % 2, 0);
    }

    function contraction(uint256 seed) external {
        (bool found, uint256 idx) = _live(seed);
        if (!found) return;
        uint256 fiat = meta.currency(ids[idx]).ft.balanceOf(holders[idx]);
        if (fiat < MIN_FIAT) return;
        _contraction(idx, bound(seed >> 8, fiat / 20, fiat));
    }

    function _contraction(uint256 idx, uint256 amount) internal {
        IERC20 ft = IERC20(address(meta.currency(ids[idx]).ft));
        vm.prank(holders[idx]);
        ft.transfer(address(swapper), amount);
        _race(Door.Contraction, idx, amount);
    }

    function claimFiat(uint256 seed) external {
        uint256 idx = seed % 2;
        DataTypes.Currency memory c = meta.currency(ids[idx]);
        if (!c.terminated) return;
        uint256 fiat = c.ft.balanceOf(holders[idx]);
        if (fiat == 0) return;
        _race(Door.ClaimFiat, idx, bound(seed >> 8, 1, fiat));
    }

    function _claimAll(uint256 idx) internal {
        uint256 fiat = meta.currency(ids[idx]).ft.balanceOf(holders[idx]);
        if (fiat != 0) _race(Door.ClaimFiat, idx, fiat);
    }

    /// @dev A friction of any size booked directly, to drive the deeper stages that a venue's few units never reach.
    /// It moves no backing, so only the books and the order are read
    function bookLarge(uint256 seed) external {
        uint256 capacity = _capacity();
        if (capacity == 0) return;
        _bookLarge(bound(seed, 1, capacity < 3_000e6 ? capacity : 3_000e6));
    }

    function _bookLarge(uint256 friction) internal {
        Snap memory pre = _snap();
        meta.exposed_bookFriction(friction);
        Snap memory post = _snap();
        if (post.aResU != pre.aResU || post.tU != pre.tU || post.idle != pre.idle) protectedMoved = true;
        uint256 total = pre.aU - post.aU;
        uint256 hubSum;
        uint256 feeSum;
        uint256 headSum;
        for (uint256 i = 0; i < 2; i++) {
            Cur memory c = pre.cur[i];
            Cur memory r = post.cur[i];
            if (r.bU != c.bU || r.sLossU != c.sLossU) protectedMoved = true;
            if (c.closed) {
                if (r.hU != c.hU || r.qU != c.qU || r.sU != c.sU) protectedMoved = true;
                continue;
            }
            hubSum += c.hU - r.hU;
            feeSum += c.qU - r.qU;
            headSum += c.sU - r.sU;
        }
        total += hubSum + feeSum + headSum;
        if (total != friction) frictionUnbooked = true;
        if (hubSum + feeSum + headSum != 0 && _free(post) != 0) stageOrderBroken = true;
        if (hubSum != 0) hubHits++;
        if (feeSum != 0) {
            feeHits++;
            for (uint256 i = 0; i < 2; i++) {
                if (!post.cur[i].closed && post.cur[i].hU != 0) stageOrderBroken = true;
            }
        }
        if (headSum != 0) {
            headroomHits++;
            for (uint256 i = 0; i < 2; i++) {
                if (!post.cur[i].closed && (post.cur[i].hU != 0 || post.cur[i].qU != 0)) stageOrderBroken = true;
            }
        }
    }

    /*  the books and the float  */

    function setLoss(uint256 seed) external {
        _setLoss(bound(seed, 0, MAX_LOSS));
    }

    function _setLoss(uint256 value) internal {
        loss = value;
        venue.setWithdrawalLoss(value);
    }

    function expand(uint256 seed) external {
        (bool found, uint256 idx) = _live(seed);
        if (!found) return;
        uint256 usdcIn = bound(seed >> 8, 100e6, 5_000e6);
        deal(address(usdc), address(swapper), usdcIn, true);
        swapper.expansion(ids[idx], usdcIn, holders[idx]);
    }

    function hub(uint256 seed) external {
        (bool found, uint256 idx) = _live(seed);
        if (!found) return;
        uint256 room = meta.deployableFloat();
        if (room == 0) return;
        uint256 amount = bound(seed >> 8, 1, room < 2_000e6 ? room : 2_000e6);
        vm.prank(admin);
        meta.pushToHub(ids[idx], amount);
    }

    function accrue(uint256 seed) external {
        vm.prank(vault);
        meta.accrueManagerFee(bound(seed, 1, 300e6));
    }

    function reserve(uint256 seed) external {
        uint256 ceiling = bound(seed, 0, meta.aU());
        vm.prank(vault);
        meta.reserveFloat(ceiling);
    }

    function release(uint256 seed) external {
        uint256 amount = bound(seed, 0, meta.aResU());
        vm.prank(vault);
        meta.releaseFloat(amount);
    }

    function put(uint256 seed) external {
        uint256 amount = bound(seed, 1, 5_000e6);
        deal(address(usdc), vault, amount, true);
        vm.startPrank(vault);
        usdc.approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev A vault draw books its friction on the unreserved float alone and withholds the rest from the payout, so
    /// no currency's book moves by it
    function draw(uint256 seed) external {
        uint256 max = meta.maxDraw();
        if (max == 0) return;
        _draw(bound(seed, 1, max));
    }

    function _draw(uint256 amount) internal {
        Snap memory pre = _snap();
        vm.prank(vault);
        try meta.drawFloat(amount) returns (uint256 delivered) {
            Snap memory post = _snap();
            for (uint256 i = 0; i < 2; i++) {
                if (
                    post.cur[i].hU != pre.cur[i].hU || post.cur[i].qU != pre.cur[i].qU
                        || post.cur[i].sU != pre.cur[i].sU || post.cur[i].bU != pre.cur[i].bU
                ) drawTouchedBooks = true;
            }
            if (post.tU != pre.tU || delivered + loss < amount) drawTouchedBooks = true;
        } catch {
            handlerReverts++;
        }
    }

    function deploy() external {
        _deploy();
    }

    function _deploy() internal {
        uint256 idle = usdc.balanceOf(address(meta));
        uint256 floor = meta.navL() / BUFFER_FLOOR_DIVISOR;
        if (idle <= floor + 1) return;
        vm.prank(admin);
        try meta.deployIdle(address(venue), idle - floor) {}
        catch {
            handlerReverts++;
        }
    }

    function terminate(uint256 seed) external {
        uint256 idx = seed % 2;
        if (meta.currency(ids[idx]).terminated) return;
        vm.prank(guardian);
        meta.cosignTermination(ids[idx]);
        vm.prank(curator);
        keeper.declareTermination(ids[idx]);
    }

    /// @dev The opening script, run once at setUp so every door and every stage is driven whatever the campaign
    /// draws: the float pays, then the hub, the fee book and the headroom, through all four doors
    function prelude() external {
        _setLoss(1);
        // A funded purse, so each collect below pays a real amount.
        _accrue(PRELUDE_PURSE);
        _deploy();
        // Idle is gone but the float is whole: the float pays the friction.
        _draw(usdc.balanceOf(address(meta)));
        _collect(PRELUDE_COLLECT);
        this.claimRent(0);
        _contraction(0, _fiatOf(0) / 4);
        // The float is gone: a hub pays.
        _draw(meta.maxDraw());
        _collect(PRELUDE_COLLECT);
        this.claimRent(0);
        _contraction(0, _fiatOf(0) / 4);
        _contraction(1, _fiatOf(1) / 4);
        // The hubs are drained, so the fee books pay.
        _bookLarge(_hubs() + 1);
        _collect(PRELUDE_COLLECT);
        this.claimRent(1);
        _contraction(1, _fiatOf(1) / 4);
        // A closed currency's holder claims, and the live sibling pays.
        this.terminate(0);
        _draw(meta.maxDraw()); // the closed currency left the vault its take in the float
        _claimAll(0);
        // The fee books are drained, so the headroom pays.
        _bookLarge(_fees() + 1);
        _collect(PRELUDE_COLLECT);
        this.claimRent(1);
        _contraction(1, _fiatOf(1) / 4);
        _setLoss(2);
        _collect(PRELUDE_COLLECT);
        this.expand(1);
        _exhaust();
        // The reach is refilled, so the campaign opens on a state where every stage can pay again.
        this.put(PRELUDE_REFILL);
        this.expand(1);
        this.accrue(1);
    }

    /// @dev Drains everything a friction can reach, then makes a payout meet one: the collect needs a venue pull, the
    /// venue burns a unit on it, and nothing is left to bear it, so the door refuses
    function _exhaust() internal {
        // The float is empty by now, so the vault puts some back for the purse to be booked on.
        this.put(PRELUDE_REFILL);
        _setLoss(1);
        _accrue(PRELUDE_PURSE);
        _deploy();
        _draw(usdc.balanceOf(address(meta)));
        _bookLarge(_capacity());
        _collect(PRELUDE_COLLECT);
    }

    function _accrue(uint256 amount) internal {
        vm.prank(vault);
        meta.accrueManagerFee(amount);
    }

    function _hubs() internal view returns (uint256 total) {
        for (uint256 i = 0; i < 2; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (!c.terminated) total += c.hU;
        }
    }

    function _fees() internal view returns (uint256 total) {
        for (uint256 i = 0; i < 2; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (!c.terminated) total += c.qU;
        }
    }
}

/// @notice No payout door books a venue's friction on the reservation, the rent, the holders' claims or the purse;
/// the friction is booked whole on the float and the live stages in order; and the backing covers the books after
/// every action
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract PayoutFrictionInvariantTest is PayoutFrictionBase {
    PayoutFrictionHandler internal handler;

    function setUp() public override {
        super.setUp();
        _two(5_000e6, 0, GAMMA_30BPS);
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        address[5] memory who = [address(this), lp, issuer, guardian, curator];
        bytes32[2] memory list = [a, b];
        address[2] memory owners = [holder, holderB];
        handler = new PayoutFrictionHandler(FrictionHarness(address(meta)), venue, swapper, keeper, who, list, owners);
        handler.prelude();
        bytes4[] memory selectors = new bytes4[](14);
        selectors[0] = PayoutFrictionHandler.collect.selector;
        selectors[1] = PayoutFrictionHandler.claimRent.selector;
        selectors[2] = PayoutFrictionHandler.contraction.selector;
        selectors[3] = PayoutFrictionHandler.claimFiat.selector;
        selectors[4] = PayoutFrictionHandler.bookLarge.selector;
        selectors[5] = PayoutFrictionHandler.setLoss.selector;
        selectors[6] = PayoutFrictionHandler.expand.selector;
        selectors[7] = PayoutFrictionHandler.hub.selector;
        selectors[8] = PayoutFrictionHandler.accrue.selector;
        selectors[9] = PayoutFrictionHandler.reserve.selector;
        selectors[10] = PayoutFrictionHandler.release.selector;
        selectors[11] = PayoutFrictionHandler.put.selector;
        selectors[12] = PayoutFrictionHandler.draw.selector;
        selectors[13] = PayoutFrictionHandler.deploy.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("frictionInvariantSender"));
    }

    /// @dev The opening script drove every door and every stage, so no seed leaves one of them unexercised
    function test_prelude_drivesEveryDoorAndEveryStage() public view {
        assertGt(handler.doorRuns(0), 0, "collectManagerFee ran");
        assertGt(handler.paidByDoor(0), 0, "collectManagerFee paid");
        assertGt(handler.refusals(), 0, "a payout refused with nothing in reach");
        assertGt(handler.doorRuns(1), 0, "claimRent ran");
        assertGt(handler.doorRuns(2), 0, "contraction ran");
        assertGt(handler.doorRuns(3), 0, "claimFiat ran");
        assertGt(handler.floatHits(), 0, "the float paid a friction");
        assertGt(handler.hubHits(), 0, "a hub paid");
        assertGt(handler.feeHits(), 0, "a fee book paid");
        assertGt(handler.headroomHits(), 0, "a headroom paid");
        assertGt(handler.paid(), 0, "the doors paid");
        assertEq(handler.handlerReverts(), 0, "no action reverted");
        assertFalse(handler.protectedMoved());
        assertFalse(handler.frictionUnbooked());
        assertFalse(handler.stageOrderBroken());
        assertFalse(handler.wrongRefusal());
        assertFalse(handler.drawTouchedBooks());
    }

    /// @dev The reservation, the purse, every rent and cut book, a closed currency's books and idle USDC are the same
    /// with and without the friction
    function invariant_noFrictionIsBookedOnAProtectedBook() public view {
        assertFalse(handler.protectedMoved(), "a friction moved a book it must not");
    }

    /// @dev The friction a venue charged equals what the float and the live stages gave up, and the books fell by it
    function invariant_theFrictionIsBookedWholeAndNeverPastTheBacking() public view {
        assertFalse(handler.frictionUnbooked(), "a friction was not booked whole");
    }

    function invariant_theStagesPayInOrder() public view {
        assertFalse(handler.stageOrderBroken(), "a stage paid before the one ahead of it was empty");
    }

    /// @dev A payout refuses over friction only when nothing in reach covers the worst friction
    function invariant_aRefusalMeansNothingInReachCoversTheFriction() public view {
        assertFalse(handler.wrongRefusal(), "a payout refused while the float and the stages could cover it");
    }

    function invariant_aVaultDrawSpendsNoCurrencyBook() public view {
        assertFalse(handler.drawTouchedBooks(), "a draw moved a currency's book or the purse");
    }

    /// @dev The books are backed after every action
    function invariant_theBackingCoversTheBooks() public view {
        assertFalse(handler.unbooked(), "the books exceed the backing");
    }

    function invariant_noActionReverted() public view {
        assertEq(handler.handlerReverts(), 0, "a handler action reverted");
    }
}
