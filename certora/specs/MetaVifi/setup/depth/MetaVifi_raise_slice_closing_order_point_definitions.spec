// The one starting state of the closing-order point rules: two live currencies, a pending loss past its window.

import "../../../shared/tokens/SplitLeg_cvl.spec";
import "./MetaVifi_raise_slice_close_writes_definitions.spec";

methods {
    function _MetaVifiRaise.usdc() external returns (address) envfree;

    // UNSAFE: the live currencies' equity is given for the pinned books, not worked out from the pools
    function WaterfallLib.exitEquity(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, address)
        external returns (uint256) => mvClosingPointEquityCVL();
}

// The books left by two registrations, trades, a venue loss a mark could not place, and one more trade in the first
// currency. The first earned a 20 USDC fee after that mark, the second none: the second is the weaker.

// The FT in holders' hands, and the rate a termination locks: the protocol rate plus the pool's price.
definition MV_CLOSING_POINT_HELD_FT_FIRST() returns mathint = 175458381857435440708083989;
definition MV_CLOSING_POINT_HELD_FT_SECOND() returns mathint = 148802221361815754339128657;
definition MV_CLOSING_POINT_RATE_FIRST() returns mathint = 1334564344064877639989;
definition MV_CLOSING_POINT_RATE_SECOND() returns mathint = 1336403061670121800139;

// A live currency's escrow, hub and vault fee book less the exit value of the holders' FT, USDC 6 dp.
definition MV_CLOSING_POINT_EQUITY_FIRST() returns mathint = 8598587519;
definition MV_CLOSING_POINT_EQUITY_SECOND() returns mathint = 8403371894;

// The second loss, 40,000 USDC.
definition MV_CLOSING_POINT_SECOND_LOSS() returns mathint = 40000000000;

function mvClosingPointHeldFt(bytes32 id) returns uint256 {
    return id == _MetaVifiRaise.currencyAt(0) ? require_uint256(MV_CLOSING_POINT_HELD_FT_FIRST())
        : require_uint256(MV_CLOSING_POINT_HELD_FT_SECOND());
}

function mvClosingPointEquityCVL() returns uint256 {
    mathint first = ghostRaiseSliceClosedOf[_MetaVifiRaise.currencyAt(0)] ? 0 : MV_CLOSING_POINT_EQUITY_FIRST();
    mathint second = ghostRaiseSliceClosedOf[_MetaVifiRaise.currencyAt(1)] ? 0 : MV_CLOSING_POINT_EQUITY_SECOND();
    return require_uint256(first + second);
}

// The writing close at the pinned holders' FT and locked rate.
function mvClosingPointCloseCVL(bytes32 id) returns uint256 {
    ghostRaiseSliceClosed = true;
    ghostRaiseSliceClosedOf[id] = true;
    env eClose;
    uint256 heldFt = mvClosingPointHeldFt(id);
    uint256 lockedD = id == _MetaVifiRaise.currencyAt(0) ? require_uint256(MV_CLOSING_POINT_RATE_FIRST())
        : require_uint256(MV_CLOSING_POINT_RATE_SECOND());
    return _MetaVifiRaise.sliceClose(eClose, id, heldFt, lockedD);
}

// The two currency ids and the five token addresses: they only tell the books apart, no step here reads their value.
function mvClosingPointKeys(bytes32 a, bytes32 b, address ftA, address rtA, address ftB, address rtB) {
    require(a == to_bytes32(0xa1) && b == to_bytes32(0xb1), "SCOPE: the two currency ids are given");
    require(rtA == 0xa0000001 && ftA == 0xa0000002 && rtB == 0xb0000001 && ftB == 0xb0000002
        && _MetaVifiRaise.usdc() == 0xc0000001, "SCOPE: the four legs and USDC at given addresses");
}

// The two currencies' books.
function mvClosingPointCurrencies(env e) {
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    require(_MetaVifiRaise.currencyCount(e) == 2, "UNSAFE: checked with two registered currencies");
    DataTypes.Currency ca = _MetaVifiRaise.currency(e, a);
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, b);
    mvClosingPointKeys(a, b, ca.ft, ca.rt, cb.ft, cb.rt);
    require(!ca.terminated && !cb.terminated, "SCOPE: both currencies live");
    require(ca.sU == 132577946705 && ca.hU == 0 && ca.qU == 20000000 && ca.bU == 0 && ca.sLossU == 0 && ca.bLossU == 0,
        "SCOPE: the first currency's dollar books, a 20 USDC fee in them");
    require(cb.sU == 112592740682 && cb.hU == 0 && cb.qU == 0 && cb.bU == 0 && cb.sLossU == 0 && cb.bLossU == 0,
        "SCOPE: the second currency's dollar books, no fee in them");
    require(ca.xR == 132577946704000000000001 && ca.zR == 0 && ca.zF == 1304492819086006
        && cb.xR == 112592740681000000000001 && cb.zR == 0 && cb.zF == 363771051978986,
        "SCOPE: every redemption token pooled, the parked FT spent on the first loss");
    require(ghostERC20TotalSupply256[ca.ft] == 176196091169616000000001329
        && ghostERC20TotalSupply256[ca.rt] == 132577946704000000000001
        && ghostERC20TotalSupply256[cb.ft] == 149635752365049000000001329
        && ghostERC20TotalSupply256[cb.rt] == 112592740681000000000001,
        "SCOPE: the four supplies");
    require(ghostRaiseSliceCapacity[a] == 0 && ghostRaiseSliceCapacity[b] == 0,
        "SCOPE: the first loss spent what the pools could raise");
    ghostRaiseSliceClosedOf[a] = false;
    ghostRaiseSliceClosedOf[b] = false;
}

// The core's float, its idle USDC, its one venue and the pending-loss record.
function mvClosingPointCore(env e) {
    require(_MetaVifiRaise.aU(e) == 0 && _MetaVifiRaise.aResU(e) == 0 && _MetaVifiRaise.tU(e) == 0,
        "SCOPE: the first loss spent the float, nothing reserved, no manager fee");
    require(ghostERC20Balances128[_MetaVifiRaise.usdc()][_MetaVifiRaise] == 172000000000,
        "SCOPE: 172,000 USDC idle in the core");
    require(_MetaVifiRaise.adapterCount(e) == 1, "UNSAFE: checked with one listed venue");
    address venue = _MetaVifiRaise.adapters(e, 0);
    require(ghostWfVenueAnswers[venue][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[venue][to_bytes4(0xb11c4eec)]
        && to_mathint(ghostWfVenuePriceTime[venue]) == to_mathint(e.block.timestamp),
        "SCOPE: the venue answers, at a price of this block");
    require(ghostWfVenueValue[venue] == 72190687385 && _MetaVifiRaise.aycMarked(e, venue) == 73190687387,
        "SCOPE: the venue's value under its watermark by the unplaced loss");
    // (config: config.toml -, governance.windows.pending_loss_window, -)
    require(_MetaVifiRaise.pendingLossSinceView(e) == 1794614400 && _MetaVifiRaise.pendingLossWindow(e) == 604800
        && e.block.timestamp == 1795219201,
        "SCOPE: the loss pending for the seven-day window and one second");
}

// The whole starting state.
function setupMvClosingPoint(env e) {
    mvClosingPointCurrencies(e);
    mvClosingPointCore(e);
}

// One holder has all the holders' FT of both currencies and claims in the raise's block, with no pause set.
function mvClosingPointHolder(env e, env eClaim) {
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    DataTypes.Currency ca = _MetaVifiRaise.currency(e, a);
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, b);
    address usdc = _MetaVifiRaise.usdc();
    setupSplitLeg(ca.ft, _MetaVifiRaise);
    setupSplitLeg(cb.ft, _MetaVifiRaise);
    require(usdc != ca.ft && usdc != ca.rt && usdc != cb.ft && usdc != cb.rt,
        "TRUSTED: the factory deploys every leg itself, so none is USDC");
    require(eClaim.msg.sender != _MetaVifiRaise && eClaim.msg.value == 0
        && eClaim.block.timestamp == e.block.timestamp, "SCOPE: a holder outside the core, in the same block");
    require(ghostERC20Balances128[ca.ft][eClaim.msg.sender] == MV_CLOSING_POINT_HELD_FT_FIRST()
        && ghostERC20Balances128[cb.ft][eClaim.msg.sender] == MV_CLOSING_POINT_HELD_FT_SECOND(),
        "SCOPE: one holder has all the FT in holders' hands");
    require(_MetaVifiRaise.pausedUntil(e) == 0 && _MetaVifiRaise.pausedUntilOf(e, a) == 0
        && _MetaVifiRaise.pausedUntilOf(e, b) == 0, "SCOPE: no pause ever set");
}

// The whole path: a raise closes one currency, its holder claims all of it, the venue falls again, a second raise.
// Returns the currency closed first, its holders' claim as it closed, and whether the other one was still live then.
function mvClosingPointTwoLosses(env e, env eClaim) returns (bytes32, mathint, bool) {
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    _MetaVifiRaise.raise(e);
    bytes32 closedFirst = ghostRaiseSliceClosedOf[a] ? a : b;
    bool otherLive = !ghostRaiseSliceClosedOf[a] || !ghostRaiseSliceClosedOf[b];
    DataTypes.Currency c = _MetaVifiRaise.currency(e, closedFirst);
    mathint claim = c.sU + c.sLossU;

    _MetaVifiRaise.claimFiat(eClaim, closedFirst, mvClosingPointHeldFt(closedFirst));

    // The one write of a venue on this scene: no call runs across it, so each call still reads one value.
    address venue = _MetaVifiRaise.adapters(e, 0);
    ghostWfVenueValue[venue] = require_uint256(ghostWfVenueValue[venue] - MV_CLOSING_POINT_SECOND_LOSS());

    _MetaVifiRaise.raise(e);
    return (closedFirst, claim, otherLive);
}
