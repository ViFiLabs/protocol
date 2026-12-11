// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";

import {LambdaFixture} from "./Lambda.t.sol";

import {MetaVifiHarness} from "./MetaVifiHarness.sol";

import {TestSwapper} from "./TestSwapper.sol";

import {ViFiFactory} from "src/ViFiFactory.sol";

import {ssAMMHook} from "src/hooks/ssAMMHook.sol";

import {IRateSource} from "src/interfaces/IRateSource.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";

import {PoolKey} from "v4-core/src/types/PoolKey.sol";

import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev A rate source with one settable rate per currency name, so one factory can admit currencies at
/// different oracle rates. Never stale, never pending.
contract ExitRateTable is IRateSource {
    mapping(bytes32 currencyId => uint256 value) internal rates;

    function set(string memory currencyName, uint256 value) external {
        rates[keccak256(bytes(currencyName))] = value;
    }

    function rate(bytes32 currencyId) external view returns (uint256) {
        return rates[currencyId];
    }

    function isBound(bytes32 currencyId) external view returns (bool) {
        return rates[currencyId] != 0;
    }

    function isStale(bytes32 currencyId) external view returns (bool) {
        return rates[currencyId] == 0;
    }

    function isPending(bytes32) external pure returns (bool) {
        return false;
    }
}

/// @dev Runs one exact-in contraction and classifies how it ends, restoring the state after it.
abstract contract ExactInProbe is ForkFixture {
    /// @dev `ok` is a clean exit; otherwise `short` is how many fiat wei the exercise lacked. Any revert
    /// other than `Core__ExerciseShortfall` reverts the probe, so a sweep never mistakes another failure for one.
    function _probe(TestSwapper swapper, bytes32 id, uint256 ftIn, address to)
        internal
        returns (bool ok, uint256 short)
    {
        uint256 snap = vm.snapshotState();
        try swapper.contraction(id, ftIn, to) returns (uint256) {
            ok = true;
        } catch (bytes memory err) {
            bytes memory reason = _unwrapHookRevert(err);
            require(
                bytes4(reason) == Errors.Core__ExerciseShortfall.selector, "probe: a revert other than the shortfall"
            );
            bytes memory args = new bytes(reason.length - 4);
            for (uint256 i = 0; i < args.length; i++) {
                args[i] = reason[i + 4];
            }
            (uint256 available, uint256 required) = abi.decode(args, (uint256, uint256));
            short = required - available;
        }
        vm.revertToState(snap);
    }

    /// @dev Exit sizes spread over (0, held], offset by an irregular term so they land on many residues.
    function _sweepSize(uint256 held, uint256 i, uint256 n) internal pure returns (uint256) {
        return held * i / n - (i * 7_919_000_000_000_017 % 1e18);
    }

    /// @dev Probes `n` sizes of `held` and returns how many reverted and the largest shortfall.
    function _sweep(TestSwapper swapper, bytes32 id, uint256 held, uint256 n)
        internal
        returns (uint256 failures, uint256 largestShort)
    {
        for (uint256 i = 1; i <= n; i++) {
            (bool ok, uint256 short) = _probe(swapper, id, _sweepSize(held, i, n), makeAddr("out"));
            if (!ok) {
                failures++;
                if (short > largestShort) largestShort = short;
            }
        }
    }
}

/// @dev Genesis at a chosen oracle rate and either token order, the shipped low rates included.
abstract contract LowRateExitFixture is ExactInProbe {
    uint256 internal constant PROVISION = 250_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant ORDER_TRIES = 12;

    /// @dev The fee rate every currency this fixture admits takes, WAD; a test sets it before admitting
    uint256 internal exitGamma = GAMMA;

    /// @dev The shipped TTD genesis: oracle rate 6.8, premium 1.5, both in WAD.
    uint256 internal constant TTD_RATE = 6.8e18;
    uint256 internal constant TTD_PREMIUM = 1.5e18;
    /// @dev A BRL-like rate, 5, with the premium at 5% of it.
    uint256 internal constant BRL_RATE = 5e18;
    uint256 internal constant BRL_PREMIUM = 0.25e18;

    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ExitRateTable internal table;

    function setUp() public virtual override {
        super.setUp();
        table = new ExitRateTable();
        meta = _deployGovernedHarness(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta, address(table));
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _create(string memory currencyName, uint256 rate, uint256 premium) internal returns (bytes32) {
        table.set(currencyName, rate);
        _fillFloat(2 * PROVISION);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: address(table),
                issuer: issuer,
                provision: PROVISION,
                premium: premium,
                buffer: BUFFER,
                gamma: exitGamma,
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
    }

    /// @dev Admits currencies named `<prefix>0`, `<prefix>1`, ... until one has the wanted token order. The
    /// order follows the token addresses, which follow the factory's nonce, so no name picks it. A currency
    /// that comes up in the other order is closed, which frees its place under the cap on live currencies.
    function _createInOrder(string memory prefix, uint256 rate, uint256 premium, bool ftIsCurrency0)
        internal
        returns (bytes32 id)
    {
        for (uint256 i = 0; i < ORDER_TRIES; i++) {
            id = _create(string.concat(prefix, vm.toString(i)), rate, premium);
            if (meta.currency(id).ftIsCurrency0 == ftIsCurrency0) return id;
            meta.cosignTermination(id);
            keeper.declareTermination(id);
        }
        revert("no currency came up in the wanted token order");
    }

    /// @dev Hands the router `usdcIn` of FT in `expansions` equal expansions.
    function _hold(bytes32 id, uint256 usdcIn, uint256 expansions) internal returns (uint256 held) {
        for (uint256 i = 0; i < expansions; i++) {
            fundUSDC(address(router), usdcIn);
            held += router.expansion(id, usdcIn, address(router));
        }
    }
}

/// @notice An exact-in contraction clears its exercise at any rate, token order and pool price.
/// @dev The exit buys back exactly the redemption tokens it exercises, and the pool charges the fiat for
/// them by rounding up and, across a tick-bitmap word edge, in more than one step. The exercise is covered
/// by what is left of the holder's fiat, so the buy-back is sized in whole dollars of redemption token, one
/// wei under the solver's root, which leaves that rounding room.
contract ContractionExactInLowRateTest is LowRateExitFixture {
    uint256 internal constant SWEEP_SIZES = 400;
    uint256 internal constant EXPANSIONS = 4;
    uint256 internal constant EXPAND_IN = 20_000e6;

    function _assertSweepClears(string memory prefix, uint256 rate, uint256 premium, bool ftIsCurrency0) internal {
        bytes32 id = _createInOrder(prefix, rate, premium, ftIsCurrency0);
        uint256 held = _hold(id, EXPAND_IN, EXPANSIONS);
        (uint256 failures, uint256 largestShort) = _sweep(router, id, held, SWEEP_SIZES);
        assertEq(failures, 0, "no exact-in size reverts the exercise");
        assertEq(largestShort, 0, "so no shortfall is left");
    }

    /// @notice At the TTD rate, no sampled exact-in size reverts, with FT as currency0.
    function test_contraction_exactIn_clearsAtTheTtdRateFtFirst() public {
        _assertSweepClears("TTA", TTD_RATE, TTD_PREMIUM, true);
    }

    /// @notice The same sweep with FT as currency1.
    function test_contraction_exactIn_clearsAtTheTtdRateFtSecond() public {
        _assertSweepClears("TTB", TTD_RATE, TTD_PREMIUM, false);
    }

    /// @notice At a BRL-like rate, no sampled exact-in size reverts, with FT as currency0.
    function test_contraction_exactIn_clearsAtABrlLikeRateFtFirst() public {
        _assertSweepClears("BRA", BRL_RATE, BRL_PREMIUM, true);
    }

    /// @notice The same sweep with FT as currency1.
    function test_contraction_exactIn_clearsAtABrlLikeRateFtSecond() public {
        _assertSweepClears("BRB", BRL_RATE, BRL_PREMIUM, false);
    }

    /// @notice 1e9 wei under the whole output of a fresh 2,000,000 USDC expansion exits, at both low rates and
    /// both token orders.
    /// @dev A holder who exits a round balance has no size to adjust, and at low rates the rounding the
    /// pool charges can run several wei, not one.
    function test_contraction_exactIn_clearsJustUnderTheOutputOfATwoMillionExpansion() public {
        for (uint256 i = 0; i < 4; i++) {
            bool low = i < 2;
            bytes32 id = _createInOrder(
                string.concat("TWO", vm.toString(i)),
                low ? BRL_RATE : TTD_RATE,
                low ? BRL_PREMIUM : TTD_PREMIUM,
                i % 2 == 0
            );
            uint256 held = _hold(id, 2_000_000e6, 1);
            (bool ok, uint256 short) = _probe(router, id, held - 1e9, makeAddr("out"));
            assertTrue(ok, "the exit clears its exercise");
            assertEq(short, 0, "with no shortfall");
        }
    }

    /// @notice Across the shipped rate range, price and size, an exact-in exit never reverts.
    /// @dev Bounds the oracle rate over about 5 to 1,500 and the opening premium (and so the vpAMM price)
    /// over 2% to 30% of it, then a holding and an exit size up to the whole holding. Every run admits a
    /// currency on the fork and expands into it, which measured 0.4 to 0.7 seconds a run, so the runs are
    /// capped at 64.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_contraction_exactIn_clearsAcrossRatesAndSizes(
        uint256 rate,
        uint256 premiumPct,
        uint256 usdcIn,
        uint256 sizeSeed,
        bool ftIsCurrency0
    ) public {
        rate = bound(rate, 5e18, 1_500e18);
        premiumPct = bound(premiumPct, 2, 30);
        usdcIn = bound(usdcIn, 1_000e6, 40_000e6);
        bytes32 id = _createInOrder("FZZ", rate, rate * premiumPct / 100, ftIsCurrency0);
        uint256 held = _hold(id, usdcIn, 1);
        uint256 size = bound(sizeSeed, 1e15, held);
        (bool ok, uint256 short) = _probe(router, id, size, makeAddr("out"));
        assertTrue(ok, "the exact-in exit clears its exercise");
        assertEq(short, 0, "with no shortfall");
    }
}

/// @dev The state Cyfrin's report reaches through ordinary calls: the oracle at lambda one half and ten
/// round trips, then one expansion that lifts the vpAMM price just above a tick-bitmap word edge, so the
/// exit of that holding crosses the edge.
contract ContractionExactInWordEdgeTest is LambdaFixture, ExactInProbe {
    using PoolIdLibrary for PoolKey;

    /// @dev The size of the last expansion, USDC (6 decimals): after the ten round trips it leaves the
    /// vpAMM price just above the word edge at tick -46_080.
    uint256 internal constant EDGE_EXPANSION = 3_320e6;

    /// @dev The tick of that word edge and how far above it the price may sit for the exit to cross it
    int24 internal constant WORD_EDGE_TICK = -46_080;
    int24 internal constant WORD_EDGE_BAND = 100;

    function setUp() public override(LambdaFixture, ForkFixture) {
        LambdaFixture.setUp();
    }

    function _parentState() internal returns (bytes32 id, uint256 ft) {
        id = _genesis();
        src.setRate(DEVALUED_RATE);
        for (uint256 i = 0; i < 10; i++) {
            uint256 f = _expansion(id, 2_000e6, address(router));
            router.contraction(id, f, makeAddr("actor"));
        }
        ft = _expansion(id, EDGE_EXPANSION, address(router));
        (, int24 tick,,) =
            StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), meta.currency(id).vpammKey.toId());
        assertTrue(
            tick > WORD_EDGE_TICK && tick < WORD_EDGE_TICK + WORD_EDGE_BAND, "the price sits just above the word edge"
        );
    }

    /// @notice The exit of the whole holding clears in the state that reverted it.
    function test_contraction_exactIn_clearsTheHoldingAtTheWordEdge() public {
        (bytes32 id, uint256 ft) = _parentState();
        (bool ok, uint256 short) = _probe(router, id, ft, makeAddr("out"));
        assertTrue(ok, "the exit clears its exercise");
        assertEq(short, 0, "with no shortfall");
    }

    /// @notice Sizes just under the whole holding, and sizes across it, all clear.
    function test_contraction_exactIn_sweepsClearAtTheWordEdge() public {
        (bytes32 id, uint256 ft) = _parentState();
        uint256 nearFailures;
        for (uint256 i = 0; i < 200; i++) {
            (bool ok,) = _probe(router, id, ft - (ft / 100_000) * i, makeAddr("out"));
            if (!ok) nearFailures++;
        }
        assertEq(nearFailures, 0, "no size within 0.2% below the whole holding reverts");
        (uint256 acrossFailures,) = _sweep(router, id, ft, 200);
        assertEq(acrossFailures, 0, "no size across the holding reverts");
        uint256 stepFailures;
        for (uint256 i = 0; i < 50; i++) {
            (bool ok,) = _probe(router, id, ft - i, makeAddr("out"));
            if (!ok) stepFailures++;
        }
        assertEq(stepFailures, 0, "no size within 49 wei of the whole holding reverts");
    }
}
