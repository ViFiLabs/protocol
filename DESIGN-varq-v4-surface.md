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
shrink it. With the door and the core as sole owner, RT only ever rests in the PoolManager or the
core, so RT needs no transfer restriction. *Interim:* `beforeSwap` also admits `MetaVifi.router()`,
because ViFiRouter makes the vpAMM swap itself until part 4 moves the swap into the core and
removes the exception.

**D109 — MetaVifi owns the vpAMM position.** It calls `PoolManager.modifyLiquidity` itself, salt
`0`, inside VifiKeeper's lock. PositionManager, the NFT and `Currency.tokenId` leave the core.
Reads key the position to `address(this)`. The factory already refuses a nonzero vpAMM fee and
the vpAMM door refuses every donation (D108), so `feesAccrued` is always zero and `_feesOwed`
stays a zero read.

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
read. With the vpAMM door, outsiders cannot swap the vpAMM directly, but a routed swap still moves
it; the fresh keeper lock is what keeps a θ read from following that swap in the same lock.
`realizeForLoss` and `markYield` take the same route: they can run the raise, which unwinds depth
and prices the collateral door off live reserves, so the core admits them only from
`KEEPER_ROLE`, and `VifiKeeper.realizeForLoss` and `VifiKeeper.markYield` stay permissionless
behind a fresh lock.
