// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// A byte-equal copy of the exercise leg of src/lib/TerminationLib.sol (terminate, its nine lines from the parked FT's
// reach to the burn) and of the struct of working values they write, so a rule can run the leg alone (MV-HL-206): at
// the door the release moves the same escrow in the same call. Only the entry and the function holding the nine lines
// are new; nothing in the nine lines is changed. A script checks the copy against the source; a change to the source's
// lines is a rebuild.
library TerminationLibExerciseCopy {
    /// @dev terminate's working values, kept in memory to stay inside the stack limit of the
    /// unoptimized coverage build
    struct WindDownLocals {
        uint256 xR;
        uint256 yF;
        uint256 wF;
        uint256 rate;
        uint256 rGot;
        uint256 fGot;
        uint256 exercisable;
        uint256 rExercised;
        uint256 requiredF;
        uint256 usdcToHub;
        uint256 userClaim;
        uint256 release;
    }

    // The entry: the leg at the supply ratio terminate reads before its pull, here taken as given.
    function exerciseStep(DataTypes.Currency storage c, uint256 rate) internal returns (uint256, uint256) {
        WindDownLocals memory s;
        s.rate = rate;
        _exercise(c, s);
        return (s.rExercised, s.usdcToHub);
    }

    function _exercise(DataTypes.Currency storage c, WindDownLocals memory s) private {
        s.exercisable = Math.mulDiv(c.zF, 1e18, s.rate); // what the parked FT can exercise
        s.rExercised = s.exercisable < c.zR ? s.exercisable : c.zR;
        s.requiredF = Math.mulDiv(s.rExercised, s.rate, 1e18); // at most the parked FT
        s.usdcToHub = s.rExercised / USDC_TO_WAD;
        c.zR -= s.rExercised;
        c.zF -= s.requiredF;
        c.sU -= s.usdcToHub;
        c.hU += s.usdcToHub;
        CoreLib.burn(c, s.requiredF, s.rExercised);
    }
}
