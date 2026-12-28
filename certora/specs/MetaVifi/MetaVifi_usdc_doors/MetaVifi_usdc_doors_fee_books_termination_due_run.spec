// Entry file for the fee books at a termination that closes its currency, from one start. Own file: that start.

import "MetaVifi_usdc_doors_mark.spec";
import "../setup/termination/MetaVifi_termination_due_point_definitions.spec";

// The rule's own file, word for word: the PoolManager model's removal tie is off.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The rule's own file, word for word: the token model's mint with its record.
override function mintSplitLegCVL(address leg, address caller, address to, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core mints");
    require(mintERC20CVL(leg, to, amount), "ASSERT: the leg's mint succeeds");
    ghostLegForeignMint = ghostLegForeignMint || to != caller;
}

// The rule's own file, word for word: the token model's burn with its record.
override function burnSplitLegCVL(address leg, address caller, address from, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core burns");
    require(burnERC20CVL(leg, from, amount), "ASSERT: the leg's burn succeeds");
    ghostLegForeignBurn = ghostLegForeignBurn || from != caller;
}

// The scene's setup word for word and its proved valid state, then one currency that both terminations can close.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
    mvTerminationDuePoint(e);
}

// NOTE: The rule as written, over the setup above, at both calls; the rule's own run file takes any start.
use rule vtMvATerminationNeverRaisesAFeeBook;
