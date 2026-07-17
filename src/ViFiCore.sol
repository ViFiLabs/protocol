// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiCoreStorage} from "src/ViFiCoreStorage.sol";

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
