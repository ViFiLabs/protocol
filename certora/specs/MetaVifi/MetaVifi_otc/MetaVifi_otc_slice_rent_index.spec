// None of the desk's four fills lowers the rent index. Own file: by topic only; it could join otc_slice.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// MV-UT-51: none of the desk's four fills lowers the currency's rent index.
rule utMvAFillNeverLowersTheRentIndex(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    assert(_OtcSlice.rentPerShareOf(ccy) >= rentBefore, "no fill lowers the rent index");
}
