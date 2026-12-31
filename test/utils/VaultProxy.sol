// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";

/// @dev Builds the vault behind its proxy from its own account. The caller spends one nonce, as on a single contract,
/// so the contracts it deploys afterwards keep their addresses and their token order.
contract VaultBuilder {
    VifiUSDC public immutable vault;

    constructor(address metaVifi, address usdc, address governance, uint64 cooldown, uint64 epochLength) {
        address logic = address(new VifiUSDC(metaVifi, usdc, governance));
        bytes memory init = abi.encodeCall(VifiUSDC.initialize, (cooldown, epochLength));
        vault = VifiUSDC(address(new ERC1967Proxy(logic, init)));
    }
}

/// @dev The vault a test uses: the logic behind its proxy, initialized with the two timings.
function newVault(address metaVifi, address usdc, address governance, uint64 cooldown, uint64 epochLength)
    returns (VifiUSDC)
{
    return new VaultBuilder(metaVifi, usdc, governance, cooldown, epochLength).vault();
}
