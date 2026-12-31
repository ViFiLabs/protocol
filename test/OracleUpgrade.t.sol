// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {CoreProxy} from "test/utils/CoreProxy.sol";
import {OracleZkNextFormat} from "test/utils/OracleZkNextFormat.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ICoreUpgrade} from "src/interfaces/core/ICoreUpgrade.sol";
import {IUpgradeId} from "src/interfaces/IUpgradeId.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";

/// @dev A verifier that upgrades OracleZk from inside the publication that called it
contract UpgradingVerifier {
    UUPSUpgradeable internal immutable i_zk;
    address internal immutable i_next;

    constructor(UUPSUpgradeable zk, address next) {
        i_zk = zk;
        i_next = next;
    }

    function currentEpoch() external pure returns (uint32) {
        return 1;
    }

    function verifyProof(Reclaim.Proof calldata) external {
        i_zk.upgradeToAndCall(i_next, "");
    }
}

/// @notice The upgrades of OracleGate and OracleZk over a live core with one currency. This contract is the core's
/// upgrader and holds every role
contract OracleUpgradeTest is ForkFixture, IUnlockCallback {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant FLOAT = 200_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    uint256 internal constant MINT = 1_000e6;

    MetaVifi internal meta;
    TestSwapper internal router;
    OracleGate internal gate;
    OracleZk internal zk;
    bytes32 internal id;
    uint256 internal anchor;
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        gate = Deploy.oracleGate(address(meta));
        Deploy.bindOracleGate(governance, address(gate));
        // The fixture's proof helpers work on this gate.
        oracleGate = gate;
        zk = OracleZk(gate.zk());

        address rateSource = _gateFor("NGN");
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        ViFiFactory factory = _deployFactory(meta, address(gate));
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        meta.setVault(lp);
        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), type(uint256).max);
        meta.putFloat(FLOAT);
        vm.stopPrank();
        ssAMMHook hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: 0.002e18,
                thetaMin: THETA_MIN,
                alphaBps: 10_000,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        _bindTestWitness(id);
        anchor = gate.rate(id);
        vm.warp(vm.getBlockTimestamp() + 10);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Initialization                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_initialize_theGateProxyCreatesTheZkProxyItWorksWith() public view {
        (DataTypes.UpgradeKind gateKind, address gateCore, address gateLogic) = gate.upgradeId();
        (DataTypes.UpgradeKind zkKind, address zkCore, address zkLogic) = zk.upgradeId();
        assertEq(uint256(gateKind), uint256(DataTypes.UpgradeKind.OracleGate));
        assertEq(uint256(zkKind), uint256(DataTypes.UpgradeKind.OracleZk));
        assertEq(gateCore, address(meta));
        assertEq(zkCore, address(meta));
        assertEq(CoreProxy.implementationOf(address(gate)), gateLogic, "the gate is a proxy");
        assertEq(CoreProxy.implementationOf(address(zk)), zkLogic, "OracleZk is a proxy");
        assertNotEq(gateLogic, address(gate));
        assertNotEq(zkLogic, address(zk));
        assertEq(zk.gate(), address(gate));
        assertEq(gate.zk(), address(zk));
    }

    function test_initialize_noOneCanInitializeAProxyOrALogicContract() public {
        (,, address gateLogic) = gate.upgradeId();
        (,, address zkLogic) = zk.upgradeId();
        bytes4 refused = Initializable.InvalidInitialization.selector;

        vm.startPrank(stranger);
        vm.expectRevert(refused);
        gate.initialize(zkLogic);
        vm.expectRevert(refused);
        zk.initialize();
        vm.expectRevert(refused);
        OracleGate(gateLogic).initialize(zkLogic);
        vm.expectRevert(refused);
        OracleZk(zkLogic).initialize();
        vm.stopPrank();

        vm.prank(address(gate));
        vm.expectRevert(refused);
        zk.initialize();
        assertEq(zk.gate(), address(gate));
        assertEq(OracleZk(zkLogic).gate(), address(0));
        assertEq(OracleGate(gateLogic).zk(), address(0));
    }

    /// @dev The proxy refuses to be built without its initialize call, so no block holds an open one
    function test_initialize_aGateProxyCannotBeBuiltWithoutItsCall() public {
        (,, address gateLogic) = gate.upgradeId();
        vm.expectRevert(ERC1967Proxy.ERC1967ProxyUninitialized.selector);
        new ERC1967Proxy(gateLogic, "");
    }

    function test_initialize_refusesZkLogicThatIsNotForThisGate() public {
        (,, address gateLogic) = gate.upgradeId();
        (,, address zkLogic) = zk.upgradeId();

        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, DataTypes.UpgradeKind.OracleGate));
        new ERC1967Proxy(gateLogic, abi.encodeCall(OracleGate.initialize, (gateLogic)));

        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__DelegatedLogic.selector, zkLogic));
        new ERC1967Proxy(gateLogic, abi.encodeCall(OracleGate.initialize, (address(zk))));

        MetaVifi other = _deployGovernedCore(RR_MAX);
        address foreign = address(new OracleZk(address(other)));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        new ERC1967Proxy(gateLogic, abi.encodeCall(OracleGate.initialize, (foreign)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Who upgrades                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgradeToAndCall_onlyTheCoresUpgraderUpgradesEither() public {
        address nextGate = address(new OracleGate(address(meta)));
        address nextZk = address(new OracleZk(address(meta)));
        bytes4 selector = UUPSUpgradeable.upgradeToAndCall.selector;

        address[3] memory outsiders = [stranger, address(gate), address(zk)];
        for (uint256 i = 0; i < outsiders.length; i++) {
            bytes memory refused =
                abi.encodeWithSelector(Errors.Upgrade__NotAuthorized.selector, outsiders[i], selector);
            vm.startPrank(outsiders[i]);
            vm.expectRevert(refused);
            gate.upgradeToAndCall(nextGate, "");
            vm.expectRevert(refused);
            zk.upgradeToAndCall(nextZk, "");
            vm.stopPrank();
        }

        gate.upgradeToAndCall(nextGate, "");
        vm.snapshotGasLastCall("OracleGate.upgradeToAndCall");
        zk.upgradeToAndCall(nextZk, "");
        vm.snapshotGasLastCall("OracleZk.upgradeToAndCall");
        assertEq(CoreProxy.implementationOf(address(gate)), nextGate);
        assertEq(CoreProxy.implementationOf(address(zk)), nextZk);
    }

    /// @dev The upgrader is read at each upgrade, so a new one of the core takes over both
    function test_upgradeToAndCall_followsTheCoresUpgrader() public {
        address nextGate = address(new OracleGate(address(meta)));
        vm.mockCall(address(meta), abi.encodeWithSelector(ICoreUpgrade.upgrader.selector), abi.encode(stranger));
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Upgrade__NotAuthorized.selector, address(this), UUPSUpgradeable.upgradeToAndCall.selector
            )
        );
        gate.upgradeToAndCall(nextGate, "");
        vm.prank(stranger);
        gate.upgradeToAndCall(nextGate, "");
        assertEq(CoreProxy.implementationOf(address(gate)), nextGate);
    }

    function test_upgradeToAndCall_eachRefusesTheOthersLogic() public {
        address nextGate = address(new OracleGate(address(meta)));
        address nextZk = address(new OracleZk(address(meta)));

        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, DataTypes.UpgradeKind.OracleZk));
        gate.upgradeToAndCall(nextZk, "");
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, DataTypes.UpgradeKind.OracleGate));
        zk.upgradeToAndCall(nextGate, "");
    }

    function test_upgradeToAndCall_refusesAProxyAndAnotherCoresLogic() public {
        (,, address gateLogic) = gate.upgradeId();
        (,, address zkLogic) = zk.upgradeId();
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__DelegatedLogic.selector, gateLogic));
        gate.upgradeToAndCall(address(gate), "");
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__DelegatedLogic.selector, zkLogic));
        zk.upgradeToAndCall(address(zk), "");

        MetaVifi other = _deployGovernedCore(RR_MAX);
        address foreignGate = address(new OracleGate(address(other)));
        address foreignZk = address(new OracleZk(address(other)));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        gate.upgradeToAndCall(foreignGate, "");
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        zk.upgradeToAndCall(foreignZk, "");
    }

    function test_upgradeToAndCall_isRefusedInsideAnOpenLock() public {
        address[2] memory proxies = [address(gate), address(zk)];
        address[2] memory next = [address(new OracleGate(address(meta))), address(new OracleZk(address(meta)))];
        for (uint256 i = 0; i < proxies.length; i++) {
            vm.expectRevert(Errors.Upgrade__DuringLock.selector);
            IPoolManager(Addresses.POOL_MANAGER).unlock(abi.encode(proxies[i], next[i]));
        }
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (address proxy, address next) = abi.decode(data, (address, address));
        UUPSUpgradeable(proxy).upgradeToAndCall(next, "");
        return "";
    }

    /// @dev The verifier is made the upgrader, so only the guard on the publication stands in its way
    function test_upgradeToAndCall_zkIsRefusedWhileAPublicationRuns() public {
        address next = address(new OracleZk(address(meta)));
        UpgradingVerifier verifier = new UpgradingVerifier(UUPSUpgradeable(address(zk)), next);
        gate.bindProofRequest(
            id,
            DataTypes.RateProofRequestParams(
                address(verifier),
                DataTypes.SourceDateFormat.MonthNameDayYear,
                7 days,
                "https://test.example/",
                keccak256(bytes(TEST_PROOF_REQUEST))
            )
        );
        vm.mockCall(
            address(meta), abi.encodeWithSelector(ICoreUpgrade.upgrader.selector), abi.encode(address(verifier))
        );
        bytes memory proof = _testRateProof(id, anchor, uint32(vm.getBlockTimestamp()));

        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        zk.publishRate(id, proof);

        vm.prank(address(verifier));
        zk.upgradeToAndCall(next, "");
        assertEq(CoreProxy.implementationOf(address(zk)), next, "the same caller upgrades outside a publication");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     What an upgrade keeps                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgradeToAndCall_keepsTheRatesTheGuardAndTheProofRequest() public {
        // A live rate from a proof, a print a rebind dropped, a pending print and a standing approval.
        _publish(anchor * 10_200 / 10_000);
        vm.warp(vm.getBlockTimestamp() + gate.ACTIVATION_DELAY());
        gate.poke(id);
        _publish(anchor * 10_300 / 10_000);
        _bindTestWitness(id);
        gate.approveAnchorReset(id, 1, 2);
        vm.warp(vm.getBlockTimestamp() + 10);
        _publish(anchor * 10_400 / 10_000);

        DataTypes.OracleGateState memory state = gate.currencyState(id);
        assertEq(state.acceptedRate, anchor * 10_200 / 10_000, "live rate set");
        assertEq(state.pendingRate, anchor * 10_400 / 10_000, "pending rate set");
        bytes32 droppedSlot = keccak256(abi.encode(id, uint256(2)));
        assertNotEq(vm.load(address(gate), droppedSlot), bytes32(0), "a dropped time set");
        bytes memory before = _reads();
        bytes32 dropped = vm.load(address(gate), droppedSlot);

        _upgradeBoth();

        assertEq(_reads(), before, "every read is as before");
        assertEq(vm.load(address(gate), droppedSlot), dropped);
        assertEq(gate.zk(), address(zk));
        assertEq(zk.gate(), address(gate));

        vm.warp(vm.getBlockTimestamp() + gate.ACTIVATION_DELAY());
        gate.poke(id);
        assertEq(gate.rate(id), anchor * 10_400 / 10_000, "the pending print goes live");
        vm.warp(vm.getBlockTimestamp() + 10);
        _publish(anchor * 10_500 / 10_000);
        vm.warp(vm.getBlockTimestamp() + gate.ACTIVATION_DELAY());
        assertEq(gate.rate(id), anchor * 10_500 / 10_000, "a proof publishes through the new logic");
    }

    /// @dev A Curator call waits in governance through an upgrade and runs after it, and the reset it makes waits
    /// through another
    function test_upgradeToAndCall_keepsAScheduledResetOfAStaleCurrency() public {
        address curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 1 hours);
        vm.warp(vm.getBlockTimestamp() + 4 days);
        assertTrue(gate.isStale(id), "the currency is stale");
        uint256 stepped = anchor * 13_000 / 10_000;
        _publish(stepped);
        assertFalse(gate.isPending(id), "a step past the band is refused");
        gate.approveAnchorReset(id, stepped, stepped);
        bytes memory reset = abi.encodeCall(gate.resetAnchor, (id, stepped, stepped));
        vm.prank(curator);
        governance.schedule(address(gate), reset, 0);

        _upgradeBoth();
        vm.warp(vm.getBlockTimestamp() + 1 hours);
        vm.prank(curator);
        governance.execute(address(gate), reset);
        assertTrue(gate.currencyState(id).pendingReset, "the reset waits");

        _upgradeBoth();
        vm.warp(vm.getBlockTimestamp() + gate.ACTIVATION_DELAY());
        assertEq(gate.rate(id), stepped);
        assertFalse(gate.isStale(id));
    }

    /// @dev The currency mints from a print of the new format exactly what it mints from the same rate proven in the
    /// old one
    function test_upgradeToAndCall_anExistingCurrencyTakesANewProofFormat() public {
        uint256 newRate = anchor * 10_500 / 10_000;
        uint256 delay = gate.ACTIVATION_DELAY();
        uint256 start = vm.snapshotState();
        uint256 atGenesis = _mint();
        vm.revertToState(start);
        _publish(newRate);
        vm.warp(vm.getBlockTimestamp() + delay);
        uint256 expected = _mint();
        assertNotEq(expected, atGenesis, "the rate prices the mint");
        vm.revertToState(start);

        zk.upgradeToAndCall(address(new OracleZkNextFormat(address(meta))), "");
        bytes32 parametersHash = keccak256(bytes(TEST_PROOF_REQUEST));
        OracleZkNextFormat(address(zk))
            .publishRate(id, abi.encode(uint128(newRate), uint64(vm.getBlockTimestamp()), parametersHash));
        assertEq(gate.rate(id), anchor, "the print waits the activation delay");
        vm.warp(vm.getBlockTimestamp() + delay);

        assertEq(gate.rate(id), newRate);
        assertTrue(gate.isBound(id), "the binding is kept");
        assertEq(_mint(), expected, "the core mints at the new rate");
    }

    function _upgradeBoth() internal {
        gate.upgradeToAndCall(address(new OracleGate(address(meta))), "");
        zk.upgradeToAndCall(address(new OracleZk(address(meta))), "");
    }

    function _publish(uint256 wad) internal {
        zk.publishRate(id, _testRateProof(id, wad, uint32(vm.getBlockTimestamp())));
    }

    function _mint() internal returns (uint256) {
        fundUSDC(address(router), MINT);
        return router.expand(id, -int256(MINT), address(this));
    }

    function _reads() internal view returns (bytes memory) {
        (uint256 printRate, uint64 publishedAt) = zk.latestPrint(id);
        (address verifier, string memory url, bytes32 hash) = zk.proofRequests(id);
        (DataTypes.SourceDateFormat format, uint64 maxSourceAge) = zk.sourceDatePolicy(id);
        return abi.encode(
            abi.encode(gate.currencyState(id), gate.resetApproval(id), gate.lastAcceptedPublishedAt(id)),
            abi.encode(gate.rate(id), gate.isStale(id), gate.isPending(id)),
            abi.encode(printRate, publishedAt, verifier, url, hash, format, maxSourceAge)
        );
    }
}
