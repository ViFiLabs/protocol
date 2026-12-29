// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";

import {AycFixture} from "test/Ayc.t.sol";

import {MetaVifiHarness} from "test/MetaVifiHarness.sol";

import {TestSwapper} from "test/TestSwapper.sol";

import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

import {idleFloorOf} from "test/utils/AycViews.sol";

import {ViFiFactory} from "src/ViFiFactory.sol";

import {IManagerFees} from "src/interfaces/core/IManagerFees.sol";

import {ICustodian} from "src/interfaces/core/ICustodian.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice MetaVifiHarness with the payout friction booking exposed, so a test can book a friction of any size
/// without a venue that can charge it
contract FrictionHarness is MetaVifiHarness {
    constructor(
        address usdc_,
        address poolManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        TerminationParams memory _termination
    )
        MetaVifiHarness(usdc_, poolManager_, rrMax_, governance_, pauseMax_, defendWindow_, defendCapBps_, _termination)
    {}

    function exposed_bookFriction(uint256 friction) external {
        _bookFriction(friction);
    }
}

/// @notice The fixture of the payout friction suites: two fee-bearing currencies on a scripted venue that burns a
/// chosen number of raw units on each part pull, so a friction is exact and the same in a run and in its control
abstract contract PayoutFrictionBase is AycFixture {
    uint256 internal constant GAMMA_30BPS = 0.003e18;
    uint256 internal constant ALPHA_60PCT = 6_000;
    uint256 internal constant PURSE = 1_000e6;
    uint256 internal constant EXPAND_A = 10_000e6;
    uint256 internal constant EXPAND_B = 4_000e6;

    FaultyAYCAdapter internal venue;
    TestSwapper internal swapper;
    address internal holder = makeAddr("holder");
    address internal holderB = makeAddr("holderB");
    address internal guardian = makeAddr("guardian");
    address internal curator = makeAddr("curator");
    bytes32 internal a;
    bytes32 internal b;
    bool internal appointed;

    function _deployCore() internal override returns (MetaVifiHarness metaVifi) {
        governance = _deployGovernance(address(this));
        metaVifi = FrictionHarness(
            CoreProxy.wrap(
                address(
                    new FrictionHarness(
                        Addresses.USDC,
                        Addresses.POOL_MANAGER,
                        RR_MAX,
                        address(governance),
                        PAUSE_MAX,
                        DEFEND_WINDOW,
                        DEFEND_CAP_BPS,
                        _terminationParams()
                    )
                ),
                _rampParams()
            )
        );
        governance.bindMetaVifi(address(metaVifi));
    }

    function setUp() public virtual override {
        super.setUp();
        meta.delistAdapter(address(adapter));
        venue = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(venue),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
    }

    function _currency(string memory name, uint256 provision, uint256 gamma_, uint256 alphaBps)
        internal
        returns (bytes32)
    {
        hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: name,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(name, rateSource),
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma_,
                thetaMin: THETA_MIN,
                alphaBps: alphaBps,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _expand(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(swapper), usdcIn);
        ftOut = swapper.expansion(id, usdcIn, to);
    }

    function _terminate(bytes32 id) internal {
        if (!appointed) {
            governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
            governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
            appointed = true;
        }
        vm.prank(guardian);
        meta.cosignTermination(id);
        vm.prank(curator);
        keeper.declareTermination(id);
    }

    /// @dev Two live currencies that charge a fee, so each has a vault fee book and rent, with a hub of hubA on the
    /// first and of hubB on the second. Returns the first's fiat that holder holds
    function _two(uint256 hubA, uint256 hubB, uint256 gamma_) internal returns (uint256 fiatA) {
        _fillFloat(GENESIS_FLOAT);
        a = _currency("NGN", PROVISION, gamma_, ALPHA_60PCT);
        b = _currency("GHS", PROVISION_2, gamma_, ALPHA_60PCT);
        if (hubA != 0) meta.pushToHub(a, hubA);
        if (hubB != 0) meta.pushToHub(b, hubB);
        fiatA = _expand(a, EXPAND_A, holder);
        _expand(b, EXPAND_B, holderB);
    }

    function _escrow(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.sU + c.hU + c.qU + c.bU;
    }

    function _freeFloat() internal view returns (uint256) {
        return meta.aU() > meta.aResU() ? meta.aU() - meta.aResU() : 0;
    }

    function _book(uint256 friction) internal {
        FrictionHarness(address(meta)).exposed_bookFriction(friction);
    }

    /// @dev What a friction can reach: the unreserved float and, for each live currency, the hub, the vault fee
    /// book and the headroom
    function _capacity() internal view returns (uint256 total) {
        total = _freeFloat();
        bytes32[2] memory both = [a, b];
        for (uint256 i = 0; i < both.length; i++) {
            DataTypes.Currency memory c = meta.currency(both[i]);
            if (c.terminated) continue;
            total += c.hU + c.qU + _cU(meta, both[i]);
        }
    }

    /// @dev One stage of the Vault's claim over two live currencies, restated: each takes its escrow's share of need,
    /// capped at what it holds, and what the caps leave is taken in registration order
    function _shares(uint256 need, uint256 eA, uint256 eB, uint256 capA, uint256 capB)
        internal
        pure
        returns (uint256 xA, uint256 xB)
    {
        uint256 total = eA + eB;
        xA = Math.min(Math.mulDiv(need, eA, total), capA);
        xB = Math.min(Math.mulDiv(need, eB, total), capB);
        uint256 left = need - xA - xB;
        uint256 moreA = Math.min(left, capA - xA);
        xA += moreA;
        left -= moreA;
        xB += Math.min(left, capB - xB);
    }
}

/// @notice A payout that pulls from a venue charges the venue's rounding to the Vault: the unreserved float first,
/// then each live currency's hub, vault fee book and headroom. Nothing else pays: not the reservation, the rent, a
/// closed currency's escrow or the purse
contract PayoutFrictionTest is PayoutFrictionBase {
    enum Door {
        Collect,
        Rent,
        Contraction,
        ClaimFiat
    }

    /// @dev Free: the float is whole and nothing is idle. Drawn: the vault drew the whole float. Reserved: the
    /// vault holds the whole float for fulfilled redemptions
    enum Mode {
        Free,
        Drawn,
        Reserved
    }

    enum Where {
        Float,
        HubA,
        FeeA,
        HeadA,
        HubB,
        FeeB,
        HeadB
    }

    struct Cur {
        uint256 sU;
        uint256 hU;
        uint256 qU;
        uint256 bU;
        uint256 sLossU;
    }

    struct Books {
        uint256 aU;
        uint256 aResU;
        uint256 tU;
        uint256 idle;
        uint256 mU;
        uint256 backing;
        Cur a;
        Cur b;
    }

    uint256 internal constant HUB = 5_000e6;
    uint256 internal constant REFILL = 10_000e6;

    address internal payee = makeAddr("payee");
    uint256 internal exitF;

    /*  fixture  */

    /// @dev Two live currencies, a hub of hubA on the first, the vault's purse and, per door, a holder's position.
    /// For ClaimFiat the first is closed and the second stays live. The venue holds every idle dollar above the
    /// buffer floor, and the mode then places the float. The venue's loss is zero until a test sets it
    function _stage(Door door, Mode mode, uint256 hubA, uint256 gamma_) internal {
        uint256 fiatA = _two(hubA, 0, gamma_);
        vm.prank(lp);
        meta.accrueManagerFee(PURSE);

        if (door == Door.Contraction) {
            exitF = fiatA / 2;
            IERC20 ft = IERC20(address(meta.currency(a).ft));
            vm.prank(holder);
            ft.transfer(address(swapper), exitF);
        }
        if (door == Door.ClaimFiat) _terminate(a);

        meta.deployIdle(address(venue), _idle() - idleFloorOf(meta));
        if (mode == Mode.Free) {
            uint256 idle = _idle();
            vm.prank(lp);
            meta.drawFloat(idle);
        } else {
            uint256 all = meta.maxDraw();
            vm.prank(lp);
            meta.drawFloat(all);
            if (mode == Mode.Reserved) {
                fundUSDC(lp, REFILL);
                vm.startPrank(lp);
                IERC20(Addresses.USDC).approve(address(meta), REFILL);
                meta.putFloat(REFILL);
                meta.reserveFloat(type(uint256).max);
                vm.stopPrank();
                meta.deployIdle(address(venue), _idle() - idleFloorOf(meta));
            }
        }
        // Free and Drawn leave nothing idle. Reserved keeps the buffer floor, which sits under every payout it drives.
        assertLt(_idle(), mode == Mode.Reserved ? PURSE : 1, "not vacuous: the payout reaches into the venue");
    }

    function _pay(Door door) internal returns (uint256 paid) {
        if (door == Door.Collect) {
            meta.collectManagerFee(address(this), PURSE);
            return PURSE;
        }
        if (door == Door.Rent) return meta.claimRent(a, issuer);
        if (door == Door.Contraction) return swapper.contraction(a, exitF, payee);
        uint256 fiat = meta.currency(a).ft.balanceOf(holder);
        vm.prank(holder);
        return meta.claimFiat(a, fiat);
    }

    function _cur(bytes32 id) internal view returns (Cur memory c) {
        DataTypes.Currency memory d = meta.currency(id);
        c = Cur(d.sU, d.hU, d.qU, d.bU, d.sLossU);
    }

    function _books() internal view returns (Books memory s) {
        s.aU = meta.aU();
        s.aResU = meta.aResU();
        s.tU = meta.tU();
        s.idle = _idle();
        s.mU = _mU(_ids(a, b));
        s.backing = _valueAum();
        s.a = _cur(a);
        s.b = _cur(b);
    }

    /// @dev Runs the door twice from one state: with no venue loss, and with `loss` raw units burned on the pull.
    /// Returns both books and what each paid
    function _race(Door door, uint256 loss)
        internal
        returns (Books memory ctl, Books memory run, uint256 paidCtl, uint256 paidRun)
    {
        uint256 snap = vm.snapshotState();
        venue.setWithdrawalLoss(0);
        paidCtl = _pay(door);
        ctl = _books();
        vm.revertToState(snap);
        venue.setWithdrawalLoss(loss);
        paidRun = _pay(door);
        run = _books();
    }

    /// @dev The run differs from its control by `friction` at `where` and nowhere else: no reservation, purse,
    /// rent, fiat claim or loss book moved by it, the books fell by the friction, and the backing still covers them
    function _assertFrictionAt(Books memory ctl, Books memory run, uint256 friction, Where where) internal pure {
        assertEq(ctl.aU - run.aU, where == Where.Float ? friction : 0, "float");
        assertEq(ctl.a.hU - run.a.hU, where == Where.HubA ? friction : 0, "hub a");
        assertEq(ctl.a.qU - run.a.qU, where == Where.FeeA ? friction : 0, "fee book a");
        assertEq(ctl.a.sU - run.a.sU, where == Where.HeadA ? friction : 0, "headroom a");
        assertEq(ctl.b.hU - run.b.hU, where == Where.HubB ? friction : 0, "hub b");
        assertEq(ctl.b.qU - run.b.qU, where == Where.FeeB ? friction : 0, "fee book b");
        assertEq(ctl.b.sU - run.b.sU, where == Where.HeadB ? friction : 0, "headroom b");
        assertEq(run.aResU, ctl.aResU, "the reservation");
        assertEq(run.tU, ctl.tU, "the purse");
        assertEq(run.a.bU, ctl.a.bU, "rent a");
        assertEq(run.b.bU, ctl.b.bU, "rent b");
        assertEq(run.a.sLossU, ctl.a.sLossU, "cut a");
        assertEq(run.b.sLossU, ctl.b.sLossU, "cut b");
        assertEq(run.idle, ctl.idle, "idle");
        assertEq(ctl.mU - run.mU, friction, "the books fell by the friction");
        assertEq(ctl.backing - run.backing, friction, "so did the backing");
        assertLe(run.mU, run.backing, "and the backing covers the books");
    }

    function _door(Door door, Mode mode, uint256 hubA, uint256 gamma_, uint256 loss, Where where) internal {
        _stage(door, mode, hubA, gamma_);
        if (mode == Mode.Reserved) assertGt(meta.aResU(), 0, "not vacuous: a reservation stands");
        assertEq(_freeFloat(), mode == Mode.Free ? meta.aU() : 0, "the unreserved float is as staged");
        (Books memory ctl, Books memory run, uint256 paidCtl, uint256 paidRun) = _race(door, loss);
        assertEq(paidRun, paidCtl, "the payout is paid in full");
        assertGt(paidRun, 0, "not vacuous: something was paid");
        _assertFrictionAt(ctl, run, loss, where);
    }

    /*  the unreserved float pays first  */

    function test_collectManagerFee_theFloatPaysTheFrictionFirst() public {
        _door(Door.Collect, Mode.Free, HUB, GAMMA_30BPS, 1, Where.Float);
    }

    function test_claimRent_theFloatPaysTheFrictionFirst() public {
        _door(Door.Rent, Mode.Free, HUB, GAMMA_30BPS, 1, Where.Float);
    }

    function test_contraction_theFloatPaysTheFrictionFirst() public {
        _door(Door.Contraction, Mode.Free, HUB, GAMMA_30BPS, 1, Where.Float);
    }

    function test_claimFiat_theFloatPaysTheFrictionFirst() public {
        _door(Door.ClaimFiat, Mode.Free, HUB, GAMMA_30BPS, 1, Where.Float);
    }

    /*  past the float, the hub pays  */

    function test_collectManagerFee_theHubPaysOnceTheFloatIsGone() public {
        _door(Door.Collect, Mode.Drawn, HUB, GAMMA_30BPS, 1, Where.HubA);
    }

    function test_claimRent_theHubPaysOnceTheFloatIsGone() public {
        _door(Door.Rent, Mode.Drawn, HUB, GAMMA_30BPS, 1, Where.HubA);
    }

    function test_contraction_theHubPaysOnceTheFloatIsGone() public {
        _door(Door.Contraction, Mode.Drawn, HUB, GAMMA_30BPS, 1, Where.HubA);
    }

    /// @dev The closed currency takes no share, so the live sibling pays; its hub is empty here, so its vault fee
    /// book does
    function test_claimFiat_aLiveSiblingPaysOnceTheFloatIsGone() public {
        _door(Door.ClaimFiat, Mode.Drawn, HUB, GAMMA_30BPS, 1, Where.FeeB);
    }

    /*  the reservation never pays  */

    function test_collectManagerFee_theReservationDoesNotPay() public {
        _door(Door.Collect, Mode.Reserved, HUB, GAMMA_30BPS, 1, Where.HubA);
    }

    function test_contraction_theReservationDoesNotPay() public {
        _door(Door.Contraction, Mode.Reserved, HUB, GAMMA_30BPS, 1, Where.HubA);
    }

    /*  the stages in order  */

    /// @dev With no hub, the vault fee book pays next
    function test_collectManagerFee_theFeeBookPaysWhenTheHubIsEmpty() public {
        _door(Door.Collect, Mode.Drawn, 0, GAMMA_30BPS, 1, Where.FeeA);
    }

    function test_claimRent_theFeeBookPaysWhenTheHubIsEmpty() public {
        _door(Door.Rent, Mode.Drawn, 0, GAMMA_30BPS, 1, Where.FeeA);
    }

    function test_contraction_theFeeBookPaysWhenTheHubIsEmpty() public {
        _door(Door.Contraction, Mode.Drawn, 0, GAMMA_30BPS, 1, Where.FeeA);
    }

    /// @dev A currency that charges no fee has no fee book, so with no hub the headroom pays it all
    function test_collectManagerFee_theHeadroomPaysWhenThereIsNoHubAndNoFeeBook() public {
        _stage(Door.Collect, Mode.Drawn, 0, 0);
        (Books memory ctl, Books memory run,,) = _race(Door.Collect, 2);
        assertEq(ctl.a.hU, 0);
        assertEq(ctl.a.qU, 0);
        _assertFrictionAt(ctl, run, 2, Where.HeadA);
    }

    /// @dev A hub of one unit pays its unit, the empty fee book pays nothing, and the headroom pays the other unit
    function test_collectManagerFee_aHubOfOneUnitPaysItsUnitAndTheHeadroomPaysTheRest() public {
        _stage(Door.Collect, Mode.Drawn, 1, 0);
        assertEq(meta.currency(a).hU, 1);
        assertEq(meta.currency(a).qU, 0);
        (Books memory ctl, Books memory run,,) = _race(Door.Collect, 2);
        assertEq(ctl.a.hU - run.a.hU, 1, "the hub pays its one unit");
        assertEq(ctl.a.qU - run.a.qU, 0, "the empty fee book pays nothing");
        assertEq(ctl.a.sU - run.a.sU, 1, "and the headroom pays the other");
        assertEq(ctl.aU - run.aU, 0);
        assertEq(run.tU, ctl.tU);
        assertEq(run.aResU, ctl.aResU);
        assertEq(ctl.mU - run.mU, 2);
        assertLe(run.mU, run.backing);
    }

    function test_collectManagerFee_reportsTheFrictionTheVaultBore() public {
        _stage(Door.Collect, Mode.Drawn, HUB, GAMMA_30BPS);
        venue.setWithdrawalLoss(1);

        vm.expectEmit(address(meta));
        emit IManagerFees.ManagerFeeCollected(address(this), PURSE, 1);
        meta.collectManagerFee(address(this), PURSE);
    }

    /*  the booking of a friction of any size  */

    function test_bookFriction_aFrictionInsideTheFreeFloatTouchesNoCurrency() public {
        _two(HUB, HUB, GAMMA_30BPS);
        Cur memory beforeA = _cur(a);
        Cur memory beforeB = _cur(b);
        uint256 floatBefore = meta.aU();

        _book(floatBefore);

        assertEq(meta.aU(), 0, "the float paid all of it");
        Cur memory afterA = _cur(a);
        Cur memory afterB = _cur(b);
        assertEq(afterA.hU, beforeA.hU);
        assertEq(afterA.qU, beforeA.qU);
        assertEq(afterA.sU, beforeA.sU);
        assertEq(afterB.hU, beforeB.hU);
        assertEq(afterB.qU, beforeB.qU);
        assertEq(afterB.sU, beforeB.sU);
    }

    /// @dev The float pays what is unreserved, and each hub pays its share of the rest in proportion to its
    /// currency's escrow, capped at what it holds. The second hub is small enough to hit its cap, so the first takes
    /// what the cap leaves
    function test_bookFriction_theHubsPayInProportionToEscrowPastTheFloat() public {
        _two(HUB, 100e6, GAMMA_30BPS);
        uint256 toReserve = meta.aU() - 50e6;
        vm.prank(lp);
        meta.reserveFloat(toReserve);
        assertEq(_freeFloat(), 50e6);
        uint256 rest = 1_500e6;
        uint256 eA = _escrow(a);
        uint256 eB = _escrow(b);
        Cur memory beforeA = _cur(a);
        Cur memory beforeB = _cur(b);
        uint256 reserved = meta.aResU();
        (uint256 xA, uint256 xB) = _shares(rest, eA, eB, beforeA.hU, beforeB.hU);
        assertEq(xB, beforeB.hU, "not vacuous: the second hub is drained at its cap");
        assertEq(xA + xB, rest);

        _book(50e6 + rest);

        assertEq(meta.aU(), reserved, "the unreserved float is gone and the reservation is whole");
        assertEq(meta.aResU(), reserved);
        assertEq(beforeA.hU - _cur(a).hU, xA, "first hub");
        assertEq(beforeB.hU - _cur(b).hU, xB, "second hub");
        assertEq(_cur(a).qU, beforeA.qU);
        assertEq(_cur(a).sU, beforeA.sU);
        assertEq(_cur(b).qU, beforeB.qU);
        assertEq(_cur(b).sU, beforeB.sU);
    }

    /// @dev Each stage is drained before the next is touched, and each one divides by the escrow that is left
    function test_bookFriction_aDrainedStageCarriesToTheNextInOrder() public {
        _two(HUB, 1_000e6, GAMMA_30BPS);
        vm.prank(lp);
        meta.reserveFloat(type(uint256).max);
        assertEq(_freeFloat(), 0);
        Cur memory beforeA = _cur(a);
        Cur memory beforeB = _cur(b);
        uint256 eA = _escrow(a) - beforeA.hU - beforeA.qU;
        uint256 eB = _escrow(b) - beforeB.hU - beforeB.qU;
        uint256 headA = _cU(meta, a);
        uint256 headB = _cU(meta, b);
        uint256 extra = 700e6;
        assertGt(beforeA.qU, 0, "not vacuous: the fee books hold something");
        (uint256 xA, uint256 xB) = _shares(extra, eA, eB, headA, headB);

        _book(beforeA.hU + beforeB.hU + beforeA.qU + beforeB.qU + extra);

        assertEq(_cur(a).hU + _cur(b).hU, 0, "the hubs are drained");
        assertEq(_cur(a).qU + _cur(b).qU, 0, "then the fee books");
        assertEq(beforeA.sU - _cur(a).sU, xA, "and the headroom of the first pays its share of the rest");
        assertEq(beforeB.sU - _cur(b).sU, xB, "and of the second");
        assertEq(xA + xB, extra);
    }

    /// @dev With no hub, the fee books pay in proportion
    function test_bookFriction_theFeeBooksPayInProportionOnceTheHubsAreEmpty() public {
        _two(0, 0, GAMMA_30BPS);
        vm.prank(lp);
        meta.reserveFloat(type(uint256).max);
        Cur memory beforeA = _cur(a);
        Cur memory beforeB = _cur(b);
        uint256 need = 3e6;
        (uint256 xA, uint256 xB) = _shares(need, _escrow(a), _escrow(b), beforeA.qU, beforeB.qU);
        assertEq(xA + xB, need);

        _book(need);

        assertEq(beforeA.qU - _cur(a).qU, xA);
        assertEq(beforeB.qU - _cur(b).qU, xB);
        assertEq(_cur(a).sU, beforeA.sU);
        assertEq(_cur(b).sU, beforeB.sU);
    }

    /// @dev A closed currency takes no share in any stage: its escrow is its holders' claim and its rent
    function test_bookFriction_aClosedCurrencyTakesNoShare() public {
        _two(1_000e6, 1_000e6, GAMMA_30BPS);
        _terminate(a);
        vm.prank(lp);
        meta.reserveFloat(type(uint256).max);
        Cur memory closedBefore = _cur(a);
        Cur memory liveBefore = _cur(b);
        uint256 f = liveBefore.hU + liveBefore.qU + 5e6;

        _book(f);

        Cur memory closedAfter = _cur(a);
        assertEq(closedAfter.hU, closedBefore.hU, "closed hub");
        assertEq(closedAfter.qU, closedBefore.qU, "closed fee book");
        assertEq(closedAfter.sU, closedBefore.sU, "closed escrow");
        assertEq(closedAfter.bU, closedBefore.bU, "closed rent");
        assertEq(closedAfter.sLossU, closedBefore.sLossU, "closed cut");
        Cur memory liveAfter = _cur(b);
        assertEq(liveAfter.hU, 0);
        assertEq(liveAfter.qU, 0);
        assertEq(liveBefore.sU - liveAfter.sU, 5e6, "the live sibling's headroom took the rest");
        assertEq(liveAfter.bU, liveBefore.bU, "and its rent was left alone");
    }

    /// @dev Two live currencies beside a closed one that still holds escrow: the closed one pays nothing and is not
    /// in the base the live ones share by, so each live hub pays its own share of the escrow of the two live
    /// currencies alone
    function test_bookFriction_aClosedCurrencysEscrowIsNotInTheProRataBase() public {
        _two(1_000e6, 1_000e6, GAMMA_30BPS);
        _fillFloat(PROVISION_2);
        bytes32 c = _currency("KES", PROVISION_2, GAMMA_30BPS, ALPHA_60PCT);
        meta.pushToHub(c, 1_000e6);
        _expand(c, EXPAND_B, holder);
        _terminate(c);
        vm.prank(lp);
        meta.reserveFloat(type(uint256).max);
        assertEq(_freeFloat(), 0);

        Cur memory closedBefore = _cur(c);
        Cur memory beforeA = _cur(a);
        Cur memory beforeB = _cur(b);
        uint256 eA = _escrow(a);
        uint256 eB = _escrow(b);
        uint256 eC = _escrow(c);
        uint256 need = 300e6;
        (uint256 xA, uint256 xB) = _shares(need, eA, eB, beforeA.hU, beforeB.hU);
        assertGt(eC, 0, "not vacuous: the closed currency holds escrow");
        assertGt(closedBefore.sU, 0, "in its holders' claim");
        assertLt(xA + xB, beforeA.hU + beforeB.hU, "no hub is drained, so the split is the pro rata one");
        assertNotEq(
            xB, Math.mulDiv(need, eB, eA + eB + eC), "not vacuous: counting the closed escrow would change the split"
        );

        _book(need);

        assertEq(beforeA.hU - _cur(a).hU, xA, "first live hub");
        assertEq(beforeB.hU - _cur(b).hU, xB, "second live hub");
        assertEq(xA + xB, need);
        Cur memory closedAfter = _cur(c);
        assertEq(closedAfter.hU, closedBefore.hU, "closed hub");
        assertEq(closedAfter.qU, closedBefore.qU, "closed fee book");
        assertEq(closedAfter.sU, closedBefore.sU, "closed escrow");
        assertEq(closedAfter.bU, closedBefore.bU, "closed rent");
        assertEq(closedAfter.sLossU, closedBefore.sLossU, "closed cut");
        assertEq(_cur(a).qU, beforeA.qU);
        assertEq(_cur(b).qU, beforeB.qU);
    }

    /// @dev A friction past the float and every live stage refuses with its exact error, and one unit less than all
    /// of it is booked, leaving the reservation, the rent, a closed currency's claims and the purse where they were
    function test_bookFriction_pastEveryStageRefusesAndTheCapacityIsBookedWhole() public {
        _two(HUB, 1_000e6, GAMMA_30BPS);
        vm.prank(lp);
        meta.accrueManagerFee(PURSE);
        uint256 toReserve = meta.aU() - 10e6;
        vm.prank(lp);
        meta.reserveFloat(toReserve);
        uint256 free = _freeFloat();
        uint256 capacity = _capacity();
        Cur memory beforeA = _cur(a);
        Cur memory beforeB = _cur(b);
        uint256 reserved = meta.aResU();
        uint256 purse = meta.tU();

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__FrictionExceedsFloat.selector, capacity + 1, free));
        _book(capacity + 1);
        assertEq(_cur(a).hU, beforeA.hU, "the refusal booked nothing");
        assertEq(meta.aU(), reserved + free);

        _book(capacity);

        assertEq(meta.aU(), reserved, "the float is down to the reservation");
        assertEq(meta.aResU(), reserved);
        assertEq(meta.tU(), purse, "the purse");
        assertEq(_cur(a).bU, beforeA.bU, "rent a");
        assertEq(_cur(b).bU, beforeB.bU, "rent b");
        assertEq(_cur(a).hU + _cur(a).qU + _cU(meta, a), 0, "every stage of a is drained");
        assertEq(_cur(b).hU + _cur(b).qU + _cU(meta, b), 0, "every stage of b is drained");
    }

    /*  the refusal on purpose  */

    /// @dev Every currency is closed and the float is gone: the claim refuses, and the holder keeps the fiat
    function test_claimFiat_refusesWhenNoLiveCurrencyAndNoFloatCanBearTheFriction() public {
        uint256 fiatA = _two(0, 0, GAMMA_30BPS);
        _terminate(a);
        _terminate(b);
        meta.deployIdle(address(venue), _idle() - idleFloorOf(meta));
        uint256 all = meta.maxDraw();
        vm.prank(lp);
        meta.drawFloat(all);
        assertEq(_idle(), 0);
        venue.setWithdrawalLoss(1);
        uint256 claimBefore = meta.currency(a).sU;

        vm.prank(holder);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__FrictionExceedsFloat.selector, 1, 0));
        meta.claimFiat(a, fiatA);

        assertEq(meta.currency(a).ft.balanceOf(holder), fiatA, "the holder kept the fiat");
        assertEq(meta.currency(a).sU, claimBefore, "and the claim stands");
    }

    function test_collectManagerFee_refusesWhenNoLiveCurrencyAndNoFloatCanBearTheFriction() public {
        _two(0, 0, GAMMA_30BPS);
        vm.prank(lp);
        meta.accrueManagerFee(PURSE);
        _terminate(a);
        _terminate(b);
        meta.deployIdle(address(venue), _idle() - idleFloorOf(meta));
        uint256 all = meta.maxDraw();
        vm.prank(lp);
        meta.drawFloat(all);
        venue.setWithdrawalLoss(1);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__FrictionExceedsFloat.selector, 1, 0));
        meta.collectManagerFee(address(this), PURSE);

        assertEq(meta.tU(), PURSE, "the purse still stands");
    }

    /// @dev The recovery the refusal leaves: a payout up to the core's idle USDC pulls nothing from a venue
    function test_collectManagerFee_aPieceWithinIdleUSDCPaysWhenTheFullAmountRefuses() public {
        _two(0, 0, GAMMA_30BPS);
        vm.prank(lp);
        meta.accrueManagerFee(PURSE);
        _terminate(a);
        _terminate(b);
        meta.deployIdle(address(venue), _idle() - idleFloorOf(meta));
        uint256 all = meta.maxDraw();
        vm.prank(lp);
        meta.drawFloat(all);
        venue.setWithdrawalLoss(1);
        fundUSDC(address(meta), 400e6);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__FrictionExceedsFloat.selector, 1, 0));
        meta.collectManagerFee(address(this), PURSE);

        meta.collectManagerFee(address(this), 400e6);
        assertEq(meta.tU(), PURSE - 400e6, "the piece within idle USDC was paid");
    }

    /*  the doors that keep the float alone  */

    /// @dev A vault draw books its friction on the unreserved float only and withholds the rest from its payout, so a
    /// currency's books are never spent on it
    function test_drawFloat_withholdsTheFrictionAndSpendsNoCurrencyBooks() public {
        _stage(Door.Collect, Mode.Reserved, HUB, GAMMA_30BPS);
        venue.setWithdrawalLoss(1);
        uint256 amount = meta.aResU();
        Cur memory beforeA = _cur(a);
        Cur memory beforeB = _cur(b);
        uint256 purse = meta.tU();
        assertEq(_freeFloat(), 0);
        assertGt(amount, _idle(), "not vacuous: the draw reaches into the venue");

        vm.expectEmit(address(meta));
        emit ICustodian.FloatDrawn(amount, 0, amount - 1, amount);
        vm.prank(lp);
        uint256 delivered = meta.drawFloat(amount);

        assertEq(delivered, amount - 1, "the vault is paid less the friction");
        assertEq(meta.aU(), 0);
        assertEq(meta.aResU(), 0);
        assertEq(meta.tU(), purse);
        Cur memory afterA = _cur(a);
        Cur memory afterB = _cur(b);
        assertEq(afterA.hU, beforeA.hU, "hub a");
        assertEq(afterA.qU, beforeA.qU, "fee book a");
        assertEq(afterA.sU, beforeA.sU, "escrow a");
        assertEq(afterB.hU, beforeB.hU, "hub b");
        assertEq(afterB.qU, beforeB.qU, "fee book b");
        assertEq(afterB.sU, beforeB.sU, "escrow b");
        assertLe(_mU(_ids(a, b)), _valueAum(), "and the backing covers the books");
    }

    /// @dev A draw that leaves free float behind lets the float bear the venue's friction, so the vault is paid in
    /// full and the float falls by the draw and the friction. The event names both
    function test_drawFloat_emitsTheFrictionTheFreeFloatAbsorbed() public {
        _stage(Door.Collect, Mode.Free, HUB, GAMMA_30BPS);
        venue.setWithdrawalLoss(1);
        uint256 amount = meta.aU() / 2;
        assertGt(amount, _idle(), "not vacuous: the draw reaches into the venue");
        uint256 floatBefore = meta.aU();

        vm.expectEmit(address(meta));
        emit ICustodian.FloatDrawn(amount, 1, amount, 0);
        vm.prank(lp);
        uint256 delivered = meta.drawFloat(amount);

        assertEq(delivered, amount, "the vault is paid in full");
        assertEq(floatBefore - meta.aU(), amount + 1, "the float fell by the draw and the friction it bore");
    }

    /// @dev A deployment is optional, so its friction is never spent on a currency's books: it refuses with the
    /// float whole and every stage funded
    function test_deployIdle_refusesInsteadOfSpendingACurrencysBooks() public {
        _stage(Door.Collect, Mode.Reserved, HUB, GAMMA_30BPS);
        fundUSDC(address(meta), 2_000e6);
        venue.setDepositLoss(1);
        assertEq(_freeFloat(), 0);
        assertGt(meta.currency(a).hU, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__FrictionExceedsFloat.selector, 1, 0));
        meta.deployIdle(address(venue), 1_000e6);
    }
}

/// @notice The booking over a fuzzed hub, reservation and friction, against the two live currencies of a fixed state
contract PayoutFrictionFuzzTest is PayoutFrictionBase {
    function setUp() public override {
        super.setUp();
        _two(0, 0, GAMMA_30BPS);
    }

    /// @dev A friction inside the capacity is booked whole, float first, then the hubs, the fee books and the
    /// headroom in that order, and never off the reservation, the rent or the purse; a friction past it refuses with
    /// the exact error and books nothing
    function test_fuzz_bookFriction_isBookedInStageOrderOrRefusedWhole(
        uint256 hubA,
        uint256 hubB,
        uint256 reserveSeed,
        uint256 friction
    ) public {
        hubA = bound(hubA, 0, 3_000e6);
        hubB = bound(hubB, 0, 3_000e6);
        if (hubA != 0) meta.pushToHub(a, hubA);
        if (hubB != 0) meta.pushToHub(b, hubB);
        vm.prank(lp);
        meta.accrueManagerFee(PURSE);
        uint256 toReserve = bound(reserveSeed, 0, meta.aU());
        vm.prank(lp);
        meta.reserveFloat(toReserve);

        uint256 free = _freeFloat();
        uint256 capacity = _capacity();
        friction = bound(friction, 1, capacity + 50e6);
        DataTypes.Currency memory beforeA = meta.currency(a);
        DataTypes.Currency memory beforeB = meta.currency(b);
        uint256 floatBefore = meta.aU();
        uint256 reserved = meta.aResU();
        uint256 purse = meta.tU();

        if (friction > capacity) {
            vm.expectRevert(abi.encodeWithSelector(Errors.Core__FrictionExceedsFloat.selector, friction, free));
            _book(friction);
            assertEq(meta.aU(), floatBefore, "a refusal books nothing");
            return;
        }
        _book(friction);

        _assertBookedInStageOrder(beforeA, beforeB, floatBefore, free, friction);
        assertEq(meta.aResU(), reserved, "the reservation");
        assertEq(meta.tU(), purse, "the purse");
    }

    /// @dev The stage checks of a friction booked whole, kept out of the fuzz test so the test compiles without via-IR
    function _assertBookedInStageOrder(
        DataTypes.Currency memory beforeA,
        DataTypes.Currency memory beforeB,
        uint256 floatBefore,
        uint256 free,
        uint256 friction
    ) internal view {
        DataTypes.Currency memory afterA = meta.currency(a);
        DataTypes.Currency memory afterB = meta.currency(b);
        uint256 fromFloat = floatBefore - meta.aU();
        uint256 fromHubs = (beforeA.hU - afterA.hU) + (beforeB.hU - afterB.hU);
        uint256 fromFees = (beforeA.qU - afterA.qU) + (beforeB.qU - afterB.qU);
        uint256 fromHeadroom = (beforeA.sU - afterA.sU) + (beforeB.sU - afterB.sU);

        assertEq(fromFloat + fromHubs + fromFees + fromHeadroom, friction, "the friction is booked whole");
        assertEq(fromFloat, Math.min(friction, free), "the unreserved float pays first");
        assertEq(afterA.bU, beforeA.bU, "rent a");
        assertEq(afterB.bU, beforeB.bU, "rent b");
        if (fromHubs != 0) assertEq(_freeFloat(), 0, "a hub paid only once the float was gone");
        if (fromFees != 0) assertEq(afterA.hU + afterB.hU, 0, "a fee book paid only once the hubs were empty");
        if (fromHeadroom != 0) {
            assertEq(afterA.qU + afterB.qU, 0, "the headroom paid only once the fee books were empty");
        }
    }
}
