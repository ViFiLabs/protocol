# VARQ exact-in and exact-out, both directions

*Extends [`DESIGN-varq-v4-surface.md`](DESIGN-varq-v4-surface.md). Decisions continue at D120 and
replace D106's stub. Canon: `core-maths.md` §5.1 (P1, `:303`), Definition 6 (I2, `:231`),
Definition 7 and the P2 flow (`:317-357`), Remark 4 (`:371`). The reference model is
`vifi-msml-v2` (`src/Implementations/Python/Policies/Core.py` `expansion_p1_policy`,
`contraction_p2_policy`; `engine.py` `budget_split`, `x_root`).*

## Notation

All amounts are the code's integers. USDC is 6 dp; FT, RT, prices and rates are WAD.
`1e12` is `USDC_TO_WAD`. `floor` and `ceil` are integer division rounding down and up.

| Symbol | Code | Meaning |
|---|---|---|
| `G` | `usdcIn` | gross USDC in (canon `Delta^in_U`) |
| `n` | `usdcIn - fee` | net USDC (canon `Delta_U`), 6 dp |
| `u` | `deltaU = n*1e12` | net USDC in WAD |
| `O` | `rateSource.rate()` | `O_R` |
| `lambda` | `_lambda(c, O)` | the funding rate, s4 clamp included |
| `B` | `_headroom(c)*1e12` | I2's budget `C_U`, WAD |
| `X`, `Y` | vpAMM | R and F reserves of the vpAMM |
| `P` | `S_F*1e18/S_R` floored | `P_R` |
| `gamma` | `c.gamma` | fee rate, WAD |

`fee(G) = floor(G*gamma/1e18)` and `net(G) = G - fee(G)` everywhere, as `_mint`, `_exit` and
`OtcLib` already compute it.

## D120 - Exact-out is exact on the output, rounds the input up, and books the rounding

An exact-out swap delivers exactly the requested output: the VARQ hook's specified delta must
equal `amountSpecified` or v4 reverts `HookDeltaExceedsSwapAmount` (an exact-out hook delta may
not exceed the request) or leaves a remainder for the empty pool to swap to nothing. The input is
the least integer input whose executed output is at least the request; every rounding step goes
against the swapper. What the rounding over-produces never reaches the swapper and never leaves
the books:

- FT over-produced by an expansion sweeps to `Z_F` (D111's rule, applied to entry).
- USDC over-produced by a contraction's VARQ leg is fee: the leg books `fee = redeemed - U*`,
  which is at least `floor(redeemed*gamma)`, so the extra raw unit goes to `Q_U`/`B_U` through
  `_splitFee` like the rest of the fee.
- The exercise leg charges `ceil(optR*S_F/S_R)` of FT and burns `floor(optR*P)` with `P`
  floored (the burn exact-in already performs); the difference sweeps to `Z_F`. Charging off the
  floored `P` instead would undercharge by up to a wei per R exercised, which a round trip of
  exact-in expansion then exact-out contraction measured as the protocol losing a few thousand wei.
- An OTC fill's surplus returns to the book it came from: FT to `Z_F`, USDC to `H_U`.

A zero `amountSpecified` still reverts `ZeroAmount`.

## D121 - Gross-up by gamma

Both directions need the least `G` with `net(G) >= n`:

```
G = ceil(n*1e18 / (1e18 - gamma));   while net(G - 1) >= n: G = G - 1
```

`net(G) >= G(1 - gamma) >= n` because `fee` floors. The ceiling can overshoot where the fee's
floor steps, which leaves the net flat for one gross, so the walk steps down while the net still
reaches `n`. `net` never falls as `G` rises, so the first shortfall ends it, and at
`gamma <= 5%` the floor steps at most once in 20 grosses: the walk is a step or two. At
`gamma = 0`, `G = n`. This is canon Remark 4's `Delta^opt_R = Delta^out_U/(1 - gamma)` in
integers.

## Expansion, exact-in (unchanged)

The existing path, documented so exact-out can be checked against it:

```
fee = floor(G*gamma/1e18);  n = G - fee;  u = n*1e12
Delta_F = floor(u*O/1e18)
issued  = floor(u*lambda/1e18)
Delta_R = issued                     if lambda <= 1e18
        = issued                     if issued - u <= B
        = u + B                      otherwise (I2 binding; canon's split, summed)
swapF   = vpAMM exact-in output for Delta_R R, as Pool.swap computes it (fee 0)
FT out  = Delta_F + swapF (+ the OTC leg's FT, D119)
```

`lambda` is read before any effect, and the OTC leg changes neither supply nor `S_U`, so it
changes neither `lambda` nor `B`. MSML's `budget_split` swaps the two legs one after the other;
at a fee-free constant product the two swaps compose into one of the summed `Delta_R`, which is
what the code does.

## D122 - Expansion, exact-out

Given the FT target `F*` for the VARQ leg (after OTC, D124), find the least gross `G` whose
exact-in output is at least `F*`.

**The curve.** Over the pool's own full-range position, the vpAMM is a constant product on its
*virtual* reserves `X = L*2^96/sqrtP`, `Y = L*sqrtP/2^96` (oriented by which side R is), which is
what `Pool.swap` trades against. In reals, with `Delta_R = lambda' u + B'`,

```
F(u) = u O + Y (lambda' u + B') / (X + B' + lambda' u)
```

Setting `F(u) = F*` and multiplying out by `(W + lambda' u)`, `W = X + B'`:

```
O lambda' u^2 + [O W + lambda'(Y - F*)] u + (Y B' - F* W) = 0
```

**Two branches, at I2's threshold.**

- Branch A (`lambda <= 1`, or the budget does not bind): `lambda' = lambda`, `B' = 0`,
  so `a = O lambda`, `b = O X + lambda (Y - F*)`, `c = -F* X`.
- Branch B (budget binding): `lambda' = 1`, `B' = B`, so `a = O`, `b = O W + Y - F*`,
  `c = Y B - F* W`.

`F` is strictly increasing in `u` on both branches and continuous at the threshold
`u_c = B/(lambda - 1)`, where `lambda u_c = u_c + B`. So the branch is picked by solving branch A
and testing it the way `_fundedR` does: if `lambda > 1` and `floor(u_A lambda) - u_A > B`, the
target lies past the threshold and branch B's root is the answer. In both branches `c < 0`
(branch B: `F* > F(u_c) > Y B/(X + B)`), so `a > 0` and `c < 0` give exactly one positive root:

```
u = 2|c| / (b + sqrt(b^2 + 4a|c|))       if b >= 0   (no cancellation)
u = (sqrt(b^2 + 4a|c|) - b) / (2a)       if b <  0
```

**Rounding.** `u` rounds up at every step (the square root floors, which only enlarges `u`),
then `n = ceil(u/1e12)`. The candidate `n` is then checked in integers exactly as execution will
compute it: `Delta_F` and `Delta_R` by `_mintLegs`' own floors and I2 rule, `swapF` by v4's
`SqrtPriceMath` single step (`getNextSqrtPriceFromInput`, then `getAmount{0,1}Delta` rounding
down), and `n` rises one raw unit while `Delta_F + swapF < F* + SLACK`. `SLACK = 256` wei covers
the wei or two per tick-bitmap word boundary a real `Pool.swap` may lose to rounding at each step
(a full-range pool has at most ~116 word boundaries); it costs the swapper at most 2.56e-16 FT.
Then `G` is the gross-up of `n` (D121). Branch misclassification at the threshold only costs
iterations of the check, never correctness.

**Execution.** `G` runs the unchanged exact-in mint and swap. The executed output
`Delta_F + swapF` is asserted `>= F*` (`ExactOutShortfall` otherwise; unreachable when the check
above holds), the swapper receives exactly `F*`, and `Delta_F + swapF - F*` sweeps to `Z_F`.

## Contraction, exact-in (unchanged)

```
optR     = ExitMath.optimalR(exitF, X_R, Y_F, P)     (Definition 7, floored)
redeemed = floor(optR/1e12);  fee = floor(redeemed*gamma/1e18);  U out = redeemed - fee
fIn      = vpAMM exact-out input for optR R          (Pool.swap, rounds up)
required = floor(optR*P/1e18);  burn(required, optR);  Z_F += exitF - fIn - required
```

The body moves from `MetaVifi._exit` to `VARQLib.exit` (D126); not a line of it changes.

## D123 - Contraction, exact-out

Given the USDC target `U*` for the VARQ leg (after OTC, D124), canon Remark 4:

```
redeemed = G(U*)                         (D121: least redeemed with net(redeemed) >= U*)
fee      = redeemed - U*                 (>= floor(redeemed*gamma); D120)
optR     = redeemed * 1e12               (Delta_U = Delta^opt_R, 1 R is par 1 USD)
fIn      = vpAMM exact-out input for optR R, as Pool.swap computes it
FT in    = fIn + ceil(optR*S_F/S_R)
burn(floor(optR*P/1e18), optR);   Z_F += ceil(optR*S_F/S_R) - floor(optR*P/1e18)
```

This is Definition 7's identity read the other way: `Delta^exit_F = Y x/(X - x) + x P_R` with
`x = optR` fixed, so the refund is zero by construction and no quadratic is solved. `optR` must be
below `X_R`, or the vpAMM leg fills short and reverts `IncompleteFill`.

**Order.** The vpAMM swap runs first and leaves the core owing `fIn` FT to the PoolManager; the
core then asks its caller for the whole FT input through `varqCallback`, pays the PoolManager and
takes the R. The effects on `S_U`, `Q_U`, `B_U` and the rent index land before the callback, as on
exact-in.

**Round trip.** Exact-in of the same FT back through `optimalR` recovers at most `optR` (the root
floors) and so at most `U*`: rounding favours the protocol both ways.

## D124 - The OTC composite in exact-out (D119)

The OTC leg fills first, its capped share of the *output*, at the effective FMR `p`; the rest of
the output goes through the VARQ path. Exact-out asks OTC for the input that would fill the whole
output, and lets OTC's own cap clip it, so the fill is the same function exact-in runs:

- **Forward** (FT out `F*`): `n = ceil(F* 1e6/p)` raw USDC, `G = gross-up(n)` (D121), then
  `OtcLib.tryForward(G)`. Unclipped, it delivers `floor(n' 1e12 p/1e18) >= F*`; the surplus returns
  to `Z_F` and the VARQ leg gets 0. Clipped at the cap, it fills `cap` for `otcFt` and the VARQ leg
  gets `F* - otcFt`.
- **Reverse** (USDC out `U*`): `G = gross-up(U*)`, fiat `x = ceil(G p/1e6)`, then
  `OtcLib.tryReverse(x)`. Unclipped, it pays `>= U*`; the surplus returns to `H_U` and the VARQ leg
  gets 0. Clipped, it fills the Hub's cap for `otcUsdc` and the VARQ leg gets `U* - otcUsdc`.

Consistency with exact-in: a clipped exact-out fill is exactly the fill exact-in makes at the same
cap, and the VARQ remainder is the D122/D123 inverse of the exact-in remainder. So
`exactIn(exactOutInput(F*)) >= F*` holds leg by leg.

## D125 - The VARQ hook in exact-out

`_beforeSwap` follows `BaseCustomCurve._beforeSwap`'s exact-out convention: the specified
currency is the output, the delta is `toBeforeSwapDelta(-out, +in)`. With `amountSpecified = +F*`
and a specified delta of `-F*`, v4's `amountToSwap` is exactly 0 (`Hooks.beforeSwap` reverts
`HookDeltaExceedsSwapAmount` if it went negative), `Pool.swap` returns early, and the swapper's
delta is `(-in, +out)`. The hook still takes the input to the core inside `varqCallback` and
settles the output, so it ends with no balance and no open delta. V4Quoter's
`NotEnoughLiquidity` check (specified leg must equal the request) holds by D120.

## D126 - Where the code lives (EIP-170)

`MetaVifi` had 150 B of headroom and `MetaVifiHarness` 14 B. The new maths and branching sit in
external libraries:

- `VARQMath` holds the closed forms (internal, pure), inlined into `VARQLib`.
- `VARQLib.forward` runs the OTC branch and sizes the VARQ remainder for both modes; `expansion`
  keeps its mint and swap.
- `VARQLib.contraction` runs the whole contraction for both modes; `MetaVifi._exit` moves into it
  unchanged, which pays for the rest.
- `OtcLib.tryForwardExactOut` / `tryReverseExactOut` hold D124.
- `_lambda` and `_fundedR` keep their NatSpec in `MetaVifi` and their bodies move to `CoreLib`,
  so `VARQLib` sizes a mint with the one I2 rule the mint executes.

`VARQLib` now links `OtcLib`, like `TerminationLib` links `AirlockLib`. Measured after the move:
`MetaVifi` 20,286 B, `MetaVifiHarness` 20,395 B, `VARQLib` 12,289 B, `OtcLib` 5,419 B, `VARQHook`
4,777 B. The exact-in expansion through the Universal Router costs 1,505 gas more (the OTC branch
is now reached through `VARQLib.forward`); the exact-in contraction costs 474 less.
