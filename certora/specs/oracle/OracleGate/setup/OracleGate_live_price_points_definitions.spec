// NGN from its registration on the client's settings, and the one price each point rule sends through the gate.

import "../OracleGate_valid_state.spec";
import "OracleGate_solo.spec";
import "OracleGate_properties_definitions.spec";

// The block time of the registration.
definition OG_NGN_START() returns mathint = 1794873600;

definition OG_ONE_HOUR() returns mathint = 3600;

// NGN's genesis rate, 1,329 per dollar (config: config/ngn.config.toml zk_oracle.genesis_rate).
definition OG_NGN_GENESIS_RATE() returns uint256 = 1329000000000000000000;

// The first price after the registration, 1,335 per dollar.
definition OG_NGN_FIRST_PRICE() returns uint256 = 1335000000000000000000;

// The real registration, on the limits the client's NGN file gives.
function registerOgNgn(env e) {
    setupOracleGateCore(e);
    requireInvariant unregisteredCurrencyHoldsNoDroppedPrint(e, ghostOgCurrencyId);
    require(e.block.timestamp == OG_NGN_START(), "SCOPE: one start time for every later block of the example");
    DataTypes.OracleGuardParams limits;
    // (config: config/ngn.config.toml zk_oracle.band_bps, zk_oracle.move_budget_bps, zk_oracle.tau_o, zk_oracle.tau_m,
    // zk_oracle.tau_stale)
    require(limits.bandBps == 1000 && limits.moveBudgetBps == 2500 && limits.tauO == 86400
        && limits.tauM == 86400 && limits.tauStale == 259200,
        "SCOPE: the limits the client's NGN file gives, a print age of one day and a staleness age of three");
    _OracleGate.registerCurrency(e, ghostOgCurrencyId, OG_NGN_GENESIS_RATE(), limits);
}

// The real retune to the longest print age the gate allows. The staleness age rises too, as it must stay longer.
function raiseOgNgnAgeToTheLongest(env e) {
    DataTypes.OracleGuardParams limits;
    // (config: config/ngn.config.toml zk_oracle.band_bps, zk_oracle.move_budget_bps, zk_oracle.tau_m, -)
    require(limits.bandBps == 1000 && limits.moveBudgetBps == 2500 && limits.tauO == _OracleGate.TAU_O_MAX()
        && limits.tauM == 86400 && limits.tauStale == 432000,
        "SCOPE: the longest print age, 72 hours, with a staleness age of five days, the rest as the file gives");
    _OracleGate.setGuard(e, ghostOgCurrencyId, limits);
}

// The one price OracleZk holds, signed the given number of hours after the registration.
function pinOgNgnFirstPrice(mathint signedAfterHours) {
    require(ogPrintRate() == OG_NGN_FIRST_PRICE()
        && ogPrintPublishedAt() == OG_NGN_START() + signedAfterHours * OG_ONE_HOUR(),
        "SCOPE: the one price OracleZk holds and its signed time, inside the 10% band of the genesis rate");
}

// A block the given number of hours after the registration.
function pinOgNgnBlock(env e, mathint hoursAfter) {
    setupOracleGateCore(e);
    require(e.block.timestamp == OG_NGN_START() + hoursAfter * OG_ONE_HOUR(),
        "SCOPE: the block's time, in whole hours after the registration");
}

// The registration, the retune, and a price signed at hour 0 with its two later blocks, hours 72 and 73.
function setupOgAPriceAtTheLongestAge(env eStart, env eAccept, env eLive) {
    registerOgNgn(eStart);
    raiseOgNgnAgeToTheLongest(eStart);
    pinOgNgnFirstPrice(0);
    pinOgNgnBlock(eAccept, 72);
    pinOgNgnBlock(eLive, 73);
}

// The registration, and the first price signed and sent one hour later.
function setupOgTheFirstPrice(env eStart, env eAccept) {
    registerOgNgn(eStart);
    pinOgNgnFirstPrice(1);
    pinOgNgnBlock(eAccept, 1);
}
