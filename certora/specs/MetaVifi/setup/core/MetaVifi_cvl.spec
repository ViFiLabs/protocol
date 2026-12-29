import "../../../shared/tokens/erc20.spec";
import "../../../shared/tokens/safe_erc20.spec";

// The core as a CVL model: custodian functions run over the float, reservation and fee purse; keeper functions record.
// markYield has no entry: the keeper model answers that selector.
methods {
    // SAFE: a view of the venue's stored parameters; it never reverts (MetaVifi.admissionParams)
    function _.admissionParams(address venue) external
        => mvAdmissionParamsCVL(venue) expect (DataTypes.AdmissionParams) UNRESOLVED;
    // SAFE: a view of the venue's stored maxGainBps; it never reverts (MetaVifi.gainCeilingBps)
    function _.gainCeilingBps(address venue) external
        => require_uint256(ghostMvCvlMaxGainBps256[venue]) expect uint256 UNRESOLVED;

    // SAFE: a getter of the factory governance binds once (MetaVifi.factory, MetaVifi.setFactory)
    function _.factory() external => ghostMvCvlFactory expect address UNRESOLVED;

    // SAFE: a getter of the rent accumulator; it never reverts (MetaVifi.rentIndex)
    function _.rentIndex(bytes32 id) external => mvRentIndexCVL(id) expect uint256 UNRESOLVED;

    // UNSAFE: drops CurrencyTerminated, and UnknownCurrency, never met on the id the hook is bound to
    function _.syncTheta(bytes32 id) external => mvSyncThetaCVL(id) expect void UNRESOLVED;

    function _.putFloat(uint256 amount) external with (env e)
        => mvPutFloatCVL(e, calledContract, amount) expect void UNRESOLVED;

    // UNSAFE: drops VenueCannotPay and the underflow of a venue friction past the amount; no venue is in these scenes
    function _.drawFloat(uint256 amount) external with (env e)
        => mvDrawFloatCVL(e, calledContract, amount) expect uint256 UNRESOLVED;

    function _.reserveFloat(uint256 ceiling) external => mvReserveFloatCVL(ceiling) expect uint256 UNRESOLVED;

    function _.releaseFloat(uint256 amount) external => mvReleaseFloatCVL(amount) expect void UNRESOLVED;

    function _.accrueManagerFee(uint256 amount) external
        => mvAccrueManagerFeeCVL(amount) expect uint256 UNRESOLVED;

    function _.nav() external => require_uint256(MV_CVL_NAV_WAD()) expect uint256 UNRESOLVED;

    function _.navL() external => require_uint256(MV_CVL_NAV_WAD() / 1000000000000) expect uint256 UNRESOLVED;

    function _.vaultLiquidity() external
        => mvVaultLiquidityCVL() expect (uint256, uint256, bool) UNRESOLVED;

    // SAFE: the list of unreadable venues comes back free, as no caller reads it
    function _.aycStatus() external
        => mvAycStatusCVL() expect (uint256, address[], uint256) UNRESOLVED;

    function _.aycMarked(address venue) external
        => require_uint256(ghostMvCvlAycMarked256[venue]) expect uint256 UNRESOLVED;

    function _.pausedUntil() external => require_uint256(ghostMvCvlPausedUntil256) expect uint256 UNRESOLVED;
    function _.pausedUntilOf(bytes32 id) external => mvPausedUntilOfCVL(id) expect uint256 UNRESOLVED;

    function _.keeper() external => ghostMvCvlKeeper expect address UNRESOLVED;

    // SAFE: the retired single adapter slot is never written, as setAdapter always reverts (MetaVifi.setAdapter)
    function _.adapter() external => mvAdapterCVL() expect address UNRESOLVED;

    // UNSAFE: drops UnknownCurrency, so an unregistered id answers a free row
    function _.currency(bytes32 id) external => mvCurrencyCVL(id) expect (DataTypes.Currency) UNRESOLVED;

    // UNSAFE: drops CurrencyTerminated; the token legs the core forwards to the hook do not move
    function _.addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares) external
        => mvAddLiquidityCVL(id, owner, ftAmount, fiatAmount, minShares) expect uint256 UNRESOLVED;

    // UNSAFE: drops the hook's refusal of a request for more shares than the owner holds; it moves no token
    function _.requestRemoveLiquidity(bytes32 id, address owner, uint256 shares) external
        => mvRequestRemoveLiquidityCVL(id, owner, shares) expect uint256 UNRESOLVED;

    // UNSAFE: drops the hook's refusals of an exit (no pending shares, the cooldown); the hook pays the owner directly
    function _.removeLiquidity(bytes32 id, address owner, uint256 minFt, uint256 minFiat) external
        => mvRemoveLiquidityCVL(id, owner, minFt, minFiat) expect (uint256, uint256) UNRESOLVED;

    // UNSAFE: drops NotTerminated; the hook pays the owner directly
    function _.claimBook(bytes32 id, address owner) external
        => mvClaimBookCVL(id, owner) expect (uint256, uint256) UNRESOLVED;

    // UNSAFE: drops the sweep's refusals; the swept legs do not move
    function _.sweepssAMM(bytes32 id) external => mvSweepssAMMCVL(id) expect (uint256, uint256) UNRESOLVED;

    // UNSAFE: drops CurrencyTerminated, PullExceedsHub and the depth checks; the minted legs do not move
    function _.addDepth(bytes32 id, uint256 usdcFromHub) external
        => mvAddDepthCVL(id, usdcFromHub) expect (uint256, uint256) UNRESOLVED;

    // UNSAFE: drops CurrencyTerminated, RemovalExceedsResidual and the depth checks; the legs do not move
    function _.removeDepth(bytes32 id, uint256 rOut) external
        => mvRemoveDepthCVL(id, rOut) expect (uint256, uint256) UNRESOLVED;

    // UNSAFE: drops ForcedRealizationNotRequired and NoLiquidCapacity; the depth it unwinds does not move
    function _.realizeForLoss() external => mvRealizeForLossCVL() expect (uint256, uint256) UNRESOLVED;

    // UNSAFE: drops NotCosigned and CurrencyTerminated; the termination's transfers do not move
    function _.declareTermination(bytes32 id) external => mvDeclareTerminationCVL(id) expect uint256 UNRESOLVED;

    // UNSAFE: drops CurrencyTerminated, CurrencyPaused and ProtocolPaused; the termination's transfers do not move
    function _.enforceTermination(bytes32 id) external
        => mvEnforceTerminationCVL(id) expect (DataTypes.ThetaOutcome, uint256) UNRESOLVED;
}

// Bindings governance sets once.
persistent ghost address ghostMvCvlKeeper;

persistent ghost address ghostMvCvlFactory;

persistent ghost address ghostMvCvlUsdc;

// The float aU, USDC 6 dp.
persistent ghost mathint ghostMvCvlAU256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom ghostMvCvlAU256 >= 0 && ghostMvCvlAU256 <= max_uint256;
    // UNSAFE: the float fits 128 bits, as every modelled USDC balance does, so the NAV sum never overflows.
    axiom ghostMvCvlAU256 <= max_uint128;
}

// The reservation aResU, USDC 6 dp: cash set aside for redeemers whose shares have burned.
persistent ghost mathint ghostMvCvlAResU256 {
    // UNSAFE: the reservation is empty while no vault is bound, unproven past the MetaVifi scene (INV-M24)
    init_state axiom ghostMvCvlAResU256 == 0;
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom ghostMvCvlAResU256 >= 0 && ghostMvCvlAResU256 <= max_uint256;
}

// The manager fee purse tU, USDC 6 dp.
persistent ghost mathint ghostMvCvlTU256 {
    // UNSAFE: the purse is empty while no vault is bound, unproven past the MetaVifi scene (INV-M24)
    init_state axiom ghostMvCvlTU256 == 0;
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom ghostMvCvlTU256 >= 0 && ghostMvCvlTU256 <= max_uint256;
    // UNSAFE: the purse fits 128 bits, as every modelled USDC balance does, so a fee booking never overflows it.
    axiom ghostMvCvlTU256 <= max_uint128;
}

// The unbooked loss _impairmentResidual returns, USDC 6 dp. No custodian door moves it: each moves the float and
// the core's assets by the same amount, so only a mark moves it.
persistent ghost mathint ghostMvCvlResidual256 {
    // SAFE: the axiom restates the width of the uint256 value this ghost models.
    axiom ghostMvCvlResidual256 >= 0 && ghostMvCvlResidual256 <= max_uint256;
}

// The NAV beyond the float in WAD, summing every live currency's position, parked books, hub, fee book and headroom.
persistent ghost mathint ghostMvCvlNavRest256 {
    // SAFE: the axiom restates the width of the uint256 sum this ghost models.
    axiom ghostMvCvlNavRest256 >= 0 && ghostMvCvlNavRest256 <= max_uint256;
    // UNSAFE: the rest of the NAV is at most 2^128 dollars, as the float is, so the NAV sum never overflows.
    axiom ghostMvCvlNavRest256 <= MAX_NAV_REST_MV_CVL();
}

// The protocol wide pause deadline, the first live instant.
persistent ghost mathint ghostMvCvlPausedUntil256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom ghostMvCvlPausedUntil256 >= 0 && ghostMvCvlPausedUntil256 <= max_uint256;
}

// One currency's pause deadline (MetaVifi.pausedUntilOf), held like the protocol wide one; the zero key is the
// protocol wide window, which TerminationLib.pause writes under the zero key and the core copies to pausedUntil.
persistent ghost mapping(bytes32 => mathint) ghostMvCvlPausedUntilOf256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom forall bytes32 id. ghostMvCvlPausedUntilOf256[id] >= 0 && ghostMvCvlPausedUntilOf256[id] <= max_uint256;
}

function mvPausedUntilOfCVL(bytes32 id) returns uint256 {
    return require_uint256(id == to_bytes32(0) ? ghostMvCvlPausedUntil256 : ghostMvCvlPausedUntilOf256[id]);
}

// The AYC registry as the vault reads it: the live value of every venue and the part a frozen venue holds.
persistent ghost mathint ghostMvCvlAycTotal256 {
    // SAFE: the axiom restates the width of the uint256 value this ghost models.
    axiom ghostMvCvlAycTotal256 >= 0 && ghostMvCvlAycTotal256 <= max_uint256;
}

persistent ghost mathint ghostMvCvlAycFrozenHeld256 {
    // SAFE: the axiom restates the width of the uint256 value this ghost models.
    axiom ghostMvCvlAycFrozenHeld256 >= 0 && ghostMvCvlAycFrozenHeld256 <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostMvCvlAycMarked256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom forall address venue. ghostMvCvlAycMarked256[venue] >= 0 && ghostMvCvlAycMarked256[venue] <= max_uint256;
}

// The paying venue pulls of the last draw (mvDrawFloatCVL), read by the vault's claim rules.
persistent ghost mathint ghostMvCvlDrawPulls256;

// adapterCount(): the venues the core lists; free here, as no venue is in these scenes.
persistent ghost mathint ghostMvCvlAdapterCount256 {
    // SAFE: the axiom restates the width of the uint256 value this ghost models.
    axiom ghostMvCvlAdapterCount256 >= 0 && ghostMvCvlAdapterCount256 <= max_uint256;
}

// Venue admission parameters, keyed by venue.
persistent ghost mapping(address => mathint) ghostMvCvlExposureCap256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom forall address venue. ghostMvCvlExposureCap256[venue] >= 0 && ghostMvCvlExposureCap256[venue] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostMvCvlMaxGainBps256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom forall address venue. ghostMvCvlMaxGainBps256[venue] >= 0 && ghostMvCvlMaxGainBps256[venue] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostMvCvlMaxAge256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom forall address venue. ghostMvCvlMaxAge256[venue] >= 0 && ghostMvCvlMaxAge256[venue] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostMvCvlFreezeWindow256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom forall address venue.
        ghostMvCvlFreezeWindow256[venue] >= 0 && ghostMvCvlFreezeWindow256[venue] <= max_uint256;
}

// The rent accumulator rentPerShare[id], WAD per live share. No door of these scenes writes it, so it holds still
// within a call; a rule moves it between calls only through mvAdvanceRentIndexCVL.
persistent ghost mapping(bytes32 => mathint) ghostMvCvlRentIndex256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom forall bytes32 id. ghostMvCvlRentIndex256[id] >= 0 && ghostMvCvlRentIndex256[id] <= max_uint256;
}

// How often syncTheta ran, and for which id last.
persistent ghost mathint ghostMvCvlSyncThetaCalls {
    init_state axiom ghostMvCvlSyncThetaCalls == 0;
    // SAFE: a count of calls is never negative
    axiom ghostMvCvlSyncThetaCalls >= 0;
}

persistent ghost bytes32 ghostMvCvlSyncThetaLastId;

// The legs of each currency row, as the keeper reads them.
persistent ghost mapping(bytes32 => address) ghostMvCvlCurrencyFt;

persistent ghost mapping(bytes32 => address) ghostMvCvlCurrencyRwaFiat;

// How often each keeper door ran.
persistent ghost mapping(mathint => mathint) ghostMvCvlDoorCalls {
    init_state axiom forall mathint door. ghostMvCvlDoorCalls[door] == 0;
    // SAFE: a count of calls is never negative
    axiom forall mathint door. ghostMvCvlDoorCalls[door] >= 0;
}

// The latest keeper door call: which door, the currency, the owner and the amounts in their argument order.
persistent ghost mathint ghostMvCvlLastDoor;

persistent ghost bytes32 ghostMvCvlLastId;

persistent ghost address ghostMvCvlLastOwner;

persistent ghost mathint ghostMvCvlLastAmountA;

persistent ghost mathint ghostMvCvlLastAmountB;

persistent ghost mathint ghostMvCvlLastAmountC;

// What each keeper door answered at its latest call, keyed by the door code: its first and second returned values,
// and the outcome enforceTermination returned. The door bodies write them at the return and require nothing of them.
persistent ghost mapping(mathint => mathint) ghostMvCvlDoorAnswerA {
    // SAFE: no door has answered before the first call
    init_state axiom forall mathint door. ghostMvCvlDoorAnswerA[door] == 0;
}

persistent ghost mapping(mathint => mathint) ghostMvCvlDoorAnswerB {
    // SAFE: no door has answered before the first call
    init_state axiom forall mathint door. ghostMvCvlDoorAnswerB[door] == 0;
}

persistent ghost DataTypes.ThetaOutcome ghostMvCvlDoorAnswerOutcome {
    // SAFE: no door has answered before the first call; Sound is the enum's first value
    init_state axiom ghostMvCvlDoorAnswerOutcome == DataTypes.ThetaOutcome.Sound;
}

// 2^128 dollars in WAD, the ceiling the float itself carries.
definition MAX_NAV_REST_MV_CVL() returns mathint = max_uint128 * 1000000000000;

// Keeper door codes for the call record.
definition ADD_LIQUIDITY_MV_CVL() returns mathint = 1;
definition REQUEST_REMOVE_LIQUIDITY_MV_CVL() returns mathint = 2;
definition REMOVE_LIQUIDITY_MV_CVL() returns mathint = 3;
definition CLAIM_BOOK_MV_CVL() returns mathint = 4;
definition SWEEP_SSAMM_MV_CVL() returns mathint = 5;
definition ADD_DEPTH_MV_CVL() returns mathint = 6;
definition REMOVE_DEPTH_MV_CVL() returns mathint = 7;
definition REALIZE_FOR_LOSS_MV_CVL() returns mathint = 8;
definition MARK_YIELD_MV_CVL() returns mathint = 9;
definition DECLARE_TERMINATION_MV_CVL() returns mathint = 10;
definition ENFORCE_TERMINATION_MV_CVL() returns mathint = 11;

// maxDraw(): the float less the unbooked loss, floored at zero (MetaVifi.maxDraw).
definition MV_CVL_MAX_DRAW() returns mathint =
    ghostMvCvlResidual256 >= ghostMvCvlAU256 ? 0 : ghostMvCvlAU256 - ghostMvCvlResidual256;

// unreservedFloat(): maxDraw() less the reservation, floored at zero (MetaVifi.unreservedFloat).
// SAFE: retyped AYC_ROUNDING_DUST of MetaVifi.sol, AYC_ROUNDING_UNIT of IBaseAYCAdapter.sol (one raw unit).
definition AYC_ROUNDING_DUST_MV_CVL() returns mathint = 1;

definition MV_CVL_UNRESERVED_FLOAT() returns mathint =
    MV_CVL_MAX_DRAW() > ghostMvCvlAResU256 ? MV_CVL_MAX_DRAW() - ghostMvCvlAResU256 : 0;

// _navWad(): the float in WAD plus the rest of the NAV (WaterfallLib.navWad).
definition MV_CVL_NAV_WAD() returns mathint = ghostMvCvlAU256 * 1000000000000 + ghostMvCvlNavRest256;

function mvAdmissionParamsCVL(address venue) returns DataTypes.AdmissionParams {
    DataTypes.AdmissionParams params;
    require(to_mathint(params.exposureCap) == ghostMvCvlExposureCap256[venue]
        && to_mathint(params.maxGainBps) == ghostMvCvlMaxGainBps256[venue]
        && to_mathint(params.maxAge) == ghostMvCvlMaxAge256[venue]
        && to_mathint(params.freezeWindow) == ghostMvCvlFreezeWindow256[venue],
        "SAFE: binds the answer to the venue's stored parameters");
    return params;
}
function mvRentIndexCVL(bytes32 id) returns uint256 {
    return require_uint256(ghostMvCvlRentIndex256[id]);
}

// lossMarked is true when no loss awaits its mark, the residual being zero (MetaVifi.vaultLiquidity).
function mvVaultLiquidityCVL() returns (uint256, uint256, bool) {
    mathint backing = MV_CVL_MAX_DRAW() < ghostMvCvlAResU256 ? MV_CVL_MAX_DRAW() : ghostMvCvlAResU256;
    return (require_uint256(ghostMvCvlAResU256), require_uint256(backing), ghostMvCvlResidual256 == 0);
}

function mvAycStatusCVL() returns (uint256, address[], uint256) {
    address[] unreadable;
    return (require_uint256(ghostMvCvlAycTotal256), unreadable, require_uint256(ghostMvCvlAycFrozenHeld256));
}

function mvAdapterCVL() returns address {
    return 0;
}

function mvCurrencyCVL(bytes32 id) returns DataTypes.Currency {
    DataTypes.Currency c;
    require(c.ft == ghostMvCvlCurrencyFt[id] && c.rwaFiat == ghostMvCvlCurrencyRwaFiat[id],
        "SAFE: binds the legs of the answer to the currency's stored row");
    return c;
}

// syncTheta admits only the currency's own ssAMM hook (MetaVifi.syncTheta), the one caller in the hook's scene; the
// theta clock it steps is core state no importer holds, and it writes no hook state.
function mvSyncThetaCVL(bytes32 id) {
    ghostMvCvlSyncThetaCalls = ghostMvCvlSyncThetaCalls + 1;
    ghostMvCvlSyncThetaLastId = id;
}

// Moves the rent accumulator between two calls of a rule, never lowering it.
function mvAdvanceRentIndexCVL(bytes32 id, uint256 index) {
    require(to_mathint(index) >= ghostMvCvlRentIndex256[id],
        "UNSAFE: the rent index never decreases, unproven past the MetaVifi scene (INV-M20)");
    ghostMvCvlRentIndex256[id] = index;
}

// The custodian doors admit only the vault (MetaVifi._onlyVault), the one caller in the vault's scene. They carry
// no pause gate, as in the core. The float rises before the pull, as in the door.
function mvPutFloatCVL(env e, address core, uint256 amount) {
    ghostMvCvlAU256 = ghostMvCvlAU256 + amount;
    safeTransferFromERC20CVL(ghostMvCvlUsdc, core, e.msg.sender, core, amount);
}

// MetaVifi.drawFloat's reverts and steps: a draw past maxDraw, up to the float, is tolerated at a dust residual and
// not delivered; a short idle balance is covered from the venues, their rounding a friction the float absorbs.
// No pause gate, as in the core.
function mvDrawFloatCVL(env e, address core, uint256 amount) returns uint256 {
    // NOTE: The impairment residual is free here, so either side of the dust test may hold.
    uint256 residual;
    mathint tolerated = to_mathint(amount) > MV_CVL_MAX_DRAW() && residual <= AYC_ROUNDING_DUST_MV_CVL()
        && to_mathint(amount) <= ghostMvCvlAU256 ? amount - MV_CVL_MAX_DRAW() : 0;
    if (to_mathint(amount) > MV_CVL_MAX_DRAW() && tolerated == 0) {
        revert("DrawExceedsMax");
    }

    mathint float = ghostMvCvlAU256 - amount;
    mathint release = to_mathint(amount) < ghostMvCvlAResU256 ? to_mathint(amount) : ghostMvCvlAResU256;
    mathint reserved = ghostMvCvlAResU256 - release;

    mathint deliverable = amount - tolerated;
    uint256 idle = balanceOfERC20CVL(ghostMvCvlUsdc, core);
    uint256 topUp;
    uint256 friction;
    mathint pulls;
    if (to_mathint(idle) < deliverable) {
        require(idle + topUp >= deliverable,
            "SCOPE: the venue loop returns only once idle USDC covers the amount (AycLib.fund)");
        require(pulls >= 1 && pulls <= deliverable - idle && pulls <= ghostMvCvlAdapterCount256
            && friction <= 2 * pulls,
            "UNSAFE: pull count and cost, unproven past the venue scenes");
    } else {
        require(topUp == 0 && friction == 0,
            "SAFE: binds a zero top up and friction, as no venue is asked");
        require(pulls == 0, "SAFE: no venue is asked, so no pull is counted");
    }
    ghostMvCvlDrawPulls256 = pulls;

    mathint free = float > reserved ? float - reserved : 0;
    mathint absorbed = to_mathint(friction) < free ? to_mathint(friction) : free;
    require(friction - absorbed <= deliverable,
        "ASSERT: the checked subtraction refuses a friction past the amount (MetaVifi.drawFloat)");
    uint256 delivered = require_uint256(deliverable - (friction - absorbed));

    ghostMvCvlAU256 = float - absorbed;
    ghostMvCvlAResU256 = reserved;
    if (topUp != 0) {
        bool minted = mintERC20CVL(ghostMvCvlUsdc, core, topUp);
    }
    safeTransferERC20CVL(ghostMvCvlUsdc, core, e.msg.sender, delivered);
    return delivered;
}

function mvReserveFloatCVL(uint256 ceiling) returns uint256 {
    mathint reserved =
        to_mathint(ceiling) < MV_CVL_UNRESERVED_FLOAT() ? to_mathint(ceiling) : MV_CVL_UNRESERVED_FLOAT();
    ghostMvCvlAResU256 = ghostMvCvlAResU256 + reserved;
    return require_uint256(reserved);
}

// Reverts Vault__ReleaseExceedsReserve (MetaVifi.releaseFloat).
function mvReleaseFloatCVL(uint256 amount) {
    if (to_mathint(amount) > ghostMvCvlAResU256) {
        revert("Vault__ReleaseExceedsReserve");
    }
    ghostMvCvlAResU256 = ghostMvCvlAResU256 - amount;
}

function mvAccrueManagerFeeCVL(uint256 amount) returns uint256 {
    mathint booked = to_mathint(amount) < MV_CVL_UNRESERVED_FLOAT() ? to_mathint(amount) : MV_CVL_UNRESERVED_FLOAT();
    ghostMvCvlAU256 = ghostMvCvlAU256 - booked;
    ghostMvCvlTU256 = ghostMvCvlTU256 + booked;
    return require_uint256(booked);
}

// What the core's markYield leaves behind: the float never below the reservation; reservation and purse stay; the
// residual, the rest of the NAV and the venue watermarks move. Called in place of the keeper model's neutral mark.
function mvMarkYieldEffectCVL() {
    uint256 float;
    uint256 residual;
    uint256 rest;
    require(to_mathint(float) >= ghostMvCvlAResU256,
        "SCOPE: the mark rebooks the float at free plus the reservation (MetaVifi._markLedger)");
    ghostMvCvlAU256 = float;
    ghostMvCvlResidual256 = residual;
    ghostMvCvlNavRest256 = rest;
    havoc ghostMvCvlAycMarked256;
}

// The keeper doors admit only the bound keeper (MetaVifi._onlyKeeper), the one caller in the keeper's scene.
function mvRecordDoorCVL(mathint door, bytes32 id, address owner, mathint a, mathint b, mathint c) {
    ghostMvCvlDoorCalls[door] = ghostMvCvlDoorCalls[door] + 1;
    ghostMvCvlLastDoor = door;
    ghostMvCvlLastId = id;
    ghostMvCvlLastOwner = owner;
    ghostMvCvlLastAmountA = a;
    ghostMvCvlLastAmountB = b;
    ghostMvCvlLastAmountC = c;
}

// The rest of the NAV takes a fresh value at depth, sweep, mark, realization, termination and the genesis seed, so
// navL is free across a genesis; outside one no rule reads navL after a deposit.
function mvRedrawNavCVL() {
    uint256 rest;
    ghostMvCvlNavRest256 = rest;
}

function mvAddLiquidityCVL(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
    returns uint256
{
    uint256 shares;
    require(shares >= minShares, "ASSERT: SharesBelowMinimum (GuarantorLib.addLiquidity)");
    mvRecordDoorCVL(ADD_LIQUIDITY_MV_CVL(), id, owner, ftAmount, fiatAmount, minShares);
    mvRedrawNavCVL();
    ghostMvCvlDoorAnswerA[ADD_LIQUIDITY_MV_CVL()] = shares;
    return shares;
}

function mvRequestRemoveLiquidityCVL(bytes32 id, address owner, uint256 shares) returns uint256 {
    uint256 unlockAt;
    mvRecordDoorCVL(REQUEST_REMOVE_LIQUIDITY_MV_CVL(), id, owner, shares, 0, 0);
    ghostMvCvlDoorAnswerA[REQUEST_REMOVE_LIQUIDITY_MV_CVL()] = unlockAt;
    return unlockAt;
}

function mvRemoveLiquidityCVL(bytes32 id, address owner, uint256 minFt, uint256 minFiat) returns (uint256, uint256) {
    uint256 ftOut;
    uint256 fiatOut;
    require(ftOut >= minFt && fiatOut >= minFiat, "ASSERT: TooMuchSlippage (BaseCustomAccounting.removeLiquidity)");
    mvRecordDoorCVL(REMOVE_LIQUIDITY_MV_CVL(), id, owner, minFt, minFiat, 0);
    ghostMvCvlDoorAnswerA[REMOVE_LIQUIDITY_MV_CVL()] = ftOut;
    ghostMvCvlDoorAnswerB[REMOVE_LIQUIDITY_MV_CVL()] = fiatOut;
    return (ftOut, fiatOut);
}

function mvClaimBookCVL(bytes32 id, address owner) returns (uint256, uint256) {
    uint256 ftOut;
    uint256 fiatOut;
    mvRecordDoorCVL(CLAIM_BOOK_MV_CVL(), id, owner, 0, 0, 0);
    ghostMvCvlDoorAnswerA[CLAIM_BOOK_MV_CVL()] = ftOut;
    ghostMvCvlDoorAnswerB[CLAIM_BOOK_MV_CVL()] = fiatOut;
    return (ftOut, fiatOut);
}

function mvSweepssAMMCVL(bytes32 id) returns (uint256, uint256) {
    uint256 ftToZF;
    uint256 fiatToIssuer;
    mvRecordDoorCVL(SWEEP_SSAMM_MV_CVL(), id, 0, 0, 0, 0);
    mvRedrawNavCVL();
    ghostMvCvlDoorAnswerA[SWEEP_SSAMM_MV_CVL()] = ftToZF;
    ghostMvCvlDoorAnswerB[SWEEP_SSAMM_MV_CVL()] = fiatToIssuer;
    return (ftToZF, fiatToIssuer);
}

function mvAddDepthCVL(bytes32 id, uint256 usdcFromHub) returns (uint256, uint256) {
    uint256 rPooled;
    uint256 fPooled;
    mvRecordDoorCVL(ADD_DEPTH_MV_CVL(), id, 0, usdcFromHub, 0, 0);
    mvRedrawNavCVL();
    ghostMvCvlDoorAnswerA[ADD_DEPTH_MV_CVL()] = rPooled;
    ghostMvCvlDoorAnswerB[ADD_DEPTH_MV_CVL()] = fPooled;
    return (rPooled, fPooled);
}

function mvRemoveDepthCVL(bytes32 id, uint256 rOut) returns (uint256, uint256) {
    uint256 rExercised;
    uint256 usdcToHub;
    mvRecordDoorCVL(REMOVE_DEPTH_MV_CVL(), id, 0, rOut, 0, 0);
    mvRedrawNavCVL();
    ghostMvCvlDoorAnswerA[REMOVE_DEPTH_MV_CVL()] = rExercised;
    ghostMvCvlDoorAnswerB[REMOVE_DEPTH_MV_CVL()] = usdcToHub;
    return (rExercised, usdcToHub);
}

function mvRealizeForLossCVL() returns (uint256, uint256) {
    uint256 realized;
    uint256 unmet;
    mvRecordDoorCVL(REALIZE_FOR_LOSS_MV_CVL(), to_bytes32(0), 0, 0, 0, 0);
    mvRedrawNavCVL();
    ghostMvCvlDoorAnswerA[REALIZE_FOR_LOSS_MV_CVL()] = realized;
    ghostMvCvlDoorAnswerB[REALIZE_FOR_LOSS_MV_CVL()] = unmet;
    return (realized, unmet);
}

// The core's markYield, for the keeper's scene only, whose methods block names it on the selector the keeper's
// own markYield shares (the keeper model answers that selector wherever the vault marks).
function mvMarkYieldCVL() returns uint256 {
    uint256 y;
    mvRecordDoorCVL(MARK_YIELD_MV_CVL(), to_bytes32(0), 0, 0, 0, 0);
    mvMarkYieldEffectCVL();
    ghostMvCvlDoorAnswerA[MARK_YIELD_MV_CVL()] = y;
    return y;
}

function mvDeclareTerminationCVL(bytes32 id) returns uint256 {
    uint256 vaultTake;
    mvRecordDoorCVL(DECLARE_TERMINATION_MV_CVL(), id, 0, 0, 0, 0);
    mvRedrawNavCVL();
    ghostMvCvlDoorAnswerA[DECLARE_TERMINATION_MV_CVL()] = vaultTake;
    return vaultTake;
}

function mvEnforceTerminationCVL(bytes32 id) returns (DataTypes.ThetaOutcome, uint256) {
    DataTypes.ThetaOutcome outcome;
    uint256 vaultTake;
    mvRecordDoorCVL(ENFORCE_TERMINATION_MV_CVL(), id, 0, 0, 0, 0);
    mvRedrawNavCVL();
    ghostMvCvlDoorAnswerOutcome = outcome;
    ghostMvCvlDoorAnswerA[ENFORCE_TERMINATION_MV_CVL()] = vaultTake;
    return (outcome, vaultTake);
}

function setupMetaVifiCvl() {
    require(ghostMvCvlKeeper != 0 && ghostMvCvlFactory != 0,
        "TRUSTED: governance binds keeper and factory once, never to zero (MetaVifi.setKeeper, setFactory)");
    require(ghostMvCvlAResU256 <= ghostMvCvlAU256,
        "UNSAFE: the reservation sits inside the float, unproven past the MetaVifi scene (INV-M06)");
    require(forall address venue. ghostMvCvlMaxGainBps256[venue] <= 10000,
        "UNSAFE: a gain ceiling is at most 10000 bps (AycLib.listAdapter), unproven past the MetaVifi scene (INV-M16)");
    require(ghostMvCvlAycMarked256[0] == 0,
        "UNSAFE: the zero address (AycLib.listAdapter) has no watermark, unproven past the MetaVifi scene (INV-M15)");
}

function setupMetaVifiCvlCustodian(address core, address vault, address usdc) {
    require(ghostMvCvlUsdc == usdc && usdc != core && usdc != vault,
        "TRUSTED: the deploy builds the vault over the core's own USDC (Deploy.vault)");
    require(ghostMvCvlKeeper != vault && ghostMvCvlKeeper != core,
        "TRUSTED: the core's keeper is the deployed VifiKeeper, neither the vault nor the core");
}
