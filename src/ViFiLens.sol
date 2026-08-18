// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {ViFiLensStorage} from "src/ViFiLensStorage.sol";
import {CoreSlots} from "src/libraries/CoreSlots.sol";
import {CurrencyDelta} from "src/libraries/CurrencyDelta.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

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

    /// @inheritdoc IViFiLens
    function circulatingSupply(bytes32 ccy) external view returns (Fiat) {
        return Fiat.wrap(uint256(i_core.extsload(CoreSlots.wFSlot(ccy))));
    }

    /// @inheritdoc IViFiLens
    function supplyBreakdown(bytes32 ccy) external view returns (Fiat wTknF, Fiat xSynF, Fiat yF, Fiat zF) {
        wTknF = Fiat.wrap(uint256(i_core.extsload(CoreSlots.wTknFSlot(ccy))));
        xSynF = Fiat.wrap(uint256(i_core.extsload(CoreSlots.xSynFSlot(ccy))));
        yF = Fiat.wrap(uint256(i_core.extsload(CoreSlots.yFSlot(ccy))));
        zF = Fiat.wrap(uint256(i_core.extsload(CoreSlots.zFSlot(ccy))));
    }

    /// @inheritdoc IViFiLens
    function vFiatBalanceOf(address owner, bytes32 ccy) external view returns (uint256) {
        return uint256(i_core.extsload(CoreSlots.erc6909BalanceSlot(owner, uint256(ccy))));
    }

    /// @inheritdoc IViFiLens
    function currencyDelta(address target, bytes32 key) external view returns (int256) {
        return int256(uint256(i_core.exttload(CurrencyDelta._computeSlot(target, key))));
    }
}
