// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {MetaVifi} from "src/MetaVifi.sol";

import {ViFiFactory} from "src/ViFiFactory.sol";

import {TestSwapper} from "./TestSwapper.sol";

import {ssAMMHook} from "src/hooks/ssAMMHook.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";

import {PoolKey} from "v4-core/src/types/PoolKey.sol";

import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";

import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";

import {TickMath} from "v4-core/src/libraries/TickMath.sol";

import {Hooks} from "v4-core/src/libraries/Hooks.sol";

import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";

import {IHooks} from "v4-core/src/interfaces/IHooks.sol";

import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";

import {DataTypes} from "src/utils/DataTypes.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Drives `PoolManager.donate` the way any third party can: its own `unlock`, its own
/// callback, its own tokens. `PoolManager.donate` has no gate of its own, so the donor is a bare
/// contract with no protocol privileges, and the vpAMM hook is what refuses it.
/// @dev It settles what the donation owes rather than relying on a sweep: `donate` returns the
/// caller's delta and the two legs are charged straight out of this contract's balance.
contract Donor is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager poolManager_) {
        poolManager = poolManager_;
    }

    function donate(PoolKey memory key, uint256 amount0, uint256 amount1) external {
        poolManager.unlock(abi.encode(key, amount0, amount1));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory key, uint256 amount0, uint256 amount1) = abi.decode(data, (PoolKey, uint256, uint256));
        poolManager.donate(key, amount0, amount1, "");
        _settle(key.currency0);
        _settle(key.currency1);
        return "";
    }

    function _settle(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return;
        uint256 pay = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).transfer(address(poolManager), pay);
        poolManager.settle();
    }
}

/// @notice The vpAMM keeps its reserves in the hook's ledger, so the PoolManager holds no liquidity, no
/// position and no fee growth for it. A donation is the only call that could have credited fee growth to a
/// position, and the hook refuses every donation, so the mark reads reserves and no fees.
/// @dev The tests that measured how a donation's growth reached the mark are gone with the surface they drove:
/// no call can donate to the vpAMM, and reaching that state would mean fabricating it.
contract PositionFeesTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    TestSwapper internal router;
    Donor internal donor;
    address internal rateSource;

    // `Expansion.t.sol`'s genesis sizing, reused rather than re-derived: the same currency
    // whose registration, mint and swap paths that suite already proves.
    /// @dev ABOVE `PROVISION` BY THE BUFFER FLOOR, which is what makes this genesis fundable at
    /// all. `MetaVifi.deployableFloat()` holds back `navL() / 100` (canon's OQ-4 hardcoded
    /// minimum, `mechanism-mechanics/vault.md` Layer 2), and before any currency exists `navL()`
    /// IS this float -- so a float seeded at exactly the provision refuses its own genesis.
    /// `p + p / 99` is the smallest seed whose deployable slice is exactly `p`, which keeps
    /// `PROVISION` below meaning what it meant before the floor landed.
    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        donor = new Donor(IPoolManager(Addresses.POOL_MANAGER));
        meta.setVault(lp);
        factory = _deployFactory(meta);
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

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return _admit(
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
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev An expansion is how FT reaches a third party at all: the mint leg is paid to `to`,
    /// so the donor ends up holding tokens it bought rather than tokens it was handed. That is
    /// the honest way to fund a donation, and it is why `deal` is not used on the FT here.
    function _fundDonorWithFt(bytes32 id, uint256 usdcIn) internal returns (uint256 ftHeld) {
        fundUSDC(address(router), usdcIn);
        ftHeld = router.expansion(id, usdcIn, address(donor));
    }

    /// @dev The pool's own `feeGrowthInside` over the full range of the pool's tick spacing.
    function _feeGrowthInside(bytes32 id) internal view returns (uint256 fg0, uint256 fg1) {
        DataTypes.Currency memory c = meta.currency(id);
        int24 spacing = c.vpammKey.tickSpacing;
        (fg0, fg1) = IPoolManager(Addresses.POOL_MANAGER)
            .getFeeGrowthInside(c.vpammKey.toId(), TickMath.minUsableTick(spacing), TickMath.maxUsableTick(spacing));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*               donate is shut, and fees stay zero           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice An unprivileged donor holding real FT is refused by the vpAMM hook, and the pool keeps no
    /// liquidity, no fee growth and no core position across swaps and the refused donation.
    /// @dev The donor holds no role and bought its FT through an expansion, so the refusal is the hook's alone.
    function test_donate_isRefusedAndThePoolManagerHoldsNoLiquidityOrFees() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        _assertNoTickLiquidity(id, "at genesis");

        uint256 ftHeld = _fundDonorWithFt(id, EXPAND_IN);
        // A second expansion only to put a second vpAMM swap on the record; its FT is not used.
        _fundDonorWithFt(id, EXPAND_IN);
        _assertNoTickLiquidity(id, "after two swaps");
        (uint256 reserve0, uint256 reserve1) = IvpAMMHook(address(c.vpammKey.hooks)).reserves(c.vpammKey.toId());

        (uint256 a0, uint256 a1) = c.ftIsCurrency0 ? (ftHeld, uint256(0)) : (uint256(0), ftHeld);
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(c.vpammKey.hooks),
                IHooks.beforeDonate.selector,
                abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMDonation.selector, address(donor)),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        donor.donate(c.vpammKey, a0, a1);

        _assertNoTickLiquidity(id, "after the refused donation");
        (uint256 after0, uint256 after1) = IvpAMMHook(address(c.vpammKey.hooks)).reserves(c.vpammKey.toId());
        assertEq(after0, reserve0, "the refused donation left reserve0");
        assertEq(after1, reserve1, "and reserve1");
        assertEq(pm.getLiquidity(c.vpammKey.toId()), 0, "the PoolManager holds no liquidity for the pool");
    }

    /// @dev The PoolManager's tick-side state for the vpAMM is all zero: pool liquidity, global and in-range fee
    /// growth, and the core's would-be full-range position
    function _assertNoTickLiquidity(bytes32 id, string memory when_) internal view {
        DataTypes.Currency memory c = meta.currency(id);
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        assertEq(pm.getLiquidity(c.vpammKey.toId()), 0, string.concat("pool liquidity ", when_));
        (uint256 g0, uint256 g1) = pm.getFeeGrowthGlobals(c.vpammKey.toId());
        assertEq(g0 + g1, 0, string.concat("global fee growth ", when_));
        (uint256 fg0, uint256 fg1) = _feeGrowthInside(id);
        assertEq(fg0 + fg1, 0, string.concat("fee growth inside ", when_));
        (uint128 liquidity, uint256 last0, uint256 last1) = _position(id);
        assertEq(uint256(liquidity) + last0 + last1, 0, string.concat("the core's position ", when_));
    }

    /// @dev The core's would-be full-range position at salt `0`: its liquidity and last-settled fee growth
    function _position(bytes32 id) internal view returns (uint128 liquidity, uint256 last0, uint256 last1) {
        DataTypes.Currency memory c = meta.currency(id);
        int24 spacing = c.vpammKey.tickSpacing;
        (liquidity, last0, last1) = IPoolManager(Addresses.POOL_MANAGER)
            .getPositionInfo(
                c.vpammKey.toId(),
                address(meta),
                TickMath.minUsableTick(spacing),
                TickMath.maxUsableTick(spacing),
                bytes32(0)
            );
    }
}
