// A listed AYC venue as the core calls it: an arbitrary contract, run as the two stand-in venues of the harness.

import "../../../shared/tokens/erc20.spec";

using AycVenueStandIn as _AycVenueA;
using AycVenueStandInB as _AycVenueB;

methods {
    // SAFE: a venue refusal is a revert of the stand-in's code, seen by the core's catch and its plain reads
    // UNSAFE: a venue's reads follow its own state; reads changing on their own within one transaction are out of scene
    function _.valuationInUSDC() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: the venue's refusal is a revert of the stand-in's code, which the core's catch observes (AycLib.readState)
    function _.priceUpdatedAt() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: a venue refusal is a revert of the stand-in's code, which the core's catch sees (AycLib._withdrawableNow)
    function _.withdrawableNow() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: the venue's refusal is a revert of the stand-in's code, which the core's catch observes (AycLib.fund)
    // UNSAFE: the venue runs no code that calls back into the core
    function _.withdrawExact(uint256 usdcOut, address to) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: the venue's refusal is a revert of the stand-in's code, which reverts the plain call (AycLib.deployIdle)
    // UNSAFE: the venue runs no code that calls back into the core
    function _.deposit(uint256 usdcIn) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: a venue refusal reverts the plain call (delistAdapter, deployIdle) and, once it paid out, AycLib.fund; the
    // principal read of an unreadable venue in delistAdapter is a capped low-level read, and a refusal there keeps the venue listed
    function _.principal() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: the venue's refusal is a revert of the stand-in's code, which reverts the delisting (AycLib.delistAdapter)
    // UNSAFE: the venue runs no code that calls back into the core
    function _.sweep(address to) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: a refusal is a revert the plain call of listAdapter sees
    function _.metaVifi() external => metaVifiAycVenueCVL(calledContract) expect address UNRESOLVED;

    // SAFE: a refusal is a revert the plain call of listAdapter sees
    function _.usdc() external => usdcAycVenueCVL(calledContract) expect address UNRESOLVED;

    // SAFE: a refusal is a revert the plain call of listAdapter sees
    function _.isSynchronous() external => isSynchronousAycVenueCVL(calledContract) expect bool UNRESOLVED;

    // SAFE: a refusal is a revert the plain call of listAdapter sees
    function _.valuationRoundingBound() external
        => valuationRoundingBoundAycVenueCVL(calledContract) expect uint256 UNRESOLVED;

    function _AycVenueA.token() external returns (address) envfree;
    function _AycVenueA.stateCount() external returns (uint256) envfree;
    function _AycVenueA.valuationAt(uint256) external returns (uint256) envfree;
    function _AycVenueA.priceUpdatedAtAt(uint256) external returns (uint256) envfree;
    function _AycVenueA.withdrawableAt(uint256) external returns (uint256) envfree;
    function _AycVenueA.principalAt(uint256) external returns (uint256) envfree;
    function _AycVenueA.deliveredAt(uint256) external returns (uint256) envfree;
    function _AycVenueA.consumedAt(uint256) external returns (uint256) envfree;
    function _AycVenueA.refusesValuationAt(uint256) external returns (bool) envfree;
    function _AycVenueA.refusesPriceUpdatedAtAt(uint256) external returns (bool) envfree;
    function _AycVenueA.refusesWithdrawableAt(uint256) external returns (bool) envfree;
    function _AycVenueA.refusesPrincipalAt(uint256) external returns (bool) envfree;
    function _AycVenueA.refusesDepositAt(uint256) external returns (bool) envfree;
    function _AycVenueA.refusesWithdrawAt(uint256) external returns (bool) envfree;
    function _AycVenueA.depositCalls() external returns (uint256) envfree;
    function _AycVenueA.lastDeposited() external returns (uint256) envfree;
    function _AycVenueA.withdrawCalls() external returns (uint256) envfree;
    function _AycVenueA.lastAsked() external returns (uint256) envfree;
    function _AycVenueA.lastReceiver() external returns (address) envfree;
    function _AycVenueA.lastDelivered() external returns (uint256) envfree;

    function _AycVenueB.token() external returns (address) envfree;
    function _AycVenueB.stateCount() external returns (uint256) envfree;
    function _AycVenueB.valuationAt(uint256) external returns (uint256) envfree;
    function _AycVenueB.priceUpdatedAtAt(uint256) external returns (uint256) envfree;
    function _AycVenueB.withdrawableAt(uint256) external returns (uint256) envfree;
    function _AycVenueB.principalAt(uint256) external returns (uint256) envfree;
    function _AycVenueB.deliveredAt(uint256) external returns (uint256) envfree;
    function _AycVenueB.consumedAt(uint256) external returns (uint256) envfree;
    function _AycVenueB.refusesValuationAt(uint256) external returns (bool) envfree;
    function _AycVenueB.refusesPriceUpdatedAtAt(uint256) external returns (bool) envfree;
    function _AycVenueB.refusesWithdrawableAt(uint256) external returns (bool) envfree;
    function _AycVenueB.refusesPrincipalAt(uint256) external returns (bool) envfree;
    function _AycVenueB.refusesDepositAt(uint256) external returns (bool) envfree;
    function _AycVenueB.refusesWithdrawAt(uint256) external returns (bool) envfree;
    function _AycVenueB.depositCalls() external returns (uint256) envfree;
    function _AycVenueB.lastDeposited() external returns (uint256) envfree;
    function _AycVenueB.withdrawCalls() external returns (uint256) envfree;
    function _AycVenueB.lastAsked() external returns (uint256) envfree;
    function _AycVenueB.lastReceiver() external returns (address) envfree;
    function _AycVenueB.lastDelivered() external returns (uint256) envfree;
}

// What a venue reports of itself at listing: the core it serves, its USDC, whether it settles synchronously, the
// bound its valuation rounds within, and whether it refuses the reads. Constants of the venue, never written.
persistent ghost mapping(address => address) ghostAycVenueMetaVifi;
persistent ghost mapping(address => address) ghostAycVenueUsdc;
persistent ghost mapping(address => bool) ghostAycVenueIsSynchronous;
persistent ghost mapping(address => uint256) ghostAycVenueRoundingBound;
persistent ghost mapping(address => bool) ghostAycVenueRefusesSelfReport;

function metaVifiAycVenueCVL(address venue) returns address {
    if (ghostAycVenueRefusesSelfReport[venue]) {
        revert("the venue refuses its self report");
    }
    return ghostAycVenueMetaVifi[venue];
}

function usdcAycVenueCVL(address venue) returns address {
    if (ghostAycVenueRefusesSelfReport[venue]) {
        revert("the venue refuses its self report");
    }
    return ghostAycVenueUsdc[venue];
}

function isSynchronousAycVenueCVL(address venue) returns bool {
    if (ghostAycVenueRefusesSelfReport[venue]) {
        revert("the venue refuses its self report");
    }
    return ghostAycVenueIsSynchronous[venue];
}

function valuationRoundingBoundAycVenueCVL(address venue) returns uint256 {
    if (ghostAycVenueRefusesSelfReport[venue]) {
        revert("the venue refuses its self report");
    }
    return ghostAycVenueRoundingBound[venue];
}

// The two stand-in venues: every listed venue of a scene is one of them.
definition AYC_VENUE_STAND_IN(address venue) returns bool =
    venue == _AycVenueA || venue == _AycVenueB;

function setupAycVenues(address core, address usdc) {
    require(_AycVenueA != _AycVenueB && !AYC_VENUE_STAND_IN(core) && !AYC_VENUE_STAND_IN(usdc)
        && !AYC_VENUE_STAND_IN(0),
        "SCOPE: the two venues are deployed contracts of their own, neither the core nor its USDC");
    require(_AycVenueA.token() == usdc && _AycVenueB.token() == usdc,
        "TRUSTED: a listed venue moves its reported USDC, which listAdapter checks is the core's (AycLib.listAdapter)");
    require(ghostAycVenueUsdc[core] == usdc && !ghostAycVenueRefusesSelfReport[core],
        "SAFE: binds the core's own USDC read to its immutable USDC");
}
