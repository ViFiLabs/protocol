// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {MockAggregator} from "src/mocks/MockAggregator.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Step 0b on Base Sepolia: the fiat leg and the USD feed a SECOND currency pairs
/// against. `00_SepoliaMocks` deploys the NGN pair once; every further currency needs its own,
/// because `rwa` and `oracle` are per currency in its TOML.
/// @dev TESTNET-ONLY BY CONSTRUCTION, for `00_SepoliaMocks`' reason: the mint is open and the
/// feed's answer is settable. It refuses any chain whose `Deploy.networkConfig` rents a real USDC
/// or AYC vault, so Base mainnet cannot run it.
/// @dev What it prints goes straight into the currency's `[currency.<chainId>]` table, which is
/// what `create-currency` reads. The opening answer is already a config value there
/// (`oracle_open`), so this script does not take it as an argument. Nothing here writes that
/// file: it is hand-edited and read-only to scripts.
///
///   make deploy-currency-mocks-simulate CHAIN_ID=84532 CURRENCY=cop
///   make deploy-currency-mocks          CHAIN_ID=84532 CURRENCY=cop
contract DeploySepoliaFiat is Script {
    string internal constant CONFIG_PATH = "config.toml";

    /// @dev One million whole fiat units to the deployer, so the Issuer leg can be seeded without
    /// a second transaction. The mint is open, so this is a convenience, not a cap.
    uint256 internal constant FIAT_STARTER = 1_000_000e6;

    function run(string memory currencyConfigPath) public returns (address fiat, address feed) {
        address owner = Deploy.resolveOwner(vm.readFile(CONFIG_PATH));
        require(vm.exists(currencyConfigPath), "currency config");
        string memory currencyToml = vm.readFile(currencyConfigPath);
        int256 open = Deploy.resolveOracleOpen(currencyToml, block.chainid);
        (string memory name, string memory symbol, uint8 decimals) = Deploy.resolveRwaFiatMeta(currencyToml);

        // A mock stands in only where the network leaves the fiat to the operator. A chain that
        // rents real dependencies is refused rather than handed an open-mint double.
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        require(network.usdc == address(0) && network.aycVault == address(0), "chain rents the real dependencies");
        require(msg.sender == owner, "script broadcaster is not owner");

        console.log("chain:            %s", block.chainid);
        console.log("owner / deployer: %s", owner);
        console.log("currency file:    %s", currencyConfigPath);
        console.log("fiat:             %s (%s), %s dp", name, symbol, decimals);
        console.log("oracle_open:      %s (8 dp)", open);

        vm.startBroadcast(owner);
        fiat = address(new MockFiat(name, symbol, decimals));
        feed = address(new MockAggregator(8, open, true));
        MockFiat(fiat).mint(owner, FIAT_STARTER);
        vm.stopBroadcast();

        console.log("MockFiat:         %s", fiat);
        console.log("MockFeed:         %s", feed);
        console.log("");
        console.log("record in the currency TOML's [currency.%s] table:", block.chainid);
        console.log("  rwa    = \"%s\"", fiat);
        console.log("  oracle = \"%s\"", feed);
        console.log("  oracle_open = %s", uint256(open));
        console.log("  premium = O_R / 20, O_R = 1e26 / %s", uint256(open));
    }
}
