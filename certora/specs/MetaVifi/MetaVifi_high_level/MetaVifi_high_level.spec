// Headroom, the rates, depth, the float and the vault's calls, one currency. Own file: other files import its rules.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-02: up to the oracle rate, an expansion the desk does not fill never lowers headroom.
// NOTE: Proved over its two sizing steps; its reach is witnessed at one point inside every core invariant.
// UNSAFE: an expansion the OTC desk fills, in part or whole, is not checked; we lose those fills
rule hlMvExpansionAtOrBelowOracleRateNeverLowersHeadroom(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);

    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool atOrBelowOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        <= oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(atOrBelowOracleRate => headroomAfter >= headroomBefore,
        "a mint with pR at most oR never lowers the vault's headroom");
}

// MV-HL-03: a contraction never lowers the protocol rate, the FT supply over the RT supply.
// NOTE: Proved per exit; the function's supply moves read by script; the join is an argument the prover did not check.
// PROVED: hlMvTheExactInExitBookStepNeverLowersProtocolRate, hlMvTheExactOutExitBookStepNeverLowersProtocolRate
rule hlMvContractionNeverLowersProtocolRate(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);

    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint fiatSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatSupplyAfter * redemptionSupplyBefore >= fiatSupplyBefore * redemptionSupplyAfter,
        "an exit never leaves less FT behind each RT");
}

// MV-HL-08: the deployable float never exceeds the unreserved float.
rule hlMvDeployableFloatStaysWithinTheUnreservedFloat(env e) {
    setupMetaVifiValidState(e);

    uint256 deployable = _MetaVifi.deployableFloat(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    mathint unreserved = drawCeiling > ghostMvAResU256 ? drawCeiling - ghostMvAResU256 : 0;
    assert(deployable <= unreserved, "the deployable float stays within the unreserved float");
}

// MV-HL-09: the draw ceiling never exceeds the float.
rule hlMvDrawCeilingStaysWithinTheFloat(env e) {
    SETUP_MV(e, e);

    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(drawCeiling <= ghostMvAU256, "the draw ceiling stays within the float");
}

// MV-HL-10: an unbooked loss as large as the float zeroes the draw ceiling.
rule hlMvLossOfTheWholeFloatZeroesTheDrawCeiling(env e) {
    SETUP_MV(e, e);

    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(residual >= ghostMvAU256 => drawCeiling == 0, "a loss of the whole float leaves nothing to draw");
}

// MV-HL-17: an excess headroom conversion moves exactly the escrow over its cap to the hub.
// NOTE: Proved with the libraries running as written, not summarized.
rule hlMvConvertMovesExactlyTheExcess(env e, bytes32 id) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    mathint supplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint flooredSupply = supplyBefore / USDC_TO_WAD_MV_CVL();
    mathint keep = (_MetaVifi.rrMax() * flooredSupply + WAD_MV_CVL() - 1) / WAD_MV_CVL();
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;

    _MetaVifi.convertExcessHeadroom(e, id);

    assert(ghostMvOneCurrencySU256 == keep, "the conversion keeps exactly the escrow its cap retains");
    assert(ghostMvOneCurrencyHU256 - hubBefore == escrowBefore - keep, "it moves the rest of the escrow into the hub");
}

// MV-HL-17a: an excess headroom conversion leaves the RT supply as it was.
rule hlMvConvertLeavesTheRedemptionSupply(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    mathint supplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.convertExcessHeadroom(e, id);

    assert(ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == supplyBefore, "the redemption supply does not move");
}

// The most a depth addition's two floored legs and its mint's two floored rates can lose, all in WAD units, which is
// the oracle rate, the dollars added and their fiat at that rate, and one for the ceiling.
definition DEPTH_ROUNDING_BOUND_MV(mathint oR, mathint deltaU) returns mathint =
    oR + deltaU * (WAD_MV_CVL() + oR) / WAD_MV_CVL() + 1;

// MV-HL-221: a funding rate above one needs headroom above a billionth of the redemption supply.
rule hlMvAFundingRateAboveOneNeedsHeadroomAboveTheDustBar(env e, bytes32 id, uint256 rate) {
    mathint redemptionSupply = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroom = MV_HEADROOM();

    uint256 lam = _MetaVifi.lambdaOf(e, id, rate);

    assert(id == ghostMvCurrencyIdOne && to_mathint(lam) > WAD_MV_CVL()
        => headroom * USDC_TO_WAD_MV_CVL() > redemptionSupply * EPSILON_MV_CVL() / WAD_MV_CVL(),
        "a subsidy needs headroom above the dust bar");
}

// MV-HL-105: a funding rate of one or more gives at least one RT per net dollar.
rule hlMvTheFundedRedemptionAtLeastOneIsAtLeastTheDollars(env e, bytes32 id, uint256 deltaU, uint256 lam) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency");

    uint256 funded = _MetaVifi.fundedROf(e, id, deltaU, lam);

    assert(to_mathint(lam) >= WAD_MV_CVL() => funded >= deltaU,
        "at a funding rate of one or more the funded RT covers the dollars");
}

// MV-HL-39: at or above the oracle rate, funding is at least one, and one when equal.
rule hlMvTheFundingRateAtOrAboveOracleRateIsAtLeastOne(env e, bytes32 id, uint256 rate) {
    mathint fiatAtPar = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL();
    mathint redemptionAtRate = rate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    uint256 lam = _MetaVifi.lambdaOf(e, id, rate);

    assert(id == ghostMvCurrencyIdOne
        => (fiatAtPar >= redemptionAtRate => to_mathint(lam) >= WAD_MV_CVL())
            && (fiatAtPar == redemptionAtRate => to_mathint(lam) == WAD_MV_CVL()),
        "the quote is at least one above the oracle rate and one at par");
}

// MV-RV-263: the funding rate refuses a zero reference rate rather than price at it.
rule rvMvTheFundingRateRefusesAZeroReferenceRate(env e, bytes32 id) {
    _MetaVifi.lambdaOf@withrevert(e, id, 0);

    assert(lastReverted, "a zero oracle rate is refused, never priced");
}

// MV-HL-31: a manager fee books no more than the float the unbooked loss and reservation leave.
rule hlMvAManagerFeeBooksWithinTheUnreservedFloat(env e, uint256 amount) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint unreserved = ceiling > ghostMvAResU256 ? ceiling - ghostMvAResU256 : 0;

    uint256 booked = _MetaVifi.accrueManagerFee(e, amount);

    assert(booked <= unreserved, "the fee booked stays within the unreserved float net of the loss");
}

// MV-HL-33: a hub push moves at most the deployable float, which the unbooked loss lowers.
rule hlMvAHubPushMovesWithinTheDeployableFloat(env e, bytes32 id, uint256 amount) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint unreserved = ceiling > ghostMvAResU256 ? ceiling - ghostMvAResU256 : 0;
    mathint bufferFloor = _MetaVifi.navL(e) / BUFFER_FLOOR_DIVISOR_MV_CVL();
    mathint deployable = unreserved > bufferFloor ? unreserved - bufferFloor : 0;

    _MetaVifi.pushToHub(e, id, amount);

    assert(amount <= deployable, "the hub takes at most the deployable float net of the loss");
}

// MV-HL-32: a reservation takes no more than the float the unbooked loss and earlier reservations leave.
rule hlMvAReservationTakesWithinTheUnreservedFloat(env e, uint256 asked) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint unreserved = ceiling > ghostMvAResU256 ? ceiling - ghostMvAResU256 : 0;

    uint256 reserved = _MetaVifi.reserveFloat(e, asked);

    assert(reserved <= unreserved, "what is reserved stays within the unreserved float net of the loss");
}

// --- high_level ---

// MV-RC-46: a Curator's defend can move more than the Allocator's cap for its window.
rule rcMvACuratorsDefendCanPassTheAllocatorsCap(env e, bytes32 id, uint256 d) {
    setupMetaVifiValidState(e);

    bool curator = ghostVifiGovernanceIsCurator[e.msg.sender];
    mathint cap = (ghostMvOneCurrencySU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256
        + ghostMvOneCurrencyHU256) * _MetaVifi.defendCapBps(e) / 10000;

    _MetaVifi.deployHubToHeadroom(e, id, d);

    satisfy(curator && to_mathint(d) > cap, "the hub moves past what an Allocator could spend");
}

// MV-HL-211: a Curator's defend from the hub charges nothing to its currency's defend window.
rule hlMvACuratorsDefendChargesNothingToTheWindow(env e, bytes32 id, uint256 d) {
    setupMetaVifiValidState(e);

    bool curator = ghostVifiGovernanceIsCurator[e.msg.sender];
    mathint spentBefore = ghostMvOneDefendSpentOf256;
    mathint windowBefore = ghostMvOneDefendWindowStartOf256;

    _MetaVifi.deployHubToHeadroom(e, id, d);

    assert(curator => ghostMvOneDefendSpentOf256 == spentBefore && ghostMvOneDefendWindowStartOf256 == windowBefore,
        "a Curator's defend leaves the window's spend and start as they were");
}

// MV-HL-189: with no live Guarantor share, a fee split gives the whole fee to the vault.
rule hlMvAFeeWithNoLiveShareGoesWhollyToTheVault(env e, bytes32 id, uint256 fee) {
    SETUP_MV(e, e);

    uint256 alphaShare;
    uint256 betaShare;
    uint256 liveShares;
    alphaShare, betaShare, liveShares = _MetaVifi.splitFeeOf(e, id, fee);

    assert(liveShares == 0 => alphaShare == fee && betaShare == 0,
        "alpha is the fee and beta zero when no share is live");
}

// The five functions the vault writes through: the deposit and the draw of the float, the manager fee, and the
// reservation's two moves.
definition VAULT_WRITE_DOOR_MV(method f) returns bool =
    f.selector == sig:putFloat(uint256).selector
    || f.selector == sig:drawFloat(uint256).selector
    || f.selector == sig:accrueManagerFee(uint256).selector
    || f.selector == sig:reserveFloat(uint256).selector
    || f.selector == sig:releaseFloat(uint256).selector;

// MV-HL-36: a vault call into the core moves no currency's books nor the Guarantors' rent index.
rule hlMvVaultCallsMoveNoCurrencyBook(env e, method f, calldataarg args) filtered { f -> VAULT_WRITE_DOOR_MV(f) } {
    setupMetaVifiValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint parkedFiatBefore = ghostMvOneCurrencyZF256;
    mathint parkedRedemptionBefore = ghostMvOneCurrencyZR256;
    mathint pooledRedemptionBefore = ghostMvOneCurrencyXR256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeeBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;
    mathint rentIndexBefore = ghostMvOneRentPerShare256;

    f(e, args);

    assert(ghostMvOneCurrencySU256 == escrowBefore && ghostMvOneCurrencyZF256 == parkedFiatBefore
        && ghostMvOneCurrencyZR256 == parkedRedemptionBefore && ghostMvOneCurrencyXR256 == pooledRedemptionBefore
        && ghostMvOneCurrencyHU256 == hubBefore && ghostMvOneCurrencyQU256 == vaultFeeBefore
        && ghostMvOneCurrencyBU256 == rentBookBefore && ghostMvOneRentPerShare256 == rentIndexBefore,
        "every book of the currency and its rent index stays as it was");
}

// The three vault functions that only write the books: the manager fee and the reservation's two moves.
definition VAULT_LEDGER_DOOR_MV(method f) returns bool =
    f.selector == sig:accrueManagerFee(uint256).selector
    || f.selector == sig:reserveFloat(uint256).selector
    || f.selector == sig:releaseFloat(uint256).selector;

// MV-HL-46: the vault's manager fee, reservation and release move no USDC to or from any account.
rule hlMvVaultLedgerDoorsMoveNoUsdc(env e, method f, calldataarg args, address holder)
filtered { f -> VAULT_LEDGER_DOOR_MV(f) } {
    setupMetaVifiValidState(e);
    mathint balanceBefore = ghostERC20Balances128[_MetaVifi.usdc()][holder];

    f(e, args);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][holder] == balanceBefore, "no USDC balance moves");
}

// MV-HL-276: a deposit zeroing a venue's watermark costs the float at least itself plus that watermark.
rule hlMvADepositThatZeroesAWatermarkCostsTheFloatTheDepositAndTheWatermark(env e, address venue, uint256 amount) {
    SETUP_MV(e, e);

    mathint markedBefore = ghostMvAycMarked256[venue];
    mathint floatBefore = ghostMvAU256;

    _MetaVifi.deployIdle(e, venue, amount);

    assert(ghostMvAycMarked256[venue] == 0 => floatBefore - ghostMvAU256 >= amount + markedBefore,
        "a deposit that floors its venue's watermark at zero books the old watermark and the deposit as friction");
}

// MV-HL-204: a depth addition keeps the circulating fiat, supply less the PoolManager's and the parked fiat.
rule hlMvDepthAdditionKeepsTheCirculatingFiat(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    address ft = ghostMvOneCurrencyFt;
    address pm = _MetaVifi.poolManager();
    mathint circulatingBefore = ghostERC20TotalSupply256[ft] - ghostERC20Balances128[ft][pm]
        - ghostMvOneCurrencyZF256;

    _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(ghostERC20TotalSupply256[ft] - ghostERC20Balances128[ft][pm] - ghostMvOneCurrencyZF256
        == circulatingBefore, "every fiat token minted is parked or paid into the pool");
}

// MV-HL-205: a depth addition moves exactly its amount from hub to escrow and books no fee.
// NOTE: The example's start is not real: the hub holds 1 raw unit, the pool no RT, the oracle's rate is 2 raw units
// and the provision is 0, which no registration accepts. The code cannot hold it.
rule hlMvDepthAdditionMovesItsAmountFromTheHubIntoTheEscrow(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint vaultFeeBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(hubBefore - ghostMvOneCurrencyHU256 == to_mathint(usdcFromHub)
        && ghostMvOneCurrencySU256 - escrowBefore == to_mathint(usdcFromHub)
        && ghostMvOneCurrencyQU256 == vaultFeeBefore && ghostMvOneCurrencyBU256 == rentBookBefore,
        "the hub pays the escrow one for one and both fee books stay");
}

// MV-HL-65: a depth addition mints FT at the oracle rate and RT by the funding rule.
// NOTE: Rate and cap read before the call, by the views an expansion's mint runs.
rule hlMvDepthAdditionMintsAtTheOracleRateAndFundingRate(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    uint256 rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint deltaU = usdcFromHub * USDC_TO_WAD_MV_CVL();
    uint256 lam = _MetaVifi.lambdaOf(e, id, rate);
    uint256 funded = _MetaVifi.fundedROf(e, id, require_uint256(deltaU), lam);
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] - fiatBefore == deltaU * rate / WAD_MV_CVL()
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] - redemptionBefore == to_mathint(funded),
        "each supply rises by exactly its leg at the rates read before");
}

// MV-HL-21: up to a fresh oracle rate, depth additions lower the protocol rate only by rounding.
rule hlMvDepthAdditionAtOrBelowOracleRateNeverLowersProtocolRate(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    address source = ghostMvOneCurrencyRateSource;
    mathint oR = ghostOgCvlRate256[source][id];
    require(!ogIsStaleCVL(source, id, e), "SCOPE: a fresh oracle rate, which the mint reads");
    mathint f0 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r0 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(f0 * WAD_MV_CVL() <= oR * r0, "SCOPE: the protocol rate at or below the oracle rate");

    _MetaVifi.addDepth(e, id, usdcFromHub);

    mathint f1 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r1 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(f1 * r0 + r0 >= f0 * r1, "with one more fiat unit the ratio is at least where it started");
}

// MV-HL-41: a contraction never lowers the pool's price of a redemption token.
rule hlMvContractionNeverLowersTheVpammPrice(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);

    address hookAt = ghostMvOneCurrencyVpammKeyHooks;
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bool ftFirst = ghostMvOneCurrencyFtIsCurrency0;
    // the price of a redemption token is the hook's fiat reserve over its redemption reserve
    mathint ftBefore = ftFirst ? ghostVpammReserve0128[hookAt][pid] : ghostVpammReserve1128[hookAt][pid];
    mathint rtBefore = ftFirst ? ghostVpammReserve1128[hookAt][pid] : ghostVpammReserve0128[hookAt][pid];

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint ftAfter = ftFirst ? ghostVpammReserve0128[hookAt][pid] : ghostVpammReserve1128[hookAt][pid];
    mathint rtAfter = ftFirst ? ghostVpammReserve1128[hookAt][pid] : ghostVpammReserve0128[hookAt][pid];
    assert(ftAfter * rtBefore >= ftBefore * rtAfter,
        "buying redemption tokens back never makes them cheaper in the pool");
}

// The two VARQ trades, the only functions that swap the vpAMM.
definition VARQ_TRADE_MV(method f) returns bool =
    f.selector == sig:expansion(bytes32, int256, address, bytes).selector
    || f.selector == sig:contraction(bytes32, int256, address, bytes).selector;

// MV-HL-50: apart from the trades and registration, no function checked here moves the pool's RT price.
// NOTE: The five external functions the baseline cuts delete lie outside this rule.
// UNSAFE: registration, markYield, writeDown, realizeForLoss and both terminations are not checked; we lose those calls
rule hlMvOnlyTheTwoTradesMoveTheVpammPrice(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !VARQ_TRADE_MV(f) } {
    setupMetaVifiValidState(e);

    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    mathint priceBefore = ghostPoolManagerSqrtPriceX96[pm][pid];

    f(e, args);

    assert(ghostPoolManagerSqrtPriceX96[pm][pid] == priceBefore, "outside a trade the pool price stays put");
}

// MV-RC-115: removing a currency's whole liquid capacity can leave its hub two raw units short.
// NOTE: The core's own removeDepth, its NAV, exit impact and cooldown checks live, the pool price free in v4's range.
rule rcMvAWholeCapacityRemovalCanLeaveItsHubTwoUnitsShort(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    uint256 capacity = _MetaVifi.liquidCapacity(e, id);
    mathint hubBefore = ghostMvOneCurrencyHU256;

    _MetaVifi.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    satisfy(ghostMvOneCurrencyHU256 == hubBefore + capacity - 2 && capacity >= 2,
        "the hub gets two raw units less than the capacity the view announced");
}
