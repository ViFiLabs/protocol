// The start of a mark that clears the second venue's running clock: that venue answers again after a day of silence.

import "MetaVifi_venue_slice_mark_parts_definitions.spec";
import "MetaVifi_venue_slice_mark_principal_dispatch.spec";

using AirlockLib as _BackAirlockLib;
using AycLib as _BackAycLib;
using GuarantorLib as _BackGuarantorLib;
using MintLib as _BackMintLib;
using OtcLib as _BackOtcLib;
using TerminationLib as _BackTerminationLib;
using VARQLib as _BackVARQLib;
using WaterfallLib as _BackWaterfallLib;

methods {
    function _WaterfallMark.escrowOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.hubOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.rentOf(bytes32) external returns (uint256) envfree;

    // SAFE: the sum the code takes over the start's one currency, read at each call; the code writes nothing here
    function WaterfallLib._booked(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 aU, uint256 tU
    ) internal returns (uint256) => mvBackBookedCVL(aU, tU);
}

// The books and the venues are those of the silent venue start, a day later. They are written out here: that start
// keeps a freeze clock mirror of its own, and a scene may hook that field only once.
// NOTE: The figures are worked out by hand from the code; no run plays the deposits and purchases before them.

// The second venue's last weekly raise, to 40% of the assets, and its first deposit.
definition MV_BACK_DEPOSIT_AT() returns mathint = 1799107200;

// The mark a day later, the first to find the second venue silent.
definition MV_BACK_SILENT_MARK_AT() returns mathint = 1799193600;

// The mark of the rule, one more day later.
definition MV_BACK_MARK_AT() returns mathint = 1799280000;

// One of the core's eight libraries.
definition MV_BACK_LIBRARY(address x) returns bool =
    x == _BackAirlockLib || x == _BackAycLib || x == _BackGuarantorLib || x == _BackMintLib
    || x == _BackOtcLib || x == _BackTerminationLib || x == _BackVARQLib || x == _BackWaterfallLib;

// An address past the precompiles that is none of the libraries.
definition MV_BACK_PLAIN(address x) returns bool = to_mathint(x) > 65535 && !MV_BACK_LIBRARY(x);

// When AycLib last marked each venue: AycStorage.markedAt, the second member at AycLib.AYC_STORAGE_LOCATION.
ghost mapping(address => uint256) ghostBackMarkedAt;

hook Sload uint256 val
    _WaterfallMark.(slot 0xae3e783c6dfcafec82203db0b844b9ab5176768ab4cfc0531347f54e475ecb01)[KEY address venue]
{
    require(ghostBackMarkedAt[venue] == val, "SAFE: binds the read to the time of the venue's last mark");
}

hook Sstore
    _WaterfallMark.(slot 0xae3e783c6dfcafec82203db0b844b9ab5176768ab4cfc0531347f54e475ecb01)[KEY address venue]
    uint256 val
{
    ghostBackMarkedAt[venue] = val;
}

// Every address the start names, each a contract or an account of its own.
function mvBackAddresses(env e) {
    address core = _WaterfallMark;
    address usdc = _WaterfallMark.usdcToken();
    address caller = e.msg.sender;
    require(to_mathint(_BackAirlockLib) > 65535 && to_mathint(_BackAycLib) > 65535
        && to_mathint(_BackGuarantorLib) > 65535 && to_mathint(_BackMintLib) > 65535
        && to_mathint(_BackOtcLib) > 65535 && to_mathint(_BackTerminationLib) > 65535
        && to_mathint(_BackVARQLib) > 65535 && to_mathint(_BackWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
    require(MV_BACK_PLAIN(core) && MV_BACK_PLAIN(usdc) && MV_BACK_PLAIN(caller)
        && MV_BACK_PLAIN(_AycVenueA) && MV_BACK_PLAIN(_AycVenueB),
        "SCOPE: the core, the USDC, the venues and the caller are no precompile and no library");
    require(caller != core && caller != usdc && caller != _AycVenueA && caller != _AycVenueB,
        "SCOPE: the caller is neither the core, nor its USDC, nor a venue");
}

// Two ERC-4626 vaults, both on the settings the config gives a venue with no row of its own, and the first one's gas.
// NOTE: The second venue is no sUSDS one, whose value grows each second. Governance lists any venue the code admits.
function mvBackVenueRows() {
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the first pays first");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9, read_gas and write_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        && currentContract.ayc.params[_AycVenueA].writeGas == 690000
        && currentContract.ayc.params[_AycVenueB].readGas == 280000
        && currentContract.ayc.params[_AycVenueB].writeGas == 690000,
        "SCOPE: the gas caps the deployment's config gives its ERC-4626 vault");
    // (config: config.toml ayc.max_age, ayc.max_gain_rate_bps)
    require(currentContract.ayc.params[_AycVenueA].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueB].maxAge == 2592000
        && ghostMvVenueSliceMaxAge256[_AycVenueA] == 2592000 && ghostMvVenueSliceMaxAge256[_AycVenueB] == 2592000
        && currentContract.ayc.params[_AycVenueA].maxGainRateBps == 2000
        && currentContract.ayc.params[_AycVenueB].maxGainRateBps == 2000,
        "SCOPE: a price age of 30 days and a gain rate of 20% a year, as the deployment's config sets");
    // (config: config.toml ayc.exposure_cap, -)
    require(currentContract.ayc.params[_AycVenueA].exposureCap == 500000000000
        && currentContract.ayc.params[_AycVenueB].exposureCap == 180000000000,
        "SCOPE: the first listing's cap of 500,000 USDC, and the second venue's cap stepped to 40% of the assets");
    require(currentContract.ayc.roundingReserve == 1,
        "SCOPE: a rounding reserve of one raw unit, what a first deposit into each venue leaves");
}

// What the mark a day earlier left: it read the first venue and stamped the second one's clock.
function mvBackClocks() {
    require(ghostMvVenueSliceSilentSince256[_AycVenueB] == MV_BACK_SILENT_MARK_AT(),
        "SCOPE: the case, the second venue's clock runs since the mark a day earlier, which found it silent");
    require(ghostMvVenueSliceSilentSince256[_AycVenueA] == 0, "SCOPE: the earlier mark read the first venue");
    require(to_mathint(ghostBackMarkedAt[_AycVenueA]) == MV_BACK_SILENT_MARK_AT()
        && to_mathint(ghostBackMarkedAt[_AycVenueB]) == MV_BACK_DEPOSIT_AT(),
        "SCOPE: the earlier mark stamped the first venue alone; the second one keeps its first deposit's stamp");
}

// The books: one live currency after its registration and 300,000 USDC of fiat purchases at the 0.2% fee.
function mvBackBooks() {
    require(_WaterfallMark.currencyCount() == 1, "SCOPE: one currency, the deployment's count");
    bytes32 id = _WaterfallMark.currencyAt(0);
    require(id != to_bytes32(0), "SAFE: registration refuses the zero id");
    require(!currentContract.currencies[id].terminated, "SCOPE: the currency is live");
    require(currentContract.currencies[id].sU == 399400000000 && currentContract.currencies[id].qU == 600000000
        && currentContract.currencies[id].hU == 0 && currentContract.currencies[id].bU == 0,
        "SCOPE: 399,400 USDC of escrow and 600 of vault fees, no hub book and no rent book");
    require(currentContract.ayc.pendingGain == 0, "SCOPE: no paid-out gain waiting for this mark");
    require(ghostERC20Balances128[_WaterfallMark.usdcToken()][_WaterfallMark] == 10000000000,
        "SCOPE: the core's idle USDC at 10,000");
}

// The booked total, as the code sums it: the float, the manager's fees and the four books of the one currency. The mark
// gets the float and the fees as inputs, which no setup sees, so they are pinned here: from this start it always sums.
function mvBackBookedCVL(uint256 aU, uint256 tU) returns uint256 {
    require(aU == 49649999999,
        "SCOPE: the vault's float after 140,000 USDC of deposits, one registration and the rounding reserve");
    require(tU == 350000000, "SCOPE: the manager's fee book, the 0.25% entry fee of those deposits");
    bytes32 id = _WaterfallMark.currencyAt(0);
    return require_uint256(aU + tU + _WaterfallMark.escrowOf(id) + _WaterfallMark.hubOf(id)
        + _WaterfallMark.vaultFeeOf(id) + _WaterfallMark.rentOf(id));
}

// Both venues answer every read, each at its watermark and at this block's price.
function mvBackAnswers(env e) {
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    require(_WaterfallMark.watermarkOf(_AycVenueA) == 260000000000
        && _WaterfallMark.watermarkOf(_AycVenueB) == 180000000000,
        "SCOPE: the venues marked at the 260,000 and 180,000 USDC the Allocator deployed");
    require(!_AycVenueA.refusesValuationAt(sA) && _AycVenueA.valuationAt(sA) == 260000000000
        && !_AycVenueA.refusesPriceUpdatedAtAt(sA) && _AycVenueA.priceUpdatedAtAt(sA) == e.block.timestamp
        && !_AycVenueA.refusesPrincipalAt(sA) && _AycVenueA.principalAt(sA) == 260000000000,
        "SCOPE: the first venue answers the 260,000 USDC put in, at this block's price, no gain and no loss");
    require(!_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 180000000000
        && !_AycVenueB.refusesPriceUpdatedAtAt(sB) && _AycVenueB.priceUpdatedAtAt(sB) == e.block.timestamp
        && !_AycVenueB.refusesPrincipalAt(sB) && _AycVenueB.principalAt(sB) == 180000000000,
        "SCOPE: the case, the second venue answers again: the 180,000 USDC put in, at this block's price");
}

// The whole start: 450,000 USDC of assets, nothing gained, lost or paid out.
function mvSecondVenueBackStart(env e) {
    require(to_mathint(e.block.timestamp) == MV_BACK_MARK_AT(),
        "SCOPE: the mark runs a day after the one that found the second venue silent");
    mvBackAddresses(e);
    mvBackVenueRows();
    mvBackClocks();
    mvBackBooks();
    mvBackAnswers(e);
}
