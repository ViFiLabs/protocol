/* ── MUTATION MetaVifi #3166 ──────────────────────────────
 * @desc:   a mint below par prices every dollar at the old rate, also the ones past the redemption supply.
 * @rules:  hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding
 * @conf:   certora/confs/MetaVifi/MetaVifi_math/mint_legs_slice_rate_by_roundings.conf
 * @target: src/lib/CoreLib.sol
 * Was:     (fundedR, :83) return VARQMath.fundedR(deltaU, lam, fundingBudget(c, lam), c.rt.totalSupply());
 * Now:     return VARQMath.fundedR(deltaU, lam, fundingBudget(c, lam), type(uint256).max);
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {Position} from "v4-core/src/libraries/Position.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {MetaVifi, USDC_TO_WAD, EPSILON, IssAMMHook} from "src/MetaVifi.sol";
import {SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The reads and small effects that MetaVifi and its linked libraries share, declared once so the
/// copies cannot drift apart
/// @dev Internal, so solc inlines a copy into each caller. The core's immutables, such as poolManager,
/// arrive as arguments, since a delegatecalled library cannot read them
library CoreLib {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 private constant Q96 = 1 << 96;
    /// @dev WAD times Q96: the numerator that turns a sqrt price into the vFiat-first reciprocal without first
    /// flooring the price to a WAD
    uint256 private constant WAD_Q96 = 1e18 * Q96;

    /// @dev priceFrame's six values held in memory, to keep reserves under the stack limit in the coverage
    /// build
    struct PositionLocals {
        PoolId pid;
        int24 lower;
        int24 upper;
        uint160 sqrtLower;
        uint160 sqrtUpper;
        uint160 sqrtPriceX96;
    }

    /// @dev Returns id's registry entry. Reverts with Core__UnknownCurrency for an id never registered: registration
    /// always deploys a fresh FT, so a zero ft means no entry
    function currency(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id)
        internal
        view
        returns (DataTypes.Currency storage c)
    {
        c = currencies[id];
        if (address(c.ft) == address(0)) revert Errors.Core__UnknownCurrency(id);
    }

    /// @notice Returns the currency's headroom: its escrowed dollars less its redemption supply, USDC 6 dp
    /// @dev Derived, not stored. The supply is floored to 6 dp, which keeps the genesis buffer exact; do not
    /// round it up. Reverts with Core__HeadroomNegative if the escrow is below the supply, a state no operation
    /// should reach. Must not be read for a terminated currency, where the difference is the holders'
    /// claim rather than headroom
    function headroom(DataTypes.Currency storage c) internal view returns (uint256) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (c.sU < sR) revert Errors.Core__HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }

    /// @dev Returns the funding rate, WAD: the protocol rate over the last accepted reference rate.
    /// Returns 1 when a rate above 1 has too little headroom to fund it. Reverts with
    /// Core__ReferenceRateZero on a zero rate. Shared with VARQLib so exact-out mints apply the same rule
    /// @dev Deviates: the rate follows the standard rule, with no governed per-currency setting for its curve
    function lambda(DataTypes.Currency storage c, uint256 rate) internal view returns (uint256) {
        if (rate == 0) revert Errors.Core__ReferenceRateZero();
        uint256 sR = c.rt.totalSupply();
        uint256 protocolRate = Math.mulDiv(c.ft.totalSupply(), 1e18, sR); // fiat supply over redemption supply
        uint256 fr = Math.mulDiv(protocolRate, 1e18, rate);
        // A rate above 1 is a subsidy, paid from headroom; with too little headroom none is quoted. It only
        // caps a rate above 1, so it never releases below par.
        if (fr > 1e18 && headroom(c) * USDC_TO_WAD <= Math.mulDiv(sR, EPSILON, 1e18)) return 1e18;
        return fr;
    }

    /// @dev Returns the redemption tokens a mint issues at lam until the crossing or the headroom limit, WAD
    function fundedR(DataTypes.Currency storage c, uint256 deltaU, uint256 lam) internal view returns (uint256) {
        if (lam == 1e18) return deltaU;
        return VARQMath.fundedR(deltaU, lam, fundingBudget(c, lam), type(uint256).max); // MUTATION: no crossing supply, lam prices the whole mint
    }

    /// @dev The headroom available to fund above-par issuance, dollars in WAD
    function fundingBudget(DataTypes.Currency storage c, uint256 lam) internal view returns (uint256) {
        return lam <= 1e18 ? 0 : headroom(c) * USDC_TO_WAD;
    }

    /// @notice Returns the reserve ratio: escrowed dollars over redemption supply, WAD
    /// @dev Returns type(uint256).max at zero supply rather than revert, so that state stays readable
    function rr(DataTypes.Currency storage c) internal view returns (uint256) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(c.sU, 1e18, sR);
    }

    /// @notice Splits one fee into the vault's share and the Guarantors' share, and returns the live
    /// Guarantor shares the rent divides by
    /// @dev Live shares leave out the hook's locked minimum-liquidity row, which belongs to no one and takes no
    /// rent. With no live share the whole fee goes to the vault, so accrueRent never divides by zero
    /// @param fee The fee, USDC 6 dp
    /// @return alphaShare The vault's share, USDC 6 dp
    /// @return betaShare The Guarantors' share, USDC 6 dp
    /// @return liveShares The Guarantor shares that earn rent
    function splitFee(DataTypes.Currency storage c, uint256 fee)
        internal
        view
        returns (uint256 alphaShare, uint256 betaShare, uint256 liveShares)
    {
        uint256 totalShares = IssAMMHook(address(c.ssammKey.hooks)).totalShares();
        liveShares = totalShares > SSAMM_MINIMUM_LIQUIDITY ? totalShares - SSAMM_MINIMUM_LIQUIDITY : 0;
        uint256 shareBps = liveShares == 0 ? 10_000 : c.alphaBps;
        alphaShare = Math.mulDiv(fee, shareBps, 10_000);
        betaShare = fee - alphaShare; // the rest of the fee, derived rather than stored
    }

    /// @dev Turns the Guarantors' share of a fee into rent per live share, so it is split pro rata across the
    /// live shares. Accumulated in WAD, since a 6 dp amount over a WAD share count would floor to zero
    function accrueRent(
        mapping(bytes32 => uint256) storage rentPerShare,
        bytes32 id,
        uint256 betaShare,
        uint256 liveShares
    ) internal {
        if (betaShare == 0) return;
        rentPerShare[id] += Math.mulDiv(betaShare * USDC_TO_WAD, 1e18, liveShares);
    }

    /// @notice Returns the protocol rate: fiat supply over redemption supply, WAD
    /// @dev Not the vpAMM price; the two diverge once anything is parked outside the pool
    function pR(DataTypes.Currency storage c) internal view returns (uint256) {
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    /// @notice Returns the vpAMM's spot price, fiat per redemption token, WAD
    /// @dev A swap moves it
    function rho(IPoolManager poolManager, DataTypes.Currency storage c) internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(c.vpammKey.toId());
        return rhoFromSqrtPrice(sqrtPriceX96, c.ftIsCurrency0);
    }

    /// @dev rho for a pool's sqrt price. A pool prices token1 per token0, so a currency whose fiat token sorts
    /// first needs the reciprocal. It is taken from the sqrt price directly and rounded up, since flooring the
    /// price to a WAD first would divide by zero once the price falls under one WAD quantum. Defined for any
    /// sqrt price of at least one. The squared sqrt price can exceed 256 bits, so the first step goes through mulDiv
    function rhoFromSqrtPrice(uint160 sqrtPriceX96, bool ftIsCurrency0) internal pure returns (uint256) {
        if (ftIsCurrency0) {
            return Math.ceilDiv(Math.mulDiv(WAD_Q96, Q96, sqrtPriceX96, Math.Rounding.Ceil), sqrtPriceX96);
        }
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        return Math.mulDiv(priceX96, 1e18, Q96); // amount1 per amount0, WAD
    }

    /// @dev Burns a contraction's exercised fiat and redemption tokens from the core. ftAmount must be the
    /// exercised fiat alone: the swap leg's fiat stays in the pool and in supply, so burning it too would
    /// understate the fiat supply
    function burn(DataTypes.Currency storage c, uint256 ftAmount, uint256 rtAmount) internal {
        c.ft.burn(address(this), ftAmount); // only the exercised fiat leaves supply
        c.rt.burn(address(this), rtAmount); // the redemption tokens bought back are exercised, not parked
    }

    /// @dev Moves d dollars, USDC 6 dp, from the currency's hub into its escrow. Shared by deployHubToHeadroom
    /// and registerCurrency so genesis and the live move cannot drift. The callers bound d by the hub
    function deployToHeadroom(DataTypes.Currency storage c, uint256 d) internal {
        c.hU -= d;
        c.sU += d;
    }

    /// @dev The check every operation that moves redemption tokens or parked fiat runs last. The redemption
    /// supply must equal the vpAMM position plus the parked tokens, and the core's fiat-token balance must
    /// cover the parked fiat
    /// @dev Both sides of the redemption check are the core's own records, never a token balance, so only a
    /// missed ledger write in the core can fail it. The fiat check is an inequality because anyone may send
    /// fiat tokens to the core; a donation is unowned surplus, not a fault
    function assertLocations(DataTypes.Currency storage c) internal view {
        if (c.rt.totalSupply() != c.xR + c.zR) {
            revert Errors.Core__RLocationInvariantViolated(c.rt.totalSupply(), c.xR + c.zR);
        }
        uint256 held = c.ft.balanceOf(address(this));
        if (held < c.zF) revert Errors.Core__FLocationInvariantViolated(held, c.zF);
    }

    /// @notice Returns the vpAMM redemption-token depth removeDepth may take, WAD: the pool's reserve less what
    /// an exit of all circulating fiat would buy from it
    /// @dev Counts the pool reserve, not the whole supply: a departing holder can only buy from the pool.
    /// Circulating fiat is derived from the ledgers, not from holder balances. Zero for a terminated currency
    function residualDepth(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id
    ) internal view returns (uint256) {
        DataTypes.Currency storage c = currency(currencies, id);
        // A terminated currency has no depth left to remove, and its redemption supply may be dust that
        // the rate below would divide by.
        if (c.terminated) return 0;
        (uint256 xR, uint256 yF) = reserves(poolManager, c);
        uint256 deltaMaxR = fullExitR(c, xR, yF);
        return xR > deltaMaxR ? xR - deltaMaxR : 0;
    }

    /// @dev Returns the redemption tokens a single exit of all circulating fiat would buy, WAD.
    function fullExitR(mapping(bytes32 => DataTypes.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        internal
        view
        returns (uint256)
    {
        DataTypes.Currency storage c = currency(currencies, id);
        (uint256 xR, uint256 yF) = reserves(poolManager, c);
        return fullExitR(c, xR, yF);
    }

    function fullExitR(DataTypes.Currency storage c, uint256 xR, uint256 yF) private view returns (uint256) {
        uint256 sF = c.ft.totalSupply();
        uint256 wF = sF - yF - c.zF; // circulating fiat: neither pooled nor parked
        return ExitMath.optimalR(wF, xR, yF, Math.mulDiv(sF, 1e18, c.rt.totalSupply()));
    }

    /// @dev Returns the core's vpAMM position as token amounts, redemption tokens then fiat, WAD. Read off the
    /// position's liquidity at the live price, never off a token balance, so a donation cannot move it
    /// @dev Principal only: the factory refuses a vpAMM fee, so the position earns none. The position is the
    /// core's, full range and salt 0; address(this) is the core in every caller
    function reserves(IPoolManager poolManager, DataTypes.Currency storage c)
        internal
        view
        returns (uint256 xR, uint256 yF)
    {
        return reservesOf(poolManager, c.vpammKey, c.ftIsCurrency0, address(this));
    }

    /// @dev reserves for an explicit position owner, so a reader outside the core can mark the core's position.
    /// The position is full range and salt 0 in every caller
    function reservesOf(IPoolManager poolManager, PoolKey memory key, bool ftIsCurrency0, address owner)
        internal
        view
        returns (uint256 xR, uint256 yF)
    {
        PositionLocals memory f;
        (f.pid, f.lower, f.upper, f.sqrtLower, f.sqrtUpper, f.sqrtPriceX96) = priceFrame(poolManager, key);
        uint128 liq =
            poolManager.getPositionLiquidity(f.pid, Position.calculatePositionKey(owner, f.lower, f.upper, bytes32(0)));
        (uint256 amt0, uint256 amt1) =
            LiquidityAmounts.getAmountsForLiquidity(f.sqrtPriceX96, f.sqrtLower, f.sqrtUpper, liq);
        (xR, yF) = ftIsCurrency0 ? (amt1, amt0) : (amt0, amt1);
    }

    /// @dev Returns the vpAMM's virtual reserves, redemption tokens then fiat, WAD: the curve a v4 swap prices
    /// on. The exit sizes against these, not reserves: the real amounts sit slightly lower, and sizing on
    /// them can leave the exercise short
    function curveReserves(IPoolManager poolManager, DataTypes.Currency storage c)
        internal
        view
        returns (uint256 xR, uint256 yF)
    {
        PositionLocals memory f;
        (f.pid, f.lower, f.upper,,, f.sqrtPriceX96) = priceFrame(poolManager, c.vpammKey);
        uint128 liq = poolManager.getPositionLiquidity(
            f.pid, Position.calculatePositionKey(address(this), f.lower, f.upper, bytes32(0))
        );
        uint256 amt0 = Math.mulDiv(liq, 1 << 96, f.sqrtPriceX96);
        uint256 amt1 = Math.mulDiv(liq, f.sqrtPriceX96, 1 << 96);
        (xR, yF) = c.ftIsCurrency0 ? (amt1, amt0) : (amt0, amt1);
    }

    /// @dev Returns the frame the core's vpAMM position is marked in: the pool id, the full-range ticks, their
    /// sqrt prices and the current price. One source, so every caller uses the same frame. A liquidity change
    /// does not move the price, so reading it before one gives the price the change runs at. Takes the key
    /// rather than the currency, since genesis mints before the key is registered
    function priceFrame(IPoolManager poolManager, PoolKey memory key)
        internal
        view
        returns (PoolId pid, int24 lower, int24 upper, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96)
    {
        (lower, upper) = fullRange(key.tickSpacing);
        sqrtLower = TickMath.getSqrtPriceAtTick(lower);
        sqrtUpper = TickMath.getSqrtPriceAtTick(upper);
        pid = key.toId();
        (sqrtPriceX96,,,) = poolManager.getSlot0(pid);
    }

    /// @dev The widest range the tick spacing allows, so the position covers every price and is never out of
    /// range. Takes the spacing because each currency's key carries its own
    function fullRange(int24 spacing) internal pure returns (int24 lower, int24 upper) {
        lower = TickMath.minUsableTick(spacing);
        upper = TickMath.maxUsableTick(spacing);
    }
}
