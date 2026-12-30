// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {FT} from "src/tokens/FT.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {Errors} from "src/utils/Errors.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {BaseCustomCurve} from "@uniswap-hooks/src/base/BaseCustomCurve.sol";
import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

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

    function modify(PoolKey calldata key, ModifyLiquidityParams calldata params) external {
        poolManager.unlock(abi.encode(key, params));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (PoolKey memory key, ModifyLiquidityParams memory params) = abi.decode(data, (PoolKey, ModifyLiquidityParams));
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

/// @dev The real caller path for a swap, and the counterpart to `TickLiquidityRouter`: v4
/// admits `swap` only inside a lock, and it is the SWAPPER's deltas -- not the hook's -- that
/// have to be resolved once the hook has priced the trade.
/// @dev It pays what it owes out of tokens the test sends it and takes what it is owed as real
/// ERC-20s, never as claims, so its own token balances are exactly what a swapper paid and
/// received. A router that left a delta open would die on v4's `CurrencyNotSettled` whatever
/// the hook returned, which would leave the pricing untested.
contract ssAMMSwapRouter is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    error NotPoolManager();

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager pm) {
        poolManager = pm;
    }

    function swap(PoolKey calldata key, SwapParams calldata params) external returns (BalanceDelta) {
        return abi.decode(poolManager.unlock(abi.encode(key, params)), (BalanceDelta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (PoolKey memory key, SwapParams memory params) = abi.decode(data, (PoolKey, SwapParams));
        BalanceDelta delta = poolManager.swap(key, params, "");
        _resolve(key.currency0);
        _resolve(key.currency1);
        return abi.encode(delta);
    }

    function _resolve(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed < 0) {
            poolManager.sync(leg);
            IERC20(V4Currency.unwrap(leg)).transfer(address(poolManager), uint256(-owed));
            poolManager.settle();
        } else if (owed > 0) {
            poolManager.take(leg, address(this), uint256(owed));
        }
    }
}

/// @dev A 6-dp leg that looks back at the hook from inside its own `decimals()` -- the one
/// moment `_beforeInitialize` is mid-flight, with one leg read and the other not. It reverts if
/// the hook already reports a frozen scale or a bound key, so `_beforeInitialize` completing at
/// all is the assertion: no caller can observe a pool whose configuration is half written.
/// @dev It can only READ. `IERC20Metadata.decimals()` is declared `view`, so solc emits
/// STATICCALL and a leg cannot mutate anything from in here. That bounds the defect to
/// observability -- but the ordering is still wrong, and the next external call added to that
/// function would not be bounded by anything.
contract ReentrantDecimalsProbe is ERC20 {
    error HookReadableAsConfiguredMidInitialize(uint256 scale0, uint256 scale1, address boundHook);

    ssAMMHook internal immutable hook;
    bool internal armed;

    constructor(ssAMMHook hook_) ERC20("Probe Fiat", "pFIAT") {
        hook = hook_;
    }

    function arm() external {
        armed = true;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function decimals() public view override returns (uint8) {
        if (armed) {
            (uint256 s0, uint256 s1) = hook.wadScales();
            address bound = address(hook.poolKey().hooks);
            if (s0 != 0 || s1 != 0 || bound != address(0)) {
                revert HookReadableAsConfiguredMidInitialize(s0, s1, bound);
            }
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
    ssAMMHook internal immutable hook;

    constructor(IPoolManager pm, ssAMMHook hook_) {
        poolManager = pm;
        hook = hook_;
    }

    function steal(BaseCustomCurve.CallbackDataCustom calldata payload) external {
        poolManager.unlock(abi.encode(payload));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        hook.unlockCallback(data);
        return "";
    }
}

/// @notice The ssAMM hook, built on OpenZeppelin's `BaseCustomCurve`: its permissions,
/// its one-shot pool binding, its reserve ledger, its `S_G` share ledger and its curve.
/// @dev A fork test because the hook is deployed against the RENTED PoolManager at
/// `Addresses.POOL_MANAGER` and holds its reserves inside it as ERC-6909 claims. Deploying
/// a local PoolManager would need a floating pragma (v4-core pins 0.8.26 exactly) and would
/// prove nothing the rented one does not.
/// @dev ONE hook serves ONE pool, so every test needing a second pool mines a second hook
/// through `_deployHookFor`.
/// @dev v4-core's `Currency` is aliased to `V4Currency` for the same collision `MetaVifi.sol`
/// and `ViFiFactory.sol` alias around.
contract ssAMMHookTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for V4Currency;

    /// @dev EVERY HOOK IN THIS SUITE IS DRIVEN WITHOUT A CORE, so each one is bound to the
    /// fixture's stand-in currency as its pool is opened. The hook asks the core for the rent accumulator on
    /// every share change (`ssAMMHook.rentDebtOf`) and refuses while it has no currency; the
    /// stand-in answers zero, which is the truth for a pool with no fee history.
    function _open(PoolKey memory poolKey_, uint160 sqrtPriceX96) internal {
        IPoolManager(Addresses.POOL_MANAGER).initialize(poolKey_, sqrtPriceX96);
        _bindToRentStub(ssAMMHook(address(poolKey_.hooks)));
    }

    ssAMMHook internal hook;
    FT internal ft;
    PoolKey internal key;
    PoolId internal id;
    bool internal ftIsCurrency0;

    // A^ss, registration-fixed at construction.
    uint256 internal constant SSAMM_A = 100;

    uint24 internal constant SSAMM_FEE = 0;
    int24 internal constant TICK_SPACING = 60;

    // The balanced opening deposit. FT is 18 dp and the fiat leg 6 dp, so these are the
    // SAME quantity in WAD -- which is the whole point of the pair: any test that reads
    // 1_000e18 and 1_000e6 as different sizes has dropped the 1e12.
    uint256 internal constant FT_LEG = 1_000e18;
    uint256 internal constant FIAT_LEG = 1_000e6;

    // Half an FT leg that, deposited twice, carries the reserve past int128 (which v4 cannot pay) and stays inside
    // uint128. One deposit leg cannot pass int128 itself. The 2^100 margin keeps the payout leg above int128 after
    // the locked row's share is taken off.
    uint256 internal constant OVERSIZE_HALF_FT_LEG = 2 ** 126 + 2 ** 100;

    // D at balanced reserves is exactly the sum of the two legs in WAD, for every A
    // (ssAMMMath.d's one closed form). Written as a literal rather than as
    // `2 * FT_LEG` so the expected share count is a number this test computed, not one
    // the contract's own arithmetic handed back.
    uint256 internal constant FIRST_DEPOSIT_SHARES = 2_000e18;

    uint256 internal constant Q192 = 1 << 192;

    // As bytes rather than the symbols, so the tests pin the errors' signatures.
    bytes4 internal constant FAILED_CALL = bytes4(keccak256("FailedCall()"));

    // A tenth of the balanced pool, and the two legs of it are the same size in WAD. Big
    // enough that a wrong curve shows in the output: 1:1 would return 100 of the other leg,
    // the stableswap 99.949776, and constant product 90.909090.
    uint256 internal constant SWAP_IN_FT = 100e18;
    uint256 internal constant SWAP_IN_FIAT = 100e6;

    // What the curve owes for that trade out of a balanced 1_000/1_000 pool, at A = 100 and
    // at A = 10. Independently derived: `test/differential/ssamm_math.py` root-finds the
    // invariant itself at 60 digits rather than replaying ssAMMMath's Newton recurrence, so
    // these are an oracle rather than a restatement of the library under test.
    uint256 internal constant SWAP_OUT_WAD = 99_949776770075445966; // floor of `...5966.933`
    uint256 internal constant SWAP_OUT_FIAT = 99_949776; // the same number floored to 6 dp
    uint256 internal constant SWAP_OUT_FIAT_LOW_A = 99_521771; // A = 10: a steeper curve

    // The mirror of it, from the same reference: buying exactly 100 of the other leg out of
    // the same pool costs `100050274233535744750.184` wei, which is MORE than the 100 that
    // 1:1 would charge -- and the pool charges the CEIL of it, because the residue on a leg
    // it is owed stays with the pool. `SWAP_OUT_WAD` above is the same reference floored for
    // the same reason on a leg the pool PAYS: the exact output is `...5966.933`.
    uint256 internal constant EXACT_OUT_COST_FT = 100_050274233535744751;

    // A^ss for the second hook of the per-hook amplification test.
    uint256 internal constant SSAMM_A_LOW = 10;

    // The smallest exact-input FT trade against the balanced pool for which `ssAMMMath.y`
    // floors the output leg to exactly ZERO. Solved by bisection against a replica of the
    // library's own integer recurrence: at `newInWad = 2236067977497079393263140049051`
    // (~sqrt(5)e30, which is `sqrt(D^3 / 4A^ss n^n)`) `y` returns 0, and one wei below it
    // returns 1. Comfortably inside `MAX_SWAP_AMOUNT`, so nothing above refuses it first.
    uint256 internal constant ZERO_FLOOR_INPUT_FT = 2_236067977497079393263140049051;

    function setUp() public override {
        super.setUp();

        hook = _deployHookFor(SSAMM_A);

        // The real FT, not a mock: its 18 decimals are the left half of the decimal gap the
        // hook has to cross, and `metaVifi` is this test so the legs can be minted.
        ft = new FT("FT-NGN", "NGNV", address(this));
        (key, ftIsCurrency0) = _keyFor(hook, address(ft), Addresses.CNGN, TICK_SPACING);
        id = key.toId();
        // The hook binds itself here, through its own `beforeInitialize`. There is no separate
        // registration call any more -- that is what makes the pool key and the hook one thing.
        _open(key, _parityPriceX96(ftIsCurrency0));

        ft.mint(lp, 100 * FT_LEG);
        fundCNGN(lp, 100 * FIAT_LEG);
        ft.mint(issuer, 100 * FT_LEG);
        fundCNGN(issuer, 100 * FIAT_LEG);
        _approve(hook, lp, address(ft));
        _approve(hook, issuer, address(ft));
    }

    /*  permissions  */

    /// @dev The hook's permissions are not a struct v4 reads -- they are the bottom 14 bits
    /// of its address, which is why deployment needs a mined CREATE2 salt. Five bits
    /// now rather than three: `BaseCustomCurve` also takes `beforeInitialize` (to bind the
    /// pool) and `beforeRemoveLiquidity` (to refuse a tick position on the way out too).
    function test_hookAddressEncodesItsPermissions() public view {
        assertEq(uint160(address(hook)) & Hooks.ALL_HOOK_MASK, _ssammHookFlags(), "address bits are the permissions");
    }

    /// @dev `getHookPermissions` is the declared set and the address bits are the effective
    /// one. v4's own validator is what proves they agree; asserting the struct field by
    /// field would only restate the struct.
    function test_getHookPermissions_agreesWithTheAddressBits() public view {
        Hooks.validateHookPermissions(IHooks(address(hook)), hook.getHookPermissions());

        Hooks.Permissions memory p = hook.getHookPermissions();
        assertTrue(p.beforeInitialize, "beforeInitialize on -- the pool binds itself");
        assertTrue(p.beforeAddLiquidity, "beforeAddLiquidity on, to refuse tick liquidity");
        assertTrue(p.beforeRemoveLiquidity, "and beforeRemoveLiquidity for the same reason");
        assertTrue(p.beforeSwap, "beforeSwap on");
        assertTrue(p.beforeSwapReturnDelta, "beforeSwapReturnDelta on -- the custom curve");
        assertFalse(p.afterSwap, "and nothing after anything");
    }

    /*  construction  */

    /// @dev The proxy's constructor runs initialize, so a zero amplification is refused where the hook is
    /// deployed. Zero would underflow `ssAMMMath`'s own `Ann - 1` besides.
    function test_initialize_revertsOnZeroAmplification() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        (, uint256 salt) = Deploy.minessAMMHook(beacon, 0, SSAMM_TAU, 0);
        bytes memory config = abi.encode(uint256(0), SSAMM_TAU);

        vm.expectRevert(Errors.ssAMM__ZeroAmplification.selector);
        beacon.deploy(bytes32(salt), config);
    }

    /// @dev Both parameters are kept in 64 bits, so a larger value is refused rather than truncated.
    function test_initialize_revertsOnAValueAboveUint64() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        uint256 tooLarge = uint256(type(uint64).max) + 1;

        (, uint256 salt) = Deploy.minessAMMHook(beacon, tooLarge, SSAMM_TAU, 0);
        bytes memory config = abi.encode(tooLarge, SSAMM_TAU);
        vm.expectRevert(abi.encodeWithSelector(FAILED_CALL));
        beacon.deploy(bytes32(salt), config);

        (, salt) = Deploy.minessAMMHook(beacon, SSAMM_A, tooLarge, 0);
        config = abi.encode(SSAMM_A, tooLarge);
        vm.expectRevert(abi.encodeWithSelector(FAILED_CALL));
        beacon.deploy(bytes32(salt), config);
    }

    /// @dev A config too short for the two parameters reverts in the decoder, a call to another function of the hook
    /// included, and no proxy is left behind.
    function test_initialize_revertsOnAShortConfig() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        bytes[3] memory configs =
            [bytes(""), abi.encode(SSAMM_A), abi.encodeCall(ssAMMHook.bindCurrency, (STUB_CURRENCY_ID))];
        for (uint256 i = 0; i < configs.length; i++) {
            // The mine hashes this config's proxy, so it takes the config as it is.
            (address candidate, uint256 salt) = _mineConfig(beacon, configs[i]);
            vm.expectRevert(abi.encodeWithSelector(FAILED_CALL));
            beacon.deploy(bytes32(salt), configs[i]);
            assertEq(candidate.code.length, 0, "no hook was left behind");
        }
    }

    /// @dev Bytes past the two parameters are not read: such a config gives another proxy with the same
    /// parameters.
    function test_initialize_readsOnlyTheTwoParameters() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        bytes memory config = abi.encode(SSAMM_A, SSAMM_TAU, uint256(1));
        (, uint256 salt) = _mineConfig(beacon, config);

        ssAMMHook longer = ssAMMHook(beacon.deploy(bytes32(salt), config));

        assertEq(longer.amplification(), SSAMM_A, "amplification");
        assertEq(longer.commitmentLock(), SSAMM_TAU, "lock");
        assertEq(longer.currencyId(), bytes32(0), "bound to no currency");
    }

    /// @dev initialize runs once, inside the proxy's constructor. No call can run it again on the proxy, and the
    /// logic contract itself can never be initialized.
    function test_initialize_runsOnceOnAProxyAndNeverOnTheLogic() public {
        bytes memory config = abi.encode(uint256(7), uint256(2 days));
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        address logic = beacon.implementation();

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        hook.initialize(config);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        ssAMMHook(logic).initialize(config);

        assertEq(hook.amplification(), SSAMM_A, "the proxy keeps its amplification");
        assertEq(hook.commitmentLock(), SSAMM_TAU, "and its lock");
        assertEq(ssAMMHook(logic).amplification(), 0, "the logic was never set up");
    }

    /// @dev A proxy answers upgradeId with its logic's address, which is how it is told apart from the logic, and
    /// reads the core from the logic's code.
    function test_proxy_runsTheBeaconsLogicForTheBeaconsCore() public view {
        HookBeacon beacon = HookBeacon(address(ssammBeacons[address(rentStub)]));
        (DataTypes.UpgradeKind kind, address core, address logic) = hook.upgradeId();

        assertEq(uint256(kind), uint256(DataTypes.UpgradeKind.ssAMMHook), "the ssAMM's kind");
        assertEq(core, address(rentStub), "the core");
        assertEq(logic, beacon.implementation(), "the beacon's logic");
        assertEq(hook.metaVifi(), address(rentStub), "metaVifi is that core, bound or not");
        assertTrue(beacon.isProxy(address(hook)), "the beacon lists it");
    }

    /// @dev The permission bits live in the address, so logic deployed at an unmined one is refused at
    /// construction rather than by never being called. `BaseHook`'s constructor is what enforces it.
    function test_constructor_revertsAtAnUnminedAddress() public {
        // Plain CREATE, so the address is this contract's next nonce -- read rather than
        // guessed, since setUp has already deployed an FT from here.
        address unmined = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        assertTrue(uint160(unmined) & Hooks.ALL_HOOK_MASK != _ssammHookFlags(), "the next nonce is not a mined address");

        vm.expectRevert(abi.encodeWithSelector(Hooks.HookAddressNotValid.selector, unmined));
        new ssAMMHook(address(rentStub));
    }

    /// @dev The broadcast route genesis runs: mine against the canonical deterministic-deployment proxy, then
    /// deploy through the REAL proxy on the fork, so the address the miner predicted for that deployer is the
    /// address the chain produces.
    function test_ssammLogicViaProxy_deploysAtTheMinedAddress() public {
        (address mined, uint256 salt) = Deploy.minessAMMLogic(Addresses.CREATE2_PROXY, address(rentStub), 0);
        assertEq(address(Deploy.ssammLogicViaProxy(address(rentStub), bytes32(salt))), mined, "at the mined address");
        assertEq(uint160(mined) & Hooks.ALL_HOOK_MASK, _ssammHookFlags(), "mined through the proxy, permissions intact");
        (, address core, address logic) = ssAMMHook(mined).upgradeId();
        assertEq(core, address(rentStub), "built for the core it was mined for");
        assertEq(logic, mined, "and it is its own logic");
    }

    /// @dev Anyone may ask the beacon for the same proxy first. It is the same proxy, so the mine finds it again
    /// and the deploy returns it, however many another caller has made.
    function test_ssammHook_reusesProxiesAnotherCallerDeployedFirst() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        bytes memory config = abi.encode(SSAMM_A, SSAMM_TAU);
        uint256 start = Deploy.hookStartSalt("FRONTRUN");
        (address first, uint256 firstSalt) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, start);

        uint256 salt = start;
        for (uint256 i = 0; i < 50; i++) {
            (, salt) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, salt);
            vm.prank(makeAddr("front runner"));
            beacon.deploy(bytes32(salt), config);
            salt++;
        }

        (address again, uint256 againSalt) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, start);
        assertEq(again, first, "the first of them serves");
        assertEq(againSalt, firstSalt, "at the same salt");
        assertEq(
            address(Deploy.ssammHook(beacon, SSAMM_A, SSAMM_TAU, bytes32(firstSalt))), first, "same address, no revert"
        );
    }

    /// @dev A hook serves one pool, so a proxy a currency has bound cannot serve another: the mine skips it and
    /// the deploy refuses its salt.
    function test_ssammHook_refusesAProxyThatIsBound() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        (address mined, uint256 salt) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, 0);
        Deploy.ssammHook(beacon, SSAMM_A, SSAMM_TAU, bytes32(salt));
        (PoolKey memory rivalKey,) = _keyFor(ssAMMHook(mined), address(ft), Addresses.CNGN, TICK_SPACING);
        _open(rivalKey, _parityPriceX96(ftIsCurrency0));

        (, uint256 next) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, 0);
        assertGt(next, salt, "the bound proxy is skipped");

        vm.expectRevert(bytes("hook already bound"));
        Deploy.ssammHook(beacon, SSAMM_A, SSAMM_TAU, bytes32(salt));
    }

    /// @dev Two currencies with the same parameters start their mines apart, so they get proxies of their own.
    function test_hookStartSalt_keepsCurrenciesWithEqualParametersApart() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        (address ngn,) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, Deploy.hookStartSalt("NGN"));
        (address ars,) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, Deploy.hookStartSalt("ARS"));
        assertTrue(ngn != ars, "two proxies");

        // A VARQ proxy has no parameters, so the start alone keeps two currencies apart. Its logic also reads the
        // core's USDC.
        vm.mockCall(address(rentStub), abi.encodeWithSignature("usdc()"), abi.encode(Addresses.USDC));
        HookBeacon varqs = _varqBeaconFor(address(rentStub));
        (address ngnVarq,) = Deploy.mineVARQHook(varqs, Deploy.hookStartSalt("NGN"));
        (address arsVarq,) = Deploy.mineVARQHook(varqs, Deploy.hookStartSalt("ARS"));
        assertTrue(ngnVarq != arsVarq, "two VARQ proxies");
    }

    /// @dev The mine and the deploy checks hash the proxy's creation code from this checkout, so it must be the
    /// code that the beacon creates.
    function test_hookProxyInitCodeHash_matchesTheBeacons() public {
        HookBeacon beacon = _ssammBeaconFor(address(rentStub));
        (address mined, uint256 salt) = Deploy.minessAMMHook(beacon, SSAMM_A, SSAMM_TAU, 0);
        address deployed = address(Deploy.ssammHook(beacon, SSAMM_A, SSAMM_TAU, bytes32(salt)));
        assertEq(deployed, mined, "the address the beacon creates");
    }

    /*  the one-shot binding  */

    /// @dev Only the factory of the hook's core can open a pool that names the hook. A stranger's
    /// initialize reverts and binds nothing, and the factory, here the test, still opens the pool
    /// on the same hook afterwards.
    function test_beforeInitialize_admitsOnlyTheCoresFactory() public {
        ssAMMHook fresh = _deployHookFor(SSAMM_A);
        (PoolKey memory freshKey, bool ftFirst) = _keyFor(fresh, address(ft), Addresses.CNGN, TICK_SPACING);
        uint160 price = _parityPriceX96(ftFirst);
        address stranger = makeAddr("stranger");

        vm.expectRevert(
            _wrapped(
                address(fresh),
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(Errors.ssAMM__NotFactory.selector)
            )
        );
        vm.prank(stranger);
        IPoolManager(Addresses.POOL_MANAGER).initialize(freshKey, price);
        assertEq(address(fresh.poolKey().hooks), address(0), "the stranger bound nothing");

        IPoolManager(Addresses.POOL_MANAGER).initialize(freshKey, price);
        assertEq(address(fresh.poolKey().hooks), address(fresh), "the factory opens the pool");
    }

    /// @dev The pool key and both leg scales are frozen by the v4 `initialize` call itself,
    /// which is the ordering trap this shape turns on: `A` can be set by initialize but the
    /// scales cannot, because the FT does not exist when the hook's address is mined.
    function test_beforeInitialize_bindsTheKeyAndFreezesBothScales() public view {
        assertEq(hook.amplification(), SSAMM_A, "A^ss came from initialize");
        assertEq(PoolId.unwrap(hook.poolKey().toId()), PoolId.unwrap(id), "the key bound itself on initialize");

        (uint256 scale0, uint256 scale1) = hook.wadScales();
        (uint256 expected0, uint256 expected1) = ftIsCurrency0 ? (uint256(1), uint256(1e12)) : (uint256(1e12), 1);
        assertEq(scale0, expected0, "leg 0's scale is 10 ** (18 - decimals)");
        assertEq(scale1, expected1, "and so is leg 1's");

        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0 + r1, 0, "opened empty -- addLiquidity funds it");
        assertEq(hook.totalShares(), 0, "and with no shares outstanding");
    }

    /// @dev The property that makes one hook one pool. A
    /// second key naming this hook cannot be initialized at all, so no rival key can ever
    /// address this hook's reserves -- the competing-`PoolKey` assumption is strictly weaker
    /// here than it would be under a hook serving every pool.
    function test_beforeInitialize_refusesASecondPool() public {
        (PoolKey memory rival,) = _keyFor(hook, address(ft), Addresses.CNGN, 1);

        vm.expectRevert(
            _wrapped(
                address(hook),
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(BaseCustomAccounting.AlreadyInitialized.selector)
            )
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(rival, _parityPriceX96(ftIsCurrency0));
    }

    /// @dev The hook must not be readable as configured while `_beforeInitialize` is still
    /// calling out to a leg. The probe is that leg: it reverts if it can see a frozen scale or
    /// a bound key from inside its own `decimals()`, so a completed initialize is the proof.
    /// The deposit afterwards is what keeps the test from being vacuous -- minting exactly `D`
    /// requires the probe's 6 decimals to have been read and applied, so the callback really
    /// did run inside the window.
    function test_beforeInitialize_publishesNothingUntilBothLegsHaveBeenRead() public {
        ssAMMHook probeHook = _deployHookFor(SSAMM_A);
        ReentrantDecimalsProbe probe = new ReentrantDecimalsProbe(probeHook);
        (PoolKey memory probeKey, bool ftFirst) = _keyFor(probeHook, address(ft), address(probe), TICK_SPACING);
        probe.arm();

        _open(probeKey, _parityPriceX96(ftFirst));

        (uint256 s0, uint256 s1) = probeHook.wadScales();
        (uint256 expected0, uint256 expected1) = ftFirst ? (uint256(1), uint256(1e12)) : (uint256(1e12), 1);
        assertEq(s0, expected0, "configured, once and only after both legs were read");
        assertEq(s1, expected1, "on both legs");

        probe.mint(lp, FIAT_LEG);
        vm.prank(lp);
        IERC20(address(probe)).approve(address(probeHook), FIAT_LEG);
        _approve(probeHook, lp, address(ft));
        (uint256 a0, uint256 a1) = ftFirst ? (FT_LEG, FIAT_LEG) : (FIAT_LEG, FT_LEG);
        uint256 minted = _add(probeHook, lp, address(0), a0, a1);

        assertEq(minted, FIRST_DEPOSIT_SHARES - SSAMM_MINIMUM_LIQUIDITY, "the probe's 6 decimals were read and applied");
    }

    /// @dev A leg wider than WAD has no `10 ** (18 - decimals)`, and the subtraction would
    /// underflow into an anonymous panic. Refused BY NAME, inside v4's own wrapper.
    function test_beforeInitialize_revertsOnALegWiderThanWad() public {
        ssAMMHook wideHook = _deployHookFor(SSAMM_A);
        Token24 wide = new Token24();
        (PoolKey memory wideKey, bool ftFirst) = _keyFor(wideHook, address(ft), address(wide), TICK_SPACING);

        vm.expectRevert(
            _wrapped(
                address(wideHook),
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(Errors.ssAMM__UnsupportedDecimals.selector, address(wide), uint8(24))
            )
        );
        IPoolManager(Addresses.POOL_MANAGER).initialize(wideKey, _parityPriceX96(ftFirst));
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
        uint256 minted = _add(hook, lp, address(0), a0, a1);

        // SSAMM_MINIMUM_LIQUIDITY (1000 wei of shares) is locked out of the first deposit, so
        // the depositor is credited D minus that lock rather than the whole of D.
        assertEq(minted, FIRST_DEPOSIT_SHARES - SSAMM_MINIMUM_LIQUIDITY, "shares == D - SSAMM_MINIMUM_LIQUIDITY");
        assertEq(hook.totalShares(), FIRST_DEPOSIT_SHARES, "the whole supply, lock included, is D");
        assertEq(hook.shares(lp), FIRST_DEPOSIT_SHARES - SSAMM_MINIMUM_LIQUIDITY, "credited to the depositor");
        assertEq(hook.shares(address(0)), SSAMM_MINIMUM_LIQUIDITY, "the lock sits on the zero address");

        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0, a0, "reserve0 in TOKEN units");
        assertEq(r1, a1, "reserve1 in TOKEN units");

        assertEq(ftBefore - ft.balanceOf(lp), FT_LEG, "the FT leg left the depositor in full");
        assertEq(fiatBefore - IERC20(Addresses.CNGN).balanceOf(lp), FIAT_LEG, "and so did the fiat leg");

        // The reserves are ERC-6909 claims held by the hook inside the PoolManager, which is
        // what lets a swap pay its output by burning them.
        assertEq(_claims(hook, key.currency0), a0, "leg 0 custodied as a 6909 claim");
        assertEq(_claims(hook, key.currency1), a1, "leg 1 custodied as a 6909 claim");
    }

    /// @dev Later deposits are pro-rata on `D`. Three balanced deposits with an exact
    /// expected share count each: double the pool, then half of it again.
    function test_addLiquidity_laterDepositsAreProRataOnD() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        uint256 second = _add(hook, issuer, address(0), a0, a1);
        assertEq(second, FIRST_DEPOSIT_SHARES, "an equal deposit doubles the supply");
        assertEq(hook.totalShares(), 2 * FIRST_DEPOSIT_SHARES, "supply is the sum of the two");

        (uint256 h0, uint256 h1) = _legs(FT_LEG / 2, FIAT_LEG / 2);
        uint256 third = _add(hook, issuer, address(0), h0, h1);
        assertEq(third, FIRST_DEPOSIT_SHARES / 2, "half the pool's size mints half the first deposit");
        assertEq(hook.shares(issuer), FIRST_DEPOSIT_SHARES + FIRST_DEPOSIT_SHARES / 2, "the depositor's running total");
        // lp made the first deposit, so its own balance is D minus the lock, not the
        // whole of D -- the later deposits above are unaffected by that lock either way.
        assertEq(hook.shares(lp), FIRST_DEPOSIT_SHARES - SSAMM_MINIMUM_LIQUIDITY, "and nobody else's balance moved");
    }

    /// @dev The reserves share one slot as two `uint128`, so a deposit that would carry a leg
    /// past `type(uint128).max` must revert by name rather than truncate the ledger. The legs are
    /// the same size in WAD, so the curve prices the deposit and the write is what refuses it.
    function test_addLiquidity_refusesAReserveBeyondUint128() public {
        uint256 ftAmount = uint256(type(uint128).max) + 1;
        uint256 fiatAmount = ftAmount / 1e12;
        ft.mint(lp, ftAmount);
        fundCNGN(lp, fiatAmount);
        (uint256 a0, uint256 a1) = _legs(ftAmount, fiatAmount);

        PoolKey memory k = hook.poolKey();
        (address t0, address t1) = (V4Currency.unwrap(k.currency0), V4Currency.unwrap(k.currency1));
        vm.startPrank(lp);
        IERC20(t0).transfer(address(rentStub), a0);
        IERC20(t1).transfer(address(rentStub), a1);
        vm.stopPrank();
        rentStub.approve(t0, address(hook), a0);
        rentStub.approve(t1, address(hook), a1);

        vm.expectRevert(SafeCast.SafeCastOverflow.selector);
        _viaCore(hook, abi.encodeCall(hook.addLiquidity, (_addParams(a0, a1, lp))));
    }

    /// @dev Legs that v4 can pay one by one, so that only the reserve write can refuse the fourth.
    function test_addLiquidity_refusesDepositsThatAddUpPastUint128() public {
        ft.mint(lp, 4 * OVERSIZE_HALF_FT_LEG);
        fundCNGN(lp, 4 * OVERSIZE_HALF_FT_LEG / 1e12);
        for (uint256 i = 0; i < 3; i++) {
            _deposit(lp, OVERSIZE_HALF_FT_LEG, OVERSIZE_HALF_FT_LEG / 1e12);
        }
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(ftIsCurrency0 ? r0 : r1, 3 * OVERSIZE_HALF_FT_LEG, "three fit");
        (uint256 a0, uint256 a1) = _legs(OVERSIZE_HALF_FT_LEG, OVERSIZE_HALF_FT_LEG / 1e12);
        PoolKey memory k = hook.poolKey();
        (address t0, address t1) = (V4Currency.unwrap(k.currency0), V4Currency.unwrap(k.currency1));
        vm.startPrank(lp);
        IERC20(t0).transfer(address(rentStub), a0);
        IERC20(t1).transfer(address(rentStub), a1);
        vm.stopPrank();
        rentStub.approve(t0, address(hook), a0);
        rentStub.approve(t1, address(hook), a1);

        vm.expectRevert(SafeCast.SafeCastOverflow.selector);
        _viaCore(hook, abi.encodeCall(hook.addLiquidity, (_addParams(a0, a1, lp))));
    }

    /// @dev The discriminator between "pro-rata on D" and "pro-rata on the sum of the legs".
    /// Both deposits carry the same total value in WAD; the skewed one moves D less, so it
    /// must mint strictly fewer shares. A ledger that added the legs would mint the same.
    function test_addLiquidity_aSkewedDepositMintsFewerSharesThanABalancedOne() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 snapshot = vm.snapshotState();

        (uint256 b0, uint256 b1) = _legs(FT_LEG, FIAT_LEG);
        uint256 balanced = _add(hook, issuer, address(0), b0, b1);

        vm.revertToState(snapshot);

        // 1_200 + 800 in WAD, the same 2_000 total the balanced pair carries.
        (uint256 s0, uint256 s1) = _legs(1_200e18, 800e6);
        uint256 skewed = _add(hook, issuer, address(0), s0, s1);

        assertEq(balanced, FIRST_DEPOSIT_SHARES, "the balanced deposit is the reference");
        assertLt(skewed, balanced, "the same value, unbalanced, is worth strictly fewer shares");
    }

    /// @dev Which leg is currency0 is a property of this test's deployment nonces, so a
    /// scale factor applied to the wrong leg would pass every assertion above in one
    /// ordering and fail in the other. This re-runs the balanced deposit against a pool
    /// whose FT sorts the OTHER way, which is the discipline `Genesis.t.sol` already uses
    /// for the vpAMM's price and the reason that leg's inverted-pool bug was caught.
    function test_addLiquidity_isExactInEitherCurrencyOrder() public {
        (ssAMMHook mirrorHook, FT mirror, PoolKey memory mirrorKey, bool mirrorFtIsCurrency0) = _mirrorPool();

        mirror.mint(lp, FT_LEG);
        vm.prank(lp);
        IERC20(address(mirror)).approve(address(mirrorHook), FT_LEG);
        _approve(mirrorHook, lp, address(mirror));
        (uint256 a0, uint256 a1) = mirrorFtIsCurrency0 ? (FT_LEG, FIAT_LEG) : (FIAT_LEG, FT_LEG);
        uint256 minted = _add(mirrorHook, lp, address(0), a0, a1);

        assertEq(
            minted,
            FIRST_DEPOSIT_SHARES - SSAMM_MINIMUM_LIQUIDITY,
            "the same balanced pair mints the same D-less-the-lock either way up"
        );
        (uint256 r0, uint256 r1) = mirrorHook.reserves();
        assertEq(r0, a0, "reserve0 is the leg that sorted first");
        assertEq(r1, a1, "and reserve1 the one that sorted second");
        assertEq(PoolId.unwrap(mirrorKey.toId()), PoolId.unwrap(mirrorHook.poolKey().toId()), "on its own hook");
    }

    /// @dev `S_G` has to be able to reach the owner. The core always pays (D115); at genesis it
    /// deposits the `W_F` it kept for the Issuer (D116). So the payer and the holder differ on
    /// every deposit, and with no recipient the claim would strand on the core, and the hook has
    /// no transfer and no admin move to rescue it with.
    /// @dev The recipient rides in `userInputSalt`, which `BaseCustomCurve` itself never reads.
    function test_addLiquidity_creditsTheNamedRecipientNotThePayer() public {
        uint256 ftBefore = ft.balanceOf(lp);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(lp);

        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        uint256 minted = _add(hook, lp, issuer, a0, a1);

        assertEq(
            minted, FIRST_DEPOSIT_SHARES - SSAMM_MINIMUM_LIQUIDITY, "D minus the SSAMM_MINIMUM_LIQUIDITY lock is minted"
        );
        assertEq(hook.shares(issuer), FIRST_DEPOSIT_SHARES - SSAMM_MINIMUM_LIQUIDITY, "credited to the named recipient");
        assertEq(hook.shares(lp), 0, "and not to the payer");
        assertEq(hook.totalShares(), FIRST_DEPOSIT_SHARES, "supply, lock included, is unaffected by who holds it");

        assertEq(ftBefore - ft.balanceOf(lp), FT_LEG, "the payer still paid the FT leg");
        assertEq(fiatBefore - IERC20(Addresses.CNGN).balanceOf(lp), FIAT_LEG, "and the fiat leg");
        assertEq(ft.balanceOf(issuer), 100 * FT_LEG, "the recipient paid nothing");
    }

    /// @dev A zero salt means the caller, so `address(0)` is not expressible and a claim can
    /// never be credited to a row nothing can spend from. A salt with bits above the bottom
    /// 160 is refused rather than masked down: silently crediting a truncated address would
    /// strand the claim exactly as a zero recipient would.
    function test_addLiquidity_revertsOnASaltThatIsNotAnAddress() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        bytes32 dirty = bytes32(uint256(1 << 160) | uint256(uint160(issuer)));

        BaseCustomAccounting.AddLiquidityParams memory p = _addParams(a0, a1, lp);
        p.userInputSalt = dirty;

        vm.expectRevert(abi.encodeWithSelector(Errors.ssAMM__ShareRecipientNotAnAddress.selector, dirty));
        _viaCore(hook, abi.encodeCall(hook.addLiquidity, (p)));
    }

    /// @dev The owner is never the caller, which is always the core (D115), so a zero salt names
    /// nobody and is refused rather than crediting the core.
    function test_addLiquidity_revertsOnAZeroSalt() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        BaseCustomAccounting.AddLiquidityParams memory p = _addParams(a0, a1, lp);
        p.userInputSalt = bytes32(0);

        vm.expectRevert(abi.encodeWithSelector(Errors.ssAMM__ShareRecipientNotAnAddress.selector, bytes32(0)));
        _viaCore(hook, abi.encodeCall(hook.addLiquidity, (p)));
    }

    function test_addLiquidity_revertsOnAZeroLeg() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);

        vm.expectRevert(Errors.ssAMM__NoLiquidityToAdd.selector);
        _viaCore(hook, abi.encodeCall(hook.addLiquidity, (_addParams(0, a1, lp))));

        vm.expectRevert(Errors.ssAMM__NoLiquidityToAdd.selector);
        _viaCore(hook, abi.encodeCall(hook.addLiquidity, (_addParams(a0, 0, lp))));
    }

    /// @dev Only the core's factory binds, here the test, and only once. A stranger binds nothing.
    function test_bindCurrency_admitsOnlyTheCoresFactoryOnce() public {
        ssAMMHook fresh = _deployHookFor(SSAMM_A);
        bytes32 currency = keccak256("NGN");

        vm.prank(makeAddr("stranger"));
        vm.expectRevert(Errors.ssAMM__NotFactory.selector);
        fresh.bindCurrency(currency);
        assertEq(fresh.currencyId(), bytes32(0), "the stranger bound nothing");

        fresh.bindCurrency(currency);
        assertEq(fresh.currencyId(), currency, "the factory binds");

        vm.expectRevert(Errors.ssAMM__AlreadyBound.selector);
        fresh.bindCurrency(currency);
        vm.expectRevert(Errors.ssAMM__AlreadyBound.selector);
        fresh.bindCurrency(STUB_CURRENCY_ID);
    }

    /// @dev A hook with no currency refuses every share change, the core's own included, before it could
    /// checkpoint rent against no accumulator, and reports no claimable rent.
    function test_addLiquidity_revertsOnAnUnboundHook() public {
        ssAMMHook unbound = _deployHookFor(SSAMM_A);
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);

        vm.prank(lp);
        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        unbound.addLiquidity(_addParams(a0, a1, lp));

        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        _viaCore(unbound, abi.encodeCall(unbound.addLiquidity, (_addParams(a0, a1, lp))));

        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        _viaCore(unbound, abi.encodeCall(unbound.settleRent, (lp)));

        assertEq(unbound.claimableRent(lp), 0, "no currency, no rent");
    }

    /// @dev The deadline is the base's, and it is the one liquidity parameter this hook does
    /// not otherwise exercise -- so it is asserted rather than assumed to be wired.
    function test_addLiquidity_revertsPastTheDeadline() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        BaseCustomAccounting.AddLiquidityParams memory p = _addParams(a0, a1, lp);
        p.deadline = block.timestamp - 1;

        vm.expectRevert(BaseCustomAccounting.ExpiredPastDeadline.selector);
        _viaCore(hook, abi.encodeCall(hook.addLiquidity, (p)));
    }

    /*  the SSAMM_MINIMUM_LIQUIDITY lock  */

    /// @notice `SSAMM_MINIMUM_LIQUIDITY` is burned to `address(0)` on the pool's first
    /// deposit. Three properties in one test: the depositor is short exactly the lock, the
    /// lock sits INSIDE `totalShares` rather than being an extra mint nobody paid for, and
    /// the lock is not attributable to any address that could ever call `removeLiquidity` --
    /// there is no private key for `address(0)`.
    function test_addLiquidity_locksMinimumLiquidityOnTheFirstDeposit() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        uint256 minted = _add(hook, lp, address(0), a0, a1);

        uint256 lock = SSAMM_MINIMUM_LIQUIDITY;
        assertEq(minted, FIRST_DEPOSIT_SHARES - lock, "the depositor is short exactly the lock");
        assertEq(hook.totalShares(), FIRST_DEPOSIT_SHARES, "the lock sits inside totalShares, not on top of it");
        assertEq(hook.shares(lp), minted, "credited to the depositor, lock excluded");
        assertEq(hook.shares(address(0)), lock, "the lock itself sits on the zero address");

        // Not attributable to any WITHDRAWABLE holder: lp can withdraw at most what it was
        // credited, never the pool's whole totalShares.
        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        _viaCore(hook, abi.encodeCall(hook.requestRemoveLiquidity, (lp, minted + 1)));
    }

    /// @dev The locked shares on `address(0)` are never re-based against the rent accumulator, so once the
    /// index is high enough their share of it reads as claimable rent. Nobody can claim for `address(0)`, so
    /// the view answers zero for it, and a real holder of the same pool still reads its rent.
    function test_claimableRent_isZeroForTheLockedRow() public {
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        uint256 minted = _add(hook, lp, address(0), a0, a1);
        assertEq(hook.shares(address(0)), SSAMM_MINIMUM_LIQUIDITY, "the lock sits on the zero address");

        // At this index the 1,000 locked shares would read 1e6 USDC (6 dp): 1,000 * 1e33 / 1e18 / 1e12.
        uint256 index = 1e33;
        vm.mockCall(hook.metaVifi(), abi.encodeCall(IRent.rentIndex, (STUB_CURRENCY_ID)), abi.encode(index));

        assertEq(hook.claimableRent(address(0)), 0, "the locked row has no claimable rent");
        assertEq(
            hook.claimableRent(lp), Math.mulDiv(minted, index, 1e18) / USDC_TO_WAD, "a real holder still reads its rent"
        );
    }

    /// @dev The fixture's own pool can never reach this refusal: its fiat leg is 6 dp, so
    /// even a 1-wei deposit on it alone is already `1e12` WAD -- three orders above
    /// `SSAMM_MINIMUM_LIQUIDITY`. A pool where BOTH legs are 18 dp is what makes `dAfter` small
    /// enough to land at or under the lock, so this opens a fresh one on its own hook.
    function test_addLiquidity_refusesAFirstDepositUnderTheMinimum() public {
        ssAMMHook tinyHook = _deployHookFor(SSAMM_A);
        FT counterLeg = new FT("Counter", "CTR", address(this));
        (PoolKey memory tinyKey,) = _keyFor(tinyHook, address(ft), address(counterLeg), TICK_SPACING);
        // Both legs 18 dp, so 1:1 by value IS 1:1 by raw units -- parity is exactly Q96.
        _open(tinyKey, uint160(uint256(1) << 96));

        // Balanced reserves make D exactly the WAD sum of the two legs (the fixture's own
        // closed form, see `_getAmountIn`'s NatSpec): 500 + 500 == SSAMM_MINIMUM_LIQUIDITY exactly,
        // which pins the `<=` in the guard rather than only its strictly-below neighbour. The
        // refusal is in the quote, before either leg is pulled, so nothing needs funding.
        vm.expectRevert(Errors.ssAMM__InsufficientInitialLiquidity.selector);
        _viaCore(tinyHook, abi.encodeCall(tinyHook.addLiquidity, (_addParams(500, 500, lp))));
    }

    /// @notice The property the lock exists for: once every withdrawable holder has burned
    /// everything they hold, `totalShares` does not fall to zero -- it stops at
    /// `SSAMM_MINIMUM_LIQUIDITY`, forever, so the pool can never be re-entered through the
    /// `supply == 0` branch as though it had never been funded.
    function test_removeLiquidity_cannotDrainTheLockedShares() public {
        uint256 minted = _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 lock = SSAMM_MINIMUM_LIQUIDITY;
        assertEq(hook.totalShares(), FIRST_DEPOSIT_SHARES, "totalShares includes the lock");

        // lp holds everything EXCEPT the lock: withdraw all of it, through the cooldown.
        _withdraw(hook, lp, minted);

        assertEq(hook.totalShares(), lock, "the lock survives every withdrawable holder burning their shares");
        assertEq(hook.shares(lp), 0, "lp is left with nothing withdrawable");
        assertEq(hook.shares(address(0)), lock, "and the lock itself never moved");

        // The pool is never re-initializable: a later deposit takes the pro-rata branch
        // against the surviving `D`, not the `supply == 0` branch that would mint a second,
        // uncapped `D` as though the pool had never been funded.
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        uint256 reMinted = _add(hook, issuer, address(0), a0, a1);
        assertGt(reMinted, 0, "a later deposit still succeeds, pro-rata on the surviving D");
        assertEq(hook.shares(address(0)), lock, "the lock is untouched by the fresh deposit");
    }

    /*  liquidity out  */

    /// @dev The balanced unwind: burning a fraction of the supply returns that fraction of
    /// BOTH reserves, in token units. Exact numbers -- half of a 1_000e18 / 1_000e6 pool is
    /// 500e18 and 500e6, and the 1e12 between them is where a conflated scale shows up.
    function test_removeLiquidity_returnsThePairProRata() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 ftBefore = ft.balanceOf(lp);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(lp);

        (uint256 out0, uint256 out1) = _withdraw(hook, lp, FIRST_DEPOSIT_SHARES / 2);

        (uint256 expected0, uint256 expected1) = _legs(FT_LEG / 2, FIAT_LEG / 2);
        assertEq(out0, expected0, "half of reserve0 came back");
        assertEq(out1, expected1, "half of reserve1 came back");

        assertEq(ft.balanceOf(lp) - ftBefore, FT_LEG / 2, "the FT leg reached the withdrawer");
        assertEq(IERC20(Addresses.CNGN).balanceOf(lp) - fiatBefore, FIAT_LEG / 2, "and so did the fiat leg");

        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0, expected0, "reserve0 halved");
        assertEq(r1, expected1, "reserve1 halved");
        assertEq(hook.totalShares(), FIRST_DEPOSIT_SHARES / 2, "supply halved");
        // lp's own row started at D minus the lock, not the whole of D, so it lands
        // SSAMM_MINIMUM_LIQUIDITY below the halved totalShares figure -- the lock never left
        // address(0), which is exactly the property the lock exists for.
        assertEq(
            hook.shares(lp), FIRST_DEPOSIT_SHARES / 2 - SSAMM_MINIMUM_LIQUIDITY, "and so did the holder's ledger row"
        );

        assertEq(_claims(hook, key.currency0), expected0, "the paid-out claim was burnt");
        assertEq(_claims(hook, key.currency1), expected1, "on both legs");
    }

    function test_requestRemoveLiquidity_revertsOnMoreSharesThanHeld() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        _viaCore(hook, abi.encodeCall(hook.requestRemoveLiquidity, (issuer, 1)));

        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        _viaCore(hook, abi.encodeCall(hook.requestRemoveLiquidity, (lp, FIRST_DEPOSIT_SHARES + 1)));

        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        _viaCore(hook, abi.encodeCall(hook.requestRemoveLiquidity, (lp, 0)));
    }

    /// @dev A release with nothing pending has nothing to pay, whoever asks.
    function test_removeLiquidity_revertsWithNothingPending() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        _viaCore(hook, abi.encodeCall(hook.removeLiquidity, (_removeParams(lp))));
    }

    /// @dev The release waits out `tau` to the second: one second short is refused by name with the
    /// unlock time, and the unlock time itself pays.
    function test_removeLiquidity_waitsOutTheCommitmentLock() public {
        uint256 minted = _deposit(lp, FT_LEG, FIAT_LEG);
        bytes memory ret = _viaCore(hook, abi.encodeCall(hook.requestRemoveLiquidity, (lp, minted)));
        uint256 unlockAt = abi.decode(ret, (uint256));
        assertEq(unlockAt, block.timestamp + SSAMM_TAU, "tau is the hook's own immutable");

        vm.warp(unlockAt - 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.ssAMM__CommitmentLocked.selector, unlockAt));
        _viaCore(hook, abi.encodeCall(hook.removeLiquidity, (_removeParams(lp))));

        vm.warp(unlockAt);
        _viaCore(hook, abi.encodeCall(hook.removeLiquidity, (_removeParams(lp))));
        assertEq(hook.pendingShares(lp), 0, "paid at the unlock time itself");
    }

    /*  the Guarantor's named claim  */

    /// @notice D97's claim, by its own name: `claimBook` burns the caller's row and hands back
    /// their pro-rata slice of BOTH reserves in kind. Exact numbers, on the same 1_000e18 /
    /// 1_000e6 pool the removal tests use, so a conflated scale between the legs shows up here too.
    /// @dev IN KIND IS THE POINT, not an implementation detail: what comes back is whatever the
    /// reserves are made of, with no conversion, no make-whole, and no valuation of either leg by
    /// the protocol.
    function test_claimBook_paysBothLegsProRataInKind() public {
        uint256 minted = _deposit(lp, FT_LEG, FIAT_LEG);
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 total = hook.totalShares();
        uint256 ftBefore = ft.balanceOf(lp);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(lp);

        (uint256 a0, uint256 a1) = abi.decode(_viaCore(hook, abi.encodeCall(hook.claimBook, (lp))), (uint256, uint256));

        assertEq(a0, Math.mulDiv(r0, minted, total), "leg0 is the pro-rata slice of reserve0");
        assertEq(a1, Math.mulDiv(r1, minted, total), "and leg1 the slice of reserve1");

        (uint256 ftOut, uint256 fiatOut) = ftIsCurrency0 ? (a0, a1) : (a1, a0);
        assertEq(ft.balanceOf(lp) - ftBefore, ftOut, "the FT leg reached the claimant");
        assertEq(IERC20(Addresses.CNGN).balanceOf(lp) - fiatBefore, fiatOut, "and so did the fiat leg");

        assertEq(hook.shares(lp), 0, "the position is gone");
        assertEq(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "and the lock is what is left standing");
    }

    /// @notice D97 stated as an assertion: `claimBook` pays what the release pays, without `tau`.
    /// Two holders with identical rows, one leaving through the cooldown and release and one
    /// through `claimBook`, collect the same two legs.
    /// @dev THE TOLERANCE IS ONE WEI AND IT HAS A DIRECTION. A pro-rata burn leaves
    /// reserves-per-share unchanged in exact arithmetic, so the second claimant should receive
    /// exactly what the first did; the floor on the first burn leaves its residue with the pool,
    /// which can only make the second claim richer by a wei, never poorer. Going second is never
    /// punished, which is the property worth pinning.
    function test_claimBook_isTheSameClaimAsTheRemovalPath() public {
        // A third depositor opens the pool and carries the lock, so the two compared rows are both
        // the whole pro-rata `D` of equal deposits, and equal.
        address opener = makeAddr("opener");
        ft.mint(opener, FT_LEG);
        fundCNGN(opener, FIAT_LEG);
        _deposit(opener, FT_LEG, FIAT_LEG);
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        _add(hook, lp, address(0), a0, a1);
        _add(hook, issuer, address(0), a0, a1);

        uint256 row = hook.shares(lp);
        assertGt(row, 0, "not vacuous: there is a row to burn");
        assertEq(hook.shares(issuer), row, "and the second holder matches it");

        (uint256 base0, uint256 base1) = _withdraw(hook, lp, row);
        (uint256 named0, uint256 named1) =
            abi.decode(_viaCore(hook, abi.encodeCall(hook.claimBook, (issuer))), (uint256, uint256));

        assertApproxEqAbs(named0, base0, 1, "the named door pays leg0 what the base door pays");
        assertApproxEqAbs(named1, base1, 1, "and the same on leg1");
        assertGe(named0, base0, "and the flooring favours whoever goes second, never the reverse");
        assertGe(named1, base1, "on both legs");
    }

    /// @dev The claim is bounded by the owner's OWN rows, so an owner with none has nothing to
    /// claim and the lock at `address(0)` and everyone else's shares are out of reach.
    function test_claimBook_refusesAnOwnerWithNothing() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        _viaCore(hook, abi.encodeCall(hook.claimBook, (issuer)));
    }

    /// @dev A payout leg past int128 cannot be paid through v4. Both exit doors refuse it by name before they
    /// touch a share or a reserve, instead of holding a leg that no later claim could pay.
    function test_payoutDoors_refuseALegPastInt128WithTheBookIntact() public {
        ft.mint(lp, 2 * OVERSIZE_HALF_FT_LEG);
        fundCNGN(lp, 2 * OVERSIZE_HALF_FT_LEG / 1e12);
        uint256 minted = _deposit(lp, OVERSIZE_HALF_FT_LEG, OVERSIZE_HALF_FT_LEG / 1e12);
        minted += _deposit(lp, OVERSIZE_HALF_FT_LEG, OVERSIZE_HALF_FT_LEG / 1e12);
        (uint256 r0, uint256 r1) = hook.reserves();

        vm.expectRevert(SafeCast.SafeCastOverflow.selector);
        _viaCore(hook, abi.encodeCall(hook.claimBook, (lp)));

        _viaCore(hook, abi.encodeCall(hook.requestRemoveLiquidity, (lp, minted)));
        vm.warp(hook.unlockAt(lp));
        vm.expectRevert(SafeCast.SafeCastOverflow.selector);
        _viaCore(hook, abi.encodeCall(hook.removeLiquidity, (_removeParams(lp))));

        (uint256 a0, uint256 a1) = hook.reserves();
        assertEq(a0, r0, "reserve0 untouched");
        assertEq(a1, r1, "reserve1 untouched");
        assertEq(hook.pendingShares(lp), minted, "the shares stay pending with their owner");
    }

    /// @dev `claimBook` takes active and pending together, with no `tau` (D117): the core admits it
    /// only after termination, which is what keeps it from being a way round the lock.
    function test_claimBook_takesActiveAndPendingWithNoTau() public {
        uint256 minted = _deposit(lp, FT_LEG, FIAT_LEG);
        _viaCore(hook, abi.encodeCall(hook.requestRemoveLiquidity, (lp, minted / 2)));
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 supply = hook.totalShares() + hook.totalPending();

        (uint256 a0, uint256 a1) = abi.decode(_viaCore(hook, abi.encodeCall(hook.claimBook, (lp))), (uint256, uint256));

        assertEq(a0, Math.mulDiv(r0, minted, supply), "both rows, leg0, before tau");
        assertEq(a1, Math.mulDiv(r1, minted, supply), "and leg1");
        assertEq(hook.shares(lp) + hook.pendingShares(lp), 0, "both rows cleared");
        assertEq(hook.totalPending(), 0, "and the pending class");
        assertEq(hook.unlockAt(lp), 0, "and the clock");
    }

    /*  swaps  */

    /// @dev The headline: the hook, not the pool, sets the price. The pool has NO tick
    /// liquidity, so v4 has nothing of its own to fill from -- what the swapper receives is
    /// whatever `beforeSwap` returned. The output is asserted as the exact number the
    /// reference model gives, and the reserves are asserted alongside it: an output that
    /// matched while the reserves did not would mean the money came from somewhere else.
    function test_swap_exactInputPricesOnTheCurve() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        ssAMMSwapRouter router = _router();
        ft.mint(address(router), SWAP_IN_FT);
        uint256 out = _swapExactIn(router, key, ftIsCurrency0, SWAP_IN_FT);

        assertEq(out, SWAP_OUT_FIAT, "the stableswap price -- 1:1 is 100e6, constant product 90_909090");
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(router)), SWAP_OUT_FIAT, "and it reached the swapper");
        assertEq(ft.balanceOf(address(router)), 0, "who paid the whole input");

        (uint256 expected0, uint256 expected1) = _legs(FT_LEG + SWAP_IN_FT, FIAT_LEG - SWAP_OUT_FIAT);
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0, expected0, "the input leg grew by exactly the input");
        assertEq(r1, expected1, "and the output leg shrank by exactly the output");

        // The reserves are ERC-6909 claims inside the PoolManager, so the ledger above is
        // only half the story -- this is where the money actually moved.
        assertEq(_claims(hook, key.currency0), expected0, "the claim on leg 0 tracks the reserve");
        assertEq(_claims(hook, key.currency1), expected1, "and so does leg 1");

        assertEq(hook.totalShares(), FIRST_DEPOSIT_SHARES, "a swap mints no shares");
    }

    /// @dev Both directions, and the reverse one is the sharper of the two: it is priced by
    /// the same curve read the other way up, so it owes the SAME number -- in 18 dp, where
    /// nothing is floored away. A hook that scaled only one leg passes the forward trade.
    function test_swap_bothDirections() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 balanced = vm.snapshotState();

        ssAMMSwapRouter buyer = _router();
        fundCNGN(address(buyer), SWAP_IN_FIAT);
        uint256 ftOut = _swapExactIn(buyer, key, !ftIsCurrency0, SWAP_IN_FIAT);

        // Exact, not approximate. Both sides of this are derived: the reference gives the
        // real-valued output, and the pool pays the FLOOR of it because the residue is the
        // pool's. Asserting a tolerance here would admit the wei the pool must not give away.
        assertEq(ftOut, SWAP_OUT_WAD, "the mirror trade prices identically, to the wei");
        assertEq(ft.balanceOf(address(buyer)), ftOut, "the FT leg reached the swapper");
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(buyer)), 0, "who paid the whole fiat input");

        (uint256 e0, uint256 e1) = _legs(FT_LEG - ftOut, FIAT_LEG + SWAP_IN_FIAT);
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0, e0, "the FT leg shrank by exactly the output");
        assertEq(r1, e1, "and the fiat leg grew by exactly the input");

        vm.revertToState(balanced);

        // Out and back through the same pool. There is no fee (f^ss = 0), so the only thing
        // the round trip loses is the residue each leg floors back into the pool -- but it
        // must lose SOMETHING, or the pair is a money pump.
        ssAMMSwapRouter tripper = _router();
        ft.mint(address(tripper), SWAP_IN_FT);
        uint256 fiatOut = _swapExactIn(tripper, key, ftIsCurrency0, SWAP_IN_FT);
        uint256 ftBack = _swapExactIn(tripper, key, !ftIsCurrency0, fiatOut);

        assertLt(ftBack, SWAP_IN_FT, "a round trip never returns more than it sent");
        assertApproxEqRel(ftBack, SWAP_IN_FT, 1e12, "and loses only the rounding");
    }

    /// @dev The invariant is what a swap moves ALONG, so `D` survives one -- in all FOUR
    /// shapes a swap comes in, because the slack differs by shape and only two of them have
    /// any. When the rounded leg is the 6-dp one, `_fromWad` keeps up to a whole fiat unit
    /// (1e12 in WAD) with the pool. When it is the 18-dp one, the floor and the ceil are both
    /// no-ops and `ssAMMMath`'s convergence tolerance is the ENTIRE budget -- which is the
    /// tightest case and the one worth having.
    function test_swap_conservesD() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 dBefore = _currentD();
        assertEq(dBefore, FIRST_DEPOSIT_SHARES, "the balanced pool's D is the sum of its legs");
        uint256 balanced = vm.snapshotState();

        ssAMMSwapRouter forward = _router();
        ft.mint(address(forward), SWAP_IN_FT);
        _swapExactIn(forward, key, ftIsCurrency0, SWAP_IN_FT);
        _assertDConserved(dBefore, 1e12, "exact input, 6-dp output");

        vm.revertToState(balanced);

        ssAMMSwapRouter reverse = _router();
        fundCNGN(address(reverse), SWAP_IN_FIAT);
        _swapExactIn(reverse, key, !ftIsCurrency0, SWAP_IN_FIAT);
        _assertDConserved(dBefore, 0, "exact input, 18-dp output");

        vm.revertToState(balanced);

        // Exact output charging the 18-dp leg: `_fromWad`'s ceil has nothing to round up
        // either, so this is the no-slack case again, from the other side of the quote.
        ssAMMSwapRouter buyer = _router();
        ft.mint(address(buyer), 2 * SWAP_IN_FT);
        _swapExactOut(buyer, key, ftIsCurrency0, SWAP_IN_FIAT);
        _assertDConserved(dBefore, 0, "exact output, 18-dp input");

        vm.revertToState(balanced);

        ssAMMSwapRouter buyer2 = _router();
        fundCNGN(address(buyer2), 2 * SWAP_IN_FIAT);
        _swapExactOut(buyer2, key, !ftIsCurrency0, SWAP_IN_FT);
        _assertDConserved(dBefore, 1e12, "exact output, 6-dp input");
    }

    /// @dev Exact output: the swapper names what it wants and the hook charges for it. The
    /// specified leg is the OUTPUT here, which inverts the sign convention -- a hook that
    /// reused the exact-input signs would hand over the output and charge nothing.
    function test_swap_exactOutputPricesOnTheCurve() public {
        _deposit(lp, FT_LEG, FIAT_LEG);

        ssAMMSwapRouter router = _router();
        ft.mint(address(router), 2 * SWAP_IN_FT);
        uint256 spent = _swapExactOut(router, key, ftIsCurrency0, SWAP_IN_FIAT);

        assertEq(spent, EXACT_OUT_COST_FT, "the curve's price for exactly 100 fiat, rounded the pool's way");
        assertGt(spent, SWAP_IN_FT, "which is strictly more than 1:1 would charge");
        assertEq(
            IERC20(Addresses.CNGN).balanceOf(address(router)), SWAP_IN_FIAT, "the swapper got exactly what it asked"
        );
        assertEq(ft.balanceOf(address(router)), 2 * SWAP_IN_FT - spent, "and paid exactly the quote");

        (uint256 e0, uint256 e1) = _legs(FT_LEG + spent, FIAT_LEG - SWAP_IN_FIAT);
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0, e0, "the input leg grew by exactly the charge");
        assertEq(r1, e1, "and the output leg shrank by exactly the amount asked for");
        assertEq(_claims(hook, key.currency0), e0, "the claim on leg 0 tracks the reserve");
        assertEq(_claims(hook, key.currency1), e1, "and so does leg 1");
    }

    /// @dev `HookSwap` is signed as `IHookEvents` defines it -- the input leg positive, the output leg
    /// negative, ordered by currency -- in all four shapes a swap comes in: exact input and exact output,
    /// each with the FT as the input and with the fiat as the input. The pool's own `Swap` event reports
    /// zeros for a hook-priced pool, so this event is the only place a reader finds the direction.
    function test_swap_emitsHookSwapSignedByDirection() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 balanced = vm.snapshotState();

        _assertHookSwapSigns(ftIsCurrency0, true, SWAP_IN_FT);
        vm.revertToState(balanced);
        _assertHookSwapSigns(!ftIsCurrency0, true, SWAP_IN_FIAT);
        vm.revertToState(balanced);
        _assertHookSwapSigns(ftIsCurrency0, false, SWAP_IN_FIAT);
        vm.revertToState(balanced);
        _assertHookSwapSigns(!ftIsCurrency0, false, SWAP_IN_FT);
    }

    /// @dev Runs one swap and checks the one `HookSwap` the hook emitted: the router named as the sender,
    /// the input and output amounts the swap really moved, signed and placed by currency order, and no
    /// hook LP fee. `specified` is the input on exact input and the output on exact output.
    function _assertHookSwapSigns(bool zeroForOne, bool exactInput, uint256 specified) internal {
        ssAMMSwapRouter router = _router();
        ft.mint(address(router), 2 * SWAP_IN_FT);
        fundCNGN(address(router), 2 * SWAP_IN_FIAT);

        vm.recordLogs();
        uint256 other = exactInput
            ? _swapExactIn(router, key, zeroForOne, specified)
            : _swapExactOut(router, key, zeroForOne, specified);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        (uint256 inAmount, uint256 outAmount) = exactInput ? (specified, other) : (other, specified);
        assertGt(inAmount, 0, "not vacuous");
        assertGt(outAmount, 0, "not vacuous");

        int128 inSigned = int128(int256(inAmount));
        int128 outSigned = -int128(int256(outAmount));
        _assertOneHookSwap(logs, address(router), zeroForOne ? inSigned : outSigned, zeroForOne ? outSigned : inSigned);
    }

    /// @dev The one `HookSwap` the hook emitted: the pool and the sender named, the two legs as given in
    /// currency order, and no hook LP fee.
    function _assertOneHookSwap(Vm.Log[] memory logs, address sender, int128 amount0, int128 amount1) internal view {
        bytes32 topic = keccak256("HookSwap(bytes32,address,int128,int128,uint128,uint128)");
        uint256 found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(hook) || logs[i].topics[0] != topic) continue;
            found++;
            assertEq(logs[i].topics[1], PoolId.unwrap(id), "the pool is named");
            assertEq(address(uint160(uint256(logs[i].topics[2]))), sender, "the swapper is named");
            (int128 got0, int128 got1, uint128 fee0, uint128 fee1) =
                abi.decode(logs[i].data, (int128, int128, uint128, uint128));
            assertEq(got0, amount0, "leg 0");
            assertEq(got1, amount1, "leg 1");
            assertEq(fee0, 0, "no hook LP fee");
            assertEq(fee1, 0, "no hook LP fee");
        }
        assertEq(found, 1, "exactly one HookSwap from the ssAMM hook");
    }

    /// @dev The two directions read one curve, so buying back exactly what an exact-input
    /// trade produced must cost at most what that trade paid. Both run from the same pool
    /// state, which is what makes them comparable at all.
    function test_swap_exactOutputMirrorsExactInput() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        uint256 balanced = vm.snapshotState();

        ssAMMSwapRouter taker = _router();
        ft.mint(address(taker), SWAP_IN_FT);
        uint256 out = _swapExactIn(taker, key, ftIsCurrency0, SWAP_IN_FT);

        vm.revertToState(balanced);

        ssAMMSwapRouter buyer = _router();
        ft.mint(address(buyer), 2 * SWAP_IN_FT);
        uint256 spent = _swapExactOut(buyer, key, ftIsCurrency0, out);

        assertLe(spent, SWAP_IN_FT, "buying the same output back never costs more than it paid");
        assertApproxEqRel(spent, SWAP_IN_FT, 1e12, "the two directions read the same curve");
    }

    /// @dev `A^ss` is per HOOK, not per `PoolId` -- which is what one hook serving one pool costs
    /// and buys. Two hooks over the same pair with the SAME reserves and different `A` must price
    /// the same trade differently, which a hook holding `A` as a constant cannot do.
    function test_swap_readsThisPoolsAmplification() public {
        ssAMMHook lowHook = _deployHookFor(SSAMM_A_LOW);
        (PoolKey memory lowKey, bool lowFtIsCurrency0) = _keyFor(lowHook, address(ft), Addresses.CNGN, TICK_SPACING);
        _open(lowKey, _parityPriceX96(lowFtIsCurrency0));
        _approve(lowHook, issuer, address(ft));

        _deposit(lp, FT_LEG, FIAT_LEG);
        (uint256 b0, uint256 b1) = _legs(FT_LEG, FIAT_LEG);
        _add(lowHook, issuer, address(0), b0, b1);

        ssAMMSwapRouter high = _router();
        ft.mint(address(high), SWAP_IN_FT);
        uint256 outHigh = _swapExactIn(high, key, ftIsCurrency0, SWAP_IN_FT);

        ssAMMSwapRouter low = _router();
        ft.mint(address(low), SWAP_IN_FT);
        uint256 outLow = _swapExactIn(low, lowKey, lowFtIsCurrency0, SWAP_IN_FT);

        assertEq(outHigh, SWAP_OUT_FIAT, "A = 100, the flatter curve");
        assertEq(outLow, SWAP_OUT_FIAT_LOW_A, "A = 10 on identical reserves");
        assertLt(outLow, outHigh, "and the same trade is worth less through the steeper one");
    }

    /// @dev Which leg sorts first is a property of this test's deployment nonces, so a scale
    /// applied to the wrong leg prices correctly in one ordering and not in the other. The
    /// same discipline `test_addLiquidity_isExactInEitherCurrencyOrder` uses, on the half of
    /// the contract that crosses the 1e12 twice per call.
    function test_swap_isExactInEitherCurrencyOrder() public {
        (ssAMMHook mirrorHook, FT mirror, PoolKey memory mirrorKey, bool mirrorFtIsCurrency0) = _mirrorPool();

        mirror.mint(lp, FT_LEG);
        vm.prank(lp);
        IERC20(address(mirror)).approve(address(mirrorHook), FT_LEG);
        _approve(mirrorHook, lp, address(mirror));
        (uint256 a0, uint256 a1) = mirrorFtIsCurrency0 ? (FT_LEG, FIAT_LEG) : (FIAT_LEG, FT_LEG);
        _add(mirrorHook, lp, address(0), a0, a1);

        ssAMMSwapRouter router = _router();
        mirror.mint(address(router), SWAP_IN_FT);
        uint256 out = _swapExactIn(router, mirrorKey, mirrorFtIsCurrency0, SWAP_IN_FT);

        assertEq(out, SWAP_OUT_FIAT, "the same curve whichever way the legs sort");
    }

    /// @dev The hook prices against reserves it HOLDS, so a pool with none is not a pool with
    /// a bad price -- it is no route at all, and says so. Both directions are covered, since
    /// the guard reads the two reserves in the swap's own order.
    function test_swap_revertsWhenThePoolHasNoReserves() public {
        ssAMMSwapRouter router = _router();
        ft.mint(address(router), SWAP_IN_FT);
        fundCNGN(address(router), SWAP_IN_FIAT);

        vm.expectRevert(_wrappedSwap(abi.encodeWithSelector(Errors.ssAMM__InsufficientReserves.selector)));
        _swapExactIn(router, key, ftIsCurrency0, SWAP_IN_FT);

        vm.expectRevert(_wrappedSwap(abi.encodeWithSelector(Errors.ssAMM__InsufficientReserves.selector)));
        _swapExactIn(router, key, !ftIsCurrency0, SWAP_IN_FIAT);
    }

    /// @notice An exact input the curve prices at nothing settles at zero rather than reverting:
    /// the pool keeps the input, pays nothing, and its reserves rise by exactly that input.
    /// @dev The core and the pools protect the protocol; the swapper's floor is its router's
    /// `amountOutMinimum`. A millionth of the fiat leg's smallest unit is the cliff.
    function test_swap_exactInputThatPricesToNothingSettlesAtZero() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        ssAMMSwapRouter router = _router();
        ft.mint(address(router), FT_LEG);
        (uint256 r0, uint256 r1) = hook.reserves();

        uint256 out = _swapExactIn(router, key, ftIsCurrency0, 1);

        (uint256 a0, uint256 a1) = hook.reserves();
        assertEq(out, 0, "the curve prices one wei of FT at nothing");
        assertEq(ftIsCurrency0 ? a0 : a1, (ftIsCurrency0 ? r0 : r1) + 1, "the pool keeps the input");
        assertEq(ftIsCurrency0 ? a1 : a0, ftIsCurrency0 ? r1 : r0, "and pays out nothing");
    }

    /// @dev The trades the curve will not price, each named rather than left to a panic.
    /// `ssAMMMath` already distinguishes "did not converge" from "out of domain"; the hook's
    /// job is to keep an unpriceable trade from ever reaching them as arithmetic.
    function test_swap_revertsOnATradeThePoolCannotPrice() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        ssAMMSwapRouter router = _router();
        ft.mint(address(router), FT_LEG);

        // v4 settles in int128, so an amount past that cannot be paid whatever the curve
        // says.
        vm.expectRevert(_wrappedSwap(abi.encodeWithSelector(Errors.ssAMM__SwapAmountTooLarge.selector)));
        _swapExactIn(router, key, ftIsCurrency0, uint256(uint128(type(int128).max)) + 1);

        // And the same bound in WAD, which is the half that does the work: 1e27 fiat units
        // clear the int128 bar in TOKEN units and blow past it once scaled by the 1e12, which
        // is where the scaling itself overflows into a panic rather than into a price.
        vm.expectRevert(_wrappedSwap(abi.encodeWithSelector(Errors.ssAMM__SwapAmountTooLarge.selector)));
        _swapExactIn(router, key, !ftIsCurrency0, 1e27);

        // The whole fiat leg has no finite price on this curve -- `y` goes to zero only as
        // `x` goes to infinity -- so it is refused rather than solved for.
        vm.expectRevert(_wrappedSwap(abi.encodeWithSelector(Errors.ssAMM__InsufficientReserves.selector)));
        _swapExactOut(router, key, ftIsCurrency0, FIAT_LEG);
    }

    /// @dev Past a certain size `ssAMMMath.y` does not merely round the output leg down, it
    /// floors it to exactly ZERO -- and a zero leg is not a reserve pair `d` can be evaluated
    /// on, because `d` divides by each of them. Without the guard the correction reaches
    /// `d(known, 0)` and the trade dies on `Panic(0x12)`, division by zero, one layer above
    /// the anonymous panics this hook already refuses.
    /// @dev The neighbour a wei below is asserted too, and it is the sharper half: it does NOT
    /// reach the zero, and it still fails -- as `ssAMMMath__DidNotConverge`, because the curve
    /// cannot be solved that far out. Two adjacent inputs, two DIFFERENT named refusals, no
    /// panic between them. That is the distinction the named refusals exist to keep: a trade
    /// with no route says which kind of no route it is.
    function test_swap_revertsWhenTheCurveSolvesTheOutputLegToZero() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        ssAMMSwapRouter router = _router();

        vm.expectRevert(_wrappedSwap(abi.encodeWithSelector(Errors.ssAMM__InsufficientReserves.selector)));
        _swapExactIn(router, key, ftIsCurrency0, ZERO_FLOOR_INPUT_FT);

        vm.expectRevert(_wrappedSwap(abi.encodeWithSelector(Errors.ssAMMMath__DidNotConverge.selector)));
        _swapExactIn(router, key, ftIsCurrency0, ZERO_FLOOR_INPUT_FT - 1);
    }

    /// @dev One wei of correction is not always enough. This pool and this trade need TWO:
    /// `ssAMMMath.y` lands two wei under the reserve the invariant requires, and stopping at
    /// one leaves `D` a wei DOWN -- the exact leak the correction exists to close, on an
    /// 18-dp output leg where no floor covers it. Found by searching a replica of the
    /// library's own recurrence; low `A` and heavy skew are where it lives.
    /// @dev It is also the case that refutes the tidier design. A single re-check that
    /// REVERTED when still short would refuse this trade, and there is nothing wrong with it.
    function test_swap_correctsMoreThanOneWeiWhenTheSolverNeedsIt() public {
        // A^ss = 1 is the flattest registration the hook accepts, and the closest the
        // stableswap gets to constant product.
        ssAMMHook skewedHook = _deployHookFor(1);
        (PoolKey memory skewed, bool skewedFtIsCurrency0) =
            _keyFor(skewedHook, address(ft), Addresses.CNGN, TICK_SPACING);
        _open(skewed, _parityPriceX96(skewedFtIsCurrency0));
        _approve(skewedHook, lp, address(ft));

        uint256 ftReserve = 899_516000000000000000;
        uint256 fiatReserve = 388_226000;
        uint256 fiatIn = 526_419894;

        ft.mint(lp, ftReserve);
        fundCNGN(lp, fiatReserve);
        (uint256 a0, uint256 a1) = skewedFtIsCurrency0 ? (ftReserve, fiatReserve) : (fiatReserve, ftReserve);
        _add(skewedHook, lp, address(0), a0, a1);

        uint256 dBefore = _dOf(skewedHook, 1, skewedFtIsCurrency0);

        ssAMMSwapRouter router = _router();
        fundCNGN(address(router), fiatIn);
        uint256 out = _swapExactIn(router, skewed, !skewedFtIsCurrency0, fiatIn);

        assertGt(out, 0, "the trade really happened");
        assertGe(_dOf(skewedHook, 1, skewedFtIsCurrency0), dBefore, "two wei of correction, not one");
    }

    /*  the guards  */

    /// @dev The pool has no tick liquidity at all -- the hook prices against its own
    /// reserves -- so a position minted into it would be silently unpriceable. Driven
    /// through the real `unlock` -> `modifyLiquidity` path, in BOTH directions, and the
    /// expected revert names the inner selector, so an unrelated failure inside v4 cannot
    /// satisfy it.
    function test_modifyLiquidityThroughThePoolManager_reverts() public {
        TickLiquidityRouter router = new TickLiquidityRouter(IPoolManager(Addresses.POOL_MANAGER));
        // Funded, so the mint the hook is refusing is one that would otherwise complete.
        ft.mint(address(router), FT_LEG);
        fundCNGN(address(router), FIAT_LEG);

        vm.expectRevert(
            _wrapped(
                address(hook),
                IHooks.beforeAddLiquidity.selector,
                abi.encodeWithSelector(BaseCustomAccounting.LiquidityOnlyViaHook.selector)
            )
        );
        router.modify(key, _tickParams(1e18));

        vm.expectRevert(
            _wrapped(
                address(hook),
                IHooks.beforeRemoveLiquidity.selector,
                abi.encodeWithSelector(BaseCustomAccounting.LiquidityOnlyViaHook.selector)
            )
        );
        router.modify(key, _tickParams(-1e18));
    }

    /// @dev Every callback is the PoolManager's to make. The pairing is the point: the same
    /// call reverts `Keeper__NotPoolManager` for anyone else and something else entirely for the
    /// PoolManager, so a guard that had been deleted would show up as the wrong reason rather
    /// than as a still-green test.
    function test_callbacks_revertForAnyoneButThePoolManager() public {
        ModifyLiquidityParams memory params = _tickParams(1e18);

        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeAddLiquidity(address(this), key, params, "");

        vm.prank(Addresses.POOL_MANAGER);
        vm.expectRevert(BaseCustomAccounting.LiquidityOnlyViaHook.selector);
        hook.beforeAddLiquidity(address(this), key, params, "");

        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeInitialize(address(this), key, 0);

        // Bound already, so the PoolManager gets past the guard and is refused by the
        // one-shot binding instead.
        vm.prank(Addresses.POOL_MANAGER);
        vm.expectRevert(BaseCustomAccounting.AlreadyInitialized.selector);
        hook.beforeInitialize(address(this), key, 0);

        SwapParams memory swap = SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0});
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeSwap(address(this), key, swap, "");

        // The same pairing on `beforeSwap`: the PoolManager gets past the guard and is
        // refused by the curve instead, on a pool nobody has funded. It reaches a REVERT
        // rather than a settlement, so this arm is not a live swap outside a lock.
        vm.prank(Addresses.POOL_MANAGER);
        vm.expectRevert(Errors.ssAMM__InsufficientReserves.selector);
        hook.beforeSwap(address(this), key, swap, "");
    }

    /// @dev `BaseCustomCurve.unlockCallback` is where the base moves reserves, so it is the
    /// callback with something to steal: the payload below is a well-formed withdrawal that pays
    /// the caller out of the hook's claims. This hook never unlocks (D115), so its callback refuses
    /// every payload from every caller, the PoolManager included.
    function test_unlockCallback_refusesAWithdrawalPayloadFromAnyone() public {
        _deposit(lp, FT_LEG, FIAT_LEG);
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);

        UnlockCallbackAttacker attacker = new UnlockCallbackAttacker(IPoolManager(Addresses.POOL_MANAGER), hook);
        // Negative amounts are the REMOVE arm of `BaseCustomCurve.unlockCallback`: burn the
        // hook's claims, then send the real tokens to `sender`.
        BaseCustomCurve.CallbackDataCustom memory payload = BaseCustomCurve.CallbackDataCustom({
            sender: address(attacker), amount0: -int128(int256(a0)), amount1: -int128(int256(a1))
        });

        // The attacker holds the lock, so the reserves really are spendable here and the
        // payload really would settle: burn the hook's claims, take the pair, net to zero
        // deltas. `ssAMM__NoUnlock` is what stands between it and the whole pool.
        vm.expectRevert(Errors.ssAMM__NoUnlock.selector);
        attacker.steal(payload);

        assertEq(ft.balanceOf(address(attacker)), 0, "no FT left the hook");
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(attacker)), 0, "and no fiat did either");
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0, a0, "reserve0 untouched");
        assertEq(r1, a1, "reserve1 untouched");
    }

    /// @dev The six callbacks whose permission bits are off. v4 never calls them, but the
    /// functions are external and anyone can, so they name themselves rather than returning
    /// a selector that would tell v4 an unimplemented hook had approved something -- and the
    /// PoolManager guard still runs first, which is what the `afterInitialize` pair pins.
    function test_unpermittedCallbacks_revertAsUnimplemented() public {
        ModifyLiquidityParams memory params = _tickParams(1e18);
        SwapParams memory swap = SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0});
        BalanceDelta zero = BalanceDelta.wrap(0);

        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.afterInitialize(address(this), key, 0, 0);

        vm.startPrank(Addresses.POOL_MANAGER);
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        hook.afterInitialize(address(this), key, 0, 0);
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        hook.afterAddLiquidity(address(this), key, params, zero, zero, "");
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        hook.afterRemoveLiquidity(address(this), key, params, zero, zero, "");
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        hook.afterSwap(address(this), key, swap, zero, "");
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        hook.beforeDonate(address(this), key, 0, 0, "");
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        hook.afterDonate(address(this), key, 0, 0, "");
        vm.stopPrank();
    }

    /*  helpers  */

    /// @dev v4 requires currency0 < currency1 by address, and FT is CREATEd at a
    /// nonce-dependent address, so which leg sorts first is discovered, never assumed --
    /// the same discipline `ViFiFactory._openvpAMM` uses on the other pool.
    function _keyFor(ssAMMHook h, address ftToken, address fiatToken, int24 tickSpacing)
        internal
        pure
        returns (PoolKey memory k, bool ftFirst)
    {
        (V4Currency c0, V4Currency c1) = ftToken < fiatToken
            ? (V4Currency.wrap(ftToken), V4Currency.wrap(fiatToken))
            : (V4Currency.wrap(fiatToken), V4Currency.wrap(ftToken));
        ftFirst = V4Currency.unwrap(c0) == ftToken;
        k = PoolKey({currency0: c0, currency1: c1, fee: SSAMM_FEE, tickSpacing: tickSpacing, hooks: IHooks(h)});
    }

    /// @dev A second FT that sorts against cNGN the opposite way to the fixture's, on its own
    /// mined hook and its own initialized pool. Deploying until the nonce lands one is how
    /// `Genesis.t.sol` reaches the ordering its own fixture did not take; there is no other
    /// way to choose a CREATE address.
    function _mirrorPool()
        internal
        returns (ssAMMHook mirrorHook, FT mirror, PoolKey memory mirrorKey, bool mirrorFtIsCurrency0)
    {
        for (uint256 i = 0; i < 64; i++) {
            mirror = new FT("Mirror NGN", "mNGN", address(this));
            if ((address(mirror) < Addresses.CNGN) != ftIsCurrency0) break;
            if (i == 63) revert("no FT address sorted the other way in 64 deployments");
        }
        mirrorFtIsCurrency0 = address(mirror) < Addresses.CNGN;
        assertTrue(mirrorFtIsCurrency0 != ftIsCurrency0, "the mirror pool sorts the other way");

        mirrorHook = _deployHookFor(SSAMM_A);
        (mirrorKey,) = _keyFor(mirrorHook, address(mirror), Addresses.CNGN, TICK_SPACING);
        _open(mirrorKey, _parityPriceX96(mirrorFtIsCurrency0));
    }

    /// @dev A quantity given as (FT, fiat) mapped onto the fixture pool's currency order.
    function _legs(uint256 ftAmount, uint256 fiatAmount) internal view returns (uint256 a0, uint256 a1) {
        return ftIsCurrency0 ? (ftAmount, fiatAmount) : (fiatAmount, ftAmount);
    }

    /// @dev The pool's opening price. v4 encodes amount1/amount0 in RAW units, so parity
    /// between an 18-dp and a 6-dp leg is 1e-12 or 1e12, never 1. Nothing here reads slot0
    /// except the base's own "is this pool open" check -- the hook prices against its own
    /// reserves -- but the pool has to be opened at a price that is not a lie about the pair.
    function _parityPriceX96(bool ftFirst) internal pure returns (uint160) {
        uint256 ratioX192 = ftFirst ? Math.mulDiv(1e6, Q192, 1e18) : Math.mulDiv(1e18, Q192, 1e6);
        return uint160(Math.sqrt(ratioX192));
    }

    /// @dev Approves one hook for both of a pool's legs: the named token and cNGN.
    function _approve(ssAMMHook h, address who, address token) internal {
        vm.startPrank(who);
        IERC20(token).approve(address(h), type(uint256).max);
        IERC20(Addresses.CNGN).approve(address(h), type(uint256).max);
        vm.stopPrank();
    }

    /// @dev The base's `AddLiquidityParams`, with `S_G`'s owner in `userInputSalt`.
    function _addParams(uint256 a0, uint256 a1, address to)
        internal
        view
        returns (BaseCustomAccounting.AddLiquidityParams memory)
    {
        return BaseCustomAccounting.AddLiquidityParams({
            amount0Desired: a0,
            amount1Desired: a1,
            amount0Min: 0,
            amount1Min: 0,
            deadline: block.timestamp,
            tickLower: 0,
            tickUpper: 0,
            userInputSalt: bytes32(uint256(uint160(to)))
        });
    }

    /// @dev The release's params: the owner in `userInputSalt`. `liquidity` is not read, since a
    /// release pays the owner's whole pending row.
    function _removeParams(address owner) internal view returns (BaseCustomAccounting.RemoveLiquidityParams memory) {
        return BaseCustomAccounting.RemoveLiquidityParams({
            liquidity: 0,
            amount0Min: 0,
            amount1Min: 0,
            deadline: block.timestamp,
            tickLower: 0,
            tickUpper: 0,
            userInputSalt: bytes32(uint256(uint160(owner)))
        });
    }

    /// @dev A call into a hook from its stand-in core, inside a lock the stand-in opens: the only
    /// caller and the only context the hook's liquidity doors admit (D115).
    /// @dev The first salt at which the beacon's proxy for `config` has the ssAMM's bits.
    function _mineConfig(HookBeacon beacon, bytes memory config) internal view returns (address at, uint256 salt) {
        bytes32 initCodeHash = Deploy.hookProxyInitCodeHash(address(beacon), config);
        for (;; salt++) {
            at = vm.computeCreate2Address(bytes32(salt), initCodeHash, address(beacon));
            if (uint160(at) & Hooks.ALL_HOOK_MASK == _ssammHookFlags()) return (at, salt);
        }
    }

    function _viaCore(ssAMMHook h, bytes memory data) internal returns (bytes memory) {
        return rentStub.run(address(h), data);
    }

    /// @dev Canon's two-step exit for `who`: cooldown, wait out `tau`, release. Returns the pair
    /// the release paid, in key order.
    function _withdraw(ssAMMHook h, address who, uint256 sharesOut) internal returns (uint256 out0, uint256 out1) {
        _viaCore(h, abi.encodeCall(h.requestRemoveLiquidity, (who, sharesOut)));
        vm.warp(h.unlockAt(who));
        BalanceDelta delta =
            abi.decode(_viaCore(h, abi.encodeCall(h.removeLiquidity, (_removeParams(who)))), (BalanceDelta));
        (out0, out1) = (uint256(uint128(delta.amount0())), uint256(uint128(delta.amount1())));
    }

    function _tickParams(int256 liquidityDelta) internal pure returns (ModifyLiquidityParams memory) {
        return ModifyLiquidityParams({
            tickLower: -TICK_SPACING, tickUpper: TICK_SPACING, liquidityDelta: liquidityDelta, salt: bytes32(0)
        });
    }

    /// @dev A deposit through the base's own `addLiquidity`, which returns a `BalanceDelta`
    /// rather than a share count -- so the mint is MEASURED off the ledger rather than taken
    /// from the call. The payer moves both legs onto the stand-in core, which approves the hook
    /// for them and deposits from inside its lock, as `MetaVifi` does. `to == address(0)`
    /// credits the payer.
    function _add(ssAMMHook h, address payer, address to, uint256 a0, uint256 a1) internal returns (uint256 minted) {
        address credited = to == address(0) ? payer : to;
        uint256 held = h.shares(credited);
        PoolKey memory k = h.poolKey();
        (address t0, address t1) = (V4Currency.unwrap(k.currency0), V4Currency.unwrap(k.currency1));
        vm.startPrank(payer);
        IERC20(t0).transfer(address(rentStub), a0);
        IERC20(t1).transfer(address(rentStub), a1);
        vm.stopPrank();
        rentStub.approve(t0, address(h), a0);
        rentStub.approve(t1, address(h), a1);
        _viaCore(h, abi.encodeCall(h.addLiquidity, (_addParams(a0, a1, credited))));
        return h.shares(credited) - held;
    }

    function _deposit(address who, uint256 ftAmount, uint256 fiatAmount) internal returns (uint256 minted) {
        (uint256 a0, uint256 a1) = _legs(ftAmount, fiatAmount);
        return _add(hook, who, address(0), a0, a1);
    }

    /// @dev A hook's ERC-6909 claim balance inside the PoolManager -- where the reserves
    /// actually sit.
    function _claims(ssAMMHook h, V4Currency currency) internal view returns (uint256) {
        return IPoolManager(Addresses.POOL_MANAGER).balanceOf(address(h), currency.toId());
    }

    function _router() internal returns (ssAMMSwapRouter) {
        return new ssAMMSwapRouter(IPoolManager(Addresses.POOL_MANAGER));
    }

    /// @dev The fixture pool's `D`, from the reserves the hook currently reports.
    function _currentD() internal view returns (uint256) {
        return _dOf(hook, SSAMM_A, ftIsCurrency0);
    }

    /// @dev Any hook's `D`. Every pool in this file pairs an 18-dp FT with the same 6-dp
    /// fiat, so `ftFirst` is all `_wad` needs to read its two legs.
    function _dOf(ssAMMHook h, uint256 a, bool ftFirst) internal view returns (uint256) {
        (uint256 r0, uint256 r1) = h.reserves();
        return ssAMMMath.d(_wad(true, r0, ftFirst), _wad(false, r1, ftFirst), a);
    }

    /// @dev `D` after a swap against `D` before it. The band is ASYMMETRIC and both edges are
    /// load-bearing.
    ///
    /// Below, NOTHING. `D` may not fall at all. `ssAMMMath.y` closes to within one wei of an
    /// irrational root and its flooring recurrence lands below that root about seven times in
    /// ten, which is the swapper's side; `_quote` raises the solved reserve back over it, so
    /// what is left is not a tolerance to absorb. This edge is the rounding rule itself --
    /// the residue stays protocol-side -- and a band that admitted one wei would be stating
    /// the leak rather than forbidding it.
    ///
    /// Above, one token unit of whichever leg the pool rounded, which is exactly the residue
    /// the floor and the ceil deliberately keep -- `slackWad` is zero when that leg is the
    /// 18-dp one, because then they keep nothing. This is the edge a constant-product quote
    /// breaks, and it breaks it by seven orders more than the whole band.
    function _assertDConserved(uint256 dBefore, uint256 slackWad, string memory what) internal view {
        uint256 dAfter = _currentD();
        assertGe(dAfter, dBefore, string.concat(what, ": D fell -- the residue left the pool"));
        assertLe(dAfter, dBefore + slackWad, string.concat(what, ": D rose past the rounding residue"));
    }

    /// @dev The price limit is the one a real router passes, not the hook's business: the
    /// hook zeroes the swap amount, so v4 never reaches its own limit check. Passing a valid
    /// one anyway means a hook that failed to zero it would fail HERE, loudly, rather than
    /// filling part of the trade out of tick liquidity that does not exist.
    function _swapExactIn(ssAMMSwapRouter router, PoolKey memory k, bool zeroForOne, uint256 amountIn)
        internal
        returns (uint256 amountOut)
    {
        BalanceDelta delta = router.swap(
            k,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            })
        );
        return uint256(int256(zeroForOne ? delta.amount1() : delta.amount0()));
    }

    function _swapExactOut(ssAMMSwapRouter router, PoolKey memory k, bool zeroForOne, uint256 amountOut)
        internal
        returns (uint256 amountIn)
    {
        BalanceDelta delta = router.swap(
            k,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: int256(amountOut),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            })
        );
        return uint256(-int256(zeroForOne ? delta.amount0() : delta.amount1()));
    }

    /// @dev Token units -> WAD, computed from the fixture's own knowledge of which leg is FT
    /// rather than from the hook's stored scale factors. A test that asked the contract for
    /// the scale it is being checked against would agree with it however wrong it was.
    function _wad(bool isCurrency0, uint256 amount, bool ftFirst) internal pure returns (uint256) {
        return isCurrency0 == ftFirst ? amount : amount * 1e12;
    }

    /// @dev v4 re-throws a reverting hook wrapped in `WrappedError`, so the inner selector has
    /// to be named or an unrelated failure inside the PoolManager would satisfy the
    /// expectation just as well.
    function _wrapped(address hookAddress, bytes4 callback, bytes memory inner) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            hookAddress,
            callback,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    function _wrappedSwap(bytes memory inner) internal view returns (bytes memory) {
        return _wrapped(address(hook), IHooks.beforeSwap.selector, inner);
    }
}
