// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, AYC_ROUNDING_DUST, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MoneyFlowFixture} from "test/utils/MoneyFlowFixture.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {MoneyFlowHandler} from "test/MoneyFlowInvariant.t.sol";
import {SsammSwapper} from "test/SsammSwapper.sol";
import {TestSwapper} from "test/TestSwapper.sol";

/// @notice Swaps through the real core's ssAMM, drawn between the money-flow campaign's vault, AYC, raise and
/// Guarantor actions, so each ssAMM swap meets a book those actions have just moved
/// @dev The fiat comes from the router the campaign's expansions fund and returns to it, so the fiat supply and its
/// census stay what the expansions made them. The rwaFiat is dealt. Every swap is measured as the campaign measures
/// every action: against the vault's price before it. The handler never reads `msg.sender`
contract SsammMixHandler is Test {
    uint256 internal constant MAX_SWAP_BPS = 300;
    uint256 internal constant BPS = 10_000;
    /// @dev The ratio between the legs, in WAD, past which a swap turns toward parity
    uint256 internal constant PARITY_SKEW = 3;
    /// @dev The tolerance of the independent re-solve of the curve's invariant, in wei: its two floored steps do not
    /// commute, so the solve differs from the pool's by a few wei either way
    uint256 internal constant D_SOLVE_NOISE_WEI = 2;
    uint256 internal constant WAD_DECIMALS = 18;
    /// @dev The most raw units of the input leg a dust swap draws
    uint256 internal constant DUST_MAX = 1_000;
    uint256 internal constant SWAPS_PER_ACTION = 3;
    /// @dev The drawn currency position is reduced to this range, so the step to each swap of a burst cannot overflow
    uint256 internal constant WHICH_RANGE = 1 << 64;

    /// @dev What a swap action asks of the draw: either direction, a fixed direction, or a few raw units
    enum Shape {
        Free,
        RwaIn,
        FtIn,
        Dust
    }

    MetaVifi internal immutable i_metaVifi;
    MoneyFlowHandler internal immutable i_flow;
    TestSwapper internal immutable i_router;
    SsammSwapper internal immutable i_swapper;
    uint256 internal immutable i_curveA;

    /// @dev Swaps that landed, in each direction, and swaps the pool refused with a pause. Any other revert is
    /// recorded with its selector and fails the campaign
    uint256 public rwaInLanded;
    uint256 public ftInLanded;
    uint256 public swapsRefused;
    uint256 public unexpected;
    bytes4 public firstUnexpected;
    /// @dev Swaps across which the curve's invariant fell by more than the solver's noise
    uint256 public dFalls;

    constructor(MetaVifi metaVifi, MoneyFlowHandler flow, TestSwapper router, uint256 curveA) {
        i_metaVifi = metaVifi;
        i_flow = flow;
        i_router = router;
        i_swapper = new SsammSwapper(metaVifi);
        i_curveA = curveA;
    }

    /// @dev Exact-in swaps on live currencies. The direction is the seed's, but turns toward parity once the legs
    /// stand `PARITY_SKEW` to one apart, and the size is at most `MAX_SWAP_BPS` of the in-reserve
    function swap(uint256 seed, uint256 which) external {
        _swap(seed, which, Shape.Free);
    }

    /// @dev A swap that puts rwaFiat in, left out when the legs already stand `PARITY_SKEW` to one the other way
    function swapRwaIn(uint256 seed, uint256 which) external {
        _swap(seed, which, Shape.RwaIn);
    }

    /// @dev A swap that puts fiat in, left out when the legs already stand `PARITY_SKEW` to one the other way
    function swapFtIn(uint256 seed, uint256 which) external {
        _swap(seed, which, Shape.FtIn);
    }

    /// @dev A swap of a few raw units of the input leg, so the curve's rounding at the smallest sizes is driven too
    function swapDust(uint256 seed, uint256 which) external {
        _swap(seed, which, Shape.Dust);
    }

    /// @dev A burst of `SWAPS_PER_ACTION` swaps, each on a seed of its own, so a run reaches the pool often enough
    /// between the other actions
    function _swap(uint256 seed, uint256 which, Shape shape) internal {
        for (uint256 i = 0; i < SWAPS_PER_ACTION; i++) {
            _swapOnce(uint256(keccak256(abi.encode(seed, i))), which % WHICH_RANGE + i, shape);
        }
    }

    function _swapOnce(uint256 seed, uint256 which, Shape shape) internal {
        bytes32 id = _live(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        (bool rwaIn, uint256 amountIn) = _draw(c, seed, shape);
        if (amountIn == 0) return;
        if (!rwaIn && c.ft.balanceOf(address(i_router)) < amountIn) return;
        _fund(c, rwaIn, amountIn);

        MoneyFlowHandler.Snap memory snap = i_flow.snapshot();
        (uint256 dBefore, bool dBeforeOk) = _curveD(c, rwaIn);
        try i_swapper.swap(id, rwaIn, amountIn) {
            if (rwaIn) rwaInLanded++;
            else ftInLanded++;
            (uint256 dAfter, bool dAfterOk) = _curveD(c, rwaIn);
            if (dBeforeOk && dAfterOk && dAfter + D_SOLVE_NOISE_WEI < dBefore) dFalls++;
        } catch (bytes memory reason) {
            _refusal(reason);
        }
        _returnFt(c);
        i_flow.settle(this.swap.selector, snap, 0, 0, 0);
    }

    /// @dev The live currency at the drawn position, or zero when every one is closed
    function _live(uint256 which) internal view returns (bytes32) {
        bytes32[] memory live = i_flow.liveList();
        if (live.length == 0) return bytes32(0);
        return live[which % live.length];
    }

    /// @dev The direction and the input of a swap
    function _draw(DataTypes.Currency memory c, uint256 seed, Shape shape)
        internal
        view
        returns (bool rwaIn, uint256 amountIn)
    {
        (uint256 r0, uint256 r1) = ssAMMHook(address(c.ssammKey.hooks)).reserves();
        bool ftIs0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
        (uint256 ftReserve, uint256 fiatReserve) = ftIs0 ? (r0, r1) : (r1, r0);
        uint256 fiatWad = fiatReserve * _fiatScale(c);
        if (fiatWad * PARITY_SKEW < ftReserve) rwaIn = true;
        else if (ftReserve * PARITY_SKEW < fiatWad) rwaIn = false;
        else rwaIn = shape == Shape.RwaIn || (shape != Shape.FtIn && seed % 2 == 0);
        if ((shape == Shape.RwaIn && !rwaIn) || (shape == Shape.FtIn && rwaIn)) return (rwaIn, 0);
        uint256 cap = (rwaIn ? fiatReserve : ftReserve) * MAX_SWAP_BPS / BPS;
        if (cap == 0) return (rwaIn, 0);
        amountIn = bound(seed >> 8, 1, shape == Shape.Dust && cap > DUST_MAX ? DUST_MAX : cap);
    }

    function _fiatScale(DataTypes.Currency memory c) internal view returns (uint256) {
        return 10 ** (WAD_DECIMALS - IERC20Metadata(c.rwaFiat).decimals());
    }

    /// @dev Hands the swapper its input: fiat from the router, or rwaFiat dealt
    function _fund(DataTypes.Currency memory c, bool rwaIn, uint256 amountIn) internal {
        if (rwaIn) {
            deal(c.rwaFiat, address(i_swapper), IERC20(c.rwaFiat).balanceOf(address(i_swapper)) + amountIn, true);
        } else {
            vm.prank(address(i_router));
            c.ft.transfer(address(i_swapper), amountIn);
        }
    }

    /// @dev Gives the fiat a swap paid out, and any input a refusal left, back to the router, which the census counts
    function _returnFt(DataTypes.Currency memory c) internal {
        uint256 held = c.ft.balanceOf(address(i_swapper));
        if (held == 0) return;
        vm.prank(address(i_swapper));
        c.ft.transfer(address(i_router), held);
    }

    /// @dev The curve's invariant at the pool's reserves, in the swap's own argument order, or false when the solver
    /// cannot converge
    function _curveD(DataTypes.Currency memory c, bool rwaIn) internal view returns (uint256 d, bool ok) {
        (uint256 r0, uint256 r1) = ssAMMHook(address(c.ssammKey.hooks)).reserves();
        uint256 s0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? 1 : _fiatScale(c);
        uint256 s1 = V4Currency.unwrap(c.ssammKey.currency1) == address(c.ft) ? 1 : _fiatScale(c);
        bool zeroForOne = V4Currency.unwrap(c.ssammKey.currency0) == (rwaIn ? c.rwaFiat : address(c.ft));
        (uint256 x, uint256 y) = zeroForOne ? (r0 * s0, r1 * s1) : (r1 * s1, r0 * s0);
        try this.dExternal(x, y, i_curveA) returns (uint256 d_) {
            return (d_, true);
        } catch {
            return (0, false);
        }
    }

    /// @dev External wrapper so the measurement-only re-solve can be caught
    function dExternal(uint256 x, uint256 y, uint256 a) external pure returns (uint256) {
        return ssAMMMath.d(x, y, a);
    }

    /// @dev A swap the pool refuses is expected only while the Guardian's pause stands, with the pause's own error
    function _refusal(bytes memory reason) internal {
        reason = _unwrapped(reason);
        bytes4 selector = reason.length >= 4 ? bytes4(reason) : bytes4(0);
        bool pauseError = selector == Errors.ssAMM__ProtocolPaused.selector
            || selector == Errors.ssAMM__CurrencyPaused.selector || selector == Errors.Core__ProtocolPaused.selector
            || selector == Errors.Core__CurrencyPaused.selector;
        if (pauseError && _pauseActive()) {
            swapsRefused++;
            return;
        }
        if (unexpected == 0) firstUnexpected = selector;
        unexpected++;
    }

    function _pauseActive() internal view returns (bool) {
        uint256 now_ = vm.getBlockTimestamp();
        if (now_ < i_metaVifi.pausedUntil()) return true;
        bytes32[] memory live = i_flow.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            if (now_ < i_metaVifi.pausedUntilOf(live[i])) return true;
        }
        return false;
    }

    /// @dev The error a hook raised, out of the PoolManager's wrapper around it
    function _unwrapped(bytes memory reason) internal pure returns (bytes memory inner) {
        if (reason.length < 4 || bytes4(reason) != CustomRevert.WrappedError.selector) return reason;
        bytes memory body = new bytes(reason.length - 4);
        for (uint256 i = 0; i < body.length; i++) {
            body[i] = reason[i + 4];
        }
        (,, inner,) = abi.decode(body, (address, bytes4, bytes, bytes));
    }
}

/// @notice The money-flow campaign's actions and ssAMM swaps in any order, on the real core, keeper, vault and Morpho
/// venue: the vault's custody, solvency and price, and every live currency's ssAMM reserve and escrow against the
/// claims the PoolManager holds, after every call
/// @dev The actions are the money-flow campaign's, every one of them, so a swap lands between venue gains and losses,
/// marks, raises, vault deposits and redemptions, Guarantor exits, desk fills and closes. The engine draws a selector
/// uniformly over all the targets, so four of the 37 are swaps
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract SsammMixInvariantTest is MoneyFlowFixture {
    uint256 internal constant LISTED_VENUES = 2;
    uint256 internal constant SECOND_VENUE_CAP = 10_000e6;
    /// @dev Of the thirty swaps the drive below draws, ten actions of three, the ones that land on the pinned fork.
    /// The handler leaves the others out: no live currency, a direction the legs' skew rules out, or a router without
    /// the fiat to pay in
    uint256 internal constant MIN_SWAPS_LANDED = 27;

    MoneyFlowHandler internal handler;
    SsammMixHandler internal swaps;
    bytes4[] internal actions;
    string[] internal actionNames;

    function setUp() public override {
        super.setUp();
        address[3] memory holders = [lp, makeAddr("moneyFlowHolderA"), makeAddr("moneyFlowHolderB")];
        handler = new MoneyFlowHandler(meta, vault, keeper, adapter, router, lens, gate, ids, holders);
        handler.setGenesisKit(_genesisKit());
        ERC4626Adapter second = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(second),
            DataTypes.AdmissionParams(
                SECOND_VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        handler.setSecond(second);
        governance.grantRole(governance.ALLOCATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.CURATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.GUARDIAN_ROLE(), address(handler), 0);
        handler.prelude();
        swaps = new SsammMixHandler(meta, handler, router, SSAMM_A);

        _target(MoneyFlowHandler.expansion.selector, "expansion");
        _target(MoneyFlowHandler.contraction.selector, "contraction");
        _target(MoneyFlowHandler.pushToHub.selector, "pushToHub");
        _target(MoneyFlowHandler.pullFromHub.selector, "pullFromHub");
        _target(MoneyFlowHandler.deployHubToHeadroom.selector, "deployHubToHeadroom");
        _target(MoneyFlowHandler.convertExcessHeadroom.selector, "convertExcessHeadroom");
        _target(MoneyFlowHandler.deployIdle.selector, "deployIdle");
        _target(MoneyFlowHandler.mark.selector, "mark");
        _target(MoneyFlowHandler.gainAndMark.selector, "gainAndMark");
        _target(MoneyFlowHandler.loseAndMark.selector, "loseAndMark");
        _target(MoneyFlowHandler.loseOnly.selector, "loseOnly");
        _target(MoneyFlowHandler.deposit.selector, "deposit");
        _target(MoneyFlowHandler.requestRedeem.selector, "requestRedeem");
        _target(MoneyFlowHandler.fulfillEpoch.selector, "fulfillEpoch");
        _target(MoneyFlowHandler.redeem.selector, "redeem");
        _target(MoneyFlowHandler.print.selector, "print");
        _target(MoneyFlowHandler.warp.selector, "warp");
        _target(MoneyFlowHandler.addDepth.selector, "addDepth");
        _target(MoneyFlowHandler.removeDepth.selector, "removeDepth");
        _target(MoneyFlowHandler.post.selector, "post");
        _target(MoneyFlowHandler.setFloor.selector, "setFloor");
        _target(MoneyFlowHandler.guarantorAdd.selector, "guarantorAdd");
        _target(MoneyFlowHandler.guarantorRequest.selector, "guarantorRequest");
        _target(MoneyFlowHandler.guarantorRemove.selector, "guarantorRemove");
        _target(MoneyFlowHandler.claimRent.selector, "claimRent");
        _target(MoneyFlowHandler.sweep.selector, "sweep");
        _target(MoneyFlowHandler.donate.selector, "donate");
        _target(MoneyFlowHandler.reverseCycle.selector, "reverseCycle");
        _target(MoneyFlowHandler.genesis.selector, "genesis");
        _target(MoneyFlowHandler.guardianPause.selector, "guardianPause");
        _target(MoneyFlowHandler.terminateCurrency.selector, "terminateCurrency");
        _target(MoneyFlowHandler.claimFiat.selector, "claimFiat");
        _target(MoneyFlowHandler.bigLossAndMark.selector, "bigLossAndMark");
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: actions}));
        bytes4[] memory swapSelectors = new bytes4[](4);
        swapSelectors[0] = SsammMixHandler.swap.selector;
        swapSelectors[1] = SsammMixHandler.swapRwaIn.selector;
        swapSelectors[2] = SsammMixHandler.swapFtIn.selector;
        swapSelectors[3] = SsammMixHandler.swapDust.selector;
        targetContract(address(swaps));
        targetSelector(FuzzSelector({addr: address(swaps), selectors: swapSelectors}));
        targetSender(makeAddr("ssammMixSender"));
    }

    function _target(bytes4 selector, string memory name) internal {
        actions.push(selector);
        actionNames.push(name);
    }

    /// @dev Logs what the last run landed, so a campaign that stopped reaching an action is visible in `-vv` output
    function afterInvariant() public {
        for (uint256 i = 0; i < actions.length; i++) {
            emit log_named_uint(string.concat("landed ", actionNames[i]), handler.landed(actions[i]));
            emit log_named_uint(string.concat("refused ", actionNames[i]), handler.refused(actions[i]));
        }
        emit log_named_uint("swaps landed, rwaFiat in", swaps.rwaInLanded());
        emit log_named_uint("swaps landed, fiat in", swaps.ftInLanded());
        emit log_named_uint("swaps refused by the pause", swaps.swapsRefused());
        emit log_named_uint("currencies created", handler.genesisCount());
        emit log_named_uint("currencies closed", handler.closedList().length);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Invariants                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The claims the PoolManager holds for each live ssAMM are its reserves plus what it holds for owners, and
    /// nothing else
    function invariant_ssammClaimsAreTheReservePlusTheEscrow() public view {
        _assertSsammConserved();
    }

    /// @dev No swap lowered the curve's invariant beyond the solver's noise, and none was refused but by the pause
    function invariant_swapsNeverLowerTheCurveAndAreNeverRefusedUnnamed() public view {
        assertEq(swaps.dFalls(), 0, "a swap lowered the curve's invariant");
        assertEq(swaps.unexpected(), 0, string.concat("a swap reverted: ", vm.toString(swaps.firstUnexpected())));
    }

    /// @dev The booked dollars never exceed the USDC the core holds plus the venues' value by more than the loss no
    /// mark has booked and the venue's rounding; right after a mark they are backed to the unit
    function invariant_custody() public view {
        assertLe(
            handler.booked(),
            handler.held() + handler.pendingLoss() + handler.shortfallLevel() + AYC_ROUNDING_DUST,
            "booked dollars exceed what the core holds and the venue lost"
        );
        assertEq(handler.maxUnbackedAfterMark(), 0, "a mark left booked dollars with no backing");
        assertLe(
            handler.maxUnrecognizedAfterMark(),
            (handler.currencyCount() - 1 + AYC_ROUNDING_DUST) * LISTED_VENUES,
            "a mark left venue gain unrecognized beyond rounding"
        );
    }

    /// @dev Every live currency's escrow covers its redemption supply, and the holders' claim at the supply ratio
    function invariant_solvency() public view {
        bytes32[] memory live = handler.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            DataTypes.Currency memory c = meta.currency(live[i]);
            assertGe(c.sU, c.rt.totalSupply() / USDC_TO_WAD, "the escrow is below the redemption supply");
            assertGe(handler.escrowSlack(live[i]), 0, "the escrow is below the holders' claim at the supply ratio");
        }
        assertGe(handler.minEscrowSlack(), 0, "a call left an escrow below the holders' claim at the supply ratio");
    }

    /// @dev Across every call, swaps included, the vault's price falls by no more than the fees, the marked loss, the
    /// headroom an expansion spent, the spot gap of a currency a mark closed and rounding explain
    function invariant_nav() public view {
        assertEq(
            handler.navBreaches(),
            0,
            string.concat("a call lowered the vault's price past what the fees and losses explain: ", _nameOf())
        );
    }

    /// @dev No action of the money-flow campaign reverted but for the refusals the design makes by name
    function invariant_noHandlerCallReverts() public view {
        assertEq(
            handler.handlerReverts(),
            0,
            string.concat(
                "a handler call reverted: ",
                vm.toString(handler.firstRevertAction()),
                " with ",
                vm.toString(bytes4(handler.firstRevertData()))
            )
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Deterministic drive                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Swaps in both directions land between a venue gain, a venue loss, a vault deposit and redemption, a
    /// Guarantor exit and a raise that closes currencies, so the mix never depends on the seed to reach them
    function test_mix_swapsLandInBothDirectionsAcrossTheVaultAycAndRaiseFlows() public {
        uint256 swapSeedRwaIn = (1e18 << 8) | 0;
        uint256 swapSeedFtIn = (1e18 << 8) | 1;
        handler.expansion(10_000e6, 0, false);
        swaps.swapRwaIn(swapSeedRwaIn, 0);
        swaps.swapFtIn(swapSeedFtIn, 0);
        assertGt(swaps.rwaInLanded(), 0, "a swap with rwaFiat in landed");
        assertGt(swaps.ftInLanded(), 0, "a swap with fiat in landed");

        handler.deployIdle(5_000e6);
        handler.warp(1 days);
        handler.loseOnly(100e6);
        swaps.swapFtIn(swapSeedFtIn, 0);
        handler.mark();
        swaps.swapRwaIn(swapSeedRwaIn, 0);
        handler.deposit(20_000e6, 1);
        handler.requestRedeem(10, 0);
        swaps.swapFtIn(swapSeedFtIn, 1);
        handler.guarantorAdd(100, 0);
        handler.guarantorRequest(100, 0);
        swaps.swapRwaIn(swapSeedRwaIn, 0);
        handler.guarantorRemove(100, 0);
        handler.fulfillEpoch();
        handler.redeem(0, 0);
        swaps.swapFtIn(swapSeedFtIn, 0);
        uint256 landedBeforeRaise = swaps.rwaInLanded() + swaps.ftInLanded();
        handler.bigLossAndMark(8);
        swaps.swapRwaIn(swapSeedRwaIn, 0);
        swaps.swapFtIn(swapSeedFtIn, 1);
        handler.sweep(0);
        swaps.swapDust(swapSeedFtIn, 0);

        assertGt(swaps.rwaInLanded() + swaps.ftInLanded(), landedBeforeRaise, "a swap landed after the raise");
        assertGe(swaps.rwaInLanded() + swaps.ftInLanded(), MIN_SWAPS_LANDED, "the swaps landed");
        assertEq(swaps.unexpected(), 0, "no swap reverted");
        assertEq(swaps.dFalls(), 0, "no swap lowered the curve");
        assertEq(handler.handlerReverts(), 0, "no money-flow action reverted");
        _assertSsammConserved();
        assertEq(handler.navBreaches(), 0, "no call lowered the vault's price past its explanation");
    }

    /// @dev The ssAMM's claims in the PoolManager are its reserves plus the escrow it holds, on both legs of every live
    /// currency
    function _assertSsammConserved() internal view {
        bytes32[] memory live = handler.liveList();
        IPoolManager poolManager = IPoolManager(Addresses.POOL_MANAGER);
        for (uint256 i = 0; i < live.length; i++) {
            DataTypes.Currency memory c = meta.currency(live[i]);
            ssAMMHook hook = ssAMMHook(address(c.ssammKey.hooks));
            (uint256 r0, uint256 r1) = hook.reserves();
            (uint256 e0, uint256 e1) = hook.escrowTotals();
            assertEq(poolManager.balanceOf(address(hook), c.ssammKey.currency0.toId()), r0 + e0, "claims on leg 0");
            assertEq(poolManager.balanceOf(address(hook), c.ssammKey.currency1.toId()), r1 + e1, "claims on leg 1");
        }
    }

    function _nameOf() internal view returns (string memory) {
        bytes4 selector = handler.firstBreachAction();
        for (uint256 i = 0; i < actions.length; i++) {
            if (actions[i] == selector) return actionNames[i];
        }
        return "none";
    }
}
