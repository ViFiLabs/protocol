// The two parked books the exercise reads and writes, as ghosts a start can bound before the call.

// An alias of its own: a hook sees only the aliases of files parsed before it.
using TerminationExerciseHarness as _ExerciseBooks;

// SAFE: the axiom restates the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvExerciseParkedFiat {
    axiom forall bytes32 id. ghostMvExerciseParkedFiat[id] >= 0 && ghostMvExerciseParkedFiat[id] <= max_uint256;
}
hook Sload uint256 val _ExerciseBooks.currencies[KEY bytes32 id].zF {
    require(ghostMvExerciseParkedFiat[id] == val, "SAFE: binds the read to the parked fiat token book");
}
hook Sstore _ExerciseBooks.currencies[KEY bytes32 id].zF uint256 val {
    ghostMvExerciseParkedFiat[id] = val;
}

// SAFE: the axiom restates the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvExerciseParkedRedemption {
    axiom forall bytes32 id. ghostMvExerciseParkedRedemption[id] >= 0
        && ghostMvExerciseParkedRedemption[id] <= max_uint256;
}
hook Sload uint256 val _ExerciseBooks.currencies[KEY bytes32 id].zR {
    require(ghostMvExerciseParkedRedemption[id] == val, "SAFE: binds the read to the parked redemption token book");
}
hook Sstore _ExerciseBooks.currencies[KEY bytes32 id].zR uint256 val {
    ghostMvExerciseParkedRedemption[id] = val;
}
