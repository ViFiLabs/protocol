// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {LockHolder} from "./LockHolder.sol";
import {CoreCaller, TestSwapper} from "./TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/core/MetaVifi.sol";
import {ViFiFactory} from "src/core/ViFiFactory.sol";
import {VarqHook} from "src/hooks/VarqHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {VarqMath} from "src/math/VarqMath.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";

/// @notice The VARQ pool (D107): one `VarqHook` per currency, opened fee 0 and liquidity-free at
/// genesis, whose `beforeSwap` runs `MetaVifi.expansion` or `contraction` and returns the delta.
contract VarqHookTest is ForkFixture {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    /// @dev `sqrt(1) * 2^96`, a valid opening price for a key the test builds by hand.
    uint160 internal constant SQRT_PRICE_1_1 = 79228162514264337593543950336;

    MetaVifi internal core;
    ViFiFactory internal factory;
    VarqHook internal varqHook;
    TestSwapper internal swapper;
    CoreCaller internal direct;
    bytes32 internal id;
    address internal alice = makeAddr("alice");

    function setUp() public override {
        super.setUp();
        address rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        core = _deployGovernedCore(RR_MAX);
        core.setFloatStrategy(lp);
        core.setAdapter(
            address(new ERC4626Adapter(address(core), Addresses.USDC, MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC))
        );
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        varqHook = _deployVarqHookFor(core);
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
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(varqHook),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(core));
        direct = new CoreCaller(Addresses.POOL_MANAGER, address(core));
        fundUSDC(address(swapper), 1_000_000e6);
        fundUSDC(address(direct), 1_000_000e6);
    }

    function _ft() internal view returns (IERC20) {
        return IERC20(address(core.currency(id).ft));
    }

    function _usdc(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    /// @dev v4 re-throws a reverting hook inside `WrappedError`, so the inner selector is named.
    function _wrapped(bytes4 hookSelector, bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(varqHook),
            hookSelector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Swaps                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice USDC in through the VARQ pool delivers exactly what `expansion` quotes for the
    /// same input, and the hook keeps nothing.
    function test_swap_usdcForFtExactInThroughThePool() public {
        uint256 usdcIn = 1_000e6;
        uint256 snap = vm.snapshotState();
        uint256 quoted = direct.expand(id, -int256(usdcIn), alice);
        vm.revertToState(snap);

        uint256 before = _usdc(address(swapper));
        uint256 ftOut = swapper.expand(id, -int256(usdcIn), alice);

        assertGt(ftOut, 0, "not vacuous");
        assertEq(ftOut, quoted, "the pool delivers the core's quote");
        assertEq(_ft().balanceOf(alice), ftOut, "the recipient got the FT");
        assertEq(before - _usdc(address(swapper)), usdcIn, "the swapper paid exactly the input");
        assertEq(_usdc(address(varqHook)), 0, "the hook holds no USDC");
        assertEq(_ft().balanceOf(address(varqHook)), 0, "the hook holds no FT");
    }

    /// @notice FT in through the VARQ pool pays exactly what `contraction` quotes for the same
    /// input, out of idle, and the hook keeps nothing.
    function test_swap_ftForUsdcExactInThroughThePool() public {
        uint256 ftIn = swapper.expand(id, -int256(10_000e6), address(swapper)) / 2;
        uint256 snap = vm.snapshotState();
        IERC20 ft = _ft();
        vm.prank(address(swapper));
        ft.transfer(address(direct), ftIn);
        uint256 quoted = direct.contract_(id, -int256(ftIn), alice);
        vm.revertToState(snap);

        uint256 ftBefore = _ft().balanceOf(address(swapper));
        uint256 usdcOut = swapper.contract_(id, -int256(ftIn), alice);

        assertGt(usdcOut, 0, "not vacuous");
        assertEq(usdcOut, quoted, "the pool pays the core's quote");
        assertEq(_usdc(alice), usdcOut, "the recipient got the USDC");
        assertEq(ftBefore - _ft().balanceOf(address(swapper)), ftIn, "the swapper paid exactly the input");
        assertEq(_usdc(address(varqHook)), 0, "the hook holds no USDC");
        assertEq(_ft().balanceOf(address(varqHook)), 0, "the hook holds no FT");
    }

    /// @notice Exact-out through the pool reaches the core's D106 stub in both directions.
    function test_swap_exactOutRevertsNotImplemented() public {
        vm.expectRevert(_wrapped(IHooks.beforeSwap.selector, abi.encodeWithSelector(VarqMath.NotImplemented.selector)));
        swapper.expand(id, int256(1e18), alice);

        vm.expectRevert(_wrapped(IHooks.beforeSwap.selector, abi.encodeWithSelector(VarqMath.NotImplemented.selector)));
        swapper.contract_(id, int256(1e6), alice);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Liquidity and binding                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Nobody can put tick liquidity in the VARQ pool: the hook prices every swap.
    function test_addLiquidity_reverts() public {
        LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));
        PoolKey memory key = core.currency(id).varqKey;
        vm.expectRevert(
            _wrapped(IHooks.beforeAddLiquidity.selector, abi.encodeWithSelector(VarqHook.LiquidityNotAllowed.selector))
        );
        holder.run(
            Addresses.POOL_MANAGER,
            abi.encodeCall(
                IPoolManager.modifyLiquidity,
                (key, ModifyLiquidityParams({tickLower: -10, tickUpper: 10, liquidityDelta: 1e18, salt: 0}), "")
            )
        );
    }

    /// @notice Genesis binds the hook to the registered key and the currency id; a second key
    /// naming the same hook is refused.
    function test_initialize_bindsOnceAndRefusesARivalKey() public {
        MetaVifi.Currency memory c = core.currency(id);
        assertEq(
            PoolId.unwrap(varqHook.poolKey().toId()), PoolId.unwrap(c.varqKey.toId()), "the hook's key is the entry's"
        );
        assertEq(varqHook.currencyId(), id, "the hook is bound to the currency");
        assertEq(address(c.varqKey.hooks), address(varqHook), "the entry names the hook");
        assertEq(c.varqKey.fee, 0, "fee 0");

        PoolKey memory rival = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: 0,
            tickSpacing: 1,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(VarqHook.AlreadyInitialized.selector))
        );
        vm.prank(address(factory));
        IPoolManager(Addresses.POOL_MANAGER).initialize(rival, SQRT_PRICE_1_1);
    }

    /// @notice Only the core's bound factory may initialize a key naming the hook, so a stranger
    /// cannot take a mined hook before the factory opens its pool.
    function test_initialize_refusesAnyoneButTheFactory() public {
        varqHook = _deployVarqHookFor(core);
        PoolKey memory key = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: 0,
            tickSpacing: 1,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(VarqHook.NotFactory.selector))
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(key, SQRT_PRICE_1_1);
    }

    /// @notice An unbound hook refuses a key with no USDC leg, and one that charges a pool fee.
    function test_initialize_refusesAKeyWithoutUsdcOrWithAFee() public {
        varqHook = _deployVarqHookFor(core);
        address other = address(core.currency(id).ft);
        (address lo, address hi) = other < Addresses.CNGN ? (other, Addresses.CNGN) : (Addresses.CNGN, other);
        PoolKey memory noUsdc = PoolKey({
            currency0: V4Currency.wrap(lo),
            currency1: V4Currency.wrap(hi),
            fee: 0,
            tickSpacing: 1,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(VarqHook.KeyNotVarq.selector))
        );
        vm.prank(address(factory));
        IPoolManager(Addresses.POOL_MANAGER).initialize(noUsdc, SQRT_PRICE_1_1);

        PoolKey memory feeBearing = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(varqHook))
        });
        vm.expectRevert(
            _wrapped(IHooks.beforeInitialize.selector, abi.encodeWithSelector(VarqHook.KeyNotVarq.selector))
        );
        vm.prank(address(factory));
        IPoolManager(Addresses.POOL_MANAGER).initialize(feeBearing, SQRT_PRICE_1_1);
    }

    /// @notice `bind` is the core's bound factory's, and once.
    function test_bind_isTheFactorysAndOnlyOnce() public {
        VarqHook fresh = _deployVarqHookFor(core);
        vm.expectRevert(VarqHook.NotFactory.selector);
        fresh.bind(id);

        vm.startPrank(address(factory));
        fresh.bind(id);
        vm.expectRevert(VarqHook.AlreadyBound.selector);
        fresh.bind(id);
        vm.stopPrank();
        assertEq(fresh.currencyId(), id, "the first binding stands");
    }

    /// @notice Only the core may ask the hook to pay: the callback takes from the PoolManager.
    function test_varqCallback_refusesAnyoneButTheCore() public {
        vm.expectRevert(VarqHook.NotCore.selector);
        varqHook.varqCallback(id, Addresses.USDC, 1e6, "");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Factory                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The factory reads the VARQ hook's permission bits off its address, as v4 will.
    function test_createCurrency_refusesAVarqHookWithTheWrongBits() public {
        address wrong = address(_deployHookFor(SSAMM_A));
        uint160 expected = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        ViFiFactory.CurrencyParams memory p = ViFiFactory.CurrencyParams({
            code: "TKN",
            rwaFiat: Addresses.CNGN,
            rateSource: address(core.currency(id).rateSource),
            issuer: issuer,
            provision: PROVISION / 10,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: wrong,
            vpammFee: 0,
            vpammTickSpacing: 60
        });
        vm.expectRevert(
            abi.encodeWithSelector(
                ViFiFactory.HookPermissionsMismatch.selector, wrong, uint160(wrong) & Hooks.ALL_HOOK_MASK, expected
            )
        );
        keeper.createCurrency(p);
    }

    /// @dev A `CurrencyParams` for a second currency that names `varqHook`, everything else valid.
    function _paramsWith(address varqHook) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            code: "TKN",
            rwaFiat: Addresses.CNGN,
            rateSource: address(core.currency(id).rateSource),
            issuer: issuer,
            provision: PROVISION / 10,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: varqHook,
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /// @dev A `VarqHook` with the right bits, mined for `core_` and `usdc_`.
    function _foreignVarqHook(address core_, address usdc_) internal returns (address hook_) {
        (address mined, uint256 salt) =
            Deploy.mineVarqHook(address(this), Addresses.POOL_MANAGER, core_, usdc_, hookSalt);
        hookSalt = salt + 1;
        hook_ = address(Deploy.varqHook(Addresses.POOL_MANAGER, core_, usdc_, bytes32(salt)));
        assertEq(hook_, mined, "the foreign hook deployed at the mined salt");
    }

    /// @notice The factory refuses a VARQ hook built for another core, whose swaps would run
    /// against that core's books.
    function test_createCurrency_refusesAVarqHookBuiltForAnotherCore() public {
        address otherCore = makeAddr("otherCore");
        address foreign = _foreignVarqHook(otherCore, Addresses.USDC);
        assertEq(address(VarqHook(foreign).metaVifi()), otherCore, "not vacuous: it names the other core");
        ViFiFactory.CurrencyParams memory p = _paramsWith(foreign);
        vm.expectRevert(
            abi.encodeWithSelector(ViFiFactory.VarqHookCoreMismatch.selector, foreign, otherCore, address(core))
        );
        keeper.createCurrency(p);
    }

    /// @notice The factory refuses a VARQ hook built for another USDC, which would read every swap
    /// as a contraction and never find its pool's dollar leg.
    function test_createCurrency_refusesAVarqHookBuiltForAnotherUsdc() public {
        address otherUsdc = makeAddr("otherUsdc");
        address foreign = _foreignVarqHook(address(core), otherUsdc);
        assertEq(address(VarqHook(foreign).usdc()), otherUsdc, "not vacuous: it names the other USDC");
        ViFiFactory.CurrencyParams memory p = _paramsWith(foreign);
        vm.expectRevert(
            abi.encodeWithSelector(ViFiFactory.VarqHookUsdcMismatch.selector, foreign, otherUsdc, Addresses.USDC)
        );
        keeper.createCurrency(p);
    }
}
