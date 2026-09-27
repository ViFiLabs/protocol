# VARQ on Uniswap v4 — swaps through a stock Universal Router, genesis through one keeper

*Extends [`DESIGN.md`](DESIGN.md), [`DESIGN-termination.md`](DESIGN-termination.md) and
[`DESIGN-createCurrency.md`](DESIGN-createCurrency.md). Decisions continue at D104. Rulings were
made on 23–24 September 2026 against `main`, and reconciled with `main` at `f93f5a1` (after #177
OTC and #181 termination).*

## Why

A USDC → cNGN trade is two conversions and only one is a pool. Hop two is the ssAMM, a v4 pool
any router can walk. Hop one is `MetaVifi.expansion`, reachable only through `ViFiRouter`, which
unlocks twice per trade and which the core calls back into to swap the vpAMM. No aggregator can
see hop one, and the router and core depend on each other.

This design makes hop one a v4 pool too, so the whole route is a two-hop path in one unlock that
an unmodified Universal Router can walk. It also moves every other PoolManager touch (genesis,
depth, ssAMM liquidity, termination) behind one lock opener, so the core never unlocks.

## The shape

```
Swaps     EOA → UniversalRouter ──unlock──▶ PoolManager
                                    ├─ swap(VARQ pool)  → VARQHook.beforeSwap → MetaVifi.expansion / contraction
                                    │                                            └─ PoolManager.swap(vpAMM) as caller
                                    └─ swap(ssAMM pool) → ssAMMHook.beforeSwap
Everything else   Safe / anyone → VifiKeeper ──unlock──▶ PoolManager ─▶ VifiKeeper.unlockCallback
                                    ├─ ViFiFactory.createCurrency → MetaVifi.registerCurrency (+ the ssAMM seed)
                                    ├─ MetaVifi.addDepth / removeDepth / realizeForLoss
                                    ├─ MetaVifi.declareTermination / enforceTermination
                                    └─ MetaVifi.addLiquidity / requestRemoveLiquidity / removeLiquidity / claimBook → ssAMMHook
```

## Decisions

**D104 — Two lock openers, and only two.** The Universal Router opens locks for swaps, and
VifiKeeper opens them for everything else. MetaVifi and every ViFi hook assume a lock is already
open; none of them calls `PoolManager.unlock` or implements `unlockCallback`. No function has an
"InLock" twin.

**D105 — `expansion` and `contraction` are permissionless, and exactly two functions.** Each takes
v4's signed `amountSpecified` (negative for exact-in, positive for exact-out) and a `recipient`.
The core names what it is owed and asks for it through `IVARQCallback.varqCallback` on
`msg.sender`, then checks its own balance rose by that much (the v3 swap-callback pattern). v4
cannot debit another address's balance, so the caller translates to v4 balances, not the core.
The guards are v4's own lock (the core's vpAMM swap reverts `ManagerLocked` outside one) and the
payment check. A call the OTC branch fills whole (D119) never touches the vpAMM, so it runs outside
a lock too; it moves only the core's own balances and the payment check still binds. A dust
contraction, where the exit can buy no R (`optR == 0`), also touches no pool and runs without a
lock: the vpAMM swap is skipped, the whole FT collected sweeps to `Z_F` per D111, and the call
pays 0 USDC. It reverts only through the caller's minimum-output protection, the Universal
Router's `amountOutMinimum`, since the core takes no min-out argument. `onlyRouter`, `setRouter`
and `router` are deleted.

**D106 — Exact-out ships as a stub.** Both exact-out directions revert
`VARQMath.NotImplemented()` until the maths team's derivations land. Exact-in is today's maths
unchanged. *Superseded by D120-D126 in [`DESIGN-varq-exact-io.md`](DESIGN-varq-exact-io.md).*

**D107 — The VARQ pool.** One `VARQHook` per currency, mined and bound at genesis like
`ssAMMHook`. Pool fee 0 (γ is charged inside expansion), no liquidity: `beforeAddLiquidity`
reverts. `beforeSwap` with `BEFORE_SWAP_RETURNS_DELTA` calls the core and returns the delta.

**D108 — The vpAMM door.** One `vpAMMHook`, a singleton: it holds no per-pool state beyond the
immutable core. `beforeInitialize` reverts unless the sender is the core's bound factory, so no
one can open a currency's vpAMM (whose FT and RT addresses follow from the factory's nonce) before
genesis does. `beforeSwap` and `beforeAddLiquidity` revert unless the sender is MetaVifi.
`beforeDonate` refuses every sender. Removal needs no check, since only a position's owner can
shrink it. With the door and the core as
sole owner, RT only ever rests in the PoolManager or the core, so RT needs no transfer
restriction.

**D109 — MetaVifi owns the vpAMM position.** It calls `PoolManager.modifyLiquidity` itself, salt
`0`, inside VifiKeeper's lock. PositionManager, the NFT and `Currency.tokenId` leave the core.
Reads key the position to `address(this)`. The factory already refuses a nonzero vpAMM fee and
the vpAMM door refuses every donation (D108), so `feesAccrued` is always zero and `_feesOwed`
stays a zero read.

**D110 — A swap exit pays from idle first, then the AYC venue (amended 2026-09-27).**
`contraction`, exact-in and exact-out, the OTC reverse leg and a dust exit pay USDC out of the
core's idle balance and withdraw any shortfall from the AYC venue, through the same `_fund` and
`_bookFriction` that `drawFloat`, `claimFiat` and `claimRent` use: the venue's rounding is booked
against `A_U`. This follows canon mechanism-mechanics/vault.md `:87` ("a contraction swap short of
custody USDC settles via the PSM"). The venue call runs inside the swapper's lock and under the
core's shared reentrancy guard, so its gas and its failures land on the swap. A venue that cannot
deliver the shortfall reverts `VenueCannotPay(idle, owed, reason)`, and so does every other
`_fund` caller; a round trip whose friction exceeds `A_U` reverts `FrictionExceedsFloat`, as
`drawFloat` does. V4Quoter runs the same path, so a quote equals execution when the venue is drawn.
*Supersedes the original D110 (2026-09-24): "No yield-venue call inside a swap", which paid from
idle only and reverted `InsufficientIdle` when idle was short. `InsufficientIdle` is removed.* The
buffer floor (vault.md Layer 2) bounds deployments and stays with the vault vertical.

**D111 — Leftover FT on exit sweeps to Z_F.** Canon core-maths `:371` (Remark 4) already says so;
the refund to the recipient was the drift. An exact-in swap has one output, so the refund had
nowhere to go.

**D112 — VifiKeeper, and how the core admits it.** VifiKeeper holds every gated or pool-touching
operation's entry point. Its gated entries are `restricted` by VifiGovernance with the role the
core used before (`createCurrency` Curator; `addDepth`/`removeDepth` Allocator). MetaVifi admits
VifiKeeper through a new AccessManager role, `KEEPER_ROLE`, granted only to VifiKeeper and
administered by Admin. The core's code never names VifiKeeper. `KEEPER_ROLE` is a contract
executor, not a sixth canon principal.

**D113 — The governance door keeps its name.** `declareTermination` stays on both layers.
`VifiKeeper.declareTermination` requires `isCurator(msg.sender)` and emits
`TerminationDeclared(id, curator)`, so the chain still shows which two roles acted (D74). The core's
copy requires `KEEPER_ROLE` and the Guardian's cosign. The Guardian still cosigns directly on the
core; a timestamp write needs no lock.

**D114 — The rule door keeps #189's property through a fresh lock.** `enforceTermination` can no
longer refuse every open lock, because VifiKeeper's own lock is open when it runs. The core admits
it only from `KEEPER_ROLE`, and `VifiKeeper.enforceTermination` opens a fresh lock for that one
call. `PoolManager.unlock` refuses to open inside another lock, so nothing can swap before the θ
read. With the vpAMM door, outsiders cannot swap the vpAMM directly, but a VARQ swap still moves it
(the core swaps it on the swapper's behalf); the fresh keeper lock is what keeps a θ read from
following that swap in the same lock. `realizeForLoss` and
`markYield` take the same route: they can run the raise, which unwinds depth and prices the
collateral door off live reserves, so the core admits them only from `KEEPER_ROLE`, and
`VifiKeeper.realizeForLoss` and `VifiKeeper.markYield` stay permissionless behind a fresh lock.

**D115 — ssAMMHook never unlocks.** It overrides `BaseCustomCurve._modifyLiquidity` to settle and
take inline (the body of `BaseCustomCurve.unlockCallback`), and its `unlockCallback` reverts.
`addLiquidity`, `requestRemoveLiquidity`, `removeLiquidity` and `claimBook` accept only MetaVifi,
which accepts them only from VifiKeeper. VifiKeeper sets the owner to its own `msg.sender`, and the
hook keys shares, rent checkpoints and pending exits to that owner, never to its own `msg.sender`.

**D116 — One liquidity path, and seed at birth.** `seedCurrencyStableLeg` is deleted.
`VifiKeeper.createCurrency` registers the currency and, in the same lock, calls the ordinary
`MetaVifi.addLiquidity` with the issuer as owner: W_F comes from the core (minted at registration
and held, not sent to the issuer) and the cNGN leg from the issuer, who approves VifiKeeper
beforehand. S_G > 0 from birth (canon core-maths `:532`).

**D117 — The commitment lock is canon's τ, per currency.** Exit is two steps:
`requestRemoveLiquidity` settles rent, moves shares out of S_G (rent stops) into a pending balance
that still owns reserves, and sets `unlockAt = now + τ`; `removeLiquidity` pays the pending shares'
pro-rata reserves after τ (canon core-maths `:514-515`, `:536`). τ is `[currency.ssamm]
commitment_lock` in `config/<ccy>.config.toml`, in seconds, an immutable ssAMMHook constructor
argument like `amplification`. The factory refuses a hook whose τ is under 1 day. `claimBook`
(after termination) takes active and pending shares at once, with no τ.

**D118 — Share supply for pricing versus rent.** `totalShares` stays S_G, the rent denominator
MetaVifi's fee split reads. Share pricing and pro-rata payouts use `totalShares + totalPending`,
since pending shares still own reserves.

**D119 — An OTC remainder goes through the normal path (ruled 24 September).** When OTC fills
only part of a swap, the unfilled remainder runs through ordinary expansion or contraction in the
same call, and the swap returns one output. #177's per-swap refund is removed. This follows canon
mechanism-mechanics/varq.md `:213` ("remainder to the vpAMM"); architecture-map G-34's "return the
unfilled remainder" is amended in a companion specs PR. `OtcLib` stops moving tokens: the core
collects the whole input through the callback and delivers the whole output once.

## Out of scope

- The vault vertical: `deployIdle`'s bound, canon's buffer floor, `marksClean`. (Refilling a swap
  exit from the venue moved in scope with D110's 2026-09-27 amendment.)
- Exact-out maths (D106; since landed as D120-D126).
- Multi-wrapper books.
