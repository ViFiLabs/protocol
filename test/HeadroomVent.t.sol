// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice A vent caller with no fiat, no role and no starting dollars beyond the fee it pays. In one
/// PoolManager lock it contracts fiat it does not hold, vents the headroom the dip exposes, and expands
/// the same fiat back, so the whole dip lives inside flash accounting
/// @dev The contraction pays its fiat input out of the PoolManager's own balance and the expansion hands
/// the same amount back, so the lock closes with nothing owed in fiat and a few dollars owed in USDC. The
/// callback settles those from this contract's balance, which the test funds with the budget the fee needs
contract HeadroomFlashVenter is IUnlockCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable meta;

    constructor(MetaVifi meta_) {
        meta = meta_;
        poolManager = IPoolManager(address(meta_.poolManager()));
    }

    /// @param id The currency
    /// @param fiat The fiat amount contracted and expanded back, 18 dp
    /// @return vented The dollars `convertExcessHeadroom` moved to the hub, USDC 6 dp
    function run(bytes32 id, uint256 fiat) external returns (uint256 vented) {
        return abi.decode(poolManager.unlock(abi.encode(id, fiat)), (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "HeadroomFlashVenter: not the PoolManager");
        (bytes32 id, uint256 fiat) = abi.decode(data, (bytes32, uint256));
        DataTypes.Currency memory c = meta.currency(id);
        bool ftIsCurrency0 = V4Currency.unwrap(c.varqKey.currency0) == address(c.ft);

        // The dip: fiat in exact-in, dollars credited, no fiat held.
        _swap(c.varqKey, ftIsCurrency0, -int256(fiat));
        uint256 vented = meta.convertExcessHeadroom(id);
        // The restore: the same fiat out exact-out, which closes the fiat leg to zero.
        _swap(c.varqKey, !ftIsCurrency0, int256(fiat));

        V4Currency usdcLeg = ftIsCurrency0 ? c.varqKey.currency1 : c.varqKey.currency0;
        int256 owed = poolManager.currencyDelta(address(this), usdcLeg);
        if (owed < 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , owed is strictly negative here
            uint256 amount = uint256(-owed);
            poolManager.sync(usdcLeg);
            IERC20(V4Currency.unwrap(usdcLeg)).safeTransfer(address(poolManager), amount);
            poolManager.settle();
        }
        return abi.encode(vented);
    }

    function _swap(PoolKey memory key, bool zeroForOne, int256 amountSpecified) internal {
        poolManager.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
    }
}

/// @notice The vent after a supply dip, as a bounded acceptance (Cyfrin #31). `convertExcessHeadroom` measures
/// the excess against the redemption supply at call time, so after a contraction anyone can move headroom that
/// the following expansion needs into the hub. The vented dollars stay inside the currency's escrow, no value is
/// lost, and the caller pays for the dip it needs: both fees of the round trip
/// @dev The bound asserted below: the vent of a dip of `d` USDC moves `e = (rrMax - 1) * d`, and the round trip
/// that makes the dip and restores the fiat costs at least `2 * gamma * d`, so the cost is at least
/// `2 * gamma * e / (rrMax - 1)`. At a `gamma` of 20 bps and an `rrMax` of 1.5 that is 0.8% of `e`
contract HeadroomVentTest is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The holder's entry, USDC 6 dp: the Cyfrin proof of concept's 40,000 USDC position
    uint256 internal constant HOLDER_USDC = 40_000e6;

    /// @dev The USDC an actor starts with beyond its position, to pay the round trip's fees, 6 dp
    uint256 internal constant FEE_BUDGET = 1_000_000e6;

    /// @dev The launch fee, WAD: 20 bps
    uint256 internal constant LAUNCH_GAMMA = 0.002e18;

    /// @dev The dip sizes the fuzz draws, in bps of the holder's fiat: from 1% (a 400 USDC dip, whose vent is
    /// well above a raw unit) to the whole position
    uint256 internal constant MIN_DIP_BPS = 100;
    uint256 internal constant WHOLE_BPS = 10_000;

    /// @dev The cost share per vented dollar at the launch fee and the fixture cap: `2 * gamma / (rrMax - 1)`
    uint256 internal constant LAUNCH_COST_SHARE = 0.008e18;

    /// @dev Raw USDC units the measured cost may fall under the bound by. The retained leg rounds up and each
    /// fee rounds up, so the vent and the fees can each differ from the exact figure by a unit; a run with no
    /// tolerance at all passed too
    uint256 internal constant COST_ROUNDING = 2;

    /// @dev The share of the PoolManager's fiat balance a flash dip may take, as a divisor. The whole balance is
    /// refused by a hair, so the dip stays at half
    uint256 internal constant FLASH_LIMIT_DIVISOR = 2;

    /// @dev Raw USDC units the escrow may sit from where it started after two round trips and the returns. The
    /// largest drift a run measured was 4
    uint256 internal constant RESTORE_ROUNDING = 8;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    address internal rateSource;

    /// @dev One currency's books at a moment
    struct Snap {
        uint256 eU; // sU + qU + bU + hU
        uint256 sU;
        uint256 hU;
        uint256 sR; // redemption supply, USDC 6 dp
        uint256 nav; // nav(), WAD
    }

    /// @dev What one dip, vent and restore did, with the actor's cost
    struct Trip {
        uint256 vented;
        uint256 cost;
        uint256 dip; // the redemption supply the contraction took out, USDC 6 dp
        Snap start;
        Snap dipped;
        Snap vent;
        Snap end;
    }

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _create(uint256 gamma) internal returns (bytes32 id) {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev A currency whose escrow sits at the cap and whose router holds a 40,000 USDC position: the
    /// holder expands, then the first vent takes the genesis excess the expansion left
    function _atCap(uint256 gamma) internal returns (bytes32 id) {
        id = _create(gamma);
        fundUSDC(address(router), HOLDER_USDC + FEE_BUDGET);
        router.expansion(id, HOLDER_USDC, address(router));
        assertGt(meta.convertExcessHeadroom(id), 0, "the genesis excess is vented first");
    }

    function _snap(bytes32 id) internal view returns (Snap memory s) {
        DataTypes.Currency memory c = meta.currency(id);
        s = Snap({eU: c.sU + c.qU + c.bU + c.hU, sU: c.sU, hU: c.hU, sR: c.rt.totalSupply() / 1e12, nav: meta.nav()});
    }

    function _held(bytes32 id) internal view returns (uint256) {
        return meta.currency(id).ft.balanceOf(address(router));
    }

    /// @dev The fiat a dip of `dipBps` of `limit` contracts
    function _dipFiat(uint256 limit, uint256 dipBps) internal pure returns (uint256) {
        return Math.mulDiv(limit, bound(dipBps, MIN_DIP_BPS, WHOLE_BPS), WHOLE_BPS);
    }

    /// @dev The most fiat a lock with no fiat of its own can contract: the PoolManager's balance, which the
    /// VARQ hook takes the input from
    function _flashLimit(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return Math.min(c.ft.balanceOf(Addresses.POOL_MANAGER) / FLASH_LIMIT_DIVISOR, _held(id));
    }

    /// @dev The Allocator's defend cap now, USDC 6 dp: its share of `E_U`
    function _defendCap(bytes32 id) internal view returns (uint256) {
        return _snap(id).eU * DEFEND_CAP_BPS / WHOLE_BPS;
    }

    /// @dev What the bound asks of an actor that vented `e`: `2 * gamma * e / (rrMax - 1)`, USDC 6 dp
    function _costBound(uint256 gamma, uint256 e) internal view returns (uint256) {
        return Math.mulDiv(2 * gamma, e, RR_MAX - 1e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The vent after a dip                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The holder's round trip: contract `fiat`, let an unprivileged keeper vent, expand the same `fiat`
    /// back exact-out. The router's USDC delta is the actor's whole cost, since its fiat returns to the unit
    function _holderTrip(bytes32 id, uint256 fiat) internal returns (Trip memory t) {
        IERC20 usdc = IERC20(Addresses.USDC);
        uint256 usdcBefore = usdc.balanceOf(address(router));
        uint256 fiatBefore = _held(id);
        t.start = _snap(id);

        router.contraction(id, fiat, address(router));
        t.dipped = _snap(id);
        t.dip = t.start.sR - t.dipped.sR;

        vm.prank(makeAddr("keeper"));
        t.vented = meta.convertExcessHeadroom(id);
        t.vent = _snap(id);

        router.expand(id, int256(fiat), address(router));
        t.end = _snap(id);

        assertEq(_held(id), fiatBefore, "the exact-out expansion returns the fiat to the unit");
        t.cost = usdcBefore - usdc.balanceOf(address(router));
    }

    /// @dev The assertions every vent satisfies, whoever made the dip
    function _assertVentEffect(Trip memory t, uint256 gamma) internal view {
        assertGt(t.vented, 0, "not vacuous: the dip exposed excess");
        assertEq(t.vent.eU, t.dipped.eU, "the vent conserves E_U to the unit");
        assertEq(t.vent.hU, t.dipped.hU + t.vented, "the hub took exactly what the vent moved");
        assertEq(t.vent.sU, t.dipped.sU - t.vented, "and the escrow gave up exactly it");
        assertGe(t.vent.nav, t.dipped.nav, "nav() does not fall at the vent");
        assertGe(t.end.eU, t.start.eU, "the round trip leaves E_U no lower: the actor's fees stay in it");
        assertGe(t.end.nav, t.start.nav, "and nav() no lower");
        assertGe(
            t.cost + COST_ROUNDING, _costBound(gamma, t.vented), "the actor pays at least 2 * gamma * e / (rrMax - 1)"
        );
    }

    /// @notice Cyfrin's case on the real core, at the launch fee: the whole position contracts, the vent
    /// moves half the dip, and the expansion that follows finds that much less headroom. The control is the
    /// same state with no dip, where nothing vents
    function test_vent_afterTheHoldersDipMovesHalfTheDipToTheHubAtAFeeOfAboutThe0Point8Percent() public {
        bytes32 id = _atCap(LAUNCH_GAMMA);
        uint256 hubBefore = meta.currency(id).hU;

        Trip memory t = _holderTrip(id, _held(id));

        _assertVentEffect(t, LAUNCH_GAMMA);
        assertApproxEqAbs(t.vented, t.dip / 2, 2, "the vent is (rrMax - 1) of the dip");
        assertEq(meta.currency(id).hU, hubBefore + t.vented, "the hub keeps the vented dollars");
        assertLt(t.end.sU - t.end.sR, t.start.sU - t.start.sR, "the round trip leaves less headroom than it found");
        assertGe(
            (t.cost + COST_ROUNDING) * 1e18 / t.vented,
            LAUNCH_COST_SHARE,
            "each vented dollar cost at least 0.8% at 20 bps"
        );
    }

    /// @notice The control: at the cap, with no dip, there is nothing to vent
    function test_vent_atTheCapWithNoDipVentsNothing() public {
        bytes32 id = _atCap(LAUNCH_GAMMA);
        vm.expectPartialRevert(Errors.Core__HeadroomWithinCap.selector);
        meta.convertExcessHeadroom(id);
    }

    /// @notice Across the fee and the size of the dip, an actor that dips with its own fiat and vents pays at
    /// least `2 * gamma * e / (rrMax - 1)`, the vent conserves `E_U`, and `nav()` does not fall
    /// @dev Each run admits a currency on the fork, so the runs are capped
    /// @dev Unoptimized, 64 runs took 2.35 seconds, so the default profile is capped at 32.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_vent_afterAHolderDipCostsTheActorAtLeastTheBound(uint256 gammaSeed, uint256 dipSeed) public {
        uint256 gamma = bound(gammaSeed, 0, MAX_GAMMA);
        bytes32 id = _atCap(gamma);

        Trip memory t = _holderTrip(id, _dipFiat(_held(id), dipSeed));

        _assertVentEffect(t, gamma);
    }

    /// @notice The same bound for an actor with no fiat, no role and no capital but the fee: the dip, the
    /// vent and the restore all run inside one PoolManager lock
    /// @dev Unoptimized, 64 runs took 2.32 seconds, so the default profile is capped at 32.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_vent_afterAFlashDipCostsTheActorAtLeastTheBound(uint256 gammaSeed, uint256 dipSeed) public {
        uint256 gamma = bound(gammaSeed, 0, MAX_GAMMA);
        bytes32 id = _atCap(gamma);
        uint256 fiat = _dipFiat(_flashLimit(id), dipSeed);

        HeadroomFlashVenter venter = new HeadroomFlashVenter(meta);
        IERC20 usdc = IERC20(Addresses.USDC);
        fundUSDC(address(venter), FEE_BUDGET);
        Trip memory t;
        t.start = _snap(id);

        t.vented = venter.run(id, fiat);

        t.end = _snap(id);
        t.cost = FEE_BUDGET - usdc.balanceOf(address(venter));
        assertGt(t.vented, 0, "not vacuous: the flash dip exposed excess");
        assertEq(meta.currency(id).hU, t.start.hU + t.vented, "the hub took exactly what the vent moved");
        assertEq(t.end.eU - t.start.eU, t.cost, "E_U gained the actor's fees and nothing else");
        assertGe(t.end.nav, t.start.nav, "nav() does not fall");
        assertGe(t.cost + COST_ROUNDING, _costBound(gamma, t.vented), "the flash actor pays at least the bound");
    }

    /// @notice The refill sequence. The Allocator-only principal refills the first vent inside the defend cap.
    /// A second round trip vents again, and the second refill in the same window reverts `Core__DefendCapExceeded`
    /// whenever the two together pass the cap. The Allocator then refills up to the cap and a Curator returns
    /// the rest, which charges no budget. At the end the hub holds what it held before the first dip
    /// @dev Unoptimized, 64 runs took 2.51 seconds, so the default profile is capped at 32.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_vent_allocatorRefillsInsideTheCapAndTheCuratorReturnsTheRest(uint256 gammaSeed, uint256 dipSeed)
        public
    {
        bytes32 id = _atCap(bound(gammaSeed, 0, MAX_GAMMA));
        address allocator = makeAddr("ventAllocator");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, 0);
        address curator = makeAddr("ventCurator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        uint256 fiat = _dipFiat(_held(id), dipSeed);
        Snap memory start = _snap(id);

        uint256 e1 = _holderTrip(id, fiat).vented;
        assertLe(e1, _defendCap(id), "one round trip fits the cap");
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, e1);
        assertEq(meta.defendSpentOf(id), e1, "the Allocator's first refill is charged");

        uint256 e2 = _holderTrip(id, fiat).vented;
        uint256 spent = e1;
        uint256 cap = _defendCap(id);
        if (spent + e2 > cap) {
            vm.prank(allocator);
            vm.expectRevert(abi.encodeWithSelector(Errors.Core__DefendCapExceeded.selector, e2, spent, cap));
            meta.deployHubToHeadroom(id, e2);
            vm.prank(allocator);
            meta.deployHubToHeadroom(id, cap - spent);
            spent = cap;
        } else {
            vm.prank(allocator);
            meta.deployHubToHeadroom(id, e2);
            spent += e2;
        }
        assertEq(meta.defendSpentOf(id), spent, "the Allocator's spend is what it moved, never past the cap");

        uint256 rest = meta.currency(id).hU - start.hU;
        vm.prank(curator);
        meta.deployHubToHeadroom(id, rest);

        assertEq(meta.defendSpentOf(id), spent, "the Curator's return charges no budget");
        assertEq(meta.currency(id).hU, start.hU, "every vented dollar is back in headroom");
        assertApproxEqAbs(meta.currency(id).sU, start.sU, RESTORE_ROUNDING, "and the escrow stands where it started");
    }
}
