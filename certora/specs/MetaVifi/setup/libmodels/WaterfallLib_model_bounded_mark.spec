// WaterfallLib over the scalar mirrors, the mark's float bounded. Own file: the shared model's mark stays free.

import "../currency/MetaVifi_currency_single.spec";

methods {
    // WaterfallLib, views.
    // UNSAFE: the vpAMM position, parked books, venues' value and exit value are free per call
    function WaterfallLib.impairmentResidual(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256 aU, uint256 tU, address usdc, DataTypes.AycRegistry storage, mapping(address => uint256) storage)
        external returns (uint256, uint256) => libImpairmentResidualCVL(aU, tU, usdc);
    function WaterfallLib.navWad(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 aU,
        address, bool atExitValue) external returns (uint256) => libNavWadCVL(aU, atExitValue);
    function WaterfallLib.navLP(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32) external
        returns (uint256) => NONDET;
    // SAFE: a view of the books and the backing it is passed; the mirror takes the same sums as the code
    function WaterfallLib.residualAgainst(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256 aU, uint256 tU, uint256 backing) external returns (uint256, uint256)
        => libResidualAgainstCVL(aU, tU, backing);

    // WaterfallLib, mutating.
    // UNSAFE: the mark and the loss absorption write nothing and return free amounts
    function WaterfallLib.markYield(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        mapping(address => uint256) storage, uint256 aU, uint256, address, DataTypes.AycRegistry storage) external
        returns (uint256, uint256, uint256, uint256) => libMarkYieldBoundedCVL(aU);
    function WaterfallLib.absorbStage(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256,
        MetaVifi.VaultStage) external returns (uint256) => NONDET;
    // absorbFriction has no entry: its own body runs and cuts the live hubs, fee books and purses through the hooks
}

// WaterfallLib.markYield: the gain, the shortfall and the backing free, the float it returns at most the float it
// was given.
function libMarkYieldBoundedCVL(uint256 aU) returns (uint256, uint256, uint256, uint256) {
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    uint256 backing;
    require(newAU <= aU, "SAFE: the real mark never returns more float than it was given");
    return (y, newAU, shortfall, backing);
}

// The venues' value as the residual reads it: free per call.
function libWaterfallVenueValueCVL() returns uint256 {
    uint256 total;
    require(total <= max_uint128, "UNSAFE: the venues' free value fits uint128, so the backing sum cannot overflow");
    return total;
}

// CoreLib.headroom: the purse less the redemption supply in USDC, reverting HeadroomNegative below it.
function libHeadroomCVL() returns mathint {
    mathint sR = ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    require(ghostMvOneCurrencySU256 >= sR,
        "ASSERT: CoreLib.headroom reverts HeadroomNegative when the purse is below the redemption supply");
    return ghostMvOneCurrencySU256 - sR;
}

// WaterfallLib.impairmentResidual over the single mode's one currency: booked claims against the core's USDC plus
// the venues' value, free per call; vault claim: the float plus a live currency's hub, vault fee book, headroom.
function libImpairmentResidualCVL(uint256 aU, uint256 tU, address usdc) returns (uint256, uint256) {
    bool one = ghostMvCurrencyIdsLength != 0;
    mathint escrow = one ? ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256
        + ghostMvOneCurrencyBU256 : 0;
    mathint backing = balanceOfERC20CVL(usdc, _MetaVifi) + libWaterfallVenueValueCVL();
    mathint booked = aU + tU + escrow;
    mathint claim = aU;
    if (one && !ghostMvOneCurrencyTerminated) {
        claim = aU + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256 + libHeadroomCVL();
    }
    require(backing <= max_uint256 && booked <= max_uint256 && claim <= max_uint256,
        "ASSERT: the library's checked additions revert on an overflow");
    mathint residual = booked > backing ? booked - backing : 0;
    return (require_uint256(residual), require_uint256(claim));
}

// WaterfallLib.residualAgainst over the single mode's one currency: the booked claims against the backing the caller
// passes; vault claim: the float plus a live currency's hub, vault fee book, headroom.
function libResidualAgainstCVL(uint256 aU, uint256 tU, uint256 backing) returns (uint256, uint256) {
    bool one = ghostMvCurrencyIdsLength != 0;
    mathint escrow = one ? ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256
        + ghostMvOneCurrencyBU256 : 0;
    mathint booked = aU + tU + escrow;
    mathint claim = aU;
    if (one && !ghostMvOneCurrencyTerminated) {
        claim = aU + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256 + libHeadroomCVL();
    }
    require(booked <= max_uint256 && claim <= max_uint256,
        "ASSERT: the library's checked additions revert on an overflow");
    mathint residual = booked > backing ? booked - backing : 0;
    return (require_uint256(residual), require_uint256(claim));
}

// WaterfallLib.navWad over the single mode's one currency: the float plus, if live, the spot arm (fee book, hub,
// headroom, free position and parked books) or the exit arm (escrow, hub, fee book less a free exit value, at least 0).
function libNavWadCVL(uint256 aU, bool atExitValue) returns uint256 {
    uint256 position;
    uint256 parked;
    uint256 owed;
    require(position <= max_uint128 && parked <= max_uint128,
        "UNSAFE: the free vpAMM position and parked books fit uint128, so the NAV sum cannot overflow on them");
    mathint rest = 0;
    if (ghostMvCurrencyIdsLength != 0 && !ghostMvOneCurrencyTerminated) {
        if (atExitValue) {
            mathint assets = (ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256)
                * USDC_TO_WAD_MV_CVL();
            rest = assets > to_mathint(owed) ? assets - owed : 0;
        } else {
            rest = (ghostMvOneCurrencyQU256 + ghostMvOneCurrencyHU256 + libHeadroomCVL()) * USDC_TO_WAD_MV_CVL()
                + position + parked;
        }
    }
    mathint total = aU * USDC_TO_WAD_MV_CVL() + rest;
    require(total <= max_uint256, "ASSERT: the library's checked arithmetic reverts on an overflow");
    return require_uint256(total);
}
