// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Writes the Issuer's consent to fund one currency's genesis for the Issuer to sign: a Permit2
/// batch permit for the USDC stake and the rwaFiat seed, over the exact `CurrencyParams` the Curator's
/// admission will register and the file's `genesis_rate`. `propose-currency-admission` reads it.
/// @dev SIGNS NOTHING, FOR ANY ISSUER. No keystore is loaded here. The script writes two files under
/// `output/permits/<chainId>/`: `<currency>.json`, the permit with an empty `signature`, and
/// `<currency>.typed-data.json`, the EIP-712 typed data (the `eth_signTypedData_v4` shape) that Permit2
/// checks. The typed data hashes to the `digest` the permit records; the script refuses to write a file that
/// does not.
/// @dev THE ISSUER SIGNS IN ITS OWN WALLET. An EOA Issuer signs the typed data and a Safe Issuer signs it as a
/// Safe message. The operator pastes the signature (65 bytes, hex) into the permit's `signature` field. A Safe
/// that approved the digest on-chain leaves it empty. Permit2 checks a signer with code through EIP-1271 and
/// any other signer by ECDSA. Running the script again rewrites both files and empties the `signature`.
/// @dev RUNS AFTER `deploy-currency-hooks`, because the params it writes name both hooks. It RECOMPUTES BOTH
/// HOOKS' CREATE2 ADDRESSES from the first-party initcode, the config and the salts `deploy-currency-hooks`
/// printed, and refuses to write when either differs from the address it was given. Both hooks are proxies,
/// whose addresses do not fix their code, so it also compares each of the factory's two beacons, and that
/// beacon's logic, with this checkout's build. The core and the factory trust a hook's own getters, so these
/// checks are what tie the Issuer's signature to first-party hook code. They deploy reference beacons and logic
/// locally and send nothing. The Issuer checks the typed data against its own run of this script before it signs.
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
        string memory typedDataPath = _writeIssuerTypedData(
            p.currencyName, Deploy.issuerPermitTypedData(VifiKeeper(keeper), p, genesisRate, permit), digest
        );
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
        console.log("typed data:       %s", typedDataPath);
        console.log("nothing is signed. The Issuer signs the typed data in its own wallet:");
        if (p.issuer.code.length != 0) {
            console.log("  the Issuer is a contract: its owners sign it as a Safe message");
            console.log("  then paste the signature into the permit's `signature` field (empty if approved on-chain)");
        } else {
            console.log("  sign it with eth_signTypedData_v4 and paste the 65-byte signature into the permit's");
            console.log("  `signature` field");
        }
    }
}
