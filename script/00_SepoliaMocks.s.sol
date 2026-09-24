// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockAggregator} from "src/mocks/MockAggregator.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Step 0 on Base Sepolia: the four dependencies that chain does not have — the escrow
/// asset, the fiat leg, the NGN/USD feed and the AYC venue — so the rest of the sequence has
/// something real to bind. Everything else it rents is live on 84532 (`docs/sepolia-recon.md`).
/// @dev TESTNET-ONLY BY CONSTRUCTION: it refuses any chain whose `Deploy.networkConfig` rents a
/// real USDC or AYC vault, every mint is open, and the feed's `autoRefresh` keeps it from ever
/// going stale. The vault holds no strategy, so its yield is donated USDC. It mints starter
/// balances to the deployer: USDC so the float can be funded at the mainnet-sized provision,
/// and cNGN so the Issuer leg can be seeded.
///
///   make deploy-mocks-simulate CHAIN_ID=84532 CURRENCY=ngn
///   make deploy-mocks          CHAIN_ID=84532 CURRENCY=ngn
///
/// then pass the printed USDC and vault to `deploy-vifi` (`USDC=`) and `enroll-ayc` (`VAULT=`),
/// and record the fiat and feed as `rwa` / `oracle` in that currency file's
/// `[currency.<chainId>]` table, which `create-currency` reads.
contract DeploySepoliaMocks is Script {
    struct Deployment {
        MockUSDC usdc;
        MockFiat fiat;
        MockAggregator feed;
        MockERC4626 vault;
        uint256 chainId;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @dev The feed's decimals, 8, in the same direction as the mainnet feeds (USD per fiat
    /// unit). The ANSWER it opens at is a config value, not a constant here: the currency file's
    /// `[currency.<chainId>].oracle_open`, read through `Deploy.resolveOracleOpen`. `setAnswer`
    /// retunes it afterwards.
    uint8 internal constant FEED_DECIMALS = 8;

    /// @dev One million whole fiat units to the deployer, so the Issuer leg has a balance to
    /// seed with without a second transaction. The mint is open, so this is a convenience and
    /// not a cap.
    uint256 internal constant FIAT_STARTER = 1_000_000e6;

    /// @dev One million USDC to the deployer, so the float can be funded at the mainnet-sized
    /// provision. Open mint, so this is a convenience and not a cap.
    uint256 internal constant USDC_STARTER = 1_000_000e6;

    function run(string memory currencyConfigPath) public returns (Deployment memory deployment) {
        address owner = Deploy.resolveOwner(vm.readFile(CONFIG_PATH));
        require(vm.exists(currencyConfigPath), "currency config");
        string memory currencyToml = vm.readFile(currencyConfigPath);
        int256 open = Deploy.resolveOracleOpen(currencyToml, block.chainid);
        (string memory name, string memory symbol, uint8 decimals) = Deploy.resolveRwaFiatMeta(currencyToml);

        // Mocks stand in only where the network config leaves a dependency to the operator: a
        // chain that rents a real USDC or AYC vault is refused rather than handed an open-mint
        // double.
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        require(network.usdc == address(0) && network.aycVault == address(0), "chain rents the real dependencies");
        require(msg.sender == owner, "script broadcaster is not owner");

        console.log("chain:            %s", block.chainid);
        console.log("owner / deployer: %s", owner);
        console.log("currency file:    %s", currencyConfigPath);

        vm.startBroadcast(owner);

        MockUSDC usdc = new MockUSDC();
        MockFiat fiat = new MockFiat(name, symbol, decimals);
        MockAggregator feed = new MockAggregator(FEED_DECIMALS, open, true);
        MockERC4626 vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");
        usdc.mint(owner, USDC_STARTER);
        fiat.mint(owner, FIAT_STARTER);
        vm.stopBroadcast();

        console.log("MockUSDC:         %s", address(usdc));
        console.log("  decimals:       %s", usdc.decimals());
        console.log("  deployer holds: %s", usdc.balanceOf(owner));
        console.log("MockFIAT (cNGN):  %s", address(fiat));
        console.log("  decimals:       %s", fiat.decimals());
        console.log("  deployer holds: %s", fiat.balanceOf(owner));
        console.log("MockFEED:         %s", address(feed));
        (, int256 answer,,,) = feed.latestRoundData();
        console.log("  answer (8dp):   %s", answer);
        console.log("MockVAULT:        %s", address(vault));
        console.log("  asset:          %s", vault.asset());
        console.log("");
        console.log("Next:");
        console.log("  make deploy-vifi     CHAIN_ID=84532 USDC=%s", address(usdc));
        console.log("  make enroll-ayc      CORE=<MetaVifi> CHAIN_ID=84532 VAULT=%s", address(vault));
        console.log("  %s [currency.%s]:", currencyConfigPath, block.chainid);
        console.log("    rwa    = \"%s\"", address(fiat));
        console.log("    oracle = \"%s\"", address(feed));
        console.log("    oracle_open = %s", uint256(open));
        console.log("    premium = O_R / 20, O_R = 1e26 / %s", uint256(open));
        console.log("  make create-currency CURRENCY=<name> FACTORY=<ViFiFactory> CHAIN_ID=84532");

        _writeRunReport(address(usdc), address(fiat), address(feed), address(vault));

        deployment = Deployment({usdc: usdc, fiat: fiat, feed: feed, vault: vault, chainId: block.chainid});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address usdc, address fiat, address feed, address vault) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "mocks.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "mock_usdc", usdc);
        vm.serializeAddress("report", "mock_fiat", fiat);
        vm.serializeAddress("report", "mock_feed", feed);
        vm.writeJson(vm.serializeAddress("report", "mock_vault", vault), path);
        console.log("report:           %s", path);
    }
}
