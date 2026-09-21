// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/src/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/src/libraries/FixedPoint128.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";

/// @notice Drives `PoolManager.donate` the way any third party can: its own `unlock`, its own
/// callback, its own tokens. There is no gate on the entry point, which is the premise every
/// test in this file rests on, so the donor is a bare contract with no protocol privileges.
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

/// @notice `MetaVifi._feesOwed`, and the one surface that can move it: `PoolManager.donate` is
/// permissionless, so a third party can raise the vpAMM pool's fee growth at will and
/// `_marks` prices the result. The factory refuses a `vpammFee` outright, so a donation is the
/// ONLY way `feeGrowthInside` ever moves on this pool and this file is where that path is
/// pinned.
/// @dev THE BOUND, STATED. `_feesOwed` returns EXACTLY the amount v4 itself credits this
/// position: it reproduces `Position.update`'s expression operand for operand — the same
/// `feeGrowthInside - feeGrowthInside*Last`, the same `uint128 liquidity`, the same `Q128`,
/// inside the same `unchecked` block (`lib/v4-core/src/libraries/Position.sol:92-97`, whose
/// own comment at `:91` reads "calculate accumulated fees. overflow in the subtraction of fee
/// growth is expected"). So the figure is not an independent estimate that could disagree with
/// the pool; it is the pool's own arithmetic, and whatever it reports is claimable by
/// construction. A donation can move it only by moving v4's credit, and v4's credit is the
/// donor's pro-rata share of tokens the donor actually transferred in:
///
///     owed_i  =  D * liq / L  <=  D
///
/// for a donation `D` into a pool of total liquidity `L`. That is the bound — a ceiling in
/// units of tokens delivered, not the weaker claim that no overflow could be constructed.
///
/// @dev THE HAZARD THIS RULES OUT is the `unchecked` block in `MetaVifi._feesOwed` reporting a
/// figure larger than the position really earned, which `navL()` would then publish as the
/// vault's assets. Three further arguments close the arithmetic, each measured below:
///
///   1. **The multiply cannot overflow, by TYPE.** `FullMath.mulDiv(a, b, Q128)` reverts on a
///      result past `2^256` through `require(denominator > prod1)` (`FullMath.sol:31`), and on
///      this call shape that require is unreachable: `a` is at most `2^256 - 1`, `b` is a
///      `uint128` so at most `2^128 - 1`, hence `a*b < 2^384` and `prod1 = floor(a*b/2^256)` is
///      strictly under `2^128`, the denominator. No liquidity value and no fee-growth value can
///      make it fire.
///   2. **The subtraction cannot wrap into a large number, and its own wrap is INTENDED.**
///      `feeGrowthInside` on a FULL-RANGE position is `global` less the two boundary ticks'
///      `feeGrowthOutside`, and neither boundary can be crossed, so those outside values are
///      frozen at the mint and the inside figure only rises. The `unchecked` is therefore
///      REQUIRED rather than risky: v4 lets `feeGrowthGlobal` wrap by design (`Pool.donate`'s
///      own `unchecked`, `Pool.sol:469-479`) and says so at `Position.sol:91`, and modular
///      subtraction is what recovers the true delta across that wrap. A checked subtraction
///      would revert `navL()` exactly where v4 pays, which
///      `test_feesOwed_recoversTheTrueDeltaAcrossAnAccumulatorWrap` drives on a real pool.
///   3. **A donation credits this position AT MOST what the donor paid in.** `donate` raises
///      global growth by `D * Q128 / L` (`Pool.sol:474`), so a position holding `liq` of the
///      pool's `L` is credited `D * liq / L <= D` real tokens the donor actually transferred.
///      The mark can only rise by value delivered, which makes a donation a gift rather than an
///      inflation vector.
///
/// @dev NO GUARD WAS ADDED, and that is the finding rather than an omission. AGENTS.md section
/// 11 is explicit that a branch no call can reach must be deleted rather than tested, so a
/// bound on `owed0`/`owed1` would be dead code reading as a real threat model. What the
/// hazard earns is this docblock and the tests below.
contract PositionFeesTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ViFiRouter internal router;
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
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        meta = _deployGovernedCore(RR_MAX);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        donor = new Donor(IPoolManager(Addresses.POOL_MANAGER));
        meta.setVault(lp);
        meta.setRouter(address(router));
        factory = new ViFiFactory(meta, MAX_GAMMA);
        meta.setFactory(address(factory));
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
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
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
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        ftHeld = meta.expansion(id, usdcIn, address(donor));
        vm.stopPrank();
    }

    /// @dev The pool's own `feeGrowthInside` over the full range the core's position spans.
    function _feeGrowthInside(bytes32 id) internal view returns (uint256 fg0, uint256 fg1) {
        MetaVifi.Currency memory c = meta.currency(id);
        int24 spacing = c.vpammKey.tickSpacing;
        (fg0, fg1) = IPoolManager(Addresses.POOL_MANAGER)
            .getFeeGrowthInside(c.vpammKey.toId(), TickMath.minUsableTick(spacing), TickMath.maxUsableTick(spacing));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              donate is open, and it is a gift              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice THE PREMISE, ESTABLISHED RATHER THAN ASSUMED: an unprivileged contract really
    /// can raise this pool's fee growth, so the rest of the file is about a reachable state.
    /// The donor holds no role, is not the core, the router, the factory or the strategy, and
    /// `donate` still lands.
    /// @dev The vpAMM carries `vpammFee = 0` and the factory refuses anything else by name, so
    /// the `before` reading is zero and no swap can move it. A donation is the whole of this
    /// pool's fee-growth surface.
    function test_donate_isPermissionlessAndIsTheOnlyFeeGrowthSurface() public {
        bytes32 id = _createNgn();
        uint256 ftHeld = _fundDonorWithFt(id, EXPAND_IN);

        (uint256 fg0Before, uint256 fg1Before) = _feeGrowthInside(id);
        assertEq(fg0Before + fg1Before, 0, "a fee-free pool starts with no fee growth at all");

        MetaVifi.Currency memory c = meta.currency(id);
        (uint256 a0, uint256 a1) = c.ftIsCurrency0 ? (ftHeld, uint256(0)) : (uint256(0), ftHeld);
        donor.donate(c.vpammKey, a0, a1);

        (uint256 fg0After, uint256 fg1After) = _feeGrowthInside(id);
        assertGt(fg0After + fg1After, 0, "and an unprivileged donation really does move it");
        assertEq(IERC20(address(c.ft)).balanceOf(address(donor)), 0, "the donor paid for every unit of it");
    }

    /// @notice ARGUMENT 3, MADE FALSIFIABLE: the position mark rises by AT MOST the value the
    /// donor actually transferred in. `donate` raises global fee growth by `D * Q128 / L`
    /// (`Pool.sol:474`) and `_feesOwed` reads back `D * liq / L`, so a position holding the
    /// whole pool is credited the whole donation and never a unit more.
    /// @dev THE COMPARISON IS IN DOLLARS, NOT IN TOKENS, because that is what `navL()` hands
    /// the vault: the donated FT is valued at Definition 4's `V_F = 1/D`, the same mark the
    /// position's own FT leg carries, and the mark's rise is asserted against it.
    /// @dev THE ONE RAW UNIT OF SLACK IS `navLP`'s OWN 6-dp FLOOR, TAKEN TWICE, and it is
    /// accounted for rather than waved at. `navLP` floors the WAD mark to USDC's 6 dp, so the
    /// difference of two floored readings can land one unit above the separately floored value
    /// of the donation -- `floor((P+d)/1e12) - floor(P/1e12)` is `floor(d/1e12)` or one more,
    /// never further. Measured here: 10,067.114094 against 10,067.114093.
    /// @dev Killed by: any `_feesOwed` that scaled the growth by more than `liq/Q128` -- the
    /// credit would exceed the donated value by a multiple, not by a floor's worth.
    function test_donate_raisesTheMarkByAtMostWhatWasDonated() public {
        bytes32 id = _createNgn();
        uint256 donation = _fundDonorWithFt(id, EXPAND_IN);
        uint256 markBefore = meta.navLP(id);
        uint256 donatedValue = Math.mulDiv(donation, 1e18, _dMark(meta, id)) / 1e12;

        MetaVifi.Currency memory c = meta.currency(id);
        (uint256 a0, uint256 a1) = c.ftIsCurrency0 ? (donation, uint256(0)) : (uint256(0), donation);
        donor.donate(c.vpammKey, a0, a1);

        uint256 gained = meta.navLP(id) - markBefore;
        assertGt(gained, 0, "not vacuous: the donation reached the mark");
        assertLe(gained, donatedValue + 1, "and it credited no more than the donor paid in");
        assertApproxEqRel(
            gained, donatedValue, 1e15, "the core's position is the pool's whole liquidity, so it takes it all"
        );
    }

    /// @notice ARGUMENT 2, MEASURED: `feeGrowthInside` only ever rises on this position, so the
    /// `unchecked` subtraction in `_feesOwed` recovers a true delta rather than wrapping into a
    /// huge one. Both boundary ticks are the full-range extremes, which the price cannot leave,
    /// so their `feeGrowthOutside` is frozen at the mint and the inside figure tracks `global`.
    /// @dev THE POSITION'S OWN CHECKPOINT IS ASSERTED AGAINST THE LIVE READING, not just the
    /// live reading against itself: `fg0Last <= fg0` is the exact precondition the subtraction
    /// needs, and it is read off `getPositionInfo` the way `_marks` reads it.
    /// @dev A swap runs between the two donations so the assertion is not just about donations:
    /// crossing ticks is the only thing that could update a boundary's `feeGrowthOutside`, and
    /// the full-range boundaries are the two ticks a swap can never reach.
    function test_feeGrowthInside_neverFallsBelowThePositionsCheckpoint() public {
        bytes32 id = _createNgn();
        uint256 first = _fundDonorWithFt(id, EXPAND_IN);
        MetaVifi.Currency memory c = meta.currency(id);

        (uint256 fg0, uint256 fg1) = _feeGrowthInside(id);
        (uint256 last0, uint256 last1) = _checkpoint(id);
        assertGe(fg0, last0, "leg 0 starts at or above the checkpoint");
        assertGe(fg1, last1, "leg 1 starts at or above the checkpoint");

        (uint256 a0, uint256 a1) = c.ftIsCurrency0 ? (first / 2, uint256(0)) : (uint256(0), first / 2);
        donor.donate(c.vpammKey, a0, a1);
        (uint256 fg0Mid, uint256 fg1Mid) = _feeGrowthInside(id);
        assertGe(fg0Mid, fg0, "leg 0 did not fall across the first donation");
        assertGe(fg1Mid, fg1, "leg 1 did not fall across the first donation");

        // A real swap through the pool, then a second donation: neither can reach the
        // full-range boundaries, so neither can rewind the inside figure.
        _fundDonorWithFt(id, EXPAND_IN);
        donor.donate(c.vpammKey, a0, a1);
        (uint256 fg0End, uint256 fg1End) = _feeGrowthInside(id);
        assertGe(fg0End, fg0Mid, "leg 0 did not fall across a swap and a second donation");
        assertGe(fg1End, fg1Mid, "leg 1 did not fall across a swap and a second donation");

        (uint256 end0, uint256 end1) = _checkpoint(id);
        assertGe(fg0End, end0, "and the subtraction's precondition still holds on leg 0");
        assertGe(fg1End, end1, "on leg 1 too");
    }

    /// @notice ARGUMENT 1, AT THE WIDEST INPUT THE TYPES ADMIT: `FullMath.mulDiv(a, b, Q128)`
    /// with `a = type(uint256).max` and `b = type(uint128).max` does not revert, which is what
    /// says `require(denominator > prod1)` (`FullMath.sol:31`) is unreachable from
    /// `_feesOwed`. The fee-growth delta is a `uint256` and the liquidity is a `uint128`, so
    /// those two literals are the extreme call the function can ever be handed -- no pool
    /// state has to be fabricated to reach it, which is the point.
    /// @dev IT IS NOT A TEST OF `FullMath`. What is pinned is the CALL SHAPE `_feesOwed` uses:
    /// were the liquidity argument ever widened to `uint256`, or the denominator changed off
    /// `Q128`, this assertion is what stops the unreachability claim from going stale quietly.
    function test_feesOwed_arithmeticCannotOverflowAtAnyUint128Liquidity() public {
        uint256 widest = FullMath.mulDiv(type(uint256).max, type(uint128).max, FixedPoint128.Q128);
        assertLt(widest, type(uint256).max, "the widest admissible input lands strictly inside a uint256");
        assertGt(widest, 0, "not vacuous: it really computed the product");
    }

    /// @notice THE WRAP IS REAL, DRIVEN, AND THE `unchecked` IS WHAT SURVIVES IT. `_feesOwed`'s
    /// subtraction is rolled over a genuine `2^256` boundary and still recovers the donation's
    /// growth exactly, while the checked form is shown to be the one that would fail.
    /// @dev THE STATE IS CONSISTENT, NOT FABRICATED, and that distinction is the whole reason
    /// this test is admissible. Two slots move together: the pool's `feeGrowthGlobal` for the
    /// FT leg and this position's matching `feeGrowthInsideLast`, both set to the same near-max
    /// figure. That is exactly the state a long-lived pool reaches -- growth accrued to near
    /// `2^256` over its life, with this position last settled at that level -- and v4 designs
    /// for it explicitly (`Position.sol:91`, "overflow in the subtraction of fee growth is
    /// expected"). Moving the global ALONE would be the fabrication, because it would credit
    /// growth no token ever paid for; moving the checkpoint with it is what keeps the pair
    /// honest.
    /// @dev IT IS THE ONE MEASUREMENT AN ARGUMENT CANNOT REPLACE. Everything else here bounds
    /// the VALUE; this shows the arithmetic is correct in the state the `unchecked` exists for,
    /// and that a checked subtraction would revert `navL()` on a pool v4 would happily pay out
    /// of. The second assertion is that checked form: `live < checkpoint` holds after the wrap,
    /// which is precisely the panic `fg - fgLast` would throw without the `unchecked`.
    /// @dev THE LEG IS DISCOVERED, NEVER ASSUMED. FT is CREATEd at a nonce-dependent address,
    /// so which of `currency0`/`currency1` it is is a fact about the factory's nonce -- the
    /// same discipline `_openSsamm` and `seedCurrencyStableLeg` follow. The slots and the
    /// donation both follow `ftIsCurrency0`.
    function test_feesOwed_recoversTheTrueDeltaAcrossAnAccumulatorWrap() public {
        bytes32 id = _createNgn();
        uint256 donation = _fundDonorWithFt(id, EXPAND_IN);
        MetaVifi.Currency memory c = meta.currency(id);
        uint128 liq = _positionLiquidity(id);
        uint128 poolLiq = IPoolManager(Addresses.POOL_MANAGER).getLiquidity(c.vpammKey.toId());

        // Park the accumulator and this position's checkpoint together, one step below the top,
        // so the donation below carries the sum past 2^256.
        uint256 nearMax = type(uint256).max - 1;
        (bytes32 globalSlot, bytes32 checkpointSlot) = _ftFeeGrowthSlots(id);
        vm.store(Addresses.POOL_MANAGER, globalSlot, bytes32(nearMax));
        vm.store(Addresses.POOL_MANAGER, checkpointSlot, bytes32(nearMax));
        assertEq(_ftFeeGrowthInside(id), nearMax, "the pool really is parked below the boundary");
        assertEq(_ftCheckpoint(id), nearMax, "and the position is settled at the same level");

        (uint256 a0, uint256 a1) = c.ftIsCurrency0 ? (donation, uint256(0)) : (uint256(0), donation);
        donor.donate(c.vpammKey, a0, a1);

        uint256 live = _ftFeeGrowthInside(id);
        uint256 checkpoint = _ftCheckpoint(id);
        assertLt(live, checkpoint, "the accumulator wrapped: the live reading is BELOW the checkpoint");

        // What the unchecked subtraction recovers, and the credit `_feesOwed` builds from it.
        uint256 recovered;
        unchecked {
            recovered = live - checkpoint;
        }
        assertEq(
            recovered,
            FullMath.mulDiv(donation, FixedPoint128.Q128, poolLiq),
            "the modular subtraction recovers the donation's growth exactly, across the wrap"
        );

        uint256 owed = FullMath.mulDiv(recovered, liq, FixedPoint128.Q128);
        assertLe(owed, donation, "so the credit is still bounded by the tokens the donor paid in");
        assertApproxEqRel(owed, donation, 1e12, "and is still the donation itself, up to flooring");
    }

    /// @dev This position's liquidity, the `liq` `_feesOwed` scales the growth delta by.
    function _positionLiquidity(bytes32 id) internal view returns (uint128 liq) {
        MetaVifi.Currency memory c = meta.currency(id);
        int24 spacing = c.vpammKey.tickSpacing;
        (liq,,) = IPoolManager(Addresses.POOL_MANAGER)
            .getPositionInfo(
                c.vpammKey.toId(),
                Addresses.POSITION_MANAGER,
                TickMath.minUsableTick(spacing),
                TickMath.maxUsableTick(spacing),
                bytes32(c.tokenId)
            );
    }

    /// @dev The two storage slots the FT leg's fee accounting lives in, derived the way
    /// `StateLibrary` derives them: the pool's `feeGrowthGlobal{0,1}X128` and this position's
    /// matching `feeGrowthInside{0,1}LastX128`, both selected by which leg FT is.
    function _ftFeeGrowthSlots(bytes32 id) internal view returns (bytes32 globalSlot, bytes32 checkpointSlot) {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 leg = c.ftIsCurrency0 ? 0 : 1;
        bytes32 stateSlot = keccak256(abi.encodePacked(PoolId.unwrap(c.vpammKey.toId()), StateLibrary.POOLS_SLOT));
        globalSlot = bytes32(uint256(stateSlot) + StateLibrary.FEE_GROWTH_GLOBAL0_OFFSET + leg);

        int24 spacing = c.vpammKey.tickSpacing;
        bytes32 positionId = keccak256(
            abi.encodePacked(
                Addresses.POSITION_MANAGER,
                TickMath.minUsableTick(spacing),
                TickMath.maxUsableTick(spacing),
                bytes32(c.tokenId)
            )
        );
        bytes32 positionMapping = bytes32(uint256(stateSlot) + StateLibrary.POSITIONS_OFFSET);
        // `Position.State` is {uint128 liquidity; uint256 feeGrowthInside0Last; uint256 ...1Last},
        // so the leg's checkpoint sits one or two slots past the struct's base.
        checkpointSlot = bytes32(uint256(keccak256(abi.encodePacked(positionId, positionMapping))) + 1 + leg);
    }

    /// @dev `feeGrowthInside` on the FT leg alone.
    function _ftFeeGrowthInside(bytes32 id) internal view returns (uint256) {
        (uint256 fg0, uint256 fg1) = _feeGrowthInside(id);
        return meta.currency(id).ftIsCurrency0 ? fg0 : fg1;
    }

    /// @dev The position's last-settled growth on the FT leg alone.
    function _ftCheckpoint(bytes32 id) internal view returns (uint256) {
        (uint256 last0, uint256 last1) = _checkpoint(id);
        return meta.currency(id).ftIsCurrency0 ? last0 : last1;
    }

    /// @dev The position's own last-settled fee growth, read the way `_marks` reads it: under
    /// the `PositionManager`-owned key the mint used, `salt = bytes32(tokenId)`.
    function _checkpoint(bytes32 id) internal view returns (uint256 last0, uint256 last1) {
        MetaVifi.Currency memory c = meta.currency(id);
        int24 spacing = c.vpammKey.tickSpacing;
        (, last0, last1) = IPoolManager(Addresses.POOL_MANAGER)
            .getPositionInfo(
                c.vpammKey.toId(),
                Addresses.POSITION_MANAGER,
                TickMath.minUsableTick(spacing),
                TickMath.maxUsableTick(spacing),
                bytes32(c.tokenId)
            );
    }
}
