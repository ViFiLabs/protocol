// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";
import {VARQ} from "src/libraries/VARQ.sol";

/// @notice Test-only door to the contraction primitive and the VFE rows it
/// writes. Seeding constructs direct library vectors; production genesis is
/// covered through `registerCurrency`. The ledger call is the library member
/// itself, so this suite measures CM 5.2 rather than the settlement wrapper.
contract ContractionHarness is ViFiCore {
    using VARQ for DataTypes.CoreStorage;

    // USDC is a non-zero placeholder: this harness never books an external leg.
    constructor() ViFiCore(address(1), address(2)) {}

    /// @dev The reference VFE: supplies, pool reserves, the holdings leg, and
    /// the fee split. The escrow opens at `sU + qU + bU` so I1 reads as a pure
    /// delta, and `wF` carries the circulating fiat the exit is drawn from.
    function seedContractionState(
        bytes32 ccy,
        uint256 sR,
        uint256 sF,
        uint256 xR,
        uint256 yF,
        uint256 wF,
        uint256 cU,
        uint256 gammaBps,
        uint256 alphaBps
    ) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sR = sR;
        vfe.sF = Fiat.wrap(sF);
        vfe.xR = xR;
        vfe.yF = Fiat.wrap(yF);
        vfe.wF = Fiat.wrap(wF);
        vfe.zF = Fiat.wrap(sF - wF - yF);
        vfe.sU = Dollars.wrap(sR + cU);
        vfe.eU = Dollars.wrap(sR + cU);
        vfe.config.gamma = gammaBps;
        vfe.config.alphaShare = alphaBps;
    }

    /// @dev The library member under test, in its own units: exit fiat in, the
    /// USD owed to the caller out, both 18d.
    function contract_(bytes32 ccy, uint256 exitF18) external returns (uint256 outU) {
        return Dollars.unwrap(_coreStorage().contraction(ccy, Fiat.wrap(exitF18)));
    }

    /// @dev The root the split is taken at, exposed so a test can pin the
    /// postcondition rather than infer it from the row.
    function rootFor(bytes32 ccy, uint256 exitF18) external view returns (uint256) {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        uint256 pR = (Fiat.unwrap(vfe.sF) * 1e18) / vfe.sR;
        return VARQ.optimalR(vfe.xR, Fiat.unwrap(vfe.yF), pR, exitF18);
    }

    function suOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].sU);
    }

    function srOf(bytes32 ccy) external view returns (uint256) {
        return _coreStorage().vfes[ccy].sR;
    }

    function sfOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].sF);
    }

    function xrOf(bytes32 ccy) external view returns (uint256) {
        return _coreStorage().vfes[ccy].xR;
    }

    function yfOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].yF);
    }

    function wFOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].wF);
    }

    function zfOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].zF);
    }

    function euOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].eU);
    }

    function quOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].qU);
    }

    function buOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].bU);
    }
}
