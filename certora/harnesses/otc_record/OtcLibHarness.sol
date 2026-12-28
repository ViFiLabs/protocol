// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {OtcLibHarness as OtcLibHarnessBase} from "../OtcLibHarness.sol";

// The desk slice's harness with one more read, the desk's whole record of a currency, so a start can pin it. The
// contract keeps the name OtcLibHarness, so the slice's specs read it unchanged; a conf lists this file or the
// original, never both.
contract OtcLibHarness is OtcLibHarnessBase {
    // The block's street price, the highest one seen, and when each was taken, from OtcLib's own namespaced slot.
    function recordOf(bytes32 ccy) external view returns (DataTypes.OtcSnapshot memory) {
        return OtcLib.snapshotOf(ccy);
    }
}
