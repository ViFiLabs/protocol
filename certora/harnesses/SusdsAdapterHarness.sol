// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {TransientSlot} from "@openzeppelin/contracts/utils/TransientSlot.sol";

// The PSM3 bounds the adapter passes in are stated against i_maxPremiumBps, the adapter's internal immutable.
contract SusdsAdapterHarness is SusdsAdapter {
    using TransientSlot for bytes32;
    using TransientSlot for TransientSlot.Uint256Slot;

    constructor(address _metaVifi, address _usdc, address _susds, address _psm, uint256 _maxPremiumBps)
        SusdsAdapter(_metaVifi, _usdc, _susds, _psm, _maxPremiumBps)
    {}

    // The minimum sUSDS out of every deposit is par less this premium.
    function getMaxPremiumBps() external view returns (uint256) {
        return i_maxPremiumBps;
    }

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
