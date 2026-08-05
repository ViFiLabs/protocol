// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IAYCAdapter} from "src/interfaces/IAYCAdapter.sol";
import {SUSDSAdapterStorage} from "src/SUSDSAdapterStorage.sol";

/*

  ███████╗██╗   ██╗███████╗██████╗ ███████╗
  ██╔════╝██║   ██║██╔════╝██╔══██╗██╔════╝
  ███████╗██║   ██║███████╗██║  ██║███████╗
  ╚════██║██║   ██║╚════██║██║  ██║╚════██║
  ███████║╚██████╔╝███████║██████╔╝███████║
  ╚══════╝ ╚═════╝ ╚══════╝╚═════╝ ╚══════╝
        A Y C   A D A P T E R

*/

/// @notice The first admitted yield asset: Sky's savings USDS.
/// @dev Stateless by construction, per the OQ-2 custody ruling: it holds no
/// token, has no storage, and grants no approval, so `sUSDS.balanceOf(this)` is
/// zero at rest and there is nothing here for a compromise to reach. Its whole
/// authority is the number it reports, bounded by the haircut and exposure cap
/// the Curator fixed at admission.
///
/// Chosen first on the survey's ranking: monotonic price per share, instant
/// zero-fee exit through the Spark PSM, and no cooldown - the cleanest AYC to
/// value and the cheapest to unwind. The exit path itself is not implemented
/// here; this adapter carries the read alone (see `IAYCAdapter`).
contract SUSDSAdapter is SUSDSAdapterStorage, IAYCAdapter {
    constructor(IERC4626 _susds, address _core) SUSDSAdapterStorage(_susds, _core) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Valuation read                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IAYCAdapter
    /// @dev Two conversions, in this order. `convertToAssets` prices the core's
    /// shares into USDS at the vault's live rate - the survey's valuation
    /// method, and the same call the redemption venue would honour. USDS to
    /// USDC is then taken at par and floored, which is a modelling choice the
    /// haircut exists to absorb: the pair is held near par by a zero-fee PSM,
    /// but "near" is not "at", and this adapter deliberately does not read a
    /// price oracle for the last leg. Flooring keeps the residue on the
    /// protocol's side of the rounding, as every other conversion does.
    function valuationInUSDC() external view returns (uint256) {
        uint256 shares = i_susds.balanceOf(i_core);
        if (shares == 0) return 0;

        return i_susds.convertToAssets(shares) / USDS_TO_USDC_SCALE;
    }
}
