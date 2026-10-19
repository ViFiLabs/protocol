# VARQ on Uniswap v4 — swaps through a stock Universal Router, genesis through one keeper

*Extends [`DESIGN.md`](DESIGN.md), [`DESIGN-termination.md`](DESIGN-termination.md) and
[`DESIGN-createCurrency.md`](DESIGN-createCurrency.md). Decisions continue at D104. Rulings were
made on 23–24 September 2026 against `main`, and reconciled with `main` at `f93f5a1` (after #177
OTC and #181 termination). Parts 2 to 5 of 6 (recut from #214) record D104 to D119, D106 in its
stub form, with a note on D126. Part 6 adds exact-out, D120-D126 in
[`DESIGN-varq-exact-io.md`](DESIGN-varq-exact-io.md), which supersede D106.*

## Why

A USDC → cNGN trade is two conversions and only one is a pool. Hop two is the ssAMM, a v4 pool
any router can walk. Hop one is `MetaVifi.expansion`. The VARQ pool (D107) makes hop one a v4 pool
too, so the whole route is a two-hop path in one unlock that an unmodified Universal Router can
walk, and no ViFi router is needed.

Every PoolManager touch that is not a swap (genesis, depth, realization, termination) moves behind
one lock opener, so the core never unlocks. The core holds its vpAMM position on the PoolManager
directly, and the vpAMM gets a door so that the core's position is the pool's only liquidity.
Guarantor liquidity takes the same lock opener, and exits through canon's commitment lock.
`expansion` and `contraction` become permissionless: the core swaps the vpAMM itself inside its
caller's lock and asks the caller to pay through a callback. The VARQ hook is that caller for a
pool swap.

## The shape

```
Swaps     EOA → UniversalRouter ──unlock──▶ PoolManager
                                    ├─ swap(VARQ pool)  → VARQHook.beforeSwap → MetaVifi.expansion / contraction
                                    │                        └─ swap(vpAMM) as the core, paid by VARQHook.varqCallback
                                    └─ swap(ssAMM pool) → ssAMMHook.beforeSwap
Everything else   Safe / anyone → VifiKeeper ──unlock──▶ PoolManager ─▶ VifiKeeper.unlockCallback
                                    ├─ ViFiFactory.createCurrency → MetaVifi.registerCurrency,
                                    │    then MetaVifi.addLiquidity (the genesis seed)
                                    ├─ MetaVifi.addLiquidity / requestRemoveLiquidity /
                                    │    removeLiquidity / claimBook → ssAMMHook
                                    ├─ MetaVifi.addDepth / removeDepth / realizeForLoss / markYield
                                    └─ MetaVifi.declareTermination / enforceTermination
```

## Decisions

**D104 — Two lock openers, and only two.** The Universal Router opens locks for swaps, and
VifiKeeper opens them for everything else. MetaVifi and every ViFi hook assume a lock is already
open; none of them calls `PoolManager.unlock` or implements `unlockCallback`. No function has an
"InLock" twin.
*Amended 2026-09-28:* `expansion` and `contraction` require an open lock and check it first, with
v4's `TransientStateLibrary.isUnlocked` (reverting `NotInLock`), even on a path that touches no
pool. Any open lock satisfies the check, so a router composes the swap into its own route. OTC is
an internal path of the two swaps, not a lock-free door for outside callers.

**D105 — `expansion` and `contraction` are permissionless, and exactly two functions.** Each takes
v4's signed `amountSpecified` (negative for exact-in, positive for exact-out) and a `recipient`.
The core names what it is owed and asks for it through `IVARQCallback.varqCallback` on
`msg.sender`, then checks its own balance rose by that much (the v3 swap-callback pattern). v4
cannot debit another address's balance, so the caller translates to v4 balances, not the core.
The guards keep a callback from raising the core's balance through another door and paying with
it. *Amended 2026-09-28* (PR #226 audit, finding 1):

- **An open lock.** Both doors revert `NotInLock` unless the PoolManager is unlocked (D104),
  including a call the OTC branch fills whole (D119) and a dust contraction (`optR == 0`, the
  vpAMM swap skipped, the FT swept to `Z_F` per D111, 0 USDC paid). Neither touches a pool, and
  both used to run outside a lock, where the callback could open VifiKeeper's lock and run a
  keeper-reached door mid-swap. That lock-free path (the 2026-09-25 "a dust contraction needs no
  lock") is withdrawn.
- **One transient `nonReentrant` guard** on `expansion` and `contraction` and on the doors a
  callback could otherwise reach directly: `putFloat` and `drawFloat` (the float strategy),
  `convertExcessHeadroom`, `claimFiat` and `claimRent` (permissionless). The keeper doors carry it
  too, as defense in depth: `addDepth`, `removeDepth`, `realizeForLoss`, `markYield`,
  `declareTermination`, `enforceTermination`, and the Guarantor doors `addLiquidity`,
  `removeLiquidity` and `claimBook`.
- **VifiKeeper's own lock** is the primary guard on every keeper door. The core admits them only
  from the bound keeper (D112), VifiKeeper calls them only inside a lock it opens, and
  `PoolManager.unlock` reverts `AlreadyUnlocked` while the swap's lock is open. Two doors carry no
  `nonReentrant` and rely on this alone: `requestRemoveLiquidity`, which moves no token, and
  `registerCurrency`, which admits only the bound factory, whose `createCurrency` admits only the
  bound keeper.
- **The payment check** binds on every call. Every other mutating door is governance-gated and
  either moves no token (`pushToHub`, `pullFromHub`, `deployHubToHeadroom`, the setters) or only
  lowers the core's USDC (`deployIdle`).

The core takes no min-out argument; the caller's route carries it (the Universal Router's
`amountOutMinimum` for a pool swap). Every
call that runs the VARQ leg emits canon's `Expansion` or `Contraction` (tech-spec section 4) for
that leg alone; an OTC fill emits `OtcFilled`. `onlyRouter`, `setRouter` and `router` are deleted.

**D106 — Exact-out ships as a stub.** Both exact-out directions (`amountSpecified > 0`) revert
`VARQLib.ExactOutNotImplemented()` before any effect. Exact-in is today's maths unchanged. Part 6
replaces the stub with the maths team's derivations (D120-D126). An exact-out swap through the
VARQ pool reaches the same stub, which v4 re-throws inside `WrappedError`. *Superseded by
D120-D126 in [`DESIGN-varq-exact-io.md`](DESIGN-varq-exact-io.md): the stub and its error are
removed.*

**D107 — The VARQ pool.** One `VARQHook` per currency, mined and bound at genesis like
`ssAMMHook`: a USDC/FT pool, fee 0 (γ is charged inside expansion and contraction), with no
liquidity (`beforeAddLiquidity` reverts). `beforeSwap`, with `BEFORE_SWAP_RETURNS_DELTA`, runs
`MetaVifi.expansion` for USDC in and `MetaVifi.contraction` for FT in, then returns the whole trade
as its delta, so v4 swaps nothing against the empty pool. The hook never unlocks (D104): inside
`varqCallback` it takes the core's input out of the PoolManager to the core, and it settles the
core's output into the PoolManager, so it ends every swap with no balance and no open delta. It
emits OpenZeppelin's `HookSwap` with the real amounts, since the PoolManager's `Swap` event reports
zero for a hook-priced pool. The factory opens the pool as `Currency.varqKey` (appended last) and
binds the hook's currency id; only the core's bound factory may initialize a key naming the hook,
and the hook binds the first key and refuses any other. The factory refuses a hook built for
another core or another USDC, and `registerCurrency` checks the key (`AirlockLib.checkKeys`) as it
checks the other two.

*Swap-first limitation.* The hook takes the swap's input out of the PoolManager inside
`beforeSwap`, before a swap-first router settles it, so a swap-first plan relies on the PoolManager
already holding that much of the input token. For USDC that is ample. For FT it is only the vpAMM's
`Y_F` plus the ssAMM's FT, so a direct FT to USDC swap larger than that reverts. A plan that pays
the input first (`SETTLE` by its explicit amount ahead of the swap, not `SETTLE_ALL` after it)
always works. The two-hop cNGN to USDC route is unaffected: its FT is the ssAMM hop's output,
already a PoolManager credit.

**D108 — The vpAMM door.** One `vpAMMHook`, a singleton: it holds no per-pool state beyond the
immutable core. `beforeInitialize` reverts unless the sender is the core's bound factory, so no
one can open a currency's vpAMM (whose FT and RT addresses follow from the factory's nonce) before
genesis does. `beforeSwap` and `beforeAddLiquidity` revert unless the sender is MetaVifi.
`beforeDonate` refuses every sender. Removal needs no check, since only a position's owner can
shrink it. With the door and the core as sole owner, no other position can take RT out of the
vpAMM, so RT needs no transfer restriction. That is not a guarantee that RT only ever rests in the
PoolManager or the core: Uniswap's protocol-fee controller can set a protocol fee on the vpAMM key
and collect RT out of the PoolManager. Since D131 the R-location check reads the core's `X_R`
ledger rather than a balance, so that collection no longer bricks the entry; what the fee means
for the maths is #285.

**D109 — MetaVifi owns the vpAMM position.** It calls `PoolManager.modifyLiquidity` itself, salt
`0`, inside VifiKeeper's lock. PositionManager, the NFT and `Currency.tokenId` leave the core.
Reads key the position to `address(this)`. The factory already refuses a nonzero vpAMM fee and
the vpAMM door refuses every donation (D108), so `feesAccrued` is always zero; a v4 protocol fee
at a zero LP fee moves no fee growth either. The mark reads the position's liquidity alone
(`CoreLib.reserves`); the fee read `_feesOwed` is deleted, since turning on a vpAMM fee would need
the exit maths changed and a redeploy anyway.

**D110 — A swap exit pays from idle first, then the AYC venue (amended 2026-09-27).**
`contraction`, the OTC reverse leg and a dust exit pay USDC out of the core's idle balance and
withdraw any shortfall from the AYC venue, through the same `_fund` and `_bookFriction` that
`drawFloat`, `claimFiat` and `claimRent` use: the venue's rounding is booked against `A_U`. This
follows canon mechanism-mechanics/vault.md `:87` ("a contraction swap short of custody USDC settles
via the PSM"), and is what `main` already did. The venue call runs inside the swapper's lock and
under the core's shared reentrancy guard, so its gas and its failures land on the swap. A venue that
cannot deliver the shortfall reverts `VenueCannotPay(idle, owed, reason)`, and so does every other
`_fund` caller; a round trip whose friction exceeds `A_U` reverts `FrictionExceedsFloat`, as
`drawFloat` does. The 2026-09-24 form ("no yield-venue call inside a swap", idle only) never
shipped. The buffer floor (vault.md Layer 2) bounds deployments and stays with the vault vertical.

**D111 — Leftover FT on exit sweeps to Z_F.** Canon core-maths `:371` (Remark 4) already says so;
the refund to the recipient was the drift. An exact-in swap has one output, so the refund had
nowhere to go.

**D112 — VifiKeeper, and how the core admits it.** VifiKeeper holds every gated or pool-touching
operation's entry point. Its gated entries are `restricted` by VifiGovernance with the role the
core used before (`createCurrency` Curator; `addDepth`/`removeDepth` Allocator). *Amended
2026-09-28:* MetaVifi admits VifiKeeper by address. A one-shot, Admin-gated `setKeeper`, the same
shape as `setFactory`, binds it, and nothing may re-point it. The six keeper doors
(`addDepth`, `removeDepth`, `realizeForLoss`, `markYield`, `declareTermination`,
`enforceTermination`) take `onlyKeeper`, and `ViFiFactory.createCurrency` checks `meta.keeper()`.
The keeper holds no role. This supersedes the 2026-09-24 choice of a role, never a stored address:
`KEEPER_ROLE` was administered by the Admin, which gave the Admin a veto over realization and
termination (revoke the role, or close the target), although canon makes forced realization
"mandatory and unvetoable" (`core-maths.md:429`). It also gave the Admin a termination path without
the Curator: `KEEPER_ROLE` had no grant delay, so the Admin could grant it to its own lock opener
and call `declareTermination` with the Guardian's co-sign. A keeper bound this way cannot be
replaced.

**D113 — The governance door keeps its name.** `declareTermination` stays on both layers.
`VifiKeeper.declareTermination` requires `isCurator(msg.sender)` and emits
`TerminationDeclared(id, curator)`, so the chain still shows which two roles acted (D74). The core's
copy requires the bound keeper and the Guardian's cosign. The Guardian still cosigns directly on the
core; a timestamp write needs no lock.

**D114 — The rule door keeps #189's property through a fresh lock.** `enforceTermination` can no
longer refuse every open lock, because VifiKeeper's own lock is open when it runs. The core admits
it only from the bound keeper, and `VifiKeeper.enforceTermination` opens a fresh lock for that one
call. `PoolManager.unlock` refuses to open inside another lock, so nothing can swap before the θ
read in the same lock. A swap in an earlier lock of the same transaction is closed by a
per-transaction rule (#234): `expansion`, `contraction` and every swap, Guarantor deposit
and withdrawal on the ssAMM book set a transient marker for their currency (the core keys it by id; the hook, one per currency, keeps
its own flag behind `movedThisTransaction()`), and `enforceTermination` in a transaction carrying the
marker returns `Deferred` and changes nothing: it clears no record, starts no clock and closes
nothing. The rule cuts both ways because a round trip can push theta down as easily as up, and
canon's griefing note prices a forced termination at withdrawing real TVL through the tau-long
queue (`core-maths.md:540`). It returns rather than reverts, so polling stays safe, and the
next clean transaction reads normally. A Guarantor deposit marks even though it is real TVL
behind the commitment lock: a later lock can sell FT into the book and take the rwa back out
while the depositor keeps its shares. The depth doors (P7, P8, and the raise's P8) do not mark,
because each leaves `W_F` unchanged: its moves of `S_F`, `Y_F` and `Z_F` net to zero.
`sweepssAMM` does not mark either: it empties the reserves only after every Guarantor has
exited, and above the ledger it books a donation into `Z_F` that the donor cannot take back,
so neither move is a round trip. A keeper
calls the door in a transaction of its own and reads `Deferred` as "retry", since a shared
transaction (a 4337 bundle, a third-party multicall) can carry someone else's swap. **The marker
stops at the transaction, not the block**: the same skew, read and unwind sent as three
transactions in one block (an ordered bundle, or consecutive nonces) is still open. It needs the
notional in real FT rather than a flash loan, about the size of the ssAMM book. The ssAMM charges
no fee (`f^ss = 0`), so the round trip costs rounding dust and no spread. What stops it is that
capital and the order of the adjacent transactions. Closing it needs a persistent per-block marker
or a cure that must hold across two reads, which is a ruling, not part of #234. With the vpAMM
door, outsiders cannot swap the vpAMM directly, but
a VARQ swap still moves it (the core swaps it on the swapper's behalf); the fresh keeper lock is
what keeps a θ read from following that swap in the same lock.
`realizeForLoss` and `markYield` take the same route: they can run the raise, which unwinds depth
and prices the collateral door off live reserves, so the core admits them only from the bound
keeper, and `VifiKeeper.realizeForLoss` and `VifiKeeper.markYield` stay permissionless behind a
fresh lock, so nothing can move the vpAMM ahead of their reads in the same lock.

**D115 — ssAMMHook never unlocks.** It overrides `BaseCustomCurve._modifyLiquidity` to settle and
take inline (the body of `BaseCustomCurve.unlockCallback`), and its `unlockCallback` reverts.
`addLiquidity`, `requestRemoveLiquidity`, `removeLiquidity` and `claimBook` accept only MetaVifi,
whose four doors of the same names take `onlyKeeper` like the six in D112, so they admit only the
VifiKeeper address `setKeeper` bound. VifiKeeper sets the owner to its own `msg.sender`, and the
hook keys shares, rent checkpoints and pending exits to that owner, never to its own `msg.sender`.
`bindCurrency`, which names the core the hook admits, is taken only from the address that
initialized the hook's pool, which is the factory inside `createCurrency`.

**D116 — One liquidity path, and seed at birth.** `seedCurrencyStableLeg` is deleted.
`VifiKeeper.createCurrency` registers the currency and, in the same lock, calls the ordinary
`MetaVifi.addLiquidity` with the issuer as owner: W_F comes from the core (minted at registration
and held, not sent to the issuer) and the cNGN leg from the issuer, who approves VifiKeeper
beforehand. S_G > 0 from birth (canon core-maths `:534`).

**D117 — The commitment lock is canon's τ, per currency.** Exit is two steps:
`requestRemoveLiquidity` settles rent, moves shares out of S_G (rent stops) into a pending balance
that still owns reserves, and sets `unlockAt = now + τ`; `removeLiquidity` pays the pending shares'
pro-rata reserves after τ (canon core-maths `:514-515`, `:538`). τ is `[currency.ssamm]
commitment_lock` in `config/<ccy>.config.toml`, in seconds, an immutable ssAMMHook constructor
argument like `amplification`. The factory refuses a hook whose τ is under 1 day. `claimBook`
(after termination) takes active and pending shares at once, with no τ.

**D118 — Share supply for pricing versus rent.** The rent denominator is the live shares,
`totalShares - SSAMM_MINIMUM_LIQUIDITY`: the hook's locked row at `address(0)` belongs to no Guarantor, so
it takes no rent and strands nothing in B_U. Share pricing and pro-rata payouts use
`totalShares + totalPending`, since pending shares still own reserves. When no share is live (every
Guarantor has requested out), the fee split treats the book as canon's empty PFP and β folds to α
(core-maths `:548`).

**D119 — An OTC remainder goes through the normal path (ruled 24 September).** When OTC fills
only part of a swap, the unfilled remainder runs through ordinary expansion or contraction in the
same call, and the swap returns one output. #177's per-swap refund is removed. This follows canon
mechanism-mechanics/varq.md `:213` ("remainder to the vpAMM"); architecture-map G-34's "return the
unfilled remainder" is amended in a companion specs PR. `OtcLib` stops moving tokens: the core
collects the whole input through the callback and delivers the whole output once, and the fill's
own P step narrows to "fiat supply unchanged".

The parked-book floors bound only the book a fill drains (canon otc.md section 5.3; ruled 27
September, docs#152), and a floor never reverts a swap. A forward fill sells `Z_F`, so its cap sells
`Z_F` down to `floorZF x genesis Z_F` and no further, and a `Z_F` at or under that level fills nothing
and falls through to the VARQ path. A reverse fill only raises `Z_F`, so no floor blocks it and the
Hub's cash is its one cap. Neither fill moves `Z_R`, and its floor's level is `floorZR x genesis
Z_R = 0` at canon's genesis, so that dial is recorded but cannot bind. `OtcFloorsViolated` is removed.

**D126 — Where the code lives (note).** `MetaVifi` keeps `expansion`'s mint and swap, and the
contraction's payout and P step (the payout needs `_fund` and `aU`). The vpAMM legs, the payment
check, the OTC branch of `expansion` and the whole exit body are external functions on `VARQLib`,
delegatecalled so they do not count against EIP-170; `VARQLib` links `OtcLib`. Exact-out lives
there too; the full D126 is in [`DESIGN-varq-exact-io.md`](DESIGN-varq-exact-io.md).

**D128 — The parked fiat book is backed (#81).** The shared P step `CoreLib.assertLocations`
(renamed from `assertRLocation`) now also requires `ft.balanceOf(core) >= zF`, and it runs at the
end of every call that writes `zF`: `expansion`, `contraction`, `addDepth`, `removeDepth`,
`terminate`, the sweep (D129) and, newly, `registerCurrency`. The R clause stays an equality; the
fiat clause is a floor, because canon's fiat partition `S_F = W_F + Y_F + Z_F` has a holder-owned
leaf, so fiat has no closed set of places to sum, and a donation to the core is unowned surplus,
not a fault. `W_F` is derived as the remainder, so the floor is the only clause of the partition a
ledger write can break. It replaces the whole-swap balance-delta check dropped for EIP-170 (about
800 B): it needs no before-image, and it measured 165 B.

**D129 — The ssAMM's unowned value is swept (#81).** Value in the pool that no live or pending
share owns leaves through `VifiKeeper.sweepssAMM`, which is permissionless and is the eleventh
keeper door (`MetaVifi.sweepssAMM`, body `GuarantorLib.sweep`, hook `ssAMMHook.sweep`). Two
sources are swept. First, tokens and ERC-6909 claims sent straight to the hook, which sit above
the reserve ledger and are swept whenever they exist. Second, the reserves themselves, but only
once the locked `address(0)` row is their sole owner, after the last Guarantor has left (usually a
post-termination `claimBook`). That second sweep also zeroes the row and `totalShares`, so the next
deposit takes the genesis branch: emptying the reserves under a standing row would brick the pool
on `dBefore = 0`. The FT leg books into `Z_F` and the rwaFiat leg goes to the currency's Issuer;
the core keeps no rwaFiat book, and the Issuer seeded the G-book. The sweep is not pause-gated,
since the FT leg is an inflow to custody and the rwaFiat leg was never the protocol's.
**D130 — The protocol's vpAMM legs keep the extreme price limit (#178).** `VARQLib._limit` passes
`MIN_SQRT_PRICE + 1` or `MAX_SQRT_PRICE - 1`, and that stays. #178 asked for a bound because, with
no hook on the vpAMM, an outsider could move `slot0` (including by a swap taken as ERC-6909
claims) before a protocol leg ran, and the leg would execute at that price. D108 removed the
premise: `vpAMMHook` admits swaps and liquidity adds from the core alone and refuses every
donation, so the only price movement a protocol leg can meet is another protocol leg, priced and
paid for. A reference-price bound (`P_R`, `O_R` or a TWAP) would add a revert surface on large
legitimate trades and, against the oracle, tie swap liveness to oracle freshness, to defend
against a move that cannot happen. What does bound each leg: `IncompleteFill` refuses a fill the
pool cuts short, the contraction's `maxFIn` bounds its exact-out leg, and a composed route's own
minimum on its final output is the caller's slippage control. The `navL()`-level proof that no
outsider operation moves the mark is in `vpAMMHook.t.sol` and `vpAMMHookInvariant.t.sol`. The
paid live-mark brackets stay accepted under the 2026-09-27 no-gate ruling (#270).
**D131 — `X_R` is a ledger, not a balance (#179).** `Currency.xR` books the RT the core has
settled into the vpAMM net of what it took back, written from the PoolManager's own delta at the
four primitives that move R across the pool boundary (`AirlockLib.pushvpAMM` and `_pullvpAMM`,
`VARQLib.swapRForF` and `_settleR`) and first at genesis. `CoreLib.assertRLocation` checks
`rt.totalSupply() == xR + zR`, so both sides are the core's own writes. Canon's `S_R = X_R + Z_R`
is unchanged: with no protocol fee the ledger equals the pool's RT to the wei, which
`RLocationInvariant.t.sol` asserts across any sequence of the R-moving bodies. Marks still read
`X_R` off the position's liquidity (`CoreLib.reserves`). No reconcile door: with both sides
protocol-written only a missed write in the core can break the equality, and a door that rewrites
the books would hide that rather than fix it.
