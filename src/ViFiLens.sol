// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {ViFiLensStorage} from "src/ViFiLensStorage.sol";
import {CoreSlots} from "src/libraries/CoreSlots.sol";
import {Dollars} from "src/utils/Money.sol";

/*
__      ___ ______ _   _
\ \    / (_)  ____(_) | |
 \ \  / / _| |__   _  | |     ___ _ __  ___
  \ \/ / | |  __| | | | |    / _ \ '_ \/ __|
   \  /  | | |    | | | |___|  __/ | | \__ \
    \/   |_|_|    |_| |______\___|_| |_|___/
*/

/// @notice The canonical read lens: derive slot, read through the core's
/// extsload/exttload surface, decode, return. Writes nothing, trusts nothing.
contract ViFiLens is ViFiLensStorage, IViFiLens {
    constructor(IViFiCore _core) ViFiLensStorage(_core) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiLens
    function core() external view returns (IViFiCore) {
        return i_core;
    }

    /// @inheritdoc IViFiLens
    function version() external pure returns (string memory) {
        return "1.0.0";
    }

    /// @inheritdoc IViFiLens
    function float() external view returns (Dollars) {
        return Dollars.wrap(uint256(i_core.extsload(CoreSlots.aUSlot())));
    }
}
