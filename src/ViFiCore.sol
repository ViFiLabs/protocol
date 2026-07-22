// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiCoreStorage} from "src/ViFiCoreStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {SSAMM} from "src/libraries/SSAMM.sol";
import {Airlock} from "src/libraries/Airlock.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {Lifecycle} from "src/libraries/Lifecycle.sol";

/*
__      __ _  ______  _    _____
\ \    / /(_)|  ____|(_)  / ____|
 \ \  / /  _ | |__    _  | |       ___   _ __    ___
  \ \/ /  | ||  __|  | | | |      / _ \ | '__|  / _ \
   \  /   | || |     | | | |____ | (_) || |    |  __/
    \/    |_||_|     |_|  \_____| \___/ |_|     \___|
*/

/// @notice Skeleton for the protocol core. Carries governance wiring and nothing else yet.
/// @dev State lives in `ViFiCoreStorage`, including the constructor that validates and binds it.
contract ViFiCore is ViFiCoreStorage, IViFiCore {
    // The five internal libraries operate on CoreStorage by reference with an
    // explicit receiver — never `using ... for *` (spec 5).
    using VARQ for DataTypes.CoreStorage;
    using SSAMM for DataTypes.CoreStorage;
    using Airlock for DataTypes.CoreStorage;
    using Valuations for DataTypes.CoreStorage;
    using Lifecycle for DataTypes.CoreStorage;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Initializer ( for ViFiCore )              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _governance) ViFiCoreStorage(_governance) {
        emit Deployed(_governance);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function governance() external view returns (address) {
        return i_governance;
    }
}
