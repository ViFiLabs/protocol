// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {FreezableFiat} from "test/utils/FreezableFiat.sol";
import {SsammSwapper} from "test/SsammSwapper.sol";
import {ssAMMEscrowFixture} from "test/ssAMMEscrow.t.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IssAMMEscrow} from "src/interfaces/IssAMMEscrow.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

/// @notice Drives one currency's ssAMM through joins, swaps, one-leg exits, claims, freezes and blocklistings in any
/// order, and checks both legs after every step
/// @dev Every call is gated on its preconditions, so none reverts. A call that reverts anyway is counted, and the
/// invariants require the count to stay zero. Three Guarantors come and go; the Issuer's genesis shares never leave,
/// so the book never falls to its locked row. Time moves only to release a request and stays inside the fixture
/// oracle's freshness window. Swaps are at most 3% of the in-reserve and turn toward parity once the legs are 3 to 1
/// apart.
contract EscrowHandler is Test {
    uint256 internal constant MAX_SPAN = 2.5 days;
    uint256 internal constant LOCK = 1 days;
    uint256 internal constant MAX_SWAP_BPS = 300;
    /// @dev The gas a claim attempt may use, so a token that burns gas cannot starve the campaign
    uint256 internal constant CLAIM_GAS = 3_000_000;

    VifiKeeper internal immutable keeper;
    ssAMMHook internal immutable hook;
    FreezableFiat internal immutable fiat;
    SsammSwapper internal immutable swapper;
    IERC20 internal immutable ft;
    bytes32 internal immutable id;
    bool internal immutable ftIs0;
    uint256 internal immutable startTs;
    address[3] internal actors;

    /// @dev Calls that reverted and should not have, and exits or claims whose legs did not add up to the wei
    uint256 public unexpected;
    uint256 public mismatches;
    uint256 public joins;
    uint256 public swaps;
    uint256 public requests;
    uint256 public exitsPaid;
    uint256 public exitsHeld;
    uint256 public claimsPaid;
    uint256 public claimsRefused;
    uint256 public claimsPartial;
    /// @dev Actors whose FT payout the FT refuses, the way a custody shortfall would
    bool[3] internal ftRefused;

    constructor(MetaVifi meta, VifiKeeper keeper_, FreezableFiat fiat_, bytes32 id_, address[3] memory actors_) {
        keeper = keeper_;
        fiat = fiat_;
        id = id_;
        actors = actors_;
        DataTypes.Currency memory c = meta.currency(id_);
        hook = ssAMMHook(address(c.ssammKey.hooks));
        ft = IERC20(address(c.ft));
        ftIs0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
        swapper = new SsammSwapper(meta);
        startTs = block.timestamp;
    }

    /*  the calls the campaign draws  */

    function toggleFreeze() public {
        fiat.setFrozen(!fiat.frozen());
    }

    function toggleBlock(uint256 actorSeed) public {
        address who = _actor(actorSeed);
        fiat.setBlocked(who, !fiat.blocked(who));
    }

    function setRefusal(uint256 seed) public {
        fiat.setRefusal(FreezableFiat.Refusal(seed % 4));
    }

    function toggleFtRefusal(uint256 actorSeed) public {
        uint256 i = actorSeed % actors.length;
        ftRefused[i] = !ftRefused[i];
        _syncFtRefusals();
    }

    function join(uint256 actorSeed, uint256 amountSeed) public {
        address who = _actor(actorSeed);
        if (fiat.frozen() || fiat.blocked(who)) return;
        uint256 ftAmount = bound(amountSeed, 10e18, 2_000e18);
        uint256 fiatAmount = ftAmount / 1e12;
        deal(address(ft), who, ft.balanceOf(who) + ftAmount);
        fiat.mint(who, fiatAmount);
        vm.startPrank(who);
        ft.approve(address(keeper), ftAmount);
        fiat.approve(address(keeper), fiatAmount);
        try keeper.addLiquidity(id, ftAmount, fiatAmount, 1) {
            joins++;
        } catch {
            unexpected++;
        }
        vm.stopPrank();
    }

    function swap(uint256 seed) public {
        if (fiat.frozen()) return;
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 ftReserve, uint256 fiatReserve) = ftIs0 ? (r0, r1) : (r1, r0);
        uint256 fiatWad = fiatReserve * 1e12;
        bool rwaIn;
        if (fiatWad * 3 < ftReserve) rwaIn = true;
        else if (ftReserve * 3 < fiatWad) rwaIn = false;
        else rwaIn = seed % 2 == 0;
        uint256 amountIn = bound(seed >> 8, 0, (rwaIn ? fiatReserve : ftReserve) * MAX_SWAP_BPS / 10_000);
        if (amountIn == 0) return;
        if (rwaIn) fiat.mint(address(swapper), amountIn);
        else deal(address(ft), address(swapper), ft.balanceOf(address(swapper)) + amountIn);
        try swapper.swap(id, rwaIn, amountIn) {
            swaps++;
        } catch {
            unexpected++;
        }
    }

    function request(uint256 actorSeed, uint256 bpsSeed) public {
        address who = _actor(actorSeed);
        uint256 active = hook.shares(who);
        if (active == 0 || block.timestamp + LOCK > startTs + MAX_SPAN) return;
        uint256 amount = Math.max(1, active * bound(bpsSeed, 1, 10_000) / 10_000);
        vm.prank(who);
        try keeper.requestRemoveLiquidity(id, amount) {
            requests++;
        } catch {
            unexpected++;
        }
    }

    /// @dev The figures a release reads before the keeper call. They live in memory so that release and its checks
    /// each hold fewer stack slots
    struct ReleaseLocals {
        uint256 r0;
        uint256 r1;
        uint256 owed0;
        uint256 owed1;
        uint256 owedFt;
        uint256 owedFiat;
        uint256 heldFtBefore;
        uint256 heldFiatBefore;
        uint256 ftBefore;
        uint256 fiatBefore;
    }

    /// @dev Releases one owner's pending shares, under whatever the token currently refuses, and checks that what
    /// was paid and what was held add up to the slice the shares owned
    function release(uint256 actorSeed) public {
        address who = _actor(actorSeed);
        uint256 pending = hook.pendingShares(who);
        uint256 unlockAt = hook.unlockAt(who);
        if (pending == 0 || unlockAt > startTs + MAX_SPAN) return;
        if (block.timestamp < unlockAt) vm.warp(unlockAt);
        _syncFtRefusals();

        ReleaseLocals memory l;
        (l.r0, l.r1) = hook.reserves();
        uint256 supply = hook.totalShares() + hook.totalPending();
        (l.owed0, l.owed1) = (Math.mulDiv(l.r0, pending, supply), Math.mulDiv(l.r1, pending, supply));
        (l.owedFt, l.owedFiat) = ftIs0 ? (l.owed0, l.owed1) : (l.owed1, l.owed0);
        (l.heldFtBefore, l.heldFiatBefore) = _held(who);
        (l.ftBefore, l.fiatBefore) = (ft.balanceOf(who), fiat.balanceOf(who));

        vm.prank(who);
        try keeper.removeLiquidity{gas: CLAIM_GAS}(id, 0, 0) returns (uint256 ftOut, uint256 fiatOut) {
            _checkRelease(who, l, ftOut, fiatOut);
        } catch {
            unexpected++;
        }
    }

    /// @dev Checks one release's payouts and held legs against the figures release read before the keeper call
    function _checkRelease(address who, ReleaseLocals memory l, uint256 ftOut, uint256 fiatOut) internal {
        (uint256 heldFt, uint256 heldFiat) = _held(who);
        if (ftOut + (heldFt - l.heldFtBefore) != l.owedFt) mismatches++;
        if (fiatOut + (heldFiat - l.heldFiatBefore) != l.owedFiat) mismatches++;
        if (ft.balanceOf(who) - l.ftBefore != ftOut || fiat.balanceOf(who) - l.fiatBefore != fiatOut) mismatches++;
        (uint256 n0, uint256 n1) = hook.reserves();
        if (l.r0 - n0 != l.owed0 || l.r1 - n1 != l.owed1) mismatches++;
        if (heldFt + heldFiat > l.heldFtBefore + l.heldFiatBefore) exitsHeld++;
        else exitsPaid++;
    }

    /// @dev The figures a claim reads before the keeper call. They live in memory so that claim and its checks each
    /// hold fewer stack slots
    struct ClaimLocals {
        uint256 heldFt;
        uint256 heldFiat;
        uint256 expectFt;
        uint256 expectFiat;
        uint256 totalFt;
        uint256 totalFiat;
        uint256 ftBefore;
        uint256 fiatBefore;
    }

    /// @dev Claims one owner's escrow. The claim pays each held leg whose token accepts it and keeps the others held,
    /// and it reverts with everything as it was only when no held leg could be paid
    function claim(uint256 actorSeed) public {
        address who = _actor(actorSeed);
        ClaimLocals memory l;
        (l.heldFt, l.heldFiat) = _held(who);
        if (l.heldFt + l.heldFiat == 0) return;
        _syncFtRefusals();
        bool fiatPayable = !fiat.frozen() && !fiat.blocked(who);
        // A refusing token that burns gas or returns a huge reason is covered by its own tests.
        if (!fiatPayable && fiat.refusal() != FreezableFiat.Refusal.Revert) return;
        l.expectFt = ftRefused[actorSeed % actors.length] ? 0 : l.heldFt;
        l.expectFiat = fiatPayable ? l.heldFiat : 0;
        (l.totalFt, l.totalFiat) = _totals();
        (l.ftBefore, l.fiatBefore) = (ft.balanceOf(who), fiat.balanceOf(who));

        vm.prank(who);
        (bool ok,) = address(keeper).call{gas: CLAIM_GAS}(abi.encodeCall(VifiKeeper.claimEscrow, (id)));

        if (ok != (l.expectFt + l.expectFiat != 0)) unexpected++;
        _checkClaim(who, l, ok);
    }

    /// @dev Books one claim's outcome and checks the balances against the figures claim read before the keeper call
    function _checkClaim(address who, ClaimLocals memory l, bool ok) internal {
        (uint256 nowFt, uint256 nowFiat) = _held(who);
        (uint256 nowTotalFt, uint256 nowTotalFiat) = _totals();
        if (!ok) {
            claimsRefused++;
            l.expectFt = 0;
            l.expectFiat = 0;
        } else if (nowFt + nowFiat != 0) {
            claimsPartial++;
        } else {
            claimsPaid++;
        }
        if (nowFt != l.heldFt - l.expectFt || nowFiat != l.heldFiat - l.expectFiat) mismatches++;
        if (nowTotalFt != l.totalFt - l.expectFt || nowTotalFiat != l.totalFiat - l.expectFiat) mismatches++;
        if (ft.balanceOf(who) - l.ftBefore != l.expectFt || fiat.balanceOf(who) - l.fiatBefore != l.expectFiat) {
            mismatches++;
        }
    }

    /// @dev One step of a sequence the fuzzer draws as a single number
    function step(uint256 seed) external {
        uint256 op = seed % 9;
        uint256 rest = seed >> 8;
        if (op == 0) toggleFreeze();
        else if (op == 1) toggleBlock(rest);
        else if (op == 2) setRefusal(rest);
        else if (op == 3) join(rest, rest >> 8);
        else if (op == 4) swap(rest);
        else if (op == 5) request(rest, rest >> 8);
        else if (op == 6) release(rest);
        else if (op == 7) claim(rest);
        else toggleFtRefusal(rest);
    }

    function actorAt(uint256 i) external view returns (address) {
        return actors[i];
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    /// @dev Makes the FT's mocked refusals match the flags: forge keeps a mock across calls, so the set is rebuilt
    /// from the flags each time they matter
    function _syncFtRefusals() internal {
        vm.clearMockedCalls();
        for (uint256 i = 0; i < actors.length; i++) {
            if (ftRefused[i]) {
                vm.mockCallRevert(
                    address(ft), abi.encodeWithSelector(IERC20.transfer.selector, actors[i]), "ft refused"
                );
            }
        }
    }

    function _totals() internal view returns (uint256 totalFt, uint256 totalFiat) {
        (uint256 t0, uint256 t1) = hook.escrowTotals();
        (totalFt, totalFiat) = ftIs0 ? (t0, t1) : (t1, t0);
    }

    function _held(address who) internal view returns (uint256 heldFt, uint256 heldFiat) {
        (uint256 h0, uint256 h1) = hook.escrowOf(who);
        (heldFt, heldFiat) = ftIs0 ? (h0, h1) : (h1, h0);
    }
}

/// @notice Both legs conserve to the wei under any interleaving of one-leg exits, swaps, joins and other
/// Guarantors' claims, with the token freezing, blocklisting and changing how it refuses in between
abstract contract ssAMMEscrowCampaign is ssAMMEscrowFixture {
    EscrowHandler internal handler;
    address internal dave = makeAddr("dave");

    function setUp() public virtual override {
        super.setUp();
        handler = new EscrowHandler(metaVifi, keeper, fiat, id, [bob, carol, dave]);
        // Every ledger the invariants read belongs to the pool, so the sender and the target are pinned.
        targetContract(address(handler));
        targetSender(address(0xBEEF));
        bytes4[] memory selectors = new bytes4[](9);
        selectors[0] = EscrowHandler.toggleFreeze.selector;
        selectors[1] = EscrowHandler.toggleBlock.selector;
        selectors[2] = EscrowHandler.setRefusal.selector;
        selectors[3] = EscrowHandler.join.selector;
        selectors[4] = EscrowHandler.swap.selector;
        selectors[5] = EscrowHandler.request.selector;
        selectors[6] = EscrowHandler.release.selector;
        selectors[7] = EscrowHandler.claim.selector;
        selectors[8] = EscrowHandler.toggleFtRefusal.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Invariants                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The pool's claims in the PoolManager are its reserves plus what it holds for owners, and nothing else
    function invariant_claimsAreTheReservePlusTheEscrow() public view {
        _assertConserved();
    }

    /// @dev Every owner's row adds up to the total, so no held leg is counted twice or lost
    function invariant_theEscrowLedgerSumsToItsTotal() public view {
        _assertLedger();
    }

    /// @dev The campaign's own checks: no call reverted, and every exit and claim added up to the wei
    function invariant_noCallRevertedAndEveryLegAddedUp() public view {
        assertEq(handler.unexpected(), 0, "a call reverted that should not have");
        assertEq(handler.mismatches(), 0, "an exit or a claim did not add up");
    }

    /// @dev One-leg exits never empty a leg, because the Issuer's shares stay
    function invariant_bothBookLegsStayAboveZero() public view {
        assertGt(_ftReserve(), 0, "the FT leg");
        assertGt(_fiatReserve(), 0, "the fiat leg");
    }

    /// @dev Drives every path once, in a fixed order, so the campaign's coverage never depends on the seed
    function test_campaign_everyPathRuns() public {
        handler.join(0, 500e18);
        handler.join(1, 900e18);
        handler.swap((1e18 << 8) | 1);
        handler.request(0, 10_000);
        handler.request(1, 5_000);
        handler.toggleFreeze();
        handler.release(0);
        handler.release(1);
        handler.claim(0);
        handler.toggleFreeze();
        handler.claim(0);
        handler.toggleBlock(1);
        handler.claim(1);
        handler.toggleBlock(1);
        handler.claim(1);
        // Dave's exit holds both legs, one claim pays the FT leg alone, the next pays the fiat leg
        handler.join(2, 700e18);
        handler.request(2, 10_000);
        handler.toggleFreeze();
        handler.toggleFtRefusal(2);
        handler.release(2);
        handler.claim(2);
        handler.toggleFtRefusal(2);
        handler.claim(2);
        handler.toggleFreeze();
        handler.claim(2);

        assertGt(handler.joins(), 0, "joins ran");
        assertGt(handler.swaps(), 0, "swaps ran");
        assertGt(handler.requests(), 0, "requests ran");
        assertGt(handler.exitsHeld(), 0, "an exit held a leg back");
        assertGt(handler.claimsRefused(), 0, "a claim was refused");
        assertGt(handler.claimsPaid(), 0, "a claim paid");
        assertGt(handler.claimsPartial(), 0, "a claim paid one leg and kept the other");
        assertEq(handler.unexpected(), 0, "no call reverted");
        assertEq(handler.mismatches(), 0, "every leg added up");
        _assertConserved();
        _assertLedger();
    }

    /// @dev Any interleaving of up to 16 steps conserves both legs and ends with every call as the doors say
    function test_fuzz_interleavings_conserveBothLegs(uint256[16] memory seeds) public {
        for (uint256 i = 0; i < seeds.length; i++) {
            handler.step(seeds[i]);
        }

        assertEq(handler.unexpected(), 0, "no call reverted");
        assertEq(handler.mismatches(), 0, "every leg added up");
        _assertConserved();
        _assertLedger();

        // Lift every refusal and let each owner claim: the held legs must all come out, to the wei.
        fiat.setFrozen(false);
        vm.clearMockedCalls();
        for (uint256 i = 0; i < 3; i++) {
            address who = handler.actorAt(i);
            fiat.setBlocked(who, false);
            (uint256 heldFt, uint256 heldFiat) = _escrowOf(who);
            (uint256 ftBefore, uint256 fiatBefore) = (_ft().balanceOf(who), fiat.balanceOf(who));
            if (heldFt + heldFiat != 0) {
                (bool ok,) = _claimEscrow(who);
                assertTrue(ok, "a claim pays once nothing refuses");
                assertEq(_ft().balanceOf(who) - ftBefore, heldFt, "exactly the held FT leg");
                assertEq(fiat.balanceOf(who) - fiatBefore, heldFiat, "exactly the held fiat leg");
            }
        }
        (uint256 totalFt, uint256 totalFiat) = _escrowTotals();
        assertEq(totalFt + totalFiat, 0, "no held leg is left");
        assertEq(fiat.balanceOf(Addresses.POOL_MANAGER), _fiatReserve(), "the PoolManager's fiat is the reserve alone");
    }

    function _assertConserved() internal view {
        (uint256 heldFt, uint256 heldFiat) = _escrowTotals();
        assertEq(_claims(address(_ft())), _ftReserve() + heldFt, "FT claims are the reserve plus the escrow");
        assertEq(_claims(address(fiat)), _fiatReserve() + heldFiat, "fiat claims are the reserve plus the escrow");
        assertEq(
            fiat.balanceOf(Addresses.POOL_MANAGER),
            _fiatReserve() + heldFiat,
            "the PoolManager's fiat backs the reserve plus the escrow to the wei"
        );
        assertEq(fiat.balanceOf(address(hook)), 0, "the hook holds no fiat of its own");
        assertEq(fiat.balanceOf(address(metaVifi)), 0, "nor does the core");
        assertEq(fiat.balanceOf(address(keeper)), 0, "nor the keeper");
    }

    function _assertLedger() internal view {
        uint256 sumFt;
        uint256 sumFiat;
        for (uint256 i = 0; i < 3; i++) {
            (uint256 heldFt, uint256 heldFiat) = _escrowOf(handler.actorAt(i));
            sumFt += heldFt;
            sumFiat += heldFiat;
        }
        (uint256 totalFt, uint256 totalFiat) = _escrowTotals();
        assertEq(sumFt, totalFt, "the FT rows sum to the total");
        assertEq(sumFiat, totalFiat, "the fiat rows sum to the total");
    }
}

/// @notice The campaign with the FT as currency0
/// @dev Unoptimized, 1,000 runs of the fuzz test took 5.69 seconds, so the default profile is capped at 64.
/// forge-config: default.fuzz.runs = 64
contract ssAMMEscrowCampaignFtFirstTest is ssAMMEscrowCampaign {
    function _fiatAddress() internal pure override returns (address) {
        return address(type(uint160).max);
    }
}

/// @notice The campaign with the FT as currency1
/// @dev Unoptimized, 1,000 runs of the fuzz test took 5.70 seconds, so the default profile is capped at 64.
/// forge-config: default.fuzz.runs = 64
contract ssAMMEscrowCampaignFiatFirstTest is ssAMMEscrowCampaign {
    function _fiatAddress() internal pure override returns (address) {
        return address(uint160(0xF1A7));
    }
}
