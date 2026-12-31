// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreNext} from "test/utils/CoreNext.sol";

interface ILogicIdentity {
    function upgradeId() external view returns (DataTypes.UpgradeKind, address, address);
}

/// @notice An upgrade as the deploy and proposal scripts build it, over a real genesis on a Base fork, queued and run
/// through the genesis timelock by stand-ins for the Owner and Guardian Safes.
contract UpgradeScriptTest is Test {
    /// @dev OZ `Initializable`'s ERC-7201 slot, whose low 8 bytes are the initialized version.
    bytes32 internal constant INITIALIZABLE_SLOT = 0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00;

    string internal constant NOT_THIS_BUILD = "logic is not this build's CREATE2 deployment";

    address internal deployKey = makeAddr("deploy key");
    address internal admin;
    address internal owner;
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian;

    string internal config;
    Deploy.Genesis internal g;
    TimelockController internal timelock;
    address internal core;

    function setUp() public {
        vm.createSelectFork("base", Addresses.FORK_BLOCK);
        admin = address(new MockUSDC());
        owner = address(new MockUSDC());
        guardian = address(new MockUSDC());
        config = vm.readFile("config.toml");

        Deploy.GenesisParams memory p = _params();
        vm.startPrank(deployKey);
        g = Deploy.genesis(p, deployKey);
        vm.stopPrank();
        timelock = g.upgradeTimelock;
        core = address(g.metaVifi);
    }

    function _params() internal view returns (Deploy.GenesisParams memory p) {
        p.usdc = Addresses.USDC;
        p.rrMax = Deploy.resolveRrMax(config);
        p.appointment = VifiGovernance.Appointment({
            admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
        });
        p.executionWindow = Deploy.resolveExecutionWindow(config);
        p.pauseMax = Deploy.resolvePauseMax(config);
        p.defendWindow = Deploy.resolveDefendWindow(config);
        p.defendCapBps = Deploy.resolveDefendCapBps(config);
        p.maxGamma = Deploy.resolveMaxGamma(config);
        p.termination = Deploy.resolveTermination(config);
        p.ramp = Deploy.resolveRamp(config);
        p.upgradeDelay = Deploy.resolveUpgradeDelay(config, block.chainid);
        (p.cooldown, p.epochLength) = Deploy.vaultEpochs(config);
        (p.entryBps, p.exitBps, p.mgmtBps, p.perfBps) = Deploy.vaultFees(config);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      One per contract                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgrade_core() public {
        _upgradeOne("MetaVifi", core);
    }

    function test_upgrade_ssammHook() public {
        _upgradeOne("ssAMMHook", address(g.ssammBeacon));
    }

    function test_upgrade_varqHook() public {
        _upgradeOne("VARQHook", address(g.varqBeacon));
    }

    function test_upgrade_vpammHook() public {
        _upgradeOne("vpAMMHook", address(g.vpammBeacon));
    }

    function test_upgrade_oracleGate() public {
        _upgradeOne("OracleGate", address(g.oracleGate));
    }

    function test_upgrade_oracleZk() public {
        _upgradeOne("OracleZk", g.oracleGate.zk());
    }

    function test_upgrade_vault() public {
        _upgradeOne("VifiUSDC", address(g.vault));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       One operation                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgrade_runsTheCoreAndTheVaultInOneOperation() public {
        address coreLogic = _deploy("MetaVifi", 0);
        address vaultLogic = _deploy("VifiUSDC", 0);

        (Deploy.Upgrade[] memory u, Deploy.UpgradeOperation memory op) =
            _operation(string.concat(_entry("MetaVifi", coreLogic), ",", _entry("VifiUSDC", vaultLogic)));
        _queueAndRun(op);

        assertEq(Deploy.liveLogic(u[0].kind, core), coreLogic, "core");
        assertEq(Deploy.liveLogic(u[1].kind, address(g.vault)), vaultLogic, "vault");
    }

    function test_upgrade_aFailingSecondCallUndoesTheFirst() public {
        address coreLogic = _deploy("MetaVifi", 0);
        address vaultLogic = _deploy("VifiUSDC", 0);
        // The vault is initialized, so a second initialize reverts.
        bytes memory data = abi.encodeWithSignature("initialize(uint64,uint64)", 1 days, 2 days);
        (Deploy.Upgrade[] memory u, Deploy.UpgradeOperation memory op) = _operation(
            string.concat(_entry("MetaVifi", coreLogic), ",", _entry("VifiUSDC", vaultLogic), ":", vm.toString(data))
        );
        _send(owner, op.schedule);
        vm.warp(timelock.getTimestamp(op.id));

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        _send(guardian, op.execute);

        assertEq(Deploy.liveLogic(u[0].kind, core), u[0].previous, "the core kept its logic");
        assertTrue(timelock.isOperationPending(op.id), "the operation still waits");
    }

    /// @dev Logic of a later version, with a migration as the data of its upgrade.
    function test_upgrade_runsAMigrationWithTheUpgrade() public {
        Deploy.TerminationBounds memory t = Deploy.resolveTermination(config);
        CoreNext.Limits memory limits = CoreNext.Limits({
            pauseMax: Deploy.resolvePauseMax(config),
            defendWindow: Deploy.resolveDefendWindow(config),
            termination: MetaVifi.TerminationParams({
                thetaMinFloor: t.thetaMinFloor,
                thetaMinCeiling: t.thetaMinCeiling,
                graceWindow: t.graceWindow,
                graceWindowFloor: t.graceWindowFloor,
                graceWindowCeiling: t.graceWindowCeiling,
                pendingLossWindow: t.pendingLossWindow
            })
        });
        address next = address(new CoreNext(address(g.governance), limits, address(timelock)));
        bytes memory data = abi.encodeCall(CoreNext.initializeNewValue, (7));

        (, Deploy.UpgradeOperation memory op) =
            _operation(string.concat(_entry("MetaVifi", next), ":", vm.toString(data)));
        _queueAndRun(op);

        assertEq(uint64(uint256(vm.load(core, INITIALIZABLE_SLOT))), 2, "the migration ran");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Cancel and return                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgrade_eitherSafeCancelsAndTheSameUpgradeQueuesAgain() public {
        string memory upgrade = _entry("MetaVifi", _deploy("MetaVifi", 0));
        (, Deploy.UpgradeOperation memory op) = _operation(upgrade);
        SafeBatch.Call memory cancel =
            SafeBatch.Call({to: address(timelock), value: 0, data: abi.encodeCall(TimelockController.cancel, (op.id))});

        address[2] memory safes = [owner, guardian];
        for (uint256 i = 0; i < safes.length; i++) {
            _send(owner, op.schedule);
            _send(safes[i], cancel);
            assertFalse(timelock.isOperation(op.id), "cancelled");
        }

        (, Deploy.UpgradeOperation memory again) = _operation(upgrade);
        assertEq(again.id, op.id, "the same id");
        _queueAndRun(again);
    }

    function test_upgrade_anOperationThatRanTakesTheNextSalt() public {
        address logic = _deploy("MetaVifi", 0);
        string memory forward = _entry("MetaVifi", logic);
        (Deploy.Upgrade[] memory u, Deploy.UpgradeOperation memory first) = _operation(forward);
        _queueAndRun(first);

        // Back to the genesis logic, then forward again: the same calls as the first operation.
        (, Deploy.UpgradeOperation memory back) = _operation(_entry("MetaVifi", u[0].previous));
        _queueAndRun(back);
        (, Deploy.UpgradeOperation memory second) = _operation(forward);

        assertNotEq(second.id, first.id, "a new id");
        _queueAndRun(second);
        assertEq(Deploy.liveLogic(u[0].kind, core), logic);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Input refusals                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function parse(string calldata upgrade) external view {
        Deploy.parseUpgrades(core, upgrade);
    }

    function test_parseUpgrades_refusals() public {
        address logic = _deploy("MetaVifi", 0);
        address live = Deploy.liveLogic(DataTypes.UpgradeKind.Unset, core);

        _assertRefused(_entry("ViFiFactory", logic), "upgrade name");
        _assertRefused("", "upgrade entry");
        _assertRefused("MetaVifi", "upgrade entry");
        _assertRefused(string.concat(_entry("MetaVifi", logic), ":0x:0x"), "upgrade entry");
        _assertRefused(_entry("MetaVifi", makeAddr("no code")), "logic has no code");
        _assertRefused(_entry("MetaVifi", live), "logic already runs");
        _assertRefused(string.concat(_entry("ssAMMHook", logic), ":0x"), "a hook takes no data");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The address recompute                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function check(string calldata name, address logic, uint256 startSalt) external view {
        Deploy.checkUpgradeLogic(Deploy.upgradeKind(name), logic, core, config, startSalt);
    }

    function test_checkUpgradeLogic_searchesFromStartSaltOn() public {
        address logic = _deploy("MetaVifi", 5);

        this.check("MetaVifi", logic, 0);
        this.check("MetaVifi", logic, 5);
        vm.expectRevert(bytes(NOT_THIS_BUILD));
        this.check("MetaVifi", logic, 6);
    }

    function test_checkUpgradeLogic_refusesACopyOfTheSsammLogic() public {
        _assertCopyRefused("ssAMMHook");
    }

    function test_checkUpgradeLogic_refusesACopyOfTheVarqLogic() public {
        _assertCopyRefused("VARQHook");
    }

    function test_checkUpgradeLogic_refusesACopyOfTheVpammLogic() public {
        _assertCopyRefused("vpAMMHook");
    }

    function test_checkUpgradeLogic_refusesTheLogicOfAnotherContract() public {
        address logic = _deploy("VARQHook", 0);

        vm.expectRevert(bytes(NOT_THIS_BUILD));
        this.check("ssAMMHook", logic, 0);
    }

    function test_checkUpgradeLogic_refusesAVaultLogicWithGovernanceAndPoolManagerSwapped() public {
        _assertSwappedRefused("VifiUSDC");
    }

    function test_checkUpgradeLogic_refusesAGateLogicWithGovernanceAndPoolManagerSwapped() public {
        _assertSwappedRefused("OracleGate");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _deploy(string memory name, uint256 startSalt) internal returns (address) {
        return Deploy.deployUpgradeLogic(Deploy.upgradeKind(name), core, config, startSalt);
    }

    function _entry(string memory name, address logic) internal pure returns (string memory) {
        return string.concat(name, ":", vm.toString(logic));
    }

    function _operation(string memory upgrade)
        internal
        view
        returns (Deploy.Upgrade[] memory u, Deploy.UpgradeOperation memory op)
    {
        u = Deploy.parseUpgrades(core, upgrade);
        op = Deploy.upgradeOperation(timelock, Deploy.upgradeCalls(u));
    }

    /// @dev Sends `c` as `safe` and passes its revert on.
    function _send(address safe, SafeBatch.Call memory c) internal {
        vm.prank(safe);
        (bool ok, bytes memory ret) = c.to.call(c.data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 0x20), mload(ret))
            }
        }
    }

    function _queueAndRun(Deploy.UpgradeOperation memory op) internal {
        _send(owner, op.schedule);
        vm.warp(timelock.getTimestamp(op.id) - 1);
        vm.prank(guardian);
        vm.expectRevert(
            abi.encodeWithSelector(
                TimelockController.TimelockUnexpectedOperationState.selector,
                op.id,
                bytes32(1 << uint8(TimelockController.OperationState.Ready))
            )
        );
        (bool early,) = op.execute.to.call(op.execute.data);
        assertTrue(early, "refused one second early");

        vm.warp(timelock.getTimestamp(op.id));
        _send(guardian, op.execute);
        assertTrue(timelock.isOperationDone(op.id), "done");
    }

    function _upgradeOne(string memory name, address target) internal {
        address logic = _deploy(name, 0);
        (Deploy.Upgrade[] memory u, Deploy.UpgradeOperation memory op) = _operation(_entry(name, logic));
        assertEq(u[0].target, target, "the proxy or beacon that genesis deployed");
        this.check(name, logic, 0);
        _assertSameCode(u[0].kind, logic, u[0].previous);

        _queueAndRun(op);

        assertEq(Deploy.liveLogic(u[0].kind, target), logic, "the new logic runs");
    }

    /// @dev One build and one set of constructor arguments give one code, apart from the address that each logic
    /// holds of itself. So a wrong argument shows here, also where it has no getter.
    function _assertSameCode(DataTypes.UpgradeKind kind, address logic, address genesisLogic) internal view {
        bytes memory code = logic.code;
        _replace(code, logic, genesisLogic);
        // The vault's code also holds its permit domain, a hash of its own address.
        if (kind == DataTypes.UpgradeKind.Vault) {
            _replaceWord(code, IERC20Permit(logic).DOMAIN_SEPARATOR(), IERC20Permit(genesisLogic).DOMAIN_SEPARATOR());
        }
        assertEq(keccak256(code), keccak256(genesisLogic.code), "the constructor arguments of genesis");
    }

    function _replaceWord(bytes memory code, bytes32 from, bytes32 to) internal pure {
        for (uint256 i = 0; i + 32 <= code.length; i++) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 0x20), i))
            }
            if (word != from) continue;
            assembly ("memory-safe") {
                mstore(add(add(code, 0x20), i), to)
            }
        }
    }

    function _assertRefused(string memory upgrade, string memory reason) internal {
        vm.expectRevert(bytes(reason));
        this.parse(upgrade);
    }

    /// @dev The same code at another address: only where the address comes from tells them apart.
    function _assertCopyRefused(string memory name) internal {
        address logic = _deploy(name, 0);
        address copy = makeAddr("a copy");
        vm.etch(copy, logic.code);

        this.check(name, logic, 0);
        vm.expectRevert(bytes(NOT_THIS_BUILD));
        this.check(name, copy, 0);
    }

    /// @dev Neither value has a getter, so this logic names the right kind, core and address, and the timelock
    /// runs it.
    function _assertSwappedRefused(string memory name) internal {
        address logic = _deploy(name, 0);
        address swapped = makeAddr("swapped");
        bytes memory code = logic.code;
        address placeholder = makeAddr("placeholder");
        _replace(code, logic, swapped);
        assertGt(_replace(code, address(g.governance), placeholder), 0, "the code holds the governance");
        assertGt(_replace(code, Addresses.POOL_MANAGER, address(g.governance)), 0, "and the PoolManager");
        _replace(code, placeholder, Addresses.POOL_MANAGER);
        vm.etch(swapped, code);

        (, address namedCore, address namedLogic) = ILogicIdentity(swapped).upgradeId();
        assertEq(namedCore, core);
        assertEq(namedLogic, swapped);
        uint256 snapshot = vm.snapshotState();
        (, Deploy.UpgradeOperation memory op) = _operation(_entry(name, swapped));
        _queueAndRun(op);
        vm.revertToState(snapshot);

        vm.expectRevert(bytes(NOT_THIS_BUILD));
        this.check(name, swapped, 0);
    }

    /// @dev Writes `to` over every occurrence of the 20 bytes of `from`, and counts them.
    function _replace(bytes memory code, address from, address to) internal pure returns (uint256 found) {
        for (uint256 i = 0; i + 20 <= code.length; i++) {
            uint256 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 0x20), i))
            }
            if (address(uint160(word >> 96)) != from) continue;
            assembly ("memory-safe") {
                mstore(add(add(code, 0x20), i), or(shl(96, to), and(word, 0xffffffffffffffffffffffff)))
            }
            found++;
        }
    }
}
