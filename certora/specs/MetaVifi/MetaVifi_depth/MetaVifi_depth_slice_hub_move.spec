// A depth removal moves exactly what it exercises from the escrow to the hub. Own file: it runs on the hub-read harness alone.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";

// The depth slice over its hub-read subclass, which adds the hub's read to the escrow harness; no core setup.
using AirlockLibDepthHubHarness as _AirlockDepthHub;

methods {
    function _AirlockDepthHub.removeDepth(bytes32, uint256) external returns (uint256, uint256);
    function _AirlockDepthHub.escrowOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepthHub.hubOf(bytes32) external returns (uint256) envfree;
}

// MV-HL-191: a depth removal moves exactly the dollars it exercises from the escrow to the hub.
rule hlMvRemoveDepthMovesItsDollarsFromTheEscrowToTheHub(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepthHub.poolManagerOf(e));
    mathint escrowBefore = _AirlockDepthHub.escrowOf(id);
    mathint hubBefore = _AirlockDepthHub.hubOf(id);

    uint256 rExercised;
    uint256 usdcToHub;
    rExercised, usdcToHub = _AirlockDepthHub.removeDepth(e, id, rOut);

    assert(to_mathint(usdcToHub) == rExercised / 10^12, "the hub gets the exercised tokens' whole raw USDC units");
    assert(_AirlockDepthHub.escrowOf(id) == escrowBefore - usdcToHub
        && _AirlockDepthHub.hubOf(id) == hubBefore + usdcToHub, "those dollars leave the escrow and reach the hub");
}
