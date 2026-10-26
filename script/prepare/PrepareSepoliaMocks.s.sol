// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Step 0 on Base Sepolia: the escrow asset and the AYC venue, once per chain. They do not
/// depend on any currency, so this takes no currency file. Each currency's fiat leg is
/// `PrepareSepoliaFiat`'s, one run per currency.
/// @dev TESTNET-ONLY BY CONSTRUCTION: it refuses any chain whose `Deploy.networkConfig` rents a
/// real USDC or AYC venue, and every mint is open. The vault holds no strategy, so its yield is
/// donated USDC. It mints starter USDC to the deployer, so the float can be funded at the
/// mainnet-sized provision.
///
///   make prepare-sepolia-mocks-simulate CHAIN_ID=84532
///   make prepare-sepolia-mocks          CHAIN_ID=84532
///
/// then pass the printed USDC to `deploy-vifi` (`USDC=`) and `approve-issuer`, and the printed venue
/// to `deploy-ayc-adapter` (`VENUE=`).
contract PrepareSepoliaMocks is ScriptUtils {
    struct Deployment {
        MockUSDC usdc;
        MockERC4626 vault;
        uint256 chainId;
    }

    /// @dev One million USDC to the deployer, so the float can be funded at the mainnet-sized
    /// provision. Open mint, so this is a convenience and not a cap.
    uint256 internal constant USDC_STARTER = 1_000_000e6;

    function run() public returns (Deployment memory deployment) {
        address deployer = msg.sender;

        // Mocks stand in only where the network config leaves a dependency to the operator: a
        // chain that rents a real USDC or AYC venue is refused rather than handed an open-mint
        // double.
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        require(network.usdc == address(0) && network.aycVenue == address(0), "chain rents the real dependencies");

        console.log("chain:            %s", block.chainid);
        console.log("deployer:         %s", deployer);

        vm.startBroadcast(deployer);

        MockUSDC usdc = new MockUSDC();
        MockERC4626 vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");
        usdc.mint(deployer, USDC_STARTER);
        vm.stopBroadcast();

        console.log("MockUSDC:         %s", address(usdc));
        console.log("  decimals:       %s", usdc.decimals());
        console.log("  deployer holds: %s", usdc.balanceOf(deployer));
        console.log("MockVENUE:        %s", address(vault));
        console.log("  asset:          %s", vault.asset());
        console.log("");
        console.log("Next:");
        console.log("  make deploy-vifi CHAIN_ID=%s USDC=%s", block.chainid, address(usdc));
        console.log("  make deploy-ayc-adapter CHAIN_ID=%s CORE=<MetaVifi> VENUE=%s", block.chainid, address(vault));
        console.log("  make prepare-sepolia-fiat CHAIN_ID=%s CURRENCY=<one run per currency>", block.chainid);

        _writeRunReport(address(usdc), address(vault));

        deployment = Deployment({usdc: usdc, vault: vault, chainId: block.chainid});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address usdc, address vault) internal {
        string memory path = _reportPath("mocks");
        vm.serializeAddress("report", "mock_usdc", usdc);
        vm.writeJson(vm.serializeAddress("report", "mock_vault", vault), path);
        console.log("report:           %s", path);
    }
}
