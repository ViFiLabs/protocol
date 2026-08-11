// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ISSROracle} from "src/interfaces/ISSROracle.sol";
import {IAYCAdapter} from "src/interfaces/IAYCAdapter.sol";
import {SUSDSOracleAdapterStorage} from "src/SUSDSOracleAdapterStorage.sol";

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
contract SUSDSOracleAdapter is SUSDSOracleAdapterStorage, IAYCAdapter {
    constructor(IERC20 _susds, ISSROracle _ssrOracle, address _core)
        SUSDSOracleAdapterStorage(_susds, _ssrOracle, _core)
    {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Valuation read                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IAYCAdapter
    /// @dev Two conversions, in this order. The oracle's rate prices the core's
    /// shares into USDS - the same quantity mainnet's `convertToAssets` returns,
    /// reached differently because a bridged sUSDS cannot price itself. USDS to
    /// USDC is then taken at par, which is a modelling choice the haircut exists
    /// to absorb: a zero-fee PSM holds the pair near par, but "near" is not
    /// "at", and this adapter deliberately reads no price feed for that leg.
    ///
    /// Both steps floor, so the residue stays on the protocol's side. That is
    /// the safe direction here for a second reason beyond convention: this feeds
    /// the custody bound, where understating is conservative and overstating
    /// would let backing be claimed that is not there.
    function valuationInUSDC() external view returns (uint256) {
        uint256 shares = i_susds.balanceOf(i_core);
        if (shares == 0) return 0;

        uint256 usds = Math.mulDiv(shares, i_ssrOracle.getConversionRate(), RAY);
        return usds / USDS_TO_USDC_SCALE;
    }
}
