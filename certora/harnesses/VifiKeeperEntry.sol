// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";

// The keeper as it is, nothing added: the scene's compile entry. src/VifiKeeper.sol and src/interfaces/IVifiKeeper.sol
// import each other, and with the keeper's own file as the entry solc meets it under two unit names and refuses the
// pair («Definition of base has to precede definition of derived contract»). Imported through the src remapping, as
// the other harnesses import their sources, it is one unit.
contract VifiKeeperEntry is VifiKeeper {
    constructor(
        address _governance,
        IPoolManager _poolManager,
        MetaVifi _metaVifi,
        ViFiFactory _factory,
        ISignatureTransfer _permit2
    ) VifiKeeper(_governance, _poolManager, _metaVifi, _factory, _permit2) {}
}
