// The raise scene with a record of its write-offs: whether a call added to any currency's written-off rent or claims.

import "MetaVifi_raise_slice_definitions.spec";

// Whether a write-off was booked; a rule clears it before its call.
persistent ghost bool ghostRaiseSliceWroteOff {
    init_state axiom !ghostRaiseSliceWroteOff;
}

// A raise books the rent it writes off here, per currency.
hook Sstore _MetaVifiRaise.currencies[KEY bytes32 id].bLossU uint256 val (uint256 valOld) {
    if (val > valOld) {
        ghostRaiseSliceWroteOff = true;
    }
}

// A raise books the holders' claims it writes off here, per currency.
hook Sstore _MetaVifiRaise.currencies[KEY bytes32 id].sLossU uint256 val (uint256 valOld) {
    if (val > valOld) {
        ghostRaiseSliceWroteOff = true;
    }
}
