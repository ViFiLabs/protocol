// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Step 0b on Base Sepolia: the fiat leg for a second currency.
/// `00_SepoliaMocks` deploys the NGN fiat leg once; each further currency needs its own.
/// @dev TESTNET-ONLY BY CONSTRUCTION, for `00_SepoliaMocks`' reason: the mint is open and the
/// mint is open. It refuses any chain whose `Deploy.networkConfig` rents a real USDC
/// or AYC vault, so Base mainnet cannot run it.
/// @dev What it prints goes straight into the currency's `[currency.<chainId>]` table, which is
/// what `create-currency` reads. Nothing here writes that
/// file: it is hand-edited and read-only to scripts.
///
///   make deploy-currency-mocks-simulate CHAIN_ID=84532 CURRENCY=cop
///   make deploy-currency-mocks          CHAIN_ID=84532 CURRENCY=cop
contract DeploySepoliaFiat is ScriptUtils {
    /// @dev One million whole fiat units to the deployer, so the Issuer leg can be seeded without
    /// a second transaction. The mint is open, so this is a convenience, not a cap.
    uint256 internal constant FIAT_STARTER = 1_000_000e6;

    function run(string memory currencyConfigPath) public returns (address fiat) {
        address owner = Deploy.resolveOwner(_config());
        string memory currencyToml = _currencyConfig(currencyConfigPath);
        (string memory name, string memory symbol, uint8 decimals) = Deploy.resolveRwaFiatMeta(currencyToml);

        // A mock stands in only where the network leaves the fiat to the operator. A chain that
        // rents real dependencies is refused rather than handed an open-mint double.
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        require(network.usdc == address(0) && network.aycVault == address(0), "chain rents the real dependencies");
        _requireSigner(owner, "owner");

        console.log("chain:            %s", block.chainid);
        console.log("owner / deployer: %s", owner);
        console.log("currency file:    %s", currencyConfigPath);
        console.log("fiat:             %s (%s), %s dp", name, symbol, decimals);

        vm.startBroadcast(owner);
        fiat = address(new MockFiat(name, symbol, decimals));
        MockFiat(fiat).mint(owner, FIAT_STARTER);
        vm.stopBroadcast();

        console.log("MockFiat:         %s", fiat);
        console.log("");
        console.log("record in the currency TOML's [currency.%s] table:", block.chainid);
        console.log("  rwa    = \"%s\"", fiat);
    }
}
