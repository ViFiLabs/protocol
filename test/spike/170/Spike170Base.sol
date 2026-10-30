// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console2} from "forge-std/console2.sol";
import {ForkFixture} from "../../ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {FT} from "src/tokens/FT.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {StableFeeConfig} from "@stablepair/stable/interfaces/IStableFeeConfiguration.sol";
import {StableBook} from "./StableBook.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";

/// @dev The fork's surface, declared here because the hook is built with solc 0.8.26 and this file with 0.8.30.
interface ISpikeHook {
    function initialize(address admin, address poolInitializer, address configManager) external;
    function initializePool(PoolKey calldata poolKey, uint160 sqrtPriceX96, StableFeeConfig calldata feeConfig)
        external
        returns (int24);
    function getFee(PoolKey calldata key) external view returns (uint24 feeE6ZeroForOne, uint24 feeE6OneForZero);
    function setViFi(address book, address core) external;
    function bindCurrency(PoolKey calldata key, bytes32 id) external;
    function updateFeeConfig(PoolId poolId, StableFeeConfig calldata feeConfig) external;
    function parityOf(PoolKey calldata key) external view returns (uint160);

    error FeeConfigOutOfBounds(uint24 k, uint24 optimalFeeE6, uint8 targetMultiplier);
    error NotParity(uint160 sqrtPriceX96, uint160 parity);
    error ReferenceLocked(uint160 referenceSqrtPriceX96);
}

/// @dev The book without its width bounds, for the measurements at +-2% and full range.
contract WideStableBook is StableBook {
    constructor(IPoolManager pm, uint256 lock) StableBook(pm, lock) {}

    function _checkHalfWidth(int24) internal pure override {}
}

/// @dev Stands in for the core: counts the theta syncs the hook sends.
contract ThetaCounter {
    uint256 public calls;
    bytes32 public last;

    function syncTheta(bytes32 id) external {
        calls++;
        last = id;
    }
}

/// @dev Swaps through the PoolManager for both hooks and settles from its own balance.
contract SpikeRouter is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable pm;

    constructor(IPoolManager p) {
        pm = p;
    }

    function swap(PoolKey calldata key, bool zeroForOne, int256 amountSpecified) external returns (BalanceDelta) {
        return abi.decode(pm.unlock(abi.encode(key, zeroForOne, amountSpecified)), (BalanceDelta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(pm), "not pm");
        (PoolKey memory key, bool zeroForOne, int256 amount) = abi.decode(data, (PoolKey, bool, int256));
        BalanceDelta d = pm.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amount,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        _resolve(key.currency0);
        _resolve(key.currency1);
        return abi.encode(d);
    }

    function _resolve(V4Currency leg) internal {
        int256 owed = pm.currencyDelta(address(this), leg);
        if (owed < 0) {
            pm.sync(leg);
            IERC20(V4Currency.unwrap(leg)).transfer(address(pm), uint256(-owed));
            pm.settle();
        } else if (owed > 0) {
            pm.take(leg, address(this), uint256(owed));
        }
    }
}

/// @dev A liquidity caller that is not the book, to show the gate refuses it.
contract OutsideLiquidity is IUnlockCallback {
    IPoolManager internal immutable pm;

    constructor(IPoolManager p) {
        pm = p;
    }

    function add(PoolKey calldata key, int24 lower, int24 upper) external {
        pm.unlock(abi.encode(key, lower, upper));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory key, int24 lower, int24 upper) = abi.decode(data, (PoolKey, int24, int24));
        pm.modifyLiquidity(
            key, ModifyLiquidityParams({tickLower: lower, tickUpper: upper, liquidityDelta: 1e18, salt: 0}), ""
        );
        return "";
    }
}

/// @title Spike170Base
/// @notice Shared setup for the issue #170 spike: Uniswap's StablePairHook (forked) against `ssAMMHook` at
/// A = 1,000, on the same Issuer seed, on a Base fork.
/// @dev Run with `FOUNDRY_FFI=false`, since this suite compiles third-party code.
abstract contract Spike170Base is ForkFixture {
    uint256 internal constant SEED_FT = 100_000e18;
    uint256 internal constant SEED_FIAT = 100_000e6;
    uint256 internal constant SCALE = 1e12; // cNGN 6 dp to WAD
    uint256 internal constant Q192 = 1 << 192;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant FULL = 887_272; // TickMath.MAX_TICK: the book clamps it to the full range

    // Uniswap's USDC/USDT mainnet config, the baseline for R6
    uint24 internal constant K_UNISWAP = 11_744_051; // 0.7 in Q24
    uint24 internal constant OPTIMAL_FEE_E6 = 7; // 0.07 bps
    uint8 internal constant TARGET_MULTIPLIER = 100;
    // The same decay per second on Base (2 s blocks) as 0.7 per Ethereum block, the R6 launch value
    uint24 internal constant K_BASE = 15_808_946; // 0.9423 in Q24

    FT internal ft;
    bool internal ftFirst;
    SpikeRouter internal router;
    ThetaCounter internal counter;
    ISpikeHook internal spHook;
    address internal curator = makeAddr("curator");

    function setUp() public override {
        super.setUp();
        ft = new FT("FT-NGN", "NGNV", address(this));
        ftFirst = address(ft) < Addresses.CNGN;
        ft.mint(address(this), 100 * SEED_FT);
        fundCNGN(address(this), 100 * SEED_FIAT);
        router = new SpikeRouter(IPoolManager(Addresses.POOL_MANAGER));
        counter = new ThetaCounter();
        spHook = _deployStablePairHook();
    }

    /*  setup  */

    function _deployStablePairHook() internal returns (ISpikeHook) {
        address impl = deployCode("ViFiStablePairHook.sol:ViFiStablePairHook", abi.encode(Addresses.POOL_MANAGER));
        uint160 flags = Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
            | Hooks.AFTER_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG;
        address proxy = address((uint160(uint256(keccak256("spike170.hook"))) & ~Hooks.ALL_HOOK_MASK) | flags);
        bytes memory init = abi.encodeCall(ISpikeHook.initialize, (address(this), address(this), curator));
        deployCodeTo("ERC1967Proxy.sol:ERC1967Proxy", abi.encode(impl, init), proxy);
        return ISpikeHook(proxy);
    }

    function _parity() internal view returns (uint160) {
        uint256 ratioX192 = ftFirst ? Math.mulDiv(1e6, Q192, 1e18) : Math.mulDiv(1e18, Q192, 1e6);
        return uint160(Math.sqrt(ratioX192));
    }

    function _currencies() internal view returns (V4Currency c0, V4Currency c1) {
        return ftFirst
            ? (V4Currency.wrap(address(ft)), V4Currency.wrap(Addresses.CNGN))
            : (V4Currency.wrap(Addresses.CNGN), V4Currency.wrap(address(ft)));
    }

    function _seedAmounts() internal view returns (uint256 a0, uint256 a1) {
        return ftFirst ? (SEED_FT, SEED_FIAT) : (SEED_FIAT, SEED_FT);
    }

    /// @dev Today's ssAMM at A = 1,000, seeded by the Issuer
    function _openSsamm() internal returns (PoolKey memory key) {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        (V4Currency c0, V4Currency c1) = _currencies();
        key = PoolKey({currency0: c0, currency1: c1, fee: 0, tickSpacing: 60, hooks: IHooks(address(h))});
        IPoolManager(Addresses.POOL_MANAGER).initialize(key, _parity());
        _bindToRentStub(h);
        (uint256 a0, uint256 a1) = _seedAmounts();
        IERC20(V4Currency.unwrap(c0)).transfer(address(rentStub), a0);
        IERC20(V4Currency.unwrap(c1)).transfer(address(rentStub), a1);
        rentStub.approve(V4Currency.unwrap(c0), address(h), a0);
        rentStub.approve(V4Currency.unwrap(c1), address(h), a1);
        rentStub.run(
            address(h),
            abi.encodeCall(
                h.addLiquidity,
                (BaseCustomAccounting.AddLiquidityParams({
                        amount0Desired: a0,
                        amount1Desired: a1,
                        amount0Min: 0,
                        amount1Min: 0,
                        deadline: block.timestamp,
                        tickLower: 0,
                        tickUpper: 0,
                        userInputSalt: bytes32(uint256(uint160(issuer)))
                    }))
            )
        );
    }

    /// @dev A StablePair pool with one book position of half-width `halfWidth` ticks around parity
    function _openStablePair(int24 halfWidth, uint24 optimalFeeE6, uint24 k)
        internal
        returns (PoolKey memory key, StableBook book)
    {
        (V4Currency c0, V4Currency c1) = _currencies();
        key = PoolKey({
            currency0: c0,
            currency1: c1,
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: 1,
            hooks: IHooks(address(spHook))
        });
        uint160 p0 = _parity();
        spHook.initializePool(
            key,
            p0,
            StableFeeConfig({
                k: k, optimalFeeE6: optimalFeeE6, targetMultiplier: TARGET_MULTIPLIER, referenceSqrtPriceX96: p0
            })
        );
        spHook.bindCurrency(key, "NGN");
        book = halfWidth <= 50
            ? new StableBook(IPoolManager(Addresses.POOL_MANAGER), SSAMM_TAU)
            : new WideStableBook(IPoolManager(Addresses.POOL_MANAGER), SSAMM_TAU);
        spHook.setViFi(address(book), address(counter));
        book.open(key, halfWidth);
        ft.approve(address(book), type(uint256).max);
        IERC20(Addresses.CNGN).approve(address(book), type(uint256).max);
        (uint256 a0, uint256 a1) = _seedAmounts();
        book.add(address(this), issuer, a0, a1);
    }

    function _open(uint256 config) internal returns (PoolKey memory key, StableBook book, string memory name) {
        if (config == 0) return (_openSsamm(), StableBook(address(0)), "ssAMM A=1000");
        int24[4] memory widths = [int24(10), 50, 200, FULL];
        string[4] memory names = ["SP +-0.1%", "SP +-0.5%", "SP +-2%", "SP full"];
        (key, book) = _openStablePair(widths[config - 1], OPTIMAL_FEE_E6, K_UNISWAP);
        name = names[config - 1];
    }

    /*  swaps  */

    /// @dev Exact input. Returns the output in WAD and the gas of the router call.
    function _swapIn(PoolKey memory key, bool ftIn, uint256 amountIn)
        internal
        returns (uint256 outWad, uint256 gasUsed)
    {
        IERC20 inToken = ftIn ? IERC20(address(ft)) : IERC20(Addresses.CNGN);
        IERC20 outToken = ftIn ? IERC20(Addresses.CNGN) : IERC20(address(ft));
        inToken.transfer(address(router), amountIn);
        uint256 before = outToken.balanceOf(address(router));
        uint256 g = gasleft();
        router.swap(key, ftIn == ftFirst, -int256(amountIn));
        gasUsed = g - gasleft();
        uint256 out = outToken.balanceOf(address(router)) - before;
        outWad = ftIn ? out * SCALE : out;
    }

    /// @dev Exact output of `fiatOut` cNGN for FT. Returns the FT paid.
    function _buyFiat(PoolKey memory key, uint256 fiatOut) internal returns (uint256 ftPaid) {
        ft.transfer(address(router), 10 * SEED_FT);
        uint256 before = ft.balanceOf(address(router));
        router.swap(key, ftFirst, int256(fiatOut));
        ftPaid = before - ft.balanceOf(address(router));
    }

    function _log(string memory a, string memory b, uint256 x, uint256 y) internal pure {
        console2.log(string.concat(a, " | ", b, " | ", vm.toString(x), " | ", vm.toString(y)));
    }
}
