// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {OutsiderSwapper} from "./OutsiderSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {vpAMMHook} from "src/hooks/vpAMMHook.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

/// @notice The vpAMM door (D108): one `vpAMMHook` for every currency's vpAMM. Only the core (and,
/// until part 4 of the #214 stack, its router) may swap the pool, only the core may add liquidity
/// to it, and no one may donate to it.
contract vpAMMHookTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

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
    ViFiRouter internal router;
    OutsiderSwapper internal outsider;
    bytes32 internal id;
    address internal alice = makeAddr("alice");

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        core = _deployGovernedCore(RR_MAX);
        core.setFloatStrategy(lp);
        core.setAdapter(
            address(new ERC4626Adapter(address(core), Addresses.USDC, MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC))
        );
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(core));
        core.setRouter(address(router));
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        id = keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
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
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        outsider = new OutsiderSwapper(IPoolManager(Addresses.POOL_MANAGER));
    }

    /// @dev v4 re-throws a reverting hook inside `WrappedError`, so the inner error is named.
    function _wrapped(bytes4 hookSelector, bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(vpammDoor),
            hookSelector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    function _vpammKey() internal view returns (PoolKey memory) {
        return core.currency(id).vpammKey;
    }

    function _sqrtPrice(PoolKey memory key) internal view returns (uint160 sqrtPriceX96) {
        (sqrtPriceX96,,,) = IPoolManager(Addresses.POOL_MANAGER).getSlot0(key.toId());
    }

    /// @dev Gives the outsider both vpAMM legs, as a third party that bought them would hold.
    function _fundOutsider(uint256 amount) internal {
        MetaVifi.Currency memory c = core.currency(id);
        deal(address(c.ft), address(outsider), amount);
        deal(address(c.rt), address(outsider), amount);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Wiring                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The factory holds the door, and the vpAMM it opened names it.
    function test_thevpAMMNamesTheFactorysDoor() public view {
        assertEq(factory.vpammHook(), address(vpammDoor), "the factory holds the door");
        assertEq(vpammDoor.metaVifi(), address(core), "which admits this core");
        assertEq(address(_vpammKey().hooks), address(vpammDoor), "the vpAMM names it");
    }

    /// @notice The factory refuses a door whose address bits are not exactly the door's four.
    function test_factoryRefusesADoorWithTheWrongBits() public {
        address wrong = address(core.currency(id).ssammKey.hooks);
        uint160 expected = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
                | Hooks.BEFORE_DONATE_FLAG
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                ViFiFactory.HookPermissionsMismatch.selector, wrong, uint160(wrong) & Hooks.ALL_HOOK_MASK, expected
            )
        );
        new ViFiFactory(core, MAX_GAMMA, wrong);
    }

    /// @notice The broadcast route `DeployVifi` runs: mine against the canonical CREATE2 proxy, then
    /// deploy through the real proxy on the fork, and land on the mined address.
    function test_doorDeploysThroughTheCanonicalCreate2Proxy() public {
        address otherCore = makeAddr("proxyCore");
        (address mined, uint256 salt) =
            Deploy.minevpAMMHook(Addresses.CREATE2_PROXY, Addresses.POOL_MANAGER, otherCore, 0);
        vpAMMHook door = Deploy.getvpAMMHookViaProxy(Addresses.POOL_MANAGER, otherCore, bytes32(salt));
        assertEq(address(door), mined, "at the mined address");
        assertEq(door.metaVifi(), otherCore, "admitting the core it was mined for");
    }

    /// @notice The factory refuses a door mined for another core, which would refuse this core's
    /// genesis depth and every vpAMM swap.
    function test_factoryRefusesADoorBuiltForAnotherCore() public {
        address otherCore = makeAddr("otherCore");
        (address mined, uint256 salt) = Deploy.minevpAMMHook(address(this), Addresses.POOL_MANAGER, otherCore, hookSalt);
        hookSalt = salt + 1;
        vpAMMHook foreign = Deploy.getvpAMMHook(Addresses.POOL_MANAGER, otherCore, bytes32(salt));
        assertEq(address(foreign), mined, "the foreign door deployed at the mined salt");
        assertEq(foreign.metaVifi(), otherCore, "and admits the other core");

        vm.expectRevert(
            abi.encodeWithSelector(
                ViFiFactory.vpAMMHookCoreMismatch.selector, address(foreign), otherCore, address(core)
            )
        );
        new ViFiFactory(core, MAX_GAMMA, address(foreign));
    }

    /// @notice `registerCurrency` refuses a vpAMM key that names no hook, or a door other than
    /// the factory's, even when every other field is right.
    function test_registerCurrencyRefusesAvpAMMKeyOffTheDoor() public {
        MetaVifi.Currency memory c = core.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION * 1e12, _oR(core, id), PREMIUM, BUFFER);
        bytes32 other = keccak256("GHS");

        c.vpammKey.hooks = IHooks(address(0));
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.KeyMismatch.selector, other));
        core.registerCurrency(other, c, g, THETA_MIN);

        c.vpammKey.hooks = IHooks(address(_deployvpAMMHookFor(core)));
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.KeyMismatch.selector, other));
        core.registerCurrency(other, c, g, THETA_MIN);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Outsiders                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice An outsider holding its own lock cannot swap the vpAMM.
    function test_outsiderSwapIsRefused() public {
        _fundOutsider(10e18);
        PoolKey memory key = _vpammKey();
        vm.expectRevert(
            _wrapped(
                IHooks.beforeSwap.selector,
                abi.encodeWithSelector(vpAMMHook.UnauthorizedvpAMMSwap.selector, address(outsider))
            )
        );
        outsider.swap(key, true, -1e18);
    }

    /// @notice The control for the refusals here: the same outsider, making the same calls on a
    /// hookless copy of the vpAMM, adds liquidity and swaps without trouble. So the refusals
    /// above and below are the door's, not an unfunded or malformed call.
    function test_anUndooredPoolFailsForADifferentReason() public {
        _fundOutsider(10e18);
        PoolKey memory bare = _vpammKey();
        bare.hooks = IHooks(address(0));
        IPoolManager(Addresses.POOL_MANAGER).initialize(bare, _sqrtPrice(_vpammKey()));

        outsider.addLiquidity(bare, 1e18);
        uint160 before = _sqrtPrice(bare);
        outsider.swap(bare, true, -1e15);
        assertLt(_sqrtPrice(bare), before, "the outsider's swap moved the hookless copy");
        outsider.donate(bare, 1e15, 1e15);
    }

    /// @notice An outsider cannot add liquidity to the vpAMM, so the core's position stays the
    /// pool's only one.
    function test_outsiderAddLiquidityIsRefused() public {
        _fundOutsider(10e18);
        PoolKey memory key = _vpammKey();
        vm.expectRevert(
            _wrapped(
                IHooks.beforeAddLiquidity.selector,
                abi.encodeWithSelector(vpAMMHook.UnauthorizedvpAMMLiquidity.selector, address(outsider))
            )
        );
        outsider.addLiquidity(key, 1e18);
    }

    /// @notice No one can donate to the vpAMM, so the core's position never accrues fees (D109).
    function test_outsiderDonateIsRefused() public {
        _fundOutsider(10e18);
        PoolKey memory key = _vpammKey();
        vm.expectRevert(
            _wrapped(
                IHooks.beforeDonate.selector,
                abi.encodeWithSelector(vpAMMHook.UnauthorizedvpAMMDonation.selector, address(outsider))
            )
        );
        outsider.donate(key, 1e15, 1e15);
    }

    /// @dev A key over two fresh tokens naming the door, as a stranger would build one.
    function _rivalKey() internal returns (PoolKey memory rival, MockFiat a, MockFiat b) {
        a = new MockFiat("A", "A", 18);
        b = new MockFiat("B", "B", 18);
        (address lo, address hi) = address(a) < address(b) ? (address(a), address(b)) : (address(b), address(a));
        rival = PoolKey({
            currency0: V4Currency.wrap(lo),
            currency1: V4Currency.wrap(hi),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(vpammDoor))
        });
    }

    /// @notice A stranger cannot initialize a key naming the door, so no one can open a currency's
    /// vpAMM before the factory does.
    function test_strangerCannotInitializeAKeyNamingTheDoor() public {
        (PoolKey memory rival,,) = _rivalKey();
        vm.expectRevert(
            _wrapped(
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(vpAMMHook.UnauthorizedvpAMMInitialize.selector, address(this))
            )
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(rival, SQRT_PRICE_1_1);
    }

    /// @notice The attack the gate closes: FT and RT are the factory's next two CREATEs, so their
    /// addresses are known before `createCurrency` runs. A stranger who initializes that exact
    /// vpAMM key first is refused, and the factory's genesis then opens it as usual.
    function test_frontRunningTheNextvpAMMIsRefused() public {
        uint64 nonce = vm.getNonce(address(factory));
        address ftNext = vm.computeCreateAddress(address(factory), nonce);
        address rtNext = vm.computeCreateAddress(address(factory), nonce + 1);
        (address lo, address hi) = ftNext < rtNext ? (ftNext, rtNext) : (rtNext, ftNext);
        PoolKey memory next = PoolKey({
            currency0: V4Currency.wrap(lo),
            currency1: V4Currency.wrap(hi),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(vpammDoor))
        });
        vm.expectRevert(
            _wrapped(
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(vpAMMHook.UnauthorizedvpAMMInitialize.selector, address(this))
            )
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(next, SQRT_PRICE_1_1);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        bytes32 ghs = keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                currencyName: "GHS",
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor("GHS"),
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
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        PoolKey memory opened = core.currency(ghs).vpammKey;
        assertEq(PoolId.unwrap(opened.toId()), PoolId.unwrap(next.toId()), "the factory opened the predicted key");
        assertGt(IPoolManager(Addresses.POOL_MANAGER).getLiquidity(opened.toId()), 0, "with genesis depth");
    }

    /// @notice A pool the factory opens naming the door, over tokens that are not a currency's,
    /// initializes, but no one can add to it or swap it, so it is inert.
    function test_rivalPoolNamingTheDoorIsInert() public {
        (PoolKey memory rival, MockFiat a, MockFiat b) = _rivalKey();
        vm.prank(address(factory));
        IPoolManager(Addresses.POOL_MANAGER).initialize(rival, SQRT_PRICE_1_1);
        a.mint(address(outsider), 10e18);
        b.mint(address(outsider), 10e18);

        vm.expectRevert(
            _wrapped(
                IHooks.beforeAddLiquidity.selector,
                abi.encodeWithSelector(vpAMMHook.UnauthorizedvpAMMLiquidity.selector, address(outsider))
            )
        );
        outsider.addLiquidity(rival, 1e18);

        vm.expectRevert(
            _wrapped(
                IHooks.beforeSwap.selector,
                abi.encodeWithSelector(vpAMMHook.UnauthorizedvpAMMSwap.selector, address(outsider))
            )
        );
        outsider.swap(rival, true, -1e15);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The core                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Genesis added the core's depth through the door, and the router's vpAMM legs pass
    /// it: the scaffolding exception, which part 4 of the #214 stack removes with the router's swap.
    function test_theRouterStillSwapsThroughTheDoor() public {
        PoolKey memory key = _vpammKey();
        assertGt(IPoolManager(Addresses.POOL_MANAGER).getLiquidity(key.toId()), 0, "genesis added depth");

        // The ssAMM hop of the route needs the Issuer's genesis book.
        MetaVifi.Currency memory c = core.currency(id);
        uint256 wF = c.ft.balanceOf(issuer);
        fundCNGN(issuer, wF / 1e12);
        vm.startPrank(issuer);
        c.ft.approve(address(factory), wF);
        IERC20(Addresses.CNGN).approve(address(factory), wF / 1e12);
        factory.seedCurrencyStableLeg(id);
        vm.stopPrank();

        uint160 start = _sqrtPrice(key);
        fundUSDC(alice, 1_000e6);
        vm.startPrank(alice);
        IERC20(Addresses.USDC).approve(address(router), 1_000e6);
        uint256 fiatOut = router.usdcToFiat(id, 1_000e6, 0, alice);
        assertGt(fiatOut, 0, "expansion's vpAMM leg passed the door");
        uint160 afterExpansion = _sqrtPrice(key);
        assertTrue(afterExpansion != start, "and moved the vpAMM");

        IERC20(Addresses.CNGN).approve(address(router), fiatOut);
        uint256 usdcOut = router.fiatToUsdc(id, fiatOut, 0, alice);
        vm.stopPrank();
        assertGt(usdcOut, 0, "contraction's vpAMM leg passed the door");
        assertTrue(_sqrtPrice(key) != afterExpansion, "and moved the vpAMM");
    }
}
