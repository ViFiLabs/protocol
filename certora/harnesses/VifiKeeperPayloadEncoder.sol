// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { VifiKeeper } from "src/VifiKeeper.sol";
import { ViFiFactory } from "src/ViFiFactory.sol";

// Builds the bytes unlockCallback decodes, the operation and its abi encoded arguments, exactly as each keeper
// entry encodes them before it unlocks, so a rule can bind the callback's behaviour to the decoded operation and
// its fields. Stateless and never deployed.
contract VifiKeeperPayloadEncoder {
    // Any operation over arguments the rule chooses, including arguments no entry encodes.
    function encodePayload(VifiKeeper.Op op, bytes memory args) external pure returns (bytes memory) {
        return abi.encode(op, args);
    }

    function encodeCreateCurrency(ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit)
        external
        pure
        returns (bytes memory)
    {
        return abi.encode(VifiKeeper.Op.CreateCurrency, abi.encode(p, permit));
    }

    function encodeAddDepth(bytes32 id, uint256 usdcFromHub) external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.AddDepth, abi.encode(id, usdcFromHub));
    }

    function encodeRemoveDepth(bytes32 id, uint256 rOut) external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.RemoveDepth, abi.encode(id, rOut));
    }

    function encodeRealizeForLoss() external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.RealizeForLoss, bytes(""));
    }

    function encodeDeclareTermination(bytes32 id) external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.DeclareTermination, abi.encode(id));
    }

    function encodeEnforceTermination(bytes32 id) external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.EnforceTermination, abi.encode(id));
    }

    function encodeMarkYield() external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.MarkYield, bytes(""));
    }

    function encodeAddLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        external
        pure
        returns (bytes memory)
    {
        return abi.encode(VifiKeeper.Op.AddLiquidity, abi.encode(id, owner, ftAmount, fiatAmount, minShares));
    }

    function encodeRequestRemoveLiquidity(bytes32 id, address owner, uint256 shares)
        external
        pure
        returns (bytes memory)
    {
        return abi.encode(VifiKeeper.Op.RequestRemoveLiquidity, abi.encode(id, owner, shares));
    }

    function encodeRemoveLiquidity(bytes32 id, address owner, uint256 minFt, uint256 minFiat)
        external
        pure
        returns (bytes memory)
    {
        return abi.encode(VifiKeeper.Op.RemoveLiquidity, abi.encode(id, owner, minFt, minFiat));
    }

    function encodeClaimBook(bytes32 id, address owner) external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.ClaimBook, abi.encode(id, owner));
    }

    function encodeSweepssAMM(bytes32 id) external pure returns (bytes memory) {
        return abi.encode(VifiKeeper.Op.SweepssAMM, abi.encode(id));
    }
}
