// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {MetaVifi} from "./MetaVifi.sol";

/// @notice The user-facing round trip plus the core-gated vpAMM swap executors
/// `MetaVifi`'s `expansion`/`contraction` delegate their
/// swap MECHANISM to, synchronously. `usdcToFiat`/`fiatToUsdc` are the protocol's only
/// PERMISSIONLESS entry points — everything they call (`expansion`, `contraction`, the executors
/// below) is gated, this layer is not. Canon: R is protocol-internal and must never rest
/// anywhere but `X_R` (the pool) or `Z_R` (the parked book), and must never reach a user
/// (`core-maths.md:87`, `:150`) — a call transiently holding R while it is IN FLIGHT between
/// those two places violates neither, which is what makes a router-mediated hop legal at all.
/// @dev NOT built on `v4-periphery`'s `V4Router`. A `0.8.30` file extending it fails
/// `forge build` at IMPORT RESOLUTION — `V4Router.sol` imports the uniswap-scoped v4-core's
/// `types/PoolOperation.sol`, which the pinned `lib/v4-core` does not have (`SwapParams` is
/// still a member of `IPoolManager`, `lib/v4-core/src/interfaces/IPoolManager.sol:146`) —
/// before its pinned `0.8.26` pragma is
/// even reached. Hand-rolled on `IPoolManager.unlock` instead: the same shape `MetaVifi` used
/// before minting moved to `PositionManager` and the unlock machinery came out, now
/// generalized from one settled leg to a settle-or-take over both.
/// @dev UNLOCKS ARE SEQUENTIAL, NEVER NESTED. `expansion`/`contraction` each
/// open and close their own unlock for the vpAMM leg before returning, so by the time
/// `usdcToFiat`/`fiatToUsdc` open a second one for the ssAMM hop, the first is already
/// closed — v4 reverts on a nested unlock, so folding the two into one lock is not an option.
contract ViFiRouter is IUnlockCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    /// @notice One swap on either pool, carried through the unlock payload. `key` names the
    /// pool (`c.vpammKey` or `c.ssammKey` — mechanically the same `poolManager.swap`); `swap`
    /// is v4's own directioned params, already signed by the caller (negative
    /// `amountSpecified` for exact-input, positive for exact-output); `swapper` is who
    /// `_settle`/`_take` move tokens against — `metaVifi` for the two executors below, this
    /// contract itself for the ssAMM hop the routes run directly (which party holds R in flight
    /// changes; the mechanism does not).
    /// @dev The pool comes in on the payload rather than off a lookup: `unlockCallback` has
    /// no currency id to look one up with, only the bytes the functions below passed into
    /// `unlock`. Not a widened surface either way — v4 calls `unlockCallback` only on the
    /// address that called `unlock`, so the only bytes that can arrive here are ones this
    /// contract itself passed.
    /// @dev `swapper` WIDENS `_settle`'s THEORETICAL pull surface, from a `metaVifi` hardcoded
    /// into the function body to whatever this field is populated with — every call site
    /// today passes a literal `metaVifi` or `address(this)`, never a value threaded from external
    /// input, so nothing attacker-chosen reaches it in practice. What stands behind that if a
    /// future call site ever passed something else is the same fact the paragraph above
    /// already leans on: v4 calls `unlockCallback` only on the address that itself called
    /// `unlock`, so this whole struct only ever arrives with values this contract chose.
    /// Before this generalization the hardcoded `metaVifi` was a second, independent defense on
    /// top of that; now it is the only one.
    struct SwapCallbackParams {
        PoolKey key;
        SwapParams swap;
        address swapper;
    }

    error NotMetaVifi();
    error NotPoolManager();
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);
    error IncompleteFill(uint256 filled, uint256 requested);
    error ZeroMetaVifi();
    error SlippageExceeded(uint256 out, uint256 minOut);
    error ZeroAmountIn();
    error ZeroRecipient();

    IPoolManager internal immutable poolManager;

    /// @notice The bound `MetaVifi` — the only address these executors answer to, and the
    /// only address they ever pay a swap's cost to or deliver its proceeds to.
    address internal immutable metaVifi;

    /// @notice Gates both swap executors to the bound core, mirroring `MetaVifi.onlyRouter`
    /// exactly — checked before the body, so a call from anywhere else answers `NotMetaVifi`
    /// rather than whatever `MetaVifi.currency` would have said about an id it never looked
    /// up.
    modifier onlyMetaVifi() {
        if (msg.sender != metaVifi) revert NotMetaVifi();
        _;
    }

    /// @dev `metaVifi_` is guarded and `poolManager_` is not, and the difference is what each
    /// address does here. `metaVifi_` is immutable and privilege-gating — `onlyMetaVifi` can never be
    /// satisfied again if it started at zero, permanently bricking the contract — the same
    /// reasoning `BaseAYCAdapter` guards its own `metaVifi_` on. `poolManager_` gates nothing; a
    /// wrong value fails loudly the first time any executor tries to unlock it, the same
    /// posture `MetaVifi`'s own constructor already takes on the rented infra it stores.
    constructor(address poolManager_, address metaVifi_) {
        if (metaVifi_ == address(0)) revert ZeroMetaVifi();
        poolManager = IPoolManager(poolManager_);
        metaVifi = metaVifi_;
    }

    /// @notice The whole round trip's entry leg: USDC in, `id`'s fiat (`rwaFiat`) out to `to`.
    /// Canon's P1 entry (`expansion`) mints and forward-swaps to FT, then this hop sells that
    /// FT into the ssAMM for `rwaFiat`. Permissionless — anyone may call this for anyone.
    /// @dev PULLS `usdcIn` FROM THE CALLER FIRST, unlike `swapRForF`/`swapFForRExactOut`
    /// below. Those two run gated `onlyMetaVifi`, so `metaVifi` has already moved the money into
    /// place before calling either; this function is `expansion`'s CALLER, and `expansion`'s own
    /// `_mint` pulls its `usdcIn` off `msg.sender` (`MetaVifi._mint`), which from inside
    /// `MetaVifi` is this contract, not the end user. So this contract must hold `usdcIn`
    /// and have approved `metaVifi` for it before ever calling `expansion` — read off `MetaVifi
    /// .usdc()` rather than duplicating the address, so there is one source of truth for
    /// which token the core actually escrows.
    /// @dev `expansion` is paid `address(this)`, not `to` — the ssAMM hop needs FT on hand to
    /// sell, and `expansion` itself carries no `minFOut` (see its own
    /// docblock), so the only slippage floor on the WHOLE route is `minFiatOut` below,
    /// checked against the FINAL output, never an intermediate leg.
    /// @dev THE SSAMM LEG REUSES `_swapExactly`/`_settle`/`_take` UNCHANGED IN SHAPE,
    /// on `c.ssammKey` instead of `c.vpammKey` and with `address(this)` as the `swapper`
    /// instead of `metaVifi` — mechanically the same `poolManager.swap` `swapRForF` below runs
    /// (`SSAMMHook.beforeSwap` prices it via `beforeSwapReturnDelta` against the hook's own
    /// reserves rather than tick liquidity, but that is `Pool.swap`'s concern, not this
    /// contract's). `zeroForOne` is computed from the two addresses directly — unlike
    /// `vpammKey`, the registry stores no `ftIsCurrency0` twin for `ssammKey`
    /// (`MetaVifi.registerCurrency` does the same comparison at registration to check the
    /// key).
    /// @dev ASSERTS THE SSAMM LEG FILLED EXACTLY, the same defensive posture `swapRForF`
    /// takes on the vpAMM leg — `SSAMMHook.beforeSwap` returns the specified delta as exactly
    /// `-amountSpecified` (`SSAMMHook.sol:409-412`), so a short fill is not a documented
    /// possibility here the way `Pool.swap`'s price-limit early exit is, but `expansion` swaps
    /// ALL of `ftOut` with nothing left to reconcile a shortfall against, so the same
    /// `IncompleteFill` guard is cheap insurance rather than a restated risk.
    /// @dev `sqrtPriceLimitX96` is passed via `_priceLimit` for the same reason it is on the
    /// vpAMM legs and is equally inert here — see that function's own docblock and
    /// `SSAMMHook.beforeSwap`'s (`SSAMMHook.sol:363-365`): the hook zeroes the swap amount
    /// before `Pool.swap` ever validates the limit.
    /// @dev FRE-PI's R step: `usdcIn == 0` and `to == address(0)` are refused by name up
    /// front, rather than left to whatever downstream call happens to catch them today.
    /// Verified rather than assumed (measured on this fixture, guards removed): a zero
    /// `usdcIn` does NOT succeed as a no-op — `expansion`'s own `_mint` mints and moves nothing
    /// and returns successfully, but `expansion`'s OWN internal vpAMM leg then calls
    /// `swapRForF(id, 0)`, and `PoolManager.swap` itself refuses any zero-amount swap
    /// (`SwapAmountCannotBeZero`, `lib/v4-core/src/PoolManager.sol:191`) before either pool's
    /// hook ever runs — so it already reverts, just LATE, after the whole pull-and-approve
    /// dance above has run, and with v4's own generic selector rather than a router-level
    /// one. A zero `to` fares similarly: it reaches the final `safeTransfer` unrefused and
    /// reverts there instead, on whichever zero-address guard `rwaFiat` happens to implement
    /// (measured: `cNGN`'s own string revert) — after the USDC pull, the mint and the ssAMM
    /// swap have already run. Both guards below are a cheaper, earlier, and more legible
    /// failure, not a materially different one.
    function usdcToFiat(bytes32 id, uint256 usdcIn, uint256 minFiatOut, address to) external returns (uint256 fiatOut) {
        if (usdcIn == 0) revert ZeroAmountIn();
        if (to == address(0)) revert ZeroRecipient();
        MetaVifi.Currency memory c = MetaVifi(metaVifi).currency(id);
        IERC20 usdc = MetaVifi(metaVifi).usdc();
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        usdc.forceApprove(metaVifi, usdcIn);
        uint256 ftOut = MetaVifi(metaVifi).expansion(id, usdcIn, address(this));

        bool zeroForOne = address(c.ft) < c.rwaFiat;
        // forge-lint: disable-next-line(unsafe-typecast) , ftOut is an 18-dp token amount, orders of magnitude under type(int256).max
        (, fiatOut) = _swapExactly(c.ssammKey, zeroForOne, -int256(ftOut), address(this));
        if (fiatOut < minFiatOut) revert SlippageExceeded(fiatOut, minFiatOut);

        IERC20(c.rwaFiat).safeTransfer(to, fiatOut);
    }

    /// @notice The round trip's exit leg: `id`'s fiat (`rwaFiat`) in from the caller, USDC
    /// out to `to`. The mirror of `usdcToFiat` — an ssAMM hop sells the fiat for FT, then
    /// canon's P2 exit (`contraction`) burns it back for USDC. Permissionless.
    /// @dev Pulls `fiatIn` from `msg.sender` up front — `contraction`'s own pull idiom, one
    /// step earlier since the fiat this route spends has to reach the ssAMM before it ever
    /// reaches the core. `contraction` pays `to` directly (`MetaVifi.contraction`: both the
    /// USDC and any `Delta^ref_F` dust), so this function never itself touches `usdcOut`
    /// before the slippage check — the FINAL output of the whole route, never an intermediate leg.
    /// @dev The mirror image of `usdcToFiat`'s direction check: giving `rwaFiat` and taking
    /// FT, so `zeroForOne` is true exactly when `rwaFiat` sorts first.
    /// @dev The FT the ssAMM hop returns is approved to `metaVifi` for EXACTLY `ftIn`, never
    /// `type(uint256).max` — unlike `contraction`'s own approval of this contract (which caps
    /// at the swap's real cost by a NAMED error, `MaxFInExceeded`), `contraction` pulls the
    /// whole of its `exitF` argument unconditionally (`MetaVifi.contraction`), so there is no
    /// later check here an unlimited approval would be protecting against.
    /// @dev FRE-PI's R step, the mirror of `usdcToFiat`'s: `fiatIn == 0` and
    /// `to == address(0)` refused by name up front, rather than left to whatever downstream
    /// call happens to catch them today. Verified rather than assumed, the same way: a zero
    /// `fiatIn` reaches this function's OWN ssAMM swap directly with `amountSpecified == 0`
    /// and reverts there, `SwapAmountCannotBeZero` again — earlier than `usdcToFiat`'s
    /// equivalent case, but still after the (no-op) `safeTransferFrom` above has already run.
    /// A zero `to` reverts on `contraction`'s own final `usdc.safeTransfer`
    /// (`ERC20InvalidReceiver`, measured), after the fiat pull and the ssAMM swap have
    /// already run.
    function fiatToUsdc(bytes32 id, uint256 fiatIn, uint256 minUsdcOut, address to) external returns (uint256 usdcOut) {
        if (fiatIn == 0) revert ZeroAmountIn();
        if (to == address(0)) revert ZeroRecipient();
        MetaVifi.Currency memory c = MetaVifi(metaVifi).currency(id);
        IERC20(c.rwaFiat).safeTransferFrom(msg.sender, address(this), fiatIn);

        bool zeroForOne = c.rwaFiat < address(c.ft);
        // forge-lint: disable-next-line(unsafe-typecast) , fiatIn is a free external input already bounded by MAX_SWAP_AMOUNT inside SSAMMHook, orders of magnitude under type(int256).max
        (, uint256 ftIn) = _swapExactly(c.ssammKey, zeroForOne, -int256(fiatIn), address(this));

        IERC20(address(c.ft)).forceApprove(metaVifi, ftIn);
        usdcOut = MetaVifi(metaVifi).contraction(id, ftIn, to);
        if (usdcOut < minUsdcOut) revert SlippageExceeded(usdcOut, minUsdcOut);
    }

    /// @notice Exact-input. Swaps `rIn` of the currency's RT forward through the vpAMM for FT.
    /// Canon's P1 swap leg: `Delta^swap_F = Y_F * Delta_R / (X_R + Delta_R)`.
    /// @dev Pulls `rIn` from `metaVifi` inside `_settle`, not up front — `metaVifi` must have
    /// approved this contract for at least `rIn` before calling, the same shape `usdcToFiat`
    /// approves `metaVifi` for the USDC behind `expansion`.
    /// @dev ASSERTS THE FILL RATHER THAN TRUSTING IT. `Pool.swap` can return short of an
    /// exact-input amount: it exits its loop the moment price reaches `sqrtPriceLimitX96`
    /// (`lib/v4-core/src/libraries/Pool.sol:344`) and books
    /// `amountSpecified - amountSpecifiedRemaining` rather than reverting
    /// (`lib/v4-core/src/libraries/Pool.sol:451-458`) — reachable on a small-liquidity pool
    /// even with `_priceLimit`'s MIN/MAX bound. `expansion` swaps ALL the R it just
    /// minted, so a short fill would leave unswapped R sitting on `metaVifi` with no signal;
    /// `IncompleteFill` makes that a revert instead of a silently smaller `fOut`.
    function swapRForF(bytes32 id, uint256 rIn) external onlyMetaVifi returns (uint256 fOut) {
        MetaVifi.Currency memory c = MetaVifi(metaVifi).currency(id);
        // Giving R, taking F: R is the input leg, so zeroForOne names R's own side of the
        // pair — true when RT is currency0, i.e. exactly when FT is not.
        bool zeroForOne = !c.ftIsCurrency0;
        // forge-lint: disable-next-line(unsafe-typecast) , rIn is an 18-dp token amount, orders of magnitude under type(int256).max
        (, fOut) = _swapExactly(c.vpammKey, zeroForOne, -int256(rIn), metaVifi);
    }

    /// @notice Exact-output. Buys exactly `rOut` of the currency's RT from the vpAMM,
    /// spending at most `maxFIn` of FT. Canon's P2 swap leg, where `ExitMath.optimalR` (task
    /// 3) has already fixed the R the exit needs to exercise.
    /// @dev `maxFIn` cannot be checked before the swap runs — the whole point of an
    /// exact-output route is that the input is what falls out of it — so this is a Protocol
    /// invariant assertion at the END of the call (FRE-PI's P step), not a Requirement at the
    /// top of it. `metaVifi` must have approved this contract for at least `maxFIn` of FT before
    /// calling; `_settle` pulls only the real cost, never the whole allowance.
    /// @dev ASSERTS THE FILL BEFORE CHECKING THE COST. `Pool.swap` can deliver less than
    /// `rOut`: it exits its loop the moment price reaches `sqrtPriceLimitX96`
    /// (`lib/v4-core/src/libraries/Pool.sol:344`) and books the specified side short rather
    /// than reverting (`:451-458`). `_priceLimit`'s MIN/MAX bound does not prevent this on a
    /// small enough pool — it is only out of reach at THIS fixture's liquidity because
    /// `amountCalculated.toInt128()` overflows first. A short fill would still pass `fIn <=
    /// maxFIn` (less R costs less F), so `IncompleteFill` is the guard that actually catches
    /// it; `contraction` needs the real `rOut` or its VARQ redemption books the wrong
    /// `Delta_U`.
    function swapFForRExactOut(bytes32 id, uint256 rOut, uint256 maxFIn) external onlyMetaVifi returns (uint256 fIn) {
        MetaVifi.Currency memory c = MetaVifi(metaVifi).currency(id);
        // Giving F, taking R: F is the input leg, so zeroForOne names F's own side of the
        // pair — true exactly when FT is currency0.
        bool zeroForOne = c.ftIsCurrency0;
        // forge-lint: disable-next-line(unsafe-typecast) , rOut is an 18-dp token amount, orders of magnitude under type(int256).max
        (fIn,) = _swapExactly(c.vpammKey, zeroForOne, int256(rOut), metaVifi);
        if (fIn > maxFIn) revert MaxFInExceeded(fIn, maxFIn);
    }

    /// @notice v4's settlement callback: runs the one swap the unlocking function queued and
    /// squares up both legs of the pool.
    /// @dev Only the PoolManager may call this, and only ever inside a lock it has already
    /// established — mirrors `MetaVifi`'s own former `unlockCallback` (recoverable at
    /// `70ea3d6`), generalized from one hardcoded settle to a settle-or-take read off the
    /// sign of v4's own transient delta, so this function does not need to know which of the
    /// two currencies is R and which is F.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        SwapCallbackParams memory p = abi.decode(data, (SwapCallbackParams));
        poolManager.swap(p.key, p.swap, "");
        uint256 paid = _settle(p.key.currency0, p.swapper) + _settle(p.key.currency1, p.swapper);
        uint256 received = _take(p.key.currency0, p.swapper) + _take(p.key.currency1, p.swapper);
        return abi.encode(paid, received);
    }

    /// @notice The one swap shape all four routes above run: v4's params built off
    /// `zeroForOne` and the sign the caller already applied to `amountSpecified`, the price
    /// bounded by `_priceLimit`, the swap run through the lock, and the SPECIFIED leg asserted
    /// to have filled exactly. Each site keeps only the checks that are genuinely its own —
    /// `usdcToFiat`'s `SlippageExceeded`, `swapFForRExactOut`'s `MaxFInExceeded` — and both
    /// still run AFTER this, in the order they did when the block was written out four times.
    /// @dev THE FILL ASSERT IS ONE PREDICATE, NOT FOUR. On an exact-input swap (negative
    /// `amountSpecified`) the specified leg is what was `paid`; on an exact-output swap
    /// (positive) it is what was `received`. Both say "the specified leg filled exactly" and
    /// both revert the same `IncompleteFill(filled, requested)`, which is the whole of what the
    /// four sites were writing out. See `swapRForF`'s and `swapFForRExactOut`'s own docblocks
    /// for WHY the assert is needed at all — `Pool.swap` books a short fill rather than
    /// reverting when price reaches the limit — and `usdcToFiat`'s for why it is cheap
    /// insurance rather than a restated risk on the ssAMM leg.
    /// @dev READING THE LEG OFF THE SIGN IS NOT A NEW ASSUMPTION. It would only diverge from
    /// the four hardcoded choices if a caller's `int256` cast flipped sign, which needs
    /// `|amount| >= 2^255` — and nothing near that can reach this line even in principle:
    /// `|amountSpecified| > type(int128).max` is refused by name on the ssAMM leg
    /// (`SSAMMHook.MAX_SWAP_AMOUNT`, `SwapAmountTooLarge`) and overflows v4's own `int128`
    /// settlement on the vpAMM leg, so the unlock below cannot return at all in that region.
    /// @dev THE `int256` CASTS STAY AT THE CALL SITES DELIBERATELY. Each carries a DIFFERENT
    /// `forge-lint` justification for why its own amount cannot overflow — `usdcToFiat`'s
    /// `ftOut` is an 18-dp token amount the core just minted, `fiatToUsdc`'s `fiatIn` is free
    /// external input already bounded by `MAX_SWAP_AMOUNT` inside `SSAMMHook` — and one shared
    /// comment here could not say either. Only the params construction moved.
    /// @dev It opens the lock itself rather than through a `_swap` layer under it. That layer
    /// existed to be the one place four call sites shared, and with the four folded into this
    /// one it had a single caller and stopped being a layer. What it returned is unchanged:
    /// `(paid, received)` is whatever the swap charged on one leg and whatever it delivered on
    /// the other, regardless of which currency each landed on — the decode of what
    /// `unlockCallback` sends back, not a per-currency reading.
    /// @dev `swapper` IS THREADED STRAIGHT THROUGH to `_settle`/`_take`: the vpAMM executors
    /// pass `metaVifi`, `usdcToFiat`/`fiatToUsdc` pass `address(this)` for their own ssAMM hop —
    /// the same lock-and-swap mechanism either way, over a different party's balance.
    function _swapExactly(PoolKey memory key, bool zeroForOne, int256 amountSpecified, address swapper)
        internal
        returns (uint256 paid, uint256 received)
    {
        SwapParams memory params = SwapParams({
            zeroForOne: zeroForOne, amountSpecified: amountSpecified, sqrtPriceLimitX96: _priceLimit(zeroForOne)
        });
        bytes memory result = _runUnlock(key, params, swapper);
        (paid, received) = abi.decode(result, (uint256, uint256));

        bool exactInput = amountSpecified < 0;
        uint256 requested = uint256(exactInput ? -amountSpecified : amountSpecified);
        uint256 filled = exactInput ? paid : received;
        if (filled != requested) revert IncompleteFill(filled, requested);
    }

    /// @dev Opens the lock and returns the callback's payload. Split out so the `bytes` argument
    /// of `poolManager.unlock` is encoded in a three-slot frame: it carries a dynamic type, so the
    /// ABI encoder runs as inline assembly, and the optimizer-off, `viaIR`-off build `forge
    /// coverage` compiles with is one slot too deep with `_swapExactly`'s locals live.
    function _runUnlock(PoolKey memory key, SwapParams memory params, address swapper)
        private
        returns (bytes memory)
    {
        return poolManager.unlock(_encodeCallback(key, params, swapper));
    }

    /// @dev Builds `unlockCallback`'s payload. Split out so `_swapExactly`'s frame is not holding
    /// the swap operands while the ABI encoder runs: the optimizer-off, `viaIR`-off build `forge
    /// coverage` compiles with runs the encoder as inline assembly, and it is one slot too deep
    /// there with the caller's locals live.
    function _encodeCallback(PoolKey memory key, SwapParams memory params, address swapper)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(SwapCallbackParams({key: key, swap: params, swapper: swapper}));
    }

    /// @dev Pays whatever the swap left owing on one leg with ONE transfer, straight from
    /// `swapper` to the `PoolManager` — never through this contract's own balance, so the
    /// input leg is never even transiently held here. This is v4's own settlement shape
    /// (`lib/v4-core/test/utils/CurrencySettler.sol`'s `settle`, `:28-32`): `PoolManager
    /// ._settle` credits `balanceOfSelf() - syncedReserves`
    /// (`lib/v4-core/src/PoolManager.sol:347-359`), which does not care who moved the tokens
    /// in, so a pull-then-push through this contract would have been one transfer this design
    /// does not need. `swapper == address(this)` — the ssAMM hop, where this contract already
    /// holds the leg it owes — uses a plain `transfer` rather than `transferFrom`, the same
    /// branch `CurrencySettler.settle` itself takes (`:28-32`); a self-`transferFrom` would
    /// need an allowance from this contract to itself, which nothing here ever grants.
    /// Self-checking rather than trusted: the amount pulled is v4's own transient delta, not
    /// the caller's `rIn`/`maxFIn`/`ftOut`/`fiatIn`, so a swap that charged a different amount
    /// than expected is what gets paid, not what was guessed. A leg the swap did not touch
    /// answers zero and is skipped — v4 refuses to close the lock while any delta is nonzero,
    /// so settling the wrong leg here cannot pass silently.
    function _settle(V4Currency leg, address swapper) internal returns (uint256 paid) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return 0;
        // forge-lint: disable-next-line(unsafe-typecast) , the early return above leaves owed strictly negative, so -owed is a positive int256 and every positive int256 fits in uint256
        paid = uint256(-owed);
        poolManager.sync(leg);
        if (swapper == address(this)) {
            IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), paid);
        } else {
            IERC20(V4Currency.unwrap(leg)).safeTransferFrom(swapper, address(poolManager), paid);
        }
        poolManager.settle();
    }

    /// @dev Delivers whatever the swap left owed on one leg straight to `swapper` — `take`'s
    /// own recipient argument, never a transfer out of this contract's balance, so the
    /// credited leg is never even transiently held here EXCEPT when `swapper ==
    /// address(this)` — the ssAMM hop, where landing the proceeds on this contract is the
    /// point: `usdcToFiat`/`fiatToUsdc` need them here to check the route's slippage bound
    /// and hand the checked amount onward themselves. Symmetric with `_settle`: a leg the
    /// swap did not touch answers zero and is skipped.
    function _take(V4Currency leg, address swapper) internal returns (uint256 received) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed <= 0) return 0;
        // forge-lint: disable-next-line(unsafe-typecast) , the early return above leaves owed strictly positive, and every positive int256 fits in uint256
        received = uint256(owed);
        poolManager.take(leg, swapper, received);
    }

    /// @dev The tightest valid bound in the direction this swap moves price — `MIN_SQRT_PRICE
    /// + 1`/`MAX_SQRT_PRICE - 1`, per `Pool.swap`'s own `PriceLimitOutOfBounds` check — and
    /// DELIBERATELY NOT this design's slippage control. `Pool.swap`'s `amountSpecified == 0`
    /// early return sits BEFORE either price-limit check in the function body
    /// (`lib/v4-core/src/libraries/Pool.sol`), which is concrete proof this argument is not a
    /// guarantee a caller can lean on — a route that trusted it for protection would have NO
    /// slippage protection at all. The real bound on the vpAMM legs is
    /// `maxFIn` (`swapFForRExactOut`); on the ssAMM leg it is not even reached (`SSAMMHook`'s
    /// own docblock on `beforeSwap`, `SSAMMHook.sol:363-365`); the composed route's real
    /// bound is `usdcToFiat`/`fiatToUsdc`'s own `minFiatOut`/`minUsdcOut`.
    function _priceLimit(bool zeroForOne) internal pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }
}
