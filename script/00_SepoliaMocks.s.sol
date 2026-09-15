// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/Addresses.sol";
import {MockAggregator} from "src/mocks/MockAggregator.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice The three dependencies Base Sepolia does not have, deployed so the rest of the
/// sequence has something real to bind: the fiat leg, the NGN/USD feed, and the AYC venue.
/// Step 0, before `DeployVifi`.
/// @dev WHY THIS EXISTS RATHER THAN `Addresses` ROWS. The testnet is meant to be the mainnet
/// sequence against rented infrastructure, and the recon (`docs/sepolia-recon.md`) found that
/// is possible for the v4 pair, USDC and the Yearn pair, which is why they stay constants.
/// These three are the exceptions, each for a stated reason: the real cNGN exists on 84532 but
/// its mint is permissioned and refuses even its own `owner()` (§2); Chainlink publishes nine
/// feeds there and NGN is not among them (§1); and there is Morpho Blue but no MetaMorpho
/// factory, so no curated vault to rent (§4). Everything downstream treats these exactly as
/// the mainnet rows: `ChainlinkRateSource`, `ERC4626Adapter` and `createCurrency` take all
/// three as ordinary constructor or registration arguments.
/// @dev TESTNET-ONLY BY CONSTRUCTION. The script refuses any chain but Base Sepolia, and the
/// mocks themselves are marked non-production in their own headers. The two properties that
/// make them unusable on a real chain are the open `mint` on the fiat leg and the settable
/// feed answer, both of which are what an unattended testnet needs.
///
/// # What this leaves the operator
///
/// - **The fiat mock has an open `mint`.** The script mints a starter balance to the deployer
///   so the Issuer leg can be seeded; anyone can mint more, which is the point of a testnet
///   faucet token.
/// - **The feed never goes stale.** `autoRefresh` is true, so `latestRoundData` stamps
///   `block.timestamp` and the 2-day `maxAge` in `ChainlinkRateSource` cannot fire. `setAnswer`
///   retunes the rate; the mainnet-shaped (stale-able) deployment is `autoRefresh = false`,
///   used by tests that need to drive `StaleRate`.
/// - **The vault holds no strategy.** Its yield is USDC someone transfers to it, which is
///   enough to drive `markYield` and the `maxGainBps` ceiling. Its `maxWithdraw` is honest,
///   unlike the mainnet Morpho vault's measured zero.
///
/// # What an operator types
///
///   make deploy-mocks-simulate CHAIN_ID=84532
///   make deploy-mocks          CHAIN_ID=84532
///
/// then passes the three printed addresses to steps 2 and 3:
///
///   make enroll-ayc      CORE=0x... CHAIN_ID=84532 VAULT=0x...
///   make create-currency FACTORY=0x... CHAIN_ID=84532 FIAT=0x... FEED=0x...
///
/// Libraries: none of the three mocks links against anything, and this script embeds no
/// first-party creation code, so forge deploys no libraries for it.
contract DeploySepoliaMocks is Script {
    struct Deployment {
        MockFiat fiat;
        MockAggregator feed;
        MockERC4626 vault;
        uint256 chainId;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @dev The answer the mock opens at, 8 dp, in the same direction as the mainnet feed:
    /// USD per NGN. 75,576 is what the mainnet `NGN / USD` aggregator answered when the recon
    /// probed it (≈1,323 NGN/USD), so a fresh testnet opens at the rate the POC's own fixtures
    /// were built around. `setAnswer` retunes it afterwards.
    int256 internal constant NGN_USD_OPEN = 75_576;

    /// @dev The real cNGN is 6 dp, and `SSAMMHook` scales the fiat leg by `10 ** (18 - dp)`.
    /// A mock at another width seeds the stable pool at the wrong price and the failure is a
    /// wrong number rather than a revert.
    uint8 internal constant FIAT_DECIMALS = 6;

    /// @dev One million whole fiat units to the deployer, so the Issuer leg has a balance to
    /// seed with without a second transaction. The mint is open, so this is a convenience and
    /// not a cap.
    uint256 internal constant FIAT_STARTER = 1_000_000e6;

    function run() public returns (Deployment memory deployment) {
        address owner = Deploy.resolveOwner(vm.readFile(CONFIG_PATH));

        // The one chain gate in the repo that refuses rather than resolves: these contracts
        // are mocks, so there is no other chain they are correct on.
        require(block.chainid == Addresses.BASE_SEPOLIA, "sepolia only");
        require(msg.sender == owner, "sender");

        console.log("chain:            %s", block.chainid);
        console.log("owner / deployer: %s", owner);
        console.log("USDC (sepolia):   %s", Addresses.usdc());

        vm.startBroadcast(owner);
        MockFiat fiat = new MockFiat("cNGN", "cNGN", FIAT_DECIMALS);
        MockAggregator feed = new MockAggregator(8, NGN_USD_OPEN, true);
        MockERC4626 vault = new MockERC4626(IERC20(Addresses.usdc()), "Mock Yield USDC", "myUSDC");
        fiat.mint(owner, FIAT_STARTER);
        vm.stopBroadcast();

        console.log("MockFiat (cNGN):  %s", address(fiat));
        console.log("  decimals:       %s", fiat.decimals());
        console.log("  deployer holds: %s", fiat.balanceOf(owner));
        console.log("MockAggregator:   %s", address(feed));
        (, int256 answer,,,) = feed.latestRoundData();
        console.log("  answer (8dp):   %s", answer);
        console.log("MockERC4626:      %s", address(vault));
        console.log("  asset:          %s", vault.asset());
        console.log("");
        console.log("Next:");
        console.log("  make enroll-ayc      CORE=<MetaVifi> CHAIN_ID=84532 VAULT=%s", address(vault));
        console.log(
            "  make create-currency FACTORY=<ViFiFactory> CHAIN_ID=84532 FIAT=%s FEED=%s", address(fiat), address(feed)
        );

        _writeRunReport(address(fiat), address(feed), address(vault));

        deployment = Deployment({fiat: fiat, feed: feed, vault: vault, chainId: block.chainid});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address fiat, address feed, address vault) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "mocks.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "mock_fiat", fiat);
        vm.serializeAddress("report", "mock_feed", feed);
        vm.writeJson(vm.serializeAddress("report", "mock_vault", vault), path);
        console.log("report:           %s", path);
    }
}
