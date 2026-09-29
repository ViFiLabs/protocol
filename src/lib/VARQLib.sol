// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";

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
/// @dev IT ALSO HOLDS THE WHOLE CONTRACTION (D126), because `MetaVifi` sits against EIP-170 and an
/// external library's code is not inlined into it. `forward` runs an expansion's OTC branch;
/// `contraction` runs the exit that used to be `MetaVifi.contraction`'s body, unchanged.
/// @dev EXACT-IN ONLY (D106). A positive `amountSpecified` asks for an exact output, and both entry
/// points refuse it with `ExactOutNotImplemented` until exact-out lands.
library VARQLib {
    using SafeERC20 for IERC20;

    error IncompleteFill(uint256 filled, uint256 requested);
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);
    /// @notice A swap asked for an exact output (`amountSpecified > 0`), which is not built yet
    /// (D106). Exact-in (`amountSpecified < 0`) is the one mode the core runs.
    error ExactOutNotImplemented();
    /// @notice `amountSpecified` was `type(int256).min`, whose size has no `int256` negation, so
    /// it cannot be read as an exact-in amount.
    error AmountSpecifiedOutOfRange();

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
        if (fIn > maxFIn) revert MaxFInExceeded(fIn, maxFIn);
        _pay(poolManager, address(c.ft), fIn);
        poolManager.take(V4Currency.wrap(address(c.rt)), address(this), rOut);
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

    /// @notice An expansion's OTC branch (D119). Returns the USD the OTC leg filled, the FT it
    /// delivers, and the gross USD left for the VARQ leg, which `expansion` runs through its mint
    /// and swap.
    /// @dev `OtcLib.tryForward` on the whole exact-in input, and the rest goes to the mint.
    function forward(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 id,
        int256 amountSpecified
    ) external returns (uint256 filled, uint256 otcFt, uint256 rest) {
        uint256 usdcIn = _exactIn(amountSpecified);
        (filled, otcFt) = OtcLib.tryForward(otcOf, rentPerShare, currencies, id, usdcIn);
        rest = usdcIn - filled;
    }

    /// @notice Canon's P2 exit (`core-maths.md:294` Definition 7, `:345-351` the flow), with its
    /// OTC branch first (D119). Returns the FT in and the USDC owed, OTC leg included.
    /// `MetaVifi.contraction` is this call plus the payout and the P step; its NatSpec carries the
    /// reasoning.
    /// @dev IT DOES NOT PAY. The payout draws any shortfall from the AYC venue and books the
    /// venue's rounding against `A_U` (D110, amended 2026-09-27), and `aU` is a bare slot a
    /// delegatecalled library cannot take by reference, so the core pays through its one `_fund`.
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
        ftIn = _exactIn(amountSpecified);
        usdcOut = _contractionExactIn(otcOf, rentPerShare, currencies, poolManager, id, ftIn, data);
    }

    /// @dev `contraction`'s body: the OTC branch on the whole `ftIn`, and the rest through the
    /// ordinary exit (D119). Returns the USDC both legs pay. A frame of its own, because one frame
    /// for the entry's arguments and this body is past the 16 slots the optimizer-off, `viaIR`-off
    /// build `forge coverage` compiles with can reach.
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

    /// @dev The exit's ordinary path on `exitF` of fiat: the quadratic, the effects, the payment,
    /// the vpAMM buy-back, the exercise and the `Z_F` sweep. Moved from `MetaVifi.contraction`
    /// unchanged (D126). Returns the USDC this path pays out.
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
        emit IMetaVifi.Contraction(id, msg.sender, exitF, usdcOut);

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

    /// @dev The exact-in size of a nonzero `amountSpecified`. It refuses exact-out (D106) and
    /// `type(int256).min`, whose negation would overflow into `Panic(0x11)` (PR #226 audit,
    /// finding 2).
    function _exactIn(int256 amountSpecified) private pure returns (uint256) {
        if (amountSpecified > 0) revert ExactOutNotImplemented();
        if (amountSpecified == type(int256).min) revert AmountSpecifiedOutOfRange();
        // forge-lint: disable-next-line(unsafe-typecast) , amountSpecified is negative and above type(int256).min here, so -amountSpecified is positive
        return uint256(-amountSpecified);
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
