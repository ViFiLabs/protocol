// Keeper calls keep no tokens, make one matching core call, pass on what they take, admit allowed callers. Own file: by topic only.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_properties_definitions.spec";
import "setup/VifiKeeper_writedown_escrow.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// A registration moves the core's NAV (the commitment it books before the stake arrives, MetaVifi.registerCurrency),
// which the core model redraws.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
}

// The PoolManager calls back only the contract that unlocked it, so the callback runs inside the keeper's own entries;
// a revert rule of this file shows that it refuses every other caller.
// TRUSTED: conf cuts unlockCallback from every rule over all functions

// --- variable_transitions ---

// VK-VT-01: no keeper call moves the keeper's own balance of any token.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: vtVkNoKeeperEntryMovesTheKeepersTokensOnAShortCreateCurrency
rule vtVkNoKeeperEntryMovesTheKeepersTokens(env e, method f, calldataarg args, address token)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);
    require(forall bytes32 witness. !ghostPermit2SignatureValid[_VifiKeeper][witness],
        "TRUSTED: Permit2 takes no permit the keeper cannot sign");

    mathint keeperBefore = ghostERC20Balances128[token][_VifiKeeper];

    f(e, args);

    mathint keeperAfter = ghostERC20Balances128[token][_VifiKeeper];

    assert(keeperAfter == keeperBefore, "no keeper entry leaves a token in the keeper or takes one out");
}

// VK-VT-02: the keeper calls each protocol function only from its matching call, createCurrency's deposit aside.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: vtVkACoreDoorMovesOnlyThroughItsOwnEntryOnAShortCreateCurrency
rule vtVkACoreDoorMovesOnlyThroughItsOwnEntry(env e, method f, calldataarg args, mathint door)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[door];

    f(e, args);

    mathint callsAfter = ghostMvCvlDoorCalls[door];

    assert(callsAfter != callsBefore => VK_ENTRY_OF_DOOR(door, f),
        "each core door runs only from its own keeper entry");
}

// VK-VT-03: no keeper call asks the protocol for more than one call.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: vtVkAKeeperEntryAsksTheCoreAtMostOnceOnAShortCreateCurrency
rule vtVkAKeeperEntryAsksTheCoreAtMostOnce(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    mathint callsBefore = VK_CORE_DOOR_CALLS();

    f(e, args);

    mathint callsAfter = VK_CORE_DOOR_CALLS();

    assert(callsAfter - callsBefore <= 1, "a keeper entry makes at most one core door call");
}

// --- high_level ---

// VK-HL-01: the FT a Guarantor deposit takes from its caller is the FT the protocol receives.
rule hlVkAddLiquidityMovesTheFtLegFromTheCallerToTheCore(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    address core = _VifiKeeper.metaVifi();
    address ft = ghostMvCvlCurrencyFt[id];
    mathint callerBefore = ghostERC20Balances128[ft][e.msg.sender];
    mathint coreBefore = ghostERC20Balances128[ft][core];

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint callerAfter = ghostERC20Balances128[ft][e.msg.sender];
    mathint coreAfter = ghostERC20Balances128[ft][core];

    assert(callerBefore - callerAfter == coreAfter - coreBefore,
        "the FT a Guarantor pays for a deposit goes to the core");
}

// VK-HL-02: the rwaFiat a Guarantor deposit takes from its caller is the rwaFiat the protocol receives.
rule hlVkAddLiquidityMovesTheFiatLegFromTheCallerToTheCore(env e, bytes32 id, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    address core = _VifiKeeper.metaVifi();
    address rwaFiat = ghostMvCvlCurrencyRwaFiat[id];
    mathint callerBefore = ghostERC20Balances128[rwaFiat][e.msg.sender];
    mathint coreBefore = ghostERC20Balances128[rwaFiat][core];

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint callerAfter = ghostERC20Balances128[rwaFiat][e.msg.sender];
    mathint coreAfter = ghostERC20Balances128[rwaFiat][core];

    assert(callerBefore - callerAfter == coreAfter - coreBefore,
        "the rwaFiat a Guarantor pays for a deposit goes to the core");
}

// VK-HL-03: a Guarantor deposit books exactly the FT that reached the protocol.
rule hlVkAddLiquidityBooksTheFtTheCoreReceived(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);
    vkRequireCoreIsNotTheCaller(e);

    address core = _VifiKeeper.metaVifi();
    address ft = ghostMvCvlCurrencyFt[id];
    mathint coreBefore = ghostERC20Balances128[ft][core];

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint coreAfter = ghostERC20Balances128[ft][core];
    mathint bookedFt = ghostMvCvlLastAmountA;

    assert(coreAfter - coreBefore == bookedFt, "the keeper asks the core to book only FT that reached it");
}

// VK-HL-04: a Guarantor deposit books exactly the rwaFiat that reached the protocol, USDC as rwaFiat included.
rule hlVkAddLiquidityBooksTheFiatTheCoreReceived(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);
    vkRequireCoreIsNotTheCaller(e);

    address core = _VifiKeeper.metaVifi();
    address rwaFiat = ghostMvCvlCurrencyRwaFiat[id];
    mathint coreBefore = ghostERC20Balances128[rwaFiat][core];

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint coreAfter = ghostERC20Balances128[rwaFiat][core];
    mathint bookedFiat = ghostMvCvlLastAmountB;

    assert(coreAfter - coreBefore == bookedFiat, "the keeper asks the core to book only rwaFiat that reached it");
}

// VK-HL-05: adding depth through the keeper asks the protocol to add depth exactly once.
rule hlVkAddDepthAsksTheCoreForDepthOnce(env e, bytes32 id, uint256 usdcFromHub, uint160 minSqrtPriceX96,
    uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()];

    _VifiKeeper.addDepth(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);

    mathint callsAfter = ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a depth addition reaches the core once");
}

// VK-HL-06: adding depth through the keeper passes on the currency its caller named.
rule hlVkAddDepthCarriesTheCurrencyItWasGiven(env e, bytes32 id, uint256 usdcFromHub, uint160 minSqrtPriceX96,
    uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    _VifiKeeper.addDepth(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == ADD_DEPTH_MV_CVL() => idSent == id, "the keeper hands the core the currency the caller named");
}

// VK-HL-07: adding depth through the keeper passes on the hub USDC amount its caller named.
rule hlVkAddDepthCarriesTheHubAmountItWasGiven(env e, bytes32 id, uint256 usdcFromHub, uint160 minSqrtPriceX96,
    uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    _VifiKeeper.addDepth(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountA;

    assert(doorSent == ADD_DEPTH_MV_CVL() => amountSent == usdcFromHub,
        "the keeper hands the core the hub amount the caller named");
}

// VK-HL-08: removing depth through the keeper asks the protocol to remove depth exactly once.
rule hlVkRemoveDepthAsksTheCoreForARemovalOnce(env e, bytes32 id, uint256 rOut) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()];

    _VifiKeeper.removeDepth(e, id, rOut);

    mathint callsAfter = ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a depth removal reaches the core once");
}

// VK-HL-09: removing depth through the keeper passes on the currency its caller named.
rule hlVkRemoveDepthCarriesTheCurrencyItWasGiven(env e, bytes32 id, uint256 rOut) {
    setupVifiKeeper(e);

    _VifiKeeper.removeDepth(e, id, rOut);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == REMOVE_DEPTH_MV_CVL() => idSent == id,
        "the keeper hands the core the currency the caller named");
}

// VK-HL-10: removing depth through the keeper passes on the reserve amount its caller named.
rule hlVkRemoveDepthCarriesTheReserveAmountItWasGiven(env e, bytes32 id, uint256 rOut) {
    setupVifiKeeper(e);

    _VifiKeeper.removeDepth(e, id, rOut);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountA;

    assert(doorSent == REMOVE_DEPTH_MV_CVL() => amountSent == rOut,
        "the keeper hands the core the reserve amount the caller named");
}

// VK-HL-11: realizing a loss through the keeper asks the protocol for a realization exactly once.
rule hlVkRealizeForLossAsksTheCoreForARealizationOnce(env e) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REALIZE_FOR_LOSS_MV_CVL()];

    _VifiKeeper.realizeForLoss(e);

    mathint callsAfter = ghostMvCvlDoorCalls[REALIZE_FOR_LOSS_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a realization reaches the core once");
}

// VK-HL-12: a yield update through the keeper asks the protocol for one exactly once.
rule hlVkMarkYieldAsksTheCoreForAMarkOnce(env e) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[MARK_YIELD_MV_CVL()];

    _VifiKeeper.markYield(e);

    mathint callsAfter = ghostMvCvlDoorCalls[MARK_YIELD_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a yield mark reaches the core once");
}

// VK-HL-13: declaring a termination through the keeper asks the protocol to declare it exactly once.
rule hlVkDeclareTerminationAsksTheCoreOnce(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()];

    _VifiKeeper.declareTermination(e, id);

    mathint callsAfter = ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a termination declaration reaches the core once");
}

// VK-HL-14: declaring a termination through the keeper passes on the currency its Curator named.
rule hlVkDeclareTerminationCarriesTheCurrencyItWasGiven(env e, bytes32 id) {
    setupVifiKeeper(e);

    _VifiKeeper.declareTermination(e, id);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == DECLARE_TERMINATION_MV_CVL() => idSent == id,
        "the keeper hands the core the currency the Curator named");
}

// VK-HL-15: enforcing a termination through the keeper asks the protocol to enforce it exactly once.
rule hlVkEnforceTerminationAsksTheCoreOnce(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[ENFORCE_TERMINATION_MV_CVL()];

    _VifiKeeper.enforceTermination(e, id);

    mathint callsAfter = ghostMvCvlDoorCalls[ENFORCE_TERMINATION_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "the termination rule reaches the core once");
}

// VK-HL-16: enforcing a termination through the keeper passes on the currency its caller named.
rule hlVkEnforceTerminationCarriesTheCurrencyItWasGiven(env e, bytes32 id) {
    setupVifiKeeper(e);

    _VifiKeeper.enforceTermination(e, id);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == ENFORCE_TERMINATION_MV_CVL() => idSent == id,
        "the keeper hands the core the currency the caller named");
}

// VK-HL-17: a Guarantor deposit through the keeper asks the protocol for a deposit exactly once.
rule hlVkAddLiquidityAsksTheCoreForADepositOnce(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    mathint callsBefore = ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()];

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint callsAfter = ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a deposit reaches the core once");
}

// VK-HL-18: a Guarantor deposit through the keeper passes on the currency its caller named.
rule hlVkAddLiquidityCarriesTheCurrencyItWasGiven(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == ADD_LIQUIDITY_MV_CVL() => idSent == id,
        "the keeper hands the core the currency the Guarantor named");
}

// VK-HL-19: a Guarantor deposit through the keeper passes on its caller as the owner.
rule hlVkAddLiquidityCarriesTheCallerAsOwner(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint doorSent = ghostMvCvlLastDoor;
    address ownerSent = ghostMvCvlLastOwner;

    assert(doorSent == ADD_LIQUIDITY_MV_CVL() => ownerSent == e.msg.sender,
        "the keeper hands the core the paying Guarantor as owner");
}

// VK-HL-20: a Guarantor deposit through the keeper passes on the FT amount its caller named.
rule hlVkAddLiquidityCarriesTheFtAmountItWasGiven(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountA;

    assert(doorSent == ADD_LIQUIDITY_MV_CVL() => amountSent == ftAmount,
        "the keeper hands the core the FT amount the Guarantor named");
}

// VK-HL-21: a Guarantor deposit through the keeper passes on the rwaFiat amount its caller named.
rule hlVkAddLiquidityCarriesTheFiatAmountItWasGiven(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountB;

    assert(doorSent == ADD_LIQUIDITY_MV_CVL() => amountSent == fiatAmount,
        "the keeper hands the core the rwaFiat amount the Guarantor named");
}

// VK-HL-22: a Guarantor deposit through the keeper passes on the minimum share count its caller set.
rule hlVkAddLiquidityCarriesTheShareFloorItWasGiven(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountC;

    assert(doorSent == ADD_LIQUIDITY_MV_CVL() => amountSent == minShares,
        "the keeper hands the core the Guarantor's share floor");
}

// VK-HL-23: a Guarantor exit request through the keeper reaches the protocol exactly once.
rule hlVkRequestRemoveLiquidityAsksTheCoreOnce(env e, bytes32 id, uint256 shares) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REQUEST_REMOVE_LIQUIDITY_MV_CVL()];

    _VifiKeeper.requestRemoveLiquidity(e, id, shares);

    mathint callsAfter = ghostMvCvlDoorCalls[REQUEST_REMOVE_LIQUIDITY_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "an exit request reaches the core once");
}

// VK-HL-24: a Guarantor exit request through the keeper passes on the currency its caller named.
rule hlVkRequestRemoveLiquidityCarriesTheCurrencyItWasGiven(env e, bytes32 id, uint256 shares) {
    setupVifiKeeper(e);

    _VifiKeeper.requestRemoveLiquidity(e, id, shares);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == REQUEST_REMOVE_LIQUIDITY_MV_CVL() => idSent == id,
        "the keeper hands the core the currency the Guarantor named");
}

// VK-HL-26: a Guarantor exit request through the keeper passes on the share count its caller named.
rule hlVkRequestRemoveLiquidityCarriesTheShareCountItWasGiven(env e, bytes32 id, uint256 shares) {
    setupVifiKeeper(e);

    _VifiKeeper.requestRemoveLiquidity(e, id, shares);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountA;

    assert(doorSent == REQUEST_REMOVE_LIQUIDITY_MV_CVL() => amountSent == shares,
        "the keeper hands the core the share count the Guarantor named");
}

// VK-HL-27: a Guarantor removal through the keeper asks the protocol for the payout exactly once.
rule hlVkRemoveLiquidityAsksTheCoreOnce(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REMOVE_LIQUIDITY_MV_CVL()];

    _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    mathint callsAfter = ghostMvCvlDoorCalls[REMOVE_LIQUIDITY_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a removal reaches the core once");
}

// VK-HL-28: a Guarantor removal through the keeper passes on the currency its caller named.
rule hlVkRemoveLiquidityCarriesTheCurrencyItWasGiven(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);

    _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == REMOVE_LIQUIDITY_MV_CVL() => idSent == id,
        "the keeper hands the core the currency the Guarantor named");
}

// VK-HL-30: a Guarantor removal through the keeper passes on the minimum FT payout its caller set.
rule hlVkRemoveLiquidityCarriesTheFtFloorItWasGiven(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);

    _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountA;

    assert(doorSent == REMOVE_LIQUIDITY_MV_CVL() => amountSent == minFt,
        "the keeper hands the core the Guarantor's FT floor");
}

// VK-HL-31: a Guarantor removal through the keeper passes on the minimum rwaFiat payout its caller set.
rule hlVkRemoveLiquidityCarriesTheFiatFloorItWasGiven(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);

    _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    mathint doorSent = ghostMvCvlLastDoor;
    mathint amountSent = ghostMvCvlLastAmountB;

    assert(doorSent == REMOVE_LIQUIDITY_MV_CVL() => amountSent == minFiat,
        "the keeper hands the core the Guarantor's rwaFiat floor");
}

// VK-HL-32: a book claim through the keeper asks the protocol for the payout exactly once.
rule hlVkClaimBookAsksTheCoreOnce(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[CLAIM_BOOK_MV_CVL()];

    _VifiKeeper.claimBook(e, id);

    mathint callsAfter = ghostMvCvlDoorCalls[CLAIM_BOOK_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a book claim reaches the core once");
}

// VK-HL-33: a book claim through the keeper passes on the currency its caller named.
rule hlVkClaimBookCarriesTheCurrencyItWasGiven(env e, bytes32 id) {
    setupVifiKeeper(e);

    _VifiKeeper.claimBook(e, id);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == CLAIM_BOOK_MV_CVL() => idSent == id,
        "the keeper hands the core the currency the Guarantor named");
}

// VK-HL-35: sweeping the stable pool through the keeper asks the protocol to sweep it exactly once.
rule hlVkSweepssAMMAsksTheCoreOnce(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[SWEEP_SSAMM_MV_CVL()];

    _VifiKeeper.sweepssAMM(e, id);

    mathint callsAfter = ghostMvCvlDoorCalls[SWEEP_SSAMM_MV_CVL()];

    assert(callsAfter == callsBefore + 1, "a sweep reaches the core once");
}

// VK-HL-36: sweeping the stable pool through the keeper passes on the currency its caller named.
rule hlVkSweepssAMMCarriesTheCurrencyItWasGiven(env e, bytes32 id) {
    setupVifiKeeper(e);

    _VifiKeeper.sweepssAMM(e, id);

    mathint doorSent = ghostMvCvlLastDoor;
    bytes32 idSent = ghostMvCvlLastId;

    assert(doorSent == SWEEP_SSAMM_MV_CVL() => idSent == id, "the keeper hands the core the currency the caller named");
}

// VK-HL-41: realizing a loss through the keeper asks the governance nothing.
rule hlVkRealizeForLossAsksTheGovernanceNothing(env e) {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.realizeForLoss(e);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "a realization runs without asking the governance");
}

// VK-HL-42: a yield update through the keeper asks the governance nothing.
rule hlVkMarkYieldAsksTheGovernanceNothing(env e) {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.markYield(e);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "a yield mark runs without asking the governance");
}

// VK-HL-43: enforcing a termination through the keeper asks the governance nothing.
rule hlVkEnforceTerminationAsksTheGovernanceNothing(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.enforceTermination(e, id);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "the termination rule runs without asking the governance");
}

// VK-HL-44: a Guarantor deposit through the keeper asks the governance nothing.
rule hlVkAddLiquidityAsksTheGovernanceNothing(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "a deposit runs without asking the governance");
}

// VK-HL-45: a Guarantor exit request through the keeper asks the governance nothing.
rule hlVkRequestRemoveLiquidityAsksTheGovernanceNothing(env e, bytes32 id, uint256 shares) {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.requestRemoveLiquidity(e, id, shares);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "an exit request runs without asking the governance");
}

// VK-HL-46: a Guarantor removal through the keeper asks the governance nothing.
rule hlVkRemoveLiquidityAsksTheGovernanceNothing(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "a removal runs without asking the governance");
}

// VK-HL-47: a book claim through the keeper asks the governance nothing.
rule hlVkClaimBookAsksTheGovernanceNothing(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.claimBook(e, id);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "a book claim runs without asking the governance");
}

// VK-HL-48: sweeping the stable pool through the keeper asks the governance nothing.
rule hlVkSweepssAMMAsksTheGovernanceNothing(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint questionsBefore = VK_GOVERNANCE_QUESTIONS();

    _VifiKeeper.sweepssAMM(e, id);

    mathint questionsAfter = VK_GOVERNANCE_QUESTIONS();

    assert(questionsAfter == questionsBefore, "a sweep runs without asking the governance");
}

// VK-HL-49: adding depth through the keeper returns the redemption tokens the protocol reports pooled.
rule hlVkAddDepthReturnsTheRedemptionTokensTheCorePooled(env e, bytes32 id, uint256 usdcFromHub,
    uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    uint256 rPooled;
    uint256 fPooled;
    rPooled, fPooled = _VifiKeeper.addDepth(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);

    mathint corePooledRAfter = ghostMvCvlDoorAnswerA[ADD_DEPTH_MV_CVL()];

    assert(to_mathint(rPooled) == corePooledRAfter,
        "a depth addition passes on the redemption tokens the core pooled");
}

// VK-HL-50: adding depth through the keeper returns the fiat tokens the protocol reports pooled.
rule hlVkAddDepthReturnsTheFiatTokensTheCorePooled(env e, bytes32 id, uint256 usdcFromHub, uint160 minSqrtPriceX96,
    uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    uint256 rPooled;
    uint256 fPooled;
    rPooled, fPooled = _VifiKeeper.addDepth(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);

    mathint corePooledFAfter = ghostMvCvlDoorAnswerB[ADD_DEPTH_MV_CVL()];

    assert(to_mathint(fPooled) == corePooledFAfter, "a depth addition passes on the fiat tokens the core pooled");
}

// VK-HL-51: removing depth through the keeper returns the redemption tokens the protocol reports exercised.
rule hlVkRemoveDepthReturnsTheRedemptionTokensTheCoreExercised(env e, bytes32 id, uint256 rOut) {
    setupVifiKeeper(e);

    uint256 rExercised;
    uint256 usdcToHub;
    rExercised, usdcToHub = _VifiKeeper.removeDepth(e, id, rOut);

    mathint coreExercisedAfter = ghostMvCvlDoorAnswerA[REMOVE_DEPTH_MV_CVL()];

    assert(to_mathint(rExercised) == coreExercisedAfter,
        "a depth removal passes on the redemption tokens the core exercised");
}

// VK-HL-52: removing depth through the keeper returns the dollars the protocol reports added to the hub.
rule hlVkRemoveDepthReturnsTheDollarsTheCoreAddedToTheHub(env e, bytes32 id, uint256 rOut) {
    setupVifiKeeper(e);

    uint256 rExercised;
    uint256 usdcToHub;
    rExercised, usdcToHub = _VifiKeeper.removeDepth(e, id, rOut);

    mathint coreToHubAfter = ghostMvCvlDoorAnswerB[REMOVE_DEPTH_MV_CVL()];

    assert(to_mathint(usdcToHub) == coreToHubAfter, "a depth removal passes on the dollars the core added to the hub");
}

// VK-HL-53: realizing a loss through the keeper returns the amount the protocol reports realized.
rule hlVkRealizeForLossReturnsTheAmountTheCoreRealized(env e) {
    setupVifiKeeper(e);

    uint256 realized;
    uint256 unmet;
    realized, unmet = _VifiKeeper.realizeForLoss(e);

    mathint coreRealizedAfter = ghostMvCvlDoorAnswerA[REALIZE_FOR_LOSS_MV_CVL()];

    assert(to_mathint(realized) == coreRealizedAfter,
        "a realization passes on the amount the core raised and wrote down");
}

// VK-HL-54: realizing a loss through the keeper returns the uncovered loss the protocol reports.
rule hlVkRealizeForLossReturnsTheLossTheCoreLeftUnmet(env e) {
    setupVifiKeeper(e);

    uint256 realized;
    uint256 unmet;
    realized, unmet = _VifiKeeper.realizeForLoss(e);

    mathint coreUnmetAfter = ghostMvCvlDoorAnswerB[REALIZE_FOR_LOSS_MV_CVL()];

    assert(to_mathint(unmet) == coreUnmetAfter, "a realization passes on the loss the core left unmet");
}

// VK-HL-55: a yield update through the keeper returns the gain the protocol reports recognized.
rule hlVkMarkYieldReturnsTheGainTheCoreRecognized(env e) {
    setupVifiKeeper(e);

    uint256 y = _VifiKeeper.markYield(e);

    mathint coreGainAfter = ghostMvCvlDoorAnswerA[MARK_YIELD_MV_CVL()];

    assert(to_mathint(y) == coreGainAfter, "a yield mark passes on the gain the core recognized");
}

// VK-HL-56: declaring a termination through the keeper returns the Vault's share the protocol reports paid.
rule hlVkDeclareTerminationReturnsTheVaultsShareTheCorePaid(env e, bytes32 id) {
    setupVifiKeeper(e);

    uint256 vaultTake = _VifiKeeper.declareTermination(e, id);

    mathint coreVaultTakeAfter = ghostMvCvlDoorAnswerA[DECLARE_TERMINATION_MV_CVL()];

    assert(to_mathint(vaultTake) == coreVaultTakeAfter,
        "a declared termination passes on the Vault's share the core paid");
}

// VK-HL-57: enforcing a termination through the keeper returns the outcome the protocol reports for the rule.
rule hlVkEnforceTerminationReturnsTheOutcomeTheCoreReached(env e, bytes32 id) {
    setupVifiKeeper(e);

    DataTypes.ThetaOutcome outcome;
    uint256 vaultTake;
    outcome, vaultTake = _VifiKeeper.enforceTermination(e, id);

    DataTypes.ThetaOutcome coreOutcomeAfter = ghostMvCvlDoorAnswerOutcome;

    assert(outcome == coreOutcomeAfter, "an enforced termination passes on the outcome the core reached");
}

// VK-HL-58: enforcing a termination through the keeper returns the Vault's share the protocol reports paid.
rule hlVkEnforceTerminationReturnsTheVaultsShareTheCorePaid(env e, bytes32 id) {
    setupVifiKeeper(e);

    DataTypes.ThetaOutcome outcome;
    uint256 vaultTake;
    outcome, vaultTake = _VifiKeeper.enforceTermination(e, id);

    mathint coreVaultTakeAfter = ghostMvCvlDoorAnswerA[ENFORCE_TERMINATION_MV_CVL()];

    assert(to_mathint(vaultTake) == coreVaultTakeAfter,
        "an enforced termination passes on the Vault's share the core paid");
}

// VK-HL-59: a Guarantor deposit through the keeper returns the shares the protocol reports minted.
rule hlVkAddLiquidityReturnsTheSharesTheCoreMinted(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);

    uint256 shares = _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    mathint coreSharesAfter = ghostMvCvlDoorAnswerA[ADD_LIQUIDITY_MV_CVL()];

    assert(to_mathint(shares) == coreSharesAfter, "a deposit passes on the shares the core minted");
}

// VK-HL-60: a Guarantor exit request through the keeper returns the protocol's reported first payout time.
rule hlVkRequestRemoveLiquidityReturnsTheTimeTheCorePays(env e, bytes32 id, uint256 shares) {
    setupVifiKeeper(e);

    uint256 unlockAt = _VifiKeeper.requestRemoveLiquidity(e, id, shares);

    mathint coreUnlockAtAfter = ghostMvCvlDoorAnswerA[REQUEST_REMOVE_LIQUIDITY_MV_CVL()];

    assert(to_mathint(unlockAt) == coreUnlockAtAfter, "an exit request passes on the time the core pays the shares");
}

// VK-HL-61: a Guarantor removal through the keeper returns the FT the protocol reports paid.
rule hlVkRemoveLiquidityReturnsTheFtTheCorePaid(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    mathint coreFtOutAfter = ghostMvCvlDoorAnswerA[REMOVE_LIQUIDITY_MV_CVL()];

    assert(to_mathint(ftOut) == coreFtOutAfter, "a removal passes on the FT the core paid");
}

// VK-HL-62: a Guarantor removal through the keeper returns the rwaFiat the protocol reports paid.
rule hlVkRemoveLiquidityReturnsTheRwaFiatTheCorePaid(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    mathint coreFiatOutAfter = ghostMvCvlDoorAnswerB[REMOVE_LIQUIDITY_MV_CVL()];

    assert(to_mathint(fiatOut) == coreFiatOutAfter, "a removal passes on the counter leg the core paid");
}

// VK-HL-63: a book claim through the keeper returns the FT the protocol reports paid.
rule hlVkClaimBookReturnsTheFtTheCorePaid(env e, bytes32 id) {
    setupVifiKeeper(e);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.claimBook(e, id);

    mathint coreFtOutAfter = ghostMvCvlDoorAnswerA[CLAIM_BOOK_MV_CVL()];

    assert(to_mathint(ftOut) == coreFtOutAfter, "a book claim passes on the FT the core paid");
}

// VK-HL-64: a book claim through the keeper returns the rwaFiat the protocol reports paid.
rule hlVkClaimBookReturnsTheRwaFiatTheCorePaid(env e, bytes32 id) {
    setupVifiKeeper(e);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.claimBook(e, id);

    mathint coreFiatOutAfter = ghostMvCvlDoorAnswerB[CLAIM_BOOK_MV_CVL()];

    assert(to_mathint(fiatOut) == coreFiatOutAfter, "a book claim passes on the counter leg the core paid");
}

// VK-HL-65: sweeping the stable pool via the keeper returns the FT the protocol reports it parked.
rule hlVkSweepssAMMReturnsTheFtTheCoreCreditedToTheParkedBook(env e, bytes32 id) {
    setupVifiKeeper(e);

    uint256 ftToZF;
    uint256 fiatToIssuer;
    ftToZF, fiatToIssuer = _VifiKeeper.sweepssAMM(e, id);

    mathint coreFtToZFAfter = ghostMvCvlDoorAnswerA[SWEEP_SSAMM_MV_CVL()];

    assert(to_mathint(ftToZF) == coreFtToZFAfter, "a sweep passes on the FT the core credited to the parked book");
}

// VK-HL-66: sweeping the stable pool via the keeper returns the rwaFiat reported paid to the Issuer.
rule hlVkSweepssAMMReturnsTheRwaFiatTheCorePaidTheIssuer(env e, bytes32 id) {
    setupVifiKeeper(e);

    uint256 ftToZF;
    uint256 fiatToIssuer;
    ftToZF, fiatToIssuer = _VifiKeeper.sweepssAMM(e, id);

    mathint coreToIssuerAfter = ghostMvCvlDoorAnswerB[SWEEP_SSAMM_MV_CVL()];

    assert(to_mathint(fiatToIssuer) == coreToIssuerAfter, "a sweep passes on the counter leg the core paid the Issuer");
}

// --- reachability ---

// VK-RC-01: a caller the governance admits can add a currency's depth through the keeper.
rule rcVkAnAdmittedCallerCanAddDepthThroughTheKeeper(env e, bytes32 id, uint256 usdcFromHub, uint160 minSqrtPriceX96,
    uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()];

    _VifiKeeper.addDepth(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);

    satisfy(ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()] == callsBefore + 1,
        "an admitted caller adds depth at the core through the keeper");
}

// VK-RC-02: a caller the governance admits to removeDepth can remove a currency's depth through the keeper.
rule rcVkAnAdmittedCallerCanRemoveDepthThroughTheKeeper(env e, bytes32 id, uint256 rOut) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()];

    _VifiKeeper.removeDepth(e, id, rOut);

    satisfy(ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()] == callsBefore + 1,
        "an admitted caller removes depth at the core through the keeper");
}

// VK-RC-03: through the keeper, a Curator can declare a currency's termination.
rule rcVkACuratorCanDeclareATerminationThroughTheKeeper(env e, bytes32 id) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()];

    _VifiKeeper.declareTermination(e, id);

    satisfy(ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()] == callsBefore + 1,
        "a Curator declares a termination at the core through the keeper");
}

// VK-RC-04: through the keeper, a caller with no keeper role can realize a loss.
rule rcVkACallerWithNoKeeperRoleCanRealizeForLoss(env e) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REALIZE_FOR_LOSS_MV_CVL()];

    _VifiKeeper.realizeForLoss(e);

    satisfy(ghostMvCvlDoorCalls[REALIZE_FOR_LOSS_MV_CVL()] == callsBefore + 1,
        "a caller with no keeper role realizes a loss through the keeper");
}

// VK-RC-05: through the keeper, a caller with no keeper role can update the yield.
rule rcVkACallerWithNoKeeperRoleCanMarkTheYield(env e) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[MARK_YIELD_MV_CVL()];

    _VifiKeeper.markYield(e);

    satisfy(ghostMvCvlDoorCalls[MARK_YIELD_MV_CVL()] == callsBefore + 1,
        "a caller with no keeper role marks the yield through the keeper");
}

// VK-RC-06: a caller with no keeper role can enforce a currency's termination rule through the keeper.
rule rcVkACallerWithNoKeeperRoleCanEnforceTheTerminationRule(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[ENFORCE_TERMINATION_MV_CVL()];

    _VifiKeeper.enforceTermination(e, id);

    satisfy(ghostMvCvlDoorCalls[ENFORCE_TERMINATION_MV_CVL()] == callsBefore + 1,
        "a caller with no keeper role enforces the termination rule");
}

// VK-RC-07: through the keeper, a Guarantor with no keeper role can deposit liquidity.
rule rcVkAGuarantorWithNoKeeperRoleCanAddLiquidity(env e, bytes32 id, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupVifiKeeper(e);
    setupVifiKeeperCurrencyLegs(id);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()];

    _VifiKeeper.addLiquidity(e, id, ftAmount, fiatAmount, minShares);

    satisfy(ghostMvCvlDoorCalls[ADD_LIQUIDITY_MV_CVL()] == callsBefore + 1,
        "a Guarantor with no keeper role deposits through the keeper");
}

// VK-RC-08: through the keeper, a Guarantor with no keeper role can start an exit.
rule rcVkAGuarantorWithNoKeeperRoleCanRequestAnExit(env e, bytes32 id, uint256 shares) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REQUEST_REMOVE_LIQUIDITY_MV_CVL()];

    _VifiKeeper.requestRemoveLiquidity(e, id, shares);

    satisfy(ghostMvCvlDoorCalls[REQUEST_REMOVE_LIQUIDITY_MV_CVL()] == callsBefore + 1,
        "a Guarantor with no keeper role starts an exit through the keeper");
}

// VK-RC-09: the keeper lets a Guarantor that holds no keeper role remove its pending liquidity.
rule rcVkAGuarantorWithNoKeeperRoleCanRemoveLiquidity(env e, bytes32 id, uint256 minFt, uint256 minFiat) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[REMOVE_LIQUIDITY_MV_CVL()];

    _VifiKeeper.removeLiquidity(e, id, minFt, minFiat);

    satisfy(ghostMvCvlDoorCalls[REMOVE_LIQUIDITY_MV_CVL()] == callsBefore + 1,
        "a Guarantor with no keeper role removes liquidity through the keeper");
}

// VK-RC-10: a terminated book's payout can be claimed through the keeper without a keeper role.
rule rcVkAGuarantorWithNoKeeperRoleCanClaimTheBook(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[CLAIM_BOOK_MV_CVL()];

    _VifiKeeper.claimBook(e, id);

    satisfy(ghostMvCvlDoorCalls[CLAIM_BOOK_MV_CVL()] == callsBefore + 1,
        "a Guarantor with no keeper role claims a terminated book");
}

// VK-RC-11: through the keeper, a caller with no keeper role can sweep a currency's stable pool.
rule rcVkACallerWithNoKeeperRoleCanSweepTheSsamm(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint callsBefore = ghostMvCvlDoorCalls[SWEEP_SSAMM_MV_CVL()];

    _VifiKeeper.sweepssAMM(e, id);

    satisfy(ghostMvCvlDoorCalls[SWEEP_SSAMM_MV_CVL()] == callsBefore + 1,
        "a caller with no keeper role sweeps the ssAMM through the keeper");
}

// VK-RC-12: the PoolManager can call the keeper back with a yield update, reaching the protocol.
rule rcVkThePoolManagerCanCallTheKeeperBack(env e, env eCall) {
    setupVifiKeeper(e);
    require(eCall.msg.sender == _UnlockRelay, "SCOPE: the PoolManager calls the keeper back");

    bytes data = _VifiKeeperPayloadEncoder.encodeMarkYield(e);
    mathint callsBefore = ghostMvCvlDoorCalls[MARK_YIELD_MV_CVL()];

    _VifiKeeper.unlockCallback(eCall, data);

    satisfy(ghostMvCvlDoorCalls[MARK_YIELD_MV_CVL()] == callsBefore + 1,
        "the PoolManager's call back runs the payload the keeper encoded");
}

// VK-RC-13: a caller the governance admits to writeDown can write down a venue through the keeper.
rule rcVkAnAdmittedCallerCanWriteDownAVenueThroughTheKeeper(env e, address venue, uint256 w, bytes32 evidence) {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[WRITE_DOWN_VK_CVL()];

    _VifiKeeper.writeDown(e, venue, w, evidence);

    satisfy(ghostMvCvlDoorCalls[WRITE_DOWN_VK_CVL()] == callsBefore + 1,
        "an admitted caller writes a venue down at the core through the keeper");
}

// VK-RC-14: through the keeper, a Guarantor with no keeper role can claim a held exit leg.
rule rcVkAGuarantorWithNoKeeperRoleCanClaimAHeldLeg(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireCallerWithNoKeeperRole(e);

    mathint claimsBefore = ghostVkEscrowClaims;

    _VifiKeeper.claimEscrow(e, id);

    satisfy(ghostVkEscrowClaims == claimsBefore + 1,
        "a Guarantor with no keeper role claims a held leg at the hook");
}

// --- reverts ---

// VK-RV-01: the keeper refuses to add depth for a caller the governance does not admit now.
rule rvVkAddDepthRefusesACallerTheGovernanceDoesNotAdmit(env e, bytes32 id, uint256 usdcFromHub,
    uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96) {
    setupVifiKeeper(e);

    bool notAdmitted = !vkGovernanceAllows(e.msg.sender, VK_ADD_DEPTH_PERMISSION());

    _VifiKeeper.addDepth@withrevert(e, id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96);
    bool reverted = lastReverted;

    assert(notAdmitted => reverted, "depth is added only for a caller the governance admits");
}

// VK-RV-02: the keeper refuses to remove depth for a caller the governance does not admit now.
rule rvVkRemoveDepthRefusesACallerTheGovernanceDoesNotAdmit(env e, bytes32 id, uint256 rOut) {
    setupVifiKeeper(e);

    bool notAdmitted = !vkGovernanceAllows(e.msg.sender, VK_REMOVE_DEPTH_PERMISSION());

    _VifiKeeper.removeDepth@withrevert(e, id, rOut);
    bool reverted = lastReverted;

    assert(notAdmitted => reverted, "depth is removed only for a caller the governance admits");
}

// VK-RV-03: the keeper refuses to declare a termination for a caller who is no Curator.
rule rvVkDeclareTerminationRefusesACallerWhoIsNoCurator(env e, bytes32 id) {
    setupVifiKeeper(e);

    bool notCurator = !ghostVifiGovernanceIsCurator[e.msg.sender];

    _VifiKeeper.declareTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(notCurator => reverted, "a termination is declared only by a Curator");
}

// VK-RV-04: the keeper's unlock callback refuses every caller other than the PoolManager, whatever the payload.
rule rvVkUnlockCallbackRefusesEveryCallerButThePoolManager(env e, env eCall, bytes data) {
    setupVifiKeeper(e);

    bool callerNotPoolManager = eCall.msg.sender != _UnlockRelay;

    _VifiKeeper.unlockCallback@withrevert(eCall, data);
    bool reverted = lastReverted;

    assert(callerNotPoolManager => reverted, "only the PoolManager calls the keeper back");
}

// --- access_control ---

// VK-AC-01: the keeper adds protocol depth only for an admitted caller.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: acVkOnlyAnAdmittedCallerReachesTheCoresAddDepthOnAShortCreateCurrency
rule acVkOnlyAnAdmittedCallerReachesTheCoresAddDepth(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    bool admitted = vkGovernanceAllows(e.msg.sender, VK_ADD_DEPTH_PERMISSION());
    mathint callsBefore = ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()];

    f(e, args);

    mathint callsAfter = ghostMvCvlDoorCalls[ADD_DEPTH_MV_CVL()];

    assert(callsAfter != callsBefore => admitted, "only a caller admitted to addDepth adds depth at the core");
}

// VK-AC-02: the keeper removes protocol depth only for an admitted caller.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: acVkOnlyAnAdmittedCallerReachesTheCoresRemoveDepthOnAShortCreateCurrency
rule acVkOnlyAnAdmittedCallerReachesTheCoresRemoveDepth(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    bool admitted = vkGovernanceAllows(e.msg.sender, VK_REMOVE_DEPTH_PERMISSION());
    mathint callsBefore = ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()];

    f(e, args);

    mathint callsAfter = ghostMvCvlDoorCalls[REMOVE_DEPTH_MV_CVL()];

    assert(callsAfter != callsBefore => admitted, "only a caller admitted to removeDepth removes depth at the core");
}

// VK-AC-03: a termination is declared at the protocol through the keeper only for a Curator.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: acVkOnlyACuratorReachesTheCoresTerminationDeclarationOnAShortCreateCurrency
rule acVkOnlyACuratorReachesTheCoresTerminationDeclaration(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    bool curator = ghostVifiGovernanceIsCurator[e.msg.sender];
    mathint callsBefore = ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()];

    f(e, args);

    mathint callsAfter = ghostMvCvlDoorCalls[DECLARE_TERMINATION_MV_CVL()];

    assert(callsAfter != callsBefore => curator, "only a Curator declares a termination at the core");
}

// VK-AC-04: a Guarantor exit reaches the protocol through the keeper only on its own owner's call.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: acVkAGuarantorExitReachesTheCoreOnlyForItsCallerOnAShortCreateCurrency
rule acVkAGuarantorExitReachesTheCoreOnlyForItsCaller(env e, method f, calldataarg args, mathint door)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    mathint callsBefore = ghostMvCvlDoorCalls[door];

    f(e, args);

    mathint callsAfter = ghostMvCvlDoorCalls[door];
    address owner = ghostMvCvlLastOwner;

    assert(VK_GUARANTOR_EXIT_DOOR(door) && callsAfter != callsBefore => owner == e.msg.sender,
        "a Guarantor's exit is started or paid only by that Guarantor");
}

// VK-AC-05: the keeper spends an allowance only on a call of the account that granted it.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: acVkOnlyTheOwnerSpendsItsAllowanceToTheKeeperOnAShortCreateCurrency
rule acVkOnlyTheOwnerSpendsItsAllowanceToTheKeeper(env e, method f, calldataarg args, address token,
    address owner)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    mathint allowanceBefore = ghostERC20Allowances256[token][owner][_VifiKeeper];

    f(e, args);

    mathint allowanceAfter = ghostERC20Allowances256[token][owner][_VifiKeeper];

    assert(allowanceAfter < allowanceBefore => e.msg.sender == owner,
        "the keeper spends an allowance only on its owner's own call");
}

// VK-AC-09: the keeper writes a venue down at the protocol only for an admitted caller.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: acVkOnlyAnAdmittedCallerReachesTheCoresWriteDownOnAShortCreateCurrency
rule acVkOnlyAnAdmittedCallerReachesTheCoresWriteDown(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    bool admitted = vkGovernanceAllows(e.msg.sender, VK_WRITE_DOWN_PERMISSION());
    mathint callsBefore = ghostMvCvlDoorCalls[WRITE_DOWN_VK_CVL()];

    f(e, args);

    mathint callsAfter = ghostMvCvlDoorCalls[WRITE_DOWN_VK_CVL()];

    assert(callsAfter != callsBefore => admitted, "only an admitted caller writes a venue down at the core");
}

// VK-AC-10: the keeper claims a held exit leg only on its owner's call.
// NOTE: createCurrency at its pins and the rest here, a join not prover-checked.
// PROVED: acVkAHeldLegIsClaimedOnlyForItsCallerOnAShortCreateCurrency
rule acVkAHeldLegIsClaimedOnlyForItsCaller(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VK(f) } {
    setupVifiKeeper(e);

    mathint claimsBefore = ghostVkEscrowClaims;

    f(e, args);

    mathint claimsAfter = ghostVkEscrowClaims;
    address owner = ghostVkEscrowClaimOwner;

    assert(claimsAfter != claimsBefore => owner == e.msg.sender, "a held leg is claimed only by its own Guarantor");
}
