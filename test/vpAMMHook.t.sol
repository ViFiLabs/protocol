// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {OutsiderSwapper} from "./OutsiderSwapper.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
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
import {VpammReads} from "test/utils/VpammReads.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The vpAMM door (D108): one `vpAMMHook` for every currency's vpAMM. Only the core may
/// swap the pool or add liquidity to it, and no one may donate to it.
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

    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    TestSwapper internal swapper;
    OutsiderSwapper internal outsider;
    bytes32 internal id;
    address internal alice = makeAddr("alice");

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        metaVifi.listAdapter(
            address(new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC)),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        id = _admit(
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
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(metaVifi));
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
        return metaVifi.currency(id).vpammKey;
    }

    /// @dev The vpAMM's price, from the hook's ledger: the PoolManager's slot0 holds the opening price
    function _sqrtPrice(PoolKey memory key) internal view returns (uint160) {
        return VpammReads.sqrtPriceX96(key);
    }

    /// @dev A hookless pool's own price, which its swaps move
    function _bareSqrtPrice(PoolKey memory bare) internal view returns (uint160 sqrtPriceX96) {
        (sqrtPriceX96,,,) = IPoolManager(Addresses.POOL_MANAGER).getSlot0(bare.toId());
    }

    /// @dev Gives the outsider both vpAMM legs, as a third party that bought them would hold.
    function _fundOutsider(uint256 amount) internal {
        DataTypes.Currency memory c = metaVifi.currency(id);
        deal(address(c.ft), address(outsider), amount);
        deal(address(c.rt), address(outsider), amount);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Wiring                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The factory holds the door, and the vpAMM it opened names it.
    function test_thevpAMMNamesTheFactorysDoor() public view {
        assertEq(factory.vpammHook(), address(vpammDoor), "the factory holds the door");
        assertEq(vpammDoor.metaVifi(), address(metaVifi), "which admits this core");
        assertEq(address(_vpammKey().hooks), address(vpammDoor), "the vpAMM names it");
    }

    /// @notice The factory refuses a door whose address bits are not exactly the door's five.
    function test_factoryRefusesADoorWithTheWrongBits() public {
        address wrong = address(metaVifi.currency(id).ssammKey.hooks);
        uint160 expected = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
                | Hooks.BEFORE_DONATE_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        address beacon = address(_ssammBeaconFor(address(metaVifi)));
        address varqs = address(_varqBeaconFor(address(metaVifi)));
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Factory__HookPermissionsMismatch.selector, wrong, uint160(wrong) & Hooks.ALL_HOOK_MASK, expected
            )
        );
        new ViFiFactory(metaVifi, MAX_GAMMA, wrong, address(oracleGate), beacon, varqs);
    }

    /// @notice The factory refuses a zero door: the zero address carries none of the door's five bits.
    function test_factoryRefusesAZeroDoor() public {
        uint160 expected = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
                | Hooks.BEFORE_DONATE_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        address beacon = address(_ssammBeaconFor(address(metaVifi)));
        address varqs = address(_varqBeaconFor(address(metaVifi)));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Factory__HookPermissionsMismatch.selector, address(0), uint160(0), expected)
        );
        new ViFiFactory(metaVifi, MAX_GAMMA, address(0), address(oracleGate), beacon, varqs);
    }

    /// @notice A door built for the zero address, which its constructor takes, is refused by the factory.
    function test_factoryRefusesADoorBuiltForNoCore() public {
        (address mined, uint256 salt) =
            Deploy.minevpAMMHook(address(this), Addresses.POOL_MANAGER, address(0), hookSalt);
        hookSalt = salt + 1;
        vpAMMHook orphan = Deploy.getvpAMMHook(Addresses.POOL_MANAGER, address(0), bytes32(salt));
        assertEq(address(orphan), mined, "the orphan door deployed at the mined salt");
        assertEq(orphan.metaVifi(), address(0), "and admits no core");

        address beacon = address(_ssammBeaconFor(address(metaVifi)));
        address varqs = address(_varqBeaconFor(address(metaVifi)));
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Factory__vpAMMHookMetaVifiMismatch.selector, address(orphan), address(0), address(metaVifi)
            )
        );
        new ViFiFactory(metaVifi, MAX_GAMMA, address(orphan), address(oracleGate), beacon, varqs);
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

        address beacon = address(_ssammBeaconFor(address(metaVifi)));
        address varqs = address(_varqBeaconFor(address(metaVifi)));
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Factory__vpAMMHookMetaVifiMismatch.selector, address(foreign), otherCore, address(metaVifi)
            )
        );
        new ViFiFactory(metaVifi, MAX_GAMMA, address(foreign), address(oracleGate), beacon, varqs);
    }

    /// @notice `registerCurrency` refuses a vpAMM key that names no hook, or a door other than
    /// the factory's, even when every other field is right.
    function test_registerCurrencyRefusesAvpAMMKeyOffTheDoor() public {
        DataTypes.Currency memory c = metaVifi.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION * 1e12, _oR(metaVifi, id), PREMIUM, BUFFER);
        bytes32 other = keccak256("GHS");

        c.vpammKey.hooks = IHooks(address(0));
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        metaVifi.registerCurrency(other, c, g, THETA_MIN);

        c.vpammKey.hooks = IHooks(address(_deployvpAMMHookFor(metaVifi)));
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        metaVifi.registerCurrency(other, c, g, THETA_MIN);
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
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMSwap.selector, address(outsider))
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
        uint160 before = _bareSqrtPrice(bare);
        outsider.swap(bare, true, -1e15);
        assertLt(_bareSqrtPrice(bare), before, "the outsider's swap moved the hookless copy");
        outsider.donate(bare, 1e15, 1e15);
    }

    /// @notice No one can add tick liquidity to the vpAMM, so the hook's ledger is the pool's only depth.
    function test_outsiderAddLiquidityIsRefused() public {
        _fundOutsider(10e18);
        PoolKey memory key = _vpammKey();
        vm.expectRevert(
            _wrapped(
                IHooks.beforeAddLiquidity.selector,
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMLiquidity.selector, address(outsider))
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
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMDonation.selector, address(outsider))
            )
        );
        outsider.donate(key, 1e15, 1e15);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Outsiders cannot move the mark         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice `navL()` reads the vpAMM's price through `rho`, so the door's refusals are only
    /// worth what they keep off that read. Every pool operation an outsider can attempt on a
    /// currency's vpAMM key, including the swap taken as ERC-6909 claims that moves the price without
    /// moving any ERC-20 balance, leaves `navL()` and the price exactly where they were.
    /// @dev Production change this catches: any loosening of the door that lets a non-core sender
    /// reach the pool, which would let a swap of a few dollars reprice the vault's reported NAV.
    function test_outsiderPoolOperationsLeaveNavLUnchanged() public {
        _fundOutsider(1_000e18);
        PoolKey memory key = _vpammKey();
        uint256 navBefore = metaVifi.navL();
        uint160 priceBefore = _sqrtPrice(key);

        _tryOutsider(abi.encodeCall(outsider.swap, (key, true, -100e18)));
        _tryOutsider(abi.encodeCall(outsider.swap, (key, false, -100e18)));
        _tryOutsider(abi.encodeCall(outsider.swap, (key, true, 1e18)));
        _tryOutsider(abi.encodeCall(outsider.swapToClaims, (key, true, -100e18)));
        _tryOutsider(abi.encodeCall(outsider.swapToClaims, (key, false, -100e18)));
        _tryOutsider(abi.encodeCall(outsider.addLiquidity, (key, 1e18)));
        _tryOutsider(abi.encodeCall(outsider.donate, (key, 1e18, 1e18)));
        vm.expectRevert(
            _wrapped(
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMInitialize.selector, address(this))
            )
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(key, SQRT_PRICE_1_1);

        assertEq(_sqrtPrice(key), priceBefore, "no outsider operation moved the vpAMM price");
        assertEq(metaVifi.navL(), navBefore, "so navL() reads exactly what it read before");
    }

    /// @notice The swap half of the same property, over the size and both directions and both
    /// settlement routes.
    function test_fuzz_outsiderSwapLeavesNavLUnchanged(uint256 size, bool zeroForOne, bool toClaims) public {
        size = bound(size, 1, 1_000e18);
        _fundOutsider(2_000e18);
        PoolKey memory key = _vpammKey();
        uint256 navBefore = metaVifi.navL();

        bytes memory call = toClaims
            ? abi.encodeCall(outsider.swapToClaims, (key, zeroForOne, -int256(size)))
            : abi.encodeCall(outsider.swap, (key, zeroForOne, -int256(size)));
        _tryOutsider(call);

        assertEq(metaVifi.navL(), navBefore, "an outsider swap of any size leaves navL() unchanged");
    }

    /// @dev Runs one outsider call and requires that the door refused it: the outsider holds both
    /// legs, so a call that went through would be the door failing, not an unfunded call.
    function _tryOutsider(bytes memory call) internal {
        (bool ok,) = address(outsider).call(call);
        assertFalse(ok, "the door refused the outsider");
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
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMInitialize.selector, address(this))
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
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMInitialize.selector, address(this))
            )
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(next, SQRT_PRICE_1_1);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        bytes32 ghs = _admit(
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
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        PoolKey memory opened = metaVifi.currency(ghs).vpammKey;
        assertEq(PoolId.unwrap(opened.toId()), PoolId.unwrap(next.toId()), "the factory opened the predicted key");
        (uint256 openedXR,) = VpammReads.reserves(opened, metaVifi.currency(ghs).ftIsCurrency0);
        assertGt(openedXR, 0, "with genesis depth");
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
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMLiquidity.selector, address(outsider))
            )
        );
        outsider.addLiquidity(rival, 1e18);

        vm.expectRevert(
            _wrapped(
                IHooks.beforeSwap.selector,
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMSwap.selector, address(outsider))
            )
        );
        outsider.swap(rival, true, -1e15);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The core                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Genesis added the core's depth through the door, and expansion's and contraction's
    /// vpAMM legs pass it inside a swapper's lock, through the VARQ pool.
    function test_theCoreStillSwapsThroughTheDoor() public {
        PoolKey memory key = _vpammKey();
        (uint256 genesisXR,) = VpammReads.reserves(key, metaVifi.currency(id).ftIsCurrency0);
        assertGt(genesisXR, 0, "genesis added depth");

        // Both legs through the VARQ pool, inside the swapper's lock. The ssAMM hop of the
        // composed route is left out: the door is not on it.
        uint160 start = _sqrtPrice(key);
        fundUSDC(address(swapper), 1_000e6);
        uint256 ftHeld = swapper.expansion(id, 1_000e6, address(swapper));
        assertGt(ftHeld, 0, "expansion's vpAMM leg passed the door");
        uint160 afterExpansion = _sqrtPrice(key);
        assertTrue(afterExpansion != start, "and moved the vpAMM");

        uint256 usdcOut = swapper.contraction(id, ftHeld, alice);
        assertGt(usdcOut, 0, "contraction's vpAMM leg passed the door");
        assertTrue(_sqrtPrice(key) != afterExpansion, "and moved the vpAMM");
    }
}
