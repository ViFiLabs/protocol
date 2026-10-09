// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice The Issuer approves Permit2 for exactly its genesis seed, ahead of signing the seed
/// permit (`sign-issuer-permit`). The Issuer's own transaction, signed by the currency file's
/// `issuer`.
/// @dev THE APPROVAL ALONE MOVES NOTHING (#235). `VifiKeeper.createCurrency` pulls the seed only
/// through Permit2 against the Issuer's signature over the exact currency, so this allowance can
/// be spent only by a permit the Issuer signed. It stays exact anyway: the amount is
/// `Deploy.seedAmountAtGenesis`, exact because the admission batch creates the currency in the
/// same transaction that registers the gate at `genesis_rate`.
/// @dev NEEDS NO HOOKS, so it can run any time before admission; the permit cannot, since it signs
/// the hook addresses.
/// @dev MINTS ONLY ON A MOCK CHAIN. On a chain `Deploy.mockMintChain` allow-lists (Base Sepolia,
/// whose rwaFiat legs are open-mint `MockFiat`s) a short balance is topped up; anywhere else a short
/// balance is refused, since a real Issuer funds its own leg.
///
///   make approve-issuer CURRENCY=ttd CHAIN_ID=84532
contract ApproveIssuer is ScriptUtils {
    function run(string memory currencyConfigPath) external {
        string memory toml = _currencyConfig(currencyConfigPath);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(0), address(0), address(0));
        _requireSigner(p.issuer, "issuer");
        _requireCode(p.rwaFiat, "rwa");
        uint256 amount = Deploy.seedAmountAtGenesis(toml, block.chainid);
        uint256 balance = IERC20(p.rwaFiat).balanceOf(p.issuer);
        bool mockChain = Deploy.mockMintChain(block.chainid);
        require(balance >= amount || mockChain, "issuer balance");

        console.log("currency:         %s", p.currencyName);
        console.log("issuer:           %s", p.issuer);
        console.log("rwa:              %s", p.rwaFiat);
        console.log("seed (raw):       %s", amount);
        console.log("balance (raw):    %s", balance);

        vm.startBroadcast(p.issuer);
        if (balance < amount) MockFiat(p.rwaFiat).mint(p.issuer, amount - balance);
        IERC20(p.rwaFiat).approve(Addresses.PERMIT2, amount);
        vm.stopBroadcast();

        console.log("approved Permit2: %s", Addresses.PERMIT2);
        console.log("  for exactly:    %s", amount);
    }
}
