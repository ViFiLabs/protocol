// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {CoreProxy} from "test/utils/CoreProxy.sol";
import {PlainLogic} from "test/utils/UpgradeMocks.sol";
import {newVault, VaultBuilder} from "test/utils/VaultProxy.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

/// @dev The next vault logic of these tests: it appends one variable
contract VifiUSDCNext is VifiUSDC {
    uint256 public appended;

    constructor(address _metaVifi, address _usdc, address _governance) VifiUSDC(_metaVifi, _usdc, _governance) {}

    function setAppended(uint256 value) external {
        appended = value;
    }
}

/// @dev A signed Safe transaction: anyone who holds it can send it, and it runs as the Safe
contract SignedSafe {
    address internal target;
    bytes internal data;

    function sign(address _target, bytes calldata _data) external {
        target = _target;
        data = _data;
    }

    function send() external {
        (bool ok, bytes memory ret) = target.call(data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 0x20), mload(ret))
            }
        }
    }
}

/// @dev A listed venue that sends a signed Safe transaction from inside each withdrawal and keeps the refusal
contract SendingVenue is BaseAYCAdapter {
    SignedSafe internal safe;
    bytes public refusal;

    constructor(address _metaVifi, address _usdc) BaseAYCAdapter(_metaVifi, _usdc) {}

    function arm(SignedSafe _safe) external {
        safe = _safe;
    }

    function _deploy(uint256) internal override {}

    function _withdraw(uint256 amount, address to) internal override {
        _send();
        i_usdc.transfer(to, amount);
    }

    function _withdrawAll(address to) internal override {
        _send();
        i_usdc.transfer(to, i_usdc.balanceOf(address(this)));
    }

    function _send() internal {
        if (address(safe) == address(0)) return;
        try safe.send() {}
        catch (bytes memory why) {
            refusal = why;
        }
    }

    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    function valuationRoundingBound() external pure override returns (uint256) {
        return 0;
    }

    function priceUpdatedAt() external view override returns (uint256) {
        return block.timestamp;
    }

    function withdrawableNow() external view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }

    function _grossValueUSD() internal view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }
}

/// @notice The upgrades of vifiUSDC over a live core. The upgrade timelock is the core's upgrader, and this contract
/// holds every role
contract VifiUSDCUpgradeTest is ForkFixture {
    uint256 internal constant DELAY = 2 days;
    uint64 internal constant COOLDOWN = 7 days;
    uint64 internal constant EPOCH_LENGTH = 14 days;
    uint256 internal constant DEPOSIT = 1_000e6;
    uint16 internal constant ENTRY_EXIT_FEE_BPS = 25;
    uint16 internal constant MGMT_FEE_BPS = 100;
    uint16 internal constant PERF_FEE_BPS = 1_000;
    /// @dev The two holders of the redemption scenario, its one currency, and the float left out of the hub, too
    /// little to fund the first holder's epoch whole
    uint256 internal constant LP_DEPOSIT = 100_000e6;
    uint256 internal constant ALICE_DEPOSIT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant FLOAT_LEFT = 30_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    /// @dev A venue cap above everything these tests deposit
    uint256 internal constant VENUE_CAP = 10_000e6;
    /// @dev The vault's linear storage: the ERC-20 and permit slots, then its own
    uint256 internal constant VAULT_SLOTS = 24;

    MetaVifi internal meta;
    TimelockController internal timelock;
    SignedSafe internal safe;
    VifiUSDC internal vault;
    VifiUSDCNext internal next;
    address internal ownerSafe = makeAddr("owner safe");
    address internal stranger = makeAddr("stranger");
    address internal alice = makeAddr("alice");

    struct Outcome {
        uint256 lpUsdc;
        uint256 aliceUsdc;
        uint256 aU;
        uint256 aResU;
        uint256 owed;
        uint256 fees;
        uint256 supply;
        uint256 firstObligation;
        uint256 secondObligation;
    }

    function setUp() public override {
        super.setUp();
        governance = _deployGovernance(address(this));
        safe = new SignedSafe();
        timelock = Deploy.upgradeTimelock(DELAY, ownerSafe, address(safe), address(this));
        address implementation = address(
            new MetaVifi(
                Addresses.USDC,
                Addresses.POOL_MANAGER,
                RR_MAX,
                address(governance),
                PAUSE_MAX,
                DEFEND_WINDOW,
                DEFEND_CAP_BPS,
                _terminationParams(),
                address(timelock)
            )
        );
        meta = MetaVifi(CoreProxy.wrap(implementation, _rampParams()));
        governance.bindMetaVifi(address(meta));
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        vault = newVault(address(meta), Addresses.USDC, address(governance), COOLDOWN, EPOCH_LENGTH);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        next = new VifiUSDCNext(address(meta), Addresses.USDC, address(governance));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Authority and identity                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgradeToAndCall_onlyTheUpgradeTimelockCan() public {
        address[4] memory refused = [ownerSafe, address(safe), address(this), stranger];
        for (uint256 i = 0; i < refused.length; i++) {
            vm.expectRevert(
                abi.encodeWithSelector(
                    Errors.Upgrade__NotAuthorized.selector, refused[i], UUPSUpgradeable.upgradeToAndCall.selector
                )
            );
            vm.prank(refused[i]);
            vault.upgradeToAndCall(address(next), "");
        }

        bytes memory call = _schedule(abi.encodeCall(VifiUSDCNext.setAppended, (7)));
        safe.sign(address(timelock), call);
        safe.send();

        assertEq(CoreProxy.implementationOf(address(vault)), address(next), "the new logic runs");
        assertEq(VifiUSDCNext(address(vault)).appended(), 7, "the appended variable");
    }

    function test_initialize_runsOnceAndNeverOnTheLogic() public {
        (DataTypes.UpgradeKind kind, address core, address logic) = vault.upgradeId();
        assertEq(uint256(kind), uint256(DataTypes.UpgradeKind.Vault));
        assertEq(core, address(meta));
        assertEq(CoreProxy.implementationOf(address(vault)), logic, "the vault is a proxy");
        assertNotEq(logic, address(vault));

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        vault.initialize(COOLDOWN, EPOCH_LENGTH);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        VifiUSDC(logic).initialize(COOLDOWN, EPOCH_LENGTH);
    }

    function test_initialize_refusesBadTimingsAtDeployment() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__CooldownOutOfRange.selector, uint64(0)));
        new VaultBuilder(address(meta), Addresses.USDC, address(governance), 0, EPOCH_LENGTH);

        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__EpochLengthOutOfRange.selector, uint64(31 days)));
        new VaultBuilder(address(meta), Addresses.USDC, address(governance), COOLDOWN, 31 days);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.Vault__CooldownExceedsEpochLength.selector, uint64(2 days), uint64(1 days))
        );
        new VaultBuilder(address(meta), Addresses.USDC, address(governance), 2 days, 1 days);
    }

    /// @dev A deployer builds new vault logic with one address left unset. The deployment fails, so logic bound
    /// to no core or no asset can never be queued for an upgrade.
    function test_constructor_refusesAZeroCoreOrAsset() public {
        vm.expectRevert(Errors.Vault__ZeroMetaVifi.selector);
        new VifiUSDC(address(0), Addresses.USDC, address(governance));

        vm.expectRevert(Errors.Vault__ZeroAsset.selector);
        new VifiUSDC(address(meta), address(0), address(governance));
    }

    function test_upgradeToAndCall_refusesOtherLogic() public {
        address coreLogic = CoreProxy.implementationOf(address(meta));
        address otherKind = address(new PlainLogic(address(meta), DataTypes.UpgradeKind.OracleZk));

        // The core's logic names no kind, so the read of it reverts with no data.
        vm.expectRevert(bytes(""));
        vm.prank(address(timelock));
        vault.upgradeToAndCall(coreLogic, "");

        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, DataTypes.UpgradeKind.OracleZk));
        vm.prank(address(timelock));
        vault.upgradeToAndCall(otherKind, "");
    }

    function test_upgradeToAndCall_isRefusedWhileAClaimRuns() public {
        SendingVenue venue = new SendingVenue(address(meta), Addresses.USDC);
        _list(address(venue));
        _deposit(lp, DEPOSIT);
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        bytes memory call = _schedule("");
        _requestAll(lp);
        _fulfillAt(1);

        safe.sign(address(timelock), call);
        venue.arm(safe);
        address logic = CoreProxy.implementationOf(address(vault));
        uint256 shares = vault.maxRedeem(lp);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);

        assertEq(
            venue.refusal(),
            abi.encodeWithSelector(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector),
            "the claim pulled from the venue, and the vault refused the upgrade"
        );
        assertEq(CoreProxy.implementationOf(address(vault)), logic, "the logic is unchanged");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     What an upgrade keeps                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One epoch part funded and part claimed, a second one queued and past its cutoff
    function test_upgradeToAndCall_keepsARedemptionUnderWay() public {
        uint256 snapshot = vm.snapshotState();
        Outcome memory without = _runEpochs(false);
        vm.revertToState(snapshot);
        Outcome memory with_ = _runEpochs(true);

        assertEq(CoreProxy.implementationOf(address(vault)), address(next), "not vacuous: upgraded");
        assertEq(abi.encode(with_), abi.encode(without), "payouts, ledgers and fees are the same");
    }

    function test_upgradeToAndCall_keepsTheStateAndTheMetadata() public {
        vault.setFees(ENTRY_EXIT_FEE_BPS, ENTRY_EXIT_FEE_BPS, MGMT_FEE_BPS, PERF_FEE_BPS);
        _deposit(lp, DEPOSIT);
        vm.startPrank(lp);
        vault.approve(stranger, 5e18);
        vault.setOperator(stranger, true);
        vault.requestRedeem(100e18, lp, lp);
        vm.stopPrank();

        bytes32 words = _words();
        bytes32 views = _views();
        _upgrade("");

        assertEq(_words(), words, "every slot of the vault");
        assertEq(_views(), views, "every answer about it");
        assertEq(vault.name(), "ViFi USDC");
        assertEq(vault.symbol(), "vifiUSDC");
        assertEq(vault.decimals(), 18);
        assertEq(vault.asset(), Addresses.USDC);
    }

    function test_permit_bindsTheProxyAndSurvivesAnUpgrade() public {
        (address holder, uint256 key) = makeAddrAndKey("permit holder");
        _deposit(holder, DEPOSIT);
        bytes32 domain = _permitDomain(address(vault));
        assertEq(vault.DOMAIN_SEPARATOR(), domain, "the domain names the proxy");

        PermitSignature memory used = _signPermit(key, domain, holder, 1, 0);
        vault.permit(holder, stranger, 1, type(uint256).max, used.v, used.r, used.s);
        PermitSignature memory pending = _signPermit(key, domain, holder, 2, 1);

        _upgrade("");

        assertEq(vault.DOMAIN_SEPARATOR(), domain, "unchanged by the upgrade");
        vault.permit(holder, stranger, 2, type(uint256).max, pending.v, pending.r, pending.s);
        assertEq(vault.allowance(holder, stranger), 2, "a permit signed before is accepted after");

        address replayed = ecrecover(_permitDigest(domain, holder, 1, 2), used.v, used.r, used.s);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, replayed, holder));
        vault.permit(holder, stranger, 1, type(uint256).max, used.v, used.r, used.s);

        (,, address logic) = vault.upgradeId();
        PermitSignature memory foreign = _signPermit(key, _permitDomain(logic), holder, 3, 2);
        address other = ecrecover(_permitDigest(domain, holder, 3, 2), foreign.v, foreign.r, foreign.s);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, other, holder));
        vault.permit(holder, stranger, 3, type(uint256).max, foreign.v, foreign.r, foreign.s);
    }

    function test_upgradeToAndCall_worksDuringAGlobalPause() public {
        _deposit(lp, DEPOSIT);
        _requestAll(lp);
        _fulfillAt(1);
        meta.pause(true, bytes32(0), 1 days);

        _upgrade("");

        assertEq(CoreProxy.implementationOf(address(vault)), address(next), "upgraded while paused");
        uint256 shares = vault.maxRedeem(lp);
        vm.expectRevert(Errors.Vault__ProtocolPaused.selector);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            Helpers                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _runEpochs(bool upgrade) internal returns (Outcome memory o) {
        vault.setFees(ENTRY_EXIT_FEE_BPS, ENTRY_EXIT_FEE_BPS, MGMT_FEE_BPS, PERF_FEE_BPS);
        _deposit(lp, LP_DEPOSIT);
        _deposit(alice, ALICE_DEPOSIT);
        bytes32 id = _openCurrency();
        uint256 push = meta.deployableFloat() - FLOAT_LEFT;
        meta.pushToHub(id, push);

        _requestAll(lp);
        _fulfillAt(1);
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertGt(paid, 0, "not vacuous: part funded");
        assertLt(paid, obligation, "not vacuous: not funded whole");
        uint256 part = vault.maxRedeem(lp) / 2;
        vm.prank(lp);
        vault.redeem(part, lp, lp);

        _requestAll(alice);
        (, uint64 eligible,,,,) = vault.epochAt(2);
        vm.warp(eligible);
        if (upgrade) _upgrade("");

        meta.pullFromHub(id, push);
        vault.fund();
        _redeemAll(lp);
        _fulfillAt(2);
        _redeemAll(alice);

        o.lpUsdc = IERC20(Addresses.USDC).balanceOf(lp);
        o.aliceUsdc = IERC20(Addresses.USDC).balanceOf(alice);
        o.aU = meta.aU();
        o.aResU = meta.aResU();
        o.owed = vault.outstandingObligationTotal();
        o.fees = vault.pendingManagerFees();
        o.supply = vault.totalSupply();
        (,,,, o.firstObligation,) = vault.epochAt(1);
        (,,,, o.secondObligation,) = vault.epochAt(2);
    }

    function _openCurrency() internal returns (bytes32) {
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor("NGN"),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: 0.002e18,
                thetaMin: THETA_MIN,
                alphaBps: 10_000,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _list(address venue) internal {
        _listAboveTheRamp(
            meta,
            venue,
            DataTypes.AdmissionParams(
                VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    function _deposit(address holder, uint256 assets) internal {
        fundUSDC(holder, assets);
        vm.startPrank(holder);
        IERC20(Addresses.USDC).approve(address(vault), assets);
        vault.deposit(assets, holder);
        vm.stopPrank();
    }

    function _requestAll(address holder) internal {
        uint256 shares = vault.balanceOf(holder);
        vm.prank(holder);
        vault.requestRedeem(shares, holder, holder);
    }

    function _redeemAll(address holder) internal {
        uint256 shares = vault.maxRedeem(holder);
        vm.prank(holder);
        vault.redeem(shares, holder, holder);
    }

    function _fulfillAt(uint64 epoch) internal {
        (, uint64 eligible,,,,) = vault.epochAt(epoch);
        if (eligible > vm.getBlockTimestamp()) vm.warp(eligible);
        keeper.markYield();
        vault.fulfillEpoch();
    }

    /// @dev Queues the upgrade on the timelock and lets the delay pass. Returns the Safe's execute call
    function _schedule(bytes memory data) internal returns (bytes memory) {
        bytes memory call = abi.encodeCall(vault.upgradeToAndCall, (address(next), data));
        vm.prank(ownerSafe);
        timelock.schedule(address(vault), 0, call, bytes32(0), bytes32(0), DELAY);
        vm.warp(vm.getBlockTimestamp() + DELAY);
        return abi.encodeCall(timelock.execute, (address(vault), 0, call, bytes32(0), bytes32(0)));
    }

    function _upgrade(bytes memory data) internal {
        vm.prank(address(timelock));
        vault.upgradeToAndCall(address(next), data);
    }

    function _words() internal view returns (bytes32) {
        bytes32[] memory words = new bytes32[](VAULT_SLOTS);
        for (uint256 i = 0; i < VAULT_SLOTS; i++) {
            words[i] = vm.load(address(vault), bytes32(i));
        }
        return keccak256(abi.encode(words));
    }

    function _views() internal view returns (bytes32) {
        (uint16 entry, uint16 exit_, uint16 mgmt, uint16 perf) = vault.fees();
        bytes memory balances = abi.encode(
            vault.balanceOf(lp),
            vault.balanceOf(address(vault)),
            vault.totalSupply(),
            vault.allowance(lp, stranger),
            vault.isOperator(lp, stranger),
            vault.nonces(lp),
            vault.pendingRedeemRequest(1, lp)
        );
        bytes memory config = abi.encode(entry, exit_, mgmt, perf, vault.pendingManagerFees(), vault.share());
        (bytes1 fields, string memory name, string memory version, uint256 chain, address domain,,) =
            vault.eip712Domain();
        bytes memory identity = abi.encode(
            vault.name(),
            vault.symbol(),
            vault.decimals(),
            vault.asset(),
            fields,
            name,
            version,
            chain,
            domain,
            vault.supportsInterface(type(IERC165).interfaceId),
            vault.supportsInterface(type(IERC4626).interfaceId)
        );
        assertEq(domain, address(vault), "the domain names the proxy");
        return keccak256(abi.encode(balances, config, identity));
    }

    /// @dev A signature in memory, so the permit test also compiles without via-IR, as coverage builds it.
    struct PermitSignature {
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

    function _signPermit(uint256 key, bytes32 domain, address holder, uint256 value, uint256 nonce)
        internal
        view
        returns (PermitSignature memory signature)
    {
        (signature.v, signature.r, signature.s) = vm.sign(key, _permitDigest(domain, holder, value, nonce));
    }

    function _permitDomain(address verifyingContract) internal view returns (bytes32) {
        return keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("ViFi USDC"),
                keccak256("1"),
                block.chainid,
                verifyingContract
            )
        );
    }

    function _permitDigest(bytes32 domain, address holder, uint256 value, uint256 nonce)
        internal
        view
        returns (bytes32)
    {
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"),
                holder,
                stranger,
                value,
                nonce,
                type(uint256).max
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domain, structHash));
    }
}
