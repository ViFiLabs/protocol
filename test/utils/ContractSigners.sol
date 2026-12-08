// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice A contract Issuer that consents the way a Safe's `SignMessageLib` does: its owner
/// approves a digest on-chain, and `isValidSignature` answers for approved digests only.
contract ContractIssuer is IERC1271 {
    address internal immutable i_owner;
    mapping(bytes32 digest => bool) public approved;

    constructor(address _owner) {
        i_owner = _owner;
    }

    function approveDigest(bytes32 digest) external {
        require(msg.sender == i_owner, "ContractIssuer: not owner");
        approved[digest] = true;
    }

    function approvePermit2(address token) external {
        require(msg.sender == i_owner, "ContractIssuer: not owner");
        IERC20(token).approve(Addresses.PERMIT2, type(uint256).max);
    }

    function isValidSignature(bytes32 digest, bytes calldata) external view returns (bytes4) {
        return approved[digest] ? IERC1271.isValidSignature.selector : bytes4(0);
    }
}
