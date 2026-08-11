// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The valuation surface the core reads an admitted yield asset through.
/// @dev Shaped by the OQ-2 custody ruling (#18, core-custody 2026-07-21): the
/// core holds the yield-asset tokens directly and an adapter is stateless
/// valuation and routing logic, holding no balance of its own outside a
/// transient lock. An adapter therefore values a position it does not custody,
/// which is what bounds a compromised one to mis-marking within its exposure
/// cap rather than exfiltrating (tech-spec 3.8).
///
/// The asset-side verbs `harvest` and `redeem` (overview 1.2) and the
/// settlement-path `divestExactIn` (tech-spec 3.2.1) are deliberately absent:
/// each needs the transient custody flow, which the AYC adapter spec owns and
/// which is not written. This interface carries the read alone, which is what
/// I7 and the signed mark consume.
interface IAYCAdapter {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Valuation read                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice The USDC value of the yield-asset position this adapter values.
     * @dev MUST be `view`: the core reads it through a gas-capped `staticcall`, so a
     *      state-changing implementation is uncallable rather than dangerous. MUST value the
     *      balance held by the core, never by the adapter - under core-custody the adapter's own
     *      balance is zero outside a transient lock, so an implementation reading its own would
     *      report nothing.
     *
     *      **This return is trusted only within the adapter's haircut and exposure cap**
     *      (overview 12): I7 sums it into the custody bound, so an adapter that over-reports
     *      inflates protocol-wide backing by up to its cap. It is a valuation, never a settlement
     *      price, and no caller may treat it as an amount obtainable on redemption - the
     *      redemption venue's depth is a separate admission parameter.
     *
     *      Denominated in USDC's native 6 decimals, matching the `USDC.balanceOf(core)` term it
     *      is summed against in I7 (tech-spec 6.6, 8); the 18d ledger crossing happens at the
     *      core's boundary, not here.
     * @return valuation The position's value, 6d, gross of the core's haircut.
     */
    function valuationInUSDC() external view returns (uint256 valuation);
}
