// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Lock} from "v4-core/src/libraries/Lock.sol";
import {NonzeroDeltaCount} from "v4-core/src/libraries/NonzeroDeltaCount.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Errors} from "src/utils/Errors.sol";
import {TouchedCurrencies} from "src/libraries/TouchedCurrencies.sol";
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
    /*            The lock ( one checkpoint, two doors )          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The direct door (spec 5.1): zero-delta and identity-gated
    /// entries acquire the lock themselves - hence selfLock - and exit
    /// through the identical close-assert. Mutually exclusive with `unlock`
    /// by construction. Future direct entries (reallocate, mark, vent, poke,
    /// collect, initiateCooldown, putFloat, drawFloat, the spec-7 lifecycle
    /// surface) attach this modifier.
    modifier selfLock() {
        _unlock();
        _;
        _lock();
    }

    /// @notice The session-interior gate (spec 2.1): the spec-3 primitives and
    /// the settlement verbs run only inside an open session - they never open
    /// the lock, they require a door already did. First consumers are the
    /// clearing verbs (#27) and the primitives (#30+).
    modifier onlyWhenUnlocked() {
        _checkUnlocked();
        _;
    }

    /// @notice The plan door (spec 2.1, v4 shape): opens the lock, hands
    /// control to the caller's plan, and closes through the one checkpoint.
    function unlock(bytes calldata data) external returns (bytes memory result) {
        _unlock();
        result = IUnlockCallback(msg.sender).unlockCallback(data);
        _lock();
    }

    function _checkUnlocked() internal view {
        require(Lock.isUnlocked(), Errors.VFC__CoreLocked());
    }

    function _unlock() internal {
        require(!Lock.isUnlocked(), Errors.VFC__AlreadyUnlocked());
        Lock.unlock();
    }

    /// @dev The close: the one checkpoint (spec 5.1, decision 2026-07-19): settled-close
    /// first - the identities are settlement-dependent, so they are asserted
    /// only over a fully settled session - then the identity seam runs for
    /// every touched currency (bodies land with #33), the set clears, and the
    /// lock relocks.
    function _lock() internal {
        require(NonzeroDeltaCount.read() == 0, Errors.VFC__CurrencyNotSettled());
        DataTypes.CoreStorage storage s = _coreStorage();
        uint256 n = TouchedCurrencies.count();
        for (uint256 i = 0; i < n; i++) {
            s.check(TouchedCurrencies.at(i));
        }
        TouchedCurrencies.clear();
        Lock.lock();
    }

    function _touch(bytes32 ccy) internal {
        TouchedCurrencies.add(ccy);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function governance() external view returns (address) {
        return i_governance;
    }
}
