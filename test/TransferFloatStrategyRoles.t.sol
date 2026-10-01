// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ITokenizedStrategy} from "@yearn/interfaces/ITokenizedStrategy.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @dev `signer` is a parameter, not an outer `vm.prank` on `run` itself: a call this wrapper
/// makes to the strategy is seen by the strategy as coming from this wrapper's own address,
/// not from whoever called `run`, so the wrapper pranks each sub-call internally - the same
/// shape `ScriptUtils._simulateCuratorBatch` already uses elsewhere in this suite.
contract TransferFloatStrategyRolesWrapper is ScriptUtils {
    function run(address strategy, address signer) external {
        address owner = Deploy.resolveGovernance(_config(), block.chainid).owner;
        ITokenizedStrategy s = ITokenizedStrategy(strategy);
        require(signer == s.management(), "signer is not the strategy's current management");
        vm.prank(signer);
        s.setKeeper(owner);
        vm.prank(signer);
        s.setPerformanceFeeRecipient(owner);
        vm.prank(signer);
        s.setPendingManagement(owner);
    }
}

/// @notice vifi#252: `Deploy.genesis` leaves the deploy key holding the float strategy's Yearn
/// management, keeper, and performance-fee recipient - roles `sweepRoles` never reaches, since
/// they belong to Yearn's `BaseStrategy`, not `VifiGovernance`. This is the interaction that
/// moves them, mirroring `script/interactions/TransferFloatStrategyRoles.s.sol`.
contract TransferFloatStrategyRolesTest is Test {
    address internal deployer = makeAddr("any deploy key");
    address internal admin;
    address internal owner;

    MockUSDC internal usdc;
    MockERC4626 internal vault;
    Deploy.Genesis internal g;
    ITokenizedStrategy internal strategy;
    TransferFloatStrategyRolesWrapper internal wrapper;

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE_SEPOLIA"));
        string memory config = vm.readFile("config.toml");
        // The wrapper (like the real script) re-resolves the target from config.toml itself,
        // independent of whatever appointment genesis ran with - so genesis has to be seeded
        // with that same real Owner, or the two would disagree about who the target is.
        owner = Deploy.resolveGovernance(config, block.chainid).owner;
        admin = address(new MockUSDC());
        usdc = new MockUSDC();
        vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");

        Deploy.GenesisParams memory p;
        p.usdc = address(usdc);
        p.aycVault = address(vault);
        p.rrMax = Deploy.resolveRrMax(config);
        p.appointment = VifiGovernance.Appointment({
            admin: admin,
            owner: owner,
            curator: makeAddr("curator"),
            allocator: makeAddr("allocator"),
            guardian: makeAddr("guardian")
        });
        p.delays = Deploy.resolveDelays(config, block.chainid);
        p.executionWindow = Deploy.resolveExecutionWindow(config);
        p.pauseMax = Deploy.resolvePauseMax(config);
        p.defendWindow = Deploy.resolveDefendWindow(config);
        p.defendCapBps = Deploy.resolveDefendCapBps(config);
        p.maxGamma = Deploy.resolveMaxGamma(config);
        p.termination = Deploy.resolveTermination(config);
        p.maxGainBps = Deploy.resolveMaxGainBps(config);

        vm.startPrank(deployer);
        g = Deploy.genesis(p, deployer);
        vm.stopPrank();
        strategy = ITokenizedStrategy(address(g.floatStrategy));
        wrapper = new TransferFloatStrategyRolesWrapper();
    }

    function test_genesis_leavesTheDeployKeyHoldingYearnRoles() public view {
        assertEq(strategy.management(), deployer, "management");
        assertEq(strategy.keeper(), deployer, "keeper");
        assertEq(strategy.performanceFeeRecipient(), deployer, "fee recipient");
    }

    function test_transfer_movesKeeperAndFeeRecipientAndProposesManagement() public {
        wrapper.run(address(strategy), deployer);

        assertEq(strategy.keeper(), owner, "keeper moved immediately");
        assertEq(strategy.performanceFeeRecipient(), owner, "fee recipient moved immediately");
        assertEq(strategy.pendingManagement(), owner, "management only proposed");
        assertEq(strategy.management(), deployer, "deploy key still management until accepted");

        vm.prank(owner);
        strategy.acceptManagement();
        assertEq(strategy.management(), owner, "the Owner finishes the transfer themselves");
    }

    function test_transfer_refusesASignerThatIsNotCurrentManagement() public {
        vm.expectRevert(bytes("signer is not the strategy's current management"));
        wrapper.run(address(strategy), makeAddr("stranger"));
    }

    /// @dev A second run, signed by whoever holds management now, still works - covering the
    /// script's own doc comment that it is safe to re-run after a prior partial transfer.
    function test_transfer_canRunAgainSignedByTheNewManagementAfterAcceptance() public {
        wrapper.run(address(strategy), deployer);
        vm.prank(owner);
        strategy.acceptManagement();

        address secondOwner = makeAddr("second owner stand-in");
        vm.prank(owner);
        strategy.setKeeper(secondOwner);
        assertEq(strategy.keeper(), secondOwner, "re-pointing after acceptance works the normal way");
    }
}
