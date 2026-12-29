// The AYC total as the sum of each listed venue's read. Own file: a harness of its own for AycLib.value and read.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";

// Own scene over the real AycLib.value and AycLib.read, two venue stand-ins reached by dispatch; no core.
// UNSAFE: optimistic loop_iter 3 drops a registry past three venues.
// UNSAFE: a venue that answers fewer than 32 bytes is out of scene.
using AycLibValueHarness as _AycValue;

methods {
    // SAFE: AycLib.value's venue reads land on the stand-ins, as the harness's own reads of the same venues do
    unresolved external in AycLib._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;

    // SAFE: the harness's own read of a venue lands on the same stand-in; the rule claims only on the two stand-ins
    unresolved external in AycLibValueHarness._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;

    function _AycValue.valueOf() external returns (uint256);
    function _AycValue.readOf(address) external returns (uint256, bool);
    function _AycValue.venueCount() external returns (uint256) envfree;
    function _AycValue.venueAt(uint256) external returns (address) envfree;
    function _AycValue.usdcTokenOf() external returns (address) envfree;
}

function setupMvAycValueSum(env e) {
    setupEnv(e);
    setupERC20();
    address token = _AycValue.usdcTokenOf();
    setupAycVenues(_AycValue, token);
    require(token != _AycValue, "SCOPE: USDC is a token of its own, not the core");
}

// Venue calls dispatch only to the stand-ins: any other listed venue runs no code.
function mvAycValueSumListsTheTwoStandIns() returns bool {
    return _AycValue.venueCount() == 2 && _AycValue.venueAt(0) == _AycVenueA && _AycValue.venueAt(1) == _AycVenueB;
}

// --- high_level ---

// MV-HL-311: the total over the venues is the sum of each venue's read.
rule hlMvTheAycTotalIsTheSumOfEachVenuesRead(env e) {
    setupMvAycValueSum(e);
    bool twoStandIns = mvAycValueSumListsTheTwoStandIns();

    uint256 readA;
    bool trustedA;
    readA, trustedA = _AycValue.readOf(e, _AycVenueA);
    uint256 readB;
    bool trustedB;
    readB, trustedB = _AycValue.readOf(e, _AycVenueB);

    uint256 total = _AycValue.valueOf(e);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns => total == readA + readB, "the AYC total is the sum of each venue's read");
}
