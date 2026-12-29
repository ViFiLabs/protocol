// The one start of the exercise's example run: a currency closed right after its registration, its pool pulled whole.

import "MetaVifi_termination_exercise_slice_definitions.spec";
import "MetaVifi_termination_exercise_books_definitions.spec";

// The registration mints 125,000 RT and 6.8 fiat tokens for each. A rate that is no whole number makes rounding show.
// (config: config/ttd.config.toml currency.genesis.provision, currency.genesis.buffer, zk_oracle.genesis_rate)
definition MV_EXERCISE_POINT_RATE() returns mathint = 6800000000000000000;
definition MV_EXERCISE_POINT_FIAT_SUPPLY() returns mathint = 850000 * 10^18;
definition MV_EXERCISE_POINT_REDEMPTION_SUPPLY() returns mathint = 125000 * 10^18;

// The parked fiat: 455,000 tokens since the registration and the 187,500 less 3 raw units that the pull brings back.
// (config: config/ttd.config.toml currency.84532.premium)
definition MV_EXERCISE_POINT_PARKED_FIAT() returns mathint = 642499999999999999999997;

// The parked redemption tokens: the whole supply but 2 raw units, which v4's rounding leaves in the pool.
definition MV_EXERCISE_POINT_PARKED_REDEMPTION() returns mathint = 124999999999999999999998;

// The start, set before the call, which then writes four of these books and both supplies.
// NOTE: The scene is the exercise alone, so the pool and the fiat tokens' other holders are not in it.
function requireExerciseRightAfterARegistration(bytes32 id) {
    address ft = _Exercise.fiatTokenOf(id);
    address rt = _Exercise.redemptionTokenOf(id);
    setupSplitLeg(ft, _Exercise);
    setupSplitLeg(rt, _Exercise);
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(ft != _Exercise && rt != _Exercise && to_mathint(ft) > 65535 && to_mathint(rt) > 65535
        && to_mathint(_Exercise) > 65535,
        "SCOPE: the core and its two tokens are three contracts, none of them a precompile");
    require(id != to_bytes32(0), "SAFE: registration refuses the zero id");
    require(ghostERC20TotalSupply256[ft] == MV_EXERCISE_POINT_FIAT_SUPPLY()
        && ghostERC20TotalSupply256[rt] == MV_EXERCISE_POINT_REDEMPTION_SUPPLY(),
        "SCOPE: the supplies a registration by the TTD config mints, a ratio of 6.8");
    require(ghostMvExerciseParkedFiat[id] == MV_EXERCISE_POINT_PARKED_FIAT()
        && ghostMvExerciseParkedRedemption[id] == MV_EXERCISE_POINT_PARKED_REDEMPTION(),
        "SCOPE: the parked books after the close pulls the whole position");
    require(ghostERC20Balances128[ft][_Exercise] == MV_EXERCISE_POINT_PARKED_FIAT()
        && ghostERC20Balances128[rt][_Exercise] == MV_EXERCISE_POINT_PARKED_REDEMPTION(),
        "SCOPE: the core holds the tokens it parks and no others");
    require(_Exercise.escrowOf(id) == 250000000000 && _Exercise.hubOf(id) == 0,
        "SCOPE: the whole provision in escrow and an empty hub, as the registration leaves them");
}

// The rate the exercise gets, seen at its first division, the only one that multiplies by 10^18.
function requireExerciseAtTheSupplyRatio(mathint multiplier, mathint denominator) {
    require(multiplier == 10^18 => denominator == MV_EXERCISE_POINT_RATE(),
        "SCOPE: the rate is the supply ratio, which terminate reads before its pull");
}
