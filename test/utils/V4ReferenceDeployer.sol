// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IFullRangeV4Reference} from "test/utils/IFullRangeV4Reference.sol";

/// @notice Test-only. Deploys the full-range v4 reference pool by artifact, since the reference compiles under
/// 0.8.26 and this file cannot import it
abstract contract V4ReferenceDeployer is Test {
    /// @dev The sqrt price of 1 wei of currency1 per wei of currency0, Q96
    uint160 internal constant REFERENCE_SQRT_PRICE_1_1 = 79228162514264337593543950336;

    /// @dev Deploys a local PoolManager that no one can ever set a protocol fee on
    function _deployReferenceManager() internal returns (address) {
        return deployCode("test/utils/FullRangeV4Reference.sol:ReferencePoolManager");
    }

    /// @dev Builds a hookless fee-0 pool on pm at sqrtPriceX96, then opens the full-range position with the
    /// two offers. Returns the reference and the liquidity it minted. One pm serves any number of references,
    /// each with a token pair of its own
    function _deployReferenceOn(address pm, uint160 sqrtPriceX96, uint256 offer0, uint256 offer1)
        internal
        returns (IFullRangeV4Reference ref, uint128 liq)
    {
        address refAddr = deployCode(
            "test/utils/FullRangeV4Reference.sol:FullRangeV4Reference", abi.encode(pm, uint256(sqrtPriceX96))
        );
        ref = IFullRangeV4Reference(refAddr);
        (liq,,) = ref.seed(offer0, offer1);
    }

    /// @dev A new local PoolManager and a reference pool on it
    function _deployReference(uint160 sqrtPriceX96, uint256 offer0, uint256 offer1)
        internal
        returns (IFullRangeV4Reference ref, uint128 liq)
    {
        return _deployReferenceOn(_deployReferenceManager(), sqrtPriceX96, offer0, offer1);
    }
}
