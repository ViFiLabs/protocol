// The emptied-venue example at real addresses, on a real day and with the rest of each listing.

import "MetaVifi_venue_slice_payout_examples_definitions.spec";

using AirlockLib as _EmptiedAirlockLib;
using AycLib as _EmptiedAycLib;
using GuarantorLib as _EmptiedGuarantorLib;
using MintLib as _EmptiedMintLib;
using OtcLib as _EmptiedOtcLib;
using TerminationLib as _EmptiedTerminationLib;
using VARQLib as _EmptiedVARQLib;
using WaterfallLib as _EmptiedWaterfallLib;

// The day both venues are listed, after the registration and the purchases.
definition MV_EMPTIED_LISTED_AT() returns mathint = 1794873600;

// The second venue's seventh weekly raise, to 40% of the assets, seven weeks after its listing.
definition MV_EMPTIED_LAST_RAISE_AT() returns mathint = 1799107200;

// The payout and the next mark, a day after that raise.
definition MV_EMPTIED_PAYOUT_AT() returns mathint = 1799193600;

// One of the core's eight libraries.
definition MV_EMPTIED_LIBRARY(address x) returns bool =
    x == _EmptiedAirlockLib || x == _EmptiedAycLib || x == _EmptiedGuarantorLib || x == _EmptiedMintLib
    || x == _EmptiedOtcLib || x == _EmptiedTerminationLib || x == _EmptiedVARQLib || x == _EmptiedWaterfallLib;

// An address past the precompiles that is none of the libraries.
definition MV_EMPTIED_PLAIN(address x) returns bool = to_mathint(x) > 65535 && !MV_EMPTIED_LIBRARY(x);

// Every address the start names, each a contract or an account of its own.
function mvEmptiedVenueAddresses(env e) {
    address core = _WaterfallMark;
    address usdc = _WaterfallMark.usdcToken();
    address caller = e.msg.sender;
    require(to_mathint(_EmptiedAirlockLib) > 65535 && to_mathint(_EmptiedAycLib) > 65535
        && to_mathint(_EmptiedGuarantorLib) > 65535 && to_mathint(_EmptiedMintLib) > 65535
        && to_mathint(_EmptiedOtcLib) > 65535 && to_mathint(_EmptiedTerminationLib) > 65535
        && to_mathint(_EmptiedVARQLib) > 65535 && to_mathint(_EmptiedWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
    require(MV_EMPTIED_PLAIN(core) && MV_EMPTIED_PLAIN(usdc) && MV_EMPTIED_PLAIN(caller)
        && MV_EMPTIED_PLAIN(_AycVenueA) && MV_EMPTIED_PLAIN(_AycVenueB),
        "SCOPE: the core, the USDC, the venues and the caller are no precompile and no library");
    require(caller != core && caller != usdc && caller != _AycVenueA && caller != _AycVenueB,
        "SCOPE: the caller is neither the core, nor its USDC, nor a venue");
}

// What the listings and the raises store beside the settings the shared start gives.
function mvEmptiedVenueListings(env e) {
    require(to_mathint(e.block.timestamp) == MV_EMPTIED_PAYOUT_AT(),
        "SCOPE: the payout and the next mark run the day after the second venue's last raise");
    // (config: config.toml ayc.freeze_window)
    require(ghostWfMarkAycFreezeWindow[_AycVenueA] == 604800,
        "SCOPE: the first venue's freeze window of 7 days, as the deployment's config sets");
    // (config: config.toml ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.freeze_window)
    require(ghostWfMarkAycFreezeWindow[_AycVenueB] == 345600,
        "SCOPE: the second venue's freeze window of 4 days, as the deployment's config sets");
    require(ghostWfMarkAycCapRaisedAt[_AycVenueA] == MV_EMPTIED_LISTED_AT()
        && ghostWfMarkAycCapRaisedAt[_AycVenueB] == MV_EMPTIED_LAST_RAISE_AT(),
        "SCOPE: the first venue's cap set at its listing, the second one's last raised seven weeks later");
    require(ghostWfMarkAycRoundingBound[_AycVenueA] == 1 && ghostWfMarkAycRoundingBound[_AycVenueB] == 1,
        "SCOPE: one raw unit of rounding bound for each venue, which the rounding books already count");
}

// The second venue's price, last relayed from Ethereum three days before the payout.
definition MV_EMPTIED_RELAYED_AT() returns mathint = 1798934400;

// When AycLib last marked each venue: AycStorage.markedAt, the second member at AycLib.AYC_STORAGE_LOCATION.
ghost mapping(address => uint256) ghostEmptiedMarkedAt;

hook Sload uint256 val
    _WaterfallMark.(slot 0xae3e783c6dfcafec82203db0b844b9ab5176768ab4cfc0531347f54e475ecb01)[KEY address venue]
{
    require(ghostEmptiedMarkedAt[venue] == val, "SAFE: binds the read to the time of the venue's last mark");
}

hook Sstore
    _WaterfallMark.(slot 0xae3e783c6dfcafec82203db0b844b9ab5176768ab4cfc0531347f54e475ecb01)[KEY address venue]
    uint256 val
{
    ghostEmptiedMarkedAt[venue] = val;
}

// The books once a sale is booked and before anything else moves: the escrow is down by what the sale redeems, and its
// 0.2% fee is in the vault's fees, as no guarantor share earns rent (VARQLib._book).
function mvBooksOnceASaleIsBooked(uint256 escrow, uint256 vaultFees) {
    require(_WaterfallMark.currencyCount() == 1, "SCOPE: one currency, the deployment's count");
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    require(!_WaterfallMark.isTerminated(c0), "SCOPE: the currency is live");
    require(_WaterfallMark.escrowOf(c0) == escrow && _WaterfallMark.vaultFeeOf(c0) == vaultFees
        && _WaterfallMark.hubOf(c0) == 0 && _WaterfallMark.rentOf(c0) == 0,
        "SCOPE: the escrow and the vault's fees the sale leaves, no hub book and no rent book");
    require(_WaterfallMark.pendingGainOf() == 0, "SCOPE: no pending gain");
}

// The second venue as an sUSDS one: its price is older than the block, and its 180,000 USDC went in at this block.
function mvSecondVenueRelayedPrice() {
    require(_WaterfallMark.watermarkOf(_AycVenueB) == 180000000000,
        "SCOPE: the second venue marked at the 180,000 USDC the Allocator deployed");
    uint256 sB = _AycVenueB.stateCount();
    require(!_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 180000000000
        && !_AycVenueB.refusesPriceUpdatedAtAt(sB)
        && to_mathint(_AycVenueB.priceUpdatedAtAt(sB)) == MV_EMPTIED_RELAYED_AT()
        && !_AycVenueB.refusesPrincipalAt(sB) && _AycVenueB.principalAt(sB) == 180000000000,
        "SCOPE: the second venue answers every read, its price relayed three days ago, its value at its watermark");
    require(to_mathint(ghostEmptiedMarkedAt[_AycVenueB]) == MV_EMPTIED_PAYOUT_AT(),
        "SCOPE: the second venue's first deposit, in this block, stamped its last mark");
    require(to_mathint(ghostEmptiedMarkedAt[_AycVenueA]) >= MV_EMPTIED_LISTED_AT()
        && to_mathint(ghostEmptiedMarkedAt[_AycVenueA]) <= MV_EMPTIED_PAYOUT_AT(),
        "SCOPE: the first venue's last mark falls between its listing and this block");
}

// The state after the payout, for a mark alone. The sale behind the payout redeemed 230,460.921844 USDC and paid
// 230,000: the core's 10,000 of idle USDC and the 220,000 the first venue, marked at 260,000, was still worth.
function setupMvEmptiedVenueAfterThePayout(env e) {
    setupMvVenueSlice(e);
    mvExampleVenueRows(e);
    mvBooksOnceASaleIsBooked(168939078156, 1060921844);
    address token = _WaterfallMark.usdcToken();
    require(ghostERC20Balances128[token][_WaterfallMark] == 0 && ghostERC20Balances128[token][_AycVenueA] == 0,
        "SCOPE: the payout took the core's idle USDC and all the first venue held");
    require(_WaterfallMark.watermarkOf(_AycVenueA) == 40000000000,
        "SCOPE: the first venue marked at the 40,000 USDC it had lost, what the pull left of its 260,000");
    uint256 sA = _AycVenueA.stateCount();
    require(_AycVenueA.refusesValuationAt(sA), "SCOPE: the case, the first venue's value read fails after the payout");
    require(!_AycVenueA.refusesPrincipalAt(sA) && _AycVenueA.principalAt(sA) == 0,
        "SCOPE: a pull of the whole value leaves a principal of zero, as BaseAYCAdapter.withdrawExact writes it");
    mvSecondVenueRelayedPrice();
    mvEmptiedVenueAddresses(e);
    mvEmptiedVenueListings(e);
}
