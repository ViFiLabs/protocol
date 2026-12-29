// Entry file for what a deposit and a mint bring the core, from the vault's first dollar. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_deposit.spec";

// AycLib.value adds up the listed venues, and the start below lists none.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// The vault after its first deposit of one dollar, one second before epoch 1 closes. The setup sees neither the amount
// nor the receiver: the caller, who holds and allows one dollar, stands for the receiver; the rules leave both free.
function umPinTheFirstDollarBeforeTheCall(env e) {
    umPinDepositPoint(e, 1000000, e.msg.sender, _VifiUSDC.asset());
    umPinTheVaultAfterItsFirstDeposit(e, e.msg.sender);
}

// The scene's valid-state setup word for word, then the start above.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinTheFirstDollarBeforeTheCall(e);
}

// NOTE: The four rules as written, over the setup above; properties_deposit.conf takes them from any start.
use rule hlUmDepositAddsExactlyItsAssetsToTheCore;
use rule hlUmMintAddsExactlyWhatItChargesToTheCore;
use rule hlUmDepositLeavesTheVaultsUsdcAsItWas;
use rule hlUmMintLeavesTheVaultsUsdcAsItWas;
