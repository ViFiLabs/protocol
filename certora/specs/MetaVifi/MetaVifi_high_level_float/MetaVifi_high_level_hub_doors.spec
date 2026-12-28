// What a hub move, a push and a conversion leave. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
// MV-HL-64's named conditions, which the reverts rules MV-RV-50, 71 and 95 read too.
import "../setup/core/MetaVifi_reverts_definitions.spec";
// One answer per venue in a rule: neither a hub push nor a conversion writes a venue.
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// --- high_level ---

// MV-HL-63: a hub push leaves the float covering its reservation, buffer floor and unbooked loss.
rule hlMvAHubPushLeavesTheFloatAboveItsFloor(env e, bytes32 id, uint256 amount) {
    SETUP_MV(e, e);
    require(amount > 0, "SCOPE: a push that moves dollars, as a zero push takes nothing from the float");
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint floatFloor = residual + ghostMvAResU256 + _MetaVifi.navL(e) / BUFFER_FLOOR_DIVISOR_MV_CVL();

    _MetaVifi.pushToHub(e, id, amount);

    assert(ghostMvAU256 >= floatFloor, "the float keeps its reservation and buffer floor past the loss");
}

// MV-HL-64: with the escrow over its cap, anyone can convert the excess, also in a pause.
// NOTE: Read for a live registered currency at a top-level call, no ether sent, its escrow past the cap, sums in range.
rule hlMvAnExcessConversionGoesThroughForAnyCaller(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(CONVERT_CURRENCY_LIVE_MV(), "SCOPE: a live currency, as a terminated one refuses every door");
    require(convertLockOpenMV(), "SAFE: the core's transient lock is open at every top-level call");
    require(CONVERT_NO_ETHER_MV(e), "SCOPE: no ether sent, as the door is not payable");
    require(convertEscrowAboveTheCapMV(_MetaVifi.rrMax()),
        "SCOPE: an escrow above what the cap keeps, the excess the door exists to move");
    require(convertHubTakesTheExcessInRangeMV(_MetaVifi.rrMax()),
        "SCOPE: the hub and the excess it takes sum within 256 bits");

    _MetaVifi.convertExcessHeadroom@withrevert(e, id);

    assert(!lastReverted, "an excess conversion goes through for any caller in any pause state");
}

// MV-HL-64a: converting excess headroom refuses a call that carries ether.
// NOTE: No setup: convertExcessHeadroom is not payable, so the refusal holds in every state, for any id.
rule rvMvConvertExcessHeadroomRefusesEther(env e, bytes32 id) {
    bool noEther = CONVERT_NO_ETHER_MV(e);

    _MetaVifi.convertExcessHeadroom@withrevert(e, id);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "a conversion that carries ether is refused");
}

// MV-HL-64b: converting excess headroom is refused when the hub would pass 256 bits.
rule rvMvConvertExcessHeadroomRefusesAnExcessTheHubCannotHold(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror, as in MV-HL-64");
    require(!convertHubTakesTheExcessInRangeMV(_MetaVifi.rrMax()),
        "SCOPE: the hub plus the excess passes 256 bits, the one condition this rule breaks");

    _MetaVifi.convertExcessHeadroom@withrevert(e, id);

    assert(lastReverted, "a conversion whose excess the hub cannot hold is refused");
}
