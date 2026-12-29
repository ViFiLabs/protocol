// Entry file for a deposit and a mint refused inside a running operation, from one start. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_deposit.spec";

// The start of UM-RC-04 and UM-RC-12: the vault after its first deposit of one dollar, one second before epoch 1
// closes, no venue listed, no currency, no pause. The setup sees neither the amount nor the receiver, so the caller,
// who holds and allows one dollar, stands for the receiver, and the rules leave both free.
function umPinTheFirstDollarBeforeTheCall(env e) {
    umPinDepositPoint(e, 1000000, e.msg.sender, _VifiUSDC.asset());
    umPinTheVaultAfterItsFirstDeposit(e, e.msg.sender);
}

// The scene's valid-state setup word for word, then the start above. Each rule then takes the core's lock itself.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinTheFirstDollarBeforeTheCall(e);
}

// NOTE: Both rules as written, over the setup above; properties_deposit.conf takes them from any start.
// NOTE: No pause, no frozen venue and an open epoch 1 let the call through, so the core's lock refuses first.
use rule rvUmDepositRefusesInsideACoreDoor;
use rule rvUmMintRefusesInsideACoreDoor;
