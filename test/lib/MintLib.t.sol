// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {MintLib} from "src/lib/MintLib.sol";

/// @notice MintLib's own boundary. Its behaviour inside the core is exercised through expansion and addDepth
/// (Expansion, Depth, Mint and the router suites); this file pins what a caller who bypasses the core meets.
contract MintLibTest is Test {
    /// @dev A direct CALL runs the library in its own context, with no core storage behind the pointers it is
    /// handed. solc's guard on a state-changing library function refuses it before any argument is read, so
    /// the revert carries no data.
    function test_expansion_revertsOnADirectCall() public {
        (bool ok, bytes memory ret) = address(MintLib)
            .call(
                abi.encodeWithSelector(
                    MintLib.expansion.selector,
                    uint256(0),
                    uint256(0),
                    uint256(0),
                    address(0),
                    bytes32(0),
                    int256(1),
                    address(this)
                )
            );
        assertFalse(ok, "a direct expansion call must revert");
        assertEq(ret.length, 0, "the library guard reverts with no data");
    }

    function test_addDepth_revertsOnADirectCall() public {
        (bool ok, bytes memory ret) = address(MintLib)
            .call(abi.encodeWithSelector(MintLib.addDepth.selector, uint256(0), address(0), bytes32(0), uint256(1)));
        assertFalse(ok, "a direct addDepth call must revert");
        assertEq(ret.length, 0, "the library guard reverts with no data");
    }

    /// @dev The library is deployed code, not an inlined copy: the core reaches it by delegatecall
    function test_mintLib_isDeployedCode() public view {
        assertGt(address(MintLib).code.length, 0, "MintLib has code at its link address");
    }
}
