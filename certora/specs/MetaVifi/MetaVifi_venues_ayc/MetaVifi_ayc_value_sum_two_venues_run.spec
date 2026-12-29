// Entry file for the AYC total over two listed venues, from one start with both read above zero. Own file: that start.

import "MetaVifi_ayc_value_sum.spec";
import "../setup/venues/MetaVifi_ayc_value_sum_two_venues_point_definitions.spec";

// The scene's setup word for word, then the two stand-ins listed, at the deployment's settings and answering.
override function setupMvAycValueSum(env e) {
    setupEnv(e);
    setupERC20();
    address token = _AycValue.usdcTokenOf();
    setupAycVenues(_AycValue, token);
    require(token != _AycValue, "SCOPE: USDC is a token of its own, not the core");
    require(mvAycValueSumListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the first first");
    mvAycValueSumVenuesAsListed(e);
    mvAycValueSumVenuesAnswer(e);
}

// NOTE: The rule as written, over the setup above; the rule's own run file takes any start.
use rule hlMvTheAycTotalIsTheSumOfEachVenuesRead;
