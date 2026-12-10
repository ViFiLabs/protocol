// A fill can read an exit on which the root reverts. Own file: the band's harness with the root's revert sources.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_root.spec";

// The reach on the client's word that the bound never reverts a call: a fill's first exit read, by its inputs, where
// ExitMath's real root reverts, while the scene's root answers.

// --- reachability ---

// MV-RC-213: a forward fill that fills can first read an exit on which ExitMath's root reverts.
rule rcMvAFillCanReadAnExitOnWhichTheRootReverts(env e, bytes32 ccy, uint256 usdIn) {
    otcBandScene(ccy);
    mathint circ = _OtcSlice.ftSupplyOf(ccy) - _OtcSlice.pooledFOf(ccy) - _OtcSlice.zFOf(ccy);
    bool reverts = otcRootRevertsCVL(circ, _OtcSlice.curveXROf(ccy), _OtcSlice.curveYFOf(ccy),
        _OtcSlice.pRateOf(ccy));

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    satisfy(filled > 0 && reverts, "a fill can read an exit on which the real root reverts");
}
