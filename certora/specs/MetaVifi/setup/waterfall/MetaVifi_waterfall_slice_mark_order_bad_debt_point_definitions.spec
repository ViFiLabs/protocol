// Two lending venues after one bad debt and a third with nine days of interest, before the mark that books all three.

import "../../../shared/env.spec";
import "../../../shared/math.spec";
import "MetaVifi_waterfall_slice_tokens.spec";
import "MetaVifi_waterfall_slice_venues.spec";

using WaterfallLibMarkOrderPointHarness as _MarkOrderPoint;
using AirlockLib as _MarkOrderAirlockLib;
using AycLib as _MarkOrderAycLib;
using GuarantorLib as _MarkOrderGuarantorLib;
using MintLib as _MarkOrderMintLib;
using OtcLib as _MarkOrderOtcLib;
using TerminationLib as _MarkOrderTerminationLib;
using VARQLib as _MarkOrderVARQLib;
using WaterfallLib as _MarkOrderWaterfallLib;

methods {
    function _MarkOrderPoint.markYield(uint256, uint256) external returns (uint256, uint256, uint256);
    function _MarkOrderPoint.swapFirstTwoVenues() external;
    function _MarkOrderPoint.venueCount() external returns (uint256) envfree;
    function _MarkOrderPoint.venueAt(uint256) external returns (address) envfree;
    function _MarkOrderPoint.watermarkOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.exposureCapOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.maxAgeOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.maxGainRateBpsOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.maxGainBpsOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.freezeWindowOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.readGasOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.writeGasOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.silentSinceOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.isClosed(address) external returns (bool) envfree;
    function _MarkOrderPoint.markedAtOf(address) external returns (uint256) envfree;
    function _MarkOrderPoint.pendingGainOf() external returns (uint256) envfree;
    function _MarkOrderPoint.roundingReserveOf() external returns (uint256) envfree;
    function _MarkOrderPoint.currencyCount() external returns (uint256) envfree;
    function _MarkOrderPoint.currencyAt(uint256) external returns (bytes32) envfree;
    function _MarkOrderPoint.escrowOf(bytes32) external returns (uint256) envfree;
    function _MarkOrderPoint.hubOf(bytes32) external returns (uint256) envfree;
    function _MarkOrderPoint.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _MarkOrderPoint.rentOf(bytes32) external returns (uint256) envfree;
    function _MarkOrderPoint.isTerminated(bytes32) external returns (bool) envfree;
    function _MarkOrderPoint.usdcToken() external returns (address) envfree;
}

// The mark's block, nine days after the three deposits and 29 days after the savings rate last reached the chain.
definition MV_MARK_ORDER_AT() returns mathint = 1797379200;
definition MV_MARK_ORDER_DEPOSITS_AT() returns mathint = 1796601600;
definition MV_MARK_ORDER_RELAY_AT() returns mathint = 1794873600;

// The float and the uncollected manager fees the mark is called with, in raw USDC.
definition MV_MARK_ORDER_FLOAT() returns uint256 = 907499999995;
definition MV_MARK_ORDER_FEES() returns uint256 = 2500000000;

// One currency as its registration leaves it, in a core that took in 1,000,000 USDC of vault deposits.
function mvMarkOrderBooks() {
    bytes32 id = _MarkOrderPoint.currencyAt(0);
    require(_MarkOrderPoint.currencyCount() == 1 && !_MarkOrderPoint.isTerminated(id), "UNSAFE: one live currency");
    require(_MarkOrderPoint.escrowOf(id) == 100000000000 && _MarkOrderPoint.hubOf(id) == 0
        && _MarkOrderPoint.vaultFeeOf(id) == 0 && _MarkOrderPoint.rentOf(id) == 0,
        "UNSAFE: the books a registration on the client's settings leaves, 100,000 USDC in escrow");
    require(ghostWfTokenBalance[_MarkOrderPoint.usdcToken()][_MarkOrderPoint] == 620000000000,
        "UNSAFE: 620,000 USDC left idle after 390,000 went to the venues");
    require(_MarkOrderPoint.pendingGainOf() == 0 && _MarkOrderPoint.roundingReserveOf() == 2,
        "UNSAFE: no payout took a venue's gain, and three first deposits set two units aside");
}

// One open venue: its watermark, what it is worth now and when its price was set.
function mvMarkOrderVenue(address venue, uint256 watermark, uint256 worth, mathint priceTime) {
    require(_MarkOrderPoint.watermarkOf(venue) == watermark && ghostWfVenueValue[venue] == worth
        && to_mathint(ghostWfVenuePriceTime[venue]) == priceTime,
        "UNSAFE: one watermark, one value and one price time for each venue");
    // (config: config.toml -, ayc.max_age)
    require(_MarkOrderPoint.exposureCapOf(venue) != 0 && _MarkOrderPoint.maxAgeOf(venue) == 2592000,
        "SCOPE: a venue open for deposits, with a price age of 30 days at most as the deployment lists it");
    // valuationInUSDC() and priceUpdatedAt()
    require(ghostWfVenueAnswers[venue][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[venue][to_bytes4(0xb11c4eec)],
        "SCOPE: the venue answers both reads");
    require(to_mathint(_MarkOrderPoint.markedAtOf(venue)) == MV_MARK_ORDER_DEPOSITS_AT(),
        "SCOPE: the venue last marked by its deposit, nine days before this mark");
}

// One of the core's eight libraries.
definition MV_MARK_ORDER_LIBRARY(address x) returns bool =
    x == _MarkOrderAirlockLib || x == _MarkOrderAycLib || x == _MarkOrderGuarantorLib || x == _MarkOrderMintLib
    || x == _MarkOrderOtcLib || x == _MarkOrderTerminationLib || x == _MarkOrderVARQLib || x == _MarkOrderWaterfallLib;

// An address past the precompiles that is none of the libraries.
definition MV_MARK_ORDER_PLAIN(address x) returns bool = to_mathint(x) > 65535 && !MV_MARK_ORDER_LIBRARY(x);

// Every address the start names, each a contract or an account of its own.
function mvMarkOrderAddresses(env e, address a, address b, address c) {
    address core = _MarkOrderPoint;
    address usdc = _MarkOrderPoint.usdcToken();
    address caller = e.msg.sender;
    require(to_mathint(_MarkOrderAirlockLib) > 65535 && to_mathint(_MarkOrderAycLib) > 65535
        && to_mathint(_MarkOrderGuarantorLib) > 65535 && to_mathint(_MarkOrderMintLib) > 65535
        && to_mathint(_MarkOrderOtcLib) > 65535 && to_mathint(_MarkOrderTerminationLib) > 65535
        && to_mathint(_MarkOrderVARQLib) > 65535 && to_mathint(_MarkOrderWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
    require(MV_MARK_ORDER_PLAIN(core) && MV_MARK_ORDER_PLAIN(usdc) && MV_MARK_ORDER_PLAIN(caller)
        && MV_MARK_ORDER_PLAIN(a) && MV_MARK_ORDER_PLAIN(b) && MV_MARK_ORDER_PLAIN(c),
        "SCOPE: the core, the USDC, the venues and the caller are no precompile and no library");
    require(usdc != core && a != core && b != core && c != core && a != usdc && b != usdc && c != usdc,
        "SCOPE: the core, its USDC and its venues are contracts apart");
    require(caller != core && caller != usdc && caller != a && caller != b && caller != c,
        "SCOPE: the mark's caller is none of these contracts");
}

// What the listing stores for one venue and this scene's code reads: the cap, the gas limits and the yearly gain limit.
function mvMarkOrderListing(address venue, uint256 cap, uint256 readGas, uint256 writeGas) {
    require(_MarkOrderPoint.exposureCapOf(venue) == cap,
        "SCOPE: the config's 500,000 USDC of deposits for the first venue, and 50,000 for each later one");
    require(_MarkOrderPoint.readGasOf(venue) == readGas && _MarkOrderPoint.writeGasOf(venue) == writeGas,
        "SCOPE: the venue's gas limits as the deployment's config sets them, one lending row for both lending venues");
    // (config: config.toml ayc.max_gain_rate_bps)
    require(_MarkOrderPoint.maxGainRateBpsOf(venue) == 2000,
        "SCOPE: a gain of at most 20% a year, as the deployment's config sets it");
    require(_MarkOrderPoint.silentSinceOf(venue) == 0, "SCOPE: no mark has seen the venue silent");
}

// The rest of a venue's start, which this mark leaves unread: the ceiling on its whole gain, how long a silence closes
// the vault's prices, the closed flag and the USDC put in.
function mvMarkOrderUnread(address venue, uint256 freezeWindow, uint256 putIn) {
    // (config: config.toml ayc.max_gain_bps, ayc.freeze_window, and ayc.listing.8453's sUSDS row for the third venue)
    require(_MarkOrderPoint.maxGainBpsOf(venue) == 2000 && _MarkOrderPoint.freezeWindowOf(venue) == freezeWindow,
        "SCOPE: the venue's gain ceiling and freeze window as the deployment's config sets them");
    require(!_MarkOrderPoint.isClosed(venue), "SCOPE: nobody closed the venue");
    // principal()
    require(ghostWfVenueAnswers[venue][to_bytes4(0xba5d3078)] && ghostWfVenuePrincipal[venue] == putIn,
        "SCOPE: the venue answers its principal read with the USDC put in");
}

// The whole start: 300,000 and 50,000 USDC in two lending vaults that lost 3,000 and 1,000 to one bad debt, and 40,000
// in sUSDS, which earned 36.801803.
function setupMvMarkOrderBadDebt(env e, address a, address b, address c) {
    setupEnv(e);
    require(to_mathint(e.block.timestamp) == MV_MARK_ORDER_AT(), "UNSAFE: the mark runs nine days after the deposits");
    require(_MarkOrderPoint.venueCount() == 3 && _MarkOrderPoint.venueAt(0) == a && _MarkOrderPoint.venueAt(1) == b
        && _MarkOrderPoint.venueAt(2) == c, "UNSAFE: three listed venues");
    require(a != b && a != c && b != c, "SAFE: AycLib.listAdapter refuses a listed venue");
    mvMarkOrderAddresses(e, a, b, c);
    // By config.toml: ayc.exposure_cap for the first venue; ayc.gas.8453, Morpho Prime's row twice, then sUSDS's.
    mvMarkOrderListing(a, 500000000000, 280000, 690000);
    mvMarkOrderListing(b, 50000000000, 280000, 690000);
    mvMarkOrderListing(c, 50000000000, 70000, 260000);
    mvMarkOrderBooks();
    mvMarkOrderVenue(a, 299999999999, 296999999999, MV_MARK_ORDER_AT());
    mvMarkOrderVenue(b, 49999999999, 48999999999, MV_MARK_ORDER_AT());
    mvMarkOrderVenue(c, 39999999999, 40036801802, MV_MARK_ORDER_RELAY_AT());
    mvMarkOrderUnread(a, 604800, 300000000000);
    mvMarkOrderUnread(b, 604800, 50000000000);
    mvMarkOrderUnread(c, 345600, 40000000000);
}
