// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";

// The keeper with one more entry: the step its unlock callback runs for a genesis, called without the trip through the
// PoolManager and its two rounds of encoding. It keeps the plain harness's name, so the scene's setup reads it.
contract VifiKeeperEntry is VifiKeeper {
    constructor(
        address _governance,
        IPoolManager _poolManager,
        MetaVifi _metaVifi,
        ViFiFactory _factory,
        ISignatureTransfer _permit2
    ) VifiKeeper(_governance, _poolManager, _metaVifi, _factory, _permit2) {}

    function createCurrencyStep(ViFiFactory.CurrencyParams memory p, IssuerPermit memory permit)
        external
        returns (bytes32 id)
    {
        id = _createCurrency(p, permit);
    }
}
