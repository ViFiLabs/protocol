// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

/// @notice Canon's impairment waterfall (`core-maths.md:429`) and its yield mark, moved out of
/// `MetaVifi` and reached by `DELEGATECALL`.
/// @dev IT IS `external` ON PURPOSE AND THAT IS THE WHOLE REASON THE FILE EXISTS. An `internal`
/// library function is INLINED into its caller and removes nothing from the caller's bytecode --
/// which is why this repo's four `internal` libraries each deploy as a 57-byte stub while their
/// code sits inside `MetaVifi`. Only `external`/`public` library functions live in a separately
/// deployed contract, reached by `DELEGATECALL` in the caller's own storage context. `MetaVifi`
/// sat at 24,384 B against EIP-170's 24,576 (+192) before this seam left it; see
/// `docs/extraction-spike.md` for the measurement of every candidate.
/// @dev THE STATE COMES IN AS REFERENCES BECAUSE `DELEGATECALL` DOES NOT CARRY A LAYOUT. The
/// library runs against `MetaVifi`'s storage but knows none of its slots, so the registry
/// (`currencies`, `currencyIds`) and the watermark (`aycMarked`) are passed as storage pointers
/// and mutate the caller's state directly.
/// @dev `aU` IS THE EXCEPTION AND IT IS THE ONE SILENT-CORRUPTION SURFACE HERE. Solidity takes a
/// storage pointer only to a reference type, so the float -- a bare `uint256` -- cannot be one:
/// `markYield` takes it by value and RETURNS the new figure for `MetaVifi` to write back. A call
/// site that dropped that return would compile, type-check and quietly stop moving the float, so
/// `Impairment.t.sol`'s float-decrement assertions are what hold it.
/// @dev A DELEGATECALLED LIBRARY CANNOT READ THE CALLER'S IMMUTABLES -- they are baked into
/// `MetaVifi`'s own bytecode, not its storage -- so `usdc` and the venue registry arrive as
/// arguments. That encoding cost is exactly why the small-bodied seams (Realization, Airlock)
/// were measured and rejected: their bodies are smaller than the arguments they would need.
/// @dev THE READ-ONLY HELPERS ARE COPIED RATHER THAN CALLED BACK. `_headroom` also has
/// callers left on `MetaVifi`, so each side keeps its own copy: duplicating it costs the
/// LIBRARY bytes, which is a budget nothing is near, while a call back into the core would cost
/// `MetaVifi` a call site -- the wrong side of the only ledger this extraction is trying to move.
/// Aggregate AYC reads use AycLib. A mark takes one snapshot for total backing and venue values.
library WaterfallLib {
    /// @dev `markYield`'s venue and the three numbers every branch of it needs, grouped so the two
    /// branch helpers take one memory pointer rather than re-deriving them, and so no single frame
    /// carries them on the stack.
    struct MarkContext {
        address venue;
        uint256 marked;
        uint256 live;
        uint256 aU;
        uint256 tU;
        uint256 backing;
        uint256 gainBacking;
    }

    /// @dev CANON'S P4 ROW, WHICH THIS NOW IMPLEMENTS RATHER THAN APPROXIMATES.
    /// `core-maths.md:427`: recognized yield "lands in the VFE *as headroom*:
    /// `E_U' = E_U + y`, `S_U' = S_U + y`, hence `C_U' = C_U + y`", row
    /// `(+y, 0, 0, 0, 0 | +y, +y)` (`:600`). The credit is a single `c.sU += share` per
    /// currency: `Delta H_U = 0` as the row demands, and `Delta C_U = +y` follows from
    /// `C_U = S_U - S_R` with `S_R` untouched. There is no `c.cU` line because there is no
    /// `cU` ledger — see `cU` below.
    /// @dev IT USED TO CREDIT `aU` AND THAT WAS A KNOWN DIVERGENCE, recorded as such rather
    /// than as an identification. While `registerCurrency` drew only `(1-zeta)*provision` the
    /// buffer stayed behind in the float and the float genuinely WAS this protocol's
    /// convergence purse; the airlock split ended that, and until `C_U` was expressible
    /// the yield had nowhere canon-shaped to go — `hU` was not it either, since P4 carries
    /// `Delta H_U = 0`. That is what closes here.
    /// @dev AND THE CHANGE IS NOT COSMETIC: `aU` is what `maxDraw()` returns, so crediting
    /// the float made the yield stream immediately withdrawable by the float strategy.
    /// Canon routes it the long way on purpose — "the stream first refills the convergence
    /// purse (§4) before overflow reaches vault liquidity via P5" (`:427`) — so the door out
    /// of the purse is `convertExcessHeadroom`, above, and it opens only past `RR^max`.
    /// `navL()` is unchanged by the move: it counted `aU` at par and counts `C_U` at par.
    /// @dev THE CROSS-VFE SPLIT IS CANON'S `∝ E_U` (`core-maths.md:427`, map D-G), computed
    /// on the four-term escrow this POC actually keeps, `E_U = S_U + H_U` (`Q_U = B_U = 0`,
    /// no fees). It is a real split rather than a stub because the singleton it replaced no
    /// longer exists: every currency has its own purse now, so a credit has to say which.
    /// @dev THE ROUNDING RESIDUE STAYS UNRECOGNIZED RATHER THAN BEING SWEPT ANYWHERE. Each
    /// share floors, so the shares can sum to a few raw units under the gain; the watermark
    /// advances by what was actually BOOKED, not by the live valuation, so the remainder
    /// stays in canon's own slack term — "the slack is yield earned but not yet booked"
    /// (`:158`) — and is picked up by a later mark. Advancing the watermark to `live` would
    /// destroy it; sweeping it to `aU` would re-open the divergence this closes.
    /// @dev IT IS THE ONE MUTATING PATH THAT DOES NOT REFUSE A TERMINATED VFE, because it is
    /// not addressed to one: it takes no `id` and marks the whole AYC position, so a refusal
    /// would let a single closed venue stop every live VFE from being marked at all. It is made
    /// terminated-AWARE instead: both branches apportion over `_escrowTotal({liveOnly: true})`, which is the
    /// same "held static awaiting collection" (`:848`) the eight refusals enforce, expressed as a
    /// weight rather than as a revert. BOTH branches also step over the entry in their own loops
    /// now (#190): the gain branch always did, and the impairment stage's debit loop
    /// (`_absorbStage`) had to gain the same skip once `TerminationLib.claimFiat` made a
    /// terminated entry's buckets no longer provably empty. `_absorbStage` names the full
    /// argument where its own loop lives.
    /// @dev AND THE GAIN LOOP'S `continue` IS NOT A STATICITY NICETY, IT IS AN OVER-RECOGNITION
    /// GUARD, MEASURED. Drop it and the shares are computed against a denominator the terminated
    /// entry is NOT part of, so they sum to more than the gain: on the two-currency fixture in
    /// `test_markYield_givesATerminatedVfeNoShareOfTheGain` a 500,000,000 gain recognizes
    /// 550,344,827 -- 50,344,827 of yield booked into escrow that the venue never earned, and
    /// `aycMarked` advanced by all of it. That is a broken watermark, not merely a claim that
    /// moved when canon says it should not.
    /// @dev WITH NO CURRENCY REGISTERED IT RECOGNIZES NOTHING AND SAYS SO by returning zero.
    /// There is no VFE to hold headroom, and the gain is not lost: the watermark does not
    /// move, so it is still unrecognized slack when the first currency arrives. Booking it to
    /// the float instead would be the divergence again, on the one path where it is invisible.
    /// @dev THE SIGNED MARK, STAGES 1 AND 2 — AND THE WATERFALL IS PARTIAL ON PURPOSE RATHER
    /// THAN BY OVERSIGHT. Canon's `y < 0` path (`core-maths.md:429`) is five stages: slack,
    /// then the Vault claim in the order `A_U -> H_U -> Q_U -> C_U`, then forced realization
    /// of vault POSITION equity, then Beta, then Fiat. The first two are implemented below.
    /// Past them this REPORTS a shortfall to its caller and books what it took (#180). It used to
    /// revert instead, which threw the absorption away and left the caller to find the handler: the
    /// mark refused, `realizeForLoss` raised, the mark ran again, three transactions with the
    /// impairment unbooked in between. The handler is `MetaVifi`, which owns the raise -- stage 3a
    /// is position equity through `AirlockLib.removeDepth` and stage 3b is the collateral door the
    /// raise fires itself -- and it now runs in the same transaction as the mark that asked for it.
    /// Stages 4 and 5 are still unbuilt (#184).
    /// @dev STAGE 4 CANNOT BE BUILT BEFORE STAGE 3, AND THE REASON IS SENIORITY RATHER THAN
    /// EFFORT. Canon: "only past ALL REALIZED VAULT EQUITY the residual reaches Beta" (`:429`),
    /// and realized vault equity IS stage 3's output. Taking `B_U` while vault positions stand
    /// unrealized would invert the three-tier seniority — Vault (junior) -> Beta -> Fiat — that
    /// the section exists to enforce, so `B_U` is deliberately NOT a stage below. Stage 5 is
    /// explicitly "a payment rule, not a bucket decrement" and settles at termination too.
    /// @dev STAGE 1, VERBATIM (`:429`): the loss "nets against the *unrecognized* gain
    /// `value(AUM) - M_U` with **no bucket entry at all** — nothing booked was destroyed, so
    /// nothing books." So a loss inside the slack moves NOTHING: not `A_U`, not any `S_U`,
    /// not a purse, and `navL()` cannot shift across it because nothing it reads is written.
    /// @dev IT IS WRITTEN AS CANON'S BOUND, NOT AS A SUBTRACTION, AND THAT IS THE SAME
    /// QUESTION. `M_U = A_U + Sum_i E_U(i) <= value(USDC + AYC)` (`:154`) on the four-term
    /// escrow (`:147`) is the pairing `test/Ayc.t.sol`'s `_assertBackingCoversBuckets` asserts
    /// after every path that moves money; evaluating it at the ALREADY-FALLEN valuation asks
    /// "did the loss fit inside the slack" without ever forming a difference that could
    /// underflow, and it hands stage 2 its residual for free — `M_U - value(AUM)` is exactly
    /// canon's "portion that would push `value(AUM)` below `M_U`".
    /// @dev THE WATERMARK DOES NOT ADVANCE ON STAGE 1, WHICH IS WHAT KEEPS A RECOVERY FROM
    /// BEING INCOME. Nothing was booked out, so nothing may be booked back in: `aycMarked`
    /// stays at the pre-loss figure, the venue climbing back to it recognizes zero, and only
    /// value above it is a gain again. Marking down to `live` would manufacture that recovery
    /// as yield.
    /// @dev STAGE 2 IS THE VAULT CLAIM, AND ITS ORDER IS THE POINT OF IT. Canon spends the
    /// residual — "the portion that would push `value(AUM)` below `M_U`" — in the order
    /// `A_U -> H_U -> Q_U -> C_U` with `C_U` LAST, for a reason it states outright: "a
    /// collateral event degrades repricing capacity only as a final resort" (`:429`). `C_U` is
    /// what pays for repricing (Definition 6's subsidy, `:236`), so spending it early would
    /// buy a dollar of loss absorption with the protocol's ability to converge, while the
    /// float, the undeployed hub and uncollected fee income were all still sitting there. Each
    /// stage is therefore drained to the unit before the next is touched, which is what
    /// `_absorbStage` returns and this function checks.
    /// @dev `A_U` IS THE FIRST STAGE AND IT IS A SINGLETON, no per-VFE spread: canon calls it "a
    /// float write-down outside `E_U`" and gives it no row, because the float is not inside any
    /// VFE's escrow. `_bookFriction` is a one-stage special case of exactly this
    /// — venue round-trip friction charged to the float — and this is the general rule's first
    /// stage written out. The other three spread `∝ E_U` on the four-term escrow; see
    /// `_absorbStage`.
    /// @dev THE RESIDUAL IS COMPUTED ONCE, AGAINST CANON'S BOUND, AND THE STAGES THEN SPEND IT.
    /// That works because every booked stage carries `Delta E_U = -y` (`:429`), so absorbing
    /// `residual` lowers `M_U` by exactly `residual` and lands `value(AUM)` back ON the bound:
    /// stage 1's strict inequality becomes the equality the bound is written to allow. The
    /// backing invariant is "maintained through BOTH directions of the mark" — canon's words —
    /// and this is the direction that has to work for it to be true.
    /// @dev THE SHORTFALL IS MEASURED RATHER THAN PRE-CHECKED, WHICH IS WHY IT IS EXACT. A capacity
    /// check hoisted above the effects would have to enumerate the registry a second time and could
    /// disagree with what the stages actually take; running them and reading what is left cannot.
    /// The number returned is therefore what the Vault claim really failed to absorb, not an
    /// estimate of it -- and now that the stages KEEP what they took, the reading and the state
    /// agree by construction rather than by both being discarded together.
    /// @dev AND THE WATERMARK DOES FALL ON STAGE 2, BY EXACTLY WHAT WAS BOOKED OUT — the
    /// opposite of stage 1 and for the same reason. Value that was written off the buckets must
    /// be bookable back onto them when it returns, or a venue that fell and recovered would
    /// have destroyed real vault equity permanently. `aycMarked = marked - residual` makes a
    /// recovery to the pre-loss valuation recognize exactly the residual and not one unit more,
    /// which is what `y = live - marked` then hands the purses. It cannot underflow: every
    /// dollar in `M_U` is either idle USDC or watermarked at the venue, so `M_U - idle <=
    /// marked` and hence `residual = M_U - idle - live <= marked - live`.
    /// @dev AND STAGE 1 HAS NO CAPACITY AT ALL WHILE THE BOOKS ARE TIGHT, WHICH IS WHY IT IS
    /// NOT THE WHOLE ANSWER. The pre-AYC identity above `aU` (`:280`) generalises with a venue
    /// bound to `M_U <= idle USDC + aycMarked[venue]`, with equality unless idle USDC was
    /// donated or a pull floored the watermark at zero (`AycLib.fund`'s own note at the
    /// multi-venue form of this identity, below); every path here keeps the bound — genesis,
    /// `putFloat`/`drawFloat`, `deployIdle` and `_makeDeliverable` (which book their friction),
    /// the fee skims, and this mark, which advances the watermark by what it BOOKED. Subtract
    /// it and `slack >= aycValue() - aycMarked[venue]`, which is negative exactly when this
    /// branch is entered. So the only backing stage 1 can spend is backing the marked venue
    /// does not account for: a bare USDC donation today (`_makeDeliverable` says why a donation books
    /// nothing), and in the general shape a SECOND venue's unrecognized gain.
    /// @dev THAT IS NOT IN TENSION WITH THE PER-VENUE KEYING OF `aycMarked`, it is the other
    /// half of it. Keying the watermark per venue is what makes this branch FIRE instead of
    /// letting one venue's gain silently cancel another's loss in the arithmetic; stage 1 is
    /// where the cancellation is then done deliberately, against `value(AUM)`, under canon's
    /// own rule and with the residual visible.
    /// @dev WHICH VENUE IS BOUND DECIDES WHETHER THIS BRANCH IS REACHABLE AT ALL, and it is not
    /// a testing detail. `SusdsAdapter` prices through PSM3's `previewSwapExactIn`, a Sky ORACLE
    /// RATE that does not fall; `ERC4626Adapter` prices through `vault.previewRedeem`, a SHARE
    /// PRICE `totalAssets/totalSupply` that falls whenever a market the vault supplies takes bad
    /// debt. A lending venue losing value is the ordinary failure mode this whole waterfall
    /// exists for, so `test/Impairment.t.sol` binds the ERC-4626 venue and pins the identity
    /// across every path that moves money, plus the absorption at and either side of the
    /// boundary.
    struct MarkSnapshot {
        uint256 backing;
        uint256[] values;
        bool[] readable;
    }

    /// @dev CANON'S P4 ROW, WHICH THIS NOW IMPLEMENTS RATHER THAN APPROXIMATES.
    /// `core-maths.md:427`: recognized yield "lands in the VFE *as headroom*:
    /// `E_U' = E_U + y`, `S_U' = S_U + y`, hence `C_U' = C_U + y`", row
    /// `(+y, 0, 0, 0, 0 | +y, +y)` (`:600`). The credit is a single `c.sU += share` per
    /// currency: `Delta H_U = 0` as the row demands, and `Delta C_U = +y` follows from
    /// `C_U = S_U - S_R` with `S_R` untouched. There is no `c.cU` line because there is no
    /// `cU` ledger — see `cU` below.
    /// @dev IT USED TO CREDIT `aU` AND THAT WAS A KNOWN DIVERGENCE, recorded as such rather
    /// than as an identification. While `registerCurrency` drew only `(1-zeta)*provision` the
    /// buffer stayed behind in the float and the float genuinely WAS this protocol's
    /// convergence purse; the airlock split ended that, and until `C_U` was expressible
    /// the yield had nowhere canon-shaped to go — `hU` was not it either, since P4 carries
    /// `Delta H_U = 0`. That is what closes here.
    /// @dev AND THE CHANGE IS NOT COSMETIC: `aU` is what `maxDraw()` returns, so crediting
    /// the float made the yield stream immediately withdrawable by the float strategy.
    /// Canon routes it the long way on purpose — "the stream first refills the convergence
    /// purse (§4) before overflow reaches vault liquidity via P5" (`:427`) — so the door out
    /// of the purse is `convertExcessHeadroom`, above, and it opens only past `RR^max`.
    /// `navL()` is unchanged by the move: it counted `aU` at par and counts `C_U` at par.
    /// @dev THE CROSS-VFE SPLIT IS CANON'S `∝ E_U` (`core-maths.md:427`, map D-G), computed
    /// on the four-term escrow this POC keeps, `E_U = S_U + H_U + Q_U + B_U`. It is a real
    /// split rather than a stub because the singleton it replaced no longer exists: every currency has its own purse now, so a credit has to say which.
    /// @dev THE ROUNDING RESIDUE STAYS UNRECOGNIZED RATHER THAN BEING SWEPT ANYWHERE. Each
    /// share floors, so the shares can sum to a few raw units under the gain; the watermark
    /// advances by what was actually BOOKED, not by the live valuation, so the remainder
    /// stays in canon's own slack term — "the slack is yield earned but not yet booked"
    /// (`:158`) — and is picked up by a later mark. Advancing the watermark to `live` would
    /// destroy it; sweeping it to `aU` would re-open the divergence this closes.
    /// @dev IT IS THE ONE MUTATING PATH THAT DOES NOT REFUSE A TERMINATED VFE, because it is
    /// not addressed to one: it takes no `id` and marks all listed AYC positions, so a refusal
    /// would let a single closed venue stop every live VFE from being marked at all. It is made
    /// terminated-AWARE instead: both branches apportion over `_escrowTotal({liveOnly: true})`, which is the
    /// same "held static awaiting collection" (`:848`) the eight refusals enforce, expressed as a
    /// weight rather than as a revert. Only the GAIN branch also steps over the entry in its loop,
    /// and the asymmetry is deliberate rather than an omission -- a credit is a write that would
    /// otherwise land, while the impairment stages debit buckets a terminated entry has already
    /// emptied. `_absorbStage` records the precondition that makes its own loop safe without one.
    /// @dev AND THE GAIN LOOP'S `continue` IS NOT A STATICITY NICETY, IT IS AN OVER-RECOGNITION
    /// GUARD, MEASURED. Drop it and the shares are computed against a denominator the terminated
    /// entry is NOT part of, so they sum to more than the gain: on the two-currency fixture in
    /// `test_markYield_givesATerminatedVfeNoShareOfTheGain` a 500,000,000 gain recognizes
    /// 550,344,827 -- 50,344,827 of yield booked into escrow that the venue never earned, and
    /// `aycMarked` advanced by all of it. That is a broken watermark, not merely a claim that
    /// moved when canon says it should not.
    /// @dev WITH NO CURRENCY REGISTERED IT RECOGNIZES NOTHING AND SAYS SO by returning zero.
    /// There is no VFE to hold headroom, and the gain is not lost: the watermark does not
    /// move, so it is still unrecognized slack when the first currency arrives. Booking it to
    /// the float instead would be the divergence again, on the one path where it is invisible.
    /// @dev THE SIGNED MARK, STAGES 1 AND 2 — AND THE WATERFALL IS PARTIAL ON PURPOSE RATHER
    /// THAN BY OVERSIGHT. Canon's `y < 0` path (`core-maths.md:429`) is five stages: slack,
    /// then the Vault claim in the order `A_U -> H_U -> Q_U -> C_U`, then forced realization
    /// of vault POSITION equity, then Beta, then Fiat. The first two are implemented below.
    /// Past them this REPORTS a shortfall to its caller and books what it took (#180). It used to
    /// revert instead, which threw the absorption away and left the caller to find the handler: the
    /// mark refused, `realizeForLoss` raised, the mark ran again, three transactions with the
    /// impairment unbooked in between. The handler is `MetaVifi`, which owns the raise -- stage 3a
    /// is position equity through `AirlockLib.removeDepth` and stage 3b is the collateral door the
    /// raise fires itself -- and it now runs in the same transaction as the mark that asked for it.
    /// Stages 4 and 5 are still unbuilt (#184).
    /// @dev STAGE 4 CANNOT BE BUILT BEFORE STAGE 3, AND THE REASON IS SENIORITY RATHER THAN
    /// EFFORT. Canon: "only past ALL REALIZED VAULT EQUITY the residual reaches Beta" (`:429`),
    /// and realized vault equity IS stage 3's output. Taking `B_U` while vault positions stand
    /// unrealized would invert the three-tier seniority — Vault (junior) -> Beta -> Fiat — that
    /// the section exists to enforce, so `B_U` is deliberately NOT a stage below. Stage 5 is
    /// explicitly "a payment rule, not a bucket decrement" and settles at termination too.
    /// @dev STAGE 1, VERBATIM (`:429`): the loss "nets against the *unrecognized* gain
    /// `value(AUM) - M_U` with **no bucket entry at all** — nothing booked was destroyed, so
    /// nothing books." So a loss inside the slack moves NOTHING: not `A_U`, not any `S_U`,
    /// not a purse, and `navL()` cannot shift across it because nothing it reads is written.
    /// @dev IT IS WRITTEN AS CANON'S BOUND, NOT AS A SUBTRACTION, AND THAT IS THE SAME
    /// QUESTION. `M_U = A_U + Sum_i E_U(i) <= value(USDC + AYC)` (`:154`) on the four-term
    /// escrow (`:147`) is the pairing `test/Ayc.t.sol`'s `_assertBackingCoversBuckets` asserts
    /// after every path that moves money; evaluating it at the ALREADY-FALLEN valuation asks
    /// "did the loss fit inside the slack" without ever forming a difference that could
    /// underflow, and it hands stage 2 its residual for free — `M_U - value(AUM)` is exactly
    /// canon's "portion that would push `value(AUM)` below `M_U`".
    /// @dev THE WATERMARK DOES NOT ADVANCE ON STAGE 1, WHICH IS WHAT KEEPS A RECOVERY FROM
    /// BEING INCOME. Nothing was booked out, so nothing may be booked back in: `aycMarked`
    /// stays at the pre-loss figure, the venue climbing back to it recognizes zero, and only
    /// value above it is a gain again. Marking down to `live` would manufacture that recovery
    /// as yield.
    /// @dev STAGE 2 IS THE VAULT CLAIM, AND ITS ORDER IS THE POINT OF IT. Canon spends the
    /// residual — "the portion that would push `value(AUM)` below `M_U`" — in the order
    /// `A_U -> H_U -> Q_U -> C_U` with `C_U` LAST, for a reason it states outright: "a
    /// collateral event degrades repricing capacity only as a final resort" (`:429`). `C_U` is
    /// what pays for repricing (Definition 6's subsidy, `:236`), so spending it early would
    /// buy a dollar of loss absorption with the protocol's ability to converge, while the
    /// float, the undeployed hub and uncollected fee income were all still sitting there. Each
    /// stage is therefore drained to the unit before the next is touched, which is what
    /// `_absorbStage` returns and this function checks.
    /// @dev `A_U` IS THE FIRST STAGE AND IT IS A SINGLETON, no per-VFE spread: canon calls it "a
    /// float write-down outside `E_U`" and gives it no row, because the float is not inside any
    /// VFE's escrow. `_bookFriction` is a one-stage special case of exactly this
    /// — venue round-trip friction charged to the float — and this is the general rule's first
    /// stage written out. The other three spread `∝ E_U` on the four-term escrow; see
    /// `_absorbStage`.
    /// @dev THE RESIDUAL IS BOUNDED BY BOTH THE TOTAL DEFICIT AND THIS VENUE'S LOSS.
    /// Every booked stage lowers `M_U` by what it absorbs (`Delta E_U = -y`, `:429`). Each
    /// venue may absorb at most `min(M_U - value(AUM), marked - live)`. The next venue sees
    /// the remaining deficit against the same backing snapshot, so a loss cannot be booked
    /// twice or charged to a venue beyond its own decrease in value.
    /// @dev THE SHORTFALL IS MEASURED RATHER THAN PRE-CHECKED, WHICH IS WHY IT IS EXACT. A capacity
    /// check hoisted above the effects would have to enumerate the registry a second time and could
    /// disagree with what the stages actually take; running them and reading what is left cannot.
    /// The number returned is therefore what the Vault claim really failed to absorb, not an
    /// estimate of it -- and now that the stages KEEP what they took, the reading and the state
    /// agree by construction rather than by both being discarded together.
    /// @dev AND THE WATERMARK DOES FALL ON STAGE 2, BY EXACTLY WHAT WAS BOOKED OUT — the
    /// opposite of stage 1 and for the same reason. Value that was written off the buckets must
    /// be bookable back onto them when it returns, or a venue that fell and recovered would
    /// have destroyed real vault equity permanently. `aycMarked = marked - (residual - shortfall)`
    /// subtracts only the loss actually booked. A recovery can recognize that amount again,
    /// subject to total slack. The subtraction cannot underflow: the per-venue residual is
    /// bounded by `marked - live`, and the shortfall is at most that residual.
    /// @dev AND STAGE 1 HAS NO CAPACITY AT ALL WHILE THE BOOKS ARE TIGHT, WHICH IS WHY IT IS
    /// NOT THE WHOLE ANSWER. The pre-AYC identity above `aU` (`:280`) generalises to
    /// `M_U <= idle USDC + Sum aycMarked[venue]`, with equality unless idle USDC was donated
    /// or a pull floored a watermark at zero (`AycLib.fund`, `AycLib.deployIdle`) after
    /// spending yield that had not been marked; that yield stays as a buffer no gain can
    /// book, which is the safe direction to be wrong in. Genesis, `putFloat`/`drawFloat`,
    /// `deployIdle` and `_makeDeliverable` (which book their friction), the fee skims, and
    /// this mark keep the bound. So `slack >= Sum live[venue] - Sum aycMarked[venue]`. One
    /// venue's loss can fit inside another venue's unrecognized gain or an idle USDC
    /// donation. The gain branch uses only the remaining total slack, so an offset gain
    /// cannot also be booked as income.
    /// @dev THAT IS NOT IN TENSION WITH THE PER-VENUE KEYING OF `aycMarked`, it is the other
    /// half of it. Keying the watermark per venue is what makes this branch FIRE instead of
    /// letting one venue's gain silently cancel another's loss in the arithmetic; stage 1 is
    /// where the cancellation is then done deliberately, against `value(AUM)`, under canon's
    /// own rule and with the residual visible.
    /// @dev A VENUE'S VALUATION MECHANISM DECIDES WHETHER ITS LOSS BRANCH IS REACHABLE, and it is not
    /// a testing detail. `SusdsAdapter` prices through PSM3's `previewSwapExactIn`, a Sky ORACLE
    /// RATE that does not fall; `ERC4626Adapter` prices through `vault.previewRedeem`, a SHARE
    /// PRICE `totalAssets/totalSupply` that falls whenever a market the vault supplies takes bad
    /// debt. A lending venue losing value is the ordinary failure mode this whole waterfall
    /// exists for, so `test/Impairment.t.sol` binds the ERC-4626 venue and pins the identity
    /// across every path that moves money, plus the absorption at and either side of the
    /// boundary.
    /// @dev Read every venue once. Total backing and each venue's value use that snapshot.
    /// A failed read holds its watermark and does not enter either booking branch.
    function markYield(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry
    ) external returns (uint256 y, uint256 newAU, uint256 shortfall) {
        (MarkContext memory ctx, MarkSnapshot memory snapshot) = _markContext(aycMarked, aU, tU, usdc, registry);
        for (uint256 i = 0; i < registry.venues.length; i++) {
            ctx.venue = registry.venues[i];
            if (!snapshot.readable[i]) {
                emit IMetaVifi.AdapterUnreadable(ctx.venue, aycMarked[ctx.venue]);
                continue;
            }
            ctx.marked = aycMarked[ctx.venue];
            ctx.live = snapshot.values[i];
            if (ctx.live < ctx.marked) {
                uint256 unmet;
                (ctx.aU, unmet) = _markLoss(currencies, currencyIds, aycMarked, ctx);
                shortfall += unmet;
            } else {
                uint256 bookedGain;
                (bookedGain, ctx.aU) = _markGain(currencies, currencyIds, aycMarked, ctx);
                y += bookedGain;
            }
        }
        newAU = ctx.aU;
    }

    /// @dev The one-shot read and the two derived backing figures, split out of `markYield`
    /// for the same stack-depth reason `_markLoss`/`_markGain` are: the optimizer-off,
    /// `viaIR`-off coverage build has 16 reachable slots, and `idle`/`total` alongside
    /// everything the main loop already needs was one local too many in that frame. Popping
    /// this call's own frame before the loop runs is what buys the slots back.
    function _markContext(
        mapping(address => uint256) storage aycMarked,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry
    ) private returns (MarkContext memory ctx, MarkSnapshot memory snapshot) {
        uint256 total;
        (total, snapshot.values, snapshot.readable) = AycLib.snapshot(registry, aycMarked);
        uint256 idle = usdc.balanceOf(address(this));
        snapshot.backing = idle + total;
        ctx.aU = aU;
        ctx.tU = tU;
        ctx.backing = snapshot.backing;
        // A loss keeps an unreadable venue at its held mark (`AycLib.read`'s own fallback):
        // a failed read is not evidence of a loss, so stage 1 and the Vault claim must not
        // charge one. A gain is the opposite question -- it pays out of `sU`, where claimants
        // can take it -- so it may only draw on backing this pass actually confirmed, never
        // on an unreadable venue's held mark, which could be stale in either direction.
        ctx.gainBacking = _gainBacking(idle, snapshot.values, snapshot.readable);
    }

    /// @dev Split out of `_markContext` for the same reason that is split out of `markYield`.
    function _gainBacking(uint256 idle, uint256[] memory values, bool[] memory readable)
        private
        pure
        returns (uint256 total)
    {
        total = idle;
        for (uint256 i = 0; i < readable.length; i++) {
            if (readable[i]) total += values[i];
        }
    }

    /// @dev The fallen-valuation branch of `markYield`, whole: STAGE 1's slack bound, STAGE 2's
    /// Vault claim in `_vaultClaim`, and STAGE 3's shortfall report. Split out so neither frame
    /// carries the other's locals: the optimizer-off, `viaIR`-off build `forge coverage` compiles
    /// with has 16 reachable slots and the two paths together do not fit in one.
    function _markLoss(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        MarkContext memory ctx
    ) private returns (uint256 newAU, uint256 shortfall) {
        uint256 backing = ctx.backing;
        // `tU` IS IN THE AGGREGATE BECAUSE CANON'S IS. With the purse live the bound is
        // `M_U = A_U + T_U + Sum_i E_U(i)` (Definition 14), collapsing to Proposition 9's
        // three-term form only while `T_U` is zero. Omit it and an accrued fee is a booked dollar
        // nothing counts, so the mark would call a real impairment slack by the purse's balance.
        uint256 booked =
            ctx.aU + ctx.tU + _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: false});
        // STAGE 1. Canon's singleton bound at the fallen valuation: while the backing still covers
        // every booked dollar the loss sat entirely in the slack, so nothing books and the
        // watermark stays where it is.
        if (backing >= booked) return (ctx.aU, 0);

        // STAGE 2, the Vault claim, on canon's residual `M_U - value(AUM)` -- "the portion that
        // would push value(AUM) below M_U".
        uint256 residual = Math.min(booked - backing, ctx.marked - ctx.live);
        (shortfall, newAU) = _vaultClaim(currencies, currencyIds, residual, ctx.aU);

        // STAGE 3 IS NOT THIS FUNCTION'S, AND SAYING SO IS NOT THE SAME AS REFUSING (#180). Past
        // the Vault claim the loss can only be met by realizing vault POSITION equity, which needs
        // the pool managers and the airlock -- neither of which belongs in the impairment ledger.
        // So the shortfall is REPORTED to the caller, which is `MetaVifi`, which owns the raise.
        // What it must not do is throw the ledger absorption away: a revert here unwound every
        // stage above it, which is why the impairment used to sit unbooked across three
        // transactions while the caller went and found the handler.
        //
        // THE WATERMARK ADVANCES BY WHAT WAS ACTUALLY BOOKED, NOT BY THE WHOLE RESIDUAL: `shortfall`
        // is zero when the stages could cover it, so this is the old line generalized rather than a
        // second rule. Advancing it by the residual would credit the books with an absorption that
        // did not happen, and a later recovery would then recognize a gain against dollars nobody
        // wrote down.
        aycMarked[ctx.venue] = ctx.marked - (residual - shortfall);
    }

    /// @dev The risen-valuation branch of `markYield`: the gain split pro rata to the live escrow
    /// and credited to each non-terminated `sU`. Split out for the reason `_markLoss` is.
    function _markGain(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        MarkContext memory ctx
    ) private returns (uint256 y, uint256 newAU) {
        uint256 booked = ctx.aU + _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: false});
        // `booked` still counts every venue, unreadable ones included (`ctx.aU` and the escrow
        // total do not know which venues read this pass), so while any venue is unreadable
        // `gainBacking <= backing <= booked` keeps this at zero -- no gain books until every
        // venue reads again, and the deferred amount stays as slack for that later pass.
        uint256 slack = ctx.gainBacking > booked ? ctx.gainBacking - booked : 0;
        uint256 gain = Math.min(ctx.live - ctx.marked, slack);
        uint256 n = currencyIds.length;
        // E_U totalled first, in its own pass: a split that divided by a running total would
        // apportion each currency against the currencies before it rather than against all
        // of them, and the shares would depend on registration order.
        uint256 eTotal = _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: true});
        if (eTotal == 0) return (0, ctx.aU);

        for (uint256 i = 0; i < n; i++) {
            MetaVifi.Currency storage c = currencies[currencyIds[i]];
            if (c.terminated) continue; // held static awaiting collection (`:848`)
            uint256 share = Math.mulDiv(gain, _escrow(c), eTotal);
            c.sU += share;
            y += share;
        }
        aycMarked[ctx.venue] = ctx.marked + y; // not `live`: the floored remainder stays slack
        newAU = ctx.aU;
    }

    /// @dev STAGE 2's body: `A_U` first and alone until the float is gone, then the three escrow
    /// stages in canon's order, `C_U` last. Split from `markYield` so that frame keeps only its own
    /// locals; `need` and `fromFloat` are this function's, which is the tighter of the two frames.
    function _vaultClaim(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 residual,
        uint256 aU
    ) private returns (uint256 shortfall, uint256 newAU) {
        uint256 need = residual;
        uint256 fromFloat = need < aU ? need : aU;
        newAU = aU - fromFloat;
        need -= fromFloat;
        need -= _absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.HubUsd);
        need -= _absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.AlphaFees);
        need -= _absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.Purse);
        shortfall = need;
    }

    /// @dev The external door onto one stage of the Vault claim, for `MetaVifi.realizeForLoss`.
    /// `markYield` above reaches the same body through the private form, which keeps its three
    /// stage drains as internal jumps rather than three more `DELEGATECALL`s.
    function absorbStage(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 need,
        MetaVifi.VaultStage stage
    ) external returns (uint256 taken) {
        return _absorbStage(currencies, currencyIds, need, stage);
    }

    /// @dev One stage of the Vault claim, spread across every VFE `∝ E_U` (`:429`), returning
    /// what it actually took. The caller drains stages in canon's order and stops at the first
    /// that cannot cover what is left, so a stage is either drained to the unit or is the last
    /// one touched -- which is the whole content of "`C_U` last".
    /// @dev `E_U` IS READ LIVE RATHER THAN FROZEN ACROSS THE WATERFALL, because canon books
    /// `Delta E_U = -y` on every stage: a stage that drained shrank the escrows it drained from,
    /// and the proportions the next stage must use are the ones that hold when it runs. The
    /// denominator is still totalled in its own pass BEFORE this stage books anything -- a split
    /// dividing by a running total would apportion each VFE against the VFEs before it and make
    /// the result depend on registration order, the same trap the positive branch's `eTotal` pass
    /// avoids.
    /// @dev THE SECOND PASS IS NOT A SECOND POLICY, IT IS THE SAME ONE FINISHED. Two things leave
    /// a proportional pass short of what the stage can pay: each share floors, and a VFE whose
    /// bucket holds less than its share cannot carry it. Canon's ORDER is only meaningful if a
    /// stage is exhausted before the next is touched, so the sweep finishes the stage in
    /// registration order out of whatever capacity is left. It moves at most `n - 1` units of
    /// flooring dust plus whatever a capped VFE could not carry, and it does not run at all when
    /// every VFE can pay its share -- which is the case the spread is asserted on.
    /// @dev A TERMINATED VFE IS NOT IN THE `∝ E_U` WEIGHT, AND `M_U` STILL COUNTS IT -- two uses
    /// of the same Sigma that must diverge. The reason is canon's STATICITY: `:848` holds a
    /// terminated entry's rent and user claim "static awaiting collection" and Step 3 (`:864`)
    /// puts that escrow below the whole junior stack, so it is not a share of vault equity for a
    /// mark to apportion across in either direction. The rule, and the prior art that reached it
    /// independently, are recorded once at `_escrowTotal`; the backing bound is the other
    /// question and gets the other sum, also recorded there.
    /// @dev THE HARM IT IS *NOT* PREVENTING, WRITTEN DOWN SO IT IS NOT RE-ASSERTED. An earlier
    /// rationale for this said a stage-2 debit against a terminated entry would take Beta and
    /// Fiat money. It cannot, on two independent counts: `VaultStage` has no Beta rung at all
    /// (see the enum), and the Purse stage's `have` is `CoreLib.headroom(c)` = `S_U - S_R`, which cannot
    /// reach `S_R` -- the user claim's backing -- however large the computed share. The enum and
    /// that cap are what hold the Vault -> Beta -> Fiat ordering; this weight is about staticity.
    /// @dev THE DEBIT LOOP SKIPS A TERMINATED ENTRY, AND THE REASON IS NAMED HERE RATHER THAN
    /// LEFT TO BE REDISCOVERED. A terminated entry's three stage buckets were provably empty right
    /// up until `TerminationLib.claimFiat` (`:108`) added a FOURTH `_burn` call site, gated
    /// `whenTerminated` rather than `notTerminated` like the other three: each claim burns R
    /// against the entry's frozen `P_R` and surfaces `V_R(d_R)` as fresh headroom by design
    /// (`TerminationLib.sol:90-93`). So `S_U == S_R` does NOT hold once a terminated entry has
    /// been claimed against, and `CoreLib.headroom(c)` is non-zero from the first claim onward --
    /// the precondition the old no-skip argument rested on is false, not merely untested.
    /// @dev THE SKIP IS LOAD-BEARING FOR THE WEIGHT, NOT ONLY THE CAP. `_escrowTotal({liveOnly:
    /// true})` already excludes a terminated entry from `eTotal`; without this skip the loop still
    /// visited it, so pass 1's `need * E_U(i) / eTotal` priced its share against a total it is not
    /// part of -- a share nothing proportions. Skipping the entry keeps the weight set and the
    /// debit set in agreement, and keeps the Purse stage off a terminated entry's `sU` entirely,
    /// rather than merely bounded by headroom.
    function _absorbStage(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 need,
        MetaVifi.VaultStage stage
    ) private returns (uint256 taken) {
        uint256 n = currencyIds.length;
        if (need == 0 || n == 0) return 0;
        uint256 eTotal = _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: true});
        if (eTotal == 0) return 0;

        uint256 remaining = need;
        // Pass 1 pays each VFE's proportional share, capped at what that VFE actually holds.
        // Pass 2 sweeps whatever the caps left behind, in registration order. Two passes rather
        // than one because a VFE that cannot cover its share must not silently shrink the
        // stage -- the shortfall belongs to the VFEs that can still pay it, at this stage,
        // before the order moves on.
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 i = 0; i < n && remaining > 0; i++) {
                MetaVifi.Currency storage c = currencies[currencyIds[i]];
                if (c.terminated) continue;
                uint256 have = stage == MetaVifi.VaultStage.HubUsd
                    ? c.hU
                    : stage == MetaVifi.VaultStage.AlphaFees ? c.qU : CoreLib.headroom(c);
                uint256 want = pass == 0 ? Math.mulDiv(need, _escrow(c), eTotal) : remaining;
                if (want > have) want = have;
                if (want > remaining) want = remaining;
                if (stage == MetaVifi.VaultStage.HubUsd) c.hU -= want;
                else if (stage == MetaVifi.VaultStage.AlphaFees) c.qU -= want;
                else c.sU -= want; // C_U is derived, so the purse falls with the supply
                remaining -= want;
            }
        }
        return need - remaining;
    }

    /// @dev The two sides of canon's stage-3 door (`core-maths.md:429`), read together because
    /// they are only meaningful against each other: `residual` is the unbooked impairment
    /// `M_U - value(AUM)` measured at canon's own bound (`:154`), and `vaultClaim` is everything
    /// stages 1 and 2 can still absorb, `A_U + Sum_i (H_U + Q_U + C_U)`. Stage 3 opens exactly
    /// where the first exceeds the second.
    /// @dev IT IS ONE DEFINITION BECAUSE TWO DOORS ASK THE SAME QUESTION. `terminate` (stage 3b)
    /// and `_realizationNeed` (stage 3a) both refuse with `ForcedRealizationNotRequired` on the
    /// same boundary and carry the same two numbers in the payload; written twice, one of them
    /// would eventually measure a different `M_U` from the other and the two doors would disagree
    /// about which side of the ladder the protocol is on.
    /// @dev `markYield` DOES NOT CALL IT, AND THAT IS NOT A DRIFT. The mark already holds the
    /// venue's live valuation in hand -- it is what decided the branch -- so it forms `backing`
    /// from that rather than paying `aycValue()` a second time, and it needs the residual before
    /// it has spent anything. The quantity is the same; the read is not free there.
    /// @dev `residual` CLAMPS AT ZERO RATHER THAN UNDERFLOWING, because the bound is an
    /// inequality and the slack side of it is the ordinary state: `value(AUM) >= M_U` is what
    /// holds whenever there is unrecognized gain, and both callers want "nothing to realize"
    /// there rather than a revert.
    function impairmentResidual(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage aycMarked
    ) external view returns (uint256 residual, uint256 vaultClaim) {
        uint256 backing = usdc.balanceOf(address(this)) + AycLib.value(registry, aycMarked);
        // Same aggregate as `markYield`'s, and it has to be the same or the two would disagree
        // about whether a residual exists at all. `tU` is senior: canon's impairment order is
        // Vault -> Beta -> Fiat and names no purse stage, so the purse raises what the Vault
        // claim must absorb and is never itself absorbed.
        uint256 booked = aU + tU + _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: false});
        residual = booked > backing ? booked - backing : 0;
        vaultClaim = aU + _vaultClaimTotal(currencies, currencyIds);
    }

    /// @dev What the three per-VFE stages of the Vault claim can absorb across the whole
    /// registry, USDC 6 dp -- `Sum_i (H_U + Q_U + C_U)`, the escrow half of canon's
    /// `A_U -> H_U -> Q_U -> C_U` (`core-maths.md:429`). `terminate` adds `aU` to it to get the
    /// whole claim, which is also the number `markYield` reports as `vaultClaim` when it
    /// refuses.
    /// @dev `B_U` IS NOT IN IT AND THAT IS THE SENIORITY, NOT AN OMISSION. Beta is canon's
    /// stage 4 and sits strictly past stage 3's forced realization -- "only past ALL realized
    /// vault equity the residual reaches Beta" (`:429`) -- so a claim that included the rent
    /// would let the door open one stage too late and the vault absorb one stage too little.
    /// @dev IT IS THE CAPACITY, MEASURED, RATHER THAN WHAT A DRAIN WOULD TAKE. `_absorbStage`
    /// spends each bucket to the unit before the next is touched, so the two agree exactly;
    /// this reads the buckets because `terminate` must not run the stages to find out.
    /// @dev IT SKIPS A TERMINATED ENTRY, FOR THE SAME REASON `_absorbStage` DOES (WRITTEN OUT IN
    /// FULL THERE): `terminate` zeroes `H_U` and `Q_U`, but `TerminationLib.claimFiat` surfaces
    /// non-zero headroom on a terminated entry by design, so "contributes zero by construction" no
    /// longer holds past the first claim. Without the skip this total would overstate what
    /// `_absorbStage` can actually drain, and `impairmentResidual`'s `vaultClaim` output (the
    /// capacity `_realizationNeed` and `terminate` refuse stage 3 against, `:396-403`) would be
    /// wrong in the same direction -- an inflated `vaultClaim` can make their shared
    /// `residual <= vaultClaim` guard read "covered" when it is not, which answers
    /// `ForcedRealizationNotRequired` to a loss `_absorbStage` can never actually reach and
    /// permanently blocks the mandatory collateral-driven door (Theorem 2's third door,
    /// `:429`) on an affected VFE.
    /// @dev UNBOUNDED ENUMERATION, exactly `_escrowTotal`'s and `navL()`'s. Recorded there.
    function _vaultClaimTotal(mapping(bytes32 => MetaVifi.Currency) storage currencies, bytes32[] storage currencyIds)
        private
        view
        returns (uint256 total)
    {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            MetaVifi.Currency storage c = currencies[currencyIds[i]];
            if (c.terminated) continue;
            total += c.hU + c.qU + CoreLib.headroom(c);
        }
    }

    /// @dev `Sum_i E_U(i)` over the registry, and `liveOnly` chooses WHICH registry: every
    /// entry, or the live ones alone. Canon's singleton bound
    /// `M_U = A_U + Sum_i E_U(i) <= value(USDC + AYC)` (`core-maths.md:154`) wants the first;
    /// every `∝ E_U` split, in both directions of the mark, wants the second.
    /// @dev THE PARAMETER IS THE DISTINCTION, AND IT IS THE MOST LOAD-BEARING ONE IN THIS FILE.
    /// These were two functions differing by a single `continue`, and the argument for keeping
    /// them apart was that the difference matters too much to hide. It does matter that much --
    /// which is why it is now spelled at each call site by name (`{liveOnly: true}`) instead of
    /// being carried by a prefix on a function name, and why both questions are stated here
    /// where a reader meets them together rather than forty lines apart.
    /// @dev THE TWO QUESTIONS. `M_U` (`:154`) asks whether custody holds the USDC behind every
    /// BOOKED claim, and a terminated VFE's claims are still booked and still owed -- so the
    /// bound must keep counting it, and with `liveOnly = false` it does. The `∝ E_U` split asks
    /// a different question: which VFEs is a mark's `y` apportioned ACROSS. Canon answers it at
    /// `:848` -- past termination the rent and the user claim are "held static awaiting
    /// collection" -- so a terminated entry is not a share of the vault's equity in either
    /// direction. Answering either question with the other's sum breaks it: an impairment would
    /// apportion against escrow it cannot debit, or the bound would stop covering the claims it
    /// exists to cover. ONE SUM WITH TWO SCOPES IS NOT ONE ANSWER TO BOTH -- the flag is what
    /// keeps them apart, and a caller that picks the wrong one is as wrong as it ever was.
    /// @dev STATIC MEANS BOTH DIRECTIONS, AND THE POSITIVE ONE IS NOT AN OVERSIGHT. Canon's P4
    /// lands recognized yield "in the VFE *as headroom*: `E_U' = E_U + y`, `S_U' = S_U + y`,
    /// hence `C_U' = C_U + y`" (`:427`) -- a credit to the CONVERGENCE PURSE, which is what pays
    /// for repricing (Definition 6's subsidy, `:236`). A closed venue has no repricing left to
    /// fund and its Vault share has already collapsed through the hub to the float (`:848`), so
    /// the credit would land on a purse no door can reach: `convertExcessHeadroom` refuses,
    /// `pullFromHub` refuses, and the `C_U` stage below could not spend it back out either. Its
    /// escrow sits in exactly the position `A_U` already sits in -- custody backing a claim,
    /// with no purse of its own to refill -- and canon gives `A_U` no P4 row for the same reason.
    /// @dev AND IT IS NOT A LOCAL JUDGEMENT CALL: `univifi` reached the identical rule
    /// independently and audited it -- "pooled allocation reads the LIVE eligibility set only --
    /// terminated books' escrow and pots are static (Thm 2 Step 3)" (`univifi/AUDIT.md:159`,
    /// LIFECYCLE #79). Canon plus prior art, both directions, one sum.
    /// @dev UNBOUNDED ENUMERATION, exactly `navL()`'s: the registry has no cap, so this grows
    /// with every currency registered. Recorded there rather than restated here.
    function _escrowTotal(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        bool liveOnly
    ) private view returns (uint256 total) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            MetaVifi.Currency storage c = currencies[currencyIds[i]];
            if (liveOnly && c.terminated) continue;
            total += _escrow(c);
        }
    }

    /// @dev Canon's escrow for ONE currency, `E_U = S_U + Q_U + B_U + H_U` (`core-maths.md:147`
    /// -- the identity itself; `:608` is only the proof paragraph that uses it). A named read
    /// rather than a repeated sum because three call sites want it and they must not be able to
    /// disagree: the yield mark's cross-VFE denominator, that mark's per-currency weight, and
    /// `M_U` in the impairment branch below. The two-term `c.sU + c.hU` this replaces was
    /// correct only while `gamma = 0` and was wrong from the moment fees accrued (`00e1ef7`);
    /// having one definition is what stops the next term arriving in some of the places it
    /// belongs.
    function _escrow(MetaVifi.Currency storage c) private view returns (uint256) {
        return c.sU + c.hU + c.qU + c.bU;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The L-book's mark                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The body of `MetaVifi`'s NAV sum, moved here with `_marks` so the core fits under
    /// EIP-170 once the Guarantor doors landed. WAD, unfloored: `MetaVifi.nav()` returns it and
    /// `MetaVifi.navL()` floors it once. The reasoning for every term is on `MetaVifi.navL`,
    /// where a reader meets it. `aU` arrives by value, as in `markYield`.
    function navWad(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        IPoolManager poolManager
    ) external view returns (uint256 total) {
        total = aU * USDC_TO_WAD;
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = currencyIds[i];
            (uint256 position, uint256 parked) = _marks(currencies, poolManager, id);
            MetaVifi.Currency storage c = currencies[id];
            // `c.qU` and NOT `c.bU`: the alpha-share is the LPs' income, the beta-share is the
            // Guarantor's rent and belongs to Proposition 9's separate claimant.
            total += (c.qU + c.hU + CoreLib.headroom(c)) * USDC_TO_WAD + position + parked;
        }
    }

    /// @dev `MetaVifi.navLP(id)`'s body: the position mark alone, floored to 6 dp.
    function navLP(mapping(bytes32 => MetaVifi.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        external
        view
        returns (uint256)
    {
        (uint256 position,) = _marks(currencies, poolManager, id);
        return position / USDC_TO_WAD;
    }

    /// @dev The two WAD marks one registered currency contributes to `navL()`: what its
    /// vpAMM position is worth, and what its parked books are worth.
    /// @dev `D` IS READ ONCE, HERE, and all four marks divide by that one read. Definition
    /// 4 is a linear family over a single denominator; two `dMark(id)` calls would agree
    /// today only because nothing moves between them, which is not a guarantee this
    /// contract states anywhere. Same reasoning puts `rho(id)` in `_rho`: `V_R` is one
    /// function, not two that happen to look alike. The locals carry canon's own symbols,
    /// `_rho` keeping the leading underscore it took on `MetaVifi`, whose `rho` getter it would have
    /// shadowed there. That is also why the parked marks live
    /// in here rather than in `navL()`'s loop body -- computing them out there would take a
    /// second `D`.
    /// @dev The parked marks are taken off the entry's LEDGERS, `c.zF` and `c.zR`, never
    /// off `ft.balanceOf(address(this))`. A balance-fed mark is one donation away from
    /// inflating what `vifiUSDC` reports as its assets, which is the whole reason the
    /// position above is priced out of the PoolManager's accounting too. The cost is that
    /// WHATEVER MOVES EITHER PARKED BOOK MUST MOVE ITS LEDGER, or the mark here goes stale
    /// -- `registerCurrency`, `expansion`, the two depth passages `addDepth`/`removeDepth` and
    /// `terminate` are the five that do today, and the `Currency` struct carries the same
    /// warning at the declaration.
    /// @dev `Z_R` is marked at `rho/D`, NOT at par. A parked redemption token cannot be
    /// exercised on its own -- it needs commensurate fiat at `P_R`, and the pair realizes
    /// par exactly: `V_R(z) + V_F(z*P_R) = z*rho/D + z*P_R/D = z`. Booking `Z_R` at par
    /// would charge the whole dollar to the R leg and then count the fiat leg a second time
    /// through `Z_F`, so a bare mint would raise `navL()` by about twice the dollars it took.
    function _marks(mapping(bytes32 => MetaVifi.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        private
        view
        returns (uint256 position, uint256 parked)
    {
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);
        // Principal only: the vpAMM position cannot accrue LP fees (`CoreLib.reserves` says why).
        (uint256 rtAmt, uint256 ftAmt) = CoreLib.reserves(poolManager, c);
        // === A FULLY-CLAIMED ENTRY CONTRIBUTES ZERO, RATHER THAN TAKING THE REGISTRY DOWN (#187).
        // The senior claim burns R against fiat until both reach zero together, which is the NORMAL
        // terminal state of a collected VFE rather than an edge case. `pR` is `S_F/S_R` and OZ's
        // `mulDiv` panics on a zero denominator, so without this line one emptied currency panics
        // `navL()` for the whole registry -- and `navL()` is what the vifiUSDC strategy reports as
        // its share price.
        //
        // THE ANSWER IS ZERO BY CONSTRUCTION AND NOT BY LUCK. With no R in existence the pool holds
        // none and the parked book is empty, so every numerator below is already zero; what is
        // undefined is only the rate they would have been divided by.
        //
        // THE CHOICE #187 ASKS FOR, RECORDED: the callers stop asking rather than `pR` inventing an
        // answer, and `CoreLib.rr`'s `type(uint256).max` sentinel does NOT transfer here. `rr` gets
        // away with it because its one consumer never divides by it -- `convertExcessHeadroom`
        // compares `S_U` against `RR^max * S_R`, well defined at zero. Every consumer of `pR` does
        // arithmetic with it, and the first settles it: `dMark` is `pR + rho`, so the sentinel
        // OVERFLOWS. It would not avoid the revert, it would turn panic `0x12` into panic `0x11` and
        // move the failure a frame further from its cause. A rate of zero is no better in the other
        // direction: `dMark` would read `rho`, quietly stop equalling the lock, and `liquidCapacity`
        // would return zero where it should have shouted. So the honest answer -- "this currency has
        // no supply to have a ratio of" -- stays, `pR` and `dMark` keep reverting there, and what a
        // settled currency was worth is its own `lockedD`.
        //
        // DO NOT SAVE THESE BYTES. This branch is 121 B and it is the best-value 121 B in the claim
        // path: without it one fully-claimed currency panics `navL()` for the entire registry, and
        // `navL()` is the sum `nav()` projects and vifiUSDC prices every share against -- for every
        // currency at once, permanently. Nor is the
        // neighbouring `dMark(id)` call worth inlining to reuse the supply this line reads: MEASURED
        // at +125 B under viaIR while this lived on `MetaVifi`, because the optimizer shares the
        // getter better than a copy.
        //
        // AND THE MEASUREMENT DOES NOT RETIRE IT, WHICH IS THE PART TO READ BEFORE TOUCHING THIS.
        // Driving a currency to full collection (the Issuer takes its book after the close, then
        // holder and Issuer claim everything they hold,
        // `test_claimFiat_leavesNavLAnsweringOnceTheLastHolderHasCollected`) bottoms out at a few
        // hundred wei of fiat and a few of R left as protocol-held dust (219 and 2 when first
        // measured, on a book that was never seeded), so `pR` still has a denominator and this branch is not entered. That shows the panic
        // is unreachable DOWN THAT PATH; it is not a proof that `S_R` cannot reach zero, and what
        // saves it is arithmetic residue rather than a designed floor. AGENTS.md section 11 admits a
        // guard where a call can plausibly succeed while violating it, and the burden here sits with
        // the blast radius: removing this needs a PROOF that `S_R` cannot reach zero, not the
        // absence of a measurement showing that it can.
        if (c.rt.totalSupply() == 0) return (0, 0);
        uint256 _rho = CoreLib.rho(poolManager, c);
        uint256 D = CoreLib.pR(c) + _rho;
        position = Math.mulDiv(rtAmt, _rho, D) + Math.mulDiv(ftAmt, 1e18, D);
        parked = Math.mulDiv(c.zR, _rho, D) + Math.mulDiv(c.zF, 1e18, D);
    }
}
