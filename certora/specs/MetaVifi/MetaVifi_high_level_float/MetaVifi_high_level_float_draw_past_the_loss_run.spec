// A draw past the float net of a loss of one unit, paid from idle USDC. Own file: the reach alone.

import "MetaVifi_high_level_float_draw_dust.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";
// One answer per venue in a rule: the rule and the draw read the unbooked loss, and nothing between writes a venue.
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

methods {
    // SAFE: while idle USDC covers the amount, as required below, the code's top-up returns 0 and calls no venue
    function WaterfallLib._deliverable(address usdc, DataTypes.AycRegistry storage, mapping(address => uint256) storage,
        uint256 amount) internal returns (uint256) => hlMvDeliverableFromIdleCVL(usdc, amount);
}

function hlMvDeliverableFromIdleCVL(address usdc, uint256 amount) returns uint256 {
    require(balanceOfERC20CVL(usdc, currentContract) >= amount,
        "UNSAFE: the core's idle USDC covers the draw, so no venue is asked to pay");
    return 0;
}

// The scene's setup word for word, then the valid state and the core's start, so a counterexample starts from books
// the code keeps.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
    requireMvAdmittedStart(e);
}

// NOTE: The reach as written, over the setup above.
use rule rcMvADrawCanPassTheFloatByTheDustOfALoss;
