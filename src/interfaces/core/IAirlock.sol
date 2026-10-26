// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for how the core moves dollars between the float, each currency's hub, and its convergence purse
interface IAirlock {
    /// @notice Canon's float leg `A_U -> H_U` (`core-maths.md:417`): commits float to one
    /// currency's hub, where it is allocated to that VFE but not yet deployed.
    /// @dev THE ROW IS `(0, 0, 0, 0, +d | 0, +d)` AND IT IS `M_U`-NEUTRAL, not an FSM edge.
    /// `Delta H_U = +d` and `Delta E_U = +d` for this VFE, `Delta A_U = -d` for the
    /// singleton, and every other column is zero — no supply moves, no position moves, no
    /// dollar leaves this contract. The USDC balance is untouched on purpose: this is a
    /// RECLASSIFICATION, the same shape as `registerCurrency`'s `aU -> sU` line, and a
    /// version that transferred anything would be booking a location change as a payment.
    /// @dev `navL()` CANNOT MOVE ACROSS THIS CALL, and that is the property worth stating
    /// at the ABI rather than in a test alone. `navL()` sums `aU` plus, per currency,
    /// `hU + (position + parked)/1e12`; this subtracts `amount` from the first term and adds
    /// exactly `amount` to the second, both in the same 6-dp domain with no division
    /// between them. A hub in WAD, or a hub `navL()` did not read, would make committing
    /// float either destroy or invent vault equity — which is precisely the defect the
    /// buffer's old home in `aU` did not have and any careless split would introduce.
    /// @dev BOUNDED BY `deployableFloat()`, after reservations and the float buffer, and reverting with
    /// the same `DrawExceedsMax` rather than a near-duplicate error: the float is a single
    /// ledger and this is a third claim on it, alongside `drawFloat` and
    /// `registerCurrency`. No `_makeDeliverable` call and no friction line, because no dollars leave —
    /// `_makeDeliverable` exists to make the ASSETS follow a bucket out of the contract, and nothing
    /// here goes out.
    /// @dev ALLOCATOR-GATED, NOT `onlyVault`. Canon's actor for this row is the
    /// Allocator (`core-maths.md:605`), and `VifiGovernance.bindMetaVifi` maps this door to that
    /// role. It is an OPERATION rather than a pointer, as `deployIdle` is, so it is not once-only.
    /// `onlyVault` would be the wrong reading — that gate
    /// exists to make `vifiUSDC` the only thing that can move float IN AND OUT of the
    /// protocol, and this moves float neither in nor out.
    /// @dev THE BODY IS `AirlockLib.pushToHub`, DELEGATECALLED, and the float comes back as a
    /// return value because Solidity takes a storage pointer only to a reference type -- `aU` is
    /// a bare `uint256`, so this line is what writes it. Dropping the assignment compiles.
    function pushToHub(bytes32 id, uint256 amount) external;

    /// @notice Canon's float leg in the other direction, `H_U -> A_U` (`core-maths.md:417`):
    /// returns undeployed hub capital to the float.
    /// @dev THE EXACT MIRROR OF `pushToHub`, row `(0, 0, 0, 0, -d | 0, -d)`, and it is the
    /// half that carries canon's ACCESS INVARIANT (`core-maths.md:423`): "vifiUSDC redeems
    /// from `A_U` only; value committed to a VFE returns to the float solely via
    /// `H_U -> A_U`". This function is that sole door. Its existence is what makes the
    /// bound in `pushToHub` a commitment rather than a one-way loss.
    /// @dev THE BOUND IS `c.hU` AND NOTHING ELSE. Only capital sitting in THIS currency's
    /// hub may return; a pull that read the singleton, or that fell back to another
    /// currency's hub, would let one VFE's committed capital be withdrawn against another's
    /// books. `PullExceedsHub` names both sides so the refusal is legible rather than an
    /// underflow panic.
    /// @dev `navL()` IS UNCHANGED HERE FOR THE SAME REASON IT IS IN `pushToHub`, with the
    /// signs reversed — which makes a push/pull round trip exactly `navL()`-neutral and
    /// `aU`-restoring, not merely approximately so: both legs are integer 6-dp moves with
    /// no rounding anywhere on the path.
    /// @dev THE BODY IS `AirlockLib.pullFromHub`, DELEGATECALLED, with the `aU` write-back
    /// `pushToHub` describes -- the same hazard with the sign reversed.
    function pullFromHub(bytes32 id, uint256 amount) external;

    /// @notice Canon's P6 (`core-maths.md:420`), the airlock's deploy leg `H_U -> C_U`:
    /// moves `d` dollars out of this currency's hub and into its convergence purse, where
    /// they can pay for repricing.
    /// @dev THE ROW IS `(+d, 0, 0, 0, -d | +d, 0)` (`core-maths.md:602`) AND IT IS
    /// `E_U`-NEUTRAL. `Delta S_U = +d` against `Delta H_U = -d`, so the four-term escrow
    /// identity `E_U = S_U + Q_U + B_U + H_U` (`:147`) closes at zero. `Delta C_U = +d`
    /// follows from the identity rather than from a second write — see `cU` below — which is
    /// why there is no `c.cU` line here and why there could not be one that stayed honest.
    /// @dev THE `E_U`-NEUTRAL SUM IS `sU + hU`, NOT `sU + hU + cU`. `C_U` is not a fifth
    /// bucket: canon defines it as the derived over-collateralization `C_U = S_U - S_R`
    /// (`core-maths.md:72`, `:100`, `:149`) and deliberately leaves it OUT of the four-term
    /// escrow, which is why Theorem 1's table prints it after the bar rather than inside
    /// the identity being conserved (`:596`). A sum that added `cU` to `sU` would count the
    /// same dollars twice and move by `+d` across this call.
    /// @dev `navL()` CANNOT MOVE ACROSS THIS CALL, for `pushToHub`'s reason with the buckets
    /// swapped: `navL()` adds `hU` and `C_U` per currency, both at par and both outside the
    /// `USDC_TO_WAD` truncation the two marks share, so `-d` on the first and `+d` on the
    /// second cancel exactly with no rounding anywhere on the path.
    /// @dev GATED, unlike `convertExcessHeadroom` below, and canon draws that line itself. P6's
    /// actor column is **governance** (`:602`) because the deploy is "a *spend* of the capital
    /// owners' money in defense of a strengthening currency, gated accordingly" (`:420`); P5's is
    /// a keeper. The gate is canon's own `onlyAllocatorWithinCapOrCurator`: the Allocator within
    /// the defend cap, the Curator above it. The selector stays mapped to the Allocator in
    /// `VifiGovernance.bindMetaVifi`; the Curator's pass lives in the modifier.
    /// @dev BOUNDED BY `c.hU` AND REVERTING `PullExceedsHub`, the third claim on the one hub
    /// ledger after `pullFromHub` and `addDepth`, and reusing their error for the same reason
    /// they share it rather than a near-duplicate.
    /// @dev THE BODY IS `AirlockLib.deployHubToHeadroom`, DELEGATECALLED. No `aU` here: P6 moves
    /// two buckets of the same VFE and never touches the float.
    function deployHubToHeadroom(bytes32 id, uint256 d) external;

    /// @notice Canon's P5 (`core-maths.md:419`), the airlock's convert leg `C_U -> H_U`:
    /// harvests the purse's excess over the reserve-ratio cap back to the hub, where it is
    /// withdrawable through `pullFromHub`. Reverts when the currency is inside its cap.
    /// @dev THE ROW IS `(-e, 0, 0, 0, +e | -e, 0)` (`core-maths.md:601`), the exact mirror of
    /// P6 and `E_U`-neutral on the same `sU + hU` sum.
    /// @dev THE THRESHOLD IS COMPUTABLE HERE FOR THE FIRST TIME. Canon harvests
    /// `e = C_U - (RR^max - 1) S_R` when `RR = S_U/S_R > RR^max`; both `C_U` and `RR` read on
    /// `S_R`, which this contract only started being able to name against `S_U` once the
    /// airlock separated the buckets. Substituting `C_U = S_U - S_R` collapses the harvest to
    /// `e = S_U - RR^max * S_R` — algebraically canon's expression, with no intermediate that
    /// can underflow when `RR < 1` and no second reading of `S_R`.
    /// @dev THE RETAINED LEG ROUNDS UP, so the purse is left at or ABOVE the cap and never a
    /// unit under it. Favour-the-protocol per this file's convention, and here that direction
    /// is the repricing capacity of a live currency rather than dust: a floor would harvest
    /// one unit too much on every call that does not divide exactly.
    /// @dev PERMISSIONLESS, AND THAT IS CANON'S OWN WORD FOR IT rather than a convenience.
    /// The P5 row's actor is a **keeper** and canon spells out why — "mechanical, a cap not a
    /// judgment" (`core-maths.md:419`): the judgment is `RR^max`, fixed at construction, and
    /// what is left is arithmetic anyone may run. AGENTS.md section 6 says permissionless
    /// keeper entry points carry no gate, and `VifiKeeper.markYield` takes that shape too. The
    /// call is `navL()`-neutral and `E_U`-neutral, so there is nothing to grief: it moves
    /// dollars between two buckets of the same VFE, both marked at par, and can only fire
    /// above a cap it cannot itself move.
    /// @dev `S_R = 0` IS NOT A SPECIAL CASE AND IS NOT GUARDED. With no redemption tokens
    /// outstanding the cap retains `RR^max * 0 = 0` and the whole escrow is excess — canon's
    /// formula evaluated at the boundary, not an approximation of it. `rr(id)` reports that
    /// state as `type(uint256).max`, which is only ever an error payload here.
    /// @dev THE BODY IS `AirlockLib.convertExcessHeadroom`, DELEGATECALLED. `rrMax` is passed in
    /// because a delegatecalled library cannot read this contract's immutables, and the refusal's
    /// `rr` term is computed off the entry the door already resolved rather than through the
    /// public getter -- the same number, since `rr(id)`'s only other work is the `_currency`
    /// lookup this door has already paid for.
    function convertExcessHeadroom(bytes32 id) external returns (uint256 e);

    /// @notice The live Allocator defend cap as a share of `E_U`, bps. At or under canon's 25%.
    function defendCapBps() external view returns (uint256);

    /// @notice The window that cap is measured over, seconds.
    function defendWindow() external view returns (uint256);

    /// @notice P6 spent by the Allocator inside the current defend window, USDC 6 dp.
    function defendSpentOf(bytes32 id) external view returns (uint256);

    /// @notice Canon's `RR^max` (`core-maths.md:419`), WAD: the reserve ratio `RR = S_U/S_R`
    /// above which `convertExcessHeadroom` (P5) harvests the excess back to the hub.
    /// @dev IT IS A PROFIT-HARVEST THRESHOLD, NOT A SAFETY PARAMETER, and canon says so in
    /// those words (`core-maths.md:650`, user-approved 2026-07-04): it is "the level above
    /// which marginal inflow (P4 yield, the P1 `(1-lambda)` slice) overflows to `H_U` — the
    /// point where the protocol stops padding the repricing budget and starts realizing the
    /// devaluation as market-maker profit", with "no adequacy constraint on the other side"
    /// because a drained buffer lands in s4's graceful posture rather than in insolvency. A
    /// cap that a fresh genesis already sits above is therefore a policy choice and not a
    /// misconfiguration — at `zeta` the genesis ratio is `1/(1-zeta)` by Definition 10.
    /// @dev A CONSTRUCTOR IMMUTABLE RATHER THAN A GOVERNED SETTER, and that is the scope
    /// boundary rather than a claim about canon. Canon calls the convert leg "keeper —
    /// mechanical, a cap not a judgment" (`core-maths.md:419`), which makes `RR^max` the
    /// judgment: a Curator parameter inside deploy-time bounds (Definition 6). The governance
    /// layer gates doors but adds no parameter setter, so the parameter is still frozen at
    /// construction; a Curator-gated setter for it is not built.
    /// @dev FLOORED AT WAD BY THE CONSTRUCTOR. Canon's I2 makes `RR = 1` a floor and not a
    /// band ("the pause cannot re-arm below `RR = 1`", `core-maths.md:236`), so a cap under
    /// par would have P5 harvest the convergence purse past empty and into the escrow
    /// standing behind live claims.
    function rrMax() external view returns (uint256);
}
