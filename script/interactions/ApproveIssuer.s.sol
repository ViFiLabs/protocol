// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice The Issuer approves `VifiKeeper` for exactly its genesis seed, ahead of the Curator's
/// admission batch. The Issuer's own transaction, signed by the currency file's `issuer`.
/// @dev EXACT, NEVER STANDING. `createCurrency` pulls from whichever address the Curator names as
/// the Issuer, so a surplus allowance could seed a currency the Issuer did not choose (#235). The
/// amount is `Deploy.seedAmountAtGenesis`: exact, because the admission batch creates the currency
/// in the same transaction that registers the gate at `genesis_rate`.
/// @dev MINTS ONLY ON A MOCK CHAIN. Where the network config maps no USDC (Base Sepolia, whose
/// rwaFiat is an open-mint `MockFiat`), a short balance is topped up; anywhere else a short balance
/// is refused, since a real Issuer funds its own leg.
///
///   make approve-issuer KEEPER=0x... CURRENCY=ttd CHAIN_ID=84532
contract ApproveIssuer is ScriptUtils {
    function run(address keeper, string memory currencyConfigPath) external {
        _requireCode(keeper, "keeper");
        string memory toml = _currencyConfig(currencyConfigPath);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(0), address(0), address(0));
        _requireSigner(p.issuer, "issuer");
        _requireCode(p.rwaFiat, "rwa");
        uint256 amount = Deploy.seedAmountAtGenesis(toml, block.chainid);
        uint256 balance = IERC20(p.rwaFiat).balanceOf(p.issuer);
        bool mockChain = Deploy.networkConfig(block.chainid).usdc == address(0);
        require(balance >= amount || mockChain, "issuer balance");

        console.log("currency:         %s", p.currencyName);
        console.log("issuer:           %s", p.issuer);
        console.log("rwa:              %s", p.rwaFiat);
        console.log("seed (raw):       %s", amount);
        console.log("balance (raw):    %s", balance);

        vm.startBroadcast(p.issuer);
        if (balance < amount) MockFiat(p.rwaFiat).mint(p.issuer, amount - balance);
        IERC20(p.rwaFiat).approve(keeper, amount);
        vm.stopBroadcast();

        console.log("approved keeper:  %s", keeper);
        console.log("  for exactly:    %s", amount);
    }
}
