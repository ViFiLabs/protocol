// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The core's event surface, and the whole of it. AGENTS.md section 11 admits ONE
/// declaration site for every first-party event under `src/` — `tooling/check_event_surface.py`
/// enforces it in pre-commit and both build gates — so this file exists to be that site for
/// `MetaVifi`, the POC's core. It carries no functions: the core is a concrete, constructor-
/// configured contract with no second implementation, so an ABI interface would be a copy to
/// keep in step rather than a contract between two parties.
interface IMetaVifi {
    /**
     * @notice Announces that canon's Theorem 2 (`core-maths.md:856`) has run on `id` through the
     *         collateral-driven door (`:429`): the vpAMM position is unwound, the rate is locked,
     *         and the escrow has partitioned into its three claims.
     * @dev    Emitted exactly once per currency. `MetaVifi.terminate` is the only writer of the
     *         `terminated` flag and refuses a second pass, so this event is the terminal edge of
     *         a currency's lifecycle rather than a state that can be re-entered.
     * @param  id        The currency, as `keccak256(bytes(symbol))`.
     * @param  lockedD   The terminal rate-lock, canon's valuation denominator `D = P_R + rho`
     *                   (Definition 4, `:170`), WAD. It is `D` and NOT the oracle print `O_R`:
     *                   the claim it settles is `V_F(W_F) = W_F/D`, and `O_R` appears in no
     *                   valuation function. Every user claim collected afterwards divides by
     *                   THIS number, whatever later burns do to the live one.
     * @param  wF        Canon's circulating vFiat `W_F = S_F - Y_F - Z_F` (`:148`), WAD,
     *                   snapshotted BEFORE the unwind — the senior claim's base. The unwind
     *                   empties `Y_F` and the exercise empties `Z_F`, so from here on
     *                   `ft.totalSupply()` is this same quantity to the wei the pool's rounding
     *                   stranded.
     * @param  vaultTake The dollars the Vault's share collapsed through the hub to the float,
     *                   USDC 6 dp — `Q_U + H_U + C_U` at the moment of the partition, where
     *                   `H_U` already carries what the exercise raised. `B_U` and the user claim
     *                   are NOT in it: canon holds both static awaiting collection (`:848`).
     */
    event Terminated(bytes32 indexed id, uint256 lockedD, uint256 wF, uint256 vaultTake);

    /**
     * @notice Announces one pass of canon's stage 3a (`core-maths.md:429`), the forced
     *         realization of vault position equity: depth pulled out of every live VFE
     *         pro-rata to its liquid realizable capacity, and the proceeds written down
     *         through the `H_U` row.
     * @dev    Emitted once per `MetaVifi.realizeForLoss` call, which is permissionless and
     *         may be called repeatedly as an impairment deepens -- unlike `Terminated`, this
     *         is not a terminal edge. It carries NO currency id: canon's stage is an
     *         apportionment over the whole live registry rather than an operation on one VFE,
     *         so there is no lookup key to index by. Which VFEs actually paid is read off the
     *         `MetaVifi.realizationShare` view against `MetaVifi.liquidCapacity`, per entry.
     * @param  residual   The GROSS unbooked impairment at the call, `M_U - value(AUM)`
     *                    (`:154`), USDC 6 dp -- the same quantity `markYield`'s
     *                    `ForcedRealizationRequired` and `terminate`'s
     *                    `ForcedRealizationNotRequired` report, so the three read on one
     *                    scale. Stage 3a is sized by what sits PAST the Vault claim, which is
     *                    `realized + unrealized`; this is that sum plus the Vault claim, so it
     *                    is never smaller and is strictly larger whenever the claim is
     *                    non-empty. The two COINCIDE at an exhausted claim -- no float, no hub,
     *                    no fees and no headroom anywhere in the registry -- which is a
     *                    reachable state and not a degenerate one.
     * @param  realized   The dollars raised out of positions and written down, USDC 6 dp. It
     *                    is what `M_U` fell by across the call, and it can be a raw unit or
     *                    two under the amount asked for: v4 rounds a balanced removal DOWN,
     *                    so a pull can deliver a wei less than the gauge promised.
     * @param  unrealized The part of the post-claim residual no live VFE could carry without
     *                    dipping into its `Delta^max_R` reserve, USDC 6 dp. Zero means the
     *                    impairment is covered once a following `markYield` books the Vault
     *                    claim; non-zero is what canon's stage 3b -- `terminate(id)`, the
     *                    collateral-driven door -- must make up, and its presence is the
     *                    signal that at least one VFE is no longer a functioning venue.
     */
    event Realized(uint256 residual, uint256 realized, uint256 unrealized);
}
