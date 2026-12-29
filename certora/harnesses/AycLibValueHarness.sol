// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AycLib} from "src/lib/AycLib.sol";
import {AycLibCapHarness} from "./AycLibCapHarness.sol";

// AycLib's AYC total and one venue's read on the cap slice's scene (MV-HL-311). The registry, the watermarks and the
// free token are AycLibCapHarness's storage, so this contract adds two entries and no arithmetic or storage of its own.
contract AycLibValueHarness is AycLibCapHarness {
    // AycLib.value unchanged: the core's AYC total, every listed venue at its read.
    function valueOf() external view returns (uint256) {
        return AycLib.value(ayc, aycMarked);
    }

    // AycLib.read unchanged: one venue's value as the total counts it, and whether its read is trusted.
    function readOf(address venue) external view returns (uint256 venueValue, bool trusted) {
        return AycLib.read(ayc, aycMarked, venue);
    }
}
