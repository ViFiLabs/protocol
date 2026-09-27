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
computed in closed form with every rounding step against the swapper, so its executed output is
at least the request; it is not searched for the least integer input. This is v4's own
convention: `SwapMath` sizes an exact-out step by directed rounding (`getNextSqrtPriceFromOutput`,
`getAmount{0,1}Delta` rounding up) and does not promise the least input either.

The overcharge against the least integer input is bounded. An expansion's input is at most 2 raw
USDC units over the least at `gamma = 0`, and at most 4 at any `gamma <= MAX_GAMMA` (5%): the
sizing lands at most two net units over the least net (D122), and the ceiling gross-up of a net
`n + 2` is at most 4 grosses over the least gross of `n` (D121). A contraction's gross `Delta_U`
is at most 2 raw units over the least (D121), which the fee books. What the rounding
over-produces never reaches the swapper and never leaves the books:

- FT over-produced by an expansion sweeps to `Z_F` (D111's rule, applied to entry).
- USDC over-produced by a contraction's VARQ leg is fee: the leg books `fee = redeemed - U*`,
  which is at least `floor(redeemed*gamma)` and at most one raw unit over it, so the extra goes
  to `Q_U`/`B_U` through `_splitFee` like the rest of the fee.
- The exercise leg charges `ceil(optR*S_F/S_R)` of FT and burns `floor(optR*P)` with `P`
  floored (the burn exact-in already performs); the difference sweeps to `Z_F`. Charging off the
  floored `P` instead would undercharge by up to a wei per R exercised, which a round trip of
  exact-in expansion then exact-out contraction measured as the protocol losing a few thousand wei.
- An OTC fill's surplus returns to the book it came from: FT to `Z_F`, USDC to `H_U`.

A zero `amountSpecified` still reverts `ZeroAmount`.

## D121 - Gross-up by gamma

Both directions need a gross `G` with `net(G) >= n`, and take the single ceiling:

```
G = ceil(n*1e18 / (1e18 - gamma))
```

`net(G) = G - floor(G*gamma) >= G(1 - gamma) >= n` because `fee` floors, so the ceiling always
suffices. It is not always the least such gross: where the fee's floor steps, the net stays flat
for one gross, and the least gross can sit one or two below the ceiling. So
`G - least <= 2` at `gamma <= 5%` (`G - least < 1/(1 - gamma) + 1`, and brute force over nets
and fees reaches 2), and the fee `G - n` is at most `floor(G*gamma) + 1`. At `gamma = 0`,
`G = n`. This is canon Remark 4's `Delta^opt_R = Delta^out_U/(1 - gamma)` in integers.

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

Given the FT target `F*` for the VARQ leg (after OTC, D124), find a gross `G` whose exact-in
output is at least `F*`, in closed form and within a few raw units of the least (D120).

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

When the test picks branch B the sizing takes `max(u_A, u_B)`. Past the threshold branch A's
curve lies above branch B's, so `u_A <= u_B` and the max is `u_B`; a rounded-up `u_A` that
straddles the threshold while the real root sits just below it keeps `u_A`, which is still at or
over the real root. Either way the result is never under the real root.

**Rounding.** Every step of the closed form rounds against the swapper. The virtual reserves round
R's side up and F's side down, which can only lower the curve. In the root, `a` and the positive
part of `b` floor, the negative part of `b` and `|c|` ceil, the square root floors in the
denominator of the `b >= 0` form and rounds up in the numerator of the other, and both divisions
ceil. So `u` is at or over the real root of the real curve, and `ceil(u/1e12)` raw units reach the
target on that curve.

**The padding lemma.** Execution can only fall short of the real curve, and by less than one raw
unit's yield, so the sizing adds `PAD = 1` raw unit and checks nothing:

```
n = ceil(u/1e12) + PAD;   G = gross-up(n)   (D121)
```

Execution's shortfall against the real curve at the same net:

- `Delta_F = floor(u O)`: under 1 wei FT.
- `Delta_R = floor(u lambda)` and I2's cap: under 1 wei R, worth at most the vpAMM price in FT.
- `Pool.swap`: each step rounds its price move and its output against the swapper, a wei or two
  per tick-bitmap word boundary plus a wei of R input, at most ~116 boundaries in a full-range
  pool, and one Q96 unit of price, which is `L/2^96` or `Y_F/sqrtP` wei.

Genesis seeds the vpAMM at the premium `I_R`, under `O_R` by Proposition 7(iii), so the price term
is a few thousand wei at NGN's scale and the whole shortfall is well under `1e8` wei FT. One raw
USDC unit adds at least `O*1e12/1e18` wei FT through the direct mint alone: about `1.3e15` for
NGN and `6.8e12` near par. So `ceil(u/1e12) + 1` always clears the target. The closed form's own
rounding is not in that budget: it moves `u` up, never down.

**Overcharge.** The least net that clears, `n_min`, is at least `ceil(u_real/1e12)`, and the closed
form's `u` is over `u_real` by rounding far under one raw unit. So `n <= n_min + 2`, and
`n <= n_min + 1` unless `u_real` sits within that rounding of a raw-unit boundary. With D121 the
gross is at most 2 over the least at `gamma = 0` and 4 at `gamma <= 5%` (D120).

**Execution.** `G` runs the unchanged exact-in mint and swap. The executed output
`Delta_F + swapF` is asserted `>= F*` (`ExactOutShortfall` otherwise; the lemma makes it a guard,
not a path), the swapper receives exactly `F*`, and `Delta_F + swapF - F*` sweeps to `Z_F`.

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
redeemed = G(U*)                         (D121: ceil(U*/(1-gamma)), so net(redeemed) >= U*)
fee      = redeemed - U*                 (floor(redeemed*gamma) to one over it; D120)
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

The caps are the only bounds either mode sees, and each checks only the book its fill drains
(`otc.md` section 5.3). The forward cap sells `Z_F` down to `floorZF x genesis Z_F` and no
further, so a `Z_F` at or under its floor fills nothing. The reverse fill only raises `Z_F`, so no
floor blocks it and the Hub's cash is its one cap. Neither fill moves `Z_R`, and its floor's level
is `floorZR x genesis Z_R = 0` at canon's genesis, so that dial is recorded but not read.

Consistency with exact-in: a clipped exact-out fill is exactly the fill exact-in makes at the same
cap, and the VARQ remainder is the D122/D123 inverse of the exact-in remainder. So
`exactIn(exactOutInput(F*)) >= F*` holds leg by leg.

Both legs use D121's single ceiling, so neither runs a loop. An unclipped fill can ask a raw unit
or two more than the least gross that fills the target; the surplus returns to the book it came
from, as above.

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
`MetaVifi` 20,286 B, `MetaVifiHarness` 20,395 B, `VARQLib` 12,119 B, `OtcLib` 5,419 B, `VARQHook`
4,777 B. The exact-in expansion through the Universal Router costs 1,416 gas more (the OTC branch
is now reached through `VARQLib.forward`); the exact-in contraction costs 652 less.

Re-measured after the closed-form exact-out (D120-D122, no walk): `VARQLib` 11,079 B (1,040 less),
`OtcLib` 5,325 B (94 less); `MetaVifi`, `MetaVifiHarness` and `VARQHook` unchanged. Through the
Universal Router the exact-out expansion costs 3,729 gas less and the exact-out contraction 332
less. The exact-in expansion is unchanged to the gas; the exact-in contraction costs 3 gas more,
the via-IR optimizer laying out `VARQLib` differently around code it no longer holds, with every
output unchanged.

Re-measured after D110's 2026-09-27 amendment, which moves the contraction's payout and P step
back to `MetaVifi.contraction` so it can pay through `_fund`: `MetaVifi` 20,444 B (158 more),
`MetaVifiHarness` 20,553 B (158 more), `VARQLib` 10,262 B (817 less); `OtcLib` and `VARQHook`
unchanged. Through the Universal Router the exact-in contraction costs 426 gas less and the
exact-out contraction 351 less, with idle covering the payout; both expansions cost 14 less.
