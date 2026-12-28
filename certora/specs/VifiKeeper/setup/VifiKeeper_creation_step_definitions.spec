// The setup of the keeper's creation step specs, which import this file: the scene's models and a free witness.

import "VifiKeeper_base.spec";
import "VifiKeeper_solo.spec";
import "VifiKeeper_properties_definitions.spec";
import "VifiKeeper_writedown_escrow.spec";

methods {
    // SAFE: any witness, so the real hash is among them; the hash and its rate read change no state (_seedConsentHash)
    function VifiKeeper._seedConsentHash(ViFiFactory.CurrencyParams memory, bytes32) internal returns (bytes32)
        => NONDET;
}
