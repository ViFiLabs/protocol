// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {TransientSlot} from "@openzeppelin/contracts/utils/TransientSlot.sol";

// The adapter as deployed, plus two reads of its reentrancy guard; adds no storage and overrides nothing.
contract ERC4626AdapterHarness is ERC4626Adapter {
    using TransientSlot for bytes32;
    using TransientSlot for TransientSlot.Uint256Slot;

    constructor(address _metaVifi, address _usdc, address _vault) ERC4626Adapter(_metaVifi, _usdc, _vault) {}

    // Whether a nonReentrant function of the adapter is on the stack, as the guard itself reads it.
    function entered() external view returns (bool) {
        return _reentrancyGuardEntered();
    }

    // The whole word of the guard's transient slot, read without the boolean view, so a word other than 0 or 1
    // reads as it is and the read never reverts.
    function reentrancyGuardWord() external view returns (uint256) {
        return _reentrancyGuardStorageSlot().asUint256().tload();
    }
}
