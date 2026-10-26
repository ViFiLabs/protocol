// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the core's protocol-wide dollar ledgers
interface ILedgers {
    /// @notice The float: undeployed USD, and the ceiling `maxDraw()` reports and
    /// `drawFloat` enforces.
    /// @dev `aU + Sum (sU + hU + qU + bU) == usdc.balanceOf(address(this))` always, over
    /// `currencies[id]`. putFloat/drawFloat move the balance and `aU` together; registerCurrency
    /// moves `aU` into that entry's `sU` AND its `hU`, less the Issuer's stake, which arrives as a
    /// balance rise;
    /// pushToHub/pullFromHub move `aU` and one entry's `hU` against each other and touch no
    /// balance at all; expansion moves the balance by the GROSS `Delta^in_U` and books it across
    /// `sU`, `qU` and `bU`, which sum to exactly that; contraction moves the balance by the NET
    /// `Delta^out_U = Delta_U(1-gamma)` while debiting `sU` by the whole `Delta_U` and crediting
    /// `qU` + `bU` with the difference, so the left-hand side falls by the net too. That identity
    /// is canon's singleton bound
    /// `M_U = A_U + Sum E_U(i) <= value(USDC)` (`core-maths.md:154`), and it holds as an
    /// equality rather than the canon inequality because nothing left in this contract can move
    /// the USDC balance without booking one of the terms on the left.
    /// @dev THE `qU`/`bU` TERMS ARRIVED WITH `gamma` AND THE SUM IS THE FULL FOUR-TERM ESCROW
    /// NOW. It was `aU + Sum (sU + hU)` while the protocol charged nothing, which was the same
    /// number only because `Q_U = B_U = 0`; canon's escrow has always been four-term,
    /// `E_U = S_U + Q_U + B_U + H_U` (`:147`). A fee-bearing entry pulls the whole
    /// `Delta^in_U` while crediting `sU` with only `Delta_U = Delta^in_U(1-gamma)`, so a sum
    /// that stopped at `sU + hU` would under-report `M_U` by exactly the fee — a bucket dropped
    /// from the left-hand side, which is the one way this bound must never be satisfied.
    /// @dev THE `hU` TERM IS NEW AND THE IDENTITY WOULD FAIL WITHOUT IT. Before the airlock
    /// split `registerCurrency` drew only `(1-zeta)*Delta^gen_U` and left the buffer in
    /// `aU`; it now books the WHOLE provision, so the dollars canon calls `H_U` are missing
    /// from `aU` and present in no other term unless `hU` is summed here.
    /// @dev The raw balance is still not a valid stand-in for the float on its own — `aU`
    /// is the undeployed remainder, not the total custodied — so a test that observes the
    /// two equal without a registered currency has shown the sum, not the float.
    /// @dev `C_U` IS NOT A FURTHER TERM IN THIS SUM and adding one would double-count. The
    /// escrow identity is `E_U = S_U + Q_U + B_U + H_U` (`core-maths.md:147`); the purse
    /// lives INSIDE `S_U` as `S_U - S_R`, which is why the airlock's two headroom passages
    /// move `sU` against `hU` and leave this sum alone.
    function aU() external view returns (uint256);

    /// @notice Canon's `A^res_U`, USDC 6 dp: the slice of the float already committed to
    /// fulfilled-but-uncollected redemptions, and therefore spoken for.
    /// @dev IT RESERVES WITHOUT RELOCATING, which is the whole reason it is a scalar here rather
    /// than an escrow somewhere. Canon's Definition 14 partition is closed and a core-side escrow
    /// of funded-but-unclaimed cash would be a new asset location with no claimant -- the shares
    /// owed it burned at fulfilment. So the dollars stay fungible in `A_U`, where later deposits
    /// keep replenishing them, and this number is a CONSTRAINT ON WHO MAY MOVE THEM rather than a
    /// bucket they were moved into.
    /// @dev THE BOUND IS ASYMMETRIC AND THAT ASYMMETRY IS THE MECHANISM. Every NON-VAULT consumer
    /// bounds on `A_U - A^res_U`: the airlock's float leg, a genesis provision, booked friction.
    /// `drawFloat` alone bounds on the whole of `A_U` and decrements both, because it is the
    /// collection this reservation exists to guarantee. Implementing one uniform bound would
    /// compile, pass most tests, and silently defeat the reservation -- the airlock is where that
    /// would hide, since it is the passage whose own gate is a net-inflow DIRECTION condition
    /// that knows nothing about the queue.
    /// @dev IT IS WHAT MAKES `claimableRedeemRequest` EXECUTABLE. Without it, a redeemer whose
    /// claim `vifiUSDC` has already published can find `drawFloat` reverting because an allocator
    /// moved the float first. Canon's delay rule licenses paying late; it does not license
    /// publishing a claim the protocol cannot honour.
    function aResU() external view returns (uint256);

    /// @notice Canon's manager purse `T_U` (Definition 14, `core-maths.md:729`), USDC 6 dp: what
    /// the four vifiUSDC fee rows have accrued and governance has not yet spent.
    /// @dev IT IS THE ROMAN BUCKET, NOT THE GREEK CLAIMANT. Canon's layer discipline is "greek
    /// names claimants, roman names buckets", with `psi_U = T_U` the way `pi_U = Sum B_U`. `psi_U`
    /// is the name of the CLAIM over this bucket and appears in the partition
    /// `nu_U + pi_U + phi_U + psi_U = M_U`; it is never a slot, which is why this is `tU`.
    /// @dev IT IS SINGLETON-LEVEL AND NOT PER-VFE. The fees are charged on the vault's whole NAV
    /// and its whole flow, not on any one currency's book, so there is no VFE to key it by. It
    /// also lives on THIS contract rather than on `vifiUSDC`: the share ledger custodies nothing,
    /// and its only contact with the purse is the `accrueManagerFee` crossing.
    /// @dev IT ENTERS THE SOLVENCY AGGREGATE AND THAT IS THE PART THAT REACHES OTHER CODE. With
    /// the purse live canon's bound is `M_U = A_U + T_U + Sum_i E_U(i)`, which collapses to
    /// Proposition 9's three-term form only while this is zero. `WaterfallLib` therefore adds it
    /// to `booked` at both sites: leaving it out would under-count what the protocol owes the
    /// moment a fee is switched on, and the signed mark would call an impairment slack that is
    /// not.
    /// @dev NOTHING ABSORBS AGAINST IT. Canon's impairment order is Vault -> Beta -> Fiat
    /// (`:429`) and names no purse stage, so an accrued fee is senior to the Vault claim it was
    /// charged to. The consequence is real and worth stating: while the purse holds a balance,
    /// a loss falls on the remaining holders rather than being shared with it.
    function tU() external view returns (uint256);
}
