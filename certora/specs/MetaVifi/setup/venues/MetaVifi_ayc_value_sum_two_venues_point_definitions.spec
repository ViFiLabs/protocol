// One start of the AYC value slice: two venues at the deployment's settings, both read above zero.

import "../../../shared/env.spec";
import "../../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";

// Both venues, listed with the settings the deployment gives them. The value sum loads these fields and no other.
function mvAycValueSumVenuesAsListed(env e) {
    require(to_mathint(e.block.timestamp) == 1799193600, "SCOPE: one day for the read, after both listings");
    require(to_mathint(_AycVenueA) > 65535 && to_mathint(_AycVenueB) > 65535 && to_mathint(currentContract) > 65535
        && to_mathint(_AycVenueA.token()) > 65535,
        "SCOPE: the core, its USDC and both venues are contracts, none at a precompile's address");
    // (config: config.toml ayc.gas.8453, the rows of both venues, read_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        && currentContract.ayc.params[_AycVenueB].readGas == 70000,
        "SCOPE: each venue's read gas, as the deployment's config sets");
    // (config: config.toml ayc.max_age, ayc.exposure_cap)
    require(currentContract.ayc.params[_AycVenueA].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueB].maxAge == 2592000,
        "SCOPE: a price counts as fresh for 30 days, as the deployment's config sets");
    require(currentContract.ayc.params[_AycVenueA].exposureCap == 500000000000
        && currentContract.ayc.params[_AycVenueB].exposureCap == 500000000000,
        "SCOPE: a cap of 500,000 USDC for each venue, as the deployment's config sets");
    require(currentContract.aycMarked[_AycVenueA] == 400000000000
        && currentContract.aycMarked[_AycVenueB] == 300000000000,
        "SCOPE: the first venue last marked at 400,000 USDC, the second at 300,000");
}

// Both venues answer, each a little above its watermark.
function mvAycValueSumVenuesAnswer(env e) {
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    require(!_AycVenueA.refusesValuationAt(sA) && _AycVenueA.valuationAt(sA) == 400100000000
        && !_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 300050000000,
        "SCOPE: the first venue reads 400,100 USDC and the second 300,050");
    require(!_AycVenueA.refusesPriceUpdatedAtAt(sA) && _AycVenueA.priceUpdatedAtAt(sA) == e.block.timestamp
        && !_AycVenueB.refusesPriceUpdatedAtAt(sB) && _AycVenueB.priceUpdatedAtAt(sB) == e.block.timestamp - 259200,
        "SCOPE: the first venue's price is of this block, the second one's was relayed three days before");
}
