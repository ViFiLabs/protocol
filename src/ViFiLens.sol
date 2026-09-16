// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiLensStorage} from "src/ViFiLensStorage.sol";

/*
__      ___ ______ _   _
\ \    / (_)  ____(_) | |
 \ \  / / _| |__   _  | |     ___ _ __  ___
  \ \/ / | |  __| | | | |    / _ \ '_ \/ __|
   \  /  | | |    | | | |___|  __/ | | \__ \
    \/   |_|_|    |_| |______\___|_| |_|___/
*/

/// @notice The canonical read lens: named getters over the core's own public
/// surface. Writes nothing, trusts nothing, assumes no storage layout.
contract ViFiLens is ViFiLensStorage, IViFiLens {
    constructor(MetaVifi _core) ViFiLensStorage(_core) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiLens
    function core() external view returns (MetaVifi) {
        return i_core;
    }

    /// @inheritdoc IViFiLens
    function version() external pure returns (string memory) {
        return "1.0.0";
    }

    /// @inheritdoc IViFiLens
    function float() external view returns (uint256) {
        return i_core.aU();
    }

    /// @inheritdoc IViFiLens
    function sU(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).sU;
    }

    /// @inheritdoc IViFiLens
    function hU(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).hU;
    }

    /// @inheritdoc IViFiLens
    function qU(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).qU;
    }

    /// @inheritdoc IViFiLens
    function bU(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).bU;
    }

    /// @inheritdoc IViFiLens
    function eU(bytes32 id) external view returns (uint256) {
        MetaVifi.Currency memory c = i_core.currency(id);
        return c.sU + c.qU + c.bU + c.hU;
    }

    /// @inheritdoc IViFiLens
    function zF(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).zF;
    }

    /// @inheritdoc IViFiLens
    function zR(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).zR;
    }
}
