// What Guarantor deposits, exits, payouts, rent claims, swaps and sweeps through the core do to the hook. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// --- high_level ---

// MS-HL-01: a deposit adds exactly its reported shares to the active supply, plus the locked minimum when empty.
rule hlMsDepositRaisesTheHookSupplyByTheSharesTheCoreReports(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint supplyBefore = ghostSsTotalShares256;
    mathint lockedRow = supplyBefore == 0 ? MINIMUM_LIQUIDITY_SS_CVL() : 0;

    uint256 shares = _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);
    mathint supplyAfter = ghostSsTotalShares256;

    assert(supplyAfter - supplyBefore == shares + lockedRow,
        "the pool's supply grows by the shares the owner is told it got, and the first locked row");
}

// MS-HL-02: a deposit through the protocol moves no other holder's active shares.
rule hlMsDepositMovesNoOtherHoldersActiveShares(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares, address other)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(other != owner && other != 0, "SCOPE: another Guarantor; MS-HL-01 holds the owner's and the locked row");

    mathint heldBefore = ghostSsShares256[other];

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);
    mathint heldAfter = ghostSsShares256[other];

    assert(heldAfter == heldBefore, "a deposit credits only the owner the core was called for");
}

// MS-HL-03: a deposit takes from the protocol exactly the FT amount it names.
rule hlMsDepositTakesFromTheCoreExactlyTheFtItNames(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    address ft = ghostMvOneCurrencyFt;
    mathint heldBefore = ghostERC20Balances128[ft][_MetaVifi];

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);
    mathint heldAfter = ghostERC20Balances128[ft][_MetaVifi];

    assert(heldBefore - heldAfter == to_mathint(ftAmount), "the hook takes from the core exactly the FT deposited");
}

// MS-HL-04: a deposit takes from the protocol exactly the rwaFiat amount it names.
rule hlMsDepositTakesFromTheCoreExactlyTheFiatItNames(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    mathint heldBefore = ghostERC20Balances128[rwaFiat][_MetaVifi];

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);
    mathint heldAfter = ghostERC20Balances128[rwaFiat][_MetaVifi];

    assert(heldBefore - heldAfter == to_mathint(fiatAmount),
        "the hook takes from the core exactly the rwaFiat deposited");
}

// MS-HL-05: a withdrawal request through the protocol moves no other holder's shares.
rule hlMsWithdrawalRequestMovesNoOtherHoldersShares(env e, bytes32 id, address owner, uint256 shares,
    address other)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(other != owner, "SCOPE: a holder other than the owner whose request the step makes");

    mathint activeBefore = ghostSsShares256[other];
    mathint pendingBefore = ghostSsPendingShares256[other];

    _MetaVifi.requestRemoveLiquidity(e, id, owner, shares);
    mathint activeAfter = ghostSsShares256[other];
    mathint pendingAfter = ghostSsPendingShares256[other];

    assert(activeAfter == activeBefore && pendingAfter == pendingBefore,
        "a withdrawal request moves only the shares of the owner the core was called for");
}

// MS-HL-06: a payout through the protocol reports as FT exactly the FT its owner receives.
rule hlMsPayoutReportsAsFtTheFtTheOwnerReceives(env e, bytes32 id, address owner, uint256 minFt, uint256 minFiat) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(owner != _MetaVifi.poolManager(),
        "SCOPE: the payee is not the PoolManager, whose balance a take to itself leaves unmoved");

    address ft = ghostMvOneCurrencyFt;
    mathint receivedBefore = ghostERC20Balances128[ft][owner];

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.removeLiquidity(e, id, owner, minFt, minFiat);
    mathint receivedAfter = ghostERC20Balances128[ft][owner];

    assert(receivedAfter - receivedBefore == to_mathint(ftOut), "the FT the core reports is the FT the owner gets");
}

// MS-HL-07: a payout through the protocol reports as rwaFiat exactly the rwaFiat its owner receives.
rule hlMsPayoutReportsAsFiatTheFiatTheOwnerReceives(env e, bytes32 id, address owner, uint256 minFt,
    uint256 minFiat)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(owner != _MetaVifi.poolManager(),
        "SCOPE: the payee is not the PoolManager, whose balance a take to itself leaves unmoved");

    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    mathint receivedBefore = ghostERC20Balances128[rwaFiat][owner];

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.removeLiquidity(e, id, owner, minFt, minFiat);
    mathint receivedAfter = ghostERC20Balances128[rwaFiat][owner];

    assert(receivedAfter - receivedBefore == to_mathint(fiatOut),
        "the rwaFiat the core reports is the rwaFiat the owner gets");
}

// MS-HL-08: a payout through the protocol moves no other holder's pending shares.
rule hlMsPayoutMovesNoOtherHoldersPendingShares(env e, bytes32 id, address owner, uint256 minFt, uint256 minFiat,
    address other)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(other != owner, "SCOPE: another holder; MS-HL-06 / 07 hold the owner's payout");

    mathint pendingBefore = ghostSsPendingShares256[other];

    _MetaVifi.removeLiquidity(e, id, owner, minFt, minFiat);
    mathint pendingAfter = ghostSsPendingShares256[other];

    assert(pendingAfter == pendingBefore, "a payout retires only the pending shares of the owner it pays");
}

// MS-HL-09: a book closure through the protocol reports as FT exactly the FT its owner receives.
rule hlMsBookClosureReportsAsFtTheFtTheOwnerReceives(env e, bytes32 id, address owner) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(owner != _MetaVifi.poolManager(),
        "SCOPE: the payee is not the PoolManager, whose balance a take to itself leaves unmoved");

    address ft = ghostMvOneCurrencyFt;
    mathint receivedBefore = ghostERC20Balances128[ft][owner];

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.claimBook(e, id, owner);
    mathint receivedAfter = ghostERC20Balances128[ft][owner];

    assert(receivedAfter - receivedBefore == to_mathint(ftOut), "the FT the core reports is the FT the owner gets");
}

// MS-HL-10: a book closure through the protocol reports as rwaFiat exactly the rwaFiat its owner receives.
rule hlMsBookClosureReportsAsFiatTheFiatTheOwnerReceives(env e, bytes32 id, address owner) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(owner != _MetaVifi.poolManager(),
        "SCOPE: the payee is not the PoolManager, whose balance a take to itself leaves unmoved");

    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    mathint receivedBefore = ghostERC20Balances128[rwaFiat][owner];

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.claimBook(e, id, owner);
    mathint receivedAfter = ghostERC20Balances128[rwaFiat][owner];

    assert(receivedAfter - receivedBefore == to_mathint(fiatOut),
        "the rwaFiat the core reports is the rwaFiat the owner gets");
}

// MS-HL-11: a book closure through the protocol moves no other holder's shares, active or pending.
rule hlMsBookClosureMovesNoOtherHoldersShares(env e, bytes32 id, address owner, address other) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(other != owner, "SCOPE: another holder; MS-HL-09 / 10 hold the owner's closure");

    mathint activeBefore = ghostSsShares256[other];
    mathint pendingBefore = ghostSsPendingShares256[other];

    _MetaVifi.claimBook(e, id, owner);
    mathint activeAfter = ghostSsShares256[other];
    mathint pendingAfter = ghostSsPendingShares256[other];

    assert(activeAfter == activeBefore && pendingAfter == pendingBefore,
        "a book closure retires only the shares of the owner the core was called for");
}

// MS-HL-12: a sweep books into the protocol's parked FT exactly the FT the protocol receives.
rule hlMsSweepBooksIntoTheParkedFtExactlyTheFtTheCoreReceives(env e, bytes32 id) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    address ft = ghostMvOneCurrencyFt;
    mathint parkedBefore = ghostMvOneCurrencyZF256;
    mathint heldBefore = ghostERC20Balances128[ft][_MetaVifi];

    _MetaVifi.sweepssAMM(e, id);
    mathint parkedAfter = ghostMvOneCurrencyZF256;
    mathint heldAfter = ghostERC20Balances128[ft][_MetaVifi];

    assert(parkedAfter - parkedBefore == heldAfter - heldBefore,
        "the swept FT the core books as parked is the FT it receives");
}

// MS-HL-13: a rent claim settles the holder's claimable rent, capped by the Beta book.
rule hlMsRentClaimPaysTheClaimableRentCappedByTheBetaBook(env e, bytes32 id, address holder) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint owedUsdc = msClaimableRentWad(holder) / USDC_TO_WAD_SS_CVL();
    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint capped = owedUsdc < betaBefore ? owedUsdc : betaBefore;

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);

    assert(to_mathint(usdcOut) == capped, "a claim settles the whole USDC its shares earned, up to the Beta book");
}

// MS-HL-14: only a deposit, a withdrawal request, a book closure or a rent claim moves a holder's rent records.
rule hlMsOnlyGuarantorDoorsAndRentClaimsMoveBankedRent(env e, method f, calldataarg args, address h)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint bankedBefore = ghostSsRentPendingOf256[h];
    mathint debtBefore = ghostSsRentDebtOf256[h];

    f(e, args);
    mathint bankedAfter = ghostSsRentPendingOf256[h];
    mathint debtAfter = ghostSsRentDebtOf256[h];

    assert(bankedAfter != bankedBefore || debtAfter != debtBefore
        => MS_DEPOSIT(f) || MS_REQUEST(f) || MS_BOOK_CLOSURE(f) || MS_RENT_CLAIM(f),
        "a holder's banked rent and rent debt move only where its shares move or its rent is paid");
}

// MS-HL-17: a stable swap leaves eleven of the protocol's books as they were.
rule hlMsStableSwapLeavesTheCoresBooksUnchanged(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint parkedFtBefore = ghostMvOneCurrencyZF256;
    mathint parkedRtBefore = ghostMvOneCurrencyZR256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint positionBefore = ghostMvOneCurrencyXR256;
    mathint floatBefore = ghostMvAU256;
    mathint purseBefore = ghostMvTU256;
    mathint reservedBefore = ghostMvAResU256;
    mathint indexBefore = ghostMvOneRentPerShare256;

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostMvOneCurrencySU256 == escrowBefore && ghostMvOneCurrencyZF256 == parkedFtBefore
        && ghostMvOneCurrencyZR256 == parkedRtBefore && ghostMvOneCurrencyHU256 == hubBefore
        && ghostMvOneCurrencyQU256 == vaultFeesBefore && ghostMvOneCurrencyBU256 == betaBefore
        && ghostMvOneCurrencyXR256 == positionBefore && ghostMvAU256 == floatBefore && ghostMvTU256 == purseBefore
        && ghostMvAResU256 == reservedBefore && ghostMvOneRentPerShare256 == indexBefore,
        "a stable swap moves no book of the core; only its theta clock may step");
}

// MS-HL-18: no function but a rent claim lowers the Beta book.
// NOTE: Each swap door's assert and its reach at a pinned point read on separate jobs; the join is not prover-checked.
rule hlMsOnlyARentClaimLowersTheBetaBook(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint betaBefore = ghostMvOneCurrencyBU256;

    f(e, args);
    mathint betaAfter = ghostMvOneCurrencyBU256;

    assert(betaAfter < betaBefore => MS_RENT_CLAIM(f), "the Guarantors' rent book falls only by a rent payout");
}

// MS-HL-21: a deposit leaves the Beta book, the rent index and each Guarantor's claimable rent where they were.
rule hlMsDepositLeavesEveryGuarantorsClaimableRent(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares, address h)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(h != 0, "SCOPE: a Guarantor's rent; MS-HL-31 holds the locked row's at a deposit");

    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint indexBefore = ghostMvOneRentPerShare256;
    mathint owedBefore = msClaimableRentWad(h);

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);
    mathint betaAfter = ghostMvOneCurrencyBU256;
    mathint indexAfter = ghostMvOneRentPerShare256;
    mathint owedAfter = msClaimableRentWad(h);

    assert(betaAfter == betaBefore && indexAfter == indexBefore && owedAfter == owedBefore,
        "a deposit banks the rent already earned and neither adds nor drops any");
}

// MS-HL-22: a withdrawal request leaves the Beta book, rent index and each Guarantor's claimable rent unchanged.
rule hlMsWithdrawalRequestLeavesEveryGuarantorsClaimableRent(env e, bytes32 id, address owner, uint256 shares,
    address h)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint indexBefore = ghostMvOneRentPerShare256;
    mathint owedBefore = msClaimableRentWad(h);

    _MetaVifi.requestRemoveLiquidity(e, id, owner, shares);
    mathint betaAfter = ghostMvOneCurrencyBU256;
    mathint indexAfter = ghostMvOneRentPerShare256;
    mathint owedAfter = msClaimableRentWad(h);

    assert(betaAfter == betaBefore && indexAfter == indexBefore && owedAfter == owedBefore,
        "a withdrawal request banks the rent already earned and neither adds nor drops any");
}

// MS-HL-23: a payout leaves the Beta book, the rent index and each Guarantor's claimable rent where they were.
rule hlMsPayoutLeavesEveryGuarantorsClaimableRent(env e, bytes32 id, address owner, uint256 minFt, uint256 minFiat,
    address h)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint indexBefore = ghostMvOneRentPerShare256;
    mathint owedBefore = msClaimableRentWad(h);

    _MetaVifi.removeLiquidity(e, id, owner, minFt, minFiat);
    mathint betaAfter = ghostMvOneCurrencyBU256;
    mathint indexAfter = ghostMvOneRentPerShare256;
    mathint owedAfter = msClaimableRentWad(h);

    assert(betaAfter == betaBefore && indexAfter == indexBefore && owedAfter == owedBefore,
        "a payout moves no rent: pending shares earn none and the request banked the rest");
}

// MS-HL-24: a book closure leaves the Beta book, rent index and each Guarantor's claimable rent where they were.
rule hlMsBookClosureLeavesEveryGuarantorsClaimableRent(env e, bytes32 id, address owner, address h) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint indexBefore = ghostMvOneRentPerShare256;
    mathint owedBefore = msClaimableRentWad(h);

    _MetaVifi.claimBook(e, id, owner);
    mathint betaAfter = ghostMvOneCurrencyBU256;
    mathint indexAfter = ghostMvOneRentPerShare256;
    mathint owedAfter = msClaimableRentWad(h);

    assert(betaAfter == betaBefore && indexAfter == indexBefore && owedAfter == owedBefore,
        "a book closure keeps the rent its shares earned claimable after they are gone");
}

// MS-HL-26: a rent claim lowers the Beta book by no more than the claimant's rent falls, and moves no other's.
rule hlMsRentClaimLowersTheBetaBookByAtMostTheClaimableRentItSettles(env e, bytes32 id, address holder,
    address other)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    // The ERC20 model prunes a zero recipient as well; this pin is the claim's stated premise.
    require(holder != 0, "TRUSTED: the deployed USDC refuses a zero recipient, so a claim for the locked row reverts");

    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint owedBefore = msClaimableRentWad(holder);
    mathint otherOwedBefore = msClaimableRentWad(other);

    _MetaVifi.claimRent(e, id, holder);
    mathint betaAfter = ghostMvOneCurrencyBU256;
    mathint owedAfter = msClaimableRentWad(holder);
    mathint otherOwedAfter = msClaimableRentWad(other);

    assert((betaBefore - betaAfter) * USDC_TO_WAD_SS_CVL() <= owedBefore - owedAfter
        && (other != holder => otherOwedAfter == otherOwedBefore),
        "a claim takes from the Beta book no more than it settles for the holder, and settles no one else");
}

// MS-HL-28: only a deposit, a withdrawal request or a book closure moves a Guarantor's active shares.
rule hlMsOnlyGuarantorDoorsMoveAGuarantorsActiveShares(env e, method f, calldataarg args, address h)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(h != 0, "SCOPE: a Guarantor's row; the sweep's reset of the locked row is MS-VS-07's");

    mathint activeBefore = ghostSsShares256[h];

    f(e, args);
    mathint activeAfter = ghostSsShares256[h];

    assert(activeAfter != activeBefore => MS_DEPOSIT(f) || MS_REQUEST(f) || MS_BOOK_CLOSURE(f),
        "a Guarantor's active shares move only through its own liquidity doors");
}

// MS-HL-29: only a withdrawal request, a payout or a book closure moves a Guarantor's pending shares.
rule hlMsOnlyGuarantorExitsMoveAGuarantorsPendingShares(env e, method f, calldataarg args, address h)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint pendingBefore = ghostSsPendingShares256[h];

    f(e, args);
    mathint pendingAfter = ghostSsPendingShares256[h];

    assert(pendingAfter != pendingBefore => MS_REQUEST(f) || MS_PAYOUT(f) || MS_BOOK_CLOSURE(f),
        "a Guarantor's pending shares move only through its own exit doors");
}

// MS-HL-30: the live base the protocol splits each fee over is exactly the hook's active Guarantor shares.
rule hlMsFeeSplitDividesOverTheGuarantorsActiveShares(env e, uint256 fee) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint guarantorShares = SS_SHARES_SUM() - ghostSsShares256[0];

    uint256 alphaShare;
    uint256 betaShare;
    uint256 liveShares;
    alphaShare, betaShare, liveShares = _MetaVifi.splitFeeOf(ghostMvCurrencyIdOne, fee);

    assert(to_mathint(liveShares) == guarantorShares,
        "the core spreads each fee over exactly the shares Guarantors hold, never the locked row");
}

// MS-HL-32: claims donated to the stable pool's hook leave the currency's theta unchanged.
rule hlMsClaimDonationLeavesTheta(env e, address currency, uint256 amount) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    address pm = _ssAMMHook.poolManager();
    uint256 claimId = require_uint256(to_mathint(currency));
    mathint claims = ghostERC6909Balances128[pm][_ssAMMHook][claimId];
    require(claims + amount <= max_uint128, "SAFE: a claim balance stays inside its 128 bit width");
    mathint thetaBefore = _MetaVifi.theta(ghostSsCurrencyId);

    ghostERC6909Balances128[pm][_ssAMMHook][claimId] = claims + amount;
    ghostERC6909TotalSupply256[pm][claimId] = ghostERC6909TotalSupply256[pm][claimId] + amount;

    assert(_MetaVifi.theta(ghostSsCurrencyId) == thetaBefore, "a donation of claims to the hook moves no theta");
}

// MS-HL-34: a rent claim reports exactly the USDC its holder receives.
rule hlMsARentClaimPaysItsHolderWhatItReturns(env e, bytes32 id, address holder) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(holder != 0, "TRUSTED: the deployed USDC refuses a zero recipient, so a claim for the locked row reverts");
    require(holder != _MetaVifi && holder != _AycVenueA && holder != _AycVenueB,
        "SCOPE: a holder outside the core, which pays the claim, and the venues, which may fund it");
    address usdc = _MetaVifi.usdc();
    mathint balanceBefore = ghostERC20Balances128[usdc][holder];

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);

    assert(ghostERC20Balances128[usdc][holder] == balanceBefore + usdcOut,
        "a rent claim raises its holder's USDC by exactly the amount it returns");
}

// --- reachability ---

// MS-RC-01: an expansion can raise the Guarantors' rent index through the live shares the hook holds.
// NOTE: The witness is found at one point with a model fee no deployment sets, at loop bound 1 under mulDiv's bracket.
rule rcMsExpansionCanRaiseTheRentIndex(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint indexBefore = ghostMvOneRentPerShare256;

    _MetaVifi.expansion(e, id, amount, recipient, data);
    mathint indexAfter = ghostMvOneRentPerShare256;

    satisfy(indexAfter > indexBefore, "an expansion can pay the Guarantors rent");
}

// MS-RC-02: a contraction can raise the Guarantors' rent index through the live shares the hook holds.
// NOTE: Found at one point with a model fee no deployment sets, at bound 1 under mulDiv's bracket, on a proved lemma.
rule rcMsContractionCanRaiseTheRentIndex(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint indexBefore = ghostMvOneRentPerShare256;

    _MetaVifi.contraction(e, id, amount, recipient, data);
    mathint indexAfter = ghostMvOneRentPerShare256;

    satisfy(indexAfter > indexBefore, "a contraction can pay the Guarantors rent");
}

// MS-RC-03: a Guarantor can claim a positive rent payout through the protocol.
rule rcMsGuarantorCanClaimAPositiveRentPayout(env e, bytes32 id, address holder) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);

    satisfy(usdcOut > 0, "a Guarantor can be paid its rent in USDC");
}

// MS-RC-04: a deposit through the protocol can credit its owner new stable pool shares.
rule rcMsDepositCanCreditItsOwnerNewShares(env e, bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount,
    uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    uint256 shares = _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);

    satisfy(shares > 0, "a Guarantor can deposit through the core for new shares");
}

// MS-RC-05: a deposit through the protocol can open an empty stable pool and lock its minimum.
rule rcMsDepositCanOpenAnEmptyPoolAndLockItsFirstRow(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(ghostSsTotalShares256 == 0, "SCOPE: the pool's first deposit");

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);
    mathint lockedRowAfter = ghostSsShares256[0];

    satisfy(lockedRowAfter == MINIMUM_LIQUIDITY_SS_CVL(), "the first deposit through the core locks the first row");
}

// MS-RC-06: a withdrawal request through the protocol can start its owner's commitment lock.
rule rcMsWithdrawalRequestCanStartTheOwnersLock(env e, bytes32 id, address owner, uint256 shares) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(owner != 0, "SCOPE: a Guarantor's own request, not the locked row's");

    uint256 unlockAt = _MetaVifi.requestRemoveLiquidity(e, id, owner, shares);

    satisfy(to_mathint(unlockAt) > to_mathint(e.block.timestamp), "a Guarantor's exit can start a commitment lock");
}

// MS-RC-07: a payout through the protocol can pay its owner both of the pool's tokens.
rule rcMsPayoutCanPayTheOwnerBothLegs(env e, bytes32 id, address owner, uint256 minFt, uint256 minFiat) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.removeLiquidity(e, id, owner, minFt, minFiat);

    satisfy(ftOut > 0 && fiatOut > 0, "a Guarantor's payout can carry both legs");
}

// MS-RC-08: a book closure on a terminated currency can pay its owner through the protocol.
rule rcMsBookClosureCanPayATerminatedCurrencysOwner(env e, bytes32 id, address owner) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.claimBook(e, id, owner);

    satisfy(ftOut > 0 && fiatOut > 0, "a Guarantor of a closed currency can take its share of the book");
}

// MS-RC-10: an expansion with no live Guarantor share can book its whole fee to the vault.
// NOTE: Found at one point, a model fee no deployment sets, locked shares alone live, at bound 1, mulDiv bracketed.
rule rcMsExpansionWithNoLiveShareCanBookTheWholeFeeToTheVault(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(ghostSsTotalShares256 <= MINIMUM_LIQUIDITY_SS_CVL(), "SCOPE: no live Guarantor share in the pool");

    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint betaBefore = ghostMvOneCurrencyBU256;

    _MetaVifi.expansion(e, id, amount, recipient, data);
    mathint vaultFeesAfter = ghostMvOneCurrencyQU256;
    mathint betaAfter = ghostMvOneCurrencyBU256;

    satisfy(vaultFeesAfter > vaultFeesBefore && betaAfter == betaBefore,
        "with no Guarantor to pay, a fee can go to the vault whole");
}

// MS-RC-11: a stable swap can move the protocol's theta clock.
rule rcMsStableSwapCanMoveTheThetaClock(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupMetaVifiLinkedssAMMHookValidStateWithClock(e);
    require(key.currency0 == ghostSsPoolKeyCurrencyZero && key.currency1 == ghostSsPoolKeyCurrencyOne
        && to_mathint(key.fee) == ghostSsPoolKeyFee24 && to_mathint(key.tickSpacing) == ghostSsPoolKeyTickSpacing24
        && key.hooks == ghostSsPoolKeyHooks,
        "SCOPE: the swap trades the currency's own pool");

    bool belowBefore = ghostMvOneThetaClockBelow;
    mathint breachedAtBefore = ghostMvOneThetaClockBreachedAt40;

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);
    bool belowAfter = ghostMvOneThetaClockBelow;
    mathint breachedAtAfter = ghostMvOneThetaClockBreachedAt40;

    satisfy(belowAfter != belowBefore || breachedAtAfter != breachedAtBefore,
        "a stable swap on the currency's pool can step the core's theta clock");
}

// MS-RC-17: a Guarantor's exit request can complete while a pause holds.
rule rcMsGuarantorExitRequestCanCompleteWhilePaused(env e, bytes32 id, address owner, uint256 shares) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    bool paused = e.block.timestamp < ghostMvPausedUntil256
        || (id == ghostMvCurrencyIdOne && e.block.timestamp < ghostMvOnePausedUntilOf256);
    // Within 256 bits the rent checkpoint returns as the code does; past them the dispatched call loses its revert.
    bool checkpointFits = ghostSsShares256[owner] * ghostMvOneRentPerShare256 < 2^256 * WAD_SS_CVL();

    _MetaVifi.requestRemoveLiquidity(e, id, owner, shares);

    satisfy(paused && checkpointFits, "a Guarantor's exit request can complete while a pause holds");
}

// MS-RC-18: a Guarantor's payout can complete while a pause holds.
rule rcMsGuarantorPayoutCanCompleteWhilePaused(env e, bytes32 id, address owner, uint256 minFt, uint256 minFiat) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    bool paused = e.block.timestamp < ghostMvPausedUntil256
        || (id == ghostMvCurrencyIdOne && e.block.timestamp < ghostMvOnePausedUntilOf256);

    _MetaVifi.removeLiquidity(e, id, owner, minFt, minFiat);

    satisfy(paused, "a Guarantor's payout can complete while a pause holds");
}

// --- reverts ---

// MS-RV-02a: a pause refuses no Guarantor exit request that the keeper sends and the hook accepts.
rule rvMsGuarantorExitRequestGoesThroughWhilePaused(env e, bytes32 id, address owner, uint256 shares) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    bool paused = e.block.timestamp < ghostMvPausedUntil256
        || (id == ghostMvCurrencyIdOne && e.block.timestamp < ghostMvOnePausedUntilOf256);
    // Accepted: the keeper calls for the registered currency, and every other refusal on the request's path is clear.
    bool keeperCall = e.msg.sender == ghostMvKeeper && e.msg.value == 0 && id == ghostMvCurrencyIdOne;
    require(ghostSsShares256[owner] <= ghostSsTotalShares256,
        "PROVED: activeSharesSumToTheTotalWithTheRealCore (MetaVifi_LinkedssAMMHook)");
    mathint lock = _ssAMMHook.commitmentLock(e);
    // The rent checkpoint's quotient within 256 bits, where the dispatched hook call would lose mulDiv's revert.
    bool accepted = keeperCall && shares > 0 && to_mathint(shares) <= ghostSsShares256[owner]
        && ghostSsShares256[owner] * ghostMvOneRentPerShare256 < 2^256 * WAD_SS_CVL()
        && msClaimableRentWad(owner) <= max_uint256 && ghostSsPendingShares256[owner] + shares <= max_uint256
        && ghostSsTotalPending256 + shares <= max_uint256 && e.block.timestamp + lock <= max_uint256;

    _MetaVifi.requestRemoveLiquidity@withrevert(e, id, owner, shares);
    bool reverted = lastReverted;

    assert(paused && accepted => !reverted, "an accepted keeper request under a pause returns");
}

