// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Fiat} from "src/utils/Money.sol";

/// @notice SSAMM - the StableSwap curve and the Guarantor commitment layer:
/// shares and beta-rent (spec 3.3-3.5).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using SSAMM for CoreStorage` - never `using ... for *`. Bodies land with
/// their tickets: stable swap #41, Guarantor join #43 / leave #44, rent #47,
/// genesis book seeding #50.
library SSAMM {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Pure Math                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Two-asset book, so `n = 2` everywhere the StableSwap form carries `n`.
    uint256 internal constant N_COINS = 2;

    /// @dev THE AMPLIFICATION CONVENTION, stated once so the symbols that look
    /// alike cannot drift apart again:
    ///
    ///   `A_ss`  the stored registration parameter, `BookConfig.aSS`
    ///   `A`     the same number under its whitepaper name, which is what the
    ///           invariant is conventionally written in; `4A` is `Ann` at n = 2
    ///   `Ann`   the coefficient in both Newton iterates, `A_ss * n^n` (= 4 * A_ss)
    ///   `n`     `N_COINS`, 2
    ///
    /// `A` earns a line rather than an aside because both forms are live in the
    /// reference material and a reader will meet each: MSML's `ss_d` writes the
    /// invariant as `4A(x+y) + D - 4AD - D^3/(4xy)`, the differential harness
    /// that checks this file writes the same identity as
    /// `ann*s + d - ann*d - d^3/(n^n*x*y)`. Neither is preferred here. What is
    /// not allowed is a symbol turning up inside one docstring and being
    /// reconciled there, which is the drift this block exists to stop.
    ///
    /// `A_ss` is the StableSwap whitepaper's `A`, which is what the MSML
    /// reference model passes to `ss_d`/`ss_y` as its `A` (`a_ss = 1000` by
    /// default, coefficient `4A`). It is NOT Curve's on-chain `amp`: Curve
    /// stores `amp = A * n^(n-1)` and computes `Ann = amp * n`, so a value
    /// copied from a Curve pool's storage is `n^(n-1)` = 2x too large here.
    /// Later Curve contracts scale `amp` by `A_PRECISION = 100` on top of that.
    /// Registration takes `A_ss`, never `amp`.

    /// @dev The fee denominator for `f_ss`, in BPS as the book stores it.
    uint256 internal constant TOTAL_BPS = 10_000;

    /// @dev Newton's bound. Curve's own choice; convergence is quadratic, so a
    /// well-formed book lands in single digits and the bound only exists to
    /// stop an unreachable state spinning.
    uint256 internal constant MAX_ITER = 255;

    /// @notice StableSwap invariant `D` for a two-asset book, via Newton iteration.
    /// @dev Args `(x, y, aSS)`: the two reserves, 18d WAD and pre-normalized (spec 6.6), and
    ///      `A_ss`. Solves `4A(x + y) + D = 4AD + D^3 / (4xy)` for `D` at `n = 2`, in the symbol
    ///      the header defines and MSML's `ss_d` uses; the code line below is the same identity
    ///      written in `Ann`, since `Ann = 4A` here. The iterate divides by one reserve at a time,
    ///      so the cube never materializes and the intermediate stays bounded.
    function computeD(uint256 x, uint256 y, uint256 aSS) internal pure returns (uint256) {
        uint256 s = x + y;
        if (s == 0) return 0;

        uint256 ann = aSS * N_COINS ** N_COINS;
        uint256 d = s;

        for (uint256 i = 0; i < MAX_ITER; i++) {
            // dP = D^(n+1) / (n^n * prod(reserves)), accumulated per reserve.
            uint256 dP = d;
            dP = Math.mulDiv(dP, d, x * N_COINS);
            dP = Math.mulDiv(dP, d, y * N_COINS);

            uint256 prev = d;
            d = Math.mulDiv(ann * s + dP * N_COINS, d, (ann - 1) * d + (N_COINS + 1) * dP);

            if (d > prev ? d - prev <= 1 : prev - d <= 1) return d;
        }
        revert Errors.SSAMM__DidNotConverge();
    }

    /// @notice The output reserve that restores `D` once the input reserve holds `xNew`.
    /// @dev Solves `y^2 + by - c = 0` by Newton, with `b = xNew + D/Ann - D` folded as Curve
    ///      folds it and `c = D^(n+1) / (n^n * xNew * Ann)`, for the same `Ann` the library
    ///      header defines. Both roots are positive; the iterate starts at `D` and descends to
    ///      the one on the curve. This is Curve's `get_y` in its own shape - same seed, same
    ///      iterate, same bound, same stopping rule - and the quadratic's root in radicals is
    ///      deliberately not taken: extracting it needs `sqrt(m^2 + 4c)` and then a subtraction
    ///      of two near-equal terms on one arm, and cancellation there is a precision hazard the
    ///      iteration simply does not have.
    /// @dev **The seed is `D`, and `D` is not always above the root.** `c` scales as `1/xNew`, so
    ///      a nearly-empty input leg puts the root orders of magnitude above the seed; Newton on
    ///      a convex `f` approaches from above only when it starts there, and from below the
    ///      first step overshoots by an amount nothing bounds. The square can then leave a word
    ///      before the loop converges.
    ///
    ///      Unreachable through `outFor`, where `xNew >= reserve` and `D` is built from those
    ///      same reserves. Reachable through the exact-output inversion this member advertises,
    ///      where the two arrive from different sources - so the iterate is bounded here rather
    ///      than assumed, and leaves through a named error the way `computeD`'s edge does.
    function computeY(uint256 xNew, uint256 d, uint256 aSS) internal pure returns (uint256) {
        if (d == 0) return 0;
        // `c` divides by the input leg, so an empty one has no finite counter
        // leg to return: the curve's asymptote, not a book state.
        require(xNew != 0, Errors.SSAMM__EmptyInputLeg());

        uint256 ann = aSS * N_COINS ** N_COINS;
        uint256 denom = ann * N_COINS;

        uint256 c = d;
        c = Math.mulDiv(c, d, xNew * N_COINS);

        // `c` leaves a word before the loop runs once, once `D^3 / xNew` does,
        // so it is checked before it is formed rather than after. Rearranged as
        // a division so the check itself cannot overflow; at `d <= denom` the
        // bound is vacuous, since `c` is then no larger than the intermediate
        // already in hand.
        if (d > denom) {
            require(c <= Math.mulDiv(type(uint256).max, denom, d), Errors.SSAMM__CounterLegOutOfRange(xNew, d));
        }

        c = Math.mulDiv(c, d, denom);
        uint256 b = xNew + d / ann;

        uint256 y = d;
        for (uint256 i = 0; i < MAX_ITER; i++) {
            uint256 prev = y;
            // The one site that is not a plain mul-div: the numerator carries a
            // sum, so a 512-bit path would have to round the two terms apart
            // and shift the fixed point by a wei. The bound is asserted per
            // iterate instead, which is where an overshoot shows up, and costs
            // two comparisons against a panic that names nothing.
            //
            // Both halves, and exactly: `y < 2^128` is what makes the square
            // representable, and the sum is then checked against what the
            // square left. A rounder bound - `y <= 2^127` - would be simpler
            // and would refuse inputs this iterate handles, narrowing the
            // domain rather than describing it.
            require(y <= type(uint128).max, Errors.SSAMM__CounterLegOutOfRange(xNew, d));
            uint256 yy = y * y;
            require(yy <= type(uint256).max - c, Errors.SSAMM__CounterLegOutOfRange(xNew, d));

            // `f(y) = y^2 + (b - D)y - c`, so `f'(y) = 2y + b - D` and the
            // Newton step folds to this. The literal 2 is that derivative and
            // NOT `n`: it is 2 for a book of any width, which is why Curve
            // writes it out even at three coins. Every other `N_COINS` in this
            // file is the coin count the header defines.
            y = (yy + c) / (2 * y + b - d);

            if (y > prev ? y - prev <= 1 : prev - y <= 1) return y;
        }
        revert Errors.SSAMM__DidNotConverge();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The Guarantor join                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Prices the positive branch of `modifyLiquidity`: the legs a
    ///         two-leg deposit owes for a commitment (spec 3.4, CM 5.7).
    /// @dev Prices only; `credit` books it, sequenced by the caller. Keeping
    ///      the two apart is what lets a lens quote a join off `extsload`ed
    ///      state, and what lets genesis reach the same write through `seed`
    ///      without either pricer reaching into the other.
    /// @param s The core's namespaced storage.
    /// @param ccy The registered currency id.
    /// @param wrapper The listed wrapper's book key.
    /// @param shares The commitment being bought; must be non-zero.
    /// @return synAmt The vFiat leg the depositor owes, 18d.
    /// @return rwaAmt The rwaFiat leg the depositor owes, 18d.
    function join(DataTypes.CoreStorage storage s, bytes32 ccy, bytes32 wrapper, uint256 shares)
        internal
        view
        returns (uint256 synAmt, uint256 rwaAmt)
    {
        DataTypes.WrapperBook storage book = s.vfes[ccy].books[wrapper];

        require(shares != 0, Errors.SSAMM__ZeroShares());

        // `&&` for the reason the swap row carries: `seed` opens every book
        // with both legs non-zero and nothing built so far reduces one, so the
        // stricter form costs nothing and states the precondition where it is
        // depended on rather than two functions away.
        uint256 xSyn = Fiat.unwrap(book.xSynF);
        uint256 yRwa = Fiat.unwrap(book.yRwaF);
        require(xSyn != 0 && yRwa != 0, Errors.SSAMM__BookNotListed(ccy, wrapper));

        // The share price is reserves over shares, so a book with none has no
        // price and the first depositor would set it. Genesis is the only
        // caller that ever may, through `seed` below (spec 7.1.1).
        uint256 totalShares = book.guarantor.sG + book.pendingShares;
        require(totalShares != 0, Errors.SSAMM__BookNotSeeded(ccy, wrapper));

        // ERC-4626-style over internally tracked balances, never `balanceOf`
        // (spec 3.4), which is what makes a donated reserve invisible to the
        // price. Both legs round UP, so a join always pays at least its
        // proportional share and an indivisible split accrues to the standing
        // Guarantors rather than to the entrant - the direction every other row
        // rounds. `totalShares` counts cooling entries too: they are
        // rent-inactive but still pool-active, so their reserves back the price
        // being quoted.
        //
        // No zero-leg guard follows, and the ceiling is why: both reserves are
        // non-zero by the check above, `shares` and `totalShares` by the two
        // before it, so each leg ceils to at least a wei. A guard there could
        // not fire in either form, and a guard that cannot fire reads as a
        // threat model that does not exist (AGENTS 11).
        synAmt = Math.mulDiv(xSyn, shares, totalShares, Math.Rounding.Ceil);
        rwaAmt = Math.mulDiv(yRwa, shares, totalShares, Math.Rounding.Ceil);
    }

    /// @notice Prices the Issuer's first commitment: the shares that open a book.
    /// @dev The inverse of `join`. A join takes the standing price and derives
    ///      the legs from the shares; genesis has no standing price to take, so
    ///      it takes the legs and derives the shares - the book's invariant, as
    ///      the reference model opens `s_g`. To be reachable only from
    ///      `registerCurrency` (spec 7.1.1); it has no caller in `src/` until
    ///      #50 lands the Issuer leg, which is what will keep the public
    ///      branch's `BookNotSeeded` guard load-bearing: no caller who is not
    ///      the Issuer at birth can ever be the one setting a book's price,
    ///      which is the whole of the first-deposit inflation surface. Prices
    ///      only; `credit` books it, sequenced by the caller.
    /// @param s The core's namespaced storage.
    /// @param ccy The registered currency id.
    /// @param wrapper The listed wrapper's book key.
    /// @param synAmt The genesis vFiat leg, 18d. Minted fee-free by the caller.
    /// @param rwaAmt The genesis rwaFiat leg, 18d. Pulled from the Issuer.
    /// @return shares The commitment to mint, the book's opening invariant.
    function seed(DataTypes.CoreStorage storage s, bytes32 ccy, bytes32 wrapper, uint256 synAmt, uint256 rwaAmt)
        internal
        view
        returns (uint256 shares)
    {
        DataTypes.WrapperBook storage book = s.vfes[ccy].books[wrapper];

        require(synAmt != 0 && rwaAmt != 0, Errors.SSAMM__ZeroShares());

        // Once, at birth. A second seeding would reset the price under the
        // Guarantors already priced against the first.
        bool empty = Fiat.unwrap(book.xSynF) == 0 && Fiat.unwrap(book.yRwaF) == 0 && book.guarantor.sG == 0
            && book.pendingShares == 0;
        require(empty, Errors.SSAMM__BookAlreadySeeded(ccy, wrapper));

        shares = computeD(synAmt, rwaAmt, book.cfg.aSS);
    }

    /// @notice Books a deposit whose numbers a caller has already priced.
    /// @dev The one mutator the two openings share, and the reason neither of
    ///      them calls it: a caller sequences `join` then this, or `seed` then
    ///      this, so the pricing stays readable off `extsload`ed state and the
    ///      write happens once, in the open. `wF` is deliberately absent - it
    ///      is a settlement concern and differs between the two callers, so
    ///      each books its own. The debt carry leaves
    ///      `claimable = g_i * a_B - d_i` untouched, so a depositor neither
    ///      earns rent for periods before the deposit nor forfeits a claim
    ///      standing at it; the spec's forced `collect` reaches the same
    ///      invariant by paying the claim out, and this form needs no payout
    ///      (protocol#43, ruling requested on the spec).
    /// @param s The core's namespaced storage.
    /// @param ccy The registered currency id.
    /// @param wrapper The listed wrapper's book key.
    /// @param who The address credited with the commitment.
    /// @param shares The commitment to mint.
    /// @param synAmt The vFiat leg entering the book, 18d.
    /// @param rwaAmt The rwaFiat leg entering the book, 18d.
    function credit(
        DataTypes.CoreStorage storage s,
        bytes32 ccy,
        bytes32 wrapper,
        address who,
        uint256 shares,
        uint256 synAmt,
        uint256 rwaAmt
    ) internal {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        DataTypes.WrapperBook storage book = vfe.books[wrapper];
        DataTypes.GuarantorBook storage g = book.guarantor;

        book.xSynF = Fiat.wrap(Fiat.unwrap(book.xSynF) + synAmt);
        book.yRwaF = Fiat.wrap(Fiat.unwrap(book.yRwaF) + rwaAmt);
        g.sG = g.sG + shares;
        g.gI[who] = g.gI[who] + shares;
        g.dI[who] = g.dI[who] + shares * g.aB;

        // The synthetic leg is a location inside W_F, never new supply, so the
        // aggregate I9 pairs against moves with it. The rwa leg sits outside
        // S_F entirely (I8) and has no VFE-level term at all.
        vfe.xSynF = vfe.xSynF + Fiat.wrap(synAmt);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The swap row                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The stable-swap output for an exact input against a book's reserves (CM 5.7).
    /// @dev Scalars only, so the router and the lens can quote off `extsload`ed reserves without
    ///      reaching core storage; the exact-output direction inverts the same `computeY` by
    ///      fixing the output reserve instead, which is why this stays free of state.
    ///      The fee comes off the output and stays in the book - the book keeps `dy - amountOut`,
    ///      which is what raises the Guarantor share value, Curve-parity. `f_ss` may be zero, in
    ///      which case only the rounding wei is retained.
    /// @dev **Where each rounding site sends its residue**, measured rather than asserted, because
    ///      the four do not all point the same way and an earlier draft of this comment claimed
    ///      they did:
    ///
    ///        `computeD` floors    understates `D`, which lowers `y` and RAISES `dy`   trader
    ///        `computeY` floors    lowers `y`, and `dy = outReserve - y - 1`, so RAISES  trader
    ///        `b = xNew + D/Ann`   floors, which raises `y` and lowers `dy`             book
    ///        the fee              CEILS, so the retained skim is never short           book
    ///
    ///      The first two are not rounding choices this row can make. They are where two Newton
    ///      iterations stopped, each within a wei of a root, and forcing either direction means
    ///      leaving both Curve's form and the MSML reference the differential checks against. The
    ///      fee is a choice, and it is taken for the book: `Math.Rounding.Ceil` hands the residue
    ///      to the depth rather than to the caller, which is the favour-the-protocol rule (AGENTS
    ///      3) applied at the one site here that is free to obey it.
    ///
    ///      What makes the row safe is not the flooring, and this is worth stating plainly because
    ///      the `- 1` below looks removable without it: the explicit wei is what bounds the payout
    ///      under the reserve. Two of the four sites pay the trader, so an implementation that
    ///      dropped the `- 1` on the strength of "everything floors" would be able to overpay.
    /// @return amountOut The counter-leg amount owed to the caller, 18d.
    function outFor(uint256 xSyn, uint256 yRwa, uint256 aSS, uint256 fSS, bool synToRwa, uint256 amountIn)
        internal
        pure
        returns (uint256 amountOut)
    {
        uint256 d = computeD(xSyn, yRwa, aSS);

        // The input leg takes the deposit; the output leg is whatever restores D.
        uint256 xNew = (synToRwa ? xSyn : yRwa) + amountIn;
        uint256 yNew = computeY(xNew, d, aSS);

        uint256 outReserve = synToRwa ? yRwa : xSyn;
        // The wei favors the book, as Curve's own `get_dy` does.
        uint256 dy = outReserve - yNew - 1;

        // The skim ceils, so an indivisible fee accrues to the book rather than
        // to the caller. Curve floors here; the divergence is a wei per trade,
        // always in the protocol's direction, and the reference model carries
        // the same rule so the differential still compares like with like.
        amountOut = dy - Math.mulDiv(dy, fSS, TOTAL_BPS, Math.Rounding.Ceil);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        The ledger row                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The stable-swap primitive (spec 3.3, CM 5.7): vFiat against one wrapper's rwaFiat,
    ///         priced on the book's curve with the fee retained as depth.
    /// @dev The protocol row is all zeros. No supply, escrow, bucket or NAV term moves, because
    ///      both legs are user property; the only aggregate that changes is where the vFiat sits.
    /// @dev The modality move (CM 5.7). Circulating fiat partitions as
    ///      `W_F = W^tkn_F + sum_w X^syn_F(w)`, so the vFiat leg changes leaf rather than total
    ///      and `W_F` must come out still. The settlement verbs do move it - `burn` takes it down,
    ///      `mint` puts it up - so this pre-applies the inverse, and the two cancel by the close.
    ///      The aggregate follows the book because `books` is not enumerable, which is what lets
    ///      I9 pair the leaves in O(1) at the checkpoint.
    /// @return amountOut The counter-leg amount owed to the caller, 18d.
    function swap(DataTypes.CoreStorage storage s, bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn)
        internal
        returns (uint256 amountOut)
    {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        DataTypes.WrapperBook storage book = vfe.books[wrapper];

        // Requirements: an unlisted wrapper has no reserves to price against.
        //
        // `&&` rather than `||`, and the difference is unobservable today: a
        // one-legged book cannot be built. `seed` is the only opener and takes
        // both legs non-zero; `credit` only adds to them; `join` ceils both
        // legs off non-zero reserves, so each is at least a wei; and the wei
        // this row hands the book keeps the output leg from reaching zero. The
        // stricter form is what the reader needs anyway - `computeD` early
        // returns only on `s == 0`, so a one-legged book would not be refused
        // here, it would be priced, and `computeD(0, y, A)` panics on the zero
        // denominator with no exit row that still works. #44's leave is the
        // first operation that reduces a leg, and carries the note.
        uint256 xSyn = Fiat.unwrap(book.xSynF);
        uint256 yRwa = Fiat.unwrap(book.yRwaF);
        require(xSyn != 0 && yRwa != 0, Errors.SSAMM__BookNotListed(ccy, wrapper));

        amountOut = outFor(xSyn, yRwa, book.cfg.aSS, book.cfg.fSS, synToRwa, amountIn);

        // `dy` gives the book a wei before the fee, so the smallest input
        // prices to nothing while the input leg still settles into the book -
        // a donation, not a trade. Zero in for zero out stays a no-op; a
        // non-zero commitment returning nothing does not. This is the entry and
        // exit rows' `VARQ__ZeroOutput` on the arm that floors the same way.
        require(amountIn == 0 || amountOut != 0, Errors.SSAMM__ZeroOutput());

        // Effects on the book: the input leg takes the deposit, the output leg
        // gives up only what the caller receives, so the fee stays as depth.
        if (synToRwa) {
            book.xSynF = Fiat.wrap(xSyn + amountIn);
            book.yRwaF = Fiat.wrap(yRwa - amountOut);

            vfe.xSynF = vfe.xSynF + Fiat.wrap(amountIn);
            vfe.wF = vfe.wF + Fiat.wrap(amountIn); // the coming `burn` removes it again
        } else {
            book.yRwaF = Fiat.wrap(yRwa + amountIn);
            book.xSynF = Fiat.wrap(xSyn - amountOut);

            vfe.xSynF = vfe.xSynF - Fiat.wrap(amountOut);
            vfe.wF = vfe.wF - Fiat.wrap(amountOut); // the coming `mint` adds it again
        }
    }
}
