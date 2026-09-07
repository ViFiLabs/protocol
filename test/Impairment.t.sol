// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AycTest} from "./Ayc.t.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {BaseAYCAdapter} from "src/BaseAYCAdapter.sol";
import {Addresses} from "src/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Canon's impairment waterfall (§5.5, the signed mark at `core-maths.md:429`), stage
/// one and only stage one: a loss that fits inside the slack `value(AUM) - M_U` books NOTHING
/// -- "nothing booked was destroyed, so nothing books" -- and a loss past it still refuses,
/// because what comes next is the Vault claim `A_U -> H_U -> Q_U -> C_U`, which is M6 Task 2.
/// @dev THE FIXTURE IS `AycTest`'s DELIBERATELY, FOR THE BOUND AND NOT FOR THE CONVENIENCE.
/// Stage 1 is defined as the gap in canon's singleton bound (`:154`), and `_assertBackingCoversBuckets`
/// -- now `_mU` against `_valueAum` -- is where this suite already pairs those two quantities.
/// Writing a second `M_U` here is how the slack the contract absorbs and the bound the suite
/// asserts come to mean different things without either one changing.
/// @dev THE IMPAIRMENT IS DRIVEN BY MOCKING THE ADAPTER'S OWN `valuationInUSDC`, the same way
/// `AycTest.test_markYield_refusesAnImpairment` drives it, and that is a real external boundary
/// rather than a fabricated internal state: the adapter reports what a third-party venue is
/// worth, and a venue whose value falls is exactly the event this branch exists for. sUSDS's
/// price per share does not fall, so the fork cannot supply the event itself.
/// @dev THE SLACK IS SUPPLIED BY A BARE USDC DONATION, AND IT HAS TO BE. `M_U == idle USDC +
/// aycMarked` holds across every path in `MetaVifi` (the pre-AYC half of it is written up at
/// `src/MetaVifi.sol:269`), so `slack == aycValue() - aycMarked` -- which is negative exactly
/// when the impairment branch is entered. `test_slack_isTheUnrecognizedGainWhileTheBooksAreTight`
/// pins that identity. A donation is the one thing in reach that raises the asset side without
/// booking a bucket: it is permissionless -- USDC is a plain ERC-20 and anyone may transfer to
/// the core -- and the core already reasons about it (`_fund`: a donation "changes no book").
/// In the protocol's general shape the same slack comes from a SECOND venue's unrecognized
/// gain, which is why `aycMarked` is keyed by venue; this POC binds one adapter, so the
/// donation stands in for it.
contract ImpairmentTest is AycTest {
    /// @dev The unbooked backing every absorption test spends, USDC 6 dp. Two orders of
    /// magnitude above the ~71 USDC the venue accrues over the fixture's 30-day warp, so the
    /// slack is dominated by the donation rather than by a figure that moves with the pinned
    /// block's sUSDS rate -- and comfortably above 1, which is what makes "strictly inside the
    /// slack" and "exactly at it" two distinguishable states.
    uint256 internal constant DONATION = 1_000e6;

    address internal donor = makeAddr("donor");

    /*  what a mark must not move  */

    /// @dev Every bucket stage 1 is forbidden to touch, plus the two numbers that would report
    /// it if one moved anyway: `navL()` and the watermark. `cU` is carried even though it is
    /// derived from `sU` -- canon's `C_U` stage is implemented as an `S_U` decrement (D43), so
    /// a purse read is the assertion that would survive that stage being written in the wrong
    /// branch.
    struct Ledger {
        uint256 aU;
        uint256 navL;
        uint256 marked;
        uint256[] sU;
        uint256[] hU;
        uint256[] qU;
        uint256[] bU;
        uint256[] cU;
    }

    function _read(bytes32[] memory ids) internal view returns (Ledger memory l) {
        l.aU = meta.aU();
        l.navL = meta.navL();
        l.marked = meta.aycMarked(address(adapter));
        l.sU = new uint256[](ids.length);
        l.hU = new uint256[](ids.length);
        l.qU = new uint256[](ids.length);
        l.bU = new uint256[](ids.length);
        l.cU = new uint256[](ids.length);
        for (uint256 i = 0; i < ids.length; i++) {
            MetaVifi.Currency memory c = meta.currency(ids[i]);
            l.sU[i] = c.sU;
            l.hU[i] = c.hU;
            l.qU[i] = c.qU;
            l.bU[i] = c.bU;
            l.cU[i] = meta.cU(ids[i]);
        }
    }

    function _assertUnmoved(Ledger memory was, bytes32[] memory ids, string memory when) internal view {
        assertEq(meta.aU(), was.aU, string.concat("A_U unmoved ", when));
        assertEq(meta.navL(), was.navL, string.concat("navL unmoved ", when));
        assertEq(meta.aycMarked(address(adapter)), was.marked, string.concat("the watermark did not advance ", when));
        for (uint256 i = 0; i < ids.length; i++) {
            MetaVifi.Currency memory c = meta.currency(ids[i]);
            assertEq(c.sU, was.sU[i], string.concat("S_U unmoved ", when));
            assertEq(c.hU, was.hU[i], string.concat("H_U unmoved ", when));
            assertEq(c.qU, was.qU[i], string.concat("Q_U unmoved ", when));
            assertEq(c.bU, was.bU[i], string.concat("B_U unmoved ", when));
            assertEq(meta.cU(ids[i]), was.cU[i], string.concat("C_U unmoved ", when));
        }
    }

    /*  driving the two sides of the bound  */

    /// @dev Canon's slack, `value(AUM) - M_U`, off the suite's one definition of each side.
    function _slack(bytes32[] memory ids) internal view returns (uint256) {
        return _valueAum() - _mU(ids);
    }

    /// @dev Unbooked backing, arriving the only way it can: a plain ERC-20 transfer from an
    /// address the protocol has never heard of. Nothing is minted, no bucket is credited, and
    /// `M_U` does not move -- which is the whole point.
    function _donate(uint256 amount) internal {
        fundUSDC(donor, amount);
        vm.prank(donor);
        IERC20(Addresses.USDC).transfer(address(meta), amount);
    }

    /// @dev Makes the venue report `live`. The adapter is the trust boundary between the core
    /// and a third-party yield venue, and reporting less than it did is behaviour a real venue
    /// has; this is that boundary misbehaving, not a state the core cannot reach.
    function _impairTo(uint256 live) internal {
        vm.mockCall(address(adapter), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), abi.encode(live));
    }

    /// @dev Genesis, a deployed venue, a real 30-day accrual, and `DONATION` of unbooked
    /// backing on top -- the state every absorption test below starts from.
    function _fixtureWithSlack(bytes32[] memory ids) internal {
        meta.deployIdle(25_000e6);
        vm.warp(block.timestamp + 30 days);
        _donate(DONATION);
        assertGt(_slack(ids), 1, "the fixture really has slack to absorb into");
    }

    /*  stage 1: slack absorbs, and nothing books  */

    /// @dev Canon `:429`, stage 1 verbatim: the loss "nets against the *unrecognized* gain
    /// `value(AUM) - M_U` with **no bucket entry at all** -- nothing booked was destroyed, so
    /// nothing books". One unit inside the slack, so the loss is unambiguously absorbed and the
    /// bound below is still a STRICT inequality afterwards.
    /// @dev TWO CURRENCIES, so "no bucket moved" is a statement about the registry rather than
    /// about one entry: canon's booked stages spread per-VFE `∝ E_U`, so a stage that fired in
    /// this branch by mistake would move both, and a suite with one currency could not tell a
    /// spread from a singleton write.
    function test_markYield_slackAbsorbsALossInsideItAndBooksNothing() public {
        bytes32 a = _createNgn();
        bytes32 b = _createCurrency("vGHS", PROVISION_2);
        bytes32[] memory ids = _ids(a, b);
        _fixtureWithSlack(ids);

        uint256 loss = _slack(ids) - 1; // strictly inside
        uint256 impaired = meta.aycValue() - loss;
        Ledger memory was = _read(ids);
        assertLt(impaired, was.marked, "not vacuous: the venue really falls below the watermark");

        _impairTo(impaired);
        assertEq(meta.markYield(), 0, "a loss inside the slack recognizes nothing");

        _assertUnmoved(was, ids, "after a loss inside the slack");
        assertEq(_slack(ids), 1, "the slack absorbed the loss and the last unit of it survives");
        _assertBackingCoversBuckets(ids, "after a loss inside the slack");
    }

    /// @dev The boundary: a loss of exactly the slack. `value(AUM)` lands ON `M_U`, canon's
    /// bound holds as the equality it is written as an inequality to allow, and stage 1 still
    /// books nothing -- the residual canon hands stage 2 is "the portion that would push
    /// `value(AUM)` BELOW `M_U`", and at the boundary that portion is zero.
    function test_markYield_absorbsALossOfExactlyTheSlack() public {
        bytes32 id = _createNgn();
        bytes32[] memory ids = _ids(id);
        _fixtureWithSlack(ids);

        uint256 loss = _slack(ids);
        uint256 impaired = meta.aycValue() - loss;
        Ledger memory was = _read(ids);
        assertLt(impaired, was.marked, "not vacuous: the venue really falls below the watermark");

        _impairTo(impaired);
        assertEq(meta.markYield(), 0, "the boundary loss books nothing either");

        _assertUnmoved(was, ids, "at the boundary");
        assertEq(_valueAum(), _mU(ids), "value(AUM) sits exactly on M_U");
        _assertBackingCoversBuckets(ids, "at the boundary");
    }

    /// @dev One unit past the boundary is where the waterfall stops, and it stops by name. The
    /// residual `M_U - value(AUM)` is one unit, and canon spends it on the Vault claim
    /// `A_U -> H_U -> Q_U -> C_U` -- stage 2, M6 Task 2, unbuilt. `YieldImpairment` still
    /// carries the pair it always carried; the error that names the residual arrives with the
    /// stage that has one.
    function test_markYield_refusesOneUnitPastTheSlack() public {
        bytes32 id = _createNgn();
        bytes32[] memory ids = _ids(id);
        _fixtureWithSlack(ids);

        uint256 impaired = meta.aycValue() - (_slack(ids) + 1);
        uint256 marked = meta.aycMarked(address(adapter));
        _impairTo(impaired);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.YieldImpairment.selector, marked, impaired));
        meta.markYield();
    }

    /// @dev The consequence of leaving the watermark where it was: the recovery is not income.
    /// Stage 1 booked nothing out, so nothing may be booked back in -- the venue returning to
    /// its pre-loss value recognizes exactly the gain that was already unrecognized before the
    /// fall, and not one unit of the loss it just undid. Marking down to `live` would have
    /// manufactured that loss as fresh yield on the way back up.
    function test_markYield_leavesTheWatermarkHighSoARecoveryIsNotIncome() public {
        bytes32 id = _createNgn();
        bytes32[] memory ids = _ids(id);
        _fixtureWithSlack(ids);

        uint256 marked = meta.aycMarked(address(adapter));
        uint256 gain = meta.aycValue() - marked; // what was unrecognized before anything fell
        _impairTo(meta.aycValue() - _slack(ids));
        assertEq(meta.markYield(), 0, "absorbed, nothing booked");

        vm.clearMockedCalls(); // the venue recovers to exactly where it was
        assertEq(meta.aycMarked(address(adapter)), marked, "the watermark never went down");
        assertEq(meta.markYield(), gain, "so the recovery recognizes the old gain and no more");
    }

    /*  why stage 1 needs unbooked backing at all  */

    /// @dev THE IDENTITY THAT MAKES STAGE 1 A NO-OP ON ITS OWN, asserted rather than asserted
    /// about. `M_U == idle USDC + aycMarked` holds across genesis, `deployIdle` and the mark
    /// itself -- the AYC generalisation of the pre-AYC equality documented at
    /// `src/MetaVifi.sol:269`, and it survives because every path that moves the asset side
    /// books the bucket that answers for it, `deployIdle`'s venue friction included.
    /// @dev SUBTRACT IT AND `slack == aycValue() - aycMarked`, which is what this test's second
    /// half shows: with the books tight the slack is exactly the unrecognized gain, so it is
    /// negative precisely when the impairment branch is entered and stage 1 has nothing to
    /// spend. That is not a defect in the stage; it is why the stage is not the whole answer,
    /// and it is what `AycTest.test_markYield_refusesAnImpairment` has been observing all along
    /// -- one raw unit of impairment against tight books still reaches stage 2.
    function test_slack_isTheUnrecognizedGainWhileTheBooksAreTight() public {
        bytes32 id = _createNgn();
        bytes32[] memory ids = _ids(id);
        address venue = address(adapter);

        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight at genesis");
        meta.deployIdle(25_000e6);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after the venue takes the dollars");

        vm.warp(block.timestamp + 30 days);
        assertEq(_slack(ids), meta.aycValue() - meta.aycMarked(venue), "so the slack IS the unrecognized gain");

        meta.markYield();
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "and the mark keeps it tight, booking what it advanced");
        assertEq(_slack(ids), 0, "leaving no slack at all for an impairment to sit in");

        // Which is why one raw unit of loss, against tight books, is already stage 2's.
        uint256 marked = meta.aycMarked(venue);
        _impairTo(marked - 1);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.YieldImpairment.selector, marked, marked - 1));
        meta.markYield();
    }

    /// @dev The identity above is only worth anything if it holds on the paths that could break
    /// it, so this walks them rather than asserting it once at rest: `putFloat` and `drawFloat`
    /// (which pulls through `_fund` and books the venue's exit rounding against `A_U`), a
    /// FEE-BEARING entry that splits its input three ways across `S_U`, `Q_U` and `B_U`, and the
    /// mark itself. Each moves the asset side and each books the bucket that answers for it, so
    /// `M_U == idle USDC + aycMarked` survives all of them -- and stage 1 is left with nothing
    /// to absorb into on any of them.
    /// @dev `gamma` IS NONZERO HERE ON PURPOSE. At the suite's default `GAMMA = 0` the fee
    /// buckets stay empty, and an identity that had dropped `Q_U` and `B_U` from `M_U` would
    /// hold anyway -- the same blind spot the four-term escrow fix at `00e1ef7` closed.
    function test_theBooksStayTightAcrossEveryPathThatMovesMoney() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("vFEE", PROVISION, 0.003e18); // gamma = 30bps
        bytes32[] memory ids = _ids(id);
        address venue = address(adapter);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a fee-bearing genesis");

        meta.deployIdle(_idle()); // every dollar, so the draw below has to reach into the venue
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight with nothing left idle");

        vm.prank(lp);
        meta.drawFloat(4_000e6); // pulls through `_fund` and books its friction against A_U
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a venue withdrawal");

        _fillFloat(10_000e6);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after the float is topped up");

        _mint(id, MINT_IN); // gross in, split across S_U, Q_U and B_U
        MetaVifi.Currency memory c = meta.currency(id);
        assertGt(c.qU + c.bU, 0, "not vacuous: the entry really charged a fee");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a fee-bearing entry");

        vm.warp(block.timestamp + 30 days);
        assertGt(meta.markYield(), 0, "the mark recognized something");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "and the mark left it tight");
        assertEq(_slack(ids), meta.aycValue() - meta.aycMarked(venue), "slack is the unrecognized gain throughout");
    }
}
