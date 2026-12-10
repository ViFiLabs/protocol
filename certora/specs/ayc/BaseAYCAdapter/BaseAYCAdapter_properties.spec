// Every AYC adapter's cost basis, capped valuation and USDC moves; only the core moves money. Own file: each adapter's file imports it.

import "setup/BaseAYCAdapter_properties_definitions.spec";

// --- variable_transitions ---

// AY-VT-01: only a deposit raises the adapter's cost basis.
rule vtAyBasisRisesOnlyThroughDeposit(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_AY(f) } {
    setupBaseAYCAdapterInstance(e);

    mathint basisBefore = ghostAyPrincipal256;

    f(e, args);

    assert(ghostAyPrincipal256 > basisBefore => f.selector == sig:deposit(uint256).selector,
        "no entry but deposit adds to the venue's basis");
}

// AY-VT-02: only a withdrawal lowers the adapter's cost basis.
rule vtAyBasisFallsOnlyThroughWithdrawExact(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_AY(f) } {
    setupBaseAYCAdapterInstance(e);

    mathint basisBefore = ghostAyPrincipal256;

    f(e, args);

    assert(ghostAyPrincipal256 < basisBefore => f.selector == sig:withdrawExact(uint256, address).selector,
        "no entry but withdrawExact cuts the venue's basis");
}

// --- high_level ---

// AY-HL-01: the adapter never values its position above its cost basis plus the gain its admission allows.
rule hlAyValuationNeverExceedsTheGainCeiling(env e) {
    setupBaseAYCAdapterValidState(e);

    mathint ceiling = AY_GAIN_CEILING();

    uint256 value = currentContract.valuationInUSDC(e);

    assert(to_mathint(value) <= ceiling, "the venue is valued at no more than its basis plus the gain allowed");
}

// AY-HL-02: a deposit leaves the adapter holding exactly the USDC it held before.
rule hlAyDepositLeavesTheAdaptersUsdcUnchanged(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = currentContract.usdc();
    mathint heldBefore = ghostERC20Balances128[usdc][currentContract];

    currentContract.deposit(e, usdcIn);

    assert(ghostERC20Balances128[usdc][currentContract] == heldBefore, "the adapter keeps none of a deposit's USDC");
}

// AY-HL-03: a withdrawal paid to another account leaves the adapter's USDC unchanged.
rule hlAyWithdrawalLeavesTheAdaptersUsdcUnchanged(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    address usdc = currentContract.usdc();
    mathint heldBefore = ghostERC20Balances128[usdc][currentContract];

    currentContract.withdrawExact(e, usdcOut, to);

    assert(to != currentContract => ghostERC20Balances128[usdc][currentContract] == heldBefore,
        "a withdrawal paid elsewhere does not move the adapter's USDC");
}

// --- unit_tests ---

// AY-UT-01: a deposit raises the adapter's cost basis by exactly the amount deposited.
rule utAyDepositRaisesTheBasisByItsAmount(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    mathint basisBefore = ghostAyPrincipal256;

    currentContract.deposit(e, usdcIn);

    assert(ghostAyPrincipal256 == basisBefore + usdcIn, "a deposit adds exactly its amount to the venue's basis");
}

// AY-UT-02: a withdrawal scales the cost basis by the share of the capped valuation it leaves.
rule utAyWithdrawalCutsTheBasisToTheShareOfValueLeft(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    mathint basisBefore = ghostAyPrincipal256;
    mathint valueBefore = currentContract.valuationInUSDC(e);
    mathint basisExpected = usdcOut == 0 ? basisBefore
        : (usdcOut >= valueBefore ? 0 : basisBefore * (valueBefore - usdcOut) / valueBefore);

    currentContract.withdrawExact(e, usdcOut, to);

    assert(ghostAyPrincipal256 == basisExpected, "a withdrawal keeps the basis share of the value left, rounded down");
}

// AY-UT-03: a deposit pulls exactly the amount deposited from the protocol.
rule utAyDepositPullsExactlyItsAmountFromTheCore(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = currentContract.usdc();
    address core = currentContract.metaVifi();
    mathint coreBefore = ghostERC20Balances128[usdc][core];

    currentContract.deposit(e, usdcIn);

    assert(ghostERC20Balances128[usdc][core] == coreBefore - usdcIn,
        "a deposit takes exactly its amount from the core");
}

// AY-UT-04: a deposit moves exactly its amount to the venue's USDC holder.
rule utAyDepositMovesItsAmountIntoTheVenue(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = currentContract.usdc();
    address holder = ayVenueUsdcHolder();
    mathint holderBefore = ghostERC20Balances128[usdc][holder];

    currentContract.deposit(e, usdcIn);

    assert(ghostERC20Balances128[usdc][holder] == holderBefore + usdcIn, "a deposit lands whole in the venue");
}

// AY-UT-05: a withdrawal delivers exactly the amount asked to the receiver it names.
rule utAyWithdrawalDeliversExactlyItsAmountToTheReceiver(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    address usdc = currentContract.usdc();
    mathint receiverBefore = ghostERC20Balances128[usdc][to];

    currentContract.withdrawExact(e, usdcOut, to);

    assert(ghostERC20Balances128[usdc][to] == receiverBefore + usdcOut, "the receiver gets exactly what was asked");
}

// AY-UT-06: a withdrawal reports as consumed the fall in capped valuation, or zero for a zero withdrawal.
rule utAyWithdrawalReportsTheFallOfItsValuationAsConsumed(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    mathint valueBefore = currentContract.valuationInUSDC(e);

    uint256 consumed = currentContract.withdrawExact(e, usdcOut, to);

    mathint valueAfter = currentContract.valuationInUSDC(e);
    mathint fall = valueBefore > valueAfter ? valueBefore - valueAfter : 0;
    assert(to_mathint(consumed) == (usdcOut == 0 ? 0 : fall), "the venue reports the value its payment used up");
}

// AY-UT-07: a deposit moves the USDC of no account but the protocol and the venue's USDC holder.
rule utAyDepositMovesNoOtherAccountsUsdc(env e, uint256 usdcIn, address account) {
    setupBaseAYCAdapterValidState(e);

    address usdc = currentContract.usdc();
    address core = currentContract.metaVifi();
    address holder = ayVenueUsdcHolder();
    mathint accountBefore = ghostERC20Balances128[usdc][account];

    currentContract.deposit(e, usdcIn);

    assert(account != core && account != holder => ghostERC20Balances128[usdc][account] == accountBefore,
        "a deposit moves no third party's USDC");
}

// AY-UT-08: a withdrawal moves the USDC of no account but the receiver and the venue's USDC holder.
rule utAyWithdrawalMovesNoOtherAccountsUsdc(env e, uint256 usdcOut, address to, address account) {
    setupBaseAYCAdapterValidState(e);

    address usdc = currentContract.usdc();
    address holder = ayVenueUsdcHolder();
    mathint accountBefore = ghostERC20Balances128[usdc][account];

    currentContract.withdrawExact(e, usdcOut, to);

    assert(account != to && account != holder => ghostERC20Balances128[usdc][account] == accountBefore,
        "a withdrawal moves no third party's USDC");
}

// AY-UT-09: the adapter reports that it settles every withdrawal in the calling transaction.
rule utAyVenueReportsItSettlesSynchronously(env e) {
    setupBaseAYCAdapterValidState(e);

    bool synchronous = currentContract.isSynchronous(e);

    assert(synchronous, "the venue says it pays in the same transaction");
}

// --- reachability ---

// AY-RC-01: the protocol can deposit into the adapter and raise its cost basis.
rule rcAyTheCoreCanDepositIntoTheVenue(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    mathint basisBefore = ghostAyPrincipal256;

    currentContract.deposit(e, usdcIn);

    satisfy(ghostAyPrincipal256 > basisBefore, "the core adds to the venue's basis");
}

// AY-RC-02: the protocol can withdraw part of the position and keep part of its cost basis.
rule rcAyTheCoreCanWithdrawPartOfThePosition(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    mathint basisBefore = ghostAyPrincipal256;

    currentContract.withdrawExact(e, usdcOut, to);

    satisfy(ghostAyPrincipal256 != 0 && ghostAyPrincipal256 < basisBefore, "the core takes part of the position");
}

// AY-RC-03: the protocol can clear a nonzero cost basis with a withdrawal.
rule rcAyTheCoreCanEmptyThePosition(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    require(ghostAyPrincipal256 != 0, "SCOPE: a venue holding a basis");

    currentContract.withdrawExact(e, usdcOut, to);

    satisfy(ghostAyPrincipal256 == 0, "the core takes the whole position");
}

// AY-RC-04: the protocol can withdraw from a position valued at its full gain ceiling.
rule rcAyTheCoreCanWithdrawFromAVenueValuedAtItsGainCeiling(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    require(ghostAyPrincipal256 != 0, "SCOPE: a venue holding a basis");
    require(to_mathint(currentContract.valuationInUSDC(e)) == AY_GAIN_CEILING(),
        "SCOPE: a venue that earned up to the gain ceiling or past it");
    mathint basisBefore = ghostAyPrincipal256;

    currentContract.withdrawExact(e, usdcOut, to);

    satisfy(ghostAyPrincipal256 < basisBefore, "a venue valued at its ceiling still pays the core");
}

// --- reverts ---

// AY-RV-01: the adapter refuses a nonzero withdrawal paid to the venue's USDC holder.
rule rvAyWithdrawExactRefusesAPaymentToTheVenuesOwnHolder(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    bool paysSomething = usdcOut != 0;
    bool toTheHolder = to == ayVenueUsdcHolder();

    currentContract.withdrawExact@withrevert(e, usdcOut, to);
    bool reverted = lastReverted;

    assert(paysSomething && toTheHolder => reverted, "a payment the receiver never sees is refused");
}

// --- access_control ---

// AY-AC-01: no caller but the protocol completes any of the adapter's money-moving functions.
rule acAyNoCallerButTheCoreGetsThroughADoor(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_AY(f) } {
    setupBaseAYCAdapterInstance(e);

    bool callerNotCore = e.msg.sender != currentContract.metaVifi();

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "only the core moves the venue's money");
}
