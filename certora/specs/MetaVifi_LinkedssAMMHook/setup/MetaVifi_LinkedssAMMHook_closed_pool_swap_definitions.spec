// NGN closed after a venue's loss, and the PoolManager calling its stable pool's hook for a sale of 1,000 fiat tokens.

import "MetaVifi_LinkedssAMMHook_rent_after_loss_definitions.spec";

// ==================== Definitions ====================

// The stable pool's fiat tokens once the 1,000 sold are in, the known reserve the curve is asked about.
definition MS_CLOSED_SALE_KNOWN() returns mathint = 10956124137093699307199523;

// The curve's other reserve for it, scaled to WAD. The seller would get 1,000.310048 of the Issuer's own token.
definition MS_CLOSED_SALE_OTHER() returns mathint = 18953499689951856760773432;

// The other reserve the pool would store, scaled to WAD, and the depth over the two stored reserves.
definition MS_CLOSED_SALE_STORED() returns mathint = 18953499689952000000000000;
definition MS_CLOSED_SALE_DEPTH() returns mathint = 29909048390500856972838192;

// The pool's depth at the three pairs of reserves the swap reads.
function msClosedSwapDepths() {
    uint256 known = require_uint256(MS_CLOSED_SALE_KNOWN());
    require(to_mathint(dSsAMMMathCVL(require_uint256(MS_SECOND_RESERVE_FT()),
            require_uint256(MS_SECOND_RESERVE_RWA_FIAT() * 1000000000000), 1000)) == MS_SECOND_DEPTH()
        && to_mathint(dSsAMMMathCVL(known, require_uint256(MS_CLOSED_SALE_OTHER()), 1000)) == MS_SECOND_DEPTH()
        && to_mathint(dSsAMMMathCVL(known, require_uint256(MS_CLOSED_SALE_STORED()), 1000))
            == MS_CLOSED_SALE_DEPTH(),
        "SAFE: the depth before the sale, at the curve's answer and after it, by the pool's own formula");
}

// The curve's answer to that sale. No other swap from this start asks it about the same reserve: an exact purchase of
// the Issuer's token would need a part of its smallest unit, and the other two kinds ask about more or about less.
function msClosedSwapOtherReserve(uint256 known, uint256 dInvariant, uint256 a) returns uint256 {
    require(to_mathint(known) == MS_CLOSED_SALE_KNOWN(), "SCOPE: the one swap is a sale of 1,000 fiat tokens exact in");
    require(to_mathint(dInvariant) == MS_SECOND_DEPTH() && a == 1000,
        "SAFE: the depth before the sale and the pool's own amplification, which the start pins");
    return require_uint256(MS_CLOSED_SALE_OTHER());
}

// The two people of the rent claim's start, neither of them the caller.
function msClosedSwapHolders() {
    address second = ghostMsSecondGuarantor;
    address issuer = ghostMvOneCurrencyIssuer;
    require(msExampleIsAUser(second) && msExampleIsAUser(issuer) && issuer != second,
        "SCOPE: the Issuer and the second Guarantor are two users of their own");
    msExampleHolders(second);
    require(ERC20_ACCOUNT_BOUNDS(_MetaVifi.usdc(), second),
        "SCOPE: the second Guarantor is one of the five holders of USDC");
    msExampleNoStrangersRows();
}

// The PoolManager calls inside its open lock, at the deployment chain's block for the hour of the call.
function msClosedSwapCall(env e) {
    setupMetaVifiLinkedssAMMHookInSwap();
    require(e.msg.sender == _MetaVifi.poolManager() && e.msg.value == 0,
        "SCOPE: the PoolManager calls, the one caller the hook admits, and sends no money");
    require(e.block.number == 54043926, "SCOPE: one block number of the deployment's chain, at the call's time");
}

// The core, its libraries, the helper and the two venues off the precompiles, as the start's other contracts are.
function msClosedSwapNoPrecompile() {
    require(MS_PLAIN_ADDRESS(_MetaVifi) && MS_PLAIN_ADDRESS(_HelperCVL) && MS_PLAIN_ADDRESS(ghostMvVenueOne)
        && MS_PLAIN_ADDRESS(ghostMvVenueTwo),
        "SCOPE: neither the core, the helper nor a venue is a precompile or a library of the core");
    require(to_mathint(_DbAirlockLib) > 65535 && to_mathint(_DbAycLib) > 65535
        && to_mathint(_DbGuarantorLib) > 65535 && to_mathint(_DbMintLib) > 65535
        && to_mathint(_DbOtcLib) > 65535 && to_mathint(_DbTerminationLib) > 65535
        && to_mathint(_DbVARQLib) > 65535 && to_mathint(_DbWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
}

// The whole start: the rent claim's closed currency, line for line but for its caller, and the PoolManager's call.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsClosedPoolSwapStart(env e) {
    msRentRegistration(e);
    msRentDollarBooks();
    msRentTokens();
    msRentVpamm();
    msRentStablePool(e);
    msRentShares();
    msExampleTheHookOwesNothing();
    msRentNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msClosedSwapHolders();
    msEveryContractApart();
    msClosedSwapNoPrecompile();
    msClosedSwapDepths();
    msClosedSwapCall(e);
}
