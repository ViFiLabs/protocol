// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Test} from "@forge-std/Test.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {OutsiderSwapper} from "./OutsiderSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice An outsider that tries every pool operation on a currency's vpAMM key at random sizes:
/// swaps in both directions, exact-in and exact-out, settled as tokens or as ERC-6909 claims,
/// liquidity adds and donations. The door refuses each one, so none of them reaches the pool.
/// @dev A refusal is the expected outcome, so the calls are made with a low-level `call` and a
/// success is recorded rather than reverted on, for the reason `ssAMMInvariant.t.sol` gives: a
/// reverting assertion inside a handler is discarded under `fail_on_revert = false`.
contract vpAMMOutsiderHandler is Test {
    OutsiderSwapper public outsider;
    PoolKey internal key;

    /// @notice Set if any outsider operation on the vpAMM went through.
    bool public ghost_reachedThePool;

    constructor(OutsiderSwapper outsider_, PoolKey memory key_) {
        outsider = outsider_;
        key = key_;
    }

    function swap(uint256 sizeSeed, bool zeroForOne, bool exactOut, bool toClaims) external {
        int256 size = int256(bound(sizeSeed, 1, 1_000e18));
        int256 amountSpecified = exactOut ? size : -size;
        _try(
            toClaims
                ? abi.encodeCall(outsider.swapToClaims, (key, zeroForOne, amountSpecified))
                : abi.encodeCall(outsider.swap, (key, zeroForOne, amountSpecified))
        );
    }

    function addLiquidity(uint256 liquiditySeed) external {
        _try(abi.encodeCall(outsider.addLiquidity, (key, uint128(bound(liquiditySeed, 1, 1e24)))));
    }

    function donate(uint256 amount0Seed, uint256 amount1Seed) external {
        _try(abi.encodeCall(outsider.donate, (key, bound(amount0Seed, 0, 1_000e18), bound(amount1Seed, 0, 1_000e18))));
    }

    function _try(bytes memory call) internal {
        (bool ok,) = address(outsider).call(call);
        if (ok) ghost_reachedThePool = true;
    }
}

/// @notice The outsider-swap property as an invariant: across any sequence of outsider pool operations on a
/// currency's vpAMM, `navL()`, which the vifiUSDC strategy reports, never moves.
/// @dev The only ways left to move the vpAMM price are the core's own swaps, inside a paid
/// `expansion` or `contraction`, and those are the live-mark brackets the 2026-09-27 no-gate ruling
/// accepts. They are not handler actions here.
contract vpAMMHookInvariantTest is ForkFixture {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    MetaVifi internal metaVifi;
    vpAMMOutsiderHandler internal handler;
    uint256 internal navAtGenesis;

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
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        bytes32 id = _admit(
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

        DataTypes.Currency memory c = metaVifi.currency(id);
        OutsiderSwapper outsider = new OutsiderSwapper(IPoolManager(Addresses.POOL_MANAGER));
        // Both legs in depth, so a refusal is the door's and never an unfunded call.
        deal(address(c.ft), address(outsider), 1_000_000e18);
        deal(address(c.rt), address(outsider), 1_000_000e18);
        handler = new vpAMMOutsiderHandler(outsider, c.vpammKey);
        navAtGenesis = metaVifi.navL();

        // One fixed sender: a random one per call is an uncached archive read each time on
        // the fork. See ssAMMInvariantTest.setUp.
        targetSender(makeAddr("invariantSender"));
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](3);
        selectors[0] = vpAMMOutsiderHandler.swap.selector;
        selectors[1] = vpAMMOutsiderHandler.addLiquidity.selector;
        selectors[2] = vpAMMOutsiderHandler.donate.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice No outsider operation ever reached the pool.
    function invariant_noOutsiderReachesThevpAMM() public view {
        assertFalse(handler.ghost_reachedThePool(), "an outsider operation went through the door");
    }

    /// @notice And `navL()` reads what it read at genesis, whatever the outsider tried.
    function invariant_outsidersNeverMoveNavL() public view {
        assertEq(metaVifi.navL(), navAtGenesis, "an outsider moved navL()");
    }
}
