// The contract alias, methods entries and helper functions of the MetaVifi venue slice spec, which imports this file.

import "MetaVifi_ayc_fund_dispatch_ledger.spec";

// Own scene over the real WaterfallLib.markYield and AycLib.fund, two venue stand-ins reached by dispatch; no core.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies or three venues.
// UNSAFE: a venue that answers fewer than 32 bytes is out of scene.
// UNSAFE: a venue that burns its own gas is out of scene.
using WaterfallLibMarkHarness as _WaterfallMark;

methods {
    function _WaterfallMark.markYield(uint256, uint256) external returns (uint256, uint256, uint256);
    function _WaterfallMark.fund(uint256) external returns (uint256);
    function _WaterfallMark.usdcToken() external returns (address) envfree;
    function _WaterfallMark.currencyCount() external returns (uint256) envfree;
    function _WaterfallMark.currencyAt(uint256) external returns (bytes32) envfree;
    function _WaterfallMark.venueCount() external returns (uint256) envfree;
    function _WaterfallMark.venueAt(uint256) external returns (address) envfree;
    function _WaterfallMark.watermarkOf(address) external returns (uint256) envfree;
}

function setupMvVenueSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _WaterfallMark.usdcToken();
    setupAycVenues(_WaterfallMark, token);
    require(token != _WaterfallMark, "SCOPE: USDC is a token of its own, not the core");
    // The USDC's address is free apart from the scene's other contracts; the stub sits there for fund's reads.
    require(token == _AycUsdcStub, "SAFE: the USDC sits at its balance stub");
    // The caps' writers: listAdapter and stepAdapterCap after _requireGasCaps; delistAdapter deletes with the listing.
    require(currentContract.ayc.params[_AycVenueA].readGas >= 50000
        && currentContract.ayc.params[_AycVenueA].readGas <= 1200000
        && currentContract.ayc.params[_AycVenueA].writeGas >= 150000
        && currentContract.ayc.params[_AycVenueA].writeGas <= 3000000
        && currentContract.ayc.params[_AycVenueB].readGas >= 50000
        && currentContract.ayc.params[_AycVenueB].readGas <= 1200000
        && currentContract.ayc.params[_AycVenueB].writeGas >= 150000
        && currentContract.ayc.params[_AycVenueB].writeGas <= 3000000,
        "SAFE: a listed venue's caps passed _requireGasCaps, read 50,000-1,200,000 and write 150,000-3,000,000");
}

// The skipped-venue payout's case, shared with its revert rules: the first venue refuses, the second answers and pays.
function setupMvVenueSliceFundCase(env e) {
    setupMvVenueSlice(e);
    require(e.msg.value == 0, "SCOPE: fund is a library call of the core; its harness wrapper takes no ether");
    require(mvVenueSliceListsTheTwoStandIns(), "UNSAFE: the registry lists the two stand-ins, a single venue is cut");
    uint256 stateA = _AycVenueA.stateCount();
    uint256 stateB = _AycVenueB.stateCount();
    require(_AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesWithdrawAt(stateA),
        "SCOPE: the case, the first venue refuses its value read or its withdrawal");
    require(!_AycVenueB.refusesValuationAt(stateB) && _AycVenueB.valuationAt(stateB) > 0
        && !_AycVenueB.refusesWithdrawAt(stateB),
        "SCOPE: the case, the second venue answers a value and does not refuse its withdrawal");
}

// The gas fund's first ask of a venue must hold: two reads and two writes at its caps, with the 1/64 each call keeps
// back (AycLib._requireAsk, _withReserve, rounded up).
definition MV_FUND_ASK_FLOOR(mathint readGas, mathint writeGas) returns mathint =
    ((2 * readGas + 2 * writeGas) * 64 + 62) / 63;

// fund's gas floor: the gas the call holds covers the first ask of each stand-in.
definition MV_GAS_COVERS_BOTH_ASKS(mathint gasLeft, mathint readA, mathint writeA, mathint readB, mathint writeB)
    returns bool = gasLeft >= MV_FUND_ASK_FLOOR(readA, writeA) && gasLeft >= MV_FUND_ASK_FLOOR(readB, writeB);

// The second venue holds the USDC its withdrawal delivers, or its transfer fails.
definition MV_SECOND_HOLDS_WHAT_IT_DELIVERS(mathint held, mathint delivered) returns bool = held >= delivered;

// The idle USDC and the second venue's delivery reach the payout.
definition MV_IDLE_AND_SECOND_COVER_THE_PAYOUT(mathint idle, mathint delivered, mathint amount) returns bool =
    idle + delivered >= amount;

// Venue calls dispatch only to the stand-ins: any other listed venue runs no code.
function mvVenueSliceListsTheTwoStandIns() returns bool {
    return _WaterfallMark.venueCount() == 2 && _WaterfallMark.venueAt(0) == _AycVenueA
        && _WaterfallMark.venueAt(1) == _AycVenueB;
}

// The ids in the first three registry slots are distinct.
function mvVenueSliceIdsDistinct() returns bool {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    return n < 2 || (c0 != c1 && (n < 3 || (c0 != c2 && c1 != c2)));
}

// The state a stand-in's views answer at after one move, as its unchecked counter steps.
function mvVenueNextState(uint256 s) returns uint256 {
    return s == max_uint256 ? 0 : require_uint256(s + 1);
}
