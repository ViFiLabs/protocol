// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {BeaconProxy} from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {MockHookLogic, MockHookLogicV2, ListingProbe, SeededBeaconProxy} from "test/utils/BeaconHookMocks.sol";
import {PlainLogic} from "test/utils/UpgradeMocks.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {IHookBeacon} from "src/interfaces/IHookBeacon.sol";
import {IHookLogic} from "src/interfaces/IHookLogic.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The hook beacon over a live core and the Base PoolManager, with a mock hook behind it. This test
/// contract is the core's upgrader
contract HookBeaconTest is ForkFixture, IUnlockCallback {
    DataTypes.UpgradeKind internal constant KIND = DataTypes.UpgradeKind.ssAMMHook;
    // beforeInitialize and beforeAddLiquidity, the callbacks the mock hook declares
    uint160 internal constant FLAGS = uint160(Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG);
    uint256 internal constant FLAG_BITS = 14;

    // Fixed addresses, so the mined salts and the gas records do not move with this contract's nonce
    address internal constant BEACON = address(0xbeAc000000000000000000000000000000000001);
    uint160 internal constant LOGIC_PREFIX = 0x1111;
    uint160 internal constant V2_PREFIX = 0x2222;
    uint160 internal constant OTHER_PREFIX = 0x3333;

    MetaVifi internal meta;
    HookBeacon internal beacon;
    address internal logic;
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        logic = _logicAt(LOGIC_PREFIX, "MockHookLogic", address(meta), KIND);
        deployCodeTo("src/hooks/HookBeacon.sol:HookBeacon", abi.encode(meta, KIND, FLAGS, logic), BEACON);
        beacon = HookBeacon(BEACON);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_constructor_recordsTheLogic() public {
        vm.expectEmit();
        emit IHookBeacon.Upgraded(logic);
        HookBeacon fresh = new HookBeacon(address(meta), KIND, FLAGS, logic);

        assertEq(fresh.implementation(), logic, "implementation");
    }

    function test_constructor_revertsForLogicOfAnotherKind() public {
        address other = _logicAt(OTHER_PREFIX, "MockHookLogic", address(meta), DataTypes.UpgradeKind.VARQHook);
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, DataTypes.UpgradeKind.VARQHook));
        new HookBeacon(address(meta), KIND, FLAGS, other);
    }

    function test_constructor_revertsForLogicOfAnotherCore() public {
        MetaVifi other = _deployGovernedCore(RR_MAX);
        address next = _logicAt(OTHER_PREFIX, "MockHookLogic", address(other), KIND);
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        new HookBeacon(address(meta), KIND, FLAGS, next);
    }

    /// @dev A proxy at an address with the right flags still answers with its logic's address
    function test_constructor_revertsForAProxyOfMatchingLogic() public {
        address proxy = _flagged(OTHER_PREFIX, FLAGS);
        deployCodeTo(
            "ERC1967Proxy.sol:ERC1967Proxy",
            abi.encode(logic, abi.encodeCall(IHookLogic.initialize, (bytes("")))),
            proxy
        );
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__DelegatedLogic.selector, logic));
        new HookBeacon(address(meta), KIND, FLAGS, proxy);
    }

    function test_constructor_revertsForLogicWithAnyFlagFlipped() public {
        for (uint256 bit = 0; bit < FLAG_BITS; bit++) {
            address next = _plainLogicAt(FLAGS ^ uint160(1 << bit));
            vm.expectRevert(abi.encodeWithSelector(Errors.HookBeacon__WrongFlags.selector, next));
            new HookBeacon(address(meta), KIND, FLAGS, next);
        }
    }

    function test_constructor_revertsForAnAccountWithNoCode() public {
        vm.expectRevert(bytes(""));
        new HookBeacon(address(meta), KIND, FLAGS, _flagged(OTHER_PREFIX, FLAGS));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            deploy                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_deploy_listsAProxyOfTheBeaconAndInitializesIt() public {
        bytes memory config = abi.encode(uint256(7));
        (bytes32 salt, address predicted) = _mine(config);

        vm.expectEmit(address(beacon));
        emit IHookBeacon.ProxyDeployed(predicted, salt);
        vm.prank(stranger);
        address proxy = beacon.deploy(salt, config);

        assertEq(proxy, predicted, "the address the salt was mined for");
        assertTrue(beacon.isProxy(proxy), "listed");
        assertEq(MockHookLogic(proxy).config(), config, "config");
        assertEq(MockHookLogic(proxy).initializedBy(), address(beacon), "the beacon makes the call");
        assertEq(MockHookLogic(proxy).version(), 1, "runs the beacon's logic");
        assertEq(MockHookLogic(logic).config(), bytes(""), "the logic's own storage stays empty");
        assertEq(_beaconSlotOf(proxy), address(beacon), "ERC-1967 beacon slot");
    }

    function test_deploy_returnsTheListedProxyWithoutAnotherCall() public {
        bytes memory config = abi.encode(uint256(7));
        (bytes32 salt,) = _mine(config);
        address first = beacon.deploy(salt, config);

        vm.recordLogs();
        vm.prank(stranger);
        address second = beacon.deploy(salt, config);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(second, first, "one proxy");
        assertEq(logs.length, 0, "nothing deployed and nothing initialized");
    }

    /// @dev The address does not depend on the logic
    function test_deploy_returnsTheSameProxyAfterAnUpgrade() public {
        bytes memory config = abi.encode(uint256(7));
        (bytes32 salt,) = _mine(config);
        address first = beacon.deploy(salt, config);
        beacon.upgradeTo(_v2());

        assertEq(beacon.deploy(salt, config), first, "one proxy");
    }

    function test_deploy_revertsForASaltWithoutTheFlags() public {
        bytes memory config = abi.encode(uint256(7));
        bytes32 hash = _initCodeHash(config);
        bytes32 salt = bytes32(0);
        address predicted = Create2.computeAddress(salt, hash, address(beacon));
        assertNotEq(uint160(predicted) & Hooks.ALL_HOOK_MASK, FLAGS, "setup: salt 0 misses");

        vm.expectRevert(abi.encodeWithSelector(Errors.HookBeacon__WrongFlags.selector, predicted));
        beacon.deploy(salt, config);
    }

    /// @dev A salt mined for one config does not serve another: the address follows the config
    function test_deploy_addressFollowsTheConfig() public {
        (bytes32 salt, address first) = _mine(abi.encode(uint256(7)));
        address other = Create2.computeAddress(salt, _initCodeHash(abi.encode(uint256(8))), address(beacon));
        assertNotEq(other, first, "another address");

        // The beacon computes the same other address, which lacks the bits at this salt.
        vm.expectRevert(abi.encodeWithSelector(Errors.HookBeacon__WrongFlags.selector, other));
        beacon.deploy(salt, abi.encode(uint256(8)));
    }

    function test_deploy_listsNothingWhenTheLogicRefusesTheConfig() public {
        bytes memory config = "refuse";
        (bytes32 salt, address predicted) = _mine(config);

        vm.expectRevert(MockHookLogic.MockHook__Refused.selector);
        beacon.deploy(salt, config);

        assertFalse(beacon.isProxy(predicted), "not listed");
        assertEq(predicted.code.length, 0, "no proxy");
    }

    /// @dev A proxy is listed only once it is created, so a call made from inside initialize finds it unlisted
    /// and cannot be handed an address that has no code yet
    function test_deploy_listsTheProxyOnlyOnceItIsCreated() public {
        beacon.upgradeTo(_logicAt(V2_PREFIX, "MockProbingHookLogic", address(meta), KIND));
        ListingProbe probe = new ListingProbe(beacon);
        bytes memory config = abi.encode(address(probe));
        (bytes32 salt, address predicted) = _mine(config);
        probe.arm(salt);

        address proxy = beacon.deploy(salt, config);

        assertEq(probe.seen(), predicted, "setup: initialize ran the probe");
        assertFalse(probe.listedMidInitialize(), "not listed yet");
        assertFalse(probe.servedMidInitialize(), "and not handed out");
        assertTrue(beacon.isProxy(proxy), "listed after");
    }

    function test_deploy_proxyCannotBeInitializedAgain() public {
        address proxy = _deployed(abi.encode(uint256(7)));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        IHookLogic(proxy).initialize(abi.encode(uint256(8)));
    }

    function test_deploy_logicCannotBeInitialized() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        IHookLogic(logic).initialize(abi.encode(uint256(7)));
    }

    /// @dev A config that is itself call data stays data: only initialize runs
    function test_deploy_runsNoFunctionNamedInTheConfig() public {
        bytes memory config = abi.encodeCall(MockHookLogic.poison, ());
        address proxy = _deployed(config);

        assertEq(MockHookLogic(proxy).config(), config, "stored as data");
        assertFalse(MockHookLogic(proxy).poisoned(), "the named function did not run");
    }

    function test_isProxy_refusesALookAlikeProxyOnTheBeacon() public {
        bytes memory data = abi.encodeCall(IHookLogic.initialize, (abi.encode(uint256(7))));
        SeededBeaconProxy seeded = new SeededBeaconProxy(address(beacon), data);
        BeaconProxy chosenData = new BeaconProxy(address(beacon), abi.encodeCall(MockHookLogic.poison, ()));

        // Both run the beacon's logic, with storage the beacon would never give.
        assertTrue(MockHookLogic(address(seeded)).poisoned(), "setup: seeded");
        assertTrue(MockHookLogic(address(chosenData)).poisoned(), "setup: chosen call data");
        assertEq(_beaconSlotOf(address(seeded)), address(beacon), "setup: names the real beacon");

        assertFalse(beacon.isProxy(address(seeded)), "custom init code");
        assertFalse(beacon.isProxy(address(chosenData)), "call data of its own");
        assertFalse(beacon.isProxy(logic), "the logic");
    }

    /// @dev The salts are mined over this creation code, so deploy must create exactly it
    function test_deploy_createsABeaconProxyThatRunsInitialize() public {
        bytes memory config = abi.encode(uint256(7));
        bytes memory data = abi.encodeCall(IHookLogic.initialize, (config));
        bytes32 expected =
            keccak256(abi.encodePacked(type(BeaconProxy).creationCode, abi.encode(address(beacon), data)));
        (bytes32 salt,) = _mine(config);

        assertEq(beacon.deploy(salt, config), Create2.computeAddress(salt, expected, address(beacon)), "address");
    }

    /// @dev The PoolManager reads the proxy's address bits and runs the logic through it
    function test_deploy_proxyServesAsAHook() public {
        address proxy = _deployed(abi.encode(uint256(7)));
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(Addresses.USDC),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(proxy)
        });
        IPoolManager(Addresses.POOL_MANAGER).initialize(key, 1 << 96);

        assertEq(MockHookLogic(proxy).pools(), 1, "the callback wrote the proxy");
        assertEq(MockHookLogic(logic).pools(), 0, "not the logic");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          upgradeTo                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgradeTo_movesEveryProxyAndKeepsItsState() public {
        address first = _deployed(abi.encode(uint256(7)));
        address second = _deployed(abi.encode(uint256(8)));
        address next = _v2();

        vm.expectEmit(address(beacon));
        emit IHookBeacon.Upgraded(next);
        beacon.upgradeTo(next);

        assertEq(beacon.implementation(), next, "implementation");
        assertEq(MockHookLogic(first).version(), 2, "first proxy");
        assertEq(MockHookLogic(second).version(), 2, "second proxy");
        assertEq(MockHookLogic(first).config(), abi.encode(uint256(7)), "first config");
        assertEq(MockHookLogic(second).config(), abi.encode(uint256(8)), "second config");
        assertTrue(beacon.isProxy(first), "still listed");
    }

    function test_upgradeTo_revertsForAnotherCaller() public {
        address next = _v2();
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Upgrade__NotAuthorized.selector, stranger, IHookBeacon.upgradeTo.selector)
        );
        beacon.upgradeTo(next);
    }

    function test_upgradeTo_revertsInsideAnOpenLock() public {
        address next = _v2();
        vm.expectRevert(Errors.Upgrade__DuringLock.selector);
        IPoolManager(Addresses.POOL_MANAGER).unlock(abi.encode(next));
    }

    /// @dev The upgrader's call, made with the PoolManager unlocked
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        beacon.upgradeTo(abi.decode(data, (address)));
        return "";
    }

    function test_upgradeTo_revertsForLogicOfAnotherKind() public {
        address next = _logicAt(OTHER_PREFIX, "MockHookLogicV2", address(meta), DataTypes.UpgradeKind.vpAMMHook);
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, DataTypes.UpgradeKind.vpAMMHook));
        beacon.upgradeTo(next);
    }

    function test_upgradeTo_revertsForLogicOfAnotherCore() public {
        MetaVifi other = _deployGovernedCore(RR_MAX);
        address next = _logicAt(OTHER_PREFIX, "MockHookLogicV2", address(other), KIND);
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        beacon.upgradeTo(next);
    }

    /// @dev Taking its own proxy as logic would make every call to every proxy loop through the beacon
    function test_upgradeTo_revertsForOneOfItsOwnProxies() public {
        address proxy = _deployed(abi.encode(uint256(7)));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__DelegatedLogic.selector, logic));
        beacon.upgradeTo(proxy);
    }

    function test_upgradeTo_revertsForLogicWithAnyFlagFlipped() public {
        for (uint256 bit = 0; bit < FLAG_BITS; bit++) {
            address next = _plainLogicAt(FLAGS ^ uint160(1 << bit));
            vm.expectRevert(abi.encodeWithSelector(Errors.HookBeacon__WrongFlags.selector, next));
            beacon.upgradeTo(next);
        }
        assertEq(beacon.implementation(), logic, "unchanged");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Gas and size                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_deploy_gas() public {
        bytes memory config = abi.encode(uint256(7));
        (bytes32 salt,) = _mine(config);
        beacon.deploy(salt, config);
        vm.snapshotGasLastCall("HookBeacon deploy");
    }

    function test_upgradeTo_gas() public {
        address next = _v2();
        beacon.upgradeTo(next);
        vm.snapshotGasLastCall("HookBeacon upgradeTo");
    }

    function test_bytecodeSize() public {
        HookBeacon fresh = new HookBeacon(address(meta), KIND, FLAGS, logic);
        vm.snapshotValue("HookBeacon bytecode size", address(fresh).code.length);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An address whose low bits are exactly flags
    function _flagged(uint160 prefix, uint160 flags) internal pure returns (address) {
        return address((prefix << uint160(FLAG_BITS)) | flags);
    }

    /// @dev A mock hook logic at a flagged address, where BaseHook accepts it
    function _logicAt(uint160 prefix, string memory name, address core, DataTypes.UpgradeKind kind)
        internal
        returns (address at)
    {
        at = _flagged(prefix, FLAGS);
        deployCodeTo(string.concat("test/utils/BeaconHookMocks.sol:", name), abi.encode(core, kind), at);
    }

    /// @dev Logic with an identity and no address check of its own, so it can sit at any address
    function _plainLogicAt(uint160 flags) internal returns (address at) {
        at = _flagged(OTHER_PREFIX, flags);
        deployCodeTo("test/utils/UpgradeMocks.sol:PlainLogic", abi.encode(meta, KIND), at);
    }

    function _v2() internal returns (address) {
        return _logicAt(V2_PREFIX, "MockHookLogicV2", address(meta), KIND);
    }

    /// @dev The creation code hash of the beacon's proxy for config, as the deploy scripts compute it
    function _initCodeHash(bytes memory config) internal view returns (bytes32) {
        return Deploy.hookProxyInitCodeHash(address(beacon), config);
    }

    /// @dev The first salt whose proxy address carries the flags
    function _mine(bytes memory config) internal view returns (bytes32 salt, address proxy) {
        bytes32 hash = _initCodeHash(config);
        for (uint256 i = 0;; i++) {
            proxy = Create2.computeAddress(bytes32(i), hash, address(beacon));
            if (uint160(proxy) & Hooks.ALL_HOOK_MASK == FLAGS) return (bytes32(i), proxy);
        }
    }

    function _deployed(bytes memory config) internal returns (address) {
        (bytes32 salt,) = _mine(config);
        return beacon.deploy(salt, config);
    }

    function _beaconSlotOf(address proxy) internal view returns (address) {
        // bytes32(uint256(keccak256("eip1967.proxy.beacon")) - 1)
        bytes32 slot = 0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50;
        return address(uint160(uint256(vm.load(proxy, slot))));
    }
}
