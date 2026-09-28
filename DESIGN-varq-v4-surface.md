# VARQ on Uniswap v4 — swaps through a stock Universal Router, genesis through one keeper

*Extends [`DESIGN.md`](DESIGN.md), [`DESIGN-termination.md`](DESIGN-termination.md) and
[`DESIGN-createCurrency.md`](DESIGN-createCurrency.md). Decisions continue at D104. Rulings were
made on 23–24 September 2026 against `main`, and reconciled with `main` at `f93f5a1` (after #177
OTC and #181 termination). This part (2 of 6, recut from #214) records D104 in its interim form
and D108, D109, D112, D113 and D114. The later parts add the rest.*

## Why

Every PoolManager touch that is not a swap (genesis, depth, realization, termination) moves behind
one lock opener, so the core never unlocks. The core holds its vpAMM position on the PoolManager
directly, and the vpAMM gets a door so that the core's position is the pool's only liquidity.

## The shape

```
Swaps     EOA → ViFiRouter ──unlock──▶ PoolManager
                                    ├─ swap(vpAMM)  → vpAMMHook.beforeSwap (admits the router, for now)
                                    └─ swap(ssAMM)  → ssAMMHook.beforeSwap
Everything else   Safe / anyone → VifiKeeper ──unlock──▶ PoolManager ─▶ VifiKeeper.unlockCallback
                                    ├─ ViFiFactory.createCurrency → MetaVifi.registerCurrency
                                    ├─ MetaVifi.addDepth / removeDepth / realizeForLoss / markYield
                                    └─ MetaVifi.declareTermination / enforceTermination
```

## Decisions

**D104 — Two lock openers, and only two (interim).** VifiKeeper opens the lock for everything that
is not a swap. Swap locks stay with ViFiRouter until the VARQ pool lands in part 5, when the
Universal Router takes them over. MetaVifi and every ViFi hook assume a lock is already open; none
of them calls `PoolManager.unlock` or implements `unlockCallback`. No function has an "InLock"
twin.

**D108 — The vpAMM door.** One `vpAMMHook`, a singleton: it holds no per-pool state beyond the
immutable core. `beforeInitialize` reverts unless the sender is the core's bound factory, so no
one can open a currency's vpAMM (whose FT and RT addresses follow from the factory's nonce) before
genesis does. `beforeSwap` and `beforeAddLiquidity` revert unless the sender is MetaVifi.
`beforeDonate` refuses every sender. Removal needs no check, since only a position's owner can
shrink it. With the door and the core as sole owner, no other position can take RT out of the
vpAMM, so RT needs no transfer restriction. That is not a guarantee that RT only ever rests in the
PoolManager or the core: Uniswap's protocol-fee controller can set a protocol fee on the vpAMM key
and collect RT, after which `assertRLocation` fails for good. #179's `X_R` ledger addresses that.
*Interim:* `beforeSwap` also admits `MetaVifi.router()`, because ViFiRouter makes the vpAMM swap
itself until part 4 moves the swap into the core and removes the exception.

**D109 — MetaVifi owns the vpAMM position.** It calls `PoolManager.modifyLiquidity` itself, salt
`0`, inside VifiKeeper's lock. PositionManager, the NFT and `Currency.tokenId` leave the core.
Reads key the position to `address(this)`. The factory already refuses a nonzero vpAMM fee and
the vpAMM door refuses every donation (D108), so `feesAccrued` is always zero and `_feesOwed`
stays a zero read.

**D112 — VifiKeeper, and how the core admits it.** VifiKeeper holds every gated or pool-touching
operation's entry point. Its gated entries are `restricted` by VifiGovernance with the role the
core used before (`createCurrency` Curator; `addDepth`/`removeDepth` Allocator). *Amended
2026-09-28:* MetaVifi admits VifiKeeper by address. A one-shot, Admin-gated `setKeeper`, the same
shape as `setFactory` and `setRouter`, binds it, and nothing may re-point it. The six keeper doors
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
read in the same lock. A swap in an earlier lock of the same transaction still moves the read;
that residual of #189 is open. With the vpAMM door, outsiders cannot swap the vpAMM directly, but
a routed swap still moves it; the fresh keeper lock is what keeps a θ read from following that
swap in the same lock.
`realizeForLoss` and `markYield` take the same route: they can run the raise, which unwinds depth
and prices the collateral door off live reserves, so the core admits them only from the bound
keeper, and `VifiKeeper.realizeForLoss` and `VifiKeeper.markYield` stay permissionless behind a
fresh lock, so nothing can move the vpAMM ahead of their reads in the same lock.
