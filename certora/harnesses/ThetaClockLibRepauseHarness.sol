// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";
import {ThetaClockLibHarness} from "./ThetaClockLibHarness.sol";

// The theta clock slice with one more entry, a pause change: the four lines of TerminationLib._repause over the
// slice's one clock, with the time given for the block's, calling ThetaClockLib.repause as written. It adds no
// storage: the clock is the slice's. A script checks the four lines against the source; a change to them is a
// rebuild.
contract ThetaClockLibRepauseHarness is ThetaClockLibHarness {
    using ThetaClockLib for DataTypes.ThetaClock;

    // TerminationLib._repause is private: a clock above its floor is skipped, one below is settled and stored.
    function repause(uint256 t, uint256 cOld, uint256 gOld) external {
        DataTypes.ThetaClock memory k = clock;
        if (!k.below) return;
        k.repause(t, cOld, gOld);
        clock = k;
    }
}
