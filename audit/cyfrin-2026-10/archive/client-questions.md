## How is arbitrage meant to bring the protocol rate back to the oracle rate, and who is meant to pay for it?

**Terms used below.**
- `oR`: the oracle rate, official fiat per $.
- `pR`: the protocol rate, FT supply ÷ RT supply (RT = redemption token, a $1 claim on the currency's escrow).
- `rho`: the vpAMM price, FT per RT.
- lambda = `pR` ÷ `oR`, the funding rate an expansion reads.
- Headroom: the escrow `sU` minus the RT supply. It is computed, not stored, and belongs to the vault.

**How we read the code, so you can correct us.**
- An expansion mints FT at `oR` and RT at lambda per dollar (`MetaVifi._mintLegs`). It sells the RT on the vpAMM, so
  a minter gets about `oR` + lambda·`rho` FT per $.
- A contraction buys RT on the vpAMM and exercises it at `pR`, so $1 out costs about `pR` + `rho` FT
  (`VARQLib._exit`). It leaves `pR` unchanged.
- So only expansions move `pR` toward `oR`. When the oracle moves, the two drift apart until enough is minted.
- The ssAMM (the Guarantors' FT/rwaFiat StableSwap pool) swaps FT ↔ rwaFiat (e.g. cNGN) at about 1:1. It charges no
  fee and reads neither rate (`ssAMMHook._getSwapFeeAmount` returns 0).
- `gamma` (the VARQ fee) is 0 in every currency config.

**What we see on each side of parity.**

| | lambda < 1: oracle above `pR` (currency weakened) | lambda > 1: oracle below `pR` (currency strengthened) |
|---|---|---|
| Protocol exit vs market | Better than market: it pays at the old, lower `pR` | Worse than market: it pays at the old, higher `pR` |
| Mint vs market | The minter gets slightly less FT than the market gives for the same dollar; the difference stays in the protocol as headroom | The minter gets more FT than the market gives for the same dollar; the vault's headroom pays for the extra |
| How an arbitrageur makes a profit | Expansion then contraction in one transaction. Or: buy rwaFiat outside → ssAMM to FT → contraction. The second one mints nothing, so it never closes the gap | Expansion then ssAMM to rwaFiat, sold outside. Holders also prefer the ssAMM to the protocol exit |
| Who pays that profit | Vault LPs: the escrow pays the exit at the old rate, which lowers the vault's value. FT holders who stay: each of their FT now redeems for fewer dollars. When the arbitrageur gets its FT from the ssAMM before exiting (rwaFiat in, FT out, then a contraction), the profit still comes from the escrow at the exit. The Guarantors only give up the chance to redeem that FT at the old rate themselves: at market value FT and rwaFiat are equal, so the 1:1 swap costs them nothing once the gap closes | Guarantors: they give rwaFiat for FT that the protocol's own exit values lower. The loss becomes real if they withdraw and redeem, or the currency terminates, before the gap closes; if they wait until the gap closes, FT is worth its market value again |

**Our questions.**
1. **The mechanism.** How is `pR` meant to return to `oR` after an oracle move, on each side of parity? Is it
   arbitrage across the VARQ pool, the ssAMM and the OTC desk? If so, who is expected to run it (the team, market
   makers, anyone), and through which paths? Is there anything else, off-chain or planned, that closes the gap?
2. **Who pays for bringing `pR` back to `oR`.** Is the arbitrageur meant to make a profit from the gap at all?
   If so, on each side of parity, who is meant to pay that profit: the FT holders who stay, the vault LPs, the
   Guarantors, or someone else? If not, how is the gap meant to be closed?
   - (a) lambda < 1: is it intended that a mint-then-contract round trip, or rwaFiat → ssAMM → contraction, pays the
     stale `pR` at the expense of vault LPs and staying holders?
   - (b) lambda > 1: is it intended that the ssAMM keeps FT = rwaFiat at 1:1 while the protocol values FT lower, so
     Guarantors absorb the gap? Is the lambda > 1 subsidy meant to reach a minter who exits straight to rwaFiat?
   - (c) Are the Allocator's `deployHubToHeadroom` ("defend") and the OTC desk meant to help here? If so, what does
     that mean for the hub and the vault: are they the ones meant to bear the cost of the arbitrage? The same question
     for the OTC desk, whose fills are paid from, and into, the hub.
3. **Vault LPs and the currencies' dollar backing.**
   - (a) Losses: are vault LPs expected to bear losses so that every currency stays fully backed, meaning every RT
     at $1 and circulating FT at its value in dollars? Does that include losses that come from rate lag and
     arbitrage, not only from venue losses?
   - (b) Surpluses: when a currency ends up with dollars above what backs it (headroom grown by mints at lambda < 1,
     FT parked by the core, escrow above the holders' claim at termination), should vault LPs receive that surplus?
     When, and through which path? Should FT holders or Guarantors share in it?

### Answer

---

## Next Question


### Answer

---

## Next Question


### Answer

---

