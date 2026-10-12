// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Permit2Digest} from "script/helpers/Permit2Digest.sol";

/// @notice A contract Guarantor that signs its own deposit permit by EIP-1271, the pattern
/// `VifiKeeper.addLiquidity` documents: it records the digest of the one permit it is about to
/// redeem in transient storage, and answers `isValidSignature` for that digest alone.
contract ContractGuarantor is IERC1271 {
    VifiKeeper internal immutable i_keeper;
    bytes32 internal transient approvedDigest;

    constructor(VifiKeeper _keeper) {
        i_keeper = _keeper;
    }

    function deposit(bytes32 id, uint256 ftAmount, uint256 fiatAmount, uint256 nonce) external returns (uint256) {
        MetaVifi.Currency memory c = i_keeper.metaVifi().currency(id);
        IERC20(address(c.ft)).approve(Addresses.PERMIT2, ftAmount);
        IERC20(c.rwaFiat).approve(Addresses.PERMIT2, fiatAmount);
        approvedDigest = Permit2Digest.depositDigest(
            block.chainid,
            Addresses.PERMIT2,
            address(i_keeper),
            address(c.ft),
            ftAmount,
            c.rwaFiat,
            fiatAmount,
            nonce,
            block.timestamp
        );
        return i_keeper.addLiquidity(
            id,
            ftAmount,
            fiatAmount,
            1,
            VifiKeeper.DepositPermit({nonce: nonce, deadline: block.timestamp, signature: ""})
        );
    }

    function isValidSignature(bytes32 digest, bytes calldata) external view returns (bytes4) {
        return digest != bytes32(0) && digest == approvedDigest ? IERC1271.isValidSignature.selector : bytes4(0);
    }
}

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

/// @notice A contract with no `isValidSignature`, standing for a vault or a 7702 delegate that
/// never implemented EIP-1271.
contract NoSignatureAccount {
    function ping() external pure returns (bool) {
        return true;
    }
}

/// @notice An EIP-7702 delegate that implements EIP-1271 the way the mainstream stateless
/// delegates do: under delegation `address(this)` is the EOA, so it accepts exactly the signatures
/// the EOA's own key made.
contract Ecdsa1271Delegate is IERC1271 {
    function isValidSignature(bytes32 digest, bytes calldata signature) external view returns (bytes4) {
        (address signer, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, signature);
        return
            err == ECDSA.RecoverError.NoError && signer == address(this)
                ? IERC1271.isValidSignature.selector
                : bytes4(0);
    }
}
