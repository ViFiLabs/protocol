// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice The Issuer's consent to fund one currency's genesis: a Permit2 batch
/// signature for the USDC stake and the rwaFiat seed, over the exact
/// `CurrencyParams` the Curator's admission will register and the file's `genesis_rate`, written
/// for `propose-currency-admission`.
/// @dev RUNS AFTER `deploy-currency-hooks`, because the params it signs name both hooks. It
/// RECOMPUTES BOTH HOOKS' CREATE2 ADDRESSES from the first-party initcode, the config and the
/// salts `deploy-currency-hooks` printed, and refuses to sign when either differs from the address
/// it was given: the core and the factory trust a hook's own getters, so this check is what ties
/// the Issuer's signature to first-party hook code.
/// @dev It sends no transaction: an EOA Issuer signs with its keystore (`--account`, never a raw key),
/// and the file goes to `output/permits/<chainId>/<currency>.json`.
/// @dev A CONTRACT ISSUER (A SAFE) CANNOT SIGN HERE, so it runs with no Issuer keystore. The
/// script writes the file with an empty signature and prints the digest; the Safe's owners sign
/// that digest as a Safe message, and the operator pastes the Safe's signature into the file, or
/// leaves it empty if the Safe approved the digest on-chain. Permit2 checks either through
/// EIP-1271.
///
///   make sign-issuer-permit KEEPER=0x... CURRENCY=ttd SSAMM_HOOK=0x... \
///     VARQ_HOOK=0x... SSAMM_SALT=<salt> VARQ_SALT=<salt> PERMIT_DEADLINE=<unix seconds> CHAIN_ID=84532
contract SignIssuerPermit is ScriptUtils {
    function run(
        address keeper,
        string memory currencyConfigPath,
        address ssammHook,
        address varqHook,
        uint256 ssammSalt,
        uint256 varqSalt,
        uint256 deadline
    ) external returns (VifiKeeper.IssuerPermit memory permit) {
        _requireCode(keeper, "keeper");
        _requireCode(ssammHook, "ssamm hook");
        _requireCode(varqHook, "varq hook");
        require(deadline > block.timestamp, "deadline");
        string memory toml = _currencyConfig(currencyConfigPath);
        Deploy.checkCurrencyHooks(VifiKeeper(keeper).metaVifi(), toml, ssammHook, varqHook, ssammSalt, varqSalt);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveAdmissionCurrency(toml, block.chainid, VifiKeeper(keeper).metaVifi(), ssammHook, varqHook);

        permit = VifiKeeper.IssuerPermit({
            usdcAmount: GenesisMath.issuerUsdc(p.provision),
            rwaAmount: Deploy.seedAmountAtGenesis(toml, block.chainid),
            nonce: Deploy.issuerPermitNonce(VifiKeeper(keeper), p.currencyName, block.chainid),
            deadline: deadline,
            signature: ""
        });
        uint256 genesisRate = Deploy.resolveZkOracle(toml).genesisRate;
        bytes32 digest = Deploy.issuerPermitDigest(VifiKeeper(keeper), p, genesisRate, permit);
        bool contractIssuer = p.issuer.code.length != 0;
        if (!contractIssuer) {
            _requireSigner(p.issuer, "issuer");
            (uint8 v, bytes32 r, bytes32 s) = vm.sign(p.issuer, digest);
            permit.signature = abi.encodePacked(r, s, v);
        }
        string memory path = _writeIssuerPermit(keeper, p.currencyName, ssammHook, varqHook, permit, digest);

        console.log("currency:         %s", p.currencyName);
        console.log("issuer:           %s", p.issuer);
        console.log("genesis O_R:      %s", genesisRate);
        console.log("USDC cap (6dp):   %s", permit.usdcAmount);
        console.log("seed cap (raw):   %s", permit.rwaAmount);
        console.log("nonce:            %s", permit.nonce);
        console.log("deadline:         %s", permit.deadline);
        console.log("digest:           %s", vm.toString(digest));
        console.log("permit:           %s", path);
        if (contractIssuer) {
            console.log("the Issuer is a contract: have its owners sign the digest above as a Safe message,");
            console.log("then paste the signature into the permit's `signature` field (empty if approved on-chain)");
        }
    }
}
