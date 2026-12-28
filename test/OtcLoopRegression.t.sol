// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The best repeated loop a trader found against the desk at launch size, replayed: with the reverse
/// price at the old operating rule (98% of the launch street price) it earns, and with the setter's reference floor
/// (99.2%) it does not, at 5%, 10%, 25% and 35% capacity
/// @dev One NGN currency of 1,000,000 USDC provision at 20 bps and a 5% premium, as the search ran it. Each plan is
/// the best one that search found at its capacity, for one trader who starts with no fiat: buy through the desk's
/// forward door, push the street price down with a second buy, hold, and sell everything back through the reverse
/// door or the exit. The trader's result is the USDC received less the USDC spent, once every fiat token is sold.
/// The search is not replayed, only its four plans
/// @dev The float is a billion USDC. The search ran before the desk's cap on its effect on nav() existed, and that
/// cap is 5 bps of nav(), so at the launch float of 2,000,000 USDC it clips these fills and every plan loses at 98%
/// as well. A float this large leaves the cap out of the way, and the old-rule results then match the search's to
/// the unit: 963.397072, 2121.768895 and 4790.723765 USDC at 5%, 10% and 25%
contract OtcLoopRegressionTest is ForkFixture {
    struct Plan {
        uint256 fwdBps; // USDC bought first, bps of the provision
        uint256 pushBps; // USDC bought in the same block after that
        uint256 sellPct; // share of the fiat sold at the end of the hold
        uint256 holdSec;
        uint256 waitSec;
    }

    bytes4 internal constant REVERSE_BELOW_REFERENCE =
        bytes4(keccak256("Core__OtcReverseBelowReference(uint256,uint256)"));
    bytes4 internal constant FORWARD_CAPACITY_TOO_HIGH =
        bytes4(keccak256("Core__OtcForwardCapacityTooHigh(uint256,uint256)"));
    bytes4 internal constant HUB_TOO_HIGH = bytes4(keccak256("Core__OtcHubTooHigh(uint256,uint256)"));

    uint256 internal constant GENESIS_FLOAT = 1_000_000_000e6;
    uint256 internal constant PROVISION = 1_000_000e6;
    uint256 internal constant LAUNCH_FEE = 0.002e18;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The capacity cap the setter enforces, in bps of the provision
    uint256 internal constant CAP_BPS = 2_500;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    address internal rateSource;
    bytes32 internal id;
    uint256 internal s0;
    uint256 internal premium;

    /// @dev The trader's USDC received less spent
    int256 internal usd;

    function setUp() public virtual override {
        super.setUp();
        premium = NGN_GENESIS_RATE * 500 / 10_000;
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: premium,
                buffer: BUFFER,
                gamma: LAUNCH_FEE,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING,
                thetaMin: THETA_MIN
            })
        );
        // the loops hold for up to 90 days: the rate stays fresh, as the search ran it
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        s0 = _pR(meta, id) + _rho(meta, id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _nextBlock() internal {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
    }

    function _warp(uint256 secs) internal {
        if (secs > 2) {
            vm.roll(block.number + 1);
            vm.warp(vm.getBlockTimestamp() + secs);
        }
    }

    function _fiat() internal view returns (uint256) {
        return meta.currency(id).ft.balanceOf(address(router));
    }

    function _buy(uint256 usdIn) internal {
        if (usdIn < 1e6) return;
        fundUSDC(address(router), usdIn);
        try router.expansion(id, usdIn, address(router)) returns (uint256) {
            usd -= int256(usdIn);
        } catch {}
    }

    function _sell(uint256 fiatIn) internal returns (uint256 got) {
        if (fiatIn < 1e18) return 0;
        try router.contraction(id, fiatIn, address(router)) returns (uint256 usdc) {
            usd += int256(usdc);
            got = usdc;
        } catch {}
    }

    /// @dev The lowest forward floor at which the parked FT above it, valued at the opening street price, is worth
    /// at most capUsd USDC, rounded as the setter rounds
    function _floorForCapacity(uint256 capUsd) internal view returns (uint256 hi) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 zF0 = GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
        uint256 lo;
        hi = 1e18;
        if (Math.ceilDiv(c.zF * 1e18, (c.genesisOr + c.premium) * USDC_TO_WAD) <= capUsd) return 0;
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            uint256 backed = c.zF - Math.mulDiv(mid, zF0, 1e18);
            if (Math.ceilDiv(backed * 1e18, (c.genesisOr + c.premium) * USDC_TO_WAD) > capUsd) lo = mid;
            else hi = mid;
        }
    }

    /// @dev The Curator and the Allocator size the desk to capBps of the provision: the hub, and the forward floor
    function _sizeTo(uint256 capBps) internal {
        uint256 capUsd = PROVISION * capBps / 10_000;
        meta.pushToHub(id, capUsd);
        meta.setOtcFloors(id, _floorForCapacity(capUsd), 0);
    }

    /// @dev The reverse floor at the served rate: the rate plus the premium, less four fees, rounded up
    function _floor() internal view returns (uint256) {
        return Math.ceilDiv((IRateSource(rateSource).rate(id) + premium) * (1e18 - 4 * LAUNCH_FEE), 1e18);
    }

    /// @dev One cycle of the loop, then everything left is sold. Returns the trader's USDC received less spent.
    /// The prices are posted once, at the start, through the setter or past it
    function _loop(Plan memory p, uint256 pFwd, uint256 pRev, bool viaSetter) internal returns (int256) {
        usd = 0;
        _nextBlock();
        if (viaSetter) meta.setOtcPrices(id, pFwd, pRev);
        else OtcRawPost.post(address(meta), id, pFwd, pRev);
        _nextBlock();
        _nextBlock();
        _buy(PROVISION * p.fwdBps / 10_000);
        _buy(PROVISION * p.pushBps / 10_000);
        _nextBlock();
        _warp(p.holdSec);
        _nextBlock();
        _sell(_fiat() * p.sellPct / 100);
        _warp(p.waitSec);
        _nextBlock();
        uint256 left = _fiat();
        if (left > 0 && _sell(left) == 0) {
            uint256 chunk = left / 8;
            for (uint256 k = 0; k < 8; k++) {
                uint256 held = _fiat();
                if (held == 0) break;
                _sell(held < chunk ? held : chunk);
                _nextBlock();
            }
        }
        assertEq(_fiat(), 0, "the trader sold every fiat token");
        return usd;
    }

    /// @dev The old rule's price earns, the floor's price does not
    function _replay(uint256 capBps, Plan memory p) internal {
        _sizeTo(capBps);
        uint256 snap = vm.snapshotState();

        uint256 oldRule = s0 * 9_800 / 10_000;
        int256 oldResult = _loop(p, s0, oldRule, false);
        emit log_named_int("old rule result, USDC 6 dp", oldResult);
        assertGt(oldResult, 0, "not vacuous: the loop earns with the reverse price at 98%");
        vm.revertToState(snap);

        uint256 floor = _floor();
        assertApproxEqAbs(floor, Math.ceilDiv(s0 * 992, 1_000), 1, "the floor is 99.2% of the launch street price");
        if (capBps <= CAP_BPS) {
            vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, oldRule, floor));
            meta.setOtcPrices(id, s0, oldRule);
        }
        int256 guarded = _loop(p, s0, floor, capBps <= CAP_BPS);
        emit log_named_int("guarded result, USDC 6 dp", guarded);
        assertLe(guarded, 0, "the loop earns nothing with the reverse price at the floor");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The four capacities                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_loop_at5PercentCapacity() public {
        _replay(500, Plan({fwdBps: 1_148, pushBps: 912, sellPct: 100, holdSec: 5_616_000, waitSec: 2}));
    }

    function test_loop_at10PercentCapacity() public {
        _replay(1_000, Plan({fwdBps: 2_497, pushBps: 0, sellPct: 0, holdSec: 3_888_000, waitSec: 3_456_000}));
    }

    function test_loop_at25PercentCapacity() public {
        _replay(2_500, Plan({fwdBps: 1_888, pushBps: 2_169, sellPct: 0, holdSec: 6_912_000, waitSec: 604_800}));
    }

    /// @dev Past the cap the setter refuses the post whatever its price: the forward capacity first, then the hub.
    /// The loop is replayed past the setter to show the reverse floor alone also holds it at zero
    function test_loop_at35PercentCapacity() public {
        _sizeTo(3_500);
        uint256 capUsd = PROVISION * CAP_BPS / 10_000;
        DataTypes.Currency memory c = meta.currency(id);
        uint256 forwardCapacity =
            Math.ceilDiv((c.zF - _floorAtSizing(c)) * 1e18, (c.genesisOr + c.premium) * USDC_TO_WAD);
        vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, forwardCapacity, capUsd));
        meta.setOtcPrices(id, s0, _floor());
        meta.setOtcFloors(id, 1e18, 0);
        vm.expectRevert(abi.encodeWithSelector(HUB_TOO_HIGH, c.hU, capUsd));
        meta.setOtcPrices(id, 0, _floor());
        meta.setOtcFloors(id, _floorForCapacity(PROVISION * 3_500 / 10_000), 0);

        Plan memory p = Plan({fwdBps: 3_128, pushBps: 1_938, sellPct: 0, holdSec: 6_912_000, waitSec: 604_800});
        uint256 snap = vm.snapshotState();
        int256 oldResult = _loop(p, s0, s0 * 9_800 / 10_000, false);
        emit log_named_int("old rule result, USDC 6 dp", oldResult);
        assertGt(oldResult, 0, "not vacuous: the loop earns with the reverse price at 98%");
        vm.revertToState(snap);
        int256 guarded = _loop(p, s0, _floor(), false);
        emit log_named_int("guarded result, USDC 6 dp", guarded);
        assertLe(guarded, 0, "the loop earns nothing with the reverse price at the floor");
    }

    /// @dev The forward capacity the setter reads for the floor the sizing step set
    function _floorAtSizing(DataTypes.Currency memory c) internal view returns (uint256) {
        uint256 zF0 = GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
        return Math.mulDiv(meta.otc(id).floorZF, zF0, 1e18);
    }
}
