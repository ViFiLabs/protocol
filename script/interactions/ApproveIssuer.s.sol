// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Writes the two exact Permit2 approvals the Issuer sends for its genesis USDC stake and rwaFiat seed,
/// ahead of the permit (`sign-issuer-permit`). The Issuer sends them from its own wallet.
/// @dev SENDS AND SIGNS NOTHING, FOR ANY ISSUER. No keystore is loaded and nothing is broadcast. An EOA
/// Issuer gets `output/issuer/<chainId>/<currency>-approve-permit2.json`: its address and the two
/// transactions in order, each `{to, value, data}`, which the Issuer sends from its own wallet. A contract
/// Issuer (a Safe) gets a Transaction Builder batch with the same two calls, for its owners to import and sign.
/// @dev THE APPROVALS ALONE MOVE NOTHING. `VifiKeeper.createCurrency` pulls both only
/// through Permit2 against the Issuer's signature over the exact currency, so these allowances can
/// be spent only by a permit the Issuer signed. They stay exact anyway: the stake is
/// `GenesisMath.issuerUsdc` and the seed is `Deploy.seedAmountAtGenesis`, exact because the
/// admission batch creates the currency in the same transaction that registers the gate at
/// `genesis_rate`.
/// @dev NEEDS NO HOOKS, so it can run any time before admission; the permit cannot, since it signs
/// the hook addresses.
/// @dev MINTS NOTHING, ON ANY CHAIN. A short balance of either token is refused, Base Sepolia
/// included, because an Issuer funds its own legs. On the testnet the deploy key transfers the stake
/// and the seed to the Issuer first, from its step 0 mint.
/// @dev `usdc` follows `deploy-vifi`'s rule: required where the network maps none (Base Sepolia),
/// refused where it does.
///
///   make approve-issuer CURRENCY=ttd CHAIN_ID=84532 USDC=0x...
contract ApproveIssuer is ScriptUtils {
    string internal constant ISSUER_DIR = "output/issuer/";

    struct Leg {
        address token;
        uint256 amount;
        uint256 balance;
    }

    function run(string memory currencyConfigPath, address usdc) external {
        string memory toml = _currencyConfig(currencyConfigPath);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(0), address(0), address(0));
        _requireCode(p.rwaFiat, "rwa");
        usdc = Deploy.resolve(Deploy.networkConfig(block.chainid).usdc, usdc, "usdc");
        // One token would take both approvals, and the second would replace the first.
        require(p.rwaFiat != usdc, "rwaFiat is the core USDC");
        Leg memory stake = _leg(usdc, GenesisMath.issuerUsdc(p.provision), p.issuer);
        Leg memory seed = _leg(p.rwaFiat, Deploy.seedAmountAtGenesis(toml, block.chainid), p.issuer);

        console.log("currency:         %s", p.currencyName);
        console.log("issuer:           %s", p.issuer);
        console.log("usdc:             %s", usdc);
        console.log("stake (6dp):      %s", stake.amount);
        console.log("balance (6dp):    %s", stake.balance);
        console.log("rwa:              %s", p.rwaFiat);
        console.log("seed (raw):       %s", seed.amount);
        console.log("balance (raw):    %s", seed.balance);

        SafeBatch.Call[] memory calls = new SafeBatch.Call[](2);
        calls[0] = SafeBatch.Call(stake.token, 0, abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, stake.amount)));
        calls[1] = SafeBatch.Call(seed.token, 0, abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, seed.amount)));
        console.log("nothing is sent or signed here");
        if (p.issuer.code.length != 0) {
            _writeSafeApproval(p, calls);
        } else {
            _writeIssuerCalls(p, calls);
        }
    }

    /// @dev One leg's token, exact amount and the Issuer's balance. A short balance is refused.
    function _leg(address token, uint256 amount, address issuer) internal view returns (Leg memory leg) {
        leg = Leg({token: token, amount: amount, balance: Deploy.checkIssuerBalance(token, issuer, amount)});
    }

    /// @dev The Safe Issuer's batch: the two exact Permit2 approvals.
    function _writeSafeApproval(ViFiFactory.CurrencyParams memory p, SafeBatch.Call[] memory calls) internal {
        string memory path = _writeSafeBatch(
            p.issuer,
            string.concat(vm.toLowercase(p.currencyName), "-approve-permit2.issuer"),
            string.concat(p.currencyName, ": approve Permit2 for the stake and seed"),
            "The Issuer Safe approves Permit2 for exactly its genesis USDC stake and rwaFiat seed",
            calls
        );
        console.log("the Issuer is a contract: import the batch in its Safe and execute it");
        console.log("Issuer Safe batch: %s", path);
    }

    /// @dev The EOA Issuer's calls: the two exact Permit2 approvals, in order, for the Issuer to send itself.
    function _writeIssuerCalls(ViFiFactory.CurrencyParams memory p, SafeBatch.Call[] memory calls) internal {
        string memory dir = string.concat(ISSUER_DIR, vm.toString(block.chainid), "/");
        vm.createDir(dir, true);
        string memory path = string.concat(dir, vm.toLowercase(p.currencyName), "-approve-permit2.json");
        string memory transactions;
        for (uint256 i = 0; i < calls.length; i++) {
            transactions = string.concat(
                transactions,
                i == 0 ? "" : ",",
                '{"to":"',
                vm.toString(calls[i].to),
                '","value":"',
                vm.toString(calls[i].value),
                '","data":"',
                vm.toString(calls[i].data),
                '"}'
            );
            console.log("call %s to:   %s", i + 1, calls[i].to);
            console.log("call %s data: %s", i + 1, vm.toString(calls[i].data));
        }
        vm.writeFile(
            path,
            string.concat(
                '{"chainId":"',
                vm.toString(block.chainid),
                '","issuer":"',
                vm.toString(p.issuer),
                '","transactions":[',
                transactions,
                "]}"
            )
        );
        console.log("the Issuer is an account: send the two calls above from its own wallet, in order");
        console.log("Issuer calls: %s", path);
    }
}
