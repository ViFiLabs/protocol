// The helper functions of the VifiUSDC LinkedMetaVifi venue point runner, which imports this file.

import "../../MetaVifi/setup/currency/MetaVifi_currency_deployment_bounds_multi.spec";

methods {
    // UNSAFE: the caller sends the gas the venue calls need, at most 8,533,334
    function AycLib._requireGas(uint256 budget) internal => NONDET;
}

// What the one listed venue holds of the reserved dollar. A deployment leaves 1% of the float idle (floatBufferFloor).
definition UM_VENUE_POINT_DEPLOYED() returns uint256 = 990000;

// The one listed venue's gas caps as the code admits them, and its answers: a lending market fully lent out.
function umPinCapacityVenueCapsAndAnswers() {
    require(_MetaVifi.ayc.params[_AycVenueA].readGas >= 50000 && _MetaVifi.ayc.params[_AycVenueA].readGas <= 1200000,
        "SAFE: listAdapter and stepAdapterCap write a listed venue's read gas only past _requireGasCaps");
    require(_MetaVifi.ayc.params[_AycVenueA].writeGas >= 150000
        && _MetaVifi.ayc.params[_AycVenueA].writeGas <= 3000000,
        "SAFE: listAdapter and stepAdapterCap write a listed venue's write gas only past _requireGasCaps");
    uint256 s = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == UM_VENUE_POINT_DEPLOYED()
        && !_AycVenueA.refusesWithdrawableAt(s) && _AycVenueA.withdrawableAt(s) == 0
        && _AycVenueA.refusesWithdrawAt(s),
        "SCOPE: the venue values what it holds, reports none of it payable and refuses to pay, a lent out market");
}

// An address a deployed contract or a user can have, and none of the scene's contracts.
function umVenuePointIsItsOwnAddress(address a) returns bool {
    return to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a) && a != _MetaVifi && a != _VifiUSDC && a != _AycVenueA
        && a != _AycVenueB && a != _MetaVifi.usdc() && a != _MetaVifi.poolManager();
}

// The parties and the two outside contracts, each an address of its own; the holder may be paid at its own address.
// No currency is registered, so there is no co-signer.
function umPinTheVenuePointAddresses(address receiver, address controller) {
    address usdc = _MetaVifi.usdc();
    address pm = _MetaVifi.poolManager();
    address keeper = ghostMvKeeper;
    address factory = ghostMvFactory;
    require(to_mathint(usdc) > 65535 && !DB_CORE_LIBRARY(usdc) && to_mathint(pm) > 65535 && !DB_CORE_LIBRARY(pm),
        "SCOPE: the USDC and the PoolManager are neither a precompile nor one of the core's libraries");
    require(umVenuePointIsItsOwnAddress(keeper) && umVenuePointIsItsOwnAddress(factory) && keeper != factory,
        "SCOPE: the keeper and the factory are two addresses of their own");
    require(umVenuePointIsItsOwnAddress(controller) && umVenuePointIsItsOwnAddress(receiver)
        && controller != keeper && controller != factory && receiver != keeper && receiver != factory,
        "SCOPE: the holder and the receiver are outsiders, apart from the keeper and the factory");
}

// The clock and the vault's other books as this history leaves them: one dollar deposited at no fee, one share minted,
// and that share priced at a dollar and burned.
function umPinTheVenuePointBooks(env e) {
    require(e.block.timestamp == 1794873601, "SCOPE: the claim at Unix 1794873601, in November 2026");
    require(DB_CHAIN_TIME_FLOOR() <= ghostVuLastFeeAccrual64 && ghostVuLastFeeAccrual64 <= e.block.timestamp,
        "SCOPE: the last fee accrual at a block time the chain has passed");
    require(ghostVuEntryFeeBps16 == 0 && ghostVuExitFeeBps16 == 0 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0 && ghostVuPendingFees256 == 0 && ghostVuFeeDustWad256 == 0,
        "SCOPE: no fee set yet, as the constructor leaves them, so none is queued");
    require(ghostERC20TotalSupply256[_VifiUSDC] == 0, "SCOPE: the one share was burned when its epoch was priced");
    require(ghostVuHighWaterMark256 == 10^18, "SCOPE: the high-water mark at one dollar, as the first deposit sets it");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
}

// The claim point with 0.99 of its reserved dollar deployed into the one listed venue, which the residual reads at that
// value, and 0.01 idle in the core; the vault holds no USDC. Every pin is a require.
function umPinCapacityVenuePoint(env e, address receiver, address controller, address usdc) {
    uint64 epoch = 1;
    require(e.msg.sender == controller, "SCOPE: the controller claims for itself");
    require(ghostVuEpochIndex64 == 2 && ghostVuSettlementEpoch64 == 2 && ghostVuOutstandingObligation256 == 1000000,
        "SCOPE: epoch 1 priced and paid in full, so epoch 2 is open and next to settle, a dollar outstanding");
    require(ghostVuEpochFulfilled[epoch] && ghostVuEpochObligation256[epoch] == 1000000
        && ghostVuEpochPaid256[epoch] == 1000000 && ghostVuEpochSharesRequested256[epoch] == 10^18,
        "SCOPE: epoch 1 owes a dollar for 1e18 shares, all paid");
    require(ghostVuRequested256[epoch][controller] == 10^18 && ghostVuClaimed256[epoch][controller] == 0
        && ghostVuEpochClaimedShares256[epoch] == 0 && ghostVuEpochDelivered256[epoch] == 0,
        "SCOPE: the controller asked the whole batch, none claimed");
    require(ghostVuControllerEpochsLength[controller] == 1 && ghostVuControllerEpochsElements[controller][0] == 1
        && ghostVuClaimHead256[controller] == 0,
        "SCOPE: epoch 1 the controller's one request, at its cursor");
    require(ghostMvPausedUntil256 == 0, "SCOPE: no pause ever set");
    require(ghostMvAU256 == 1000000 && ghostMvAResU256 == 1000000 && ghostMvTU256 == 0
        && ghostMvCurrencyIdsLength == 0,
        "SCOPE: a dollar of float, all reserved, nothing else booked");
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == _AycVenueA && ghostMvAycListed[_AycVenueA]
        && !ghostMvAycClosed[_AycVenueA] && ghostMvAycMarked256[_AycVenueA] == UM_VENUE_POINT_DEPLOYED(),
        "SCOPE: one listed venue, open, its watermark the USDC deployed into it");
    require(ghostERC20Balances128[usdc][_MetaVifi] == 1000000 - UM_VENUE_POINT_DEPLOYED()
        && ghostERC20Balances128[usdc][_VifiUSDC] == 0
        && ghostERC20Balances128[usdc][_AycVenueA] == UM_VENUE_POINT_DEPLOYED(),
        "SCOPE: the venue holds 0.99 USDC, the core the 0.01 a deployment must leave idle, the vault none");
    require(ghostUmCapacityVenueValue128 == UM_VENUE_POINT_DEPLOYED(),
        "SCOPE: the residual reads the venue at what it holds, so the claim view announces the claim");
    umPinTheVenuePointAddresses(receiver, controller);
    umPinTheVenuePointBooks(e);
    umPinCapacityVenueCapsAndAnswers();
}

// A claim the controller makes for a receiver while the core's reservation covers what the vault's funded epochs
// still owe; unlike the claim point's promise it says nothing of where the core's USDC sits.
function umVenueClaimPromised(env e, address receiver, address controller) returns bool {
    return umCapacityCallerOpensIt(e) && umClaimCallerIsTheController(e, controller)
        && umCapacityReceiverIsNotZero(receiver) && umClaimReservationCoversTheOpenEpochs(e)
        && umCapacityBooksWithinUsdcWidth(0);
}
