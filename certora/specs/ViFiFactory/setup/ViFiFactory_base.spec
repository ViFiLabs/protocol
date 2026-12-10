import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";

// The seed view's one neighbour of code is the core's record, a Solidity store at the factory's `meta`; construct's
// figure for a rule comes from the shared math harness, the same library code the view runs.
using MetaVifiRecordStandIn as _Record;
using MetaVifiMathHarness as _Math;

// The hook's frozen scales, a ghost pair per hook. The shared hook model names the core harness's key type, which this
// scene does not compile, so the one entry the view calls is answered here.
methods {
    function _.wadScales() external => vfWadScalesCVL(calledContract) expect (uint256, uint256) UNRESOLVED;
}

ghost mapping(address => uint64) ghostVfWadScale0;
ghost mapping(address => uint64) ghostVfWadScale1;

function vfWadScalesCVL(address h) returns (uint256, uint256) {
    return (ghostVfWadScale0[h], ghostVfWadScale1[h]);
}

definition EXCLUDED_FUNCTION_VF(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

function setupBoundariesViFiFactory() {
}

function setupViFiFactory(env e) {
    setupEnv(e);
    setupBoundariesViFiFactory();
    require(e.msg.value == 0, "SAFE: the seed view is not payable");
}
