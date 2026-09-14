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
}
