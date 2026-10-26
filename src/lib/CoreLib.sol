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
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {MetaVifi, USDC_TO_WAD, EPSILON, IssAMMHook} from "src/MetaVifi.sol";
import {SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The reads and two-line effects that `MetaVifi` and its delegatecalled libraries BOTH
/// need -- declared ONCE here, so extraction cannot fork them.
/// @dev IT IS `internal` ON PURPOSE, AND THAT IS THE OPPOSITE CHOICE FROM ITS SIBLINGS.
/// `WaterfallLib`, `AirlockLib` and `TerminationLib` are `external` because DELEGATECALL is what
/// moves their code out of `MetaVifi`'s bytecode. These are `internal`, so `solc` INLINES them
/// into every caller: `MetaVifi` gets a machine copy, each library gets its own, and nobody pays a
/// call. Duplicated MACHINE code is unavoidable and costs the libraries bytes they have in
/// abundance; duplicated SOURCE is what drifts, and there is now none of it.
/// @dev IT REPLACES TWELVE COPIES THE LIBRARY EXTRACTION HAD CREATED. Each library carried its own
/// `_headroom`, `_priceFrame`, `_reserves`, `residualDepth` and the rest, with nothing enforcing
/// the copies agree, which is the class of duplication the extraction was supposed to remove.
/// Collapsing them to one source measured at +1 byte on
/// `MetaVifi`, which is a better price than a test that could only DETECT a drift after it landed.
/// @dev THE IMMUTABLES ARRIVE AS ARGUMENTS, WHICH IS WHY THIS FILE EXISTS AT ALL rather than the
/// helpers simply staying on `MetaVifi`. A delegatecalled library cannot read `poolManager`
/// or `usdc`: they are baked into `MetaVifi`'s own bytecode, not its storage, so any helper a
/// library shares has to take them. `MetaVifi` passes its own immutables and
/// `via_ir` folds the constant straight back in.
/// @dev EVERY DOCBLOCK BELOW CAME WITH ITS FUNCTION, unedited except where the move made a
/// sentence false. `MetaVifi` keeps a one-line forwarder under each original name, so its call
/// sites and the prose that cites them still read the same.
library CoreLib {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 private constant Q96 = 1 << 96;

    /// @dev The six values `priceFrame` returns, held in memory. `reserves` sits near the stack
    /// limit without it in the optimizer-off, `viaIR`-off build `forge coverage` compiles with, and
    /// a memory struct is one stack slot for the six.
    struct PositionLocals {
        PoolId pid;
        int24 lower;
        int24 upper;
        uint160 sqrtLower;
        uint160 sqrtUpper;
        uint160 sqrtPriceX96;
    }

    /// @dev Reverts UnknownCurrency for an id registerCurrency has never written.
    /// ft is the sentinel: registration always deploys a fresh FT, so an entry's ft is zero
    /// if and only if nothing has been registered at that id.
    function currency(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id)
        internal
        view
        returns (DataTypes.Currency storage c)
    {
        c = currencies[id];
        if (address(c.ft) == address(0)) revert MetaVifi.UnknownCurrency(id);
    }

    /// @dev Canon's `C_U = S_U - S_R` (`core-maths.md:72`, `:100`, `:149`) for one entry,
    /// USDC 6 dp. `S_R` is the redemption supply, which the R-location invariant
    /// `S_R = X_R + Z_R` (`:150`) makes exactly `rt.totalSupply()` — asserted after every
    /// operation that moves R, so this reads a number the contract already guards rather
    /// than a balance a donation could move (RT mints and burns are core-only, `RT.sol:19`).
    /// @dev IT IS DERIVED, NOT STORED, AND THAT IS CANON RATHER THAN A SHORTCUT. `C_U` is not
    /// one of the four escrow terms — the identity is `E_U = S_U + Q_U + B_U + H_U` (`:147`)
    /// and Theorem 1 prints `Delta C_U` AFTER the bar for exactly that reason (`:596`). Every
    /// row of that table is consistent with the identity by construction, so a stored bucket
    /// would be a fifth ledger with four places to drift from `S_U - S_R`: P1's and P7's
    /// `+Delta_U(1-lambda)` fall out of it for free at any `lambda`, and P2's and P8's
    /// sub-unit dust books itself instead of needing a sweep.
    /// @dev THE FLOOR IS ON `S_R`, WHICH BIASES `C_U` UP by under one raw USDC unit. `S_U` is
    /// already 6 dp and exact; the WAD supply is not, so the residue every 6dp/18dp exit
    /// leaves behind (`contraction`, `removeDepth`) surfaces here as the over-collateral it
    /// physically is, instead of vanishing out of `navL()` the way it did before this term
    /// existed. Flooring `S_R` rather than ceiling it is what keeps genesis EXACT:
    /// `registerCurrency` books `S_U = draw + hub` against `S_R = g.xR` with
    /// `draw = g.xR / 1e12`, so the two floors are the same floor and `C_U` comes out at
    /// `g.cU / 1e12` to the unit.
    /// @dev A NEGATIVE `C_U` IS INSOLVENCY, NOT DUST, so it is named rather than left to a
    /// panic. `RR >= 1` is canon's floor (`:236`) and no row in this contract can cross it:
    /// exits move `S_R` by at least what they move `S_U`, P5 stops at the cap, and a mint
    /// moves the two together up to a subsidy `_fundedR` caps at `C_U` itself. If this ever
    /// fires, a claim outran its escrow.
    /// @dev THIS REVERT WAS ONCE REACHABLE FROM A COMMITTED STATE, AND THAT IS WHY I2 IS A
    /// CORRECTNESS FIX RATHER THAN A REFINEMENT. Nothing on the issuance path asserts
    /// headroom — this function is reached only from `navL()` and `cU(id)`, both views — so
    /// while the funding rule was unbudgeted, an expansion one raw unit past
    /// `C_U/(lambda-1)` COMMITTED, left `S_R > S_U`, and bricked both views permanently,
    /// `navL()` included, and `nav()` with it, which is the number `VifiUSDC` prices every
    /// deposit and every fulfilment against. The budget is enforced where the R is minted for exactly that reason: there
    /// is no un-minting it afterwards.
    /// @dev IT IS NEVER ASKED OF A CLOSED ENTRY, AND MUST NOT BE. The touch cancels the parked R and
    /// leaves `S_U` at the user claim (`TerminationLib.terminate`), so `S_U - S_R` there is the
    /// senior claim, not a purse. Every caller skips terminated entries (`WaterfallLib`'s sums
    /// and stages) or is gated `notTerminated` (the issuance paths through `lambda`/`fundedR`).
    function headroom(DataTypes.Currency storage c) internal view returns (uint256) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (c.sU < sR) revert MetaVifi.HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }

    /// @dev Canon's funding rate `lambda = FR` with I2's s4 clamp (Definition 6,
    /// `core-maths.md:236`). The body of `MetaVifi._lambda`, whose NatSpec carries the argument;
    /// here so `VARQLib` sizes an exact-out mint with the one rule the mint executes.
    function lambda(DataTypes.Currency storage c, bytes32 id, uint256 rate) internal view returns (uint256) {
        if (rate == 0) revert MetaVifi.ReferenceRateZero();
        // On stale data, hold the fiat rate and stop both subsidy and throttle.
        if (c.rateSource.isStale(id)) return 1e18;
        uint256 sR = c.rt.totalSupply();
        uint256 protocolRate = Math.mulDiv(c.ft.totalSupply(), 1e18, sR); // P_R = S_F/S_R
        uint256 fr = Math.mulDiv(protocolRate, 1e18, rate); // FR = P_R/O_R, and lambda = FR at n = 1
        // Funding clamp: a strengthening with no purse behind it is not quoted a subsidy. It is
        // one-sided in `RR`, so it cannot release below par.
        if (fr > 1e18 && headroom(c) * USDC_TO_WAD <= Math.mulDiv(sR, EPSILON, 1e18)) return 1e18;
        return fr;
    }

    /// @dev I2's split (`core-maths.md:231`) over the live purse. The rule is `VARQMath.fundedR`
    /// and `MetaVifi._fundedR`'s NatSpec carries the argument; shared with `VARQLib` for the same
    /// reason as `lambda`.
    /// @dev The budget is read only when `lam > 1`, as before: a devaluation spends nothing.
    function fundedR(DataTypes.Currency storage c, uint256 deltaU, uint256 lam) internal view returns (uint256) {
        // C_U in WAD: the most R above par it can buy
        return VARQMath.fundedR(deltaU, lam, lam <= 1e18 ? 0 : headroom(c) * USDC_TO_WAD);
    }

    /// @notice Canon's reserve ratio `RR = S_U/S_R` (Definition 5, `core-maths.md:218`), WAD.
    /// @dev THE QUANTITY THAT WAS UNCOMPUTABLE BEFORE THE AIRLOCK. `S_U` and `S_R` were both
    /// present, but with the buffer sitting inside `aU` the escrow this divides was not the
    /// escrow canon names, so the ratio would have read `1` at every state and P5 could never
    /// have fired. It is what `convertExcessHeadroom` tests against `rrMax`.
    /// @dev `S_R = 0` RETURNS `type(uint256).max` RATHER THAN REVERTING. The ratio is
    /// genuinely unbounded there — any escrow at all over no claims at all — and the caller
    /// that cares (`convertExcessHeadroom`) never divides: it compares `S_U` against
    /// `RR^max * S_R`, which is well defined at zero. This is a reporting view; a revert
    /// would make a legitimate state unreadable.
    function rr(DataTypes.Currency storage c) internal view returns (uint256) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(c.sU, 1e18, sR);
    }

    /// @notice What the core's AYC position is realizably worth, USDC 6 dp — zero when no
    /// venue is bound.
    /// @dev The asset-side companion to the buckets: canon's singleton bound is
    /// `M_U = A_U + Sum E_U(i) <= value(USDC) + value(AYC)` (`core-maths.md:154`), and this
    /// is the second term of the right-hand side. It is the venue's own realizable preview
    /// of the WHOLE held position, rounded down, not a cost basis — an over-report here is a
    /// share price that pays departing holders with money that is not there.
    /// @dev Zero rather than a revert when unbound, because that is the true answer: a core
    /// with no venue holds no AYC, and the bound above is then `M_U <= value(USDC)`
    /// with the second term absent rather than a question that cannot be asked.
    function aycValue(BaseAYCAdapter adapter) internal view returns (uint256) {
        if (address(adapter) == address(0)) return 0;
        return adapter.valuationInUSDC();
    }

    /// @notice Canon's fee split, `alpha`/`beta` of one skimmed fee, plus the live Guarantor
    /// shares the rent accrual divides by.
    /// @dev One source for the core's fee legs (`_mint`/`contraction`/the OTC fills, all through
    /// `MetaVifi._splitFee`) and for the OTC fills, whose delegatecalled body cannot call an
    /// `internal` on the core.
    /// @dev `liveShares` IS `totalShares - SSAMM_MINIMUM_LIQUIDITY`, the shares some Guarantor holds. The
    /// hook's `SSAMM_MINIMUM_LIQUIDITY` row at `address(0)` never leaves `totalShares` and belongs to
    /// nobody, so it is not a Guarantor and takes no rent: dividing by the whole `totalShares`
    /// would give that row `1000 / S_G` of every accrual, stranded in `B_U` for good, which is
    /// nearly all of it once the live rows are dust.
    /// @dev `beta` folds to `alpha` when no share is live, canon's domain guard: the rent is
    /// `a_B' = a_B + beta*U*gamma/S_G`, defined only for `S_G > 0`, and "with no active shares the
    /// PFP is empty and `beta` folds to `alpha`" (`core-maths.md:548`). Every Guarantor having
    /// requested out (D117) is that state, with only the dead row left in `totalShares`.
    /// @dev At the fold `betaShare` is zero, so `accrueRent` returns before it divides by a zero
    /// `liveShares`.
    function splitFee(DataTypes.Currency storage c, uint256 fee)
        internal
        view
        returns (uint256 alphaShare, uint256 betaShare, uint256 liveShares)
    {
        uint256 totalShares = IssAMMHook(address(c.ssammKey.hooks)).totalShares();
        liveShares = totalShares > SSAMM_MINIMUM_LIQUIDITY ? totalShares - SSAMM_MINIMUM_LIQUIDITY : 0;
        uint256 shareBps = liveShares == 0 ? 10_000 : c.alphaBps;
        alphaShare = Math.mulDiv(fee, shareBps, 10_000);
        betaShare = fee - alphaShare; // beta = 1 - alpha, derived rather than stored
    }

    /// @dev Canon's rent accrual (`core-maths.md:545`): the beta-share a fee just booked to `B_U`
    /// becomes rent per live share, so a Guarantor's claim is `g_i * a_B - d_i` whatever order
    /// they joined in, and the live rows' claims sum to the whole beta-share. Accumulated in WAD
    /// dollars, because a 6-dp numerator over a WAD-scale share count floors to zero.
    function accrueRent(
        mapping(bytes32 => uint256) storage rentPerShare,
        bytes32 id,
        uint256 betaShare,
        uint256 liveShares
    ) internal {
        if (betaShare == 0) return;
        rentPerShare[id] += Math.mulDiv(betaShare * USDC_TO_WAD, 1e18, liveShares);
    }

    /// @notice P_R for one currency, WAD: the supply ratio S_F/S_R.
    /// @dev Not rho: the two diverge once anything is parked outside the pool.
    function pR(DataTypes.Currency storage c) internal view returns (uint256) {
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    /// @notice rho for one currency, WAD: the vpAMM's own ratio Y_F/X_R.
    /// @dev `sqrtPriceX96^2` is up to 2^320, so the squaring goes through `mulDiv` rather than a
    /// plain multiply.
    function rho(IPoolManager poolManager, DataTypes.Currency storage c) internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96); // amount1 per amount0, WAD
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @dev The VARQ redeem leg's own effect, mirroring `_mint`: canon calls this leg "VARQ"
    /// redeem" (`core-maths.md:347`), exactly as `_mint` implements canon's "VARQ mint"
    /// (`:299`). Burns exactly the exercised leg of both tokens off this currency's own
    /// ledgers -- `contraction`'s own math (`optR`, `required`) sizes the amounts, so this
    /// function is the effect alone, taking the storage entry directly rather than an `id`
    /// to look it up a second time.
    /// @dev HAS EXACTLY ONE CALLER, `contraction` -- unlike `_mint`, extracting this does not
    /// keep two production call sites in step with each other. It is factored out anyway,
    /// deliberately, for the symmetry with `_mint`.
    /// @dev `ftAmount` MUST BE THE EXERCISED LEG ALONE, `Delta^opt_R * P_R`, NEVER
    /// `exitF - refund`: canon's own correction of the `vfe-maths` §4.2 double-count
    /// (`core-maths.md:355`) -- the swap leg `fIn` is paid straight into the pool's `Y_F`
    /// and stays inside `S_F`, so burning any more than the exercised leg would double-count
    /// it and understate `S_F` for every mark taken afterward.
    function burn(DataTypes.Currency storage c, uint256 ftAmount, uint256 rtAmount) internal {
        c.ft.burn(address(this), ftAmount); // only the exercised fiat leaves supply
        c.rt.burn(address(this), rtAmount); // VARQ redeem: the R bought back is exercised, not parked
    }

    /// @dev Canon's P6 effect, factored out because it has TWO callers rather than for
    /// symmetry: `deployHubToHeadroom` is the standalone governance row, and
    /// `registerCurrency` composes the same row onto the float leg to reach canon's genesis
    /// state (Definition 10, `core-maths.md:566`, "the buffer arrives by the float-leg and
    /// P6 rows"). One place the two buckets can move against each other means the composite
    /// genesis and the live passage cannot drift.
    /// @dev THE BOUND LIVES IN THE CALLERS, not here. `deployHubToHeadroom` checks `d` against
    /// `c.hU` and names the refusal; `registerCurrency` deploys exactly the hub it credited
    /// two lines earlier, so a check there could not fire.
    function deployToHeadroom(DataTypes.Currency storage c, uint256 d) internal {
        c.hU -= d;
        c.sU += d;
    }

    /// @dev FRE-PI's P step for every operation that moves R or writes `Z_F`, in one place.
    /// The R clause is canon's R-location invariant `S_R = X_R + Z_R` (`core-maths.md:150`, and
    /// `:87` for why there is no third place -- "redemption tokens live in exactly two places,
    /// both protocol-internal"). The six mutating bodies that move R or `zF` -- `expansion`,
    /// `contraction`, `addDepth`, `_removeDepth`, `terminate`, `registerCurrency` -- each call
    /// this at the END of the body, after every ledger write, which is what Proposition 9's
    /// partition-completeness (`:673`) rests on. Each call site keeps its own comment naming
    /// WHICH operation it is asserting after; this holds only the predicate they all share.
    /// @dev `totalSupply()` IS READ TWICE RATHER THAN HOISTED, exactly as the five copies read
    /// it: the second read is the revert's own argument. Hoisting would be a smaller body that
    /// reports a different number than the one the comparison actually failed on.
    /// @dev BOTH SIDES ARE THE CORE'S OWN WRITES, NEVER A BALANCE (#179). `S_R` is
    /// `rt.totalSupply()`, which only the core moves (RT mints and burns are core-only), and `X_R`
    /// is `c.xR`, which the core writes from the PoolManager's own delta at each of the four
    /// primitives that move R across the pool boundary: `AirlockLib.pushvpAMM` and `_pullvpAMM`,
    /// `VARQLib.swapRForF` and `_settleR`, plus the genesis mint in `registerCurrency`. An
    /// equality against `rt.balanceOf(poolManager)` breaks the moment RT enters or leaves the
    /// PoolManager without the core, and then all six bodies revert for good. The vpAMM door
    /// closed every outsider pool operation (D108), but not a v4 protocol fee on the vpAMM key,
    /// which `collectProtocolFees` moves out of the PoolManager past any hook (#285). Against
    /// the ledger that RT stays booked in `X_R` instead of bricking the entry, and what it should
    /// become is #285's ruling. Only a missed write in the core can fail this check.
    /// @dev THE FIAT CLAUSE IS AN INEQUALITY, NOT THE R CLAUSE'S EQUALITY (#81). Canon's fiat
    /// partition `S_F = W_F + Y_F + Z_F` has a holder-owned leaf, so fiat has no closed set of
    /// places to sum, and anyone may send FT to the core: a donation lifts the balance past `zF`
    /// and is unowned surplus, never a fault. What must hold is that the parked book is backed,
    /// `ft.balanceOf(core) >= zF`; a door that books `zF` without the fiat arriving, or pays fiat
    /// out without debiting it, fails here. `W_F` is derived as the remainder, so this is the
    /// only clause of the partition a ledger write can break.
    function assertLocations(DataTypes.Currency storage c) internal view {
        if (c.rt.totalSupply() != c.xR + c.zR) {
            revert MetaVifi.RLocationInvariantViolated(c.rt.totalSupply(), c.xR + c.zR);
        }
        uint256 held = c.ft.balanceOf(address(this));
        if (held < c.zF) revert MetaVifi.FLocationInvariantViolated(held, c.zF);
    }

    /// @notice Canon's Definition 8 (`core-maths.md:379`): the residual
    /// `S^res_R = X_R - Delta^max_R`, the pool depth `removeDepth` (P8) may take, WAD.
    /// @dev `Delta^max_R = x(W_F)` is "the redemption depth consumed if the ENTIRE
    /// circulating supply contracts" — `ExitMath.optimalR` at the full circulating fiat,
    /// which is the same root `contraction` prices one holder's exit with. Rented, not
    /// re-derived: canon is explicit that `vfe-maths`'s `R_th` names the wrong quantity, is
    /// linear/no-slippage, AND states its constraint backwards (`:387`).
    /// @dev IT READS ON `X_R`, THE POOL RESERVE, NOT ON `S_R`, and canon calls that
    /// re-basing "the seniority protection" itself (`:409`): parked R is not purchasable —
    /// a departing holder can buy R only from the pool — so a bound on `S_R` would inflate by
    /// exactly `Z_R` and let removals drain below the service reserve.
    /// @dev `W_F` IS DERIVED FROM THE LEDGERS, never from `ft.balanceOf` of a holder:
    /// `S_F - Y_F - Z_F` is what is neither pooled nor parked, hence circulating. `Y_F` comes
    /// off the position's liquidity (`_reserves`) and rounds DOWN, so this over-states `W_F`
    /// by that residue, which over-states `Delta^max_R` and UNDER-states the removable
    /// residual — favour-the-protocol, the direction a reserve must round.
    /// @dev THIS BOUND CANNOT BE THE BINDING CONSTRAINT ON `removeDepth`, AND THE PROOF IS
    /// CANON'S OWN LEMMA 3. Write the fiat the exercise needs against the fiat the parked
    /// book plus the pulled slice can supply: `Z_R + Delta_R` R costs `(Z_R + Delta_R) P_R`
    /// fiat and is funded by `Z_F + rho*Delta_R`, so the exercise is affordable only while
    /// `Delta_R <= (Z_F - Z_R P_R)/(P_R - rho)`. Substituting the fiat partition
    /// `S_F = Y_F + Z_F + W_F` into `P_R = S_F/(X_R + Z_R)` gives
    /// `(P_R - rho) X_R = Z_F + W_F - P_R Z_R`, and the two ceilings then differ by exactly
    /// `[(P_R - rho) x(W_F) - W_F] / (P_R - rho)` — independent of `Z_R`. Lemma 3 (`:389`)
    /// proves `x(W_F) < W_F/D = W_F/(P_R + rho) <= W_F/(P_R - rho)`, so that difference is
    /// strictly NEGATIVE for every `W_F > 0`: the parked fiat runs out first, always, and the
    /// two ceilings coincide only at `W_F = 0` — canon's own "a currency whose circulating
    /// fiat falls to zero retains no `W_F`-service reserve, so P8 drains `X_R` flat"
    /// (`:406`). Measured at `test/Depth.t.sol`'s genesis: fiat ceiling 38,947 R against a
    /// residual of 40,115 R. The bound is therefore checked FIRST in `removeDepth` and is
    /// belt-and-braces against the day the exercise can source fiat from anywhere but `Z_F`
    /// (canon's §5.5 forced realization is exactly that day) — not dead weight, but not the
    /// wall an over-large removal hits first either.
    /// @dev THAT PROOF IS IN R AND THIS CONTRACT COMPARES INTEGERS, WHICH IS NOT THE SAME CLAIM
    /// AND HAS BITTEN US THREE TIMES. Lemma 3's margin is
    /// `W_F/(P_R - rho) - x(W_F) >= W_F * 2 rho / (P_R^2 - rho^2)`, LINEAR in `W_F` — so it
    /// vanishes as the circulating supply does, while the error on the ceiling it is being
    /// compared against does not. That identity holds only for a `rho` equal to `Y_F/X_R`
    /// exactly, and this contract's `rho` is `sqrtP^2` through two `mulDiv` floors, of a price
    /// whose relation to a position's MARKED `Y_F/X_R` is itself only asymptotic in the range
    /// width. The gap between the two enters the fiat ceiling amplified by
    /// `d/d(rho) = X_R/(P_R - rho)`. MEASURED on `Realization.t.sol`'s drained fixture: the
    /// amplification is 3.26e19, and `rho` sits 57.26 WAD-units off the position's `Y_F/X_R` —
    /// +56.71 of that from the range truncation and only -0.55 from this function's own floors —
    /// so the fiat ceiling carries 1,868 wei of error against a real margin of 52.66 wei. Even
    /// the run that passes reads a 1,921-wei gap that is 97% representation error, and the
    /// ordering duly reverses between `forge test` and `forge test --isolate`, which differ only
    /// by 43 wei of `Y_F`. Below roughly `W_F = 4.8e8` wei the two are not distinguishable.
    /// @dev IT IS HARMLESS, AND THE REASON IS THE 6-dp FLOOR RATHER THAN THE ORDERING. By the
    /// time the ceilings can trade places they differ by ~1e4 wei, and `liquidCapacity` floors
    /// its answer to `USDC_TO_WAD` — 1e12 — so both arms produce the same gauge to the unit.
    /// `liquidCapacity`'s `min` is what makes that true rather than merely likely, and
    /// `Realization.t.sol:test_liquidCapacity_takesTheFiatBudgetArmDownToRhosResolution` pins
    /// the equality rather than an ordering it cannot honestly assert.
    function residualDepth(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id
    ) internal view returns (uint256) {
        DataTypes.Currency storage c = currency(currencies, id);
        // A closed venue has no pool depth left to remove, and the touch cancelled its parked R,
        // so `S_R` is the pool's stranded wei and the `P_R` below would divide by it. Every other
        // caller is behind `notTerminated` or `liquidCapacity`'s own early return; this is the
        // public view's answer.
        if (c.terminated) return 0;
        (uint256 xR, uint256 yF) = reserves(poolManager, c);
        uint256 sF = c.ft.totalSupply();
        uint256 wF = sF - yF - c.zF; // what is neither pooled nor parked
        uint256 deltaMaxR = ExitMath.optimalR(wF, xR, yF, Math.mulDiv(sF, 1e18, c.rt.totalSupply()));
        return xR > deltaMaxR ? xR - deltaMaxR : 0;
    }

    /// @dev The vpAMM's own reserves for a registered currency, WAD -- `(X_R, Y_F)`, the raw
    /// amounts, not the ratio `rho(id)` reports -- and THE POSITION'S OWN READ, in one place:
    /// `residualDepth`, `TerminationLib` and `WaterfallLib._marks` all take the position through
    /// here. The exit in `VARQLib` prices against the curve instead (`curveReserves`).
    /// @dev PRINCIPAL ONLY, AND THAT IS THE WHOLE POSITION. The vpAMM position cannot accrue LP
    /// fees: the factory refuses any nonzero `vpammFee`, the vpAMM door refuses every donation
    /// (D108), and a v4 protocol fee on a pool whose LP fee is zero takes the whole swap fee to the
    /// protocol and moves no fee growth (`lib/v4-core/src/libraries/Pool.sol:391-392`). So only the
    /// liquidity is read. Turning on a `vpammFee` would need the exit maths changed and a redeploy
    /// anyway, and the fee read belongs to that change.
    /// @dev ALWAYS OFF LIQUIDITY, NEVER OFF A TOKEN BALANCE: full-range `LiquidityAmounts` at
    /// the live price against the position's own liquidity. A balance is a donation away from
    /// wrong; the position is not.
    /// @dev THE POSITION IS THE CORE'S OWN (D109): owner `address(this)`, full range, salt `0`.
    /// `address(this)` is `MetaVifi` whether this is inlined there or into a library it
    /// delegatecalls.
    function reserves(IPoolManager poolManager, DataTypes.Currency storage c)
        internal
        view
        returns (uint256 xR, uint256 yF)
    {
        PositionLocals memory f;
        (f.pid, f.lower, f.upper, f.sqrtLower, f.sqrtUpper, f.sqrtPriceX96) = priceFrame(poolManager, c.vpammKey);
        uint128 liq = poolManager.getPositionLiquidity(
            f.pid, Position.calculatePositionKey(address(this), f.lower, f.upper, bytes32(0))
        );
        (uint256 amt0, uint256 amt1) =
            LiquidityAmounts.getAmountsForLiquidity(f.sqrtPriceX96, f.sqrtLower, f.sqrtUpper, liq);
        (xR, yF) = c.ftIsCurrency0 ? (amt1, amt0) : (amt0, amt1);
    }

    /// @dev The vpAMM's VIRTUAL reserves `(X_R, Y_F)` -- `L/sqrtP` and `L*sqrtP` -- the curve a
    /// v4 swap actually prices on. The exit quadratic reads these, not `reserves`.
    /// @dev A full-range position's real amounts sit `L*sqrtLower` and `L/sqrtUpper` below its
    /// virtual ones, a few thousand wei. Solved on the real amounts, `ExitMath.optimalR`
    /// misprices the buy-back by a few wei, and once `rho < 1` the miss falls on the
    /// exercise's side: `ExerciseShortfall` (Base Sepolia TTD, 2026-10-23).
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

    /// @dev THE POSITION'S PRICE FRAME, in one place: the full-range ticks the position spans,
    /// both of their sqrt prices, the pool's id, and the price standing at `slot0` right now.
    /// Five bodies used to derive this for themselves -- the genesis mint, the balanced push and
    /// pull, `_reserves` and `_marks` -- in two shapes that disagreed only about whether the two
    /// tick sqrt prices were worth a local, which left `_reserves` and `_marks` re-deriving them
    /// inside a `getAmountsForLiquidity` argument list. There is one answer to "what frame is
    /// this position marked in", so a sixth caller cannot pick a different one.
    /// @dev THREE OF THOSE FIVE NOW LIVE IN `vpAMMLib`, WHICH CARRIES ITS OWN COPY OF THIS. The
    /// mint, the push and the pull are DELEGATECALLed for EIP-170 headroom, and a delegatecalled
    /// library cannot read `poolManager` -- an immutable baked into this contract's bytecode --
    /// so its copy takes the manager as an argument. That leaves `reserves` as this
    /// copy's only consumer, which is what lets `via_ir` fold the two and is most of why the seam
    /// paid. The one-answer rule above now binds across BOTH files: a change here is a change
    /// there.
    /// @dev HOISTING THE `slot0` READ ONE FRAME EARLIER CANNOT CHANGE A VALUE, and that is the
    /// one hazard worth naming rather than assuming. Three of the callers -- the three that
    /// moved -- then MUTATE liquidity, but `modifyLiquidity` does not touch `slot0`, stated in
    /// `AirlockLib.pushvpAMM`'s own "PRICE-PRESERVING BY CONSTRUCTION" docblock and again on
    /// `lockedD`, so the price this reads is the price those calls run at wherever the read sits.
    /// The two that stayed are `view`.
    /// @dev Takes the key by value rather than the currency, because the genesis mint runs with a
    /// key that is not in the registry yet.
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

    /// @dev The widest range the given tick spacing admits. Full-range is what makes the
    /// position a constant-product book over the whole price domain, so navLP() never has
    /// to reason about the position being out of range.
    /// @dev Takes the spacing rather than reading `vpammKey`, because each registry entry
    /// carries its own.
    function fullRange(int24 spacing) internal pure returns (int24 lower, int24 upper) {
        lower = TickMath.minUsableTick(spacing);
        upper = TickMath.maxUsableTick(spacing);
    }
}
