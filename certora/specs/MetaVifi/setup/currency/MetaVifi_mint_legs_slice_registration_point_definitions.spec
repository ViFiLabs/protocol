// The start of the mint legs' two example runs: one currency near registration, v4's rounding kept, at real addresses.

import "MetaVifi_mint_legs_slice_definitions.spec";

using AirlockLib as _MintPointAirlockLib;
using AycLib as _MintPointAycLib;
using GuarantorLib as _MintPointGuarantorLib;
using MintLib as _MintPointMintLib;
using OtcLib as _MintPointOtcLib;
using TerminationLib as _MintPointTerminationLib;
using VARQLib as _MintPointVARQLib;
using WaterfallLib as _MintPointWaterfallLib;

// A field the mint writes is pinned by its old value at that write: the compiled code reads it again afterwards, so a
// pin at every read would refuse the mint's own figure. The run files pin the escrow, the rate and the mint.
// NOTE: The scene is the core's mint step alone, so the PoolManager and the token's other holders are not in it.

// The currency's three contracts, as its row names them.
persistent ghost address ghostMvMintPointFt;
persistent ghost address ghostMvMintPointRt;
persistent ghost address ghostMvMintPointRateSource;

// One of the core's eight libraries.
definition MV_MINT_POINT_LIBRARY(address x) returns bool =
    x == _MintPointAirlockLib || x == _MintPointAycLib || x == _MintPointGuarantorLib || x == _MintPointMintLib
    || x == _MintPointOtcLib || x == _MintPointTerminationLib || x == _MintPointVARQLib
    || x == _MintPointWaterfallLib;

// An address past the precompiles that is none of the libraries.
definition MV_MINT_POINT_PLAIN(address x) returns bool = to_mathint(x) > 65535 && !MV_MINT_POINT_LIBRARY(x);

// The core and the currency's three contracts, each at an address of its own.
function mvMintPointAddresses() {
    require(MV_MINT_POINT_PLAIN(_MintLegs) && MV_MINT_POINT_PLAIN(ghostMvMintPointFt)
        && MV_MINT_POINT_PLAIN(ghostMvMintPointRt) && MV_MINT_POINT_PLAIN(ghostMvMintPointRateSource),
        "SCOPE: the core, the two tokens and the rate source are no precompile and no library");
    require(ghostMvMintPointFt != ghostMvMintPointRt && ghostMvMintPointFt != ghostMvMintPointRateSource
        && ghostMvMintPointRt != ghostMvMintPointRateSource && ghostMvMintPointFt != _MintLegs
        && ghostMvMintPointRt != _MintLegs && ghostMvMintPointRateSource != _MintLegs,
        "SCOPE: the core, the two tokens and the rate source are four different contracts");
}

hook Sload address val _MintLegs.currencies[KEY bytes32 id].ft {
    require(ghostMvMintPointFt == val, "SAFE: binds the read to the currency's fiat token");
    mvMintPointAddresses();
    require(id != to_bytes32(0), "SAFE: registration refuses the zero id");
    require(ghostERC20TotalSupply256[val] == 66450000000000000000000000,
        "SCOPE: 66,450,000 fiat tokens, what the registration mints");
    require(ghostERC20Balances128[val][_MintLegs] == 49173000000000000000000004,
        "SCOPE: the core holds the fiat tokens it parks and no others");
}

hook Sload address val _MintLegs.currencies[KEY bytes32 id].rt {
    require(ghostMvMintPointRt == val, "SAFE: binds the read to the currency's redemption token");
    mvMintPointAddresses();
    require(ghostERC20TotalSupply256[val] == 50000000000000000000000,
        "SCOPE: 50,000 redemption tokens, what the registration mints");
    require(ghostERC20Balances128[val][_MintLegs] == 21820,
        "SCOPE: the core holds 21,820 raw redemption units, v4's residue; the code's registration leaves none");
}

hook Sstore _MintLegs.currencies[KEY bytes32 id].zF uint256 val (uint256 valOld) {
    require(valOld == 49173000000000000000000004, "SCOPE: parked fiat with v4's 4 raw units over the code's");
}

hook Sstore _MintLegs.currencies[KEY bytes32 id].zR uint256 val (uint256 valOld) {
    require(valOld == 21820, "SCOPE: v4's residue of 21,820 wei parked; the code's registration parks none");
}
