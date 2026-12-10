// Theta is the stable pool's D over its genesis D. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// Theta's formula: the pool's D, solved over the hook's reserves at its frozen WAD scales and its amplification, over
// the D the seed recorded.

// --- unit_tests ---

// MS-UT-01: theta is the stable pool's D over its genesis D, in WAD; before the seed it reads the maximum.
// NOTE: D is read as ssAMMMath.readD reads it, through the shared summary; an empty or one-sided pool's D is zero.
rule utMsThetaIsThePoolsDOverItsGenesisD(env e) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint genesisD = _MetaVifi.genesisDOf(e, ghostSsCurrencyId);
    uint256 d = readDSsAMMMathCVL(require_uint256(ghostSsReserveZero128 * ghostSsWadScaleZero64),
        require_uint256(ghostSsReserveOne128 * ghostSsWadScaleOne64), _ssAMMHook.amplification());
    mathint thetaNow = _MetaVifi.theta(ghostSsCurrencyId);

    assert(genesisD == 0 ? thetaNow == max_uint256 : thetaNow == d * 10^18 / genesisD,
        "theta is the pool's D over its genesis D, the maximum before the seed");
}
