// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/src/libraries/SqrtPriceMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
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
/// core and the swap is the core's own. They assume a lock is already open (D104): outside one,
/// `PoolManager.swap` reverts `ManagerLocked`, which is the permissionless entry's first guard
/// (D105).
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
    /// @notice An exact-out expansion executed less FT than it was sized for. The sizing checks
    /// its candidate against the vpAMM's own arithmetic with `SLACK` to spare, so this is a guard,
    /// not a path.
    error ExactOutShortfall(uint256 produced, uint256 requested);
    /// @notice The exact-out sizing did not converge within `MAX_STEPS` raw units of its closed
    /// form. A guard against a closed form gone wrong, not a path.
    error ExactOutUnsized(uint256 ftOut);

    /// @notice FT wei the exact-out sizing keeps in hand against the real swap. `Pool.swap` steps
    /// at each tick-bitmap word boundary and each step floors its output, so a swap can land a wei
    /// or two per boundary under the single-step arithmetic the sizing replays; a full-range pool
    /// has about 116 boundaries. It costs the swapper at most 2.56e-16 FT (D122).
    uint256 internal constant SLACK = 256;

    /// @notice The most raw USDC units the sizing walks from its closed form before giving up.
    uint256 internal constant MAX_STEPS = 64;

    /// @dev The inputs D122's sizing reads once and replays per candidate.
    struct SizingLocals {
        uint256 rate; // O_R
        uint256 lam; // lambda
        uint256 budget; // C_U in WAD, 0 at lambda <= 1
        uint160 sqrtPriceX96;
        uint128 liquidity;
        bool rIsCurrency0;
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
        // Giving R, taking F: zeroForOne names R's side, true exactly when FT is not currency0.
        bool zeroForOne = !c.ftIsCurrency0;
        BalanceDelta d = poolManager.swap(
            c.vpammKey,
            // forge-lint: disable-next-line(unsafe-typecast) , rIn is an 18-dp token amount, orders of magnitude under type(int256).max
            SwapParams({zeroForOne: zeroForOne, amountSpecified: -int256(rIn), sqrtPriceLimitX96: _limit(zeroForOne)}),
            ""
        );
        (int128 rLeg, int128 fLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        uint256 paid = uint256(uint128(-rLeg));
        if (paid != rIn) revert IncompleteFill(paid, rIn);
        fOut = uint256(uint128(fLeg));
        _pay(poolManager, address(c.rt), rIn);
        poolManager.take(V4Currency.wrap(address(c.ft)), address(this), fOut);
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
        uint256 received = uint256(uint128(rLeg));
        if (received != rOut) revert IncompleteFill(received, rOut);
        fIn = uint256(uint128(-fLeg));
    }

    /// @dev Closes `_buyR`'s two open deltas: pays the F in, takes the R out to the core.
    function _settleR(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 fIn, uint256 rOut) private {
        _pay(poolManager, address(c.ft), fIn);
        poolManager.take(V4Currency.wrap(address(c.rt)), address(this), rOut);
    }

    /// @notice Asks the swap's caller for `owed` of `token` through `IVARQCallback`, and checks the
    /// core's own balance rose by at least that much (D105).
    /// @dev The v3 swap-callback pattern: v4 cannot debit another address's balance, so the caller
    /// translates to v4 balances, not the core. A `DELEGATECALL` keeps `msg.sender`, so the callback
    /// reaches the core's caller, and `address(this)` is the core.
    function collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) external {
        _collect(token, id, owed, data);
    }

    function _collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) private {
        uint256 before = token.balanceOf(address(this));
        IVARQCallback(msg.sender).varqCallback(id, address(token), owed, data);
        uint256 received = token.balanceOf(address(this)) - before;
        if (received < owed) revert MetaVifi.UnderPaid(address(token), received, owed);
    }

    /// @notice Pays a swap's USDC to `recipient` out of the core's idle balance, never out of the
    /// AYC venue (D110). A swap that finds idle short reverts rather than withdrawing mid-swap.
    function payIdle(IERC20 usdc, address recipient, uint256 amount) external {
        _payIdle(usdc, recipient, amount);
    }

    function _payIdle(IERC20 usdc, address recipient, uint256 amount) private {
        uint256 idle = usdc.balanceOf(address(this));
        if (idle < amount) revert MetaVifi.InsufficientIdle(idle, amount);
        usdc.safeTransfer(recipient, amount);
    }

    /// @notice An expansion's OTC branch and, for exact-out, the size of its VARQ leg (D122, D124).
    /// Returns the USD the OTC leg filled, the FT it delivers, and the gross USD the VARQ leg mints
    /// with, which `expansion` runs through its unchanged mint and swap.
    /// @dev EXACT-IN (`amountSpecified < 0`) IS TODAY'S BRANCH: `OtcLib.tryForward` on the whole
    /// input, and the rest goes to the mint.
    /// @dev EXACT-OUT asks OTC for its capped share of the FT target first, then sizes the VARQ
    /// leg for what is left: D122's closed form, checked and walked in raw USDC units against the
    /// vpAMM's own integer arithmetic until the leg yields the remainder plus `SLACK`, then grossed
    /// up by `gamma` (D121). OTC books nothing that sizing reads: it moves neither supply nor
    /// `S_U`, so `lambda` and the budget read here are the ones the mint reads next.
    function forward(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amountSpecified
    ) external returns (uint256 filled, uint256 otcFt, uint256 rest) {
        if (amountSpecified < 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amountSpecified is negative here, so -amountSpecified is positive
            uint256 usdcIn = uint256(-amountSpecified);
            (filled, otcFt) = OtcLib.tryForward(otcOf, rentPerShare, currencies, id, usdcIn);
            return (filled, otcFt, usdcIn - filled);
        }
        // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
        uint256 ftOut = uint256(amountSpecified);
        (filled, otcFt) = OtcLib.tryForwardExactOut(otcOf, rentPerShare, currencies, id, ftOut);
        if (otcFt < ftOut) rest = _usdcInForFtOut(poolManager, CoreLib.currency(currencies, id), ftOut - otcFt);
    }

    /// @notice Canon's P2 exit (`core-maths.md:294` Definition 7, `:345-351` the flow), both
    /// modes, with its OTC branch first (D119, D124), its payout out of idle (D110) and its P
    /// step. `MetaVifi.contraction` is this call; its NatSpec carries the reasoning.
    /// @dev EXACT-IN (`amountSpecified < 0`) is the exit `MetaVifi._exit` ran, moved here
    /// unchanged (D126). EXACT-OUT is D123: the USDC target fixes `Delta_U` and so
    /// `Delta^opt_R` (canon Remark 4, `:371`), and the vpAMM prices the FT that buys it.
    function contraction(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        IERC20 usdc,
        bytes32 id,
        int256 amountSpecified,
        address recipient,
        bytes calldata data
    ) external returns (uint256 ftIn, uint256 usdcOut) {
        if (amountSpecified == 0) revert MetaVifi.ZeroAmount();
        if (amountSpecified < 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amountSpecified is negative here, so -amountSpecified is positive
            ftIn = uint256(-amountSpecified);
            usdcOut = _contractionExactIn(otcOf, rentPerShare, currencies, poolManager, id, ftIn, data);
        } else {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
            usdcOut = uint256(amountSpecified);
            ftIn = _contractionExactOut(otcOf, rentPerShare, currencies, poolManager, id, usdcOut, data);
        }
        _payIdle(usdc, recipient, usdcOut);
        CoreLib.assertRLocation(poolManager, CoreLib.currency(currencies, id));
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
        uint256 fee = Math.mulDiv(redeemed, c.gamma, 1e18); // Delta_U * gamma, the terminal skim
        usdcOut = redeemed - fee; // Delta^out_U = Delta_U(1-gamma)
        _book(rentPerShare, c, id, redeemed, fee);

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
    /// @dev The fee is `redeemed - usdcOut`, at least `floor(redeemed*gamma)`: the gross-up's
    /// rounding is fee, so every raw unit of `Delta_U` is booked (D120).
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
        (uint256 alphaShare, uint256 betaShare, uint256 shareSupply) = CoreLib.splitFee(c, fee);
        c.qU += alphaShare; // Q_U' = Q_U + alpha*Delta_U*gamma
        c.bU += betaShare; // B_U' = B_U + beta*Delta_U*gamma
        CoreLib.accrueRent(rentPerShare, id, betaShare, shareSupply); // and the same dollars, per unit of S_G
    }

    /// @dev D122: the least gross USDC whose VARQ leg yields at least `ftOut` of FT. The closed form
    /// runs on the vpAMM's virtual reserves, which is the curve `Pool.swap` trades on; the check
    /// replays the leg exactly as execution computes it.
    function _usdcInForFtOut(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 ftOut)
        private
        view
        returns (uint256)
    {
        SizingLocals memory s;
        s.rate = c.rateSource.rate(); // O_R, the read _mintLegs repeats in this block
        s.lam = CoreLib.lambda(c, s.rate);
        s.budget = s.lam <= 1e18 ? 0 : CoreLib.headroom(c) * USDC_TO_WAD;
        PoolId pid = c.vpammKey.toId();
        (s.sqrtPriceX96,,,) = poolManager.getSlot0(pid);
        s.liquidity = poolManager.getLiquidity(pid);
        s.rIsCurrency0 = !c.ftIsCurrency0;

        uint256 want = ftOut + SLACK;
        uint256 n;
        {
            // Virtual reserves: amount0 = L*2^96/sqrtP, amount1 = L*sqrtP/2^96.
            uint256 a0 = Math.mulDiv(s.liquidity, 1 << 96, s.sqrtPriceX96);
            uint256 a1 = Math.mulDiv(s.liquidity, s.sqrtPriceX96, 1 << 96);
            (uint256 xR, uint256 yF) = s.rIsCurrency0 ? (a0, a1) : (a1, a0);
            n = Math.ceilDiv(VARQMath.netForFtOut(want, s.rate, s.lam, s.budget, xR, yF), USDC_TO_WAD);
        }
        if (n == 0) n = 1;
        uint256 steps;
        while (_yield(s, n) < want) {
            n += 1;
            if (++steps > MAX_STEPS) revert ExactOutUnsized(ftOut);
        }
        while (n > 1 && _yield(s, n - 1) >= want) {
            n -= 1;
            if (++steps > MAX_STEPS) revert ExactOutUnsized(ftOut);
        }
        return VARQMath.grossUp(n, c.gamma);
    }

    /// @dev The FT an expansion's VARQ leg yields for `n` raw USDC net, as execution computes it:
    /// `_mintLegs`' two floors and I2 rule, then one `SqrtPriceMath` step, which is `Pool.swap`'s
    /// arithmetic at fee 0 inside one tick-bitmap word.
    function _yield(SizingLocals memory s, uint256 n) private pure returns (uint256) {
        uint256 u = n * USDC_TO_WAD;
        uint256 rIn = VARQMath.fundedR(u, s.lam, s.budget);
        uint160 next = SqrtPriceMath.getNextSqrtPriceFromInput(s.sqrtPriceX96, s.liquidity, rIn, s.rIsCurrency0);
        uint256 swapF = s.rIsCurrency0
            ? SqrtPriceMath.getAmount1Delta(next, s.sqrtPriceX96, s.liquidity, false)
            : SqrtPriceMath.getAmount0Delta(s.sqrtPriceX96, next, s.liquidity, false);
        return Math.mulDiv(u, s.rate, 1e18) + swapF; // Delta_F + Delta^swap_F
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
    function _limit(bool zeroForOne) private pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }
}
