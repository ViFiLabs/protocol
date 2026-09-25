// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {GenesisMath} from "src/GenesisMath.sol";
import {VarqMath} from "src/lib/VarqMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

/// @notice A caller that holds a lock and pays the core in `varqCallback`, with three ways to get
/// the payment wrong: short, in the wrong token, or by re-entering the core.
contract CallbackCaller is TestSwapper {
    uint256 internal shortBy;
    address internal wrongToken;
    bool internal reenter;

    constructor(address poolManager_, address core_) TestSwapper(poolManager_, core_) {}

    function setShortBy(uint256 amount) external {
        shortBy = amount;
    }

    function setWrongToken(address token) external {
        wrongToken = token;
    }

    function setReenter(bool on) external {
        reenter = on;
    }

    function varqCallback(bytes32 id, address token, uint256 amountOwed, bytes calldata data) external override {
        require(msg.sender == address(core), "CallbackCaller: not the core");
        if (reenter) {
            core.expansion(id, -int256(amountOwed), address(this), data);
            return;
        }
        IERC20(wrongToken == address(0) ? token : wrongToken).transfer(address(core), amountOwed - shortBy);
    }
}

/// @notice The permissionless swap core (D105, D106, D110, D111, D119): `expansion` and
/// `contraction` run inside the caller's lock, swap the vpAMM as the core, and collect payment
/// through `IVarqCallback`.
contract VarqTest is ForkFixture {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant FLOOR_F25 = 0.25e18;

    MetaVifi internal core;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ERC4626Adapter internal adapter;
    CallbackCaller internal caller;
    CallbackCaller internal shortCaller;
    CallbackCaller internal reentrantCaller;
    address internal rateSource;
    bytes32 internal id;
    address internal alice = makeAddr("alice");

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        core = _deployGovernedCore(RR_MAX);
        core.setFloatStrategy(lp);
        adapter = new ERC4626Adapter(address(core), Addresses.USDC, MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC);
        core.setAdapter(address(adapter));
        factory = new ViFiFactory(core, MAX_GAMMA);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        hook = _deployHookFor(SSAMM_A);
        id = keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        caller = new CallbackCaller(Addresses.POOL_MANAGER, address(core));
        shortCaller = new CallbackCaller(Addresses.POOL_MANAGER, address(core));
        reentrantCaller = new CallbackCaller(Addresses.POOL_MANAGER, address(core));
        reentrantCaller.setReenter(true);
        fundUSDC(address(caller), 1_000_000e6);
        fundUSDC(address(shortCaller), 1_000e6);
        fundUSDC(address(reentrantCaller), 1_000e6);
    }

    /// @dev Expands `usdcIn` with the FT delivered to `caller` itself, so it can exit it next.
    function _expandFor(uint256 usdcIn) internal returns (uint256 ftOut) {
        ftOut = caller.expand(id, -int256(usdcIn), address(caller));
    }

    function _usdc(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Expansion                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_expansion_exactInPaysThroughTheCallbackAndDeliversFt() public {
        uint256 before = _usdc(address(caller));
        uint256 ftOut = caller.expand(id, -int256(1_000e6), alice);
        assertGt(ftOut, 0, "not vacuous");
        assertEq(IERC20(address(core.currency(id).ft)).balanceOf(alice), ftOut, "the recipient got the FT");
        assertEq(before - _usdc(address(caller)), 1_000e6, "the callback paid exactly the input");
    }

    function test_expansion_outsideALockReverts() public {
        vm.expectRevert(IPoolManager.ManagerLocked.selector);
        core.expansion(id, -int256(1_000e6), alice, "");
    }

    function test_expansion_shortPaymentReverts() public {
        shortCaller.setShortBy(1);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnderPaid.selector, Addresses.USDC, 1_000e6 - 1, 1_000e6));
        shortCaller.expand(id, -int256(1_000e6), alice);
    }

    function test_expansion_wrongTokenReverts() public {
        fundCNGN(address(shortCaller), 1_000e6);
        shortCaller.setWrongToken(Addresses.CNGN);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnderPaid.selector, Addresses.USDC, 0, 1_000e6));
        shortCaller.expand(id, -int256(1_000e6), alice);
    }

    function test_expansion_reentrantCallbackReverts() public {
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        reentrantCaller.expand(id, -int256(1_000e6), alice);
    }

    function test_expansion_zeroAmountReverts() public {
        vm.expectRevert(MetaVifi.ZeroAmount.selector);
        caller.expand(id, 0, alice);
    }

    function test_expansion_exactOutIsNotImplemented() public {
        vm.expectRevert(VarqMath.NotImplemented.selector);
        caller.expand(id, int256(1e18), alice);
    }

    function test_rtNeverLeavesTheCoreOrThePool() public {
        caller.expand(id, -int256(1_000e6), alice);
        MetaVifi.Currency memory c = core.currency(id);
        assertEq(c.rt.totalSupply(), c.rt.balanceOf(Addresses.POOL_MANAGER) + c.rt.balanceOf(address(core)));
        assertEq(c.rt.balanceOf(address(caller)), 0, "the caller never holds R");
        assertEq(c.rt.balanceOf(alice), 0, "nor does the recipient");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Contraction                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_contraction_exactOutIsNotImplemented() public {
        vm.expectRevert(VarqMath.NotImplemented.selector);
        caller.contract_(id, int256(1e6), alice);
    }

    function test_contraction_shortPaymentReverts() public {
        uint256 ftIn = _expandFor(1_000e6);
        IERC20 ft = IERC20(address(core.currency(id).ft));
        vm.prank(address(caller));
        ft.transfer(address(shortCaller), ftIn);
        shortCaller.setShortBy(1);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnderPaid.selector, address(ft), ftIn - 1, ftIn));
        shortCaller.contract_(id, -int256(ftIn), alice);
    }

    /// @dev D111: the exit's leftover FT stays in the parked book; nothing is refunded.
    function test_contraction_leftoverFtSweepsToZF() public {
        uint256 ftIn = _expandFor(1_000e6);
        uint256 zFBefore = core.currency(id).zF;
        uint256 usdcOut = caller.contract_(id, -int256(ftIn), alice);
        MetaVifi.Currency memory c = core.currency(id);
        assertGe(c.zF, zFBefore, "dust stays in the parked book, never refunded");
        assertEq(IERC20(address(c.ft)).balanceOf(alice), 0, "no FT refund to the recipient");
        assertEq(IERC20(address(c.ft)).balanceOf(address(caller)), 0, "the caller paid all of it");
        assertGt(usdcOut, 0);
        assertEq(_usdc(alice), usdcOut, "the recipient got the USDC");
        assertGe(c.ft.balanceOf(address(core)), c.zF, "the core holds the book it claims");
    }

    /// @dev D110: the payout comes from idle USDC only. With every idle dollar in the venue the
    /// contraction reverts rather than withdrawing mid-swap.
    function test_contraction_paysFromIdleOnlyAndRevertsWhenShort() public {
        uint256 ftIn = _expandFor(1_000e6);
        core.deployIdle(_usdc(address(core)));
        assertEq(_usdc(address(core)), 0, "not vacuous: nothing idle");
        uint256 venueBefore = core.aycValue();

        vm.expectPartialRevert(MetaVifi.InsufficientIdle.selector); // (0, the payout)
        caller.contract_(id, -int256(ftIn), alice);
        assertEq(core.aycValue(), venueBefore, "the venue was not touched");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   OTC partial fill (D119)                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The forward OTC cap for the current book, mirrored off `OtcLib.tryForward`.
    function _forwardCap() internal view returns (uint256) {
        MetaVifi.Currency memory c = core.currency(id);
        uint256 p = c.rateSource.rate() + core.otc(id).premiumLimit;
        uint256 gZF = GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
        uint256 floorLevel = Math.mulDiv(core.otc(id).floorZF, gZF, 1e18);
        uint256 backed = c.zF > floorLevel ? c.zF - floorLevel : 0;
        uint256 slack = p / 1e6;
        backed = backed > slack ? backed - slack : 0;
        return Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;
    }

    /// @dev A request past the OTC cap fills the cap from the parked book and sends the rest
    /// through expansion in the same call: one FT output, and no USDC back to the caller.
    function test_otcPartialFill_sendsTheRemainderThroughExpansion() public {
        core.setOtcPremiumLimit(id, 1e21);
        core.setOtcFloors(id, FLOOR_F25, 0);
        uint256 cap = _forwardCap();
        assertGt(cap, 0, "not vacuous: OTC can fill some");
        uint256 usdcIn = cap + 1_000e6;
        IERC20 ft = IERC20(address(core.currency(id).ft));

        // The composite, measured as two calls: the cap alone (the book lands at its floor), then
        // the remainder, which OTC can no longer fill and so runs through expansion.
        uint256 snap = vm.snapshotState();
        uint256 supplyBefore = ft.totalSupply();
        uint256 otcFt = caller.expand(id, -int256(cap), alice);
        uint256 supplyMid = ft.totalSupply();
        assertEq(supplyMid, supplyBefore, "the cap alone was all OTC: nothing minted");
        uint256 restFt = caller.expand(id, -int256(usdcIn - cap), alice);
        assertGt(ft.totalSupply(), supplyMid, "the remainder minted: it ran through expansion");
        vm.revertToState(snap);

        uint256 before = _usdc(address(caller));
        uint256 ftOut = caller.expand(id, -int256(usdcIn), alice);
        assertEq(ftOut, otcFt + restFt, "one output: the OTC fill plus the expansion of the rest");
        assertEq(ft.balanceOf(alice), ftOut, "delivered once, to the recipient");
        assertEq(before - _usdc(address(caller)), usdcIn, "the whole input was used, none returned");
    }
}
