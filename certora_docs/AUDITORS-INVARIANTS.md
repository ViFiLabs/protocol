# ViFi auditors' invariants (plain English, for formal verification)

Shown: the glossary, and for each invariant its statement, where it applies, exceptions and tolerances, enforcement, caveat and, for the research ones, why it takes research, then the additions, the updates and the note on what stays out.

Left out: the introduction, the Source and Status lines of every invariant (they point into the audit team's workspace), the Status column of the additions table, and the audit team's closing sections «Contradictions / open questions» and «Coverage».

How to read the FV marks: [README.md](./README.md#how-to-read-the-invariant-documents).

Source citations: the files and lines that the enforcement lines cite are the auditors' own and refer to the audited commit; on the fixed code a cited line may sit elsewhere.

## Glossary of symbols

| Symbol | Meaning |
|---|---|
| core | `MetaVifi`, the one contract that holds every currency's books and the USDC |
| VFE | Virtual Fiat Environment: one currency (e.g. NGN) inside the core |
| FT | fiat token: the user-held 18-decimal token that tracks one unit of the fiat |
| RT | redemption token: an 18-decimal token, each a $1 claim on escrow. Only the core and the vpAMM hold it |
| rwaFiat | the Issuer's real fiat token (e.g. cNGN), the second leg of the ssAMM |
| `sU` | escrow: USDC booked behind a currency's tokens (per currency) |
| headroom | `sU` minus the RT supply in dollars: escrow that no RT claims. Owned by the vault |
| `hU` | hub: vault float that the Allocator placed in one currency (per currency) |
| `qU` | vault fee book: the vault's alpha share of the VARQ fee `gamma` (per currency) |
| `bU` | rent book: the Guarantors' beta share of `gamma` (per currency) |
| weight | `sU` + `hU` + `qU` + `bU` of one currency, the pro-rata key for loss stages and gains |
| `xR` / `yF` | RT and FT in the vpAMM hook's reserve ledger (`xR` is a stored book, `yF` is read from the ledger) |
| `zR` / `zF` | parked RT / parked FT: tokens the core holds outside the pool (per currency) |
| `wF` | circulating FT: FT supply minus `yF` minus `zF` |
| `aU` | vault float: vault USDC lent to the core (global). It includes `aResU` |
| `aResU` | reserved float: the part of `aU` held for vifiUSDC redeemers whose shares already burned (global) |
| `tU` | manager purse: fees booked to the vault manager (global). Senior; never absorbs a loss |
| booked | `aU` + `tU` + every currency's weight (terminated ones included): what the core's books owe |
| backing | idle USDC in the core plus the value of every AYC venue: what the core really holds |
| residual | booked minus backing, floored at 0: the unbooked loss |
| vaultClaim | free float (`aU` − `aResU`) plus each live currency's `hU`, `qU` and headroom: what a loss may take from the vault first |
| `oR` | oracle rate: the accepted official fiat-per-USD rate from `OracleGate` |
| `pR` | protocol rate: FT supply divided by RT supply |
| `rho` | vpAMM spot price, FT per RT, read from the hook's `priceReserves` |
| `D` (termination) | `pR` + `rho`, the full exit rate in FT per dollar; locked at termination as `lockedD` |
| `lambda` | funding rate, `pR` / `oR`. Above 1, an expansion mints extra RT paid from headroom |
| `gamma` | VARQ fee rate (0 in every shipped currency config) |
| `rrMax` | reserve-ratio cap (1.5): escrow above `rrMax` × RT supply may move back to the hub |
| theta | ssAMM rwaFiat reserve divided by circulating FT; below `thetaMin` for `grace` seconds a currency can be terminated |
| `aycMarked` | per-venue watermark: the venue value the books already count |
| ssAMM `D` | the StableSwap invariant, the ssAMM's total value measure |
| navL / NAV | the core's net asset value for the vault (`MetaVifi.navL` / `nav`), read by `VifiUSDC.liveNav` |
| `pE` / obligation | the epoch price set at `fulfillEpoch`, and the fixed USDC a priced epoch owes its redeemers |
| HWM | `highWaterMark`, the highest vifiUSDC share price a performance fee was charged on |

AUDIT_READINESS §9 numbers the protocol's own invariants I1 to I10 (I9 and I10 are retired). They are cited as
"§9 I<n>". The design-doc structural invariants listed at the end of §9 are cited as "§9 design list".

---

## CORE: ledger, token location, headroom

### Baseline

#### INV-CORE-1: Escrow buckets
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Every dollar a currency (VFE) answers for sits in exactly one booked bucket: escrow `sU`, hub `hU`,
  vault fee book `qU` or rent book `bU`. No dollar is counted twice or missing.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** none stated. Rounding between 6-decimal USDC and 18-decimal WAD is floored in the
  protocol's favour.
- **Enforcement:** none found at runtime. `ViFiLens` sums the buckets (read-only); `test/BackingBound.sol` sums them.
- **Caveat:** the buckets are books, not cash: past the vault's claim they stay full while less USDC backs them (known #184).



#### INV-CORE-2: Fiat supply is fully accounted
FV: [◐](../certora/specs/tokens/SplitLeg/SplitLeg_properties.spec#L309-L322) [◐](../certora/specs/tokens/SplitLeg/SplitLeg_properties.spec#L283-L293) [◐](../certora/specs/tokens/SplitLeg/SplitLeg_properties.spec#L295-L305) (proved for its last sentence: only the core mints or burns FT and RT)
- **Statement:** All FT (fiat token) is in one of three places: the vpAMM reserves (`yF`), the core's parked book
  (`zF`), or circulation (`wF`). Circulating FT is derived from `ft.totalSupply()`, so no FT circulates unaccounted.
  Only the core can mint or burn FT and RT.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** FT sent to the core by a donor is unowned surplus above `zF`.
- **Enforcement:** by construction (`wF` is derived: `CoreLib.sol:193`, `TerminationLib.sol:206`); mint and burn are
  `onlyMetaVifi` (`src/tokens/SplitLeg.sol:22-31`, `FT.sol:15`, `RT.sol:15`).
- **Caveat:** FT donated to the core is counted as circulating `wF` (the split is by definition), not kept outside it; donated FT therefore feeds theta, `residualDepth` and the termination `userClaim`.



#### INV-CORE-3: RT location (no user holds RT)
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The RT (redemption token) supply always equals the RT in the vpAMM's reserve ledger (`xR`) plus the
  core's parked RT (`zR`). No user or outside address holds RT.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** the check compares two core books, not token balances, so it only catches a missed
  ledger write (`CoreLib.sol:167-169`). `xR` is a stored number, and the hook's RT ledger equals it exactly (`test/RLocationInvariant.t.sol`). RT is a plain ERC-20 with no transfer lock; location holds because no path delivers RT outside
  the core and the vpAMM refuses outside swaps and liquidity.
- **Enforcement:** `CoreLib.assertLocations` (`CoreLib.sol:170-173`, reverts `RLocationInvariantViolated`), run at
  expansion (`MetaVifi.sol:636`), contraction (`:656`), addDepth (`:758`), registerCurrency (`:907`), sweepssAMM
  (`:1045`), end of `_removeDepth` (`AirlockLib.sol:322`) and twice in `terminate` (`TerminationLib.sol:231,253`).
  vpAMM gate: `vpAMMHook.sol:77,88,99`.



#### INV-CORE-4: Parked FT is held (FLocation)
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The core's FT balance is always at least its parked FT (`zF`).
- **Where it applies:** per currency.
- **Exceptions / tolerances:** inequality only, so donated FT is allowed. The check does not run in `addLiquidity`,
  `removeLiquidity` or `claimBook`. (Corrected 2026-11-20: `addLiquidity` approves the hook for exactly `ftAmount`,
  `GuarantorLib.sol:49`, and the hook takes the requested amounts in full, `ssAMMHook.sol:183-184`; it does not approve
  the core's whole FT balance.)
- **Enforcement:** `CoreLib.sol:174-175` (`FLocationInvariantViolated`), same call sites as INV-CORE-3.



#### INV-CORE-5: Headroom is never negative
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** For every live currency, escrow (`sU`) is at least the RT supply in dollars, so headroom (escrow no
  RT claims) is zero or more. Put another way: the USD booked behind a currency never falls below its RT supply.
- **Where it applies:** per live currency. For a terminated currency the difference is the holders' claim and is not
  headroom.
- **Exceptions / tolerances:** the RT supply is floored to 6 decimals, so headroom can include under one USDC unit
  that backs RT. The check is lazy: it reverts only when headroom is read, not after each operation. Mid-callback
  in a direct `expansion`/`contraction` call the books can read below zero (Informational).
- **Enforcement:** `CoreLib.headroom` (`CoreLib.sol:56-60`, reverts `HeadroomNegative`), read from `lambda`,
  `fundedR`, loss stage 4, `_vaultClaimTotal` and `navWad`; also `ViFiLens.sol:142`. No post-operation assert.
- **Caveat:** none beyond the stated lazy check and mid-callback dip; this also settles O2 of `varq-roundtrip-lambda-below-par-shortfall` for the sequences run.



#### INV-CORE-6: Coverage
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no rule decided on the fixed code)
- **Statement:** (corrected 2026-11-20) Every RT is backed by at least $1 of the currency's escrow: `sU` ≥ RT supply in
  dollars, which is INV-CORE-5. The two are equal only when headroom (`sU` − RT supply) is 0. The protocol's wording,
  "a currency's RT supply equals the value of everything that backs it", is not an invariant: against escrow it is
  false whenever headroom is above 0, against FT supply ÷ `pR` (protocol rate) it is true by definition, and against
  real USDC it fails past the vault's claim (INV-VAULT-1).
- **Where it applies:** per currency.
- **Exceptions / tolerances:** the protocol says it follows from INV-CORE-2 and INV-CORE-3. Research shows the books
  can keep a full `sU` while less USDC backs it after a loss past the vault's claim (waterfall §1b.5).
- **Enforcement:** none found.



#### INV-CORE-8: The payer's token arrives in full (UnderPaid)
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** After an expansion or contraction asks its caller for payment, the core's balance of the paid token
  has risen by at least what is owed.
- **Where it applies:** per swap.
- **Exceptions / tolerances:** it is a balance difference, so any token that arrives during the callback counts.
  `putFloat` is `nonReentrant`, so the vault cannot be that source.
- **Enforcement:** `VARQLib.sol:138-143`.



#### INV-CORE-9: No protocol door acts on half-finished state
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** While an expansion or contraction is in progress (including inside the caller's `varqCallback`),
  and while a hostile rwaFiat token runs code during a transfer, no protocol function that moves value can be
  re-entered or act on the half-written books. A direct call to `expansion`/`contraction` by any lock holder prices
  exactly as the VARQ hook path does.
- **Where it applies:** whole protocol, per transaction.
- **Exceptions / tolerances:** views without a reentrancy guard (`navL`, `maxDraw`, `deployableFloat`, `theta`,
  `liquidCapacity`) read half-updated books; `syncTheta` and several governance setters carry no guard; a theta dip
  read mid-callback is the separate issue #34. The team's reentrancy review is unmerged (§8, issue #56).
- **Enforcement:** `ReentrancyGuardTransient` on money doors; `inLock` (`MetaVifi.sol:437-445`); keeper opens a fresh
  v4 lock per operation; vpAMM sender check (`vpAMMHook.sol:77`).

#### INV-CORE-11: The oracle cannot move the ledger; no rwaFiat in the core's USD books
FV: - (not implemented yet)
- **Statement:** A change in the oracle rate (`oR`) changes only the price of future mints and OTC fills; it never
  rewrites an existing book. No rwaFiat amount enters the core's USD books.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** none stated.
- **Enforcement:** none found as a check; by construction the core never holds rwaFiat at rest
  (`hostile-rwafiat-mid-lock-reentry` result), except rwaFiat donated to it, which stays stuck and is never booked
  (tome follow-the-money §4).
- **Caveat:** an rwaFiat quantity, theta (ssAMM rwaFiat ÷ circulating FT), decides when termination runs (`TerminationLib.sol:153-158`), and termination rewrites the currency's books. No rwaFiat amount is booked.



#### INV-CORE-14: A currency is admitted once and its bindings never change
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Each currency id is registered at most once. After admission its FT (fiat token), RT (redemption
  token), three pool keys (VARQ, vpAMM, ssAMM), rate source, rwaFiat (the Issuer's real fiat token), Issuer, fee rate
  `gamma` and genesis settings never change. A re-registration would orphan the first pools and list the id twice,
  so `navL` would count it twice.
- **Where it applies:** per currency, for its whole life.
- **Exceptions / tolerances:** the code's own "Open:" note says a re-entrant `registerCurrency` at the same id would
  pass `CurrencyExists` (`MetaVifi.sol:880-883`). This is unreachable: re-entry needs factory →
  keeper → `poolManager.unlock`, which v4 refuses inside the running unlock (`VifiKeeper.sol:161-167,400-401`), and no
  external call before the store can start it (fresh first-party tokens with no hooks; the vpAMM hook's
  `_beforeAddLiquidity` is `view`). Only a governance `setKeeper` to a hostile contract (trusted) remains.
- **Enforcement:** `CurrencyExists` (`MetaVifi.sol:842`); `checkKeys` (`MetaVifi.sol:852`); one store
  (`MetaVifi.sol:899-900`); bindings written only by the factory before registration (`ViFiFactory.sol:191-204`).



#### INV-CORE-16: Pass-through contracts hold no tokens between transactions
FV: [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L198-L219) (proved for the vault alone: no call changes its USDC balance, a claim to the vault itself refused; the VARQ hook in scenes outside this edition, the keeper and the others not in this row)
- **Statement:** `VifiUSDC` (no USDC), `VifiKeeper` (no FT, rwaFiat or USDC), `VARQHook`, `vpAMMHook` and
  `ViFiFactory` end every call with the balance they started with. Only the core, the adapters (venue tokens) and the
  PoolManager (pool and ssAMM claims) hold protocol value.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** tokens donated straight to one of these are stuck; nothing counts, sweeps or prices them.
- **Enforcement:** by construction: vault deposit in = `putFloat` out (`VifiUSDC.sol:610-612`,
  `MetaVifi.sol:660-663`); `drawFloat` delivered = paid on (`MetaVifi.sol:686-687`, `VifiUSDC.sol:521-526`); keeper
  Guarantor legs go caller → core (`VifiKeeper.sol:223-232`); VARQ hook pays the core and settles output straight to
  the PoolManager (`VARQHook.sol:98-101,150-152`).
- **Caveat:** anyone can call `expansion` / `contraction` directly in their own lock with `recipient` set to one of these contracts, leaving the output there (self-inflicted, like a donation).



#### INV-CORE-17: The fee books pay out only through their named exits
FV: [◐](../certora/specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_legs_run.spec#L42-L54) (proved for neither fee book rising outside the swap, registration, mark, loss and termination doors)
- **Statement:** `qU` (the vault's `alpha` share of the VARQ fee `gamma`) only rises by a fee share and only falls
  through loss stage 3 or at termination (to the float `aU`); it never pays out while the currency is live. `bU` (the
  Guarantors' share) only rises by a fee share and only falls through `claimRent`.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** both are 0 in every shipped config (`gamma` = 0) and at genesis.
- **Enforcement:** by construction; the only writers in `src/`: `qU` at `MetaVifi.sol:893,1115`, `VARQLib.sol:317`,
  `OtcLib.sol:180,276`, `WaterfallLib.sol:245`, `TerminationLib.sol:247`; `bU` at `MetaVifi.sol:894,1116`,
  `VARQLib.sol:318`, `OtcLib.sol:181,277`, `TerminationLib.sol:41`.



### From our research

#### INV-CORE-7: User flows never change the gap between books and holdings
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** An expansion, contraction, `claimFiat`, `claimRent`, `registerCurrency`, `pushToHub` or
  `pullFromHub` books exactly the USDC that enters or leaves the core (or moves dollars between booked buckets). So
  the gap between booked (what the books owe) and backing (what the core holds) is unchanged by user flows. Only a
  venue value move, a donation or overpayment, or the loss/gain waterfall changes it. Booked claims never exceed what
  the core holds because of a user action, and a donor never gets more booked than it gave.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** venue withdrawal friction is the one cost a user flow pushes onto someone else; it is
  booked against the free float. An overpayment raises backing only.
- **Enforcement:** `VARQLib._collect` balance check (`VARQLib.sol:138-143`, `UnderPaid`); Issuer stake check
  (`VifiKeeper.sol:371`, `IssuerStakeShort`); `_bookFriction` (`MetaVifi.sol:1188-1192`).
- **Why it takes research:** booked (what the books owe) and backing (what the core holds) are two different numbers, and the waterfall reads their gap as gain or loss. Only a donation study showed that a user flow keeps the gap fixed while a direct donation can widen it, and by how much.

#### INV-CORE-10: A live currency never has zero RT supply
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no rule decided on the fixed code)
- **Statement:** A live currency always has a non-zero RT supply, so the protocol rate `pR` (FT supply ÷ RT supply),
  `lambda` and `liquidCapacity` never divide by zero.
- **Where it applies:** per live currency (its failure would brick `_raise` and termination for all currencies).
- **Exceptions / tolerances:** a pull of the pool's reserves leaves dust in the hook's ledger (one wei at the least in the measured cases).
- **Enforcement:** none found except the NAV marks guard (`WaterfallLib.sol:366-367`); unreachability is by dust.
- **Why it takes research:** `pR`, `lambda` and `liquidCapacity` all divide by the RT supply, and nothing asserts it is non-zero. Only the termination dust analysis (vpAMM dust RT stays after the pull) shows why a live currency never reaches 0.

#### INV-CORE-12: The reserved float always sits inside the float
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The reserved float `aResU` (USDC held back for vifiUSDC redeemers whose shares already burned) is
  never larger than the vault float `aU` (USDC the vault lent the core). Every door that lowers `aU` takes only from
  the unreserved part, and every door that raises `aResU` takes only from that same part. This is load-bearing: the
  core computes `aU` − `aResU` with checked arithmetic, so if `aResU` ever exceeded `aU`, `maxDraw`, `navL`/`nav`,
  `markYield`, `realizeForLoss` and termination's final mark would all revert.
- **Where it applies:** core-wide, between core and vault.
- **Exceptions / tolerances:** none. A `drawFloat` larger than the reservation releases `min(amount, aResU)`, so the
  gap never goes negative.
- **Enforcement:** by construction, no assert: `reserveFloat` and `accrueManagerFee` are capped at the unreserved
  float (`MetaVifi.sol:691-698,712-716,1248-1251`); `drawFloat` releases with a min and charges friction only up to
  the free float (`MetaVifi.sol:676-684`); `_bookFriction` reverts past it (`MetaVifi.sol:1188-1192`); `pushToHub` and
  genesis use `deployableFloat` (`AirlockLib.sol:186-197`, `MetaVifi.sol:861-870`); the loss stages absorb only
  `aU` − `aResU` (`MetaVifi.sol:1272-1279`). The reverting subtractions are `MetaVifi.sol:1262,1274`.
- **Caveat:** the bound holds on the books, but the reservation is not always payable: `maxDraw` = `aU` − residual can fall below `aResU` once a loss passes the vault's claim (issue 39).
- **Why it takes research:** nowhere is it stated as a rule. It is load-bearing only because five views subtract `aU` − `aResU` with checked arithmetic, which the tomes found by tracing every door that moves either bucket.

#### INV-CORE-13: One currency's actions never spend another currency's dollars
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** All currencies' USDC sits in one core balance, but a door called for one currency only debits that
  currency's buckets: escrow `sU` (USDC behind its tokens), hub `hU` (vault dollars committed to it), fee book `qU`,
  rent book `bU`. A pull, claim or headroom spend is capped by the calling currency's own bucket.
- **Where it applies:** whole protocol, between currencies.
- **Exceptions / tolerances:** loss stages, the `_raise` hub write-down and gains spread across live currencies by
  design, touching only vault-owned buckets (INV-WATERFALL-5, INV-WATERFALL-6). A payout may physically use dollars
  booked to another currency (one balance; no book changes). Past the vault's claim the missing USDC falls on
  whoever is paid first, in any currency (known #184).
- **Enforcement:** `pullFromHub` and `deployHubToHeadroom` capped by the currency's hub (`AirlockLib.sol:199-214`);
  `claimFiat` by its `sU` (`TerminationLib.sol:60`); the headroom spend by its `sU` − RT supply (`CoreLib.sol:56-60`);
  `claimRent` by its `bU` (`TerminationLib.sol:41`). No per-currency balance check.
- **Caveat:** payout friction from `_makeDeliverable` lands on the shared vault float `aU` (`MetaVifi.sol:650`); vault-owned, but not named in the exceptions.
- **Why it takes research:** every currency's USDC sits in one ERC-20 balance and no per-currency balance check exists. Isolation holds only because each door caps itself by its own bucket, which follow-the-money §5.1 found by listing every payout.

#### INV-CORE-15: `convertExcessHeadroom` moves only escrow above the reserve-ratio cap
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_excess.spec#L33-L51) (proved for one conversion keeping the escrow its cap retains) (violated: [issue #31](../certora/VIFI-FV.md#issue-audit-31))
- **Statement:** The permissionless `convertExcessHeadroom` moves escrow `sU` to the hub only above `rrMax` (the
  reserve-ratio cap, at least 1) × the RT supply in dollars, and only that excess. It never moves escrow that backs RT,
  nor headroom (escrow no RT claims) that is still under the cap once the transaction ends.
- **Where it applies:** per live currency.
- **Exceptions / tolerances:** the amount kept rounds up.
- **Enforcement:** keeps `ceil(rrMax × RT supply)`, else `HeadroomWithinCap` (`AirlockLib.sol:219-227`); constructor
  rejects `rrMax` < 1 (`MetaVifi.sol:472`); `notTerminated`, no pause gate (`MetaVifi.sol:800`). The cap is measured
  against the live RT supply.
- **Why it takes research:** the cap reads the live RT supply, so a contraction then a conversion then an expansion moves headroom still under the cap. This needs the cross-door sequence; one call looks safe.

#### INV-CORE-18: The core mints only to itself and burns only its own tokens
FV: [◐](../certora/specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_legs_run.spec#L26-L40) (proved for the core's own mints and burns outside the swap, registration, mark, loss and termination doors)
- **Statement:** Every FT and RT mint sends the tokens to the core, and every burn takes the core's own tokens. The
  one exception is `claimFiat`, which burns the caller's own FT. No path mints or burns for an address a user picks.
- **Where it applies:** per currency, every FT/RT mint and burn.
- **Exceptions / tolerances:** `SplitLeg.burn` needs no allowance, so this rests only on the core's call sites.
- **Enforcement:** mints to `address(this)` at `MetaVifi.sol:873-874` (genesis) and `:1169-1170` (`_mintLegs`);
  `CoreLib.burn` burns from `address(this)` (`CoreLib.sol:152-155`), called at `VARQLib.sol:269,302`,
  `AirlockLib.sol:319`, `TerminationLib.sol:227,239`; `claimFiat` burns from `msg.sender` (`TerminationLib.sol:57,65`).
  No other `.mint(` / `.burn(` in `src/`.
- **Why it takes research:** `SplitLeg.burn` needs no allowance, so the token itself does not stop the core burning anyone's tokens. Safety rests only on every call site, found by grepping each mint and burn (idea I7).

---

## VFE: pricing of expansion and contraction

### Baseline

#### INV-VFE-1: Contraction never reprices
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** An exit (contraction) burns FT and RT in exactly the ratio `pR` (FT supply ÷ RT supply), so it does
  not change `pR` for the holders who stay.
- **Where it applies:** per currency, per exit (also `removeDepth` and the termination exercise).
- **Exceptions / tolerances:** every exercise floors the burned FT, which nudges `pR` up by dust (+0.003 WAD-wei of
  `pR` per 10M USDC of volume). A stale-oracle mint at `lambda` = 1 mints at `oR` and does move `pR` (by design).
- **Enforcement:** by construction in `VARQLib.sol:265-269,288-293`, `AirlockLib.sol:309`, `TerminationLib.sol:221`.

#### INV-VFE-2: No naked burn of parked RT
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Parked RT (`zR`) is never burned without its matching FT and escrow movement.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** termination cancels the leftover parked books by burning `zR` and `zF` with no escrow
  movement (`TerminationLib.sol:235-239`); see Contradictions.
- **Enforcement:** none found as a check.



#### INV-VFE-4: The expansion subsidy is capped at headroom
FV: [◐](../certora/specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_steps_dust_headroom.spec#L8-L18) (proved for its second sentence's dust bar: no subsidy on headroom at or below it; not stated: a stale oracle, which no longer sets the funding rate)
- **Statement:** When `lambda` (`pR` ÷ `oR`) is above 1, the RT an expansion mints above $1 per dollar is paid from
  headroom and never exceeds it. `lambda` is forced to 1 (no subsidy) when the oracle is stale, or, when `lambda` would be above
  1, when headroom is at or below 1e-9 of the RT supply (`CoreLib.sol:74`; below 1 the throttle still applies on dust
  headroom).
- **Where it applies:** per currency, per expansion and per `addDepth`.
- **Exceptions / tolerances:** `addDepth` spends headroom at `lambda` > 1 by design.
- **Enforcement:** `VARQMath.fundedR` (`VARQMath.sol:27-31`); `CoreLib.lambda` (`CoreLib.sol:65-78`); `CoreLib.fundedR`
  (`CoreLib.sol:80-84`).

#### INV-VFE-11: One RT redeems exactly one escrow dollar, so exits never lower headroom
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Every exercise (contraction exact-in and exact-out, `removeDepth`, the termination unwind) takes
  exactly $1 of escrow `sU` per RT burned, floored to USDC's 6 decimals. A contraction's fee comes out of that dollar
  and goes to `qU` and `bU`. An OTC reverse fill pays from the hub `hU` and never touches `sU`. So no exit or depth
  removal lowers headroom (`sU` − RT supply in dollars), and each RT pays $1 and no more.
- **Where it applies:** per currency, per exit and depth removal.
- **Exceptions / tolerances:** the exact-in floor can raise headroom by under one raw USDC unit per exit. `claimFiat`
  pays at `lockedD` (termination rate), not per RT.
- **Enforcement:** exact-in `redeemed = optR / 1e12`, `sU -= redeemed` (`VARQLib.sol:256,259,315`); exact-out
  (`VARQLib.sol:288-290`); `removeDepth` (`AirlockLib.sol:315-318`); termination (`TerminationLib.sol:221-226`); OTC
  reverse `hU -= gross`, no `sU` write (`OtcLib.sol:273-275`).

#### INV-VFE-12: The VARQ fee is fixed, capped, rounded up and fully booked
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** `gamma` (fee rate) is set once at admission, is at most `i_maxGamma` (itself at most 5%), and never
  changes. Every expansion, contraction and OTC fill charges it on the gross, rounded up, and net + fee = gross
  exactly. The `alpha` share goes to `qU` (rounded down), the rest to `bU`; with no live Guarantor share the whole fee
  goes to `qU`, so no rent is credited that nobody can claim.
- **Where it applies:** per currency, per fee event.
- **Exceptions / tolerances:** `gamma` is 0 in every shipped config.
- **Enforcement:** only write `ViFiFactory.sol:204`; bounds `ViFiFactory.sol:81,141,168`; rounding
  `MetaVifi.sol:1112`, `VARQLib.sol:257`, `VARQMath.sol:17-18`, `OtcLib.sol:174,269`; split `CoreLib.splitFee`
  (`CoreLib.sol:110-120`).



### From our research

#### INV-VFE-3: No profitable entry-then-exit round trip
FV: - (not covered: Issues: [#1](https://github.com/Cyfrin/audit-2026-10-vifi/issues/1) [#2](../certora/VIFI-FV.md#issue-audit-2))
- **Statement:** No sequence of entry (VARQ expansion, OTC forward desk, ssAMM) and exit (VARQ contraction, OTC
  reverse desk, ssAMM, `claimFiat`) returns more USDC than it put in, net of fees. Entry gives about `oR` +
  `lambda`·`rho` FT per dollar (oracle rate plus the funding-rate-scaled vpAMM premium); exit takes `pR` + `rho` FT
  per dollar (protocol rate plus vpAMM premium).
- **Where it applies:** per currency, per transaction or bundle.
- **Exceptions / tolerances:** the only built-in protection is the fee `gamma`, which is 0 in every shipped config.
- **Enforcement:** none found.
- **Why it takes research:** entry prices at `oR` (oracle rate) and exit at `pR` (protocol rate); the two only differ after a devaluation or a stale print. The loss shows only when both doors and the ssAMM are combined.

#### INV-VFE-5: A VARQ swapper's premium is protected
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no rule decided on the fixed code)
- **Statement:** A VARQ swapper receives the vpAMM-filled part of its FT (the premium, up to about 4.7% of trade value
  at launch) without a third party capturing it by trading just before and after it.
- **Where it applies:** per swap.
- **Exceptions / tolerances:** the round trip costs the attacker 1 wei at `gamma` = 0.
- **Enforcement:** none found (`VARQHook.sol:139-148` ignores the price limit).
- **Why it takes research:** the premium is filled from the vpAMM and `gamma` (fee rate) is 0 in every shipped config, so a sandwich around a VARQ swap costs 1 wei. This needs the shipped config, not the code alone.

#### INV-VFE-6: Every holder can exit by contraction
FV: - (not covered: no clean rule yet)
- **Statement:** Every FT holder can exit through `contraction` at any size up to its holding, in any reachable
  state, and the exit never reverts for a rounding reason the caller cannot see or avoid. This holds under any fee a
  third party can set on the vpAMM pool.
- **Where it applies:** per currency, per holder.
- **Exceptions / tolerances:** known venue-side reverts (`VenueCannotPay`, `FrictionExceedsFloat`; Morpho
  `maxWithdraw` = 0, §8).
- **Enforcement:** `VARQLib.sol:268` (`ExerciseShortfall`) is the revert, not a guarantee.
- **Why it takes research:** the revert happened only at a tick-bitmap word crossing in `ExitMath.optimalR`, or once a third party switched on a v4 protocol fee, both on the v4 pool the hook replaced. The hook's swaps have no tick words, and a v4 protocol fee changes nothing on it.

#### INV-VFE-7: Exact-out expansion delivers what it promises
FV: - (not covered: its rules are of contracts this edition does not publish)
- **Statement:** A caller can always get exactly the FT it asks for through an exact-out expansion, at any reachable
  state, without a rounding revert it cannot see or avoid.
- **Where it applies:** per swap.
- **Exceptions / tolerances:** sizing rounds against the swapper and adds one raw USDC unit of padding.
- **Enforcement:** `VARQLib.sol:45,356` (padding).
- **Why it takes research:** it holds only thanks to the one-unit padding; the word-crossing sweep (600 sizes, on the v4 pool the hook replaced) shows the slack was about `oR` × 1e12 FT wei. A v4 protocol fee changes nothing on the hook.

#### INV-VFE-8: Mints use a fresh market rate
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/oracle/OracleGate/OracleGate_properties_band_cap.spec#L12-L33) (violated: [issue #5](../certora/VIFI-FV.md#issue-audit-5))
- **Statement:** FT is minted at a rate close to the market. When the oracle goes stale, minting does not keep issuing
  FT at a frozen rate that lets a trader take the currency's escrow or the Guarantors' rwaFiat.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** on a stale rate the OTC desk stops (`OtcLib.sol:120,147,218,244`) but expansion keeps
  minting the FT leg at the stored `oR` (`MetaVifi.sol:1160-1162`), with `lambda` = 1.
- **Enforcement:** none found for the mint leg.
- **Why it takes research:** on a stale rate the OTC desk stops but expansion keeps minting at the stored `oR` with `lambda` = 1. It only matters combined with the oracle's stall behaviour (issue 5).

#### INV-VFE-9: During a devaluation, no permissionless action lowers the protocol rate
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** While `oR` (oracle rate) is above `pR` (protocol rate, FT supply ÷ RT supply), no action an
  unprivileged caller can take lowers `pR`. Every mint raises `pR` toward `oR`: expansion and `addDepth` mint FT and
  RT at the ratio `oR`²/`pR`, which is above `pR` (and at `oR` FT per RT when the oracle is stale and `lambda`, the
  funding rate `pR` ÷ `oR`, is forced to 1). Every exercise burns FT and RT at the current ratio and leaves `pR`
  unchanged, apart from rounding dust. So the stale part of the gap between `oR` and `pR` only shrinks while the
  currency is live.
- **Where it applies:** per live currency, per transaction.
- **Exceptions / tolerances:** (corrected 2026-11-20) exercises burn a floored FT amount and park any
  rounded-up surplus in `zF` (`VARQLib.sol:266,292,296,302`), so the `pR` the code reads (`CoreLib.pR`, floored) never
  falls. The exact FT/RT ratio can dip by sub-1e6-wei rounding on a stale-oracle mint (`lambda` forced to 1). The
  terminating transaction itself can lower `pR` (the cancel burns FT alone, `TerminationLib.sol:239`), harmless because
  `lockedD` is read before it; after termination `claimFiat` burns FT only (`TerminationLib.sol:65`). A new `oR` print
  can widen the gap from the oracle side, and expansions lower `rho`, which lowers the exit mark `pR` + `rho`; neither
  moves `pR`.
- **Enforcement:** by construction, not by a check: `_mintLegs` (`MetaVifi.sol:1156-1170`), `addDepth`
  (`MetaVifi.sol:748`), contraction burns (`VARQLib.sol:269,302`), `removeDepth` (`AirlockLib.sol:319`), the
  `_raise` exercise (`TerminationLib.sol:221-227`); OTC fills do not mint (`MetaVifi.sol:614`).
- **Caveat:** the exact FT/RT ratio (not the floored `pR` the code reads) can dip by sub-1e6-wei rounding on a stale-oracle mint (103,187 of 200,000 random cases; floored `pR` fell in 0); the terminating transaction can lower `pR`. `removeDepth` is reachable without a role through `keeper.realizeForLoss` → `_raise`.
- **Why it takes research:** it comes from the ssAMM-vector analysis of issue 1: every door that moves `pR` was listed, and the rounding was checked (floored burns nudge `pR` up). It bounds how bad a stale `pR` can get.

#### INV-VFE-10: A devaluation's catch-up gain is paid once
FV: - (not implemented yet)
- **Statement:** (corrected 2026-11-20) After a devaluation, value is conserved through the catch-up: the vault's `navL`
  change, the Guarantors' value change and the arbitrageurs' profit sum to about 0, so no gain is paid twice. Who bears
  it depends on the path. When governance closes the gap with `addDepth`, the vault gains what the Guarantors lose. When
  arbitrageurs close it (round trips, or an ssAMM exit at the stale `pR` first), they take more than that catch-up gain,
  so the vault ends negative (issue #1's extraction), and the Guarantors' loss is path-dependent: worse when an
  attacker exits through the ssAMM (Guarantor pool) first, because the path ends at a higher `rho`.
- **Where it applies:** per currency, per devaluation event.
- **Exceptions / tolerances:** rounding and fees. The size of the designed transfer can be avoided through `addDepth`
  (the vault keeps it instead).
- **Enforcement:** none (it follows from the pricing of expansion and contraction).
- **Why it takes research:** it is an economic property from our model of issue 1 (who pays and who gains across attacker, expanders, vault and Guarantors), not a code property. No agent derives it from reading code.

---

## WATERFALL: losses and gains

### Baseline

#### INV-WATERFALL-1: Loss seniority (vault first, then FT holders; Guarantors never absorb)
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A booked venue loss is taken in order from the vault's own capital: the free float (`aU` −
  `aResU`), then hubs (`hU`), then vault fee books (`qU`), then headroom. The RT-backed part of escrow (`sU`, the
  dollar behind each RT that FT holders own) takes none of a loss that fits inside the vault's claim (vaultClaim).
  The protocol states seniority as "Vault, then Beta (Guarantors), then Fiat (FT holders)", but no code path writes a
  loss to the Guarantors: their rent book `bU` is senior to the vault and never absorbs (INV-WATERFALL-3; tome
  waterfall §0, §1b.5). In code the order is the vault, then (past the vault's claim) FT holders through `claimFiat`.
- **Where it applies:** whole protocol, live currencies only.
- **Exceptions / tolerances:** a loss larger than the vault's claim is not booked against anyone; it becomes a
  `_raise` shortfall, then possible forced termination, and the excess then falls on whoever exits last (team's
  unbuilt stages 4 and 5, known issue #184).
- **Enforcement:** `WaterfallLib._vaultClaim` (`WaterfallLib.sol:186-200`); `_absorbStage` caps stage 4 at
  `CoreLib.headroom` and skips terminated currencies (`WaterfallLib.sol:219-251`).

### From our research

#### INV-WATERFALL-2: Reserved float and manager purse are never written down
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_reserved_float_draw.spec#L10-L21) (violated: [issue #39](../certora/VIFI-FV.md#issue-audit-39))
- **Statement:** The reserved float (`aResU`, owed to vifiUSDC redeemers whose shares already burned) and the manager
  purse (`tU`) are protected claims. A loss never reduces them, and they rank ahead of the vault's first-loss
  capital. A loss the protocol cannot absorb must not land on priced redeemers while FT holders, Guarantors and the
  manager are paid in full.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** venue friction on a vault claim (≤ 10 raw USDC units, issue #333).
- **Enforcement:** `protectedClaims = tU + reserved` (`MetaVifi.sol:1263,1275`); only the unreserved float absorbs
  (`MetaVifi.sol:1272-1281`). `maxDraw` (`MetaVifi.sol:1213-1217`) subtracts the whole residual from `aU`.
- **Why it takes research:** `maxDraw` withholds a loss past the protocol's absorbing capacity from the reserved float, so priced redeemers freeze while others are paid. This shows only past the vault's claim.

#### INV-WATERFALL-3: The rent book never absorbs a loss
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The Guarantors' rent book (`bU`) never absorbs a loss, though it counts in the pro-rata weight that
  splits loss stages and gains.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** past the vault's claim the excess is a shortfall against `bU` and `tU` as well,
  because neither takes a stage (waterfall §1b.5).
- **Enforcement:** by construction: `_absorbStage` only touches `hU`, `qU` and headroom (`WaterfallLib.sol:236-246`).
- **Why it takes research:** `bU` (rent book) is in the pro-rata weight that splits losses yet never absorbs one (idea I17). Easy to assume the opposite from the weight formula.

#### INV-WATERFALL-4: A gain is capped by real backing
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A venue gain is booked only up to what backing really covers (gainBacking, which is idle USDC plus
  only the venues that answered this pass, minus booked) and only up to the venue's own rise above its watermark. A
  silent venue cannot fund a gain, and a donor cannot get more booked than it donated.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** the floored remainder stays unrecognized.
- **Enforcement:** `WaterfallLib._markGain` (`WaterfallLib.sol:165-166`); `_gainBacking` (`:114`).
- **Why it takes research:** `gainBacking` counts only venues that answered this pass. The donation study (idea I1) bounded what a donor can get booked.

#### INV-WATERFALL-5: A gain goes to the capital that earned it
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_no_live.spec#L9-L28) (violated: [issue #17](../certora/VIFI-FV.md#issue-audit-17))
- **Statement:** A venue gain is credited to the currencies (and the vault) whose backing earned it. A trader cannot
  steer another currency's share of a gain by inflating its own escrow weight just before a mark. Yield earned while
  no currency is live is not lost to the vault's price.
- **Where it applies:** whole protocol, between currencies.
- **Exceptions / tolerances:** gains go only to live currencies' escrow `sU` (headroom), never to the float or a
  terminated currency, by design.
- **Enforcement:** none found; the split is by live weight (`WaterfallLib.sol:173-179`).
- **Why it takes research:** gains split by live escrow weight read at the mark, so yield earned with no live currency is lost (issue 17), and a flash-inflated weight could steer the split (open).

#### INV-WATERFALL-6: A loss write-down split cannot move value to an outside party
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The split of a loss write-down between currencies, and the `_raise` hub write-down, change only
  vault-owned buckets. No FT holder, OTC seller or Guarantor bears a realization write-down, and steering the split
  (for example with a permissionless `convertExcessHeadroom` before the mark) moves no value to the caller.
- **Where it applies:** whole protocol, between currencies.
- **Exceptions / tolerances:** the split follows live escrow weight by design (`WaterfallLib.sol:213-218`).
- **Enforcement:** `_absorbStage` (`WaterfallLib.sol:219-251`).
- **Why it takes research:** `_raise` sells depth by liquid capacity but writes hubs down by escrow weight (idea I18). Proving that only vault-owned buckets move needed a two-currency PoC.

#### INV-WATERFALL-7: Watermarks follow real venue value
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L13-L26) [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L13-L20) (violated: Issues: [#32](../certora/VIFI-FV.md#issue-audit-32) [#37](../certora/VIFI-FV.md#issue-audit-37) [#42](../certora/VIFI-FV.md#issue-audit-42) · Known issues: [#376](../certora/VIFI-FV.md#issue-376))
- **Statement:** A venue's watermark (`aycMarked`, the value already booked) moves by exactly what is booked, so a
  recovery is not counted twice and a real loss is not hidden. A silent venue is valued at its last trusted reading,
  and the order venues are listed in does not decide whether a loss or recovery is booked.
- **Where it applies:** per venue / whole protocol.
- **Exceptions / tolerances:** one mark books the net across venues that move in opposite directions (by design).
- **Enforcement:** none found as a check.
- **Why it takes research:** a silent venue is held at its watermark, and losses are marked in registry order. Both hide or misplace value only in multi-venue states.

#### INV-WATERFALL-8: Loss realization always completes
FV: - (not covered: [issue #30](../certora/VIFI-FV.md#issue-audit-30))
- **Statement:** `markYield`, `realizeForLoss` and the `_raise` escalation never revert as a whole because one
  currency's depth sale comes up a few wei short, and they never brick on a reachable state.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** `ForcedRealizationNotRequired` reverts the mark by design when the vault's claim covers
  the residual (`MetaVifi.sol:923`).
- **Enforcement:** none found; `_removeDepth` reverts `ParkedFiatShortfall` (`AirlockLib.sol:312`) with no try/catch.
- **Why it takes research:** the `_raise` depth sale can come up a few wei short because `CoreLib.rho` over-reads the price (issue 30), which reverts the whole pass. This needs the precision bug plus full capacity.

#### INV-WATERFALL-9: Recovery after a loss restores value
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks.spec#L8-L23) (violated: [issue #32](../certora/VIFI-FV.md#issue-audit-32))
- **Statement:** After a loss and an equal recovery, vault NAV returns to where it was. A redeemer priced at a NAV that
  includes the recovered value can draw it, within a bounded time.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** the recovery lands in currency headroom, not the float, so redemptions wait for
  `convertExcessHeadroom` and an Allocator `pullFromHub` (a liquidity delay, by design).
- **Enforcement:** none found.
- **Why it takes research:** after a loss, recovered float can sit in headroom. Only the loss-then-recovery example (idea I16) showed it is a delay, not a loss.

---

## VAULT: vifiUSDC

### Baseline

#### INV-VAULT-1: Vault backing (I7)
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L13-L26) [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L13-L20) (violated: [known issue #376](../certora/VIFI-FV.md#issue-376))
- **Statement:** The USD the vault answers for never exceeds the value of its USDC and AYC venue positions.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** runtime ruling open (issue #184).
- **Enforcement:** none found at runtime (tests only: `Ayc.t.sol`, `Impairment.t.sol`); appears only as the
  residual / `maxDraw` logic.


#### INV-VAULT-2: Vault door access
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Of the five vault-only core doors, only `putFloat` (USDC in) and `drawFloat` (USDC out) move tokens.
  `reserveFloat`, `releaseFloat` and `accrueManagerFee` only change ledger buckets (`aResU`, `aU`, `tU`). vifiUSDC
  redeems from the float `aU` only.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** none.
- **Enforcement:** `onlyVault` doors at `MetaVifi.sol:659-722`; `drawFloat` bounded by `maxDraw` (`MetaVifi.sol:674`).



#### INV-VAULT-3: Share operations are price-invariant
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A deposit, mint, epoch pricing (`fulfillEpoch`) or claim does not change the share price for the
  holders who are not part of it. No one can move the price a share is bought or redeemed at by trading in the same
  transaction.
- **Where it applies:** per vault operation.
- **Exceptions / tolerances:** NAV reads the vpAMM spot price (known caveat, §8; known issues #372 and #330). Fees
  are floored (up to 1 raw unit). At zero supply a first deposit during an organic `rho` spike can lose (operational
  note).
- **Enforcement:** `_markBeforePricing` (`VifiUSDC.sol:578-582`) marks yield first; conversions divide by unrounded
  `liveNav` (`VifiUSDC.sol:434-456`).

#### INV-VAULT-4: NAV is never cached
FV: [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_total_assets_net.spec#L16-L28) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_convert_to_shares_net.spec#L16-L31) (proved for the share conversion and the total assets, priced from the core's NAV as the call reads it; the other operations not stated)
- **Statement:** The vault prices every operation from a fresh core NAV read, never from a stored value.
- **Where it applies:** per vault operation.
- **Exceptions / tolerances:** `sharePrice()`, `totalAssets()` and previews leave out fees accrued since the last
  state change (views only).
- **Enforcement:** `VifiUSDC.liveNav` reads `ICustodian.nav()` every call (`VifiUSDC.sol:681-689`).
- **Caveat:** "every operation" is too broad: redeem / withdraw pay at the epoch's stored `obligation / sharesRequested` (by design), and the performance fee compares against a stored high-water mark.



#### INV-VAULT-6: Reservation and obligation books agree
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The core's reserved float (`aResU`) equals what open priced epochs still hold reserved, and the
  vault's `outstandingObligation` equals what priced epochs still owe. Every priced redeemer can draw what its epoch
  owes.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** friction ≤ 10 raw units per claim; a short epoch closes only on dust.
- **Enforcement:** `reserveFloat` / `releaseFloat` (`MetaVifi.sol:712-722`); vault-side `_deliver` and `fulfillEpoch`.

#### INV-VAULT-7: Partial-claim rounding stays bounded
FV: [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_withdraw_bound.spec#L16-L30) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_redeem_bound.spec#L16-L29) (proved for the limits never passing what the next claim accepts; not covered: a withdrawal at the limit can revert)
- **Statement:** Across partial claims on a partly funded epoch, the total delivered never exceeds what was paid in,
  nothing claimable is stranded at full funding, `withdraw(maxWithdraw)` never reverts, and the rounding loss is at
  most 1 raw unit per claim (returned to the float).
- **Where it applies:** per vault request.
- **Exceptions / tolerances:** friction up to 10 raw units per claim (accepted issue #333).
- **Enforcement:** `ClaimFrictionTooHigh` (`VifiUSDC.sol:525`); `_claimable` (`VifiUSDC.sol:554-564`).

#### INV-VAULT-16: Share prices are set only on a marked book with no frozen venue
FV: [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L65-L76) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L365-L375) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L401-L411) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L445-L455) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_fixed_view.spec#L37-L47) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_fixed_view.spec#L49-L59) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_fixed_view.spec#L61-L71) (proved for a deposit, a mint or a pricing asking the keeper for exactly one mark, and refused while a silent venue is frozen or a loss above the dust awaits its mark)
- **Statement:** No vifiUSDC price (deposit, mint, or an epoch's redemption price `pE` fixed at `fulfillEpoch`) is set
  while the core reports an unbooked loss (`residual`, booked minus backing, above 0) or while a silent venue is in its
  freeze window. Each runs a fresh `markYield` first, so a venue gain is booked before the price is struck.
- **Where it applies:** every `deposit`, `mint` and `fulfillEpoch`; claims on an already-priced epoch stay open.
- **Exceptions / tolerances:** the freeze lasts `freezeWindow` (7 days in config); after it a silent venue counts at
  its watermark `aycMarked`. `requestRedeem` is not gated.
- **Enforcement:** `_requireNotFrozen` (`VifiUSDC.sol:358-361`); `_markBeforePricing` (`Vault__LossNotMarked`, then
  `keeper.markYield`, `VifiUSDC.sol:578-582`), called from `_prepareDeposit` (`:567-573`) and `fulfillEpoch`
  (`:236-246`).
- **Caveat:** `freezeWindow` = 0 is allowed at listing (no lower bound, `AycLib.sol:51`), so such a venue is never frozen and prices at its watermark at once; a frozen venue with watermark 0 does not gate (`held != 0`).



#### INV-VAULT-17: Redemption epochs are priced and funded strictly in order
FV: [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L252-L267) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L65-L78) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L95-L98) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L105-L108) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_epoch_cursors.spec#L67-L85) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L144-L159) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L253-L257) (proved for pricing and funding only the settlement epoch, every earlier epoch priced and none later, and settlement passing an epoch only once it is fully funded or fully claimed; pro rata within an epoch only as a bound no claim passes)
- **Statement:** Only the oldest not-fully-funded epoch (`settlementEpoch`) can be priced or funded, so at most one
  priced epoch is ever partly funded. Cash goes first-come across epochs and pro rata within one.
- **Where it applies:** the vault's epoch queue.
- **Exceptions / tolerances:** `_closeEpoch` advances once every queued share is claimed or discharged as dust, even if
  `paid` < `obligation` (dust closure).
- **Enforcement:** `fulfillEpoch` prices only `settlementEpoch`, `AlreadyFulfilled` (`VifiUSDC.sol:240-243`); `_fund`
  advances only when `paid == obligation` (`:499-500`); `_closeEpoch` (`:633-640`).

### From our research

#### INV-VAULT-5: A priced epoch's obligation is fixed and paid in full
FV: [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L29-L40) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L42-L54) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L56-L69) (proved for a priced epoch keeping its price and obligation through every door; not covered: «paid in full» ([known issue #333](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#4-bugs-already-fixed-before-the-audit-commit)))
- **Statement:** Once an epoch is priced, its redeemers' USDC obligation never changes. A later loss can delay
  payment but never lowers the amount (IVifiUSDC NatSpec "the price never changes").
- **Where it applies:** per vault request (epoch).
- **Exceptions / tolerances:** venue friction up to 10 raw USDC units per claim (issue #333,
  `VifiUSDC.sol:525`). A subsidy can spend headroom that backs a priced epoch; redeemers bear only what holders bear.
- **Enforcement:** obligation written once in `fulfillEpoch` (`VifiUSDC.sol:256-263`).
- **Why it takes research:** the obligation is fixed in USDC, but what backs it (spendable headroom) is not. The hypotheses showed a later loss only delays payment.

#### INV-VAULT-8: Redeemers are paid before the manager
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L8-L22) (violated: [issue #39](../certora/VIFI-FV.md#issue-audit-39))
- **Statement:** Redeemers whose shares have burned are paid before the manager. No fee booking delays or reduces the
  funding of the settlement epoch (the oldest priced epoch not yet fully funded).
- **Where it applies:** per vault request / between core and vault.
- **Exceptions / tolerances:** none stated.
- **Enforcement:** `_settleFees` funds the epoch first (`VifiUSDC.sol:413-419`); `accrueManagerFee` capped at the
  unreserved float (`MetaVifi.sol:691-698`).
- **Why it takes research:** manager-fee accrual and epoch funding draw on the same free float. Ordering only shows across the fee and settlement doors (open).

#### INV-VAULT-9: Redeemers of one epoch share its cash pro rata
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Redeemers of one priced epoch share its cash pro rata, whatever order they claim in.
- **Where it applies:** per vault request (epoch).
- **Exceptions / tolerances:** none stated.
- **Enforcement:** `_claimable` (`VifiUSDC.sol:554-564`).
- **Why it takes research:** a silent venue during a priced epoch can make claim order matter (open).

#### INV-VAULT-10: New deposits never fund a deficit
FV: [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_price_gate.spec#L22-L34) [◐](../certora/specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_price_gate.spec#L36-L48) (proved for a deposit refused while its own mark leaves the NAV short; not covered: a spot NAV a swap lifts)
- **Statement:** While the vault owes priced redeemers and pending fees more than its NAV, deposits are refused, so new
  money never pays someone else's shortfall.
- **Where it applies:** per deposit.
- **Exceptions / tolerances:** none stated.
- **Enforcement:** `_priceDefined` (`VifiUSDC.sol:596-599`), called by `_checkDeposit` (`:584-590`).
- **Why it takes research:** the deposit gate reads spot NAV, so a swap-lifted `rho` passes it.

#### INV-VAULT-11: Performance fee only on a lasting gain
FV: [<img src="../certora/assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16">](../certora/specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_perf_fee_switch_mark.spec#L18-L31) (fixed: [issue #16](../certora/VIFI-FV.md#issue-audit-16))
- **Statement:** The manager's performance fee is charged only on a lasting gain in holders' equity, above a
  high-water mark (HWM) that tracks the real share price and is never lowered.
- **Where it applies:** whole vault.
- **Exceptions / tolerances:** standard HWM behaviour: a fee charged on headroom that later reverses is kept.
- **Enforcement:** `_accrueTimeFees` (`VifiUSDC.sol:374-409`); zero-supply seed (`VifiUSDC.sol:601-608`).
- **Why it takes research:** the first deposit seeds the high-water mark (HWM) from spot NAV and nothing resets it.

#### INV-VAULT-12: A gifted request cannot block a controller's claims
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A request someone else places at the head of a controller's queue cannot permanently block that
  controller's claims.
- **Where it applies:** per controller.
- **Exceptions / tolerances:** oldest-first claiming is documented; clearing a gift takes one ordinary claim.
- **Enforcement:** `clearDust` (`VifiUSDC.sol:285-294`).
- **Why it takes research:** anyone can place a request at the head of a controller's queue (ERC-7540 style), which looks like a block until traced.

#### INV-VAULT-13: Freed float is not redeployed while an epoch is short
FV: - (not implemented yet)
- **Statement:** While the settlement epoch is underfunded, the core's free float does not shrink except to fund it.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** the Allocator (`pushToHub`) and genesis can still use free float; redeemers are only
  delayed, and anyone can call `fund()` first.
- **Enforcement:** none found as a hard rule.
- **Why it takes research:** freed float can be redeployed while the settlement epoch is short. Held only because the obligation is fixed.

#### INV-VAULT-14: Value after all currencies terminate still reaches the vault
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_no_live.spec#L9-L28) (violated: [issue #17](../certora/VIFI-FV.md#issue-audit-17))
- **Statement:** After every currency terminates, value the core still holds (venue yield, recovered venue value,
  released escrow) reaches vifiUSDC redeemers and holders, and the vault can still price deposits and claims.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** none stated.
- **Enforcement:** none found (gains book only to live currencies, `WaterfallLib.sol:173-179`).
- **Why it takes research:** with every currency terminated, the gain branch has no live currency to credit (issue 17), so later venue value may never reach the vault (open).

#### INV-VAULT-15: Genesis does not dilute the vault
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Admitting a currency lowers the vault's NAV by at most 1 unit, and leaves the new currency in a state
  a clean genesis would produce.
- **Where it applies:** per currency admission.
- **Exceptions / tolerances:** 1 wei tolerance; a zero-time theta breach record during the Issuer callback window
  changes no outcome.
- **Enforcement:** `VifiKeeper.sol:336-342` (`GenesisDilutesVault`, `GENESIS_NAV_TOLERANCE = 1` at `:105`).
- **Why it takes research:** genesis runs a Permit2 callback mid-admission. The PoC measured navL moving by exactly −1 wei.

#### INV-VAULT-18: Vault NAV and the holders' claim split each currency's escrow
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Per live currency, vault NAV counts `hU` + `qU` + `sU` − `wF` / `D`, where `wF` is circulating FT
  and `D` = `pR` + `rho` (`pR` protocol rate, FT supply ÷ RT supply; `rho` vpAMM spot price, FT per RT). Headroom at
  $1 plus every core-held FT and RT valued at `D` adds to exactly that. Termination uses the same split with `D` frozen
  as `lockedD`, so at an unchanged `D` the vault's take (`qU` + `hU` + release) equals the NAV the currency contributed
  just before: termination moves no value between vault and holders beyond what a move in `D` does.
- **Where it applies:** per live currency, and at termination.
- **Exceptions / tolerances:** each mark floors; `userClaim` rounds up for holders; pool legs read live reserves while
  `xR` (vpAMM RT) is a stored book (about 1 wei). `bU`, `tU` and terminated currencies are not counted; a currency with
  zero RT supply marks at 0.
- **Enforcement:** by construction in `WaterfallLib.navWad` / `_marks` (`WaterfallLib.sol:318-337,360-371`) and
  `TerminationLib.terminate` (`:243-249`). No check.
- **Why it takes research:** an algebraic identity derived in the vifiusdc-vault tome. It explains why spot `rho` moves NAV and why termination at an unchanged `D` (exit mark) moves no value.

---

## OTC: the OTC desk

### Baseline

#### INV-OTC-1: An OTC fill keeps the FT supply
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** An OTC forward or reverse fill moves FT between the parked book and the user but never mints or burns
  FT.
- **Where it applies:** per fill.
- **Exceptions / tolerances:** trivially true; parked-FT backing is left to the caller's `assertLocations`.
- **Enforcement:** `OtcLib._assertSupplyUnchanged` (`OtcLib.sol:185,280,297-299`).



#### INV-OTC-3: OTC fills stay inside their funding
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A forward fill never sells more FT than the parked book holds above its floor; a reverse fill never
  pays more USDC than the currency's hub (`hU`). The desk stops when the oracle rate is stale.
- **Where it applies:** per fill.
- **Exceptions / tolerances:** the permissionless `convertExcessHeadroom` can raise `hU` and so the reverse cap.
- **Enforcement:** `OtcLib.sol:151-156` (forward cap from `zF`), `OtcLib.sol:249-250` (reverse cap `p` × `hU`),
  stale checks `OtcLib.sol:120,147,218,244`.



### From our research

#### INV-OTC-2: The desk never beats the protocol's own pricing
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_print.spec#L8-L27) (violated: Issues: [#3](https://github.com/Cyfrin/audit-2026-10-vifi/issues/3) [#7](https://github.com/Cyfrin/audit-2026-10-vifi/issues/7) · Known issues: [#375](../certora/VIFI-FV.md#issue-375))
- **Statement:** The OTC desk never sells FT for less, or buys FT for more, than the VARQ path would. A forward fill
  opens only when its price `p` (`oR` plus the premium limit) is above `pR`, a reverse fill only when `p` is below
  `pR`, so only one side is open at a time. No trader can buy from the desk and redeem (or mint and sell to the desk)
  for a profit, and a trader cannot fill on both sides of its own oracle print.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** the desk is off until an Allocator sets a premium; it stops on a stale rate.
- **Enforcement:** `OtcLib.sol:149` (forward needs `p > pR`), `OtcLib.sol:246` (reverse needs `p < pR`).
- **Why it takes research:** the desk opens on `p` versus `pR`, not versus the VARQ path's real prices, which differ by `rho`. This shows only by comparing desk and pool rates.

#### INV-OTC-4: A swapper routed to the desk never gets a worse rate than the VARQ path
FV: - (not covered: no clean rule yet)
- **Statement:** The desk runs before the pool and a VARQ swapper cannot skip it, so a forward fill must never give
  fewer FT per dollar than the VARQ path: `p` (`oR` plus the premium limit) must be at least about `oR` +
  `lambda`·`rho` (`lambda` = `pR` ÷ `oR`, the funding rate).
- **Where it applies:** per currency, per expansion.
- **Exceptions / tolerances:** a reverse fill pays 1/`p` per FT with `p` < `pR`, always better for the seller than the
  pool's 1/(`pR` + `rho`); its protocol-side harm is INV-OTC-2.
- **Enforcement:** none found; the forward desk opens on `p > pR` only (`OtcLib.sol:149`) and never compares with the
  pool.
- **Why it takes research:** the desk runs before the pool and a swapper cannot skip it, and its opening rule compares `p` with `pR`, not with what the VARQ path really pays (`oR` + `lambda`·`rho`). The loss to the swapper only shows by pricing both paths side by side.

---

## GUAR: ssAMM and Guarantors

### Baseline

#### INV-GUAR-1: ssAMM reserves belong to Guarantor shares (I8)
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The ssAMM's reserves are owned by the Guarantors' shares, active and pending together. A new deposit
  is priced against the whole share supply, a withdrawal pays a pro-rata slice of both reserves, and a deposit plus
  exit can never take value from the remaining Guarantors.
- **Where it applies:** per currency (one ssAMM per currency).
- **Exceptions / tolerances:** the first 1,000 shares are locked (`SSAMM_MINIMUM_LIQUIDITY`). `sweep` pays only value
  above the reserve ledger while shares remain, and resets the reserves once only the locked row is left.
- **Enforcement:** by construction in `ssAMMHook._getAmountIn` (`ssAMMHook.sol:186-205`), `_getAmountOut`
  (`:381-396`), `sweep` (`:442-466`).

#### INV-GUAR-2: A swap never shrinks the StableSwap invariant
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** (corrected 2026-11-20) After every ssAMM swap the invariant D (the pool's total value measure) falls by at
  most a few wei (at most 3 wei observed). Output rounds down and input rounds up, and the solver adds up to 3 wei to
  restore D, or reverts.
- **Where it applies:** per swap.
- **Exceptions / tolerances:** `ssAMMMath.d` is not symmetric in its two arguments (two floored `mulDiv`s in a
  fixed order, `ssAMMMath.sol:34-35`). The hook prices D as d(rIn, rOut) (`ssAMMHook.sol:586`) but checks an exact-out
  swap as d(out leg, in leg) (`:601,620`), so a strict "D never shrinks" is false by 1–3 wei. The repo's own tests
  tolerate 2 wei (`test/ssAMMInvariant.t.sol:63`, at A = 100). No economic impact.
- **Enforcement:** `_solveReserve` (`ssAMMHook.sol:613-623`, `InvariantNotRestored`).



#### INV-GUAR-6: Rent is paid per share at each fee event, capped by what was collected
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Rent accrues per share at each fee event (a late joiner earns nothing retroactively), and
  `claimRent` never pays more than the rent book (`bU`) holds, so a rounding gap never pays out another Guarantor's
  rent. Rent stays claimable after termination.
- **Where it applies:** per currency, per Guarantor.
- **Exceptions / tolerances:** zero in every shipped config (`gamma` = 0). `claimRent` is pause-gated.
- **Enforcement:** `TerminationLib.sol:33-44` (cap at `bU`); `MetaVifi.sol:994`.

#### INV-GUAR-7: Guarantor withdrawals respect the commitment lock
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A Guarantor can withdraw only after requesting removal and waiting the commitment lock (tau, at
  least 1 day). Only after termination can a Guarantor take its whole pro-rata book at once (`claimBook`).
- **Where it applies:** per Guarantor.
- **Exceptions / tolerances:** withdrawals run during a pause by design ("a pause cannot stop a wind-down").
- **Enforcement:** `ssAMMHook.sol:354` (`CommitmentLocked`); factory minimum (`ViFiFactory.sol:173-176`);
  `claimBook` only on a terminated currency (`GuarantorLib.sol:115`, `NotTerminated`).
- **Caveat:** the lock is a one-time delay from the request, not a notice window: an unlocked pending position never expires, so a Guarantor can keep an exit armed and withdraw instantly at any later time (giving up rent), and pending reserves still count toward theta.



#### INV-GUAR-9: The ssAMM hook's claims cover its reserve ledger, and it prices only on that ledger
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** For each token, the ERC-6909 claims the ssAMM hook holds in the PoolManager are at least its
  internal ledger (`reserve0` / `reserve1`). Swaps, deposits and withdrawals price only on the ledger, so a donation
  cannot move the curve; value above the ledger leaves only through `sweep`.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** assumes a fee-free, non-rebasing rwaFiat (AUDIT_READINESS §7, not enforced). A
  fee-on-transfer deposit reverts at settlement; a negative rebase would underflow `_sweepLeg` and leave payouts short.
- **Enforcement:** swap reads and writes only the ledger (`ssAMMHook.sol:538-550`); deposit credits it (`:204`);
  `_sweepLeg` pays balance − ledger with checked arithmetic (`:457-466`).

#### INV-GUAR-10: Only a Guarantor can move its own shares
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Shares are not transferable. Only the owner can add, request removal of, remove, or `claimBook` (take
  its pro-rata book after termination), and each payout goes to the owner. The keeper always names its own caller as
  owner (genesis names the Issuer). Nobody can add or remove ssAMM liquidity directly through the PoolManager.
- **Where it applies:** per Guarantor.
- **Exceptions / tolerances:** `sweepssAMM` is permissionless but pays only value no share owns (INV-GUAR-9).
- **Enforcement:** hook liquidity doors are core-only (`ssAMMHook.sol:296-298,309,323,349,410,443`); core doors
  `onlyKeeper` (`MetaVifi.sol:999-1046`); keeper passes `msg.sender` (`VifiKeeper.sol:231,238,250,259`); owner from
  the salt (`GuarantorLib.sol:137-138`); direct v4 liquidity reverts `LiquidityOnlyViaHook`
  (`lib/uniswap-hooks/src/base/BaseCustomAccounting.sol:331-347`).



#### INV-GUAR-11: Rent is paid only to the Guarantor who earned it
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Anyone may call `claimRent` for any holder, but the USDC always goes to the named holder, sized by
  that holder's own shares, and the hook resets the holder's debt in the same call, so rent is never paid twice.
- **Where it applies:** per currency, per Guarantor.
- **Exceptions / tolerances:** every call books venue friction against the free float (griefing surface, core-ledger
  lead 14); paused by `whenNotPaused`; zero while `gamma` = 0.
- **Enforcement:** `settleRent(holder)` is core-only and resets `rentDebtOf[holder]` (`ssAMMHook.sol:253-264`);
  payout to `holder` (`MetaVifi.sol:994-998`); capped at `bU` (`TerminationLib.sol:33-44`).



### From our research

#### INV-GUAR-3: The ssAMM stays usable
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Swaps and Guarantor deposits stay possible in every reachable reserve state, and exits always work.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** past about 7× the FT reserve, deposits and FT-in swaps revert `DidNotConverge`
  (fail-closed); one rebalancing swap restores them.
- **Enforcement:** none found as a check.
- **Why it takes research:** StableSwap solvers can fail to converge at extreme reserves. Held after testing skewed states.

#### INV-GUAR-4: The admitted curve is the one the Issuer signed
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/ViFiFactory/ViFiFactory_create_currency_ngn_point.spec#L18-L25) (violated: [issue #43](../certora/VIFI-FV.md#issue-audit-43))
- **Statement:** The ssAMM's amplification equals the amplification in the Issuer-signed parameters (`p.ssammA`), and
  stays inside the solver's domain.
- **Where it applies:** per currency admission.
- **Exceptions / tolerances:** none.
- **Enforcement:** none found (`p.ssammA` is never compared with the hook's `amplification`).
- **Why it takes research:** the factory takes the amplification from a parameter the Issuer did not sign. It needs the signed-parameter flow.

#### INV-GUAR-5: Guarantors' rwaFiat is not drained at a mispriced rate
FV: [<img src="../certora/assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16">](../certora/specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec#L9-L22) (fixed: [issue #8](../certora/VIFI-FV.md#issue-audit-8))
- **Statement:** FT holders cannot sell FT into the Guarantors' rwaFiat at about par when that FT was minted below its
  value (headroom subsidy, stale oracle, OTC desk) or after the currency's termination rate is locked.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** the ssAMM charges no fee and reads no rate, pause or termination flag by design (team
  issue 378 for swaps during a pause).
- **Enforcement:** none found (`ssAMMHook._getUnspecifiedAmount`, `ssAMMHook.sol:538-555`).
- **Why it takes research:** the ssAMM trades near 1:1 with no termination or rate check, so FT minted cheaply (subsidy, stale rate, desk) or after the lock drains the Guarantors.

#### INV-GUAR-8: Currency admission cannot be blocked by an outsider
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound_opener.spec#L19-L52) (violated: [known issue #277](../certora/VIFI-FV.md#issue-277))
- **Statement:** Once the Curator and the Issuer agree a currency, an outsider cannot block its admission.
- **Where it applies:** per currency admission.
- **Exceptions / tolerances:** none.
- **Enforcement:** vpAMM init gate (`vpAMMHook.sol:64-65`); the ssAMM hook init is open while unbound.
- **Why it takes research:** v4 lets anyone initialize the hook's pool key first, a front-run on admission (known #277).

---

## ORACLE: OracleZk and OracleGate

### Baseline

#### INV-ORACLE-1: Each accepted print stays inside the band
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/oracle/OracleGate/OracleGate_properties_band_cap.spec#L12-L33) (violated: [issue #5](../certora/VIFI-FV.md#issue-audit-5))
- **Statement:** An accepted oracle rate (`oR`) differs from the previously accepted rate by at most `bandBps`, and a
  genuine source move can always be adopted eventually.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** the band is capped at 25% (`OracleGateStorage.sol:15`), so a real step above it is
  never adopted and the rate goes stale.
- **Enforcement:** `OracleGate.sol:95-99`.

#### INV-ORACLE-2: Total movement per window stays inside the move budget
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/oracle/OracleGate/OracleGate_properties_budget_retune.spec#L14-L28) (violated: Issues: [#18](../certora/VIFI-FV.md#issue-audit-18) [#19](../certora/VIFI-FV.md#issue-audit-19))
- **Statement:** The sum of accepted moves inside one window (`tauM`) never exceeds `moveBudgetBps`, and the budget
  settings never block an unchanged or in-band genuine print.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** windows are fixed, so up to twice the budget can pass across a window boundary (by
  design).
- **Enforcement:** `OracleGate.sol:100-104`; window roll `:208-214`; guard ranges `OracleGateStorage.sol:53-66`.

#### INV-ORACLE-3: Prints are ordered, judged once and not replayable
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/oracle/OracleZk/OracleZk_properties_claim_epoch.spec#L22-L35) (violated: Issues: [#11](../certora/VIFI-FV.md#issue-audit-11) [#25](../certora/VIFI-FV.md#issue-audit-25) [#27](../certora/VIFI-FV.md#issue-audit-27))
- **Statement:** Each stored print has a signed timestamp strictly newer than the last stored one and not in the
  future; one print is judged once by the gate. Only the newest genuine observation becomes the accepted rate, so no
  one can trade at a superseded rate, freeze the rate with an out-of-band proof, or use a retired witness or request.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** freshness is measured from the signed claim time, not from when the source observed
  the rate (known issue #351).
- **Enforcement:** `OracleZk.sol:72-77`; `OracleGate.sol:88-90`.

#### INV-ORACLE-4: A stale rate is detected and stops subsidy and OTC
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** An accepted rate older than `tauStale` reads as stale. While stale, `lambda` is 1 (no subsidy), the OTC desk is off,
  and no new currency can be admitted (`ViFiFactory.createCurrency` needs a non-zero, fresh, bound rate,
  `ViFiFactory.sol:181-184`). `tauStale` is always larger than the maximum proof age `tauO`.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** known issue #351 (a stalled source keeps producing fresh proofs). A Curator retune of
  `tauStale`/`tauO` can re-validate an older rate (trusted governance). The mint leg still runs on the stale rate
  (INV-VFE-8).
- **Enforcement:** `OracleGate.isStale` (`OracleGate.sol:168-171`); `CoreLib.sol:68`; `OracleGateStorage.sol:65`.

#### INV-ORACLE-5: Only a bound, proven source sets the rate
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/ViFiFactory/ViFiFactory_create_currency_ngn_point.spec#L9-L16) (proved for a proof's checks, each refusing the publication: provider, parameters hash, URL prefix, a non-empty rate, the verifier) (violated: [issue #14](../certora/VIFI-FV.md#issue-audit-14))
- **Statement:** A currency's rate comes only from a Reclaim proof that matches the bound request (provider "http",
  the exact parameters hash, the trusted URL prefix), whose rate parses exactly, and which the verifier accepts. Every
  currency's rate source is the policy gate, so the band, budget and proof rules always apply.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** the genesis rate is not proven: `registerCurrency` seeds `acceptedRate` from a
  Curator input (`OracleGate.sol:45-58`; tome oracle-governance §1.3). The Reclaim witness network is trusted (§10). Secret headers outside the bound
  parameters are not checked (depends on attestor policy).
- **Enforcement:** `OracleZk.sol:56-80`.

#### INV-ORACLE-7: Oracle policy changes go through the Curator's delay and the Guardian's veto
FV: [◐](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L1222-L1237) [◐](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L1239-L1263) [◐](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L1265-L1281) [◐](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L951-L961) [◐](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L1061-L1071) [◐](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L1115-L1125) [◐](../certora/specs/oracle/OracleGate/OracleGate_properties.spec#L1169-L1179) (proved for the gate's side: each policy change runs only through a governance-allowed door)
- **Statement:** Every oracle policy change (band, move budget, timing, proof request) waits the Curator delay and can
  be cancelled by the Guardian.
- **Where it applies:** whole protocol (governance).
- **Exceptions / tolerances:** the Admin can remap and call any door instantly (accepted, §7). OracleGate roles are
  wired by the out-of-scope deploy script. The Curator delay can be 0 in practice: the Owner can grant a Curator an
  execution delay of 0, the grant delay reads 0 for its first 5 days, and the delay is 0 on testnet and not yet set for
  mainnet (issue #307; tome oracle-governance §3.1, L-G2; see INV-GOV-3).
- **Enforcement:** none in scope (`script/helpers/Deploy.sol:1384-1395`, out of scope).

#### INV-ORACLE-8: The accepted rate has one seed and one write path
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A currency's accepted rate `oR` is set once at registration from an unproven Curator seed, and after
  that changes only when `poke` accepts a print. Nothing resets or overrides it, a currency cannot be registered twice,
  a rejected print changes no gate state, and the rate is never 0 once registered (0 marks "unregistered").
- **Where it applies:** per currency.
- **Exceptions / tolerances:** a Curator retune of `tauStale` (staleness window) can revive an old rate without a new
  acceptance (INV-ORACLE-4).
- **Enforcement:** `registerCurrency` (`OracleGate.sol:45-58`: `CurrencyAlreadyRegistered`, `BadGenesisRate`); the
  only other write is in `poke` (`OracleGate.sol:110`); `_reject` emits only (`OracleGate.sol:216-222`).



### From our research

#### INV-ORACLE-6: A rejected print is adopted only by policy
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A print the gate rejected for the move budget is adopted later only through the same policy check (a
  new window), never by passing around it.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** next-window adoption is intended and permissionless.
- **Enforcement:** `OracleGate.sol:83-119`.
- **Why it takes research:** a rejected print can be accepted unchanged when the move-budget window rolls over. Held as intended.

---

## POOL: the vpAMM (core-owned FT/RT pool)

### Baseline

#### INV-POOL-1: Only the core trades and provides liquidity on the vpAMM
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Only the core can initialize (through the factory), swap, deposit or withdraw on the vpAMM; v4
  liquidity adds and donations always revert. The pool's reserves are the hook's ledger, and the PoolManager holds no
  liquidity position for it.
- **Where it applies:** one vpAMM hook, all currencies.
- **Exceptions / tolerances:** none.
- **Enforcement:** `vpAMMHook._beforeInitialize`, `_beforeSwap`, `_onlyCoreFor` (`deposit` and `withdraw`), `_beforeAddLiquidity` and `_beforeDonate`.



#### INV-POOL-2: The vpAMM is a fee-free constant-product pool
FV: - (not covered: its rules are of contracts this edition does not publish)
- **Statement:** The vpAMM keeps its constant product and charges no fee on any swap, so the core's swap sizing (which
  assumes no fee) always holds.
- **Where it applies:** all currencies.
- **Exceptions / tolerances:** the factory refuses an LP fee (`VpammFeeUnsupported`). A Uniswap v4 protocol fee set by
  a third party changes nothing: the hook consumes the whole specified amount of every swap, so v4 charges no fee.
- **Enforcement:** factory fee check; the hook's `BeforeSwapDelta` (`test/vpAMMProtocolFee.t.sol`).

#### INV-POOL-3: Removal bound (I6)
FV: [◐](../certora/specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_properties.spec#L15-L27) [◐](../certora/specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_properties.spec#L75-L85) [◐](../certora/specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_properties.spec#L55-L71) (proved for the bound a depth removal checks before its pull; not covered: [issue #41](https://github.com/Cyfrin/audit-2026-10-vifi/issues/41))
- **Statement:** After any depth removal the pool keeps enough RT to serve an exit of the whole circulating FT supply,
  and holders who exit afterwards get a fair price.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** only the pool leg is bounded; the parked leg is not (by design); the termination pull
  ignores it. The bound and the exits both read the hook's ledger.
  `ParkedFiatShortfall` binds before `RemovalExceedsResidual` while `pR` > `rho`.
- **Enforcement:** `AirlockLib.sol:296-300` (`RemovalExceedsResidual`); `CoreLib.residualDepth` (`CoreLib.sol:182-196`).

#### INV-POOL-5: No same-transaction swap can set a price the protocol settles on
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_sale.spec#L21-L29) (violated: [issue #29](../certora/VIFI-FV.md#issue-audit-29))
- **Statement:** Values the protocol settles or decides on (vault NAV for deposits and epoch pricing, the termination
  rate `lockedD`, liquid capacity for forced termination, the buffer floor, the excess headroom
  `convertExcessHeadroom` moves) cannot be set by a swap earlier in the same transaction.
- **Where it applies:** whole protocol (cross-cutting).
- **Exceptions / tolerances:** spot reads are a known caveat for `navL` and the buffer floor (§8). The keeper's fresh
  lock only blocks a swap inside the same lock.
- **Enforcement:** none found; `CoreLib.rho` reads the hook's `priceReserves`, a spot price a swap earlier in the transaction moves.

#### INV-POOL-6: The VARQ pool holds nothing and charges no pool fee
FV: - (not covered: its rules are of contracts this edition does not publish)
- **Statement:** The VARQ pool (user-facing USDC/FT) never holds liquidity and has pool fee 0. Its hook ends every
  swap with no balance and no open delta; the whole trade is the hook's own delta, so v4's swap maths moves nothing.
  The only charge is `gamma` in the core.
- **Where it applies:** one VARQ hook per currency.
- **Exceptions / tolerances:** `slot0` and v4's `Swap` event are meaningless for this pool, and for the vpAMM, whose price is in the hook's ledger; `HookSwap` has the amounts.
- **Enforcement:** factory-only init, fee 0, USDC leg required (`VARQHook.sol:108-114`); add liquidity reverts
  (`:117-124`); callback pays only the core (`:97-100`); output settled, balanced delta returned (`:131-160`).



### From our research

#### INV-POOL-4: Depth changes are NAV-neutral and priced fairly
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no rule decided on the fixed code)
- **Statement:** `addDepth` and `removeDepth` do not move the vault's NAV at the action itself, and no outsider can
  take value by trading around an Allocator's depth change.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** at `oR` ≠ `pR` the `addDepth` mint leg reprices circulating FT toward `oR` (the funding
  rule), by design.
- **Enforcement:** none found (`AirlockLib.pushvpAMM` adds at the live price with no bound, `AirlockLib.sol:81-100`).
- **Why it takes research:** `pushVpAMM` adds depth at the live price with no price bound, so trading around an Allocator's depth change takes value (issue 13).

#### INV-POOL-7: Depth changes move neither `rho` nor circulating FT
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** `addDepth` and `removeDepth` leave `rho` and circulating FT `wF` (FT supply − vpAMM FT − parked FT)
  unchanged, so they leave theta (ssAMM rwaFiat ÷ circulating FT) unchanged. That is why neither re-measures theta.
- **Where it applies:** per currency, per depth change.
- **Exceptions / tolerances:** rounding. When `oR` ≠ `pR`, `addDepth` moves `pR`, not `rho`.
- **Enforcement:** by construction: `addDepth` mints into the parked books and moves the slice the pool takes
  (`MetaVifi.sol:747-755,1165-1170`); `removeDepth` pulls into the parked books and burns (`AirlockLib.sol:303-319`);
  a balanced add/remove leaves the hook's price pair unchanged to one rounding step (`AirlockLib`); `wF` excludes pool and parked FT
  (`TerminationLib.sol:165`).
- **Why it takes research:** it explains why depth changes skip the theta re-measure. Tome follow-up-research R1 got this wrong until 2026-11-20 (LINKS D14).

---

## AYC: yield venues

### Baseline

#### INV-AYC-1: Venue exposure stays inside its cap and ramp
FV: [◐](../certora/specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice.spec#L30-L46) [◐](../certora/specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_deploy_cost_basis_cap.spec#L19-L32) (proved for a deployment past the cap on the cost basis and a cap raise past the ramp's step or ceiling being refused)
- **Statement:** A deployment never takes a venue's cost basis (`principal`) above its exposure cap. A cap is raised
  only after the ramp window, by at most the step, and to at most 40% of AUM. A venue stepped to zero stays closed.
- **Where it applies:** per venue.
- **Exceptions / tolerances:** known (§8): AUM is read live, so a donation or same-transaction deposit lifts the ramp
  bounds; the 40% ceiling is checked only when a cap is written; the first listing is exempt from the initial cap.
- **Enforcement:** `AycLib.stepAdapterCap` (`AycLib.sol:83-97`); `AycLib.deployIdle` (`AycLib.sol:155-158`).
- **Caveat:** a venue listed at cap 0 is not marked closed and can be raised later; delisting clears `closed`; a cut below the current principal is allowed.



#### INV-AYC-3: Venue accounting never loses or invents value
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L13-L26) [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L13-L20) (violated: Issues: [#37](../certora/VIFI-FV.md#issue-audit-37) · Known issues: [#376](../certora/VIFI-FV.md#issue-376))
- **Statement:** A venue's cost basis and value stay consistent: a withdrawal consumes only what it pays out, a
  deployment books what the venue really received, `fund` never erases an unbooked loss or turns an unbooked gain
  into plain USDC, and a payout pulls from venues that can pay.
- **Where it applies:** per venue.
- **Exceptions / tolerances:** venue rounding is booked as friction against the free float.
- **Enforcement:** none found as a single check (`AycLib.fund`, `AycLib.sol:179-222`). Delisting requires principal,
  watermark and live value all 0 (`AycLib.delistAdapter`, `AycLib.sol:110-115`).

#### INV-AYC-5: A venue never counts above its cost basis plus the allowed gain
FV: [◐](../certora/specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice.spec#L10-L26) (proved for a zero-cap venue's trusted read never counting above its watermark)
- **Statement:** A venue's value is capped at `principal` × (1 + `maxGainBps`) (`principal` = the adapter's cost
  basis), and is 0 when `principal` or the gross value is 0. A venue with cap 0 (closed) never counts above its
  watermark: it books losses but no gain.
- **Where it applies:** per venue, in every backing, gain and NAV read.
- **Exceptions / tolerances:** a silent venue counts at its watermark (INV-WATERFALL-7). Value above the ceiling is
  real but uncounted.
- **Enforcement:** `BaseAYCAdapter.valuationInUSDC` (`BaseAYCAdapter.sol:91-98`); zero-cap clamp in
  `AycLib.readState` (`AycLib.sol:328-332`).



### From our research

#### INV-AYC-2: Deployments never take reserved or buffer float
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Hub pushes, genesis, manager fees and new reservations are bounded by the float that no reservation
  holds; deployments also leave a buffer floor of 1% of navL.
- **Where it applies:** between core and vault.
- **Exceptions / tolerances:** the buffer floor reads spot navL.
- **Enforcement:** `pushToHub` and genesis use `deployableFloat` (`MetaVifi.sol:726,866`); `accrueManagerFee` and
  `reserveFloat` use `unreservedFloat` (`MetaVifi.sol:694-697,713-714`). `deployIdle` (`MetaVifi.sol:829-832`) checks only the
  venue cap; see Contradictions.
- **Why it takes research:** `deployIdle` checks only the venue cap, while the other float doors use `deployableFloat`. This shows only by comparing the doors.

#### INV-AYC-4: Friction lands only on the free float
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Venue friction from a payout or a deployment is booked only against the free float (`aU` − `aResU`),
  never against a reservation or a currency's escrow. If the free float cannot take it, the call reverts (or, for a
  vault draw, the payout is reduced).
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** the last vault claim can pay up to 10 raw units less (§8, issue #333).
- **Enforcement:** `_bookFriction` (`MetaVifi.sol:1188-1192`, `FrictionExceedsFloat`); `drawFloat`
  (`MetaVifi.sol:681-688`).
- **Caveat:** when the free float is 0, a vault draw's friction falls on the reserved claimant through a smaller payout (capped by `MAX_CLAIM_FRICTION`, `VifiUSDC.sol:525`); the revert side is known issue #259.
- **Why it takes research:** venue rounding (friction) is booked through `_bookFriction` against the free float on every payout. Where it lands only shows from the waterfall bucket table.

---

## TERM: termination

### Baseline

#### INV-TERM-1: The termination split keeps the holders' claim and never overpays
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** At termination the escrow keeps the holders' claim (circulating FT `wF` divided by the locked rate
  `lockedD`, rounded up). The vault receives the rest, plus the hub and fee book. Total `claimFiat` payouts never
  exceed the escrow, and the rent book stays for Guarantors.
- **Where it applies:** per terminated currency.
- **Exceptions / tolerances:** if the holders' claim exceeded the escrow, the release floors at zero and claims become
  first come, first served (`ClaimExceedsEscrow`). Post-lock residue (swept FT, unclaimed FT, rounding, `bU` and
  vpAMM dust) is wei-level.
- **Enforcement:** `TerminationLib.terminate` (`TerminationLib.sol:244-250`); `claimFiat` (`TerminationLib.sol:59-63`).

#### INV-TERM-2: The termination rate cannot be steered
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_sale.spec#L21-L29) (violated: [issue #29](../certora/VIFI-FV.md#issue-audit-29))
- **Statement:** The locked termination rate `lockedD` (`pR` + `rho`) cannot be moved by a trade in the same
  transaction, so no one can shift the vault's termination take to FT holders.
- **Where it applies:** per currency, at termination.
- **Exceptions / tolerances:** none stated by the protocol; spot read is the known issue #374.
- **Enforcement:** none found (`MetaVifi.sol:1093-1100`).

#### INV-TERM-7: Termination is one-way and freezes the currency's books
FV: [◐](../certora/specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L257-L272) [◐](../certora/specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L274-L285) (proved for a sweep alone moving a terminated currency's parked FT, outside the swap, registration, mark, loss and termination doors)
- **Statement:** A terminated currency never becomes live again. Termination leaves `hU`, `qU`, parked RT `zR` and
  parked FT `zF` at zero and `sU` at most the holders' claim (rounded up). Afterwards no gain, loss stage, `_raise`,
  hub move, depth change, OTC setting, excess conversion, Guarantor deposit or theta re-measure touches it. Its escrow
  still counts in the core's booked total as money owed to holders. Only three things change its books: `claimFiat`
  (lowers `sU`, burns the caller's FT), `claimRent` (lowers `bU`), and `sweepssAMM` (can add swept FT to `zF`).
- **Where it applies:** per terminated currency.
- **Exceptions / tolerances:** the pull leaves dust in the vpAMM's ledger, so RT supply ends at that dust, not 0
  (tome flows §0b said 0 until fixed 2026-11-20, LINKS D13). `claimBook` moves only ssAMM claims.
- **Enforcement:** flag set once (`TerminationLib.sol:210`), cleared only at genesis behind `CurrencyExists`
  (`MetaVifi.sol:842,897`); `notTerminated` guards (`MetaVifi.sol:604,644,725,730,738,765,776,800,809,814,971,1052`);
  waterfall skips terminated (`WaterfallLib.sol:175,237,285,302,332,367`); `_forceTermination` skips
  (`MetaVifi.sol:1073`); deposit reverts (`GuarantorLib.sol:44`); `_syncTheta` returns early
  (`TerminationLib.sol:152`); `liquidCapacity` returns 0 (`AirlockLib.sol:260`); books zeroed
  (`TerminationLib.sol:237-238,245-249`).



#### INV-TERM-8: `claimFiat` burns only the caller's FT, pays the caller, and a pause never blocks it
FV: [◐](../certora/specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_legs_run.spec#L56-L79) [◐](../certora/specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L27-L37) (proved for a fiat claim paying only its caller, which can run under a pause)
- **Statement:** After termination `claimFiat` burns FT only from the caller and pays USDC only to the caller. It needs
  no approval (the core is the burner) but cannot target another holder. It has no pause gate: a pause stops the
  protocol moving dollars, not a holder's settled claim.
- **Where it applies:** per terminated currency, per holder.
- **Exceptions / tolerances:** it can still revert on `FrictionExceedsFloat`, `VenueCannotPay` or
  `ClaimExceedsEscrow`; past the vault's claim late claimers revert while early ones are paid (known #184).
- **Enforcement:** `holder = msg.sender` (`TerminationLib.sol:57`); burn (`:65`); payout to `msg.sender`
  (`MetaVifi.sol:990`); `whenTerminated`, no pause gate (`MetaVifi.sol:397-400,980-984`).
- **Caveat:** a `fiatAmount` small enough that `usdcOut` floors to 0 burns the caller's FT for nothing (self-inflicted dust).



### From our research

#### INV-TERM-3: A live currency closes only after a held theta breach or a governed decision
FV: [<img src="../certora/assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice.spec#L17-L34) (fixed: [issue #34](../certora/VIFI-FV.md#issue-audit-34))
- **Statement:** A live, solvent currency stays live unless its theta (ssAMM rwaFiat ÷ circulating FT) stays below
  `thetaMin` for a full grace period (net of paused time), or a governed door closes it. A dip that starts and ends at
  one timestamp does not count.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** a sustained breach closes the currency whoever caused it (team reply on #34).
- **Enforcement:** `ThetaClockLib.step` / `due` (`ThetaClockLib.sol:21-32,73-79`); `enforceTermination`
  (`MetaVifi.sol:1049-1059`).
- **Why it takes research:** a theta dip that starts and ends at one timestamp counts as a breach, so a flash loan can force termination (issue 34).

#### INV-TERM-4: Termination needs a current Curator and Guardian agreement
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A currency is terminated by governance only with a current, deliberate Curator plus Guardian
  agreement, under the protocol's timelock and veto design.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** the Curator's termination door skips the delay by design (§6).
- **Enforcement:** `cosignedAtOf[id] != 0` only (`MetaVifi.sol:975`); the co-sign never expires (`MetaVifi.sol:549`).
- **Why it takes research:** the Curator and Guardian cosign never expires, so an old agreement can terminate later.

#### INV-TERM-5: Forced termination closes only what it must
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_capacity_genesis_point.spec#L6-L31) (violated: [issue #10](../certora/VIFI-FV.md#issue-audit-10))
- **Statement:** Forced termination after a loss closes only currencies whose share of the loss beyond the vault's
  claim exceeds their liquid capacity, it stops once the gap is covered, and its inputs cannot be moved by a
  same-transaction swap.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** dust closures by design; registration-order over-closure is Informational.
- **Enforcement:** `_forceTermination` (`MetaVifi.sol:1072-1085`).
- **Why it takes research:** forced termination loops over currencies by liquid capacity. Held after testing that the loop stops once the gap is covered.

#### INV-TERM-6: After termination no one trades the currency
FV: [<img src="../certora/assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16">](../certora/specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec#L9-L22) (fixed: [issue #8](../certora/VIFI-FV.md#issue-audit-8))
- **Statement:** Once a currency is terminated, its FT can only be claimed at `lockedD`; no swap moves value against
  the locked state.
- **Where it applies:** per terminated currency.
- **Exceptions / tolerances:** `claimRent`, `claimBook` and `sweep` stay open by design.
- **Enforcement:** `notTerminated` on expansion and contraction (`MetaVifi.sol:604,644`) and on `convertExcessHeadroom`
  (`:800`); none on the ssAMM.
- **Why it takes research:** ssAMM swaps keep running after termination (quirk L3), so FT trades against the Guarantors at about par after the lock.

---

## GOV: pause and governance

### Baseline

#### INV-GOV-1: A pause is bounded and ends by itself
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** Each pause lasts at most `pauseMax` (at most 7 days) and ends by itself. User exits (contraction,
  vifiUSDC redemption and claims) are frozen for at most `pauseMax` per Guardian decision, and the theta grace clock is
  not deferred without bound.
- **Where it applies:** whole protocol, per currency or global.
- **Exceptions / tolerances:** a pause of duration 0 releases at once.
- **Enforcement:** `MetaVifi.sol:527` (`PauseDurationExceedsMax`); `pauseMax` range at construction (`:474`). No
  cooldown or cumulative cap.

#### INV-GOV-3: Bounded discretion and zero-delta closure
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hub_push_defend.spec#L14-L23) (violated: [issue #15](../certora/VIFI-FV.md#issue-audit-15))
- **Statement:** Governance discretion is bounded (each door has a cap or a delay), and governance operations close
  with no net change to the books beyond what they declare.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** Admin and Owner act with no delay and the Guardian cannot cancel them (accepted, §7/§8).
  The effective Curator timelock is at most the grant delay, which reads 0 for the first 5 days.
- **Enforcement:** Allocator defend cap on `deployHubToHeadroom` (`MetaVifi.sol:774-797`).

#### INV-GOV-4: The core's wiring is set once
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** The core's `vault`, `factory` and `keeper` pointers are each set once, by governance, to a non-zero
  address, and never change, so the `onlyVault`, `onlyFactory` and `onlyKeeper` doors cannot be repointed. The
  governance pointer is immutable.
- **Where it applies:** `MetaVifi`.
- **Exceptions / tolerances:** until a pointer is set its doors refuse every caller. Inside VifiGovernance the Admin
  can still remap any selector to any role at once (accepted, §7; INV-GOV-3): that changes who calls a door, not which
  contracts the core trusts.
- **Enforcement:** `VaultAlreadySet` / `FactoryAlreadySet` / `KeeperAlreadySet` and zero checks
  (`MetaVifi.sol:559-577`); `i_governance` immutable (`MetaVifi.sol:196,504`).



### From our research

#### INV-GOV-2: A pause cannot stop a wind-down
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** A pause stops user trading but never stops the wind-down: `markYield`, `realizeForLoss`,
  `convertExcessHeadroom`, `declareTermination`, holders' token transfers, `claimFiat` (the terminated holders'
  only exit, `MetaVifi.sol:397-400,979-984`) and the Guarantor doors (add, remove, `claimBook`, `sweep`;
  `MetaVifi.sol:1000-1009`, `GuarantorLib.sol:33-34`) are never paused. `enforceTermination` and `claimRent` are
  paused. The paused groups lose
  no value to the unpaused ones.
- **Where it applies:** whole protocol.
- **Exceptions / tolerances:** ssAMM swaps and Guarantor exits run during a pause (team issue 378).
- **Enforcement:** `MetaVifi.sol:402-409` (design note on `whenNotPaused`).
- **Why it takes research:** the pause is selective by design. Which doors stay open (wind-down, `claimFiat`, the Guarantor doors) comes only from mapping every `whenNotPaused`.

---

# ViFi invariants: additions and updates (2026-11-21)

Companion to `vifi-invariants.md` (104 invariants). This file adds **4 new invariants** and **updates 2 existing ones**,
all from the research on how expansions and contractions move `pR` (protocol rate) and `rho` (vpAMM premium). Same
format and conventions as the main list: every protocol symbol is explained in parentheses where it is used, and
`file:line` references point into `src/` at audit commit `47de00c2`.

All four new entries belong in the **From our research** part of their area.

| ID | Title | FV |
|---|---|---|
| INV-VFE-13 | A mint never pushes `pR` past `oR`<br>\* violated: [issue #2](../certora/VIFI-FV.md#issue-audit-2) | [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_mint_step_rate_crossing.spec#L8-L24) |
| INV-VFE-14 | After a depreciation print, no FT holder exits at the pre-print rate<br>\* not covered: no clean rule yet | - |
| INV-VFE-15 | The throttle grows headroom<br>\* reserved: no verdict on the fixed code | <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| INV-POOL-8 | Only VARQ trades move `rho`<br>\* not covered: its rules are restated or retired on the fixed code | - |
| INV-VFE-1 (update) | Contraction never reprices: adds that `pR` is read once per call<br>\* reserved: no verdict on the fixed code | <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| INV-OTC-1 (update) | An OTC fill keeps the FT supply: adds that OTC never touches the vpAMM<br>\* reserved: no verdict on the fixed code | <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |

Quantities used below:
- `oR` = oracle rate, currency units per $ (a bigger number is a weaker currency).
- `pR` = protocol rate = FT supply ÷ RT supply (FT = fiat token; RT = redemption token, a $1 claim on escrow).
- `rho` = vpAMM spot price, FT per RT. Exit mark `D` = `pR` + `rho`.
- `lambda` = funding ratio = `pR` ÷ `oR`, read once at the start of each mint.
- Headroom = escrow `sU` − RT supply (dollars no RT claims).
- Devaluation case: `oR` > `pR` (`lambda` < 1). Appreciation case: `oR` < `pR` (`lambda` > 1).

---

## New invariants

### VFE (pricing of expansion and contraction)

#### INV-VFE-13: A mint never pushes `pR` past `oR`
FV: [<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">](../certora/specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_mint_step_rate_crossing.spec#L8-L24) (violated: [issue #2](../certora/VIFI-FV.md#issue-audit-2))
- **Statement:** Every mint (expansion or `addDepth`) moves `pR` (protocol rate, FT supply ÷ RT supply) toward `oR`
  (oracle rate) and stops at it. The dollars beyond the crossing mint at par (`lambda` = 1), so a mint never carries
  `pR` to the other side of `oR`.
- **Where it applies:** per currency, per mint.
- **Exceptions / tolerances:** rounding. With headroom exhausted or a stale oracle, `lambda` is forced to 1, so the
  batch lands at `oR` and can only approach it.
- **Enforcement:** none. `_mintLegs` (`MetaVifi.sol:1156-1170`) mints `u`·`oR` FT (`u` = net USDC of the mint) and
  sizes the RT leg with `VARQMath::fundedR` (`VARQMath.sol:27-31`) at the `lambda` read once for the whole call. There
  is no split at the crossing, which sits at R dollars (R = RT supply). The batch lands at `oR`² ÷ `pR`, on the far
  side of `oR`, so a single call larger than R overshoots.
- **Why it takes research:** `lambda` looks like a fair per-trade price. The overshoot only shows when you work out
  where the batch lands (`oR`² ÷ `pR`) and compare a trade larger than the RT supply with the same dollars split at the
  crossing.

#### INV-VFE-14: After a depreciation print, no FT holder exits at the pre-print rate
FV: - (not covered: no clean rule yet)
- **Statement:** Once the oracle prints a weaker rate (`oR` > `pR`), every long-fiat position takes the devaluation
  (the client's stated design: "after a depreciation print, every long-fiat position loses"). No FT holder, and no one
  who brings rwaFiat (the Issuer's real fiat token, e.g. cNGN) into the ssAMM (Guarantor pool), can exit through ViFi
  at the old rate and pass the loss to the vault.
- **Where it applies:** per currency, after each depreciation print.
- **Exceptions / tolerances:** ordinary `rho` moves.
- **Enforcement:** none. A contraction reads `pR` once and never reads `oR` (`VARQLib.sol:250,287`), and its burn keeps
  `pR` unchanged, so an exit pays the pre-print `pR` + `rho` until mints catch `pR` up.
- **Why it takes research:** issue 1 is framed as a round trip and a Guarantor drain. This is a different property: a
  holder with no round trip escapes the devaluation just by exiting fast, because exits never reprice.

#### INV-VFE-15: The throttle grows headroom
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** In the devaluation case (`oR` > `pR`, `lambda` < 1), a mint issues less than $1 of RT per dollar and
  adds the gap, `u`·(1 − `lambda`), to headroom (escrow `sU` − RT supply). At par it leaves headroom unchanged. This is
  the mirror of INV-VFE-4's subsidy cap in the appreciation case.
- **Where it applies:** per currency, per expansion and per `addDepth`.
- **Exceptions / tolerances:** rounding. `lambda` is forced to 1 when the oracle is stale, so no throttle applies.
- **Enforcement:** by construction in `_mintLegs` (`MetaVifi.sol:1156-1170`) and `VARQMath::fundedR`
  (`VARQMath.sol:27-31`): escrow grows by `u`, RT supply by `u`·`lambda`.
- **Why it takes research:** this headroom growth is where the vault's devaluation gain comes from, and it decides who
  carries the loss in issue 1.

### POOL (the vpAMM, core-owned FT/RT pool)

#### INV-POOL-8: Only VARQ trades move `rho`
FV: - (not covered: its rules are restated or retired on the fixed code)
- **Statement:** `rho` (the vpAMM spot price, FT per RT) changes only through the core's own VARQ trades: every
  expansion lowers it (the core sells the minted RT into the pool) and every contraction raises it (the core buys RT
  out), in every `pR`/`oR` case. `addDepth`, `removeDepth`, the `_raise` exercise, OTC fills and oracle prints leave it
  unchanged.
- **Where it applies:** per currency.
- **Exceptions / tolerances:** rounding on balanced depth changes (INV-POOL-7). The termination pull runs after the
  termination rate is locked.
- **Enforcement:** by construction.
  - Only the core can swap the vpAMM (`vpAMMHook.sol:77`).
  - The expansion sell is `VARQLib::swapRForF` (`VARQLib.sol:59-80`), with `rho` after = `rho` before ×
    (`xR` ÷ (`xR` + RT sold))², where `xR` is the pool's RT reserve.
  - The contraction buy is `VARQLib::_buyR` (`VARQLib.sol:107-122`), with `rho` after = `rho` before ×
    (`xR` ÷ (`xR` − RT bought))².
  - Depth changes are balanced at the pool price (`AirlockLib.sol:86-138`).
  - OTC fills never touch the vpAMM (`OtcLib` has no PoolManager call).
- **Why it takes research:** it fixes the direction of every `rho` move, which the ssAMM vector analysis depends on.
  The vector's contractions inflate `rho` while `pR` stays fixed, and that is what makes the following expansions pay.

---

## Updates to existing invariants

The full entries as they would read after the update. The added text is in the **Statement** (marked "Added
2026-11-21"); everything else is unchanged from `vifi-invariants.md`.

#### INV-VFE-1: Contraction never reprices
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** An exit (contraction) burns FT and RT in exactly the ratio `pR` (FT supply ÷ RT supply), so it does
  not change `pR` for the holders who stay. **Added 2026-11-21:** a contraction reads `pR` once per call
  (`VARQLib.sol:250,287`) and never reads `oR` or `lambda`, so the `pR` part of the exit price is a fixed price per RT
  for the whole call, while the `rho` part walks the vpAMM curve (a large exit pays a rising premium on its later RT).
- **Where it applies:** per currency, per exit (also `removeDepth` and the termination exercise).
- **Exceptions / tolerances:** every exercise floors the burned FT, which nudges `pR` up by dust (+0.003 WAD-wei of
  `pR` per 10M USDC of volume). A stale-oracle mint at `lambda` = 1 mints at `oR` and does move `pR` (by design).
- **Enforcement:** by construction in `VARQLib.sol:265-269,288-293`, `AirlockLib.sol:309`, `TerminationLib.sol:221`.

#### INV-OTC-1: An OTC fill keeps the FT supply
FV: <img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> (reserved: no verdict on the fixed code)
- **Statement:** An OTC forward or reverse fill moves FT between the parked book and the user but never mints or burns
  FT. **Added 2026-11-21:** it never touches the vpAMM either (`OtcLib` has no PoolManager call), so a fill moves
  neither `pR` (FT supply ÷ RT supply) nor `rho` (vpAMM premium). On an expansion, only the part the desk does not fill
  mints and moves them (`MetaVifi.sol:611`).
- **Where it applies:** per fill.
- **Exceptions / tolerances:** trivially true; parked-FT backing is left to the caller's `assertLocations`.
- **Enforcement:** `OtcLib._assertSupplyUnchanged` (`OtcLib.sol:185,280,297-299`).

---

## Not included

Anything resting on the tome's §5.4 ledger (who pays across the attacker, expanders, vault and Guarantors). Its
model result (vault ends positive; the Guarantors' loss is the same in every path) conflicts with the fork result
behind INV-VFE-10 (vault ends negative; the Guarantors' loss depends on the path). It stays out until the two are
reconciled on the fork with matching parameters.
