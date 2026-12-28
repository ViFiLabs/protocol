// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// Stateless scene helper, never deployed: calls ReclaimProofUtils' source date reader as publishRate does, for the
// soundness rule of the dated publication rules' date model (OracleZk_date_parser.spec).
contract ReclaimProofUtilsParseDateHarness {
    function parseDate(string memory text, DataTypes.SourceDateFormat format) external pure returns (uint256) {
        return ReclaimProofUtils.parseDate(text, format);
    }
}
