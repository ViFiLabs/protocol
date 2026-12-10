// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";

/// @notice The vpAMM legs of VARQ's expansion and contraction, the expansion's OTC branch and exact-out
/// sizing, and the whole contraction. The expansion sells the redemption tokens it just minted for fiat
/// tokens; the contraction buys back the redemption tokens its exit exercises
/// @dev External library functions reached by delegatecall, so address(this) is the core. They run inside
/// the caller's open lock, which MetaVifi's inLock gate requires, and settle what the core owes the
/// PoolManager before returning so the lock can close. Kept out of MetaVifi to keep it under the
/// contract size limit
library VARQLib {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    error IncompleteFill(uint256 filled, uint256 requested);
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);
    /// @notice An exact-out expansion produced less FT than requested
    error ExactOutShortfall(uint256 produced, uint256 requested);
    /// @notice amountSpecified was type(int256).min, which cannot be negated into an exact-in amount
    error AmountSpecifiedOutOfRange();

    /// @notice Raw USDC units added to the exact-out expansion's sized input, so the executed swap still
    /// covers the FT target after rounding
    uint256 internal constant PAD = 1;

    /// @notice The most raw USDC units an exact-in exit may exercise under the amount its sizing buys back
    /// when the pool's rounding leaves the exercise short of fiat tokens. A larger gap reverts
    /// ExerciseShortfall, so an exit that is mis-sized, rather than rounded, is never paid out short
    uint256 internal constant MAX_EXIT_UNDERPAY_UNITS = 10;

    /// @dev The inputs to the exact-out expansion sizing, each rounded against the swapper
    struct SizingLocals {
        uint256 rate; // the reference rate, WAD
        uint256 lam; // the funding rate, WAD
        uint256 budget; // the currency's headroom in WAD, 0 when lam is at or below 1e18
        uint256 sR; // the pre-trade redemption-token supply, WAD
        uint256 xR; // the vpAMM's virtual R reserve, rounded up
        uint256 yF; // the vpAMM's virtual F reserve, rounded down
    }

    /// @notice Sells exactly rIn of the currency's redemption tokens on the vpAMM for fiat tokens
    /// @dev Pays the redemption tokens in and takes the fiat tokens to the core before returning. Reverts
    /// with IncompleteFill if the pool fills less than rIn, so unsold tokens never stay on the core
    function swapRForF(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rIn)
        external
        returns (uint256 fOut)
    {
        // A tiny entry can mint no R, and PoolManager.swap reverts on a zero amount, so swap nothing.
        if (rIn == 0) return 0;
        // Giving R, taking F: zeroForOne names R's side, true exactly when FT is not currency0.
        bool zeroForOne = !c.ftIsCurrency0;
        BalanceDelta d = poolManager.swap(
            c.vpammKey,
            // forge-lint: disable-next-line(unsafe-typecast) , rIn is an 18-dp token amount, orders of magnitude under type(int256).max
            SwapParams({zeroForOne: zeroForOne, amountSpecified: -int256(rIn), sqrtPriceLimitX96: _limit(zeroForOne)}),
            ""
        );
        (int128 rLeg, int128 fLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        // forge-lint: disable-next-line(unsafe-typecast) , rLeg is the swap's specified (input) leg on an exact-in swap, which PoolManager returns negative (owed by the caller); negating makes it positive
        uint256 paid = uint256(uint128(-rLeg));
        if (paid != rIn) revert IncompleteFill(paid, rIn);
        // forge-lint: disable-next-line(unsafe-typecast) , fLeg is the swap's unspecified (output) leg on an exact-in swap, which PoolManager returns positive (owed to the caller)
        fOut = uint256(uint128(fLeg));
        _pay(poolManager, address(c.rt), rIn);
        poolManager.take(V4Currency.wrap(address(c.ft)), address(this), fOut);
        c.xR += rIn; // track the R the core settled into the pool
    }

    /// @notice Buys exactly rOut of the currency's redemption tokens from the vpAMM, spending at most
    /// maxFIn fiat tokens
    /// @dev Reverts with IncompleteFill on a short fill, which would otherwise pass the cost check, and
    /// with MaxFInExceeded above maxFIn. A zero rOut swaps nothing and returns zero
    function swapFForRExactOut(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rOut, uint256 maxFIn)
        external
        returns (uint256 fIn)
    {
        return _swapFForRExactOut(poolManager, c, rOut, maxFIn);
    }

    function _swapFForRExactOut(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rOut, uint256 maxFIn)
        private
        returns (uint256 fIn)
    {
        if (rOut == 0) return 0;
        fIn = _buyR(poolManager, c, rOut);
        if (fIn > maxFIn) revert MaxFInExceeded(fIn, maxFIn);
        _settleR(poolManager, c, fIn, rOut);
    }

    /// @dev The exact-out vpAMM swap alone, rOut of R for F, leaving the core owing the F and owed the R
    /// inside the lock. Returns the F the pool charges
    function _buyR(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rOut) private returns (uint256 fIn) {
        // Giving F, taking R: zeroForOne names F's side, true exactly when FT is currency0.
        bool zeroForOne = c.ftIsCurrency0;
        BalanceDelta d = poolManager.swap(
            c.vpammKey,
            // forge-lint: disable-next-line(unsafe-typecast) , rOut is an 18-dp token amount, orders of magnitude under type(int256).max
            SwapParams({zeroForOne: zeroForOne, amountSpecified: int256(rOut), sqrtPriceLimitX96: _limit(zeroForOne)}),
            ""
        );
        (int128 fLeg, int128 rLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        // forge-lint: disable-next-line(unsafe-typecast) , rLeg is the swap's specified (output) leg on an exact-out swap, which PoolManager returns positive (owed to the caller)
        uint256 received = uint256(uint128(rLeg));
        if (received != rOut) revert IncompleteFill(received, rOut);
        // forge-lint: disable-next-line(unsafe-typecast) , fLeg is the swap's unspecified (input) leg on an exact-out swap, which PoolManager returns negative (owed by the caller); negating makes it positive
        fIn = uint256(uint128(-fLeg));
    }

    /// @dev Closes _buyR's two open deltas: pays the F in and takes the R out to the core
    function _settleR(IPoolManager poolManager, DataTypes.Currency storage c, uint256 fIn, uint256 rOut) private {
        _pay(poolManager, address(c.ft), fIn);
        poolManager.take(V4Currency.wrap(address(c.rt)), address(this), rOut);
        c.xR -= rOut; // track the R the core took out of the pool
    }

    /// @notice Asks the caller for owed of token through IVARQCallback, then reverts with UnderPaid unless
    /// the core's balance rose by at least that much
    /// @dev Delegatecall keeps msg.sender, so the callback reaches the core's caller
    function collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) external {
        _collect(token, id, owed, data);
    }

    function _collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) private {
        uint256 before = token.balanceOf(address(this));
        IVARQCallback(msg.sender).varqCallback(id, address(token), owed, data);
        uint256 received = token.balanceOf(address(this)) - before;
        if (received < owed) revert MetaVifi.UnderPaid(address(token), received, owed);
    }

    /// @notice Runs an expansion's OTC leg and sizes the rest for the VARQ mint and swap. Returns the USDC
    /// the OTC leg filled, the FT it delivers, and the gross USDC left for the mint
    /// @dev A negative amountSpecified is an exact USDC input: OTC fills what it can and the rest goes to
    /// the mint. A positive one is an exact FT output: OTC fills its share first, and the USDC for the
    /// remaining FT is sized from the vpAMM's current state. The OTC fill changes neither supply nor the
    /// escrow, so the sizing still holds for the mint that follows
    function forward(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amountSpecified
    ) external returns (uint256 filled, uint256 otcFt, uint256 rest) {
        if (amountSpecified < 0) {
            uint256 usdcIn = _exactIn(amountSpecified);
            (filled, otcFt) = OtcLib.tryForward(otcOf, rentPerShare, currencies, poolManager, id, usdcIn);
            return (filled, otcFt, usdcIn - filled);
        }
        // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
        uint256 ftOut = uint256(amountSpecified);
        (filled, otcFt) = OtcLib.tryForwardExactOut(otcOf, rentPerShare, currencies, poolManager, id, ftOut);
        if (otcFt < ftOut) rest = _usdcInForFtOut(poolManager, CoreLib.currency(currencies, id), id, ftOut - otcFt);
    }

    /// @notice Runs a contraction in either mode: the OTC leg first, then the exit through the vpAMM for
    /// the rest. Returns the FT paid in and the USDC owed, the OTC leg included
    /// @dev Reverts with ZeroAmount on a zero amountSpecified. Does not pay the USDC out: the core does,
    /// since the payout can draw on an AYC venue and books its friction against the float
    function contraction(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amountSpecified,
        bytes calldata data
    ) external returns (uint256 ftIn, uint256 usdcOut) {
        if (amountSpecified == 0) revert MetaVifi.ZeroAmount();
        if (amountSpecified < 0) {
            ftIn = _exactIn(amountSpecified);
            usdcOut = _contractionExactIn(otcOf, rentPerShare, currencies, poolManager, id, ftIn, data);
        } else {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
            usdcOut = uint256(amountSpecified);
            ftIn = _contractionExactOut(otcOf, rentPerShare, currencies, poolManager, id, usdcOut, data);
        }
    }

    /// @dev The exact-in contraction: OTC fills what it can of ftIn and the rest runs the ordinary exit.
    /// Returns the USDC both legs pay. Each mode has its own frame to stay inside the stack limit of the
    /// unoptimized coverage build
    function _contractionExactIn(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 ftIn,
        bytes calldata data
    ) private returns (uint256 usdcOut) {
        (uint256 filled, uint256 otcUsdc) = OtcLib.tryReverse(otcOf, rentPerShare, currencies, poolManager, id, ftIn);
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        // The rest, `ftIn - filled`, runs the ordinary exit
        if (filled < ftIn) usdcOut = _vpammExit(poolManager, rentPerShare, c, id, ftIn - filled, data, ftIn);
        else _collect(IERC20(address(c.ft)), id, ftIn, data);
        usdcOut += otcUsdc;
    }

    /// @dev The exact-out contraction: OTC fills its share of the USDC target and the rest runs the
    /// exact-out exit. Returns the whole FT input
    function _contractionExactOut(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 usdcOut,
        bytes calldata data
    ) private returns (uint256 ftIn) {
        (uint256 filled, uint256 otcUsdc) =
            OtcLib.tryReverseExactOut(otcOf, rentPerShare, currencies, poolManager, id, usdcOut);
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        if (otcUsdc < usdcOut) {
            ftIn = _vpammExitExactOut(poolManager, rentPerShare, c, id, usdcOut - otcUsdc, filled, data);
        } else {
            ftIn = filled;
            _collect(IERC20(address(c.ft)), id, ftIn, data);
        }
    }

    /// @dev The redemption tokens an exit exercises when the buy-back of optR left available fiat tokens, fewer
    /// than the exercise of optR requires: whole raw USDC units, rounded down, so the burn never exceeds
    /// available. Reverts ExerciseShortfall when that is more than MAX_EXIT_UNDERPAY_UNITS units under optR.
    /// Callers pass available below required
    function exercisable(uint256 optR, uint256 available, uint256 required, uint256 rate)
        internal
        pure
        returns (uint256 exercised)
    {
        exercised = (Math.mulDiv(available, 1e18, rate) / USDC_TO_WAD) * USDC_TO_WAD;
        if (optR - exercised > MAX_EXIT_UNDERPAY_UNITS * USDC_TO_WAD) {
            revert MetaVifi.ExerciseShortfall(available, required);
        }
    }

    /// @dev The ordinary exit on exitF fiat tokens: sizes the redemption tokens to buy back, buys them on the
    /// vpAMM, books the redemption, collects ftIn, settles the swap, exercises what the fiat left covers and
    /// parks what is left over. Returns the USDC this path pays out
    /// @dev The swap runs first because the fiat it leaves sets how much is exercised, and so what is booked
    /// and paid. The redemption is booked before the callback, which collects the whole ftIn, the OTC leg
    /// included, before the core pays the PoolManager with it
    function _vpammExit(
        IPoolManager poolManager,
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 exitF,
        bytes calldata data,
        uint256 ftIn
    ) private returns (uint256 usdcOut) {
        uint256 rate = CoreLib.pR(c); // fiat tokens per redemption token, WAD
        uint256 optR;
        {
            (uint256 xR, uint256 yF) = CoreLib.curveReserves(poolManager, c);
            optR = ExitMath.optimalR(exitF, xR, yF, rate); // the redemption tokens to buy back and exercise
        }
        // Buying whole dollars, one wei under the root, leaves the exercise fiat to spare in all but the
        // narrowest cases; it parks below.
        if (optR > 0) optR = ((optR - 1) / USDC_TO_WAD) * USDC_TO_WAD;
        // A dust exitF buys nothing: the swap is skipped, nothing burns, and all of it is parked below.
        uint256 fIn = optR == 0 ? 0 : _buyR(poolManager, c, optR);
        if (fIn > exitF) revert MaxFInExceeded(fIn, exitF);

        uint256 available = exitF - fIn;
        uint256 required = Math.mulDiv(optR, rate, 1e18); // the fiat tokens the exercise burns
        uint256 exercised = optR;
        // The pool rounds the buy-back up, in more than one step across a tick-bitmap word edge. When that
        // leaves the exercise short, it covers what the fiat allows and the redemption tokens left over park.
        if (available < required) {
            exercised = exercisable(optR, available, required, rate);
            required = Math.mulDiv(exercised, rate, 1e18);
        }
        usdcOut = _bookExit(rentPerShare, c, id, exercised, exitF);

        _collect(IERC20(address(c.ft)), id, ftIn, data);
        if (optR > 0) _settleR(poolManager, c, fIn, optR);
        CoreLib.burn(c, required, exercised); // only the exercised pair leaves supply
        c.zR += optR - exercised; // the redemption tokens bought but not exercised are parked
        c.zF += available - required; // the fiat left over is parked
    }

    /// @dev Books the ordinary exit for the exercised redemption tokens and emits the contraction. Returns the
    /// USDC paid out, net of the fee. Split out for the stack limit
    function _bookExit(
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 exercised,
        uint256 exitF
    ) private returns (uint256 usdcOut) {
        uint256 redeemed = exercised / USDC_TO_WAD; // one redemption token redeems one dollar, floored to 6 dp
        uint256 fee = Math.mulDiv(redeemed, c.gamma, 1e18, Math.Rounding.Ceil); // the fee, rounded up
        usdcOut = redeemed - fee; // net of the fee
        _book(rentPerShare, c, id, redeemed, fee);
        emit IVARQ.Contraction(id, msg.sender, exitF, usdcOut);
    }

    /// @dev The exit that pays exactly usdcOut: grosses the target up by the fee, buys that many
    /// redemption tokens on the vpAMM and exercises them. Returns the whole FT input, the OTC leg's
    /// otcFiat included
    /// @dev The swap runs before the callback, since the FT input is what the swap charges. The
    /// redemption is still booked before either interaction
    function _vpammExitExactOut(
        IPoolManager poolManager,
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 usdcOut,
        uint256 otcFiat,
        bytes calldata data
    ) private returns (uint256 ftIn) {
        uint256 rate = CoreLib.pR(c); // fiat tokens per redemption token, WAD
        uint256 redeemed = VARQMath.grossUp(usdcOut, c.gamma); // the gross dollars redeemed, fee included
        uint256 optR = redeemed * USDC_TO_WAD; // one redemption token per dollar redeemed
        _book(rentPerShare, c, id, redeemed, redeemed - usdcOut);

        uint256 fIn = _buyR(poolManager, c, optR); // the FT the vpAMM charges for optR
        uint256 required = Math.mulDiv(optR, rate, 1e18); // burned as the exact-in exit burns
        // Charged off the unrounded supply ratio and rounded up, in the protocol's favour: the
        // floored rate would undercharge.
        uint256 charged = Math.mulDiv(optR, c.ft.totalSupply(), c.rt.totalSupply(), Math.Rounding.Ceil);
        ftIn = otcFiat + fIn + charged;
        emit IVARQ.Contraction(id, msg.sender, fIn + charged, usdcOut);
        _collect(IERC20(address(c.ft)), id, ftIn, data);
        _settleR(poolManager, c, fIn, optR);

        CoreLib.burn(c, required, optR); // only the exercised pair leaves supply
        c.zF += charged - required; // the exercise's rounding is parked
    }

    /// @dev Books one exit: the escrow falls by the gross amount, and the fee splits between the vault
    /// and the Guarantors, whose share also accrues to the rent index
    function _book(
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 redeemed,
        uint256 fee
    ) private {
        c.sU -= redeemed; // the escrow falls by the gross, fee included
        (uint256 alphaShare, uint256 betaShare, uint256 liveShares) = CoreLib.splitFee(c, fee);
        c.qU += alphaShare; // the vault's share of the fee
        c.bU += betaShare; // the Guarantor's share
        CoreLib.accrueRent(rentPerShare, id, betaShare, liveShares); // the same dollars, per Guarantor share
    }

    /// @dev The exact-in size of a negative amountSpecified. Refuses type(int256).min, whose negation
    /// would overflow
    function _exactIn(int256 amountSpecified) private pure returns (uint256) {
        if (amountSpecified == type(int256).min) revert AmountSpecifiedOutOfRange();
        // forge-lint: disable-next-line(unsafe-typecast) , amountSpecified is negative and above type(int256).min here, so -amountSpecified is positive
        return uint256(-amountSpecified);
    }

    /// @dev The gross USDC whose VARQ leg yields at least ftOut of FT. Computed in closed form on the
    /// vpAMM's virtual reserves, every step rounded against the swapper, plus PAD
    function _usdcInForFtOut(IPoolManager poolManager, DataTypes.Currency storage c, bytes32 id, uint256 ftOut)
        private
        view
        returns (uint256)
    {
        SizingLocals memory s;
        s.rate = c.rateSource.rate(id); // the same read the mint makes later in this call
        s.lam = CoreLib.lambda(c, s.rate);
        s.budget = CoreLib.fundingBudget(c, s.lam);
        if (s.lam != 1e18) s.sR = c.rt.totalSupply();
        {
            PoolId pid = c.vpammKey.toId();
            (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(pid);
            uint128 liquidity = poolManager.getLiquidity(pid);
            // Virtual reserves from the pool's liquidity and price. R's side rounds up and F's side
            // down, both against the swapper.
            if (c.ftIsCurrency0) {
                s.yF = Math.mulDiv(liquidity, 1 << 96, sqrtPriceX96);
                s.xR = Math.mulDiv(liquidity, sqrtPriceX96, 1 << 96, Math.Rounding.Ceil);
            } else {
                s.xR = Math.mulDiv(liquidity, 1 << 96, sqrtPriceX96, Math.Rounding.Ceil);
                s.yF = Math.mulDiv(liquidity, sqrtPriceX96, 1 << 96);
            }
        }
        uint256 u = VARQMath.netForFtOut(ftOut, s.rate, s.lam, s.budget, s.sR, s.xR, s.yF);
        return VARQMath.grossUp(Math.ceilDiv(u, USDC_TO_WAD) + PAD, c.gamma);
    }

    /// @dev Pays amount of token from the core into the PoolManager: sync, transfer, settle
    function _pay(IPoolManager poolManager, address token, uint256 amount) private {
        poolManager.sync(V4Currency.wrap(token));
        IERC20(token).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    /// @dev The widest valid price limit in the swap's direction. It is not slippage control: the
    /// contraction's bound on this leg is maxFIn, and a caller's is its own minimum on the output
    /// @dev The extreme limit is deliberate. A tighter one would only guard against someone else moving
    /// the price first, and only the core can move this pool: vpAMMHook refuses every other swapper,
    /// liquidity change and donation. IncompleteFill refuses a fill the pool cuts short
    function _limit(bool zeroForOne) private pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }
}
