// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IAYCAdapter} from "src/interfaces/IAYCAdapter.sol";
import {SUSDSVaultAdapterStorage} from "src/SUSDSVaultAdapterStorage.sol";

/*

  ███████╗██╗   ██╗███████╗██████╗ ███████╗
  ██╔════╝██║   ██║██╔════╝██╔══██╗██╔════╝
  ███████╗██║   ██║███████╗██║  ██║███████╗
  ╚════██║██║   ██║╚════██║██║  ██║╚════██║
  ███████║╚██████╔╝███████║██████╔╝███████║
  ╚══════╝ ╚═════╝ ╚══════╝╚═════╝ ╚══════╝
     V A U L T   A D A P T E R

*/

/// @notice sUSDS where it is a real vault: the chain Sky deploys the savings
/// module on, currently Ethereum mainnet.
/// @dev The sibling of `SUSDSOracleAdapter`, and the two exist because the same
/// asset prices itself differently by chain. Here sUSDS is ERC-4626 over USDS
/// and answers `convertToAssets`, so the rate is on the token. On an L2 it is a
/// bridged ERC-20 whose `asset` and `convertToAssets` revert, and the rate
/// arrives over Spark's SSR oracle instead - which is what the other adapter
/// reads. Both fork suites assert their chain's shape, so neither can be
/// pointed at the wrong one without failing loudly.
///
/// Kept as independent siblings rather than a shared base: they differ in one
/// expression, and a base over two contracts that agree on a balance read and a
/// decimal scaling would be more indirection than it removes.
///
/// Stateless by construction, per the OQ-2 custody ruling: no storage, no
/// approval, no balance at rest, so a compromise reaches nothing but the number
/// it reports, bounded by its haircut and exposure cap.
contract SUSDSVaultAdapter is SUSDSVaultAdapterStorage, IAYCAdapter {
    constructor(IERC4626 _susds, address _core) SUSDSVaultAdapterStorage(_susds, _core) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Valuation read                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IAYCAdapter
    /// @dev Two conversions, in this order. `convertToAssets` prices the core's
    /// shares into USDS at the vault's live rate - the same quantity the L2
    /// adapter reaches through the oracle. USDS to USDC is then taken at par,
    /// which is a modelling choice the haircut exists to absorb: a zero-fee PSM
    /// holds the pair near par, but "near" is not "at", and this adapter
    /// deliberately reads no price feed for that leg.
    ///
    /// Both steps floor, so the residue stays on the protocol's side. That is
    /// the safe direction here for a second reason beyond convention: this feeds
    /// the custody bound, where understating is conservative and overstating
    /// would let backing be claimed that is not there.
    function valuationInUSDC() external view returns (uint256) {
        uint256 shares = i_susds.balanceOf(i_core);
        if (shares == 0) return 0;

        return i_susds.convertToAssets(shares) / USDS_TO_USDC_SCALE;
    }
}
