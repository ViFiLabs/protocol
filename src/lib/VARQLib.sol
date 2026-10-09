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
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";

/// @notice The vpAMM legs of VARQ's two swaps, run as MetaVifi inside the caller's lock. The
/// expansion sells the R it just minted for F; the contraction buys back exactly the R its exit
/// exercises. Each pays what it owes the PoolManager and takes what it is owed before returning,
/// so the core's own v4 balances net to zero and the caller's lock can close.
/// @dev These are external library functions, reached by `DELEGATECALL`, so `address(this)` is the
/// core and the swap is the core's own. They assume a lock is already open (D104): the core's
/// `inLock` gate refuses `expansion` and `contraction` outside one before they reach this library
/// (D105, amended 2026-09-28).
/// @dev They replace the two executors `ViFiRouter` used to run for the core behind its own unlock.
/// The fill assertions and the price limit carry over unchanged.
/// @dev IT ALSO HOLDS BOTH SWAPS' EXACT-OUT SIZING AND THE WHOLE CONTRACTION (D126), because
/// `MetaVifi` sits against EIP-170 and an external library's code is not inlined into it.
/// `forward` sizes an expansion; `contraction` runs one end to end, exact-in with the exit
/// that used to be `MetaVifi._exit`, unchanged, and exact-out per D123.
library VARQLib {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    error IncompleteFill(uint256 filled, uint256 requested);
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);
    /// @notice An exact-out expansion executed less FT than it was sized for. The sizing rounds
    /// every step against the swapper and pads one raw unit past what execution can lose (D122's
    /// padding lemma), so this is a guard, not a path.
    error ExactOutShortfall(uint256 produced, uint256 requested);
    /// @notice `amountSpecified` was `type(int256).min`, whose size has no `int256` negation, so
    /// it cannot be read as an exact-in amount.
    error AmountSpecifiedOutOfRange();

    /// @notice Raw USDC units the exact-out expansion adds to its closed-form root, so the executed
    /// leg clears the target without a search (D122).
    /// @dev The closed form rounds up and lands at or over the real root of the vpAMM's real
    /// curve, but execution can fall short of that curve. Its whole loss is a wei of FT from the
    /// direct mint's floor, a wei of R from the funding floor (worth the vpAMM price in FT), and
    /// `Pool.swap`'s rounding, a wei or two per tick-bitmap word boundary with at most about 116 of
    /// them, plus one Q96 unit of price. That is well under 1e8 wei FT. One raw unit adds at least
    /// `O_R*1e12/1e18` wei FT through the direct mint alone, about 1.3e15 for NGN and 6.8e12 near
    /// par, so one unit always covers it. It costs the swapper one raw unit of net, and the whole
    /// sizing at most 2 raw units over the least input at `gamma = 0` and 4 at `gamma <= 5%`
    /// (D120).
    uint256 internal constant PAD = 1;

    /// @dev The inputs D122's closed form reads: the rate, the funding rate, I2's budget and the
    /// vpAMM's virtual reserves, rounded against the swapper.
    struct SizingLocals {
        uint256 rate; // O_R
        uint256 lam; // lambda
        uint256 budget; // C_U in WAD, 0 at lambda <= 1
        uint256 xR; // the vpAMM's virtual R reserve, rounded up
        uint256 yF; // the vpAMM's virtual F reserve, rounded down
    }

    /// @notice Exact-in: sells `rIn` of the currency's RT on the vpAMM for FT. Canon's P1 swap leg,
    /// `Delta^swap_F = Y_F * Delta_R / (X_R + Delta_R)`.
    /// @dev It pays the R it just minted into the PoolManager and takes the F back to the core, so
    /// the core's own balances net to zero before it returns.
    /// @dev It asserts the fill rather than trusting it. `Pool.swap` can return short of an
    /// exact-input amount: it leaves its loop once the price reaches `sqrtPriceLimitX96`
    /// (`lib/v4-core/src/libraries/Pool.sol:344`) and books `amountSpecified -
    /// amountSpecifiedRemaining` rather than reverting (`:451-458`). That is reachable on a
    /// small-liquidity pool even with `_limit`'s MIN/MAX bound. `expansion` swaps all the R it just
    /// minted, so a short fill would leave unswapped R on the core with no signal; `IncompleteFill`
    /// makes it a revert instead of a silently smaller `fOut`.
    function swapRForF(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rIn)
        external
        returns (uint256 fOut)
    {
        // A one-raw-unit entry at `gamma > 0` is all fee and mints no R; `PoolManager.swap` would
        // revert `SwapAmountCannotBeZero` on it, so it swaps nothing instead (#101).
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
        c.xR += rIn; // the X_R ledger moves by the R the core settled into the pool
    }

    /// @notice Exact-out: buys exactly `rOut` of the currency's RT from the vpAMM, spending at most
    /// `maxFIn` of FT. Canon's P2 swap leg, where `ExitMath.optimalR` has already fixed the R the
    /// exit exercises.
    /// @dev It asserts the fill before checking the cost. `Pool.swap` can deliver less than `rOut`
    /// for the reason `swapRForF` states, and a short fill would still pass `fIn <= maxFIn` (less R
    /// costs less F), so `IncompleteFill` is the guard that catches it. `contraction` needs the real
    /// `rOut`, or its redemption books the wrong `Delta_U`.
    /// @dev `maxFIn` cannot be checked before the swap runs, since the input is what falls out of
    /// an exact-output swap, so it is asserted after it.
    /// @dev A ZERO `rOut` SWAPS NOTHING AND COSTS NOTHING. A remainder of a few wei, left after an
    /// OTC reverse fill, gives `optimalR` zero, and `PoolManager.swap` reverts
    /// `SwapAmountCannotBeZero` on it. Returning zero instead lets `contraction` burn nothing and
    /// sweep the whole remainder to `Z_F` (D111), so the dust never reverts the swap.
    function swapFForRExactOut(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rOut, uint256 maxFIn)
        external
        returns (uint256 fIn)
    {
        return _swapFForRExactOut(poolManager, c, rOut, maxFIn);
    }

    function _swapFForRExactOut(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rOut, uint256 maxFIn)
        private
        returns (uint256 fIn)
    {
        if (rOut == 0) return 0;
        fIn = _buyR(poolManager, c, rOut);
        if (fIn > maxFIn) revert MaxFInExceeded(fIn, maxFIn);
        _settleR(poolManager, c, fIn, rOut);
    }

    /// @dev The exact-out vpAMM swap alone, `rOut` of R for F, leaving the core owing the F and
    /// owed the R inside the lock. Returns the F the pool charges.
    function _buyR(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rOut) private returns (uint256 fIn) {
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

    /// @dev Closes `_buyR`'s two open deltas: pays the F in, takes the R out to the core.
    function _settleR(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 fIn, uint256 rOut) private {
        _pay(poolManager, address(c.ft), fIn);
        poolManager.take(V4Currency.wrap(address(c.rt)), address(this), rOut);
        c.xR -= rOut; // the X_R ledger moves by the R the core took out of the pool
    }

    /// @notice Asks the swap's caller for `owed` of `token` through `IVARQCallback`, and checks the
    /// core's own balance rose by at least that much (D105).
    /// @dev The v3 swap-callback pattern: v4 cannot debit another address's balance, so the caller
    /// pays the core directly. A `DELEGATECALL` keeps `msg.sender`, so the callback reaches the
    /// core's caller, and `address(this)` is the core.
    function collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) external {
        _collect(token, id, owed, data);
    }

    function _collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) private {
        uint256 before = token.balanceOf(address(this));
        IVARQCallback(msg.sender).varqCallback(id, address(token), owed, data);
        uint256 received = token.balanceOf(address(this)) - before;
        if (received < owed) revert MetaVifi.UnderPaid(address(token), received, owed);
    }

    /// @notice An expansion's OTC branch and, for exact-out, the size of its VARQ leg (D122, D124).
    /// Returns the USD the OTC leg filled, the FT it delivers, and the gross USD the VARQ leg mints
    /// with, which `expansion` runs through its unchanged mint and swap.
    /// @dev EXACT-IN (`amountSpecified < 0`) IS TODAY'S BRANCH: `OtcLib.tryForward` on the whole
    /// input, and the rest goes to the mint.
    /// @dev EXACT-OUT asks OTC for its capped share of the FT target first, then sizes the VARQ
    /// leg for what is left in closed form: D122's root rounded up to raw USDC units, `PAD` more,
    /// then grossed up by `gamma` (D121). No search and no replay of the swap. OTC books nothing
    /// that sizing reads: it moves neither supply nor `S_U`, so `lambda` and the budget read here
    /// are the ones the mint reads next.
    function forward(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amountSpecified
    ) external returns (uint256 filled, uint256 otcFt, uint256 rest) {
        if (amountSpecified < 0) {
            uint256 usdcIn = _exactIn(amountSpecified);
            (filled, otcFt) = OtcLib.tryForward(otcOf, rentPerShare, currencies, id, usdcIn);
            return (filled, otcFt, usdcIn - filled);
        }
        // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
        uint256 ftOut = uint256(amountSpecified);
        (filled, otcFt) = OtcLib.tryForwardExactOut(otcOf, rentPerShare, currencies, id, ftOut);
        if (otcFt < ftOut) rest = _usdcInForFtOut(poolManager, CoreLib.currency(currencies, id), id, ftOut - otcFt);
    }

    /// @notice Canon's P2 exit (`core-maths.md:294` Definition 7, `:345-351` the flow), both
    /// modes, with its OTC branch first (D119, D124). Returns the FT in and the USDC owed, OTC leg
    /// included. `MetaVifi.contraction` is this call plus the payout and the P step; its NatSpec
    /// carries the reasoning.
    /// @dev IT DOES NOT PAY. The payout draws any shortfall from the AYC venue and books the
    /// venue's rounding against `A_U` (D110, amended 2026-09-27), and `aU` is a bare slot a
    /// delegatecalled library cannot take by reference, so the core pays through its one `_fund`.
    /// @dev EXACT-IN (`amountSpecified < 0`) is the exit `MetaVifi._exit` ran, moved here
    /// unchanged (D126). EXACT-OUT is D123: the USDC target fixes `Delta_U` and so
    /// `Delta^opt_R` (canon Remark 4, `:371`), and the vpAMM prices the FT that buys it.
    function contraction(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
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

    /// @dev `contraction`'s exact-in half: the OTC branch on the whole `ftIn`, and the rest through
    /// the ordinary exit (D119). Returns the USDC both legs pay. A frame of its own, as is the
    /// exact-out half, because one frame for both modes is past the 16 slots the optimizer-off,
    /// `viaIR`-off build `forge coverage` compiles with can reach.
    function _contractionExactIn(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 ftIn,
        bytes calldata data
    ) private returns (uint256 usdcOut) {
        (uint256 filled, uint256 otcUsdc) = OtcLib.tryReverse(otcOf, rentPerShare, currencies, id, ftIn);
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);
        // D119: the rest, `ftIn - filled`, runs the ordinary exit
        if (filled < ftIn) usdcOut = _exit(poolManager, rentPerShare, c, id, ftIn - filled, data, ftIn);
        else _collect(IERC20(address(c.ft)), id, ftIn, data);
        usdcOut += otcUsdc;
    }

    /// @dev `contraction`'s exact-out half: the OTC branch on its capped share of the USDC target
    /// (D124), and the rest through D123's exit. Returns the whole FT input.
    function _contractionExactOut(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 usdcOut,
        bytes calldata data
    ) private returns (uint256 ftIn) {
        (uint256 filled, uint256 otcUsdc) = OtcLib.tryReverseExactOut(otcOf, rentPerShare, currencies, id, usdcOut);
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);
        if (otcUsdc < usdcOut) {
            ftIn = _exitExactOut(poolManager, rentPerShare, c, id, usdcOut - otcUsdc, filled, data);
        } else {
            ftIn = filled;
            _collect(IERC20(address(c.ft)), id, ftIn, data);
        }
    }

    /// @dev The exit's ordinary path on `exitF` of fiat: the quadratic, the effects, the payment,
    /// the vpAMM buy-back, the exercise and the `Z_F` sweep. Moved from `MetaVifi._exit` unchanged
    /// (D126). Returns the USDC this path pays out.
    /// @dev THE EFFECTS LAND BEFORE THE CALLBACK, per FRE-PI: every figure is fixed by `optR`, which
    /// is known before any interaction. The whole `ftIn`, the OTC leg included, is collected here,
    /// before the swap, because the core pays the PoolManager with it.
    function _exit(
        IPoolManager poolManager,
        mapping(bytes32 => uint256) storage rentPerShare,
        MetaVifi.Currency storage c,
        bytes32 id,
        uint256 exitF,
        bytes calldata data,
        uint256 ftIn
    ) private returns (uint256 usdcOut) {
        uint256 rate = CoreLib.pR(c); // P_R = S_F/S_R
        uint256 optR;
        {
            (uint256 xR, uint256 yF) = CoreLib.reserves(poolManager, c);
            optR = ExitMath.optimalR(exitF, xR, yF, rate); // Delta^opt_R
        }
        uint256 redeemed = optR / USDC_TO_WAD; // Delta_U = Delta^opt_R; 1 R is par 1 USD, floored to 6dp
        uint256 fee = Math.mulDiv(redeemed, c.gamma, 1e18, Math.Rounding.Ceil); // Delta_U * gamma, the terminal skim, rounded up
        usdcOut = redeemed - fee; // Delta^out_U = Delta_U(1-gamma)
        _book(rentPerShare, c, id, redeemed, fee);
        emit IVARQ.Contraction(id, msg.sender, exitF, usdcOut);

        _collect(IERC20(address(c.ft)), id, ftIn, data);
        // A dust `exitF` gives `optR == 0`: the swap is skipped, nothing burns, and the whole
        // remainder sweeps to `Z_F` below (D111).
        uint256 fIn = _swapFForRExactOut(poolManager, c, optR, exitF);

        uint256 available = exitF - fIn; // Delta_F*; exitF >= fIn is this library's own MaxFInExceeded
        uint256 required = Math.mulDiv(optR, rate, 1e18); // Delta^opt_R * P_R, the exercise leg
        if (available < required) revert MetaVifi.ExerciseShortfall(available, required);
        CoreLib.burn(c, required, optR); // subtlety 1
        c.zF += available - required; // subtlety 2, D111: Delta^ref_F sweeps to Z_F
    }

    /// @dev D123: the exit that pays exactly `usdcOut`. The target fixes the gross `Delta_U`
    /// (D121's gross-up, canon Remark 4's `Delta^out_U/(1-gamma)`) and with it
    /// `Delta^opt_R = Delta_U`; the vpAMM's exact-out swap prices the F that buys it; the exercise
    /// charges `ceil(optR*S_F/S_R)` and burns `floor(optR*P_R)` with `P_R` floored as exact-in has
    /// it, and what lies between sweeps to `Z_F`.
    /// Returns the whole FT input, the OTC leg's `otcFiat` included.
    /// @dev THE SWAP RUNS BEFORE THE CALLBACK, the one order exact-in cannot use: the FT input is
    /// what falls out of the swap. The swap leaves the core owing F inside the lock; the callback
    /// then collects exactly what is owed and the core settles. The ledger effects still land
    /// before either interaction.
    /// @dev The fee is `redeemed - usdcOut`, which is exactly `ceil(redeemed*gamma)`, the fee an
    /// exact-in exit of the same `Delta_U` books: the gross-up is the least gross whose net covers
    /// `usdcOut` (D121), so its net is `usdcOut` to the unit and every raw unit of `Delta_U` is
    /// booked (D120).
    function _exitExactOut(
        IPoolManager poolManager,
        mapping(bytes32 => uint256) storage rentPerShare,
        MetaVifi.Currency storage c,
        bytes32 id,
        uint256 usdcOut,
        uint256 otcFiat,
        bytes calldata data
    ) private returns (uint256 ftIn) {
        uint256 rate = CoreLib.pR(c); // P_R = S_F/S_R
        uint256 redeemed = VARQMath.grossUp(usdcOut, c.gamma); // Delta_U = Delta^out_U/(1-gamma)
        uint256 optR = redeemed * USDC_TO_WAD; // Delta^opt_R = Delta_U, 1 R is par 1 USD
        _book(rentPerShare, c, id, redeemed, redeemed - usdcOut);

        uint256 fIn = _buyR(poolManager, c, optR); // Delta^swap_F, the pool's own exact-out price
        uint256 required = Math.mulDiv(optR, rate, 1e18); // Delta^opt_R * P_R, burned as exact-in burns
        // Charged off the unfloored ratio S_F/S_R and rounded up: the floored `rate` would undercharge
        // by up to a wei per R exercised.
        uint256 charged = Math.mulDiv(optR, c.ft.totalSupply(), c.rt.totalSupply(), Math.Rounding.Ceil);
        ftIn = otcFiat + fIn + charged;
        emit IVARQ.Contraction(id, msg.sender, fIn + charged, usdcOut);
        _collect(IERC20(address(c.ft)), id, ftIn, data);
        _settleR(poolManager, c, fIn, optR);

        CoreLib.burn(c, required, optR); // subtlety 1: the exercised leg alone leaves supply
        c.zF += charged - required; // D120: the exercise's rounding sweeps to Z_F
    }

    /// @dev P2's ledger terms for one exit: `S_U' = S_U - Delta_U` on the gross, and the fee split
    /// `alpha`/`beta` into `Q_U`/`B_U` and the rent index (`core-maths.md:351`).
    function _book(
        mapping(bytes32 => uint256) storage rentPerShare,
        MetaVifi.Currency storage c,
        bytes32 id,
        uint256 redeemed,
        uint256 fee
    ) private {
        c.sU -= redeemed; // S_U' = S_U - Delta_U, the supply leg, on the GROSS
        (uint256 alphaShare, uint256 betaShare, uint256 liveShares) = CoreLib.splitFee(c, fee);
        c.qU += alphaShare; // Q_U' = Q_U + alpha*Delta_U*gamma
        c.bU += betaShare; // B_U' = B_U + beta*Delta_U*gamma
        CoreLib.accrueRent(rentPerShare, id, betaShare, liveShares); // and the same dollars, per unit of S_G
    }

    /// @dev The exact-in size of a negative `amountSpecified`. It refuses `type(int256).min`, whose
    /// negation would overflow into `Panic(0x11)` (PR #226 audit, finding 2).
    function _exactIn(int256 amountSpecified) private pure returns (uint256) {
        if (amountSpecified == type(int256).min) revert AmountSpecifiedOutOfRange();
        // forge-lint: disable-next-line(unsafe-typecast) , amountSpecified is negative and above type(int256).min here, so -amountSpecified is positive
        return uint256(-amountSpecified);
    }

    /// @dev D122: a gross USDC whose VARQ leg yields at least `ftOut` of FT, within a few raw units
    /// of the least. The closed form runs on the vpAMM's virtual reserves, which is the curve
    /// `Pool.swap` trades on, and every step rounds against the swapper; `PAD` covers what
    /// execution loses against that curve.
    function _usdcInForFtOut(IPoolManager poolManager, MetaVifi.Currency storage c, bytes32 id, uint256 ftOut)
        private
        view
        returns (uint256)
    {
        SizingLocals memory s;
        s.rate = c.rateSource.rate(id); // O_R, the read _mintLegs repeats in this block
        s.lam = CoreLib.lambda(c, id, s.rate);
        s.budget = s.lam <= 1e18 ? 0 : CoreLib.headroom(c) * USDC_TO_WAD;
        {
            PoolId pid = c.vpammKey.toId();
            (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(pid);
            uint128 liquidity = poolManager.getLiquidity(pid);
            // Virtual reserves: amount0 = L*2^96/sqrtP, amount1 = L*sqrtP/2^96. R's side rounds up
            // and F's side down, which can only lower the curve the root is taken on.
            if (c.ftIsCurrency0) {
                s.yF = Math.mulDiv(liquidity, 1 << 96, sqrtPriceX96);
                s.xR = Math.mulDiv(liquidity, sqrtPriceX96, 1 << 96, Math.Rounding.Ceil);
            } else {
                s.xR = Math.mulDiv(liquidity, 1 << 96, sqrtPriceX96, Math.Rounding.Ceil);
                s.yF = Math.mulDiv(liquidity, sqrtPriceX96, 1 << 96);
            }
        }
        uint256 u = VARQMath.netForFtOut(ftOut, s.rate, s.lam, s.budget, s.xR, s.yF);
        return VARQMath.grossUp(Math.ceilDiv(u, USDC_TO_WAD) + PAD, c.gamma);
    }

    /// @dev Pays `amount` of `token` from the core into the PoolManager: v4's sync, transfer,
    /// settle.
    function _pay(IPoolManager poolManager, address token, uint256 amount) private {
        poolManager.sync(V4Currency.wrap(token));
        IERC20(token).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    /// @dev The widest valid bound in the direction this swap moves price, `MIN_SQRT_PRICE + 1` or
    /// `MAX_SQRT_PRICE - 1` per `Pool.swap`'s own `PriceLimitOutOfBounds` check. It is not slippage
    /// control. `Pool.swap`'s `amountSpecified == 0` early return sits before either price-limit
    /// check, so a route that leaned on it would have no bound at all. The contraction's real bound
    /// on this leg is `maxFIn`; a composed route's is its own minimum on the final output.
    /// @dev THE EXTREME LIMIT IS DELIBERATE, NOT AN UNSET DEFAULT (D130, #178). A tighter bound would
    /// guard against a price someone else moved before this leg runs, and since D108 only the core
    /// can move this pool: `vpAMMHook` refuses every other swapper, liquidity add and donation.
    /// `IncompleteFill` already refuses a fill the pool cuts short.
    function _limit(bool zeroForOne) private pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }
}
