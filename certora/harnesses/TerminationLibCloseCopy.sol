// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// A byte-equal copy of the close of src/lib/TerminationLib.sol (terminate, its seven lines from the holders' claim to
// the new float) and of the struct of working values they write, so a rule can run the close alone (MV-HL-212): at the
// door these lines run after the exercise and the cancellation, on the escrow those leave. Only the entry and the
// function holding the seven lines are new; nothing in the seven lines is changed. A script checks the copy against
// the source; a change to the source's lines is a rebuild.
library TerminationLibCloseCopy {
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

    // The entry: the close at the holders' FT terminate reads before its pull, here taken as given.
    function closeStep(DataTypes.Currency storage c, uint256 wF, uint256 aU, uint256 lockedD)
        internal
        returns (uint256, uint256)
    {
        WindDownLocals memory s;
        s.wF = wF;
        return _close(c, s, aU, lockedD);
    }

    function _close(DataTypes.Currency storage c, WindDownLocals memory s, uint256 aU, uint256 lockedD)
        private
        returns (uint256 vaultTake, uint256 newAU)
    {
        s.userClaim = Math.mulDiv(s.wF, 1e6, lockedD, Math.Rounding.Ceil);
        s.release = c.sU > s.userClaim ? c.sU - s.userClaim : 0;
        vaultTake = c.qU + c.hU + s.release;
        c.qU = 0;
        c.hU = 0;
        c.sU -= s.release;
        newAU = aU + vaultTake;
    }
}
