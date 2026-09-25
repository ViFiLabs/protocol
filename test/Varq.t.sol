// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {CoreCaller} from "./TestSwapper.sol";
import {OutsiderSwapper} from "./OutsiderSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/core/MetaVifi.sol";
import {ViFiFactory} from "src/core/ViFiFactory.sol";
import {SSAMMHook} from "src/hooks/SSAMMHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {VarqMath} from "src/math/VarqMath.sol";
import {VarqLib} from "src/lib/VarqLib.sol";
import {MetaVifiFloatStrategy} from "src/vault/MetaVifiFloatStrategy.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IStrategy} from "@yearn/interfaces/IStrategy.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

/// @notice A caller that holds a lock and pays the core in `varqCallback`, with three ways to get
/// the payment wrong: short, in the wrong token, or by re-entering the core.
contract CallbackCaller is CoreCaller {
    uint256 internal shortBy;
    address internal wrongToken;
    bool internal reenter;

    constructor(address poolManager_, address core_) CoreCaller(poolManager_, core_) {}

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

/// @notice Pays the core by depositing into the float strategy instead of transferring: the
/// strategy's `putFloat` would raise the core's USDC balance by exactly what is owed, while
/// booking those dollars to `aU` behind the payer's vault shares. The guard must refuse it.
contract DepositPayer is CoreCaller {
    IStrategy internal strat;

    constructor(address poolManager_, address core_, IStrategy strat_) CoreCaller(poolManager_, core_) {
        strat = strat_;
    }

    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external override {
        require(msg.sender == address(core), "DepositPayer: not the core");
        IERC20(token).approve(address(strat), amountOwed);
        strat.deposit(amountOwed, address(this));
    }
}

/// @notice Runs `VarqLib`'s two swap legs directly, inside its own lock, over a copy of a
/// registered currency's entry. The legs pay from and take to this contract, which is what lets
/// a test read their outputs without the core's mint and exit wrapped around them.
/// @dev The entry's vpAMM key is replaced by `vpammKey`, a hookless copy of the pool, because the
/// vpAMM door (D108) admits only the core and this harness is not the core.
contract VarqLibHarness is IUnlockCallback {
    IPoolManager internal immutable i_poolManager;
    MetaVifi.Currency internal c;

    constructor(IPoolManager _poolManager, MetaVifi core, bytes32 id, PoolKey memory vpammKey) {
        i_poolManager = _poolManager;
        c = core.currency(id);
        c.vpammKey = vpammKey;
    }

    function swapRForF(uint256 rIn) external returns (uint256) {
        return abi.decode(i_poolManager.unlock(abi.encode(true, rIn, uint256(0))), (uint256));
    }

    function swapFForRExactOut(uint256 rOut, uint256 maxFIn) external returns (uint256) {
        return abi.decode(i_poolManager.unlock(abi.encode(false, rOut, maxFIn)), (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(i_poolManager), "VarqLibHarness: not the PoolManager");
        (bool forward, uint256 amount, uint256 maxFIn) = abi.decode(data, (bool, uint256, uint256));
        return abi.encode(
            forward
                ? VarqLib.swapRForF(i_poolManager, c, amount)
                : VarqLib.swapFForRExactOut(i_poolManager, c, amount, maxFIn)
        );
    }
}

/// @notice The permissionless swap core (D105, D106, D110, D111, D119): `expansion` and
/// `contraction` run inside the caller's lock, swap the vpAMM as the core, and collect payment
/// through `IVarqCallback`.
contract VarqTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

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
        factory = _deployFactory(core);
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
                varqHook: address(_deployVarqHookFor()),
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

    /// @dev It reverts because OTC is not configured on this fixture, so the request reaches the
    /// vpAMM leg. A request the OTC branch fills whole never touches the vpAMM and works outside a
    /// lock (D105).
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

    /// @dev D111: the exit's leftover FT stays in the parked book; nothing is refunded. The sweep is
    /// `available - required` to the unit: the FT in, less what the vpAMM took (`fIn`, the pool's
    /// FT rise), less what the exercise burned (`Delta^opt_R * P_R`, off the RT supply's fall and
    /// the pre-trade `P_R`).
    function test_contraction_leftoverFtSweepsToZF() public {
        uint256 ftIn = _expandFor(1_000e6);
        MetaVifi.Currency memory c = core.currency(id);
        uint256 zFBefore = c.zF;
        uint256 ftSupplyBefore = c.ft.totalSupply();
        uint256 rtSupplyBefore = c.rt.totalSupply();
        uint256 rate = Math.mulDiv(ftSupplyBefore, 1e18, rtSupplyBefore); // P_R before the exit
        uint256 poolFtBefore = c.ft.balanceOf(Addresses.POOL_MANAGER);

        uint256 usdcOut = caller.contract_(id, -int256(ftIn), alice);

        uint256 optR = rtSupplyBefore - c.rt.totalSupply(); // Delta^opt_R, exercised
        uint256 required = Math.mulDiv(optR, rate, 1e18); // Delta^opt_R * P_R
        uint256 fIn = c.ft.balanceOf(Addresses.POOL_MANAGER) - poolFtBefore; // into Y_F
        uint256 available = ftIn - fIn;
        uint256 zFAfter = core.currency(id).zF;
        assertGt(optR, 0, "not vacuous: the exit exercised");
        assertEq(ftSupplyBefore - c.ft.totalSupply(), required, "the burn is the exercise leg exactly");
        assertEq(zFAfter - zFBefore, available - required, "the sweep is available - required, to the unit");
        assertEq(c.ft.balanceOf(address(core)), zFAfter, "the core's FT is exactly Z_F");
        assertEq(IERC20(address(c.ft)).balanceOf(alice), 0, "no FT refund to the recipient");
        assertEq(IERC20(address(c.ft)).balanceOf(address(caller)), 0, "the caller paid all of it");
        assertGt(usdcOut, 0);
        assertEq(_usdc(alice), usdcOut, "the recipient got the USDC");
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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Callback abuse, contraction                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _moveFt(address to, uint256 amount) internal {
        IERC20 ft = IERC20(address(core.currency(id).ft));
        vm.prank(address(caller));
        ft.transfer(to, amount);
    }

    function test_contraction_reentrantCallbackReverts() public {
        uint256 ftIn = _expandFor(1_000e6);
        _moveFt(address(reentrantCaller), ftIn);
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        reentrantCaller.contract_(id, -int256(ftIn), alice);
    }

    function test_contraction_wrongTokenReverts() public {
        uint256 ftIn = _expandFor(1_000e6);
        _moveFt(address(shortCaller), ftIn);
        deal(Addresses.USDC, address(shortCaller), ftIn);
        shortCaller.setWrongToken(Addresses.USDC);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnderPaid.selector, address(core.currency(id).ft), 0, ftIn));
        shortCaller.contract_(id, -int256(ftIn), alice);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 OTC reverse composite (D119)               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Arms the reverse trigger: a premium set, and the oracle pinned to a tenth of `P_R`.
    function _armReverse() internal {
        core.setOtcPremiumLimit(id, 1e18);
        uint256 pRNow = _pR(core, id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(pRNow / 10));
    }

    function _otcFill(Vm.Log[] memory logs) internal pure returns (uint256 filled, uint256 moved) {
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                (,, filled, moved,) = abi.decode(logs[i].data, (uint256, uint256, uint256, uint256, uint256));
            }
        }
    }

    /// @dev The Hub holds only 10 USDC, which caps the reverse fill well under the request.
    /// The rest runs the ordinary exit, and the caller gets one USDC payout: the OTC leg plus the
    /// exit's, where the exit's alone is measured from the same state with the trigger disarmed.
    function test_otcReversePartialFill_sendsTheRemainderThroughContraction() public {
        uint256 ftIn = _expandFor(1_000e6);
        assertEq(core.currency(id).hU, 0, "the Hub starts empty on this fixture");
        core.pushToHub(id, 10e6);
        _armReverse();
        uint256 snap = vm.snapshotState();

        MetaVifi.Currency memory c = core.currency(id);
        uint256 zFBefore = c.zF;
        vm.recordLogs();
        uint256 usdcOut = caller.contract_(id, -int256(ftIn), alice);
        (uint256 filled, uint256 otcUsdc) = _otcFill(vm.getRecordedLogs());
        assertGt(filled, 0, "not vacuous: OTC filled some");
        assertLt(filled, ftIn, "and only some: the Hub capped it");
        uint256 zFAfter = core.currency(id).zF;
        assertEq(_usdc(alice), usdcOut, "one USDC payout to the recipient");
        assertGe(zFAfter - zFBefore, filled, "Z_F took the OTC fiat");
        assertLe(zFAfter - zFBefore, filled + 1e8, "plus only the exit's rounding sweep");
        assertEq(c.ft.balanceOf(address(core)), zFAfter, "the core holds exactly the book it claims");
        assertEq(c.ft.balanceOf(alice), 0, "no FT refund");

        vm.revertToState(snap);
        vm.clearMockedCalls();
        uint256 exitOnly = caller.contract_(id, -int256(ftIn - filled), alice);
        assertEq(usdcOut, otcUsdc + exitOnly, "the payout is the OTC leg plus the exit of the rest");
    }

    /// @dev D111 on a dust remainder: when the Hub caps the reverse fill a few wei short of the
    /// request, the remainder is too small to exercise (`optimalR` floors to zero), so it sweeps to
    /// `Z_F` and the vpAMM is not swapped. The call pays the OTC leg and nothing else.
    function test_otcReverse_dustRemainderSweepsToZF() public {
        uint256 ftBought = _expandFor(1_000e6);
        core.pushToHub(id, 10e6);
        _armReverse();
        MetaVifi.Currency memory c = core.currency(id);
        uint256 p = c.rateSource.rate() + core.otc(id).premiumLimit;
        uint256 cap = Math.mulDiv(p, core.currency(id).hU, 1e6); // OtcLib.tryReverse's cap
        uint256 dust = 3;
        uint256 ftIn = cap + dust;
        assertLt(ftIn, ftBought, "not vacuous: the caller holds the request");

        uint256 zFBefore = c.zF;
        uint256 ftSupplyBefore = c.ft.totalSupply();
        uint256 rtSupplyBefore = c.rt.totalSupply();
        uint160 vpammBefore = _vpammPrice();
        vm.recordLogs();
        uint256 usdcOut = caller.contract_(id, -int256(ftIn), alice);
        (uint256 filled, uint256 otcUsdc) = _otcFill(vm.getRecordedLogs());

        assertEq(filled, cap, "the Hub capped the OTC leg");
        assertEq(usdcOut, otcUsdc, "the payout is the OTC leg alone");
        assertEq(_usdc(alice), usdcOut, "paid to the recipient");
        assertEq(core.currency(id).zF, zFBefore + cap + dust, "Z_F took the OTC fiat and the dust");
        assertEq(c.ft.balanceOf(address(core)), core.currency(id).zF, "the core holds exactly the book");
        assertEq(c.ft.totalSupply(), ftSupplyBefore, "nothing exercised: FT supply unmoved");
        assertEq(c.rt.totalSupply(), rtSupplyBefore, "nor RT supply");
        assertEq(_vpammPrice(), vpammBefore, "the vpAMM was not swapped");
    }

    function _vpammPrice() internal view returns (uint160 sqrtPriceX96) {
        (sqrtPriceX96,,,) = IPoolManager(Addresses.POOL_MANAGER).getSlot0(core.currency(id).vpammKey.toId());
    }

    /// @dev D110 on the OTC leg: a reverse fill pays out of idle USDC too, and reverts when it is
    /// short rather than drawing on the venue. The Hub is funded past the request, so the whole
    /// `ftIn` fills OTC and the owed amount is the OTC leg's own `usdcOut`, measured under a
    /// snapshot from the `OtcFilled` event.
    function test_otcReverse_revertsWhenIdleIsShort() public {
        uint256 ftIn = _expandFor(1_000e6);
        core.pushToHub(id, 20_000e6); // cap = p * hU / 1e6, well past ftIn at p = P_R / 10
        _armReverse();

        uint256 snap = vm.snapshotState();
        vm.recordLogs();
        caller.contract_(id, -int256(ftIn), alice);
        (uint256 filled, uint256 otcUsdc) = _otcFill(vm.getRecordedLogs());
        vm.revertToState(snap);
        assertEq(filled, ftIn, "not vacuous: the whole request fills OTC");
        assertGt(otcUsdc, 0, "and the OTC leg owes real dollars");

        core.deployIdle(_usdc(address(core)));
        assertEq(_usdc(address(core)), 0, "nothing idle");

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.InsufficientIdle.selector, 0, otcUsdc));
        caller.contract_(id, -int256(ftIn), alice);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    VarqLib's swap legs                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The vpAMM's `(X_R, Y_F)`, read off the core's full-range position independently of
    /// `MetaVifi`.
    function _reserves() internal view returns (uint256 xR, uint256 yF) {
        MetaVifi.Currency memory c = core.currency(id);
        int24 lower = TickMath.minUsableTick(c.vpammKey.tickSpacing);
        int24 upper = TickMath.maxUsableTick(c.vpammKey.tickSpacing);
        PoolId pid = c.vpammKey.toId();
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (uint160 sqrtPriceX96,,,) = pm.getSlot0(pid);
        (uint128 liq,,) = pm.getPositionInfo(pid, address(core), lower, upper, bytes32(0));
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
        );
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
    }

    /// @dev The harness swaps a hookless copy of the vpAMM, opened at the same price with the same
    /// liquidity as the core's position, so its reserves are the ones `_reserves` reads.
    function _harness() internal returns (VarqLibHarness h) {
        MetaVifi.Currency memory c = core.currency(id);
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (uint160 sqrtPriceX96,,,) = pm.getSlot0(c.vpammKey.toId());
        uint128 liquidity = pm.getLiquidity(c.vpammKey.toId());
        PoolKey memory bare = c.vpammKey; // the same memory, so the entry's key goes hookless too
        bare.hooks = IHooks(address(0));
        pm.initialize(bare, sqrtPriceX96);
        OutsiderSwapper lp_ = new OutsiderSwapper(pm);
        deal(address(c.rt), address(lp_), 1_000_000e18);
        deal(address(c.ft), address(lp_), 100_000_000e18);
        lp_.addLiquidity(bare, liquidity);

        h = new VarqLibHarness(pm, core, id, bare);
        deal(address(c.rt), address(h), 1_000e18);
        deal(address(c.ft), address(h), 1_000_000e18);
    }

    /// @dev Canon's P1 swap leg, `Delta^swap_F = Y_F * Delta_R / (X_R + Delta_R)`, to within v4's
    /// Q96 rounding; and the leg's balances net out on the payer.
    function test_varqLib_swapRForFPaysTheConstantProductOutput() public {
        VarqLibHarness h = _harness();
        MetaVifi.Currency memory c = core.currency(id);
        (uint256 xR, uint256 yF) = _reserves();
        uint256 rIn = 10e18;
        uint256 rBefore = c.rt.balanceOf(address(h));
        uint256 fBefore = c.ft.balanceOf(address(h));

        uint256 fOut = h.swapRForF(rIn);

        assertApproxEqRel(fOut, Math.mulDiv(yF, rIn, xR + rIn), 1e6, "Y_F * dR / (X_R + dR)");
        assertEq(rBefore - c.rt.balanceOf(address(h)), rIn, "exactly rIn of R paid");
        assertEq(c.ft.balanceOf(address(h)) - fBefore, fOut, "and fOut of F taken");
    }

    function test_varqLib_swapFForRExactOutDeliversExactlyROut() public {
        VarqLibHarness h = _harness();
        MetaVifi.Currency memory c = core.currency(id);
        (uint256 xR, uint256 yF) = _reserves();
        uint256 rOut = 10e18;
        uint256 rBefore = c.rt.balanceOf(address(h));
        uint256 fBefore = c.ft.balanceOf(address(h));

        uint256 fIn = h.swapFForRExactOut(rOut, type(uint256).max);

        assertEq(c.rt.balanceOf(address(h)) - rBefore, rOut, "exactly rOut of R delivered");
        assertEq(fBefore - c.ft.balanceOf(address(h)), fIn, "and fIn of F paid");
        assertApproxEqRel(fIn, Math.mulDiv(yF, rOut, xR - rOut), 1e6, "Y_F * dR / (X_R - dR)");
    }

    /// @dev `maxFIn` is inclusive: the swap's own cost passes, one unit under it reverts by name.
    function test_varqLib_maxFInIsAnInclusiveCeiling() public {
        VarqLibHarness h = _harness();
        uint256 rOut = 10e18;
        uint256 snap = vm.snapshotState();
        uint256 fIn = h.swapFForRExactOut(rOut, type(uint256).max);
        vm.revertToState(snap);

        vm.expectRevert(abi.encodeWithSelector(VarqLib.MaxFInExceeded.selector, fIn, fIn - 1));
        h.swapFForRExactOut(rOut, fIn - 1);

        assertEq(h.swapFForRExactOut(rOut, fIn), fIn, "exactly the ceiling passes");
    }
}

/// @notice D105's payment check cannot be satisfied by routing the payment into the float:
/// `putFloat` shares the swap's transient reentrancy guard, so a callback that deposits into the
/// float strategy reverts instead of buying FT with dollars booked to `aU`.
contract VarqFloatReentryTest is ForkFixture {
    MetaVifi internal core;
    ViFiFactory internal factory;
    IStrategy internal strategy;
    bytes32 internal id;

    function setUp() public override {
        super.setUp();
        address rs = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        core = _deployGovernedCore(RR_MAX);
        strategy = IStrategy(address(new MetaVifiFloatStrategy(core)));
        core.setFloatStrategy(address(strategy));
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);
        fundUSDC(lp, 200_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(strategy), 200_000e6);
        strategy.deposit(200_000e6, lp);
        vm.stopPrank();
        SSAMMHook hook = _deployHookFor(1_000);
        id = keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rs,
                issuer: issuer,
                provision: 100_000e6,
                premium: 66650670505745287797,
                buffer: 0.5e18,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVarqHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    function test_expansion_callbackCannotPayThroughTheFloat() public {
        DepositPayer payer = new DepositPayer(Addresses.POOL_MANAGER, address(core), strategy);
        fundUSDC(address(payer), 1_000e6);
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        payer.expand(id, -int256(1_000e6), address(payer));
    }

    /// @dev Not vacuous: the same deposit outside a swap is an ordinary float deposit.
    function test_floatDeposit_stillWorksOutsideASwap() public {
        fundUSDC(address(this), 1_000e6);
        IERC20(Addresses.USDC).approve(address(strategy), 1_000e6);
        uint256 aUBefore = core.aU();
        strategy.deposit(1_000e6, address(this));
        assertEq(core.aU(), aUBefore + 1_000e6, "the float booked it");
    }
}
