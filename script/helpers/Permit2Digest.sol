// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/// @notice The EIP-712 digest of the Permit2 signature `VifiKeeper` redeems: the Issuer's genesis
/// USDC stake and seed (`createCurrency`).
/// @dev RESTATED FROM PERMIT2'S `PermitHash`, NOT READ FROM THE KEEPER, so a test that signs with
/// these agrees with Permit2 rather than with the contract under test. The Issuer's signing script
/// uses the same functions, so what a test proves is what an Issuer signs.
library Permit2Digest {
    bytes32 internal constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,uint256 chainId,address verifyingContract)");
    bytes32 internal constant TOKEN_PERMISSIONS_TYPEHASH = keccak256("TokenPermissions(address token,uint256 amount)");

    /// @dev Every field of `ViFiFactory.CurrencyParams`, in order.
    string internal constant CURRENCY_PARAMS_TYPE =
        "CurrencyParams(string currencyName,address rwaFiat,address rateSource,address issuer,uint256 provision,uint256 premium,uint256 buffer,uint256 gamma,uint256 thetaMin,uint256 alphaBps,uint256 ssammA,uint256 ssammFee,address ssammHook,address varqHook,uint24 vpammFee,int24 vpammTickSpacing)";
    /// @dev The witness the Issuer signs: the params, and the genesis `O_R` the gate is registered at.
    string internal constant SEED_CONSENT_TYPE = "SeedConsent(CurrencyParams params,uint256 genesisRate)";
    bytes32 internal constant PERMIT_BATCH_WITNESS_TRANSFER_FROM_TYPEHASH = keccak256(
        abi.encodePacked(
            "PermitBatchWitnessTransferFrom(TokenPermissions[] permitted,address spender,uint256 nonce,uint256 deadline,SeedConsent witness)",
            CURRENCY_PARAMS_TYPE,
            SEED_CONSENT_TYPE,
            "TokenPermissions(address token,uint256 amount)"
        )
    );

    /// @dev The `types` member of the typed data a wallet signs: the domain, the batch and the three types
    /// the batch names.
    string internal constant TYPED_DATA_TYPES = '{"EIP712Domain":[{"name":"name","type":"string"},{"name":"chainId","type":"uint256"},'
        '{"name":"verifyingContract","type":"address"}],'
        '"PermitBatchWitnessTransferFrom":[{"name":"permitted","type":"TokenPermissions[]"},'
        '{"name":"spender","type":"address"},{"name":"nonce","type":"uint256"},'
        '{"name":"deadline","type":"uint256"},{"name":"witness","type":"SeedConsent"}],'
        '"TokenPermissions":[{"name":"token","type":"address"},{"name":"amount","type":"uint256"}],'
        '"SeedConsent":[{"name":"params","type":"CurrencyParams"},{"name":"genesisRate","type":"uint256"}],'
        '"CurrencyParams":[{"name":"currencyName","type":"string"},{"name":"rwaFiat","type":"address"},'
        '{"name":"rateSource","type":"address"},{"name":"issuer","type":"address"},'
        '{"name":"provision","type":"uint256"},{"name":"premium","type":"uint256"},'
        '{"name":"buffer","type":"uint256"},{"name":"gamma","type":"uint256"},'
        '{"name":"thetaMin","type":"uint256"},{"name":"alphaBps","type":"uint256"},'
        '{"name":"ssammA","type":"uint256"},{"name":"ssammFee","type":"uint256"},'
        '{"name":"ssammHook","type":"address"},{"name":"varqHook","type":"address"},'
        '{"name":"vpammFee","type":"uint24"},{"name":"vpammTickSpacing","type":"int24"}]}';

    /// @notice Permit2's own domain separator on `chainId`.
    function domainSeparator(uint256 chainId, address permit2) internal pure returns (bytes32) {
        return keccak256(abi.encode(DOMAIN_TYPEHASH, keccak256("Permit2"), chainId, permit2));
    }

    /// @notice The EIP-712 struct hash of the Issuer's witness: `p` at `genesisRate`.
    function seedConsentHash(ViFiFactory.CurrencyParams memory p, uint256 genesisRate) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                keccak256(abi.encodePacked(SEED_CONSENT_TYPE, CURRENCY_PARAMS_TYPE)), currencyParamsHash(p), genesisRate
            )
        );
    }

    /// @notice The EIP-712 struct hash of `p`.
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

    /// @notice The digest the Issuer signs to fund `p` at `genesisRate` with at most `permitted`,
    /// redeemable once by `keeper`. `VifiKeeper` redeems USDC then `p.rwaFiat`.
    function seedDigest(
        uint256 chainId,
        address permit2,
        address keeper,
        ViFiFactory.CurrencyParams memory p,
        uint256 genesisRate,
        ISignatureTransfer.TokenPermissions[] memory permitted,
        uint256 nonce,
        uint256 deadline
    ) internal pure returns (bytes32) {
        // Each part is hashed before the next starts, so the inlined digest holds few values at once:
        // the via-IR build of a test that admits two currencies runs out of stack otherwise.
        bytes32 witness = seedConsentHash(p, genesisRate);
        bytes32 structHash = keccak256(
            abi.encode(
                PERMIT_BATCH_WITNESS_TRANSFER_FROM_TYPEHASH,
                permissionsHash(permitted),
                keeper,
                nonce,
                deadline,
                witness
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(chainId, permit2), structHash));
    }

    /// @notice The EIP-712 hash of a Permit2 batch's `permitted` array.
    function permissionsHash(ISignatureTransfer.TokenPermissions[] memory permitted) internal pure returns (bytes32) {
        bytes32[] memory hashes = new bytes32[](permitted.length);
        for (uint256 i; i < permitted.length; ++i) {
            hashes[i] = keccak256(abi.encode(TOKEN_PERMISSIONS_TYPEHASH, permitted[i].token, permitted[i].amount));
        }
        return keccak256(abi.encodePacked(hashes));
    }

    /// @notice The typed data `seedDigest` hashes, as the JSON a wallet signs with `eth_signTypedData_v4`.
    /// @dev Every number is a decimal string and every address is lowercase hex. The type table lists the
    /// same fields, in the same order, as the type strings above.
    function typedDataJson(
        uint256 chainId,
        address permit2,
        address keeper,
        ViFiFactory.CurrencyParams memory p,
        uint256 genesisRate,
        ISignatureTransfer.TokenPermissions[] memory permitted,
        uint256 nonce,
        uint256 deadline
    ) internal pure returns (string memory) {
        string memory domain = string.concat(
            '{"name":"Permit2","chainId":', _num(chainId), ',"verifyingContract":', _addr(permit2), "}"
        );
        string memory witness = string.concat('{"params":', _paramsJson(p), ',"genesisRate":', _num(genesisRate), "}");
        string memory message = string.concat(
            '{"permitted":',
            _permittedJson(permitted),
            ',"spender":',
            _addr(keeper),
            ',"nonce":',
            _num(nonce),
            ',"deadline":',
            _num(deadline),
            ',"witness":',
            witness,
            "}"
        );
        return string.concat(
            '{\n"types":',
            TYPED_DATA_TYPES,
            ',\n"primaryType":"PermitBatchWitnessTransferFrom",\n"domain":',
            domain,
            ',\n"message":',
            message,
            "\n}\n"
        );
    }

    function _paramsJson(ViFiFactory.CurrencyParams memory p) private pure returns (string memory) {
        string memory identity = string.concat(
            '{"currencyName":"',
            p.currencyName,
            '","rwaFiat":',
            _addr(p.rwaFiat),
            ',"rateSource":',
            _addr(p.rateSource),
            ',"issuer":',
            _addr(p.issuer)
        );
        string memory economics = string.concat(
            ',"provision":',
            _num(p.provision),
            ',"premium":',
            _num(p.premium),
            ',"buffer":',
            _num(p.buffer),
            ',"gamma":',
            _num(p.gamma),
            ',"thetaMin":',
            _num(p.thetaMin),
            ',"alphaBps":',
            _num(p.alphaBps)
        );
        string memory pools = string.concat(
            ',"ssammA":',
            _num(p.ssammA),
            ',"ssammFee":',
            _num(p.ssammFee),
            ',"ssammHook":',
            _addr(p.ssammHook),
            ',"varqHook":',
            _addr(p.varqHook),
            ',"vpammFee":',
            _num(p.vpammFee),
            ',"vpammTickSpacing":"',
            Strings.toStringSigned(p.vpammTickSpacing),
            '"}'
        );
        return string.concat(identity, economics, pools);
    }

    function _permittedJson(ISignatureTransfer.TokenPermissions[] memory permitted)
        private
        pure
        returns (string memory json)
    {
        json = "[";
        for (uint256 i = 0; i < permitted.length; i++) {
            json = string.concat(
                json,
                i == 0 ? "" : ",",
                '{"token":',
                _addr(permitted[i].token),
                ',"amount":',
                _num(permitted[i].amount),
                "}"
            );
        }
        json = string.concat(json, "]");
    }

    function _num(uint256 value) private pure returns (string memory) {
        return string.concat('"', Strings.toString(value), '"');
    }

    function _addr(address value) private pure returns (string memory) {
        return string.concat('"', Strings.toHexString(value), '"');
    }
}
