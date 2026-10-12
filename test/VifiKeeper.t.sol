// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {LockHolder} from "./LockHolder.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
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
import {ContractGuarantor, ContractIssuer, Ecdsa1271Delegate, NoSignatureAccount} from "test/utils/ContractSigners.sol";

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
    // I_R is 5% of the fixture gate genesis rate, as in `Depth.t.sol`.
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        core = _deployGovernedCore(RR_MAX);
        core.setVault(lp);
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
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
        bytes32 id = _admit(_params("NGN"));
        assertGt(_liquidity(id), 0, "MetaVifi owns the vpAMM position");
    }

    function test_createCurrency_refusesANonCurator() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(VifiKeeper.NotAuthorized.selector, stranger, VifiKeeper.createCurrency.selector)
        );
        _admit(p);
    }

    /// @dev The factory's admission is the bound keeper's now: this test holds every role,
    /// the Curator and the Admin included, and is refused there.
    function test_factoryAdmissionRefusesAnyoneButTheKeeper() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        vm.expectRevert(ViFiFactory.NotKeeper.selector);
        factory.createCurrency(p);
    }

    /// @dev Six of the ten keeper doors refuse a caller holding every role (D112): the core admits the
    /// bound keeper by address, and no role reaches them.
    function test_coreKeeperDoorsRefuseAnyoneButTheKeeper() public {
        bytes32 id = _admit(_params("NGN"));
        core.cosignTermination(id); // so `declareTermination`'s refusal is the gate, not the co-sign
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.addDepth(id, 1e6);
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.removeDepth(id, 1e6);
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.realizeForLoss();
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.markYield();
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.declareTermination(id);
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.enforceTermination(id);
    }

    function test_addDepth_throughTheKeeperMovesHubIntoThePosition() public {
        bytes32 id = _admit(_params("NGN"));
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
        bytes32 id = _admit(_params("NGN"));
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
        bytes32 id = _admit(_params("NGN"));
        LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));
        vm.expectRevert(IPoolManager.AlreadyUnlocked.selector);
        holder.run(address(keeper), abi.encodeCall(VifiKeeper.enforceTermination, (id)));
    }

    /// @dev Once the Issuer has walked its genesis book out of the ssAMM (D116, D117), the book
    /// holds no rwa depth to speak of, so theta reads under the floor and the door's measuring arm
    /// runs: the unappointed call reached the core and committed a checkpoint.
    function test_enforceTermination_isPermissionlessThroughTheKeeper() public {
        hookTau = 1 days; // inside the gate's `tauStale`
        bytes32 id = _admit(_params("NGN"));
        _exitGenesisBook(core, id);
        vm.prank(makeAddr("nobody"));
        (MetaVifi.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(MetaVifi.ThetaOutcome.Checkpointed), "the breach was measured");
        assertEq(core.thetaBreachedAtOf(id), block.timestamp, "and the clock started");
    }

    function test_declareTermination_namesTheCurator() public {
        bytes32 id = _admit(_params("NGN"));
        core.cosignTermination(id); // this test holds Guardian
        vm.expectEmit(address(keeper));
        emit IMetaVifi.TerminationDeclared(id, address(this));
        keeper.declareTermination(id);
        assertTrue(core.currency(id).terminated);
    }

    function test_declareTermination_refusesANonCurator() public {
        bytes32 id = _admit(_params("NGN"));
        core.cosignTermination(id);
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(VifiKeeper.NotCurator.selector, stranger));
        keeper.declareTermination(id);
    }

    /// @dev The realization pair admits only the keeper on the core (D114): an ungated core door
    /// could be called by any lock holder after it had moved the vpAMM in the same lock.
    function test_coreRealizationPairRefusesAnyoneButTheKeeper() public {
        _admit(_params("NGN"));
        address nobody = makeAddr("nobody");

        vm.prank(nobody);
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.realizeForLoss();

        vm.prank(nobody);
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        core.markYield();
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
        _exitGenesisBook(core, id);

        vm.expectRevert(
            abi.encodeWithSelector(VifiKeeper.NotAuthorized.selector, address(this), VifiKeeper.addDepth.selector)
        );
        keeper.addDepth(id, 1e6);

        vm.startPrank(makeAddr("nobody"));
        assertEq(keeper.markYield(), 0, "the mark still runs");
        (MetaVifi.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(MetaVifi.ThetaOutcome.Checkpointed), "and the rule door still measures");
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
        vm.expectPartialRevert(MetaVifi.ForcedRealizationNotRequired.selector);
        keeper.realizeForLoss();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The Issuer's consent to seed (#235)           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    bytes4 internal constant SIGNATURE_EXPIRED = bytes4(keccak256("SignatureExpired(uint256)"));
    bytes4 internal constant INVALID_NONCE = bytes4(keccak256("InvalidNonce()"));

    /// @dev The consenting Issuer's registration seeds as it always did: the genesis shares are
    /// the Issuer's, and the seed came out of the Issuer's own cNGN.
    function test_createCurrency_seedsFromTheIssuersSignedPermit() public {
        uint256 before = IERC20(Addresses.CNGN).balanceOf(issuer);
        bytes32 id = _admit(_params("NGN"));
        (, uint256 rwaAmount) = factory.seedAmounts(id);
        ssAMMHook hook = ssAMMHook(address(core.currency(id).ssammKey.hooks));
        assertGt(hook.shares(issuer), 0, "the Issuer owns the genesis shares");
        assertEq(IERC20(Addresses.CNGN).balanceOf(issuer), before - rwaAmount, "paid from its own cNGN");
    }

    /// @dev #235's finding: a Guarantor who left a standing allowance on the keeper, and on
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
        VifiKeeper.IssuerPermit memory noConsent =
            VifiKeeper.IssuerPermit({amount: type(uint256).max, nonce: 0, deadline: block.timestamp, signature: ""});
        vm.expectRevert(SignatureVerification.InvalidSignatureLength.selector);
        keeper.createCurrency(p, noConsent);

        // Nor does the real Issuer's signature move it: it signed for itself, not the Guarantor.
        p.issuer = issuer;
        VifiKeeper.IssuerPermit memory issuers = _seedPermit(p, type(uint256).max);
        p.issuer = guarantor;
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.createCurrency(p, issuers);

        assertEq(IERC20(Addresses.CNGN).balanceOf(guarantor), 1e30, "the Guarantor's cNGN never moved");
    }

    /// @dev The witness is the whole `CurrencyParams`: a Curator who changes any field after the
    /// Issuer signed, here the premium, presents a permit for a currency the Issuer never saw.
    function test_createCurrency_refusesParamsTheIssuerDidNotSign() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max);
        p.premium += 1;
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
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        ViFiFactory.CurrencyParams memory p = _params("GHS");
        permitNonce = nonce;
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max);
        vm.expectRevert(INVALID_NONCE);
        keeper.createCurrency(p, permit);
    }

    /// @dev A permit past its deadline seeds nothing, so a consent cannot be held for later.
    function test_createCurrency_refusesAnExpiredPermit() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max);
        permit.deadline = block.timestamp - 1;
        permit.signature = _sign(
            keyOf[issuer],
            Permit2Digest.seedDigest(
                block.chainid, Addresses.PERMIT2, address(keeper), p, permit.amount, permit.nonce, permit.deadline
            )
        );
        vm.expectRevert(abi.encodeWithSelector(SIGNATURE_EXPIRED, permit.deadline));
        keeper.createCurrency(p, permit);
    }

    /// @dev The Issuer's `amount` is a cap on the seed: a genesis that needs more is refused.
    function test_createCurrency_refusesASeedAboveTheIssuersCap() public {
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, 1);
        vm.expectRevert(abi.encodeWithSelector(ISignatureTransfer.InvalidAmount.selector, 1));
        keeper.createCurrency(p, permit);
    }

    /// @dev A contract Issuer, as a Safe would, consents by approving the digest: Permit2 asks
    /// it through EIP-1271 and the seed runs with an empty signature.
    function test_createCurrency_seedsAContractIssuerByEip1271() public {
        ContractIssuer safe = new ContractIssuer(address(this));
        fundCNGN(address(safe), 1e30);
        safe.approvePermit2(Addresses.CNGN);
        ViFiFactory.CurrencyParams memory p = _params("NGN");
        p.issuer = address(safe);
        VifiKeeper.IssuerPermit memory permit =
            VifiKeeper.IssuerPermit({amount: type(uint256).max, nonce: 7, deadline: block.timestamp, signature: ""});
        safe.approveDigest(
            Permit2Digest.seedDigest(
                block.chainid, Addresses.PERMIT2, address(keeper), p, permit.amount, permit.nonce, permit.deadline
            )
        );

        bytes32 id = keeper.createCurrency(p, permit);

        assertGt(ssAMMHook(address(core.currency(id).ssammKey.hooks)).shares(address(safe)), 0, "the Safe was seeded");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              A Guarantor deposits by permit                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    uint256 internal constant JOIN_FT = 1_000e18;
    uint256 internal constant JOIN_FIAT = 1_000e6;

    /// @dev Gives `who` both legs of a `JOIN_FT` deposit into `id` and approves Permit2 for each.
    function _fund(address who, bytes32 id) internal {
        MetaVifi.Currency memory c = core.currency(id);
        deal(address(c.ft), who, JOIN_FT);
        fundCNGN(who, JOIN_FIAT);
        _approvePermit2(who, address(c.ft));
        _approvePermit2(who, c.rwaFiat);
    }

    function test_addLiquidity_depositsThroughTheGuarantorsSignedPermit() public {
        bytes32 id = _admit(_params("NGN"));
        address bob = makeAddr("bob the guarantor");
        _fund(bob, id);

        uint256 shares = _deposit(bob, id, JOIN_FT, JOIN_FIAT, 1);

        assertGt(shares, 0, "the deposit minted shares");
        assertEq(ssAMMHook(address(core.currency(id).ssammKey.hooks)).shares(bob), shares, "to the signer");
        assertEq(core.currency(id).ft.balanceOf(bob), 0, "the whole FT leg left the signer");
        assertEq(IERC20(Addresses.CNGN).balanceOf(bob), 0, "and the whole fiat leg");
    }

    /// @dev The keeper rebuilds the permit from the deposit's own amounts, so a signature over
    /// less than the deposit is a signature over a different message.
    function test_addLiquidity_refusesAPermitForLessThanTheDeposit() public {
        bytes32 id = _admit(_params("NGN"));
        address bob = makeAddr("bob the guarantor");
        _fund(bob, id);
        VifiKeeper.DepositPermit memory permit = _depositPermit(bob, id, JOIN_FT - 1, JOIN_FIAT);
        vm.prank(bob);
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.addLiquidity(id, JOIN_FT, JOIN_FIAT, 1, permit);
    }

    /// @dev The keeper names its caller as the permit's owner, so a permit lifted from the
    /// mempool and submitted by someone else asks Permit2 to pull from the submitter, and fails.
    function test_addLiquidity_refusesSomeoneElsesPermit() public {
        bytes32 id = _admit(_params("NGN"));
        address alice = makeAddr("alice the guarantor");
        address mallory = makeAddr("mallory");
        _fund(alice, id);
        _fund(mallory, id);
        VifiKeeper.DepositPermit memory alices = _depositPermit(alice, id, JOIN_FT, JOIN_FIAT);
        vm.prank(mallory);
        vm.expectRevert(SignatureVerification.InvalidSigner.selector);
        keeper.addLiquidity(id, JOIN_FT, JOIN_FIAT, 1, alices);
        assertEq(IERC20(Addresses.CNGN).balanceOf(alice), JOIN_FIAT, "alice's legs never moved");
    }

    function test_addLiquidity_refusesAReplayedPermit() public {
        bytes32 id = _admit(_params("NGN"));
        address bob = makeAddr("bob the guarantor");
        _fund(bob, id);
        VifiKeeper.DepositPermit memory permit = _depositPermit(bob, id, JOIN_FT / 2, JOIN_FIAT / 2);
        vm.prank(bob);
        keeper.addLiquidity(id, JOIN_FT / 2, JOIN_FIAT / 2, 1, permit);
        vm.prank(bob);
        vm.expectRevert(INVALID_NONCE);
        keeper.addLiquidity(id, JOIN_FT / 2, JOIN_FIAT / 2, 1, permit);
    }

    function test_addLiquidity_refusesAnExpiredPermit() public {
        bytes32 id = _admit(_params("NGN"));
        address bob = makeAddr("bob the guarantor");
        _fund(bob, id);
        VifiKeeper.DepositPermit memory permit = _depositPermit(bob, id, JOIN_FT, JOIN_FIAT);
        vm.warp(permit.deadline + 1);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(SIGNATURE_EXPIRED, permit.deadline));
        keeper.addLiquidity(id, JOIN_FT, JOIN_FIAT, 1, permit);
    }

    /// @dev A contract Guarantor signs its own permit in the same transaction by EIP-1271,
    /// answering only for the one digest it is redeeming.
    function test_addLiquidity_acceptsAContractGuarantorByEip1271() public {
        bytes32 id = _admit(_params("NGN"));
        ContractGuarantor vault = new ContractGuarantor(keeper);
        deal(address(core.currency(id).ft), address(vault), JOIN_FT);
        fundCNGN(address(vault), JOIN_FIAT);

        uint256 shares = vault.deposit(id, JOIN_FT, JOIN_FIAT, 42);

        assertGt(shares, 0, "the deposit minted shares");
        assertEq(ssAMMHook(address(core.currency(id).ssammKey.hooks)).shares(address(vault)), shares, "to the vault");
    }

    /// @dev A contract with no `isValidSignature` cannot deposit: Permit2 asks every address
    /// with code through EIP-1271 and the call has nothing to answer it.
    function test_addLiquidity_refusesAContractWithoutEip1271() public {
        bytes32 id = _admit(_params("NGN"));
        address account = address(new NoSignatureAccount());
        _fund(account, id);
        VifiKeeper.DepositPermit memory permit =
            VifiKeeper.DepositPermit({nonce: 0, deadline: block.timestamp, signature: ""});
        vm.prank(account);
        vm.expectRevert();
        keeper.addLiquidity(id, JOIN_FT, JOIN_FIAT, 1, permit);
    }

    /// @dev The sharp edge the keeper's NatSpec warns of: an EIP-7702 EOA has code, so Permit2
    /// skips `ecrecover` and asks its delegate, and a delegate without EIP-1271 refuses the EOA's
    /// own good signature. Pinned so a reader does not take it for a keeper bug.
    function test_addLiquidity_refusesA7702AccountWhoseDelegateLacksEip1271() public {
        bytes32 id = _admit(_params("NGN"));
        address dave = makeAddr("dave");
        _fund(dave, id);
        VifiKeeper.DepositPermit memory permit = _depositPermit(dave, id, JOIN_FT, JOIN_FIAT);
        vm.etch(dave, abi.encodePacked(hex"ef0100", address(new NoSignatureAccount())));
        vm.prank(dave);
        vm.expectRevert();
        keeper.addLiquidity(id, JOIN_FT, JOIN_FIAT, 1, permit);
    }

    /// @dev The common 7702 case: a delegate that implements EIP-1271 by checking the EOA's own
    /// key. Permit2 asks the delegate, the delegate accepts the EOA's signature, and the deposit
    /// lands. The delegation is set here rather than read off the fork, whose public-key addresses
    /// anyone can re-delegate.
    function test_addLiquidity_acceptsA7702AccountWhoseDelegateImplementsEip1271() public {
        bytes32 id = _admit(_params("NGN"));
        address frank = makeAddr("frank the guarantor");
        _fund(frank, id);
        VifiKeeper.DepositPermit memory permit = _depositPermit(frank, id, JOIN_FT, JOIN_FIAT);
        vm.etch(frank, abi.encodePacked(hex"ef0100", address(new Ecdsa1271Delegate())));

        vm.prank(frank);
        uint256 shares = keeper.addLiquidity(id, JOIN_FT, JOIN_FIAT, 1, permit);

        assertGt(shares, 0, "the deposit minted shares");
        assertEq(ssAMMHook(address(core.currency(id).ssammKey.hooks)).shares(frank), shares, "to the 7702 account");
    }
}
