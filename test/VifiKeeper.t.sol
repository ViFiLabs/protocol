// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {LockHolder} from "./LockHolder.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {SignatureVerification} from "v4-periphery/lib/permit2/src/libraries/SignatureVerification.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {Permit2Digest} from "script/helpers/Permit2Digest.sol";
import {ContractIssuer} from "test/utils/ContractSigners.sol";

/// @notice VifiKeeper, the one lock opener for non-swap work (D104, D109, D112-D114): each entry
/// opens one lock and makes one call inside it, the core admits only the keeper at the doors it
/// used to open to a role, and the core holds its vpAMM position directly.
contract VifiKeeperTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    address internal rateSource;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant HUB = 50_000e6;
    uint256 internal constant ADD = 10_000e6;
    // I_R is 5% of the fixture gate genesis rate, as in `Depth.t.sol`.
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
    }

    function _params(string memory currencyName) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: currencyName,
            rwaFiat: Addresses.CNGN,
            rateSource: _rateSourceFor(currencyName, rateSource),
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
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /// @dev The core's own position record: owner the core, full range, salt 0 (D109).
    function _liquidity(bytes32 id) internal view returns (uint128 liq) {
        PoolKey memory key = metaVifi.currency(id).vpammKey;
        (liq,,) = IPoolManager(Addresses.POOL_MANAGER)
            .getPositionInfo(
                key.toId(),
                address(metaVifi),
                TickMath.minUsableTick(key.tickSpacing),
                TickMath.maxUsableTick(key.tickSpacing),
                bytes32(0)
            );
    }

    /// @dev The governance is immutable and the keeper has no setter, so a zero one would leave every governed door
    /// unreachable for good.
    function test_constructor_refusesAZeroGovernance() public {
        vm.expectRevert(Errors.Keeper__ZeroGovernance.selector);
        new VifiKeeper(
            address(0), IPoolManager(Addresses.POOL_MANAGER), metaVifi, factory, ISignatureTransfer(Addresses.PERMIT2)
        );
    }

    function test_createCurrency_opensOneLockAndMintsThePositionAsTheCore() public {
        bytes32 id = _admit(_params("NGN"));
        assertGt(_liquidity(id), 0, "MetaVifi owns the vpAMM position");
    }

    function test_createCurrency_refusesANonCurator() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, stranger, VifiKeeper.createCurrency.selector)
        );
        _admit(p);
    }

    /// @dev The factory's admission is the bound keeper's now: this test holds every role,
    /// the Curator and the Admin included, and is refused there.
    function test_factoryAdmissionRefusesAnyoneButTheKeeper() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        vm.expectRevert(Errors.Factory__NotKeeper.selector);
        factory.createCurrency(p);
    }

    /// @dev Six of the ten keeper doors refuse a caller holding every role (D112): the core admits the
    /// bound keeper by address, and no role reaches them.
    function test_coreKeeperDoorsRefuseAnyoneButTheKeeper() public {
        bytes32 id = _admit(_params("NGN"));
        metaVifi.cosignTermination(id); // so `declareTermination`'s refusal is the gate, not the co-sign
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.addDepth(id, 1e6);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.removeDepth(id, 1e6);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.realizeForLoss();
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.markYield();
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.declareTermination(id);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.enforceTermination(id);
    }

    function test_addDepth_throughTheKeeperMovesHubIntoThePosition() public {
        bytes32 id = _admit(_params("NGN"));
        metaVifi.pushToHub(id, HUB);
        uint128 liqBefore = _liquidity(id);
        uint256 hubBefore = metaVifi.currency(id).hU;

        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, ADD, 1, type(uint160).max);

        assertGt(rPooled, 0, "R went into the pool");
        assertGt(fPooled, 0, "and fiat with it");
        assertGt(_liquidity(id), liqBefore, "the core's own position grew");
        assertEq(metaVifi.currency(id).hU, hubBefore - ADD, "H_U fell by exactly usdcFromHub");
    }

    function test_removeDepth_throughTheKeeperPaysTheHub() public {
        bytes32 id = _admit(_params("NGN"));
        metaVifi.pushToHub(id, HUB);
        (uint256 rPooled,) = keeper.addDepth(id, ADD, 1, type(uint160).max);
        uint256 hubBefore = metaVifi.currency(id).hU;
        vm.warp(metaVifi.depthNextAt());

        (uint256 rExercised, uint256 usdcToHub) = keeper.removeDepth(id, rPooled);

        assertGt(rExercised, 0, "R was exercised");
        assertEq(metaVifi.currency(id).hU, hubBefore + usdcToHub, "and the hub took the dollars");
    }

    function test_unlockCallback_refusesAnyoneButThePoolManager() public {
        vm.expectRevert(Errors.Keeper__NotPoolManager.selector);
        keeper.unlockCallback(abi.encode(uint8(0), bytes("")));
    }

    /// @dev An outsider that already holds a lock calls `keeper.enforceTermination`;
    /// `PoolManager.unlock` refuses to nest, so the rule door never runs inside another lock, whatever
    /// that lock did to the pools (D114).
    function test_enforceTermination_cannotRunInsideAnotherLock() public {
        bytes32 id = _admit(_params("NGN"));
        LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));
        vm.expectRevert(IPoolManager.AlreadyUnlocked.selector);
        holder.run(address(keeper), abi.encodeCall(VifiKeeper.enforceTermination, (id)));
    }

    /// @dev Once the Issuer has walked its genesis book out of the ssAMM (D116, D117), the pool's
    /// invariant is a sliver of its genesis value, so the withdrawal opens a breach record. The
    /// unappointed call reaches the core and reads the clock.
    function test_enforceTermination_isPermissionlessThroughTheKeeper() public {
        hookTau = 1 days; // inside the gate's `tauStale`
        bytes32 id = _admit(_params("NGN"));
        _exitGenesisBook(metaVifi, id);
        vm.prank(makeAddr("nobody"));
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "the breach is on record");
        assertEq(metaVifi.thetaBreachedAtOf(id), block.timestamp, "from the withdrawal");
    }

    function test_declareTermination_namesTheCurator() public {
        bytes32 id = _admit(_params("NGN"));
        metaVifi.cosignTermination(id); // this test holds Guardian
        vm.expectEmit(address(keeper));
        emit ITerminator.TerminationDeclared(id, address(this));
        keeper.declareTermination(id);
        assertTrue(metaVifi.currency(id).terminated);
    }

    function test_declareTermination_refusesANonCurator() public {
        bytes32 id = _admit(_params("NGN"));
        metaVifi.cosignTermination(id);
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Errors.Keeper__NotCurator.selector, stranger));
        keeper.declareTermination(id);
    }

    /// @dev The realization pair admits only the keeper on the core (D114): an ungated core door
    /// could be called by any lock holder after it had moved the vpAMM in the same lock.
    function test_coreRealizationPairRefusesAnyoneButTheKeeper() public {
        _admit(_params("NGN"));
        address nobody = makeAddr("nobody");

        vm.prank(nobody);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.realizeForLoss();

        vm.prank(nobody);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.markYield();
    }

    /// @dev The Admin can close the keeper as an `AccessManager` target, and genesis still runs:
    /// the factory's admission reads the keeper off the core, so the only thing the closure stops
    /// is the keeper's own Curator- and Allocator-gated entries. The permissionless entries run on,
    /// the Guarantor doors included: the Issuer walks its genesis book out after the closure, which
    /// is also what takes theta under the floor for the rule door to measure (D116, D117).
    function test_closingTheKeeperTargetLeavesItsPermissionlessEntriesOpen() public {
        hookTau = 1 days; // inside the gate's `tauStale`
        bytes32 id = _admit(_params("NGN"));
        governance.setTargetClosed(address(keeper), true); // this test holds Admin
        _exitGenesisBook(metaVifi, id);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, address(this), VifiKeeper.addDepth.selector)
        );
        keeper.addDepth(id, 1e6, 1, type(uint160).max);

        vm.startPrank(makeAddr("nobody"));
        assertEq(keeper.markYield(), 0, "the mark still runs");
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "and the rule door still reads the clock");
        vm.stopPrank();
    }

    /// @dev And a lock holder cannot reach them through the keeper either: the keeper's fresh lock
    /// is refused inside another one, so nothing can move the pool ahead of the reads.
    function test_realizationPairCannotRunInsideAnotherLock() public {
        _admit(_params("NGN"));
        LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));

        vm.expectRevert(IPoolManager.AlreadyUnlocked.selector);
        holder.run(address(keeper), abi.encodeCall(VifiKeeper.realizeForLoss, ()));

        vm.expectRevert(IPoolManager.AlreadyUnlocked.selector);
        holder.run(address(keeper), abi.encodeCall(VifiKeeper.markYield, ()));
    }

    /// @dev The mark opens a lock for its escalation and stays permissionless; with no venue bound
    /// and no loss it books nothing.
    function test_markYield_isPermissionlessThroughTheKeeper() public {
        _admit(_params("NGN"));
        vm.prank(makeAddr("nobody"));
        assertEq(keeper.markYield(), 0, "nothing to mark");
    }

    /// @dev A solvent protocol refuses the raise by name, and an unappointed caller meets that
    /// refusal from inside the keeper's lock rather than a gate: the keeper adds no role.
    function test_realizeForLoss_isPermissionlessThroughTheKeeper() public {
        _admit(_params("NGN"));
        vm.prank(makeAddr("nobody"));
        vm.expectPartialRevert(Errors.Core__ForcedRealizationNotRequired.selector);
        keeper.realizeForLoss();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The Issuer's consent to seed           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    bytes4 internal constant SIGNATURE_EXPIRED = bytes4(keccak256("SignatureExpired(uint256)"));
    bytes4 internal constant INVALID_NONCE = bytes4(keccak256("InvalidNonce()"));

    /// @dev The consenting Issuer's registration seeds as it always did: the genesis shares are
    /// the Issuer's, and the seed came out of the Issuer's own cNGN.
    function test_createCurrency_seedsFromTheIssuersSignedPermit() public {
        uint256 before = IERC20(Addresses.CNGN).balanceOf(issuer);
        bytes32 id = _admit(_params("NGN"));
        (, uint256 rwaAmount) = factory.seedAmounts(id);
        ssAMMHook hook = ssAMMHook(address(metaVifi.currency(id).ssammKey.hooks));
        assertGt(hook.shares(issuer), 0, "the Issuer owns the genesis shares");
        assertEq(IERC20(Addresses.CNGN).balanceOf(issuer), before - rwaAmount, "paid from its own cNGN");
    }

    /// @dev A Guarantor who left a standing allowance on the keeper, and on
    /// Permit2 for good measure, is named the Issuer of a currency they never signed for. The
    /// Curator holds no signature of theirs, so the seed is refused and their cNGN stays put.
    function test_createCurrency_refusesAGuarantorsStandingAllowance() public {
        address guarantor = makeAddr("guarantor");
        fundCNGN(guarantor, 1e30);
        vm.prank(guarantor);
        IERC20(Addresses.CNGN).approve(address(keeper), type(uint256).max);
        _approvePermit2(guarantor, Addresses.CNGN);

        ViFiFactory.CurrencyParams memory p = _params("NGN");
        p.issuer = guarantor;
        VifiKeeper.IssuerPermit memory noConsent = VifiKeeper.IssuerPermit({
            usdcAmount: type(uint256).max,
            rwaAmount: type(uint256).max,
            nonce: 0,
            deadline: block.timestamp,
            signature: ""
        });
        vm.expectRevert(SignatureVerification.InvalidSignatureLength.selector);
        keeper.createCurrency(p, noConsent);

        // Nor does the real Issuer's signature move it: it signed for itself, not the Guarantor.
        p.issuer = issuer;
        VifiKeeper.IssuerPermit memory issuers = _seedPermit(p, type(uint256).max, type(uint256).max);
        p.issuer = guarantor;
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.createCurrency(p, issuers);

        assertEq(IERC20(Addresses.CNGN).balanceOf(guarantor), 1e30, "the Guarantor's cNGN never moved");
    }

    /// @dev The witness is the whole `CurrencyParams`: a Curator who changes any field after the
    /// Issuer signed, here the premium, presents a permit for a currency the Issuer never saw.
    function test_createCurrency_refusesParamsTheIssuerDidNotSign() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        p.premium += 1;
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.createCurrency(p, permit);
    }

    /// @dev The witness carries the genesis rate, which is not a param: the Issuer signed for a
    /// higher rate than the gate holds, so the smaller seed the gate's rate needs is refused.
    function test_createCurrency_refusesARateTheIssuerDidNotSign() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        permit.signature = _sign(
            keyOf[issuer],
            Permit2Digest.seedDigest(
                block.chainid,
                Addresses.PERMIT2,
                address(keeper),
                p,
                _genesisRate(p) * 2,
                _permitted(Addresses.USDC, permit.usdcAmount, p.rwaFiat, permit.rwaAmount),
                permit.nonce,
                permit.deadline
            )
        );
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.createCurrency(p, permit);
    }

    /// @dev Permit2 spends the nonce on the first seed: a second currency signed under the same
    /// nonce is refused even though its own signature is good.
    function test_createCurrency_refusesAReplayedNonce() public {
        uint256 nonce = permitNonce;
        _admit(_params("NGN"));
        // The second admission must reach the nonce check, so the float covers its provision too.
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        ViFiFactory.CurrencyParams memory p = _params("GHS");
        permitNonce = nonce;
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        vm.expectRevert(INVALID_NONCE);
        keeper.createCurrency(p, permit);
    }

    /// @dev A permit past its deadline seeds nothing, so a consent cannot be held for later.
    function test_createCurrency_refusesAnExpiredPermit() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        permit.deadline = block.timestamp - 1;
        permit.signature =
            _signSeed(keeper, p, _permitted(Addresses.USDC, permit.usdcAmount, p.rwaFiat, permit.rwaAmount), permit);
        vm.expectRevert(abi.encodeWithSelector(SIGNATURE_EXPIRED, permit.deadline));
        keeper.createCurrency(p, permit);
    }

    /// @dev The Issuer's `rwaAmount` is a cap on the seed: a genesis that needs more is refused.
    function test_createCurrency_refusesASeedAboveTheIssuersCap() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, 1);
        vm.expectRevert(abi.encodeWithSelector(ISignatureTransfer.InvalidAmount.selector, 1));
        keeper.createCurrency(p, permit);
    }

    /// @dev The Issuer's `usdcAmount` is a cap on the stake: a genesis that needs more is refused.
    /// The lock reverts whole, so the float's draw goes with it.
    function test_createCurrency_refusesAStakeAboveTheIssuersCap() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        uint256 uIssuer = GenesisMath.issuerUsdc(p.provision);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, uIssuer - 1, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(ISignatureTransfer.InvalidAmount.selector, uIssuer - 1));
        keeper.createCurrency(p, permit);
    }

    /// @dev An Issuer short of the stake by one unit cannot fund the genesis. Permit2 reports the
    /// USDC token's own refusal as `TRANSFER_FROM_FAILED`.
    function test_createCurrency_refusesAnIssuerShortOfTheStake() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        uint256 uIssuer = GenesisMath.issuerUsdc(p.provision);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        deal(Addresses.USDC, issuer, uIssuer - 1, true);
        vm.expectRevert(bytes("TRANSFER_FROM_FAILED"));
        keeper.createCurrency(p, permit);
    }

    /// @dev An Issuer that never approved Permit2 for USDC cannot fund the genesis, whatever it signed.
    function test_createCurrency_refusesAnIssuerWithNoUsdcApproval() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        vm.prank(issuer);
        IERC20(Addresses.USDC).approve(Addresses.PERMIT2, 0);
        vm.expectRevert(bytes("TRANSFER_FROM_FAILED"));
        keeper.createCurrency(p, permit);
    }

    /// @dev A signature over a batch that names another token than USDC first does not cover the
    /// stake: the keeper rebuilds the batch with USDC at index 0, so the digests differ.
    function test_createCurrency_refusesAPermitThatOmitsUsdc() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        permit.signature =
            _signSeed(keeper, p, _permitted(Addresses.CNGN, type(uint256).max, p.rwaFiat, type(uint256).max), permit);
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.createCurrency(p, permit);
    }

    /// @dev The batch order is part of what the Issuer signs: rwaFiat first and USDC second is refused,
    /// so the keeper's order (USDC before the untrusted token) cannot be flipped by a Curator.
    function test_createCurrency_refusesASwappedBatchOrder() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        permit.signature =
            _signSeed(keeper, p, _permitted(p.rwaFiat, type(uint256).max, Addresses.USDC, type(uint256).max), permit);
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.createCurrency(p, permit);
    }

    /// @dev A contract Issuer, as a Safe would, consents by approving the digest: Permit2 asks
    /// it through EIP-1271 and the seed runs with an empty signature.
    function test_createCurrency_seedsAContractIssuerByEip1271() public {
        ContractIssuer safe = new ContractIssuer(address(this));
        fundCNGN(address(safe), 1e30);
        safe.approvePermit2(Addresses.CNGN);
        fundUSDC(address(safe), ISSUER_USDC);
        safe.approvePermit2(Addresses.USDC);
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        p.issuer = address(safe);
        VifiKeeper.IssuerPermit memory permit = VifiKeeper.IssuerPermit({
            usdcAmount: type(uint256).max,
            rwaAmount: type(uint256).max,
            nonce: 7,
            deadline: block.timestamp,
            signature: ""
        });
        safe.approveDigest(
            Permit2Digest.seedDigest(
                block.chainid,
                Addresses.PERMIT2,
                address(keeper),
                p,
                _genesisRate(p),
                _permitted(Addresses.USDC, permit.usdcAmount, p.rwaFiat, permit.rwaAmount),
                permit.nonce,
                permit.deadline
            )
        );

        bytes32 id = keeper.createCurrency(p, permit);

        assertGt(
            ssAMMHook(address(metaVifi.currency(id).ssammKey.hooks)).shares(address(safe)), 0, "the Safe was seeded"
        );
    }
}
