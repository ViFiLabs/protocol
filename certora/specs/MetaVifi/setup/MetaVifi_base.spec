import "../../shared/env.spec";
import "../../shared/tokens/erc20.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/ReentrancyGuardTransient_cvl.spec";
import "../../shared/bitops.spec";
import "../../shared/math.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/libraries/GenesisMath.spec";
import "../../shared/libraries/ssAMMMath.spec";
import "core/MetaVifi_storage.spec";
import "venues/MetaVifi_ayc_fund_dispatch.spec";
import "core/MetaVifi_upgrade_surface.spec";

using MetaVifiHarness as _MetaVifi;

methods {
    function _MetaVifi.entered() external returns (bool) envfree;
    function _MetaVifi.reentrancyGuardWord() external returns (uint256) envfree;
    function _MetaVifi.thetaMinFloor() external returns (uint256) envfree;
}

definition EXCLUDED_FUNCTION_MV(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants

// UNSAFE: at most two registered currencies, the bounded regime; a registration pushing a third id is cut.
// PROVER: every shipped conf unrolls loops three times or more, one above the bound, so a registry walk ends inside it
definition MAX_CURRENCY_IDS() returns mathint = 2;

// UNSAFE: at most two listed venues, the bounded regime; a listing pushing a third venue is cut.
// PROVER: every shipped conf unrolls loops three times or more, one above the bound, so a venue walk ends inside it
definition MAX_AYC_VENUES() returns mathint = 2;

// Key domains: the currency ids and the venues the per currency and per venue hooks admit. Each mode layer sizes the
// currency domain in its setupMetaVifiCurrencyMode().

// SCOPE: two pinned symbolic currency ids stand for any
persistent ghost bytes32 ghostMvCurrencyIdOne {
    // TRUSTED: an id is the hash of a currency name (ViFiFactory.createCurrency); the global pause copy sits at zero
    axiom ghostMvCurrencyIdOne != to_bytes32(0);
}
persistent ghost bytes32 ghostMvCurrencyIdTwo {
    // TRUSTED: an id is the hash of a currency name (ViFiFactory.createCurrency); the global pause copy sits at zero
    axiom ghostMvCurrencyIdTwo != to_bytes32(0);
}

definition VALID_CURRENCY(bytes32 id) returns bool =
    id == ghostMvCurrencyIdOne || id == ghostMvCurrencyIdTwo;

// SCOPE: two distinct pinned symbolic venues stand for any pair of listed venues.
persistent ghost address ghostMvVenueOne {
    // SAFE: listAdapter refuses the zero venue (AycLib.listAdapter)
    axiom ghostMvVenueOne != 0;
}
persistent ghost address ghostMvVenueTwo {
    // SAFE: listAdapter refuses the zero venue (AycLib.listAdapter)
    axiom ghostMvVenueTwo != 0;
    axiom ghostMvVenueTwo != ghostMvVenueOne;
}

definition VALID_VENUE(address venue) returns bool =
    venue == ghostMvVenueOne || venue == ghostMvVenueTwo;

// SAFE: retyped file level USDC_TO_WAD, EPSILON and BUFFER_FLOOR_DIVISOR of MetaVifi.sol, with no getter for them.
definition USDC_TO_WAD_MV_CVL() returns mathint = 1000000000000;
definition EPSILON_MV_CVL() returns mathint = 1000000000;
definition BUFFER_FLOOR_DIVISOR_MV_CVL() returns mathint = 100;

// SAFE: retyped internal Q96 and BPS of MetaVifi.sol, which exposes no getter for them.
definition Q96_MV_CVL() returns mathint = 79228162514264337593543950336;
definition BPS_MV_CVL() returns mathint = 10000;

// SAFE: retyped MAX_PAUSE_DURATION, ALLOCATOR_DEFEND_CAP_BPS and MIN_DEFEND_WINDOW; no getter
definition MAX_PAUSE_DURATION_MV_CVL() returns mathint = 604800;
definition ALLOCATOR_DEFEND_CAP_BPS_MV_CVL() returns mathint = 2500;
definition MIN_DEFEND_WINDOW_MV_CVL() returns mathint = 86400;

// SAFE: retyped the four RAMP_ bounds of MetaVifi.sol; no getter
definition RAMP_INITIAL_MAX_BPS_MV_CVL() returns mathint = 500;
definition RAMP_STEP_MAX_BPS_MV_CVL() returns mathint = 500;
definition RAMP_CEILING_MAX_BPS_MV_CVL() returns mathint = 4000;
definition RAMP_WINDOW_MIN_MV_CVL() returns mathint = 86400;

// SAFE: retyped file level AYC_MAX_AGE_MIN, AYC_MAX_AGE_MAX and AYC_AGE_WARN_BPS of AycLib.sol, with no getter.
definition AYC_MAX_AGE_MIN_MV_CVL() returns mathint = 86400;
definition AYC_MAX_AGE_MAX_MV_CVL() returns mathint = 2592000;
definition AYC_AGE_WARN_BPS_MV_CVL() returns mathint = 7000;

// SAFE: retyped internal MAX_OTC_FLOOR of OtcLib.sol and PAD of VARQLib.sol, which expose no getter.
definition MAX_OTC_FLOOR_MV_CVL() returns mathint = 1000000000000000000;
definition PAD_MV_CVL() returns mathint = 1;

// SAFE: retyped internal WAD and IOTA of GenesisMath.sol, which the core inlines; no getter exposes them.
definition WAD_MV_CVL() returns mathint = 1000000000000000000;
definition IOTA_MV_CVL() returns mathint = 100000000000000000;

// SAFE: retyped literal 1e6 of TerminationLib.sol and OtcLib.sol, the USDC unit and price scale; no constant names it.
definition USDC_UNIT_MV_CVL() returns mathint = 1000000;

// SAFE: retyped file level SSAMM_MINIMUM_LIQUIDITY of ssAMMHook.sol, which CoreLib.sol reads for the live share count.
definition SSAMM_MINIMUM_LIQUIDITY_MV_CVL() returns mathint = 1000;

function setupBoundariesMetaVifi() {
}

function setupMetaVifi(env e) {
    setupEnv(e);
    setupBoundariesMetaVifi();
    setupERC20();
    setupReentrancyGuardTransient(_MetaVifi);
    require(_MetaVifi.reentrancyGuardWord() == 0,
        "SAFE: transient storage is clear at a transaction's start");
    require(e.msg.value == 0, "SAFE: no function of the core is payable");
    require(ghostMvVault != 0, "TRUSTED: the deploy binds the vault through setVault, from initialize");
    require(ghostMvFactory != 0, "TRUSTED: the deploy binds the factory through setFactory, from initialize");
    require(ghostMvKeeper != 0, "TRUSTED: the deploy binds the keeper through setKeeper, from initialize");
    require(forall address v. !VALID_VENUE(v) => (
        !ghostMvAycListed[v]
        && ghostMvAycParamsExposureCap256[v] == 0
        && ghostMvAycParamsMaxGainBps256[v] == 0
        && ghostMvAycParamsMaxAge256[v] == 0
        && ghostMvAycParamsFreezeWindow256[v] == 0
        && ghostMvAycSilentSince256[v] == 0
        && ghostMvAycCapRaisedAt256[v] == 0
        && !ghostMvAycClosed[v]
        && ghostMvAycMarked256[v] == 0
    ), "UNSAFE: a venue outside the two pinned venues was never listed, so every row of it is empty");
}
