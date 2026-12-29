// A contraction with the desk off asks the rate source nothing. Own file: its rate source records reads, not the model.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../../shared/models/VARQCallback_cvl.spec";
import "../setup/math/MetaVifi_exit_out_slice_definitions.spec";

methods {
    // SAFE: the rate source's rate, any answer; the read is recorded for the rule
    function _.rate(bytes32 currencyId) external => mvExitRateSourceRateCVL() expect uint256;
    // SAFE: the rate source's staleness, any answer; the read is recorded for the rule
    function _.isStale(bytes32 currencyId) external => mvExitRateSourceFlagCVL() expect bool;
    // SAFE: the rate source's pending print, any answer; the read is recorded for the rule
    function _.isPending(bytes32 currencyId) external => mvExitRateSourceFlagCVL() expect bool;
}

// Whether the call asked the rate source anything.
persistent ghost bool ghostMvExitRateSourceAsked;

// A rate read: recorded, and answered with any rate.
function mvExitRateSourceRateCVL() returns uint256 {
    ghostMvExitRateSourceAsked = true;
    uint256 answer;
    return answer;
}

// A staleness or pending read: recorded, and answered either way.
function mvExitRateSourceFlagCVL() returns bool {
    ghostMvExitRateSourceAsked = true;
    bool answer;
    return answer;
}

// --- high_level ---

// MV-HL-298: with the desk off, a contraction never asks the rate source.
// NOTE: Both modes, so no oracle rate, stale or rejected, changes what it pays. The desk's door quotes nothing before
// its rate checks, and the exit prices off the supply ratio and the vpAMM.
rule hlMvAContractionWithTheDeskOffAsksTheRateSourceNothing(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    require(_VarqExit.ftOf(id) != _VarqExit.rtOf(id), "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(_VarqExit.pRevOf(id) == 0, "SCOPE: the reverse desk's price unset, so the contraction is its VARQ leg");
    require(!ghostMvExitRateSourceAsked, "SCOPE: no read recorded before the call");

    _VarqExit.contraction(e, id, amount, data);

    assert(!ghostMvExitRateSourceAsked, "a contraction with the desk off asks the rate source nothing");
}

// --- reachability ---

// MV-RC-242: with the reverse desk's price unset, a contraction can go through.
// NOTE: The read rule asserts over the calls that return; this shows one returns with the desk off.
// NOTE: The example's start is not real: one raw unit of FT exists while balances are near 2^128. The code cannot hold
// it. The exit there is of that one raw unit: it buys nothing and pays nothing.
rule rcMvAContractionWithTheDeskOffCanGoThrough(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    require(_VarqExit.ftOf(id) != _VarqExit.rtOf(id), "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(_VarqExit.pRevOf(id) == 0, "SCOPE: the reverse desk's price unset, so the contraction is its VARQ leg");

    _VarqExit.contraction(e, id, amount, data);

    satisfy(true, "a contraction with the desk off goes through");
}
