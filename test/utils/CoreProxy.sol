// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {StdConstants} from "@forge-std/StdConstants.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Test-only: puts a core implementation behind its proxy the way Deploy.metaVifi does, and reads the
/// implementation back
library CoreProxy {
    /// @dev initialize runs inside the proxy's constructor, so a ramp refusal reverts this call
    function wrap(address implementation, DataTypes.RampParams memory ramp) internal returns (address) {
        return address(new ERC1967Proxy(implementation, abi.encodeCall(MetaVifi.initialize, (ramp))));
    }

    function implementationOf(address core) internal view returns (address) {
        return address(uint160(uint256(StdConstants.VM.load(core, ERC1967Utils.IMPLEMENTATION_SLOT))));
    }

    /// @dev True when core runs the code of reference, an implementation the caller built with the constructor
    /// arguments it expects. Every immutable is part of that code, including the ones with no getter
    function runsLike(address core, address reference_) internal view returns (bool) {
        return keccak256(codeWithoutSelf(implementationOf(core))) == keccak256(codeWithoutSelf(reference_));
    }

    /// @dev The runtime code with the implementation's own address zeroed. UUPSUpgradeable keeps that address as
    /// an immutable, so two implementations built with equal constructor arguments differ there and nowhere else
    function codeWithoutSelf(address implementation) internal view returns (bytes memory code) {
        code = implementation.code;
        bytes32 self = bytes32(uint256(uint160(implementation)));
        for (uint256 i = 0; i + 32 <= code.length; i++) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 32), i))
            }
            if (word == self) {
                assembly ("memory-safe") {
                    mstore(add(add(code, 32), i), 0)
                }
            }
        }
    }
}
