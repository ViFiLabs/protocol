// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The cross-chain Sky Savings Rate oracle, as deployed on L2s.
/// @dev sUSDS on an L2 is a bridged ERC-20 with no vault surface: `asset` and
/// `convertToAssets` revert, so its price per share is not on the token. Spark
/// publishes it separately - the three compressed values `ssr`, `chi` and `rho`
/// arrive over the canonical bridge, and the oracle extrapolates the exact rate
/// forward from them for as long as the SSR is unchanged
/// (https://github.com/sparkdotfi/xchain-ssr-oracle).
///
/// Only the read is declared. The oracle's authorization and sync surface is
/// Spark's, not ours.
interface ISSROracle {
    /// @notice The sUSDS to USDS conversion rate, extrapolated to now. // 1e27
    /// @dev The exact form, which compounds the rate over the elapsed time. The
    ///      oracle also exposes a cheaper binomial approximation; measured on a
    ///      Base fork the two agree to ten significant figures, far inside any
    ///      admitted haircut, so the exact form is used and the cost is
    ///      recorded in the fork suite rather than assumed.
    function getConversionRate() external view returns (uint256);

    /// @notice When the underlying values were last synced from mainnet.
    /// @dev Not read by the valuation: the rate stays exact between syncs by
    ///      construction, and a stale sync means the SSR itself changed
    ///      upstream. Declared because that is a staleness question, and
    ///      `AdmissionParams.staleness` is where the protocol answers it -
    ///      at the admission row, not inside the adapter.
    function getRho() external view returns (uint256);
}
