// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiFactory} from "src/ViFiFactory.sol";

/// @notice The EIP-712 digests the Permit2 signatures `VifiKeeper` redeems: the Issuer's genesis
/// seed (`createCurrency`) and a Guarantor's deposit (`addLiquidity`).
/// @dev RESTATED FROM PERMIT2'S `PermitHash`, NOT READ FROM THE KEEPER, so a test that signs with
/// these agrees with Permit2 rather than with the contract under test. The Issuer's signing script
/// uses the same functions, so what a test proves is what an Issuer signs.
library Permit2Digest {
    bytes32 internal constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,uint256 chainId,address verifyingContract)");
    bytes32 internal constant TOKEN_PERMISSIONS_TYPEHASH = keccak256("TokenPermissions(address token,uint256 amount)");
    bytes32 internal constant PERMIT_BATCH_TRANSFER_FROM_TYPEHASH = keccak256(
        "PermitBatchTransferFrom(TokenPermissions[] permitted,address spender,uint256 nonce,uint256 deadline)TokenPermissions(address token,uint256 amount)"
    );

    /// @dev The witness the Issuer signs: every field of `ViFiFactory.CurrencyParams`, in order.
    string internal constant CURRENCY_PARAMS_TYPE =
        "CurrencyParams(string currencyName,address rwaFiat,address rateSource,address issuer,uint256 provision,uint256 premium,uint256 buffer,uint256 gamma,uint256 thetaMin,uint256 alphaBps,uint256 ssammA,uint256 ssammFee,address ssammHook,address varqHook,uint24 vpammFee,int24 vpammTickSpacing)";
    bytes32 internal constant PERMIT_WITNESS_TRANSFER_FROM_TYPEHASH = keccak256(
        abi.encodePacked(
            "PermitWitnessTransferFrom(TokenPermissions permitted,address spender,uint256 nonce,uint256 deadline,CurrencyParams witness)",
            CURRENCY_PARAMS_TYPE,
            "TokenPermissions(address token,uint256 amount)"
        )
    );

    /// @notice Permit2's own domain separator on `chainId`.
    function domainSeparator(uint256 chainId, address permit2) internal pure returns (bytes32) {
        return keccak256(abi.encode(DOMAIN_TYPEHASH, keccak256("Permit2"), chainId, permit2));
    }

    /// @notice The EIP-712 struct hash of `p`, the witness of the Issuer's seed permit.
    function currencyParamsHash(ViFiFactory.CurrencyParams memory p) internal pure returns (bytes32) {
        bytes memory head = abi.encode(
            keccak256(bytes(CURRENCY_PARAMS_TYPE)),
            keccak256(bytes(p.currencyName)),
            p.rwaFiat,
            p.rateSource,
            p.issuer,
            p.provision,
            p.premium,
            p.buffer,
            p.gamma
        );
        bytes memory tail = abi.encode(
            p.thetaMin, p.alphaBps, p.ssammA, p.ssammFee, p.ssammHook, p.varqHook, p.vpammFee, p.vpammTickSpacing
        );
        return keccak256(bytes.concat(head, tail));
    }

    /// @notice The digest the Issuer signs to seed `p` with at most `amount` of `p.rwaFiat`,
    /// redeemable once by `keeper`.
    function seedDigest(
        uint256 chainId,
        address permit2,
        address keeper,
        ViFiFactory.CurrencyParams memory p,
        uint256 amount,
        uint256 nonce,
        uint256 deadline
    ) internal pure returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(
                PERMIT_WITNESS_TRANSFER_FROM_TYPEHASH,
                keccak256(abi.encode(TOKEN_PERMISSIONS_TYPEHASH, p.rwaFiat, amount)),
                keeper,
                nonce,
                deadline,
                currencyParamsHash(p)
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(chainId, permit2), structHash));
    }

    /// @notice The digest a Guarantor signs to deposit exactly `ftAmount` of `ft` and `fiatAmount`
    /// of `rwaFiat`, redeemable once by `keeper` and only from the signer's own `addLiquidity`.
    function depositDigest(
        uint256 chainId,
        address permit2,
        address keeper,
        address ft,
        uint256 ftAmount,
        address rwaFiat,
        uint256 fiatAmount,
        uint256 nonce,
        uint256 deadline
    ) internal pure returns (bytes32) {
        bytes32 permitted = keccak256(
            abi.encodePacked(
                keccak256(abi.encode(TOKEN_PERMISSIONS_TYPEHASH, ft, ftAmount)),
                keccak256(abi.encode(TOKEN_PERMISSIONS_TYPEHASH, rwaFiat, fiatAmount))
            )
        );
        bytes32 structHash =
            keccak256(abi.encode(PERMIT_BATCH_TRANSFER_FROM_TYPEHASH, permitted, keeper, nonce, deadline));
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(chainId, permit2), structHash));
    }
}
