// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockReclaimVerifier} from "src/mocks/MockReclaimVerifier.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Step 0 on Base Sepolia and Arc testnet: the escrow asset, fiat leg, and AYC venue.
/// Arc also gets a `MockReclaimVerifier`, since Reclaim has no verifier there.
/// These mocks let the rest of the sequence bind its testnet dependencies.
/// something real to bind. Everything else it rents is live on 84532 (`docs/sepolia-recon.md`).
/// @dev TESTNET-ONLY BY CONSTRUCTION: it refuses any chain whose `Deploy.networkConfig` rents a
/// real USDC or AYC vault, and every mint is open. The vault holds no strategy, so its yield is donated USDC. It mints starter
/// balances to the deployer: USDC so the float can be funded at the mainnet-sized provision,
/// and cNGN so the Issuer leg can be seeded.
///
///   make prepare-sepolia-mocks-simulate CHAIN_ID=84532 CURRENCY=ngn
///   make prepare-sepolia-mocks          CHAIN_ID=84532 CURRENCY=ngn
///
/// then pass the printed USDC and vault to `deploy-vifi` (`USDC=`, `VAULT=`), and record the fiat
/// as `rwa` in that currency file's `[currency.<chainId>]` table, which `approve-issuer` and
/// `propose-currency-admission` read.
contract PrepareSepoliaMocks is ScriptUtils {
    struct Deployment {
        MockUSDC usdc;
        MockFiat fiat;
        MockERC4626 vault;
        MockReclaimVerifier verifier;
        uint256 chainId;
    }

    /// @dev One million whole fiat units to the deployer, so the Issuer leg has a balance to
    /// seed with without a second transaction. The mint is open, so this is a convenience and
    /// not a cap.
    uint256 internal constant FIAT_STARTER = 1_000_000e6;

    /// @dev One million USDC to the deployer, so the float can be funded at the mainnet-sized
    /// provision. Open mint, so this is a convenience and not a cap.
    uint256 internal constant USDC_STARTER = 1_000_000e6;

    function run(string memory currencyConfigPath) public returns (Deployment memory deployment) {
        address deployer = msg.sender;
        string memory currencyToml = _currencyConfig(currencyConfigPath);
        (string memory name, string memory symbol, uint8 decimals) = Deploy.resolveRwaFiatMeta(currencyToml);

        // Mocks stand in only where the network config leaves a dependency to the operator: a
        // chain that rents a real USDC or AYC vault is refused rather than handed an open-mint
        // double.
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        require(network.usdc == address(0) && network.aycVault == address(0), "chain rents the real dependencies");

        console.log("chain:            %s", block.chainid);
        console.log("deployer:         %s", deployer);
        console.log("currency file:    %s", currencyConfigPath);

        vm.startBroadcast(deployer);

        MockUSDC usdc = new MockUSDC();
        MockFiat fiat = new MockFiat(name, symbol, decimals);
        MockERC4626 vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");
        usdc.mint(deployer, USDC_STARTER);
        fiat.mint(deployer, FIAT_STARTER);
        MockReclaimVerifier verifier;
        if (block.chainid == Addresses.ARC_TESTNET) verifier = new MockReclaimVerifier();
        vm.stopBroadcast();

        console.log("MockUSDC:         %s", address(usdc));
        console.log("  decimals:       %s", usdc.decimals());
        console.log("  deployer holds: %s", usdc.balanceOf(deployer));
        console.log("MockFIAT (cNGN):  %s", address(fiat));
        console.log("  decimals:       %s", fiat.decimals());
        console.log("  deployer holds: %s", fiat.balanceOf(deployer));
        console.log("MockVAULT:        %s", address(vault));
        console.log("  asset:          %s", vault.asset());
        if (address(verifier) != address(0)) {
            console.log("MockVERIFIER:     %s", address(verifier));
            console.log("  record it as Addresses.RECLAIM_VERIFIER_ARC_TESTNET");
        }
        console.log("");
        console.log("Next:");
        console.log("  make deploy-vifi CHAIN_ID=%s USDC=%s", block.chainid, address(usdc));
        console.log("  deploy-ayc-adapter VAULT=%s, then propose-list-adapter", address(vault));
        console.log("  %s [currency.%s]:", currencyConfigPath, block.chainid);
        console.log("    rwa    = \"%s\"", address(fiat));
        console.log("  then fund-float, approve-issuer, deploy-currency-hooks and propose-currency-admission");

        _writeRunReport(address(usdc), address(fiat), address(vault));

        deployment = Deployment({usdc: usdc, fiat: fiat, vault: vault, verifier: verifier, chainId: block.chainid});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address usdc, address fiat, address vault) internal {
        string memory path = _reportPath("mocks");
        vm.serializeAddress("report", "mock_usdc", usdc);
        vm.serializeAddress("report", "mock_fiat", fiat);
        vm.writeJson(vm.serializeAddress("report", "mock_vault", vault), path);
        console.log("report:           %s", path);
    }
}
