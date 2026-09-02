// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {FT} from "src/FT.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @dev A minting-free stand-in for a token whose decimals exceed WAD. Nothing in the POC
/// pairs one, which is exactly why the hook has to refuse it: `10 ** (18 - decimals)`
/// underflows for anything above 18, and a scale factor that panicked instead of naming
/// itself is the shape of the two decimal bugs this plan has already hit.
contract Token24 is ERC20 {
    constructor() ERC20("Twenty Four", "T24") {}

    function decimals() public pure override returns (uint8) {
        return 24;
    }
}

/// @dev The real caller path for `PoolManager.modifyLiquidity`: v4 admits it only inside a
/// lock, so reaching `beforeAddLiquidity` at all requires a contract that calls `unlock` and
/// mints from inside its own callback. `vm.prank` cannot produce this call.
/// @dev It settles what the mint owes, funded by tokens the test sends it, so the mint is a
/// COMPLETE one. A router that skipped settlement would die on v4's own `CurrencyNotSettled`
/// whether the hook refused the position or not, which would leave the refusal untested.
contract TickLiquidityRouter is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    error NotPoolManager();

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager pm) {
        poolManager = pm;
    }

    function mint(PoolKey calldata key, IPoolManager.ModifyLiquidityParams calldata params) external {
        poolManager.unlock(abi.encode(key, params));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (PoolKey memory key, IPoolManager.ModifyLiquidityParams memory params) =
            abi.decode(data, (PoolKey, IPoolManager.ModifyLiquidityParams));
        poolManager.modifyLiquidity(key, params, "");
        _settle(key.currency0);
        _settle(key.currency1);
        return "";
    }

    function _settle(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return;
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).transfer(address(poolManager), uint256(-owed));
        poolManager.settle();
    }
}

/// @dev A 6-dp leg that looks back at the hook from inside its own `decimals()` -- the one
/// moment `initializePool` is mid-flight, with one leg read and the other not. It reverts if
/// the hook already reports the pool as configured, so `initializePool` completing at all is
/// the assertion: no caller can observe a pool whose scale factors are half written.
/// @dev It can only READ. `IERC20Metadata.decimals()` is declared `view`, so solc emits
/// STATICCALL and a leg cannot mutate anything from in here. That bounds the defect to
/// observability -- but the ordering is still wrong, and the next external call added to this
/// function would not be bounded by anything.
contract ReentrantDecimalsProbe is ERC20 {
    error PoolReadableAsConfiguredMidInitialize(uint256 amplification);

    SSAMMHook internal immutable hook;
    PoolId internal armedId;
    bool internal armed;

    constructor(SSAMMHook hook_) ERC20("Probe Fiat", "pFIAT") {
        hook = hook_;
    }

    function arm(PoolId id) external {
        armedId = id;
        armed = true;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function decimals() public view override returns (uint8) {
        if (armed) {
            uint256 a = hook.amplification(armedId);
            if (a != 0) revert PoolReadableAsConfiguredMidInitialize(a);
        }
        return 6;
    }
}

/// @dev The adversary on the `unlockCallback` boundary. Calling the hook's callback from an
/// EOA proves little -- v4's own `ManagerLocked` refuses the settlement before the guard is
/// reached. This one takes the lock FIRST and then hands the hook a well-formed withdrawal
/// naming itself as the recipient, which is the state in which the hook's claims really are
/// spendable and the PoolManager check is the only thing left refusing it.
contract UnlockCallbackAttacker is IUnlockCallback {
    IPoolManager internal immutable poolManager;
    SSAMMHook internal immutable hook;

    constructor(IPoolManager pm, SSAMMHook hook_) {
        poolManager = pm;
        hook = hook_;
    }

    function steal(SSAMMHook.LiquidityCallback calldata payload) external {
        poolManager.unlock(abi.encode(payload));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        hook.unlockCallback(data);
        return "";
    }
}

/// @notice The ssAMM hook's permissions, its per-`PoolId` reserves and its `S_G` share
/// ledger (D21/D22/D30). Pricing is Task 3 and is not exercised here.
/// @dev A fork test because the hook is deployed against the RENTED PoolManager at
/// `Addresses.POOL_MANAGER` and holds its reserves inside it as ERC-6909 claims. Deploying
/// a local PoolManager would need a floating pragma (v4-core pins 0.8.26 exactly) and would
/// prove nothing the rented one does not.
/// @dev v4-core's `Currency` is aliased to `V4Currency` for the same collision `MetaVifi.sol`
/// and `ViFiFactory.sol` alias around.
contract SsammHookTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for V4Currency;

    SSAMMHook internal hook;
    FT internal ft;
    PoolKey internal key;
    PoolId internal id;
    bool internal ftIsCurrency0;

    // A^ss, registration-fixed per DESIGN-createCurrency.md D17.
    uint256 internal constant SSAMM_A = 100;

    uint24 internal constant SSAMM_FEE = 0;
    int24 internal constant TICK_SPACING = 60;

    // The balanced opening deposit. FT is 18 dp and the fiat leg 6 dp, so these are the
    // SAME quantity in WAD -- which is the whole point of the pair: any test that reads
    // 1_000e18 and 1_000e6 as different sizes has dropped the 1e12.
    uint256 internal constant FT_LEG = 1_000e18;
    uint256 internal constant FIAT_LEG = 1_000e6;

    // D at balanced reserves is exactly the sum of the two legs in WAD, for every A
    // (SsammMath.d's one closed form). Written as a literal rather than as
    // `2 * FT_LEG` so the expected share count is a number this test computed, not one
    // the contract's own arithmetic handed back.
    uint256 internal constant FIRST_DEPOSIT_SHARES = 2_000e18;

    uint256 internal constant Q192 = 1 << 192;

    function setUp() public override {
        super.setUp();

        hook = _deployHook();
        // This test contract stands in for ViFiFactory, exactly as `Factory.t.sol` lets `lp`
        // stand in for the float strategy: `initializePool` is the factory's call to make.
        hook.setFactory(address(this));

        // The real FT, not a mock: its 18 decimals are the left half of the decimal gap the
        // hook has to cross, and `core` is this test so the legs can be minted.
        ft = new FT("ViFi NGN", "vNGN", address(this));
        (key, ftIsCurrency0) = _poolKey(TICK_SPACING);
        id = key.toId();
        IPoolManager(Addresses.POOL_MANAGER).initialize(key, _parityPriceX96(ftIsCurrency0));
        hook.initializePool(key, SSAMM_A);

        ft.mint(lp, 100 * FT_LEG);
        fundCNGN(lp, 100 * FIAT_LEG);
        ft.mint(issuer, 100 * FT_LEG);
        fundCNGN(issuer, 100 * FIAT_LEG);
        _approveHook(lp);
        _approveHook(issuer);
    }

    /*  permissions  */

    /// @dev The hook's permissions are not a struct v4 reads -- they are the bottom 14 bits
    /// of its address, which is why deployment needs a mined CREATE2 salt (D28).
    function test_hookAddressEncodesItsPermissions() public view {
        uint160 flags =
            uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
        assertEq(uint160(address(hook)) & Hooks.ALL_HOOK_MASK, flags, "address bits are the permissions");
    }

    /// @dev `getHookPermissions` is the declared set and the address bits are the effective
    /// one. v4's own validator is what proves they agree; asserting the struct field by
    /// field would only restate the struct.
    function test_getHookPermissions_agreesWithTheAddressBits() public view {
        Hooks.validateHookPermissions(IHooks(address(hook)), hook.getHookPermissions());

        Hooks.Permissions memory p = hook.getHookPermissions();
        assertFalse(p.beforeInitialize, "beforeInitialize off");
        assertTrue(p.beforeAddLiquidity, "beforeAddLiquidity on, to refuse tick liquidity");
        assertTrue(p.beforeSwap, "beforeSwap on");
        assertTrue(p.beforeSwapReturnDelta, "beforeSwapReturnDelta on -- the custom curve");
    }

    /*  the factory binding  */

    /// @dev The hook's address is MINED, so a hook constructed with no address able to bind a
    /// factory cannot simply be redeployed over -- recovering means re-mining. Checked before
    /// the permission validation, so it fires at any address rather than only a mined one.
    function test_constructor_revertsOnAZeroDeployer() public {
        vm.expectRevert(SSAMMHook.ZeroDeployer.selector);
        new SSAMMHook(IPoolManager(Addresses.POOL_MANAGER), address(0));
    }

    /// @dev The reason `deployer` is a constructor argument rather than `msg.sender`. D28
    /// makes CREATE2 mining mandatory, and `forge script`'s `new X{salt: ...}` goes through
    /// the canonical deterministic-deployment proxy -- so the constructor's `msg.sender` is
    /// that proxy, not the operator. This deploys through the REAL proxy on the fork, which
    /// is what makes the test worth anything: `msg.sender` really is `0x4e59...` here, and
    /// under the old `deployer = msg.sender` the binding would have been stranded on a
    /// contract that can only CREATE2 and will never call `setFactory`.
    function test_setFactory_bindsTheNamedDeployerAfterACreate2ProxyDeploy() public {
        address operator = makeAddr("operator");
        bytes memory args = abi.encode(Addresses.POOL_MANAGER, operator);
        (address mined, bytes32 salt) =
            HookMiner.find(Addresses.CREATE2_PROXY, _flags(), type(SSAMMHook).creationCode, args);

        // The proxy's whole ABI: 32 bytes of salt, then the initcode. It returns the address.
        (bool ok, bytes memory ret) =
            Addresses.CREATE2_PROXY.call(abi.encodePacked(salt, type(SSAMMHook).creationCode, args));
        assertTrue(ok, "the canonical CREATE2 proxy deployed it");
        assertEq(address(uint160(bytes20(ret))), mined, "at the mined address");
        assertGt(mined.code.length, 0, "and there is really a contract there");

        SSAMMHook proxied = SSAMMHook(mined);
        assertEq(uint160(mined) & Hooks.ALL_HOOK_MASK, _flags(), "mined through the proxy, permissions intact");
        assertEq(proxied.deployer(), operator, "deployer is the named operator");
        assertTrue(proxied.deployer() != Addresses.CREATE2_PROXY, "and emphatically not the proxy that made it");

        // The constructor's actual msg.sender cannot bind anything.
        vm.prank(Addresses.CREATE2_PROXY);
        vm.expectRevert(SSAMMHook.NotDeployer.selector);
        proxied.setFactory(address(this));

        vm.prank(operator);
        proxied.setFactory(address(this));
        assertEq(proxied.factory(), address(this), "the named operator bound it");
    }

    /// @dev setUp bound the factory once; a second bind, even from the deployer, is refused.
    function test_setFactory_revertsIfAlreadyBound() public {
        vm.expectRevert(SSAMMHook.FactoryAlreadySet.selector);
        hook.setFactory(makeAddr("otherFactory"));
    }

    /// @dev Only the address that deployed the hook may bind the factory.
    function test_setFactory_revertsIfNotDeployer() public {
        SSAMMHook unbound = _deployHook();
        vm.prank(lp);
        vm.expectRevert(SSAMMHook.NotDeployer.selector);
        unbound.setFactory(address(this));
    }

    /// @dev Binding zero would leave `factory` indistinguishable from "never bound", which
    /// permanently disables `initializePool` -- and unlike a default, this address is
    /// operator-supplied.
    function test_setFactory_revertsOnZeroAddress() public {
        SSAMMHook unbound = _deployHook();
        vm.expectRevert(SSAMMHook.ZeroFactory.selector);
        unbound.setFactory(address(0));
    }

    /*  configuration  */

    /// @dev The leg addresses in a `PoolKey` are attacker-chosen if anyone may register one.
    /// A hostile leg puts a `transferFrom` this contract calls inside its own `unlock`, in
    /// v4's `sync -> settle` window -- so the gate is not about griefing the factory out of
    /// an `A` value, it is about who decides what this hook ever touches.
    function test_initializePool_revertsForAnyoneButTheFactory() public {
        (PoolKey memory other,) = _poolKey(1);
        vm.prank(lp);
        vm.expectRevert(SSAMMHook.NotFactory.selector);
        hook.initializePool(other, SSAMM_A);
    }

    /// @dev A key naming a different hook has a different `PoolId`, so configuring one would
    /// create a reserve bucket no swap of this hook's can ever reach. Refused rather than
    /// left to produce an orphan.
    function test_initializePool_revertsOnAKeyNamingAnotherHook() public {
        (PoolKey memory other,) = _poolKey(1);
        other.hooks = IHooks(address(0));
        vm.expectRevert(SSAMMHook.NotThisHook.selector);
        hook.initializePool(other, SSAMM_A);
    }

    function test_initializePool_recordsAmplificationPerPool() public view {
        assertEq(hook.amplification(id), SSAMM_A, "A^ss recorded against this PoolId");
        (uint256 r0, uint256 r1) = hook.reserves(id);
        assertEq(r0 + r1, 0, "opened empty -- addLiquidity funds it");
        assertEq(hook.totalShares(id), 0, "and with no shares outstanding");
    }

    /// @dev The pool must not be readable as configured while `initializePool` is still
    /// calling out to a leg. The probe is that leg: it reverts if it can see a nonzero
    /// amplification from inside its own `decimals()`, so a completed `initializePool` is the
    /// proof. The deposit afterwards is what keeps the test from being vacuous -- minting
    /// exactly `D` requires the probe's 6 decimals to have been read and applied, so the
    /// callback really did run inside the window.
    function test_initializePool_publishesNothingUntilBothLegsHaveBeenRead() public {
        ReentrantDecimalsProbe probe = new ReentrantDecimalsProbe(hook);
        (V4Currency c0, V4Currency c1) = address(probe) < address(ft)
            ? (V4Currency.wrap(address(probe)), V4Currency.wrap(address(ft)))
            : (V4Currency.wrap(address(ft)), V4Currency.wrap(address(probe)));
        PoolKey memory probeKey =
            PoolKey({currency0: c0, currency1: c1, fee: SSAMM_FEE, tickSpacing: TICK_SPACING, hooks: IHooks(hook)});
        PoolId probeId = probeKey.toId();
        probe.arm(probeId);

        hook.initializePool(probeKey, SSAMM_A);

        assertEq(hook.amplification(probeId), SSAMM_A, "configured, once and only after both legs were read");

        bool probeIsCurrency0 = V4Currency.unwrap(c0) == address(probe);
        probe.mint(lp, FIAT_LEG);
        vm.startPrank(lp);
        IERC20(address(probe)).approve(address(hook), FIAT_LEG);
        (uint256 a0, uint256 a1) = probeIsCurrency0 ? (FIAT_LEG, FT_LEG) : (FT_LEG, FIAT_LEG);
        uint256 minted = hook.addLiquidity(probeKey, a0, a1, lp);
        vm.stopPrank();

        assertEq(minted, FIRST_DEPOSIT_SHARES, "the probe's 6 decimals were read and applied");
    }

    function test_initializePool_revertsOnASecondCall() public {
        vm.expectRevert(SSAMMHook.PoolAlreadyConfigured.selector);
        hook.initializePool(key, SSAMM_A);
    }

    /// @dev A = 0 is refused rather than stored: `amplification == 0` is what marks a pool
    /// unconfigured, so storing it would leave the pool permanently unusable AND still
    /// re-initialisable, and SsammMath's `Ann - 1` underflows on it besides.
    function test_initializePool_revertsOnZeroAmplification() public {
        (PoolKey memory other,) = _poolKey(1);
        vm.expectRevert(SSAMMHook.ZeroAmplification.selector);
        hook.initializePool(other, 0);
    }

    function test_initializePool_revertsOnALegWiderThanWad() public {
        Token24 wide = new Token24();
        (V4Currency c0, V4Currency c1) = address(wide) < address(ft)
            ? (V4Currency.wrap(address(wide)), V4Currency.wrap(address(ft)))
            : (V4Currency.wrap(address(ft)), V4Currency.wrap(address(wide)));
        PoolKey memory wideKey =
            PoolKey({currency0: c0, currency1: c1, fee: SSAMM_FEE, tickSpacing: TICK_SPACING, hooks: IHooks(hook)});

        vm.expectRevert(abi.encodeWithSelector(SSAMMHook.UnsupportedDecimals.selector, address(wide), uint8(24)));
        hook.initializePool(wideKey, SSAMM_A);
    }

    /*  liquidity in  */

    /// @dev The first deposit mints `D`, which at balanced reserves is exactly the sum of
    /// the two legs in WAD. The number is asserted exactly, not as `> 0`: a ledger that
    /// minted a constant, or one that read the 6-dp leg as 1_000 rather than 1_000e18,
    /// passes every `> 0` assertion and fails this one.
    function test_addLiquidity_firstDepositMintsSharesAndTakesBothLegs() public {
        uint256 ftBefore = ft.balanceOf(lp);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(lp);

        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        vm.prank(lp);
        uint256 minted = hook.addLiquidity(key, a0, a1, lp);

        assertEq(minted, FIRST_DEPOSIT_SHARES, "shares == D == the balanced legs in WAD");
        assertEq(hook.totalShares(id), FIRST_DEPOSIT_SHARES, "and the whole supply is that deposit");
        assertEq(hook.shares(id, lp), FIRST_DEPOSIT_SHARES, "credited to the depositor");

        (uint256 r0, uint256 r1) = hook.reserves(id);
        assertEq(r0, a0, "reserve0 in TOKEN units");
        assertEq(r1, a1, "reserve1 in TOKEN units");

        assertEq(ftBefore - ft.balanceOf(lp), FT_LEG, "the FT leg left the depositor in full");
        assertEq(fiatBefore - IERC20(Addresses.CNGN).balanceOf(lp), FIAT_LEG, "and so did the fiat leg");

        // The reserves are ERC-6909 claims held by the hook inside the PoolManager, which is
        // what lets Task 3 pay a swap's output by burning them.
        assertEq(_claims(key.currency0), a0, "leg 0 custodied as a 6909 claim");
        assertEq(_claims(key.currency1), a1, "leg 1 custodied as a 6909 claim");
    }

    /// @dev Later deposits are pro-rata on `D`. Three balanced deposits with an exact
    /// expected share count each: double the pool, then half of it again.
    function test_addLiquidity_laterDepositsAreProRataOnD() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        vm.prank(issuer);
        uint256 second = hook.addLiquidity(key, a0, a1, issuer);
        assertEq(second, FIRST_DEPOSIT_SHARES, "an equal deposit doubles the supply");
        assertEq(hook.totalShares(id), 2 * FIRST_DEPOSIT_SHARES, "supply is the sum of the two");

        (uint256 h0, uint256 h1) = _legs(FT_LEG / 2, FIAT_LEG / 2);
        vm.prank(issuer);
        uint256 third = hook.addLiquidity(key, h0, h1, issuer);
        assertEq(third, FIRST_DEPOSIT_SHARES / 2, "half the pool's size mints half the first deposit");
        assertEq(
            hook.shares(id, issuer), FIRST_DEPOSIT_SHARES + FIRST_DEPOSIT_SHARES / 2, "the depositor's running total"
        );
        assertEq(hook.shares(id, lp), FIRST_DEPOSIT_SHARES, "and nobody else's balance moved");
    }

    /// @dev The discriminator between "pro-rata on D" and "pro-rata on the sum of the legs".
    /// Both deposits carry the same total value in WAD; the skewed one moves D less, so it
    /// must mint strictly fewer shares. A ledger that added the legs would mint the same.
    function test_addLiquidity_aSkewedDepositMintsFewerSharesThanABalancedOne() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 snapshot = vm.snapshotState();

        (uint256 b0, uint256 b1) = _legs(FT_LEG, FIAT_LEG);
        vm.prank(issuer);
        uint256 balanced = hook.addLiquidity(key, b0, b1, issuer);

        vm.revertToState(snapshot);

        // 1_200 + 800 in WAD, the same 2_000 total the balanced pair carries.
        (uint256 s0, uint256 s1) = _legs(1_200e18, 800e6);
        vm.prank(issuer);
        uint256 skewed = hook.addLiquidity(key, s0, s1, issuer);

        assertEq(balanced, FIRST_DEPOSIT_SHARES, "the balanced deposit is the reference");
        assertLt(skewed, balanced, "the same value, unbalanced, is worth strictly fewer shares");
    }

    /// @dev Which leg is currency0 is a property of this test's deployment nonces, so a
    /// scale factor applied to the wrong leg would pass every assertion above in one
    /// ordering and fail in the other. This re-runs the balanced deposit against a pool
    /// whose FT sorts the OTHER way, which is the discipline `Genesis.t.sol` already uses
    /// for the vpAMM's price and the reason that leg's inverted-pool bug was caught.
    function test_addLiquidity_isExactInEitherCurrencyOrder() public {
        FT mirror = _ftSortingOppositeTo(ftIsCurrency0);
        bool mirrorFtIsCurrency0 = address(mirror) < Addresses.CNGN;
        assertTrue(mirrorFtIsCurrency0 != ftIsCurrency0, "the mirror pool sorts the other way");

        (V4Currency c0, V4Currency c1) = mirrorFtIsCurrency0
            ? (V4Currency.wrap(address(mirror)), V4Currency.wrap(Addresses.CNGN))
            : (V4Currency.wrap(Addresses.CNGN), V4Currency.wrap(address(mirror)));
        PoolKey memory mirrorKey =
            PoolKey({currency0: c0, currency1: c1, fee: SSAMM_FEE, tickSpacing: TICK_SPACING, hooks: IHooks(hook)});
        IPoolManager(Addresses.POOL_MANAGER).initialize(mirrorKey, _parityPriceX96(mirrorFtIsCurrency0));
        hook.initializePool(mirrorKey, SSAMM_A);

        mirror.mint(lp, FT_LEG);
        vm.startPrank(lp);
        IERC20(address(mirror)).approve(address(hook), FT_LEG);
        (uint256 a0, uint256 a1) = mirrorFtIsCurrency0 ? (FT_LEG, FIAT_LEG) : (FIAT_LEG, FT_LEG);
        uint256 minted = hook.addLiquidity(mirrorKey, a0, a1, lp);
        vm.stopPrank();

        assertEq(minted, FIRST_DEPOSIT_SHARES, "the same balanced pair mints the same D either way up");
        (uint256 r0, uint256 r1) = hook.reserves(mirrorKey.toId());
        assertEq(r0, a0, "reserve0 is the leg that sorted first");
        assertEq(r1, a1, "and reserve1 the one that sorted second");
    }

    /// @dev `S_G` has to be able to reach the Issuer. `seedCurrency` (Task 5) pulls the
    /// Issuer's `W_F` into the factory and deposits it, so the factory is the payer and the
    /// Issuer must be the holder -- with no `to` the claim would strand on the factory, and
    /// the hook has no transfer and no admin move to rescue it with.
    function test_addLiquidity_creditsTheNamedRecipientNotThePayer() public {
        uint256 ftBefore = ft.balanceOf(lp);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(lp);

        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        vm.prank(lp);
        uint256 minted = hook.addLiquidity(key, a0, a1, issuer);

        assertEq(minted, FIRST_DEPOSIT_SHARES, "the same D is minted");
        assertEq(hook.shares(id, issuer), FIRST_DEPOSIT_SHARES, "credited to the named recipient");
        assertEq(hook.shares(id, lp), 0, "and not to the payer");
        assertEq(hook.totalShares(id), FIRST_DEPOSIT_SHARES, "supply is unaffected by who holds it");

        assertEq(ftBefore - ft.balanceOf(lp), FT_LEG, "the payer still paid the FT leg");
        assertEq(fiatBefore - IERC20(Addresses.CNGN).balanceOf(lp), FIAT_LEG, "and the fiat leg");
        assertEq(ft.balanceOf(issuer), 100 * FT_LEG, "the recipient paid nothing");
    }

    /// @dev Crediting the zero address would burn the claim on a deposit that really landed,
    /// with no way back -- there is no transfer on this ledger.
    function test_addLiquidity_revertsOnAZeroRecipient() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        vm.prank(lp);
        vm.expectRevert(SSAMMHook.ZeroShareRecipient.selector);
        hook.addLiquidity(key, a0, a1, address(0));
    }

    function test_addLiquidity_revertsOnAZeroLeg() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);

        vm.prank(lp);
        vm.expectRevert(SSAMMHook.NoLiquidityToAdd.selector);
        hook.addLiquidity(key, 0, a1, lp);

        vm.prank(lp);
        vm.expectRevert(SSAMMHook.NoLiquidityToAdd.selector);
        hook.addLiquidity(key, a0, 0, lp);
    }

    function test_addLiquidity_revertsOnAnUnconfiguredPool() public {
        (PoolKey memory other,) = _poolKey(1);
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);

        vm.prank(lp);
        vm.expectRevert(SSAMMHook.PoolNotConfigured.selector);
        hook.addLiquidity(other, a0, a1, lp);
    }

    /*  liquidity out  */

    /// @dev The balanced unwind: burning a fraction of the supply returns that fraction of
    /// BOTH reserves, in token units. Exact numbers -- half of a 1_000e18 / 1_000e6 pool is
    /// 500e18 and 500e6, and the 1e12 between them is where a conflated scale shows up.
    function test_removeLiquidity_returnsThePairProRata() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 ftBefore = ft.balanceOf(lp);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(lp);

        vm.prank(lp);
        (uint256 out0, uint256 out1) = hook.removeLiquidity(key, FIRST_DEPOSIT_SHARES / 2);

        (uint256 expected0, uint256 expected1) = _legs(FT_LEG / 2, FIAT_LEG / 2);
        assertEq(out0, expected0, "half of reserve0 came back");
        assertEq(out1, expected1, "half of reserve1 came back");

        assertEq(ft.balanceOf(lp) - ftBefore, FT_LEG / 2, "the FT leg reached the withdrawer");
        assertEq(IERC20(Addresses.CNGN).balanceOf(lp) - fiatBefore, FIAT_LEG / 2, "and so did the fiat leg");

        (uint256 r0, uint256 r1) = hook.reserves(id);
        assertEq(r0, expected0, "reserve0 halved");
        assertEq(r1, expected1, "reserve1 halved");
        assertEq(hook.totalShares(id), FIRST_DEPOSIT_SHARES / 2, "supply halved");
        assertEq(hook.shares(id, lp), FIRST_DEPOSIT_SHARES / 2, "and so did the holder's ledger row");

        assertEq(_claims(key.currency0), expected0, "the paid-out claim was burnt");
        assertEq(_claims(key.currency1), expected1, "on both legs");
    }

    function test_removeLiquidity_revertsOnMoreSharesThanHeld() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        vm.prank(issuer);
        vm.expectRevert(SSAMMHook.InsufficientShares.selector);
        hook.removeLiquidity(key, 1);

        vm.prank(lp);
        vm.expectRevert(SSAMMHook.InsufficientShares.selector);
        hook.removeLiquidity(key, FIRST_DEPOSIT_SHARES + 1);

        vm.prank(lp);
        vm.expectRevert(SSAMMHook.InsufficientShares.selector);
        hook.removeLiquidity(key, 0);
    }

    /*  the ledger is keyed by pool AND account (D30)  */

    /// @dev One hook serves every currency, so a ledger keyed by account alone -- or
    /// reserves kept in a single pair of slots -- passes every single-pool test above and
    /// pays the second pool's depositor out of the first pool's money.
    function test_theLedgerIsKeyedByPoolAndAccount() public {
        (PoolKey memory second, bool secondFtIsCurrency0) = _poolKey(1);
        IPoolManager(Addresses.POOL_MANAGER).initialize(second, _parityPriceX96(secondFtIsCurrency0));
        hook.initializePool(second, SSAMM_A);
        PoolId secondId = second.toId();

        _deposit(lp, FT_LEG, FIAT_LEG);

        (uint256 a0, uint256 a1) = _legs(FT_LEG / 4, FIAT_LEG / 4);
        vm.prank(issuer);
        hook.addLiquidity(second, a0, a1, issuer);

        assertEq(hook.shares(id, lp), FIRST_DEPOSIT_SHARES, "pool 1 belongs to lp");
        assertEq(hook.shares(id, issuer), 0, "and not to the second pool's depositor");
        assertEq(hook.shares(secondId, issuer), FIRST_DEPOSIT_SHARES / 4, "pool 2 belongs to issuer");
        assertEq(hook.shares(secondId, lp), 0, "and not to the first pool's depositor");

        (uint256 r0, uint256 r1) = hook.reserves(id);
        (uint256 s0, uint256 s1) = hook.reserves(secondId);
        assertEq(r0 + r1, FT_LEG + FIAT_LEG, "pool 1's reserves are its own");
        assertEq(s0 + s1, FT_LEG / 4 + FIAT_LEG / 4, "and pool 2's are its own");
    }

    /*  the guards  */

    /// @dev The pool has no tick liquidity at all -- the hook prices against its own
    /// reserves -- so a position minted into it would be silently unpriceable. Driven
    /// through the real `unlock` -> `modifyLiquidity` path, and the expected revert names
    /// the inner selector, so an unrelated failure inside v4 cannot satisfy it.
    function test_modifyLiquidityThroughThePoolManager_reverts() public {
        TickLiquidityRouter router = new TickLiquidityRouter(IPoolManager(Addresses.POOL_MANAGER));
        // Funded, so the mint the hook is refusing is one that would otherwise complete.
        ft.mint(address(router), FT_LEG);
        fundCNGN(address(router), FIAT_LEG);
        IPoolManager.ModifyLiquidityParams memory params = IPoolManager.ModifyLiquidityParams({
            tickLower: -TICK_SPACING, tickUpper: TICK_SPACING, liquidityDelta: 1e18, salt: bytes32(0)
        });

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(hook),
                IHooks.beforeAddLiquidity.selector,
                abi.encodeWithSelector(SSAMMHook.TickLiquidityUnsupported.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        router.mint(key, params);
    }

    /// @dev Every callback is the PoolManager's to make. The pairing is the point: the same
    /// call reverts `NotPoolManager` for anyone else and `TickLiquidityUnsupported` for the
    /// PoolManager, so a guard that had been deleted would show up as the wrong reason
    /// rather than as a still-green test.
    function test_callbacks_revertForAnyoneButThePoolManager() public {
        IPoolManager.ModifyLiquidityParams memory params = IPoolManager.ModifyLiquidityParams({
            tickLower: -TICK_SPACING, tickUpper: TICK_SPACING, liquidityDelta: 1e18, salt: bytes32(0)
        });

        vm.expectRevert(SSAMMHook.NotPoolManager.selector);
        hook.beforeAddLiquidity(address(this), key, params, "");

        vm.prank(Addresses.POOL_MANAGER);
        vm.expectRevert(SSAMMHook.TickLiquidityUnsupported.selector);
        hook.beforeAddLiquidity(address(this), key, params, "");

        IPoolManager.SwapParams memory swap =
            IPoolManager.SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0});
        vm.expectRevert(SSAMMHook.NotPoolManager.selector);
        hook.beforeSwap(address(this), key, swap, "");
    }

    /// @dev `unlockCallback` is where the reserves are actually moved, so it is the callback
    /// with something to steal: the payload below is a well-formed withdrawal that pays the
    /// caller out of the hook's claims. The guard is the only thing refusing it.
    function test_unlockCallback_refusesAWithdrawalPayloadFromAnyoneButThePoolManager() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);

        UnlockCallbackAttacker attacker = new UnlockCallbackAttacker(IPoolManager(Addresses.POOL_MANAGER), hook);
        SSAMMHook.LiquidityCallback memory payload =
            SSAMMHook.LiquidityCallback({key: key, payer: address(attacker), amount0: a0, amount1: a1, isAdd: false});

        // The attacker holds the lock, so the reserves really are spendable here and the
        // payload really would settle: burn the hook's claims, take the pair, net to zero
        // deltas. `NotPoolManager` is what stands between it and the whole pool.
        vm.expectRevert(SSAMMHook.NotPoolManager.selector);
        attacker.steal(payload);

        assertEq(ft.balanceOf(address(attacker)), 0, "no FT left the hook");
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(attacker)), 0, "and no fiat did either");
        (uint256 r0, uint256 r1) = hook.reserves(id);
        assertEq(r0, a0, "reserve0 untouched");
        assertEq(r1, a1, "reserve1 untouched");
    }

    /// @dev The eight callbacks whose permission bits are off. v4 never calls them, but the
    /// functions are external and anyone can, so they name themselves rather than returning
    /// a selector that would tell v4 an unimplemented hook had approved something.
    function test_unpermittedCallbacks_revertAsUnimplemented() public {
        IPoolManager.ModifyLiquidityParams memory params = IPoolManager.ModifyLiquidityParams({
            tickLower: -TICK_SPACING, tickUpper: TICK_SPACING, liquidityDelta: 1e18, salt: bytes32(0)
        });
        IPoolManager.SwapParams memory swap =
            IPoolManager.SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0});
        BalanceDelta zero = BalanceDelta.wrap(0);

        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.beforeInitialize(address(this), key, 0);
        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.afterInitialize(address(this), key, 0, 0);
        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.afterAddLiquidity(address(this), key, params, zero, zero, "");
        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.beforeRemoveLiquidity(address(this), key, params, "");
        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.afterRemoveLiquidity(address(this), key, params, zero, zero, "");
        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.afterSwap(address(this), key, swap, zero, "");
        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.beforeDonate(address(this), key, 0, 0, "");
        vm.expectRevert(SSAMMHook.HookNotImplemented.selector);
        hook.afterDonate(address(this), key, 0, 0, "");
    }

    /*  helpers  */

    /// @dev A freshly mined and deployed hook, with no factory bound. `HookMiner.find` skips
    /// addresses that already carry code, so a second call returns a different salt rather
    /// than colliding with the fixture's hook.
    function _deployHook() internal returns (SSAMMHook fresh) {
        bytes memory args = abi.encode(Addresses.POOL_MANAGER, address(this));
        (address mined, bytes32 salt) = HookMiner.find(address(this), _flags(), type(SSAMMHook).creationCode, args);
        fresh = new SSAMMHook{salt: salt}(IPoolManager(Addresses.POOL_MANAGER), address(this));
        assertEq(address(fresh), mined, "the hook deployed at the mined salt");
    }

    function _flags() internal pure returns (uint160) {
        return uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
    }

    /// @dev v4 requires currency0 < currency1 by address, and FT is CREATEd at a
    /// nonce-dependent address, so which leg sorts first is discovered, never assumed --
    /// the same discipline `ViFiFactory._openVpamm` uses on the other pool.
    function _poolKey(int24 tickSpacing) internal view returns (PoolKey memory k, bool ftFirst) {
        address fiat = Addresses.CNGN;
        (V4Currency c0, V4Currency c1) = address(ft) < fiat
            ? (V4Currency.wrap(address(ft)), V4Currency.wrap(fiat))
            : (V4Currency.wrap(fiat), V4Currency.wrap(address(ft)));
        ftFirst = V4Currency.unwrap(c0) == address(ft);
        k = PoolKey({currency0: c0, currency1: c1, fee: SSAMM_FEE, tickSpacing: tickSpacing, hooks: IHooks(hook)});
    }

    /// @dev A quantity given as (FT, fiat) mapped onto v4's currency order.
    function _legs(uint256 ftAmount, uint256 fiatAmount) internal view returns (uint256 a0, uint256 a1) {
        return ftIsCurrency0 ? (ftAmount, fiatAmount) : (fiatAmount, ftAmount);
    }

    /// @dev The pool's opening price. v4 encodes amount1/amount0 in RAW units, so parity
    /// between an 18-dp and a 6-dp leg is 1e-12 or 1e12, never 1. Nothing in this task reads
    /// slot0 -- the hook prices against its own reserves -- but the pool has to be opened at
    /// a price that is not a lie about the pair.
    function _parityPriceX96(bool ftFirst) internal pure returns (uint160) {
        uint256 ratioX192 = ftFirst ? Math.mulDiv(1e6, Q192, 1e18) : Math.mulDiv(1e18, Q192, 1e6);
        return uint160(Math.sqrt(ratioX192));
    }

    function _approveHook(address who) internal {
        vm.startPrank(who);
        IERC20(address(ft)).approve(address(hook), type(uint256).max);
        IERC20(Addresses.CNGN).approve(address(hook), type(uint256).max);
        vm.stopPrank();
    }

    /// @dev A second FT that sorts against cNGN the opposite way to the fixture's. Deploying
    /// until the nonce lands one is how `Genesis.t.sol` reaches the ordering its own fixture
    /// did not take; there is no other way to choose a CREATE address.
    function _ftSortingOppositeTo(bool ftFirst) internal returns (FT mirror) {
        for (uint256 i = 0; i < 64; i++) {
            mirror = new FT("Mirror NGN", "mNGN", address(this));
            if ((address(mirror) < Addresses.CNGN) != ftFirst) return mirror;
        }
        revert("no FT address sorted the other way in 64 deployments");
    }

    function _deposit(address who, uint256 ftAmount, uint256 fiatAmount) internal returns (uint256 minted) {
        (uint256 a0, uint256 a1) = _legs(ftAmount, fiatAmount);
        vm.prank(who);
        minted = hook.addLiquidity(key, a0, a1, who);
    }

    /// @dev The hook's ERC-6909 claim balance inside the PoolManager -- where the reserves
    /// actually sit.
    function _claims(V4Currency currency) internal view returns (uint256) {
        return IPoolManager(Addresses.POOL_MANAGER).balanceOf(address(hook), currency.toId());
    }
}
