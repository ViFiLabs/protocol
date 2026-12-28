// A call keeps the other currency's escrow, hub and fee books. Own file: by topic only.

import "MetaVifi_currency_pair_state_transitions.spec";

// The functions that write and take a currency id. Out: the swaps, for a later full point; the termination functions,
// which the baseline cuts; registerCurrency, which the lane's mode setup cuts; the views, which write nothing.
definition ID_DOOR_MV(method f) returns bool =
    f.selector == sig:pushToHub(bytes32, uint256).selector
    || f.selector == sig:pullFromHub(bytes32, uint256).selector
    || f.selector == sig:addDepth(bytes32, uint256).selector
    || f.selector == sig:removeDepth(bytes32, uint256).selector
    || f.selector == sig:deployHubToHeadroom(bytes32, uint256).selector
    || f.selector == sig:convertExcessHeadroom(bytes32).selector
    || f.selector == sig:claimFiat(bytes32, uint256).selector
    || f.selector == sig:claimRent(bytes32, address).selector
    || f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector
    || f.selector == sig:requestRemoveLiquidity(bytes32, address, uint256).selector
    || f.selector == sig:removeLiquidity(bytes32, address, uint256, uint256).selector
    || f.selector == sig:claimBook(bytes32, address).selector
    || f.selector == sig:sweepssAMM(bytes32).selector
    || f.selector == sig:cosignTermination(bytes32).selector
    || f.selector == sig:pause(bool, bytes32, uint256).selector
    || f.selector == sig:setAlphaBps(bytes32, uint256).selector
    || f.selector == sig:setOtcFloors(bytes32, uint256, uint256).selector
    || f.selector == sig:syncTheta(bytes32).selector;

// Calls the function f for the currency id, every other argument free.
function callWithId(env e, method f, bytes32 id) {
    uint256 x;
    uint256 y;
    uint256 z;
    address who;
    bool isGlobal;
    if (f.selector == sig:pushToHub(bytes32, uint256).selector) {
        _MetaVifi.pushToHub(e, id, x);
    } else if (f.selector == sig:pullFromHub(bytes32, uint256).selector) {
        _MetaVifi.pullFromHub(e, id, x);
    } else if (f.selector == sig:addDepth(bytes32, uint256).selector) {
        _MetaVifi.addDepth(e, id, x);
    } else if (f.selector == sig:removeDepth(bytes32, uint256).selector) {
        _MetaVifi.removeDepth(e, id, x);
    } else if (f.selector == sig:deployHubToHeadroom(bytes32, uint256).selector) {
        _MetaVifi.deployHubToHeadroom(e, id, x);
    } else if (f.selector == sig:convertExcessHeadroom(bytes32).selector) {
        _MetaVifi.convertExcessHeadroom(e, id);
    } else if (f.selector == sig:claimFiat(bytes32, uint256).selector) {
        _MetaVifi.claimFiat(e, id, x);
    } else if (f.selector == sig:claimRent(bytes32, address).selector) {
        _MetaVifi.claimRent(e, id, who);
    } else if (f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector) {
        _MetaVifi.addLiquidity(e, id, who, x, y, z);
    } else if (f.selector == sig:requestRemoveLiquidity(bytes32, address, uint256).selector) {
        _MetaVifi.requestRemoveLiquidity(e, id, who, x);
    } else if (f.selector == sig:removeLiquidity(bytes32, address, uint256, uint256).selector) {
        _MetaVifi.removeLiquidity(e, id, who, x, y);
    } else if (f.selector == sig:claimBook(bytes32, address).selector) {
        _MetaVifi.claimBook(e, id, who);
    } else if (f.selector == sig:sweepssAMM(bytes32).selector) {
        _MetaVifi.sweepssAMM(e, id);
    } else if (f.selector == sig:cosignTermination(bytes32).selector) {
        _MetaVifi.cosignTermination(e, id);
    } else if (f.selector == sig:pause(bool, bytes32, uint256).selector) {
        _MetaVifi.pause(e, isGlobal, id, x);
    } else if (f.selector == sig:setAlphaBps(bytes32, uint256).selector) {
        _MetaVifi.setAlphaBps(e, id, x);
    } else if (f.selector == sig:setOtcFloors(bytes32, uint256, uint256).selector) {
        _MetaVifi.setOtcFloors(e, id, x, y);
    } else {
        _MetaVifi.syncTheta(e, id);
    }
}

// MV-VT-20: swaps and termination aside, a call for one currency leaves another's dollar books unmoved.
// UNSAFE: swaps, terminations, registerCurrency, setOtcPrices, setThetaMin are not checked; we lose a break in them
rule vtMvDoorForOneIdLeavesTheOther(env e, method f, bytes32 a, bytes32 b) filtered { f -> ID_DOOR_MV(f) } {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    callWithId(e, f, a);

    assert(ghostMvCurrencySU256[b] == escrowBefore && ghostMvCurrencyHU256[b] == hubBefore,
        "a door for one currency leaves the other's escrow and hub");
    assert(ghostMvCurrencyQU256[b] == vaultFeesBefore && ghostMvCurrencyBU256[b] == rentBookBefore,
        "a door for one currency leaves the other's two fee books");
}
