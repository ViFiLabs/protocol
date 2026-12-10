// A rent claim lowers the Beta book by exactly the USDC it pays out. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// A rent claim's debit of the Beta book, read as an equality where the scene's other claim rule reads a bound.

// --- high_level ---

// MS-HL-37: the Beta book falls by exactly the USDC a rent claim pays out.
rule hlMsRentClaimLowersTheBetaBookByExactlyItsPayout(env e, bytes32 id, address holder) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    // The ERC20 model prunes a zero recipient as well; this pin is the claim's stated premise.
    require(holder != 0, "TRUSTED: the deployed USDC refuses a zero recipient, so a claim for the locked row reverts");

    mathint betaBefore = ghostMvOneCurrencyBU256;

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);
    mathint betaAfter = ghostMvOneCurrencyBU256;

    assert(betaBefore - betaAfter == to_mathint(usdcOut), "a claim lowers the Beta book by exactly the USDC it pays");
}
