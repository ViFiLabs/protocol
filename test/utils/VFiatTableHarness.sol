// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {Fiat} from "src/utils/Money.sol";

/// @notice Test-only door to the vFiat table: exposes the internal settlement
/// verbs and seeds the registration-shaped state the authorization rule reads
/// (`config.fiatProxy`). Coherent, reachable state; migrates to real
/// registerCurrency rungs when #36 lands.
contract VFiatTableHarness is ViFiCore {
    // USDC is a non-zero placeholder: this harness never books an external leg.
    constructor() ViFiCore(address(1), address(2)) {}

    function mint(address to, uint256 id, uint256 amount) external {
        _mint(to, id, amount);
    }

    function burn(address from, uint256 id, uint256 amount) external {
        _burn(from, id, amount);
    }

    function seedProxy(bytes32 ccy, address proxy) external {
        _coreStorage().vfes[ccy].config.fiatProxy = proxy;
    }

    function wTknF(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].wTknF);
    }
}
