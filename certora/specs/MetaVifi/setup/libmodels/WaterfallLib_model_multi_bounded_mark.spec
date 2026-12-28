// WaterfallLib over the two currency keyed mirrors, the mark's float bounded. Own file: the shared model's mark stays
// free.

import "../currency/MetaVifi_currency_multi.spec";

methods {
    // WaterfallLib, views.
    // UNSAFE: the vpAMM positions, parked books, venues' value and exit values are free per call
    function WaterfallLib.impairmentResidual(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256 aU, uint256 tU, address usdc, DataTypes.AycRegistry storage, mapping(address => uint256) storage)
        external returns (uint256, uint256) => libImpairmentResidualKeyedCVL(aU, tU, usdc);
    // The same figures where drawFloat and collectManagerFee read them inside the library
    function WaterfallLib._impairmentResidual(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256 aU, uint256 tU, address usdc, DataTypes.AycRegistry storage, mapping(address => uint256) storage)
        internal returns (uint256, uint256) => libImpairmentResidualKeyedCVL(aU, tU, usdc);
    function WaterfallLib.navWad(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 aU,
        address, bool atExitValue) external returns (uint256) => libNavWadKeyedCVL(aU, atExitValue);
    function WaterfallLib.navLP(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32) external
        returns (uint256) => NONDET;
    // SAFE: a view of the books and the backing it is passed; the mirror takes the same sums as the code
    function WaterfallLib.residualAgainst(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256 aU, uint256 tU, uint256 backing) external returns (uint256, uint256)
        => libResidualAgainstKeyedCVL(aU, tU, backing);

    // WaterfallLib, mutating.
    // UNSAFE: the mark and the loss absorption move no book and no venue mark
    function WaterfallLib.markYield(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        mapping(address => uint256) storage, uint256 aU, uint256, address, DataTypes.AycRegistry storage) external
        returns (uint256, uint256, uint256, uint256) => libMarkYieldBoundedKeyedCVL(aU);
    function WaterfallLib.absorbStage(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256,
        MetaVifi.VaultStage) external returns (uint256) => NONDET;
    // absorbFriction has no entry: its own body runs and cuts the live hubs, fee books and purses through the hooks
}

// WaterfallLib.markYield: the gain, the shortfall and the backing free, the float it returns at most the float it
// was given.
function libMarkYieldBoundedKeyedCVL(uint256 aU) returns (uint256, uint256, uint256, uint256) {
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    uint256 backing;
    require(newAU <= aU, "UNSAFE: the mark returns no more float than it was given, as MV-HL-150 checks on its code");
    return (y, newAU, shortfall, backing);
}

// The venues' value as the residual reads it: free per call.
function libWaterfallVenueValueKeyedCVL() returns uint256 {
    uint256 total;
    require(total <= max_uint128, "UNSAFE: the venues' free value fits uint128, so the backing sum cannot overflow");
    return total;
}

// CoreLib.headroom of one currency: its purse less its redemption supply in USDC, reverting HeadroomNegative below
// it.
function libHeadroomKeyedCVL(bytes32 id) returns mathint {
    mathint sR = ghostERC20TotalSupply256[ghostMvCurrencyRt[id]] / USDC_TO_WAD_MV_CVL();
    require(ghostMvCurrencySU256[id] >= sR,
        "ASSERT: CoreLib.headroom reverts HeadroomNegative when the purse is below the redemption supply");
    return ghostMvCurrencySU256[id] - sR;
}

// One currency's escrow: its purse, hub and both fee books (WaterfallLib._escrow).
function libEscrowKeyedCVL(bytes32 id) returns mathint {
    return ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id] + ghostMvCurrencyBU256[id];
}

// One live currency's part of the vault's claim: its hub, vault fee book and headroom (WaterfallLib._vaultClaimTotal).
function libClaimKeyedCVL(bytes32 id) returns mathint {
    return ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id] + libHeadroomKeyedCVL(id);
}

// WaterfallLib.impairmentResidual over the registered currencies, each from its row: booked claims against the core's
// USDC plus venues' value, free per call; vault claim: float plus each live currency's hub, vault fee book, headroom.
function libImpairmentResidualKeyedCVL(uint256 aU, uint256 tU, address usdc) returns (uint256, uint256) {
    bytes32 first = ghostMvCurrencyIdsElements[0];
    bytes32 second = ghostMvCurrencyIdsElements[1];
    mathint escrowFirst = 0;
    mathint claimFirst = 0;
    if (ghostMvCurrencyIdsLength > 0) {
        escrowFirst = libEscrowKeyedCVL(first);
        if (!ghostMvCurrencyTerminated[first]) {
            claimFirst = libClaimKeyedCVL(first);
        }
    }
    mathint escrowSecond = 0;
    mathint claimSecond = 0;
    if (ghostMvCurrencyIdsLength > 1) {
        escrowSecond = libEscrowKeyedCVL(second);
        if (!ghostMvCurrencyTerminated[second]) {
            claimSecond = libClaimKeyedCVL(second);
        }
    }
    mathint backing = balanceOfERC20CVL(usdc, _MetaVifi) + libWaterfallVenueValueKeyedCVL();
    mathint booked = aU + tU + escrowFirst + escrowSecond;
    mathint claim = aU + claimFirst + claimSecond;
    require(backing <= max_uint256 && booked <= max_uint256 && claim <= max_uint256,
        "ASSERT: the library's checked additions revert on an overflow");
    mathint residual = booked > backing ? booked - backing : 0;
    return (require_uint256(residual), require_uint256(claim));
}

// WaterfallLib.residualAgainst over the registered currencies, each from its row: the booked claims against the
// backing the caller passes; vault claim: float plus each live currency's hub, vault fee book, headroom.
function libResidualAgainstKeyedCVL(uint256 aU, uint256 tU, uint256 backing) returns (uint256, uint256) {
    bytes32 first = ghostMvCurrencyIdsElements[0];
    bytes32 second = ghostMvCurrencyIdsElements[1];
    mathint escrowFirst = 0;
    mathint claimFirst = 0;
    if (ghostMvCurrencyIdsLength > 0) {
        escrowFirst = libEscrowKeyedCVL(first);
        if (!ghostMvCurrencyTerminated[first]) {
            claimFirst = libClaimKeyedCVL(first);
        }
    }
    mathint escrowSecond = 0;
    mathint claimSecond = 0;
    if (ghostMvCurrencyIdsLength > 1) {
        escrowSecond = libEscrowKeyedCVL(second);
        if (!ghostMvCurrencyTerminated[second]) {
            claimSecond = libClaimKeyedCVL(second);
        }
    }
    mathint booked = aU + tU + escrowFirst + escrowSecond;
    mathint claim = aU + claimFirst + claimSecond;
    require(booked <= max_uint256 && claim <= max_uint256,
        "ASSERT: the library's checked additions revert on an overflow");
    mathint residual = booked > backing ? booked - backing : 0;
    return (require_uint256(residual), require_uint256(claim));
}

// One live currency's part of the NAV in WAD. The spot arm: its fee book, hub and headroom plus a free position and
// parked books. The exit arm (WaterfallLib._exitEquity): escrow, hub and fee book less a free exit value, at least 0.
function libNavRowKeyedCVL(bytes32 id, bool atExitValue) returns mathint {
    uint256 position;
    uint256 parked;
    uint256 owed;
    require(position <= max_uint128 && parked <= max_uint128,
        "UNSAFE: the free vpAMM position and parked books fit uint128, so the NAV sum cannot overflow on them");
    if (atExitValue) {
        mathint assets = (ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id])
            * USDC_TO_WAD_MV_CVL();
        return assets > to_mathint(owed) ? assets - owed : 0;
    }
    return (ghostMvCurrencyQU256[id] + ghostMvCurrencyHU256[id] + libHeadroomKeyedCVL(id)) * USDC_TO_WAD_MV_CVL()
        + position + parked;
}

// WaterfallLib.navWad over the registered currencies, each from its own row: the float plus, per live currency, its
// spot or exit arm as libNavRowKeyedCVL gives it.
function libNavWadKeyedCVL(uint256 aU, bool atExitValue) returns uint256 {
    bytes32 first = ghostMvCurrencyIdsElements[0];
    bytes32 second = ghostMvCurrencyIdsElements[1];
    mathint restFirst = 0;
    if (ghostMvCurrencyIdsLength > 0 && !ghostMvCurrencyTerminated[first]) {
        restFirst = libNavRowKeyedCVL(first, atExitValue);
    }
    mathint restSecond = 0;
    if (ghostMvCurrencyIdsLength > 1 && !ghostMvCurrencyTerminated[second]) {
        restSecond = libNavRowKeyedCVL(second, atExitValue);
    }
    mathint total = aU * USDC_TO_WAD_MV_CVL() + restFirst + restSecond;
    require(total <= max_uint256, "ASSERT: the library's checked arithmetic reverts on an overflow");
    return require_uint256(total);
}
