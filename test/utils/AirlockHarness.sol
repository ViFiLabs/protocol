// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {Airlock} from "src/libraries/Airlock.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Test-only door to the airlock's P8 edge.
/// @dev Seeding stands in for genesis and the deploy passage, the production
/// writers of a VFE's opening state; the call is the library member itself.
contract AirlockHarness is ViFiCore {
    using Airlock for DataTypes.CoreStorage;

    constructor() ViFiCore(address(1), address(2)) {}

    /// @dev A VFE with depth in both layers, so a pull can be watched draining
    /// the parked books before it reaches the pool.
    function seedVfe(
        bytes32 ccy,
        uint256 sR,
        uint256 sF,
        uint256 xR,
        uint256 yF,
        uint256 zR,
        uint256 zF,
        uint256 wF,
        uint256 cU
    ) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sR = sR;
        vfe.sF = Fiat.wrap(sF);
        vfe.xR = xR;
        vfe.yF = Fiat.wrap(yF);
        vfe.zR = zR;
        vfe.zF = Fiat.wrap(zF);
        vfe.wF = Fiat.wrap(wF);
        vfe.sU = Dollars.wrap(sR + cU);
        vfe.eU = Dollars.wrap(sR + cU);
    }

    function pull(bytes32 ccy, uint256 r) external {
        _coreStorage().depthToHub(ccy, r);
    }

    /// @dev The row's terms, flat: `VFE` nests a mapping so it cannot cross an
    /// external boundary.
    function row(bytes32 ccy)
        external
        view
        returns (
            uint256 sU,
            uint256 sR,
            uint256 sF,
            uint256 xR,
            uint256 yF,
            uint256 zR,
            uint256 zF,
            uint256 hU,
            uint256 eU
        )
    {
        DataTypes.VFE storage v = _coreStorage().vfes[ccy];
        return (
            Dollars.unwrap(v.sU),
            v.sR,
            Fiat.unwrap(v.sF),
            v.xR,
            Fiat.unwrap(v.yF),
            v.zR,
            Fiat.unwrap(v.zF),
            Dollars.unwrap(v.hU),
            Dollars.unwrap(v.eU)
        );
    }
}
