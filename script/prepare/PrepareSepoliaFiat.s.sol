// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Step 0b on Base Sepolia: a currency's fiat leg. Run it once per currency, the first one
/// included. The chain-level USDC and vault are `PrepareSepoliaMocks`', once per chain.
/// @dev TESTNET-ONLY BY CONSTRUCTION, for `PrepareSepoliaMocks`' reason: the mint is open. It
/// refuses any chain whose `Deploy.networkConfig` rents a real USDC or AYC vault, so Base mainnet
/// cannot run it.
/// @dev What it prints goes straight into the currency's `[currency.<chainId>]` table, which is
/// what `approve-issuer` and `propose-currency-admission` read. Nothing here writes that
/// file: it is hand-edited and read-only to scripts.
///
///   make prepare-sepolia-fiat-simulate CHAIN_ID=84532 CURRENCY=cop
///   make prepare-sepolia-fiat          CHAIN_ID=84532 CURRENCY=cop
contract PrepareSepoliaFiat is ScriptUtils {
    /// @dev One million whole fiat units to the deployer, at the token's own decimals. The mint is
    /// open, so this is a convenience, not a cap; `approve-issuer` mints the exact genesis seed.
    uint256 internal constant FIAT_STARTER_UNITS = 1_000_000;

    function run(string memory currencyConfigPath) public returns (address fiat) {
        address deployer = msg.sender;
        string memory currencyToml = _currencyConfig(currencyConfigPath);
        (string memory name, string memory symbol, uint8 decimals) = Deploy.resolveRwaFiatMeta(currencyToml);

        // A mock stands in only where the network leaves the fiat to the operator. A chain that
        // rents real dependencies is refused rather than handed an open-mint double.
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        require(network.usdc == address(0) && network.aycVault == address(0), "chain rents the real dependencies");

        console.log("chain:            %s", block.chainid);
        console.log("deployer:         %s", deployer);
        console.log("currency file:    %s", currencyConfigPath);
        console.log("fiat:             %s (%s), %s dp", name, symbol, decimals);

        vm.startBroadcast(deployer);
        fiat = address(new MockFiat(name, symbol, decimals));
        MockFiat(fiat).mint(deployer, FIAT_STARTER_UNITS * 10 ** decimals);
        vm.stopBroadcast();

        console.log("MockFiat:         %s", fiat);
        console.log("");
        console.log("record in the currency TOML's [currency.%s] table:", block.chainid);
        console.log("  rwa    = \"%s\"", fiat);

        // Keyed by the symbol, so a run for one currency never overwrites another's report.
        string memory path = _reportPath(string.concat("fiat.", vm.toLowercase(symbol)));
        vm.writeJson(vm.serializeAddress("report", "mock_fiat", fiat), path);
        console.log("report:           %s", path);
    }
}
