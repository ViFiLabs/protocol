// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {LockHolder} from "./LockHolder.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/core/MetaVifi.sol";
import {ViFiFactory} from "src/core/ViFiFactory.sol";
import {VifiKeeper} from "src/core/VifiKeeper.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";

/// @notice VifiKeeper, the one lock opener for non-swap work (D104, D109, D112-D114): each entry
/// opens one lock and makes one call inside it, the core admits only the keeper at the doors it
/// used to open to a role, and the core holds its vpAMM position directly.
contract VifiKeeperTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    MetaVifi internal core;
    ViFiFactory internal factory;
    address internal rateSource;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant HUB = 50_000e6;
    uint256 internal constant ADD = 10_000e6;
    // I_R at the pinned block, as `Depth.t.sol` derives it.
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        core = _deployGovernedCore(RR_MAX);
        core.setFloatStrategy(lp);
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
    }

    function _params(string memory code) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            code: code,
            rwaFiat: Addresses.CNGN,
            rateSource: rateSource,
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: 0.5e18,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVarqHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /// @dev The core's own position record: owner the core, full range, salt 0 (D109).
    function _liquidity(bytes32 id) internal view returns (uint128 liq) {
        PoolKey memory key = core.currency(id).vpammKey;
        (liq,,) = IPoolManager(Addresses.POOL_MANAGER)
            .getPositionInfo(
                key.toId(),
                address(core),
                TickMath.minUsableTick(key.tickSpacing),
                TickMath.maxUsableTick(key.tickSpacing),
                bytes32(0)
            );
    }

    function test_createCurrency_opensOneLockAndMintsThePositionAsTheCore() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        assertGt(_liquidity(id), 0, "MetaVifi owns the vpAMM position");
    }

    function test_createCurrency_refusesANonCurator() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(VifiKeeper.NotAuthorized.selector, stranger, VifiKeeper.createCurrency.selector)
        );
        keeper.createCurrency(p);
    }

    /// @dev The factory's admission is the keeper's now: the Curator itself is refused there.
    function test_factoryAdmissionRefusesAnyoneButTheKeeper() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        vm.expectRevert(
            abi.encodeWithSelector(
                ViFiFactory.NotAuthorized.selector, address(this), ViFiFactory.createCurrency.selector
            )
        );
        factory.createCurrency(p); // this test holds Curator but not KEEPER_ROLE
    }

    function test_coreDepthRefusesAnyoneButTheKeeper() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, address(this), MetaVifi.addDepth.selector)
        );
        core.addDepth(id, 1e6); // this test holds Allocator but not KEEPER_ROLE
    }

    function test_addDepth_throughTheKeeperMovesHubIntoThePosition() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        core.pushToHub(id, HUB);
        uint128 liqBefore = _liquidity(id);
        uint256 hubBefore = core.currency(id).hU;

        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, ADD);

        assertGt(rPooled, 0, "R went into the pool");
        assertGt(fPooled, 0, "and fiat with it");
        assertGt(_liquidity(id), liqBefore, "the core's own position grew");
        assertEq(core.currency(id).hU, hubBefore - ADD, "H_U fell by exactly usdcFromHub");
    }

    function test_removeDepth_throughTheKeeperPaysTheHub() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        core.pushToHub(id, HUB);
        (uint256 rPooled,) = keeper.addDepth(id, ADD);
        uint256 hubBefore = core.currency(id).hU;

        (uint256 rExercised, uint256 usdcToHub) = keeper.removeDepth(id, rPooled);

        assertGt(rExercised, 0, "R was exercised");
        assertEq(core.currency(id).hU, hubBefore + usdcToHub, "and the hub took the dollars");
    }

    function test_unlockCallback_refusesAnyoneButThePoolManager() public {
        vm.expectRevert(VifiKeeper.NotPoolManager.selector);
        keeper.unlockCallback(abi.encode(uint8(0), bytes("")));
    }

    /// @dev An outsider that already holds a lock calls `keeper.enforceTermination`;
    /// `PoolManager.unlock` refuses to nest, so the theta read can never follow a swap in the same
    /// lock (D114, #189).
    function test_enforceTermination_cannotRunInsideAnotherLock() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));
        vm.expectRevert(IPoolManager.AlreadyUnlocked.selector);
        holder.run(address(keeper), abi.encodeCall(VifiKeeper.enforceTermination, (id)));
    }

    /// @dev Once the Issuer has walked its genesis book out of the ssAMM (D116, D117), the book
    /// holds no rwa depth to speak of, so theta reads under the floor and the door's measuring arm
    /// runs: the unappointed call reached the core and committed a checkpoint.
    function test_enforceTermination_isPermissionlessThroughTheKeeper() public {
        hookTau = 1 days; // inside the feed's max age
        bytes32 id = keeper.createCurrency(_params("NGN"));
        _exitGenesisBook(core, id);
        vm.prank(makeAddr("nobody"));
        (MetaVifi.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(MetaVifi.ThetaOutcome.Checkpointed), "the breach was measured");
        assertEq(core.thetaBreachedAtOf(id), block.timestamp, "and the clock started");
    }

    function test_coreEnforceTerminationRefusesAnyoneButTheKeeper() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        address nobody = makeAddr("nobody");
        vm.prank(nobody);
        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, nobody, MetaVifi.enforceTermination.selector)
        );
        core.enforceTermination(id);
    }

    function test_declareTermination_namesTheCurator() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        core.cosignTermination(id); // this test holds Guardian
        vm.expectEmit(address(keeper));
        emit IMetaVifi.TerminationDeclared(id, address(this));
        keeper.declareTermination(id);
        assertTrue(core.currency(id).terminated);
    }

    function test_declareTermination_refusesANonCurator() public {
        bytes32 id = keeper.createCurrency(_params("NGN"));
        core.cosignTermination(id);
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(VifiKeeper.NotCurator.selector, stranger));
        keeper.declareTermination(id);
    }

    /// @dev The realization pair admits only the keeper on the core (D114): an ungated core door
    /// could be called by any lock holder after it had moved the vpAMM in the same lock.
    function test_coreRealizationPairRefusesAnyoneButTheKeeper() public {
        keeper.createCurrency(_params("NGN"));
        address nobody = makeAddr("nobody");

        vm.prank(nobody);
        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, nobody, MetaVifi.realizeForLoss.selector)
        );
        core.realizeForLoss();

        vm.prank(nobody);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, nobody, MetaVifi.markYield.selector));
        core.markYield();
    }

    /// @dev And a lock holder cannot reach them through the keeper either: the keeper's fresh lock
    /// is refused inside another one, so nothing can move the pool ahead of the reads.
    function test_realizationPairCannotRunInsideAnotherLock() public {
        keeper.createCurrency(_params("NGN"));
        LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));

        vm.expectRevert(IPoolManager.AlreadyUnlocked.selector);
        holder.run(address(keeper), abi.encodeCall(VifiKeeper.realizeForLoss, ()));

        vm.expectRevert(IPoolManager.AlreadyUnlocked.selector);
        holder.run(address(keeper), abi.encodeCall(VifiKeeper.markYield, ()));
    }

    /// @dev The mark opens a lock for its escalation and stays permissionless; with no venue bound
    /// and no loss it books nothing.
    function test_markYield_isPermissionlessThroughTheKeeper() public {
        keeper.createCurrency(_params("NGN"));
        vm.prank(makeAddr("nobody"));
        assertEq(keeper.markYield(), 0, "nothing to mark");
    }

    /// @dev A solvent protocol refuses the raise by name, and an unappointed caller meets that
    /// refusal from inside the keeper's lock rather than a gate: the keeper adds no role.
    function test_realizeForLoss_isPermissionlessThroughTheKeeper() public {
        keeper.createCurrency(_params("NGN"));
        vm.prank(makeAddr("nobody"));
        vm.expectPartialRevert(MetaVifi.ForcedRealizationNotRequired.selector);
        keeper.realizeForLoss();
    }
}
