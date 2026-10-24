// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice The Issuer approves Permit2 for exactly its genesis USDC stake and rwaFiat seed, ahead
/// of signing the permit (`sign-issuer-permit`). The Issuer's own transaction, signed by the
/// currency file's `issuer`.
/// @dev THE APPROVALS ALONE MOVE NOTHING (#235). `VifiKeeper.createCurrency` pulls both only
/// through Permit2 against the Issuer's signature over the exact currency, so these allowances can
/// be spent only by a permit the Issuer signed. They stay exact anyway: the stake is
/// `GenesisMath.issuerUsdc` (issue #336) and the seed is `Deploy.seedAmountAtGenesis`, exact because the
/// admission batch creates the currency in the same transaction that registers the gate at
/// `genesis_rate`.
/// @dev NEEDS NO HOOKS, so it can run any time before admission; the permit cannot, since it signs
/// the hook addresses.
/// @dev MINTS ONLY ON A MOCK CHAIN. On a chain `Deploy.mockMintChain` allow-lists (Base Sepolia,
/// whose USDC and rwaFiat legs are open-mint mocks) a short balance is topped up; anywhere else a
/// short balance is refused, since a real Issuer funds its own legs.
/// @dev `usdc` follows `deploy-vifi`'s rule: required where the network maps none (Base Sepolia),
/// refused where it does.
/// @dev A CONTRACT ISSUER (A SAFE) GETS A BATCH, NOT A TRANSACTION. The script sends nothing and
/// writes the same calls to `output/safe/<chainId>/<currency>-approve-permit2.issuer.json` for the
/// Safe's owners to import and sign. Run it with no Issuer keystore.
///
///   make approve-issuer CURRENCY=ttd CHAIN_ID=84532 USDC=0x...
contract ApproveIssuer is ScriptUtils {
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

        if (p.issuer.code.length != 0) {
            _writeSafeApproval(p, stake, seed);
            return;
        }
        _requireSigner(p.issuer, "issuer");
        vm.startBroadcast(p.issuer);
        if (stake.balance < stake.amount) MockUSDC(usdc).mint(p.issuer, stake.amount - stake.balance);
        if (seed.balance < seed.amount) MockFiat(p.rwaFiat).mint(p.issuer, seed.amount - seed.balance);
        IERC20(usdc).approve(Addresses.PERMIT2, stake.amount);
        IERC20(p.rwaFiat).approve(Addresses.PERMIT2, seed.amount);
        vm.stopBroadcast();

        console.log("approved Permit2: %s", Addresses.PERMIT2);
        console.log("  USDC exactly:   %s", stake.amount);
        console.log("  rwa exactly:    %s", seed.amount);
    }

    /// @dev One leg's token, exact amount and the Issuer's balance. A short balance is refused
    /// off a mock chain.
    function _leg(address token, uint256 amount, address issuer) internal view returns (Leg memory leg) {
        leg = Leg({token: token, amount: amount, balance: IERC20(token).balanceOf(issuer)});
        require(leg.balance >= amount || Deploy.mockMintChain(block.chainid), "issuer balance");
    }

    /// @dev The Safe Issuer's batch: the mock top-ups when short, then the two exact Permit2
    /// approvals.
    function _writeSafeApproval(ViFiFactory.CurrencyParams memory p, Leg memory stake, Leg memory seed) internal {
        uint256 n = 2;
        if (stake.balance < stake.amount) ++n;
        if (seed.balance < seed.amount) ++n;
        SafeBatch.Call[] memory calls = new SafeBatch.Call[](n);
        uint256 i;
        if (stake.balance < stake.amount) {
            calls[i++] =
                SafeBatch.Call(stake.token, 0, abi.encodeCall(MockUSDC.mint, (p.issuer, stake.amount - stake.balance)));
        }
        if (seed.balance < seed.amount) {
            calls[i++] =
                SafeBatch.Call(seed.token, 0, abi.encodeCall(MockFiat.mint, (p.issuer, seed.amount - seed.balance)));
        }
        calls[i++] = SafeBatch.Call(stake.token, 0, abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, stake.amount)));
        calls[i] = SafeBatch.Call(seed.token, 0, abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, seed.amount)));
        string memory path = _writeSafeBatch(
            p.issuer,
            string.concat(vm.toLowercase(p.currencyName), "-approve-permit2.issuer"),
            string.concat(p.currencyName, ": approve Permit2 for the stake and seed"),
            "The Issuer Safe approves Permit2 for exactly its genesis USDC stake and rwaFiat seed",
            calls
        );
        console.log("the Issuer is a contract: nothing sent");
        console.log("Issuer Safe batch: %s", path);
    }
}
