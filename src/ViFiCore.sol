// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC6909Claims} from "v4-core/src/ERC6909Claims.sol";
import {Exttload} from "v4-core/src/Exttload.sol";
import {Lock} from "v4-core/src/libraries/Lock.sol";
import {NonzeroDeltaCount} from "v4-core/src/libraries/NonzeroDeltaCount.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Errors} from "src/utils/Errors.sol";
import {Fiat} from "src/utils/Money.sol";
import {CurrencyDelta} from "src/libraries/CurrencyDelta.sol";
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
contract ViFiCore is ViFiCoreStorage, IViFiCore, ERC6909Claims, Exttload {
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
    /*              vFiat ledger ( ERC-6909 overrides )           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Closed by design: vFiat moves only through its currency's proxy
    /// (spec 6.3, decision 2026-07-19). Enforced, not conventional.
    function transfer(address, uint256, uint256) public pure override returns (bool) {
        revert Errors.VFC__VFiatTransferClosed();
    }

    /// @notice The sole vFiat mover: the currency's ERC20Proxy is the born
    /// operator of its id, replacing the v4 operator/allowance authorization
    /// wholesale (spec 6.3). ERC-20 allowances live proxy-side; an
    /// unregistered id has a zero proxy and authorizes nobody. Deliberately no
    /// pause gate: a transfer moves no aggregate and threatens no invariant
    /// (spec 9.4), so I9's wF stays untouched here by construction.
    /// @dev The inline require is the interim form of the proxy-only gate:
    /// when the spec 2.3 modifier set lands (#39, with the proxy itself in
    /// #53), it hoists to an `onlyFiatProxy(id)` modifier. Non-blocking -
    /// the authorization rule is identical either way.
    /// @dev Body = the base's transferFrom minus its operator/allowance block:
    /// the pinned v4 ERC6909 exposes no `_transfer` internal to reuse (only
    /// `_mint`/`_burn`), and `super.transferFrom` would re-run the exact
    /// authorization the spec replaces. The delta against v4 is an
    /// authorization rule, not a new function (spec 5).
    function transferFrom(address sender, address receiver, uint256 id, uint256 amount) public override returns (bool) {
        require(msg.sender == _coreStorage().vfes[bytes32(id)].config.fiatProxy, Errors.VFC__NotFiatProxy());
        balanceOf[sender][id] -= amount;
        balanceOf[receiver][id] += amount;
        emit Transfer(msg.sender, sender, receiver, id, amount);
        return true;
    }

    /// @dev Settlement mint (spec 5.1: holdings book at take/burn time) also
    /// maintains wTknF, the table's per-currency total (I10 leaf).
    function _mint(address receiver, uint256 id, uint256 amount) internal override {
        DataTypes.VFE storage vfe = _coreStorage().vfes[bytes32(id)];
        vfe.wTknF = vfe.wTknF + Fiat.wrap(amount);
        super._mint(receiver, id, amount);
    }

    /// @dev Settlement burn mirrors the total down; checked math, so a burn
    /// past the recorded total reverts before touching balances.
    function _burn(address sender, uint256 id, uint256 amount) internal override {
        DataTypes.VFE storage vfe = _coreStorage().vfes[bytes32(id)];
        vfe.wTknF = vfe.wTknF - Fiat.wrap(amount);
        super._burn(sender, id, amount);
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
    /*           Flash accounting ( the delta ledger )            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The one write path into the transient deltas (spec 2.1), and the
    /// sole maintainer of the counter `_lock`'s close-assert reads. The clearing
    /// verbs (#27) and the primitives (#30+) reach them only through here.
    /// @dev v4's shape over the spec 6.4 derivation. The counter tracks
    /// nonzero-ness, not magnitude: a key already open accumulates without
    /// counting again.
    function _accountDelta(bytes32 key, int128 delta, address target) internal {
        if (delta == 0) return;
        (int256 previous, int256 newValue) = CurrencyDelta.applyDelta(key, target, delta);
        if (newValue == 0) {
            NonzeroDeltaCount.decrement();
        } else if (previous == 0) {
            NonzeroDeltaCount.increment();
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function governance() external view returns (address) {
        return i_governance;
    }
}
