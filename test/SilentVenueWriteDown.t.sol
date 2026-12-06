// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {MAX_CURATOR_DELAY} from "src/interfaces/core/IAYCRegistry.sol";
import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {deployableIdleOf, idleFloorOf} from "test/utils/AycViews.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {BackingBound} from "test/BackingBound.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";

/// @notice The keeper door this suite drives, written as an interface so that the suite compiles against the code
/// before it
interface IKeeperWriteDown {
    function writeDown(address venue, uint256 w, bytes32 evidence) external;
    function writtenDown(address venue) external view returns (uint256);
}

/// @notice The fixture for the keeper door's suites: the real keeper and core with two currencies whose every loss
/// stage is funded, over one scripted venue. Needs no RPC
abstract contract SilentVenueWriteDownBase is ForkFixture {
    event AdapterWrittenDown(address indexed adapter, uint256 w, uint256 lossBooked, bytes32 evidence);

    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant PROVISION = 50_000e6;
    // Unequal to PROVISION, so a spread by escrow differs from a spread by hub
    uint256 internal constant PROVISION_2 = 30_000e6;
    uint256 internal constant MINT_IN = 10_000e6;
    uint256 internal constant MINT_IN_2 = 4_000e6;
    uint256 internal constant HUB_PUSH = 4_000e6;
    uint256 internal constant GAMMA_30BPS = 0.003e18;
    uint256 internal constant ALPHA_60PCT = 6_000;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant DONATION = 1_000e6;
    uint256 internal constant TX_GAS = 16_777_216;
    // The 21,000 a transaction costs and the calldata of the call, at most 16 gas a byte
    uint256 internal constant TX_EXTRA = 21_000 + 200 * 16;
    bytes32 internal constant EVIDENCE = keccak256("post-mortem");
    bytes4 internal constant NOT_READY = bytes4(keccak256("AccessManagerNotReady(bytes32)"));
    bytes4 internal constant FREEZE_NOT_OVER = bytes4(keccak256("AYC__FreezeNotOver(address,uint256)"));
    // How long before its freeze window ends a write-down is admitted.
    uint256 internal constant WRITE_DOWN_LEAD = 1 days;
    // The shortest freeze window a listing admits: the Curator's longest delay plus the lead.
    uint256 internal constant FREEZE_FLOOR = 4 days;
    bytes4 internal constant GAS_BELOW_FLOOR = bytes4(keccak256("AYC__GasBelowFloor(uint256,uint256)"));

    MetaVifiHarness internal meta;
    GasScriptedVenue internal venue;
    bytes32 internal idA;
    bytes32 internal idB;
    uint256 internal silentStart;

    struct Claim {
        uint256 float;
        uint256 hub;
        uint256 fees;
        uint256 purse;
        uint256 beta;
    }

    function setUp() public override {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);
        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        _runAt(Addresses.POOL_MANAGER, vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input"));
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        _runAt(Addresses.CNGN, abi.encodePacked(type(MockFiat).creationCode, abi.encode("cNGN", "cNGN", uint8(6))));

        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        venue = new GasScriptedVenue(address(meta), Addresses.USDC);
        meta.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, 21 days, FREEZE_FLOOR, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createCurrency(string memory currencyName, uint256 provision) internal returns (bytes32) {
        ssAMMHook hook = _deployHookFor(1_000);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, _gateFor("NGN")),
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA_30BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_60PCT,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    function _mint(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
    }

    function _ids() internal view returns (bytes32[] memory ids) {
        ids = new bytes32[](2);
        ids[0] = idA;
        ids[1] = idB;
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    function _claim() internal view returns (Claim memory k) {
        k.float = meta.aU();
        bytes32[] memory ids = _ids();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            k.hub += c.hU;
            k.fees += c.qU;
            k.beta += c.bU;
            k.purse += _cU(meta, ids[i]);
        }
    }

    function _vaultClaim(Claim memory k) internal pure returns (uint256) {
        return k.float + k.hub + k.fees + k.purse;
    }

    function _assertBackingCoversBuckets(string memory when) internal view {
        assertLe(BackingBound.mU(meta, _ids()), BackingBound.valueAum(meta), when);
    }

    /// @dev Two currencies with every stage of the vault's claim funded and none equal to another, every dollar
    /// but the buffer floor at the venue, the venue silent and its freeze window over
    function _fixtureWithEveryStageFunded() internal {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        idB = _createCurrency("GHS", PROVISION_2);
        _mint(idA, MINT_IN);
        _mint(idB, MINT_IN_2);
        meta.pushToHub(idA, HUB_PUSH);
        meta.pushToHub(idB, HUB_PUSH);
        meta.deployIdle(address(venue), deployableIdleOf(meta));

        Claim memory k = _claim();
        assertGt(k.float, 0, "the float stage has something to take");
        assertGt(k.hub, 0, "the hub stage has something to take");
        assertGt(k.fees, 0, "the fee stage has something to take");
        assertGt(k.purse, 0, "the purse stage has something to take");
        assertGt(k.beta, 0, "Beta is non-empty, so stepping over it is a real claim");
        assertEq(_idle(), idleFloorOf(meta), "only the buffer floor is idle, so the loss is the residual");
        assertGt(meta.aycMarked(address(venue)), _vaultClaim(k), "the venue can lose more than the claim holds");
        _silence();
    }

    /// @dev The venue stops answering, one mark stamps the silence, and the window passes
    function _silence() internal {
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Revert, 0);
        keeper.markYield();
        silentStart = vm.getBlockTimestamp();
        vm.warp(silentStart + FREEZE_FLOOR);
    }

    function _writeDownBy(uint256 loss) internal {
        IKeeperWriteDown(address(keeper)).writeDown(address(venue), meta.aycMarked(address(venue)) - loss, EVIDENCE);
    }

    function _donate(uint256 amount) internal {
        fundUSDC(makeAddr("donor"), amount);
        vm.prank(makeAddr("donor"));
        IERC20(Addresses.USDC).transfer(address(meta), amount);
    }
}

/// @notice The Curator's write-down of a silent venue through the real keeper and the real core. It checks the
/// stages in order, the delay and the Guardian's cancel on the keeper door, and the gas the door needs against the
/// transaction cap
contract SilentVenueWriteDownTest is SilentVenueWriteDownBase {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Stages, in their order                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_writeDown_theFloatIsSpentFirstAndAlone() public {
        _fixtureWithEveryStageFunded();
        Claim memory was = _claim();
        uint256 navBefore = meta.navL();
        uint256 marked = meta.aycMarked(address(venue));

        uint256 loss = was.float / 2;
        vm.expectEmit(true, false, false, true, address(meta));
        emit AdapterWrittenDown(address(venue), marked - loss, loss, EVIDENCE);
        _writeDownBy(loss);

        Claim memory now_ = _claim();
        assertEq(now_.float, was.float - loss, "the float took the whole loss");
        assertEq(now_.hub, was.hub, "the hub is untouched while the float covers");
        assertEq(now_.fees, was.fees, "the fees are untouched");
        assertEq(now_.purse, was.purse, "the purse is untouched");
        assertEq(now_.beta, was.beta, "Beta is untouched");
        assertEq(navBefore - meta.navL(), loss, "navL fell by what was booked");
        assertEq(meta.aycMarked(address(venue)), marked - loss, "the watermark is w");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), loss, "the fall is recorded");
        _assertBackingCoversBuckets("after the float stage");
    }

    function test_writeDown_theHubIsUntouchedUntilTheFloatIsGone() public {
        _fixtureWithEveryStageFunded();
        Claim memory was = _claim();

        uint256 fromHub = was.hub / 2;
        _writeDownBy(was.float + fromHub);

        Claim memory now_ = _claim();
        assertEq(now_.float, 0, "the float drained first");
        assertEq(now_.hub, was.hub - fromHub, "the hub took the remainder");
        assertEq(now_.fees, was.fees, "the fees are untouched");
        assertEq(now_.purse, was.purse, "the purse is untouched");
        assertEq(now_.beta, was.beta, "Beta is untouched");
        _assertBackingCoversBuckets("after the hub stage");
    }

    function test_writeDown_theFeesAreSpentBeforeThePurse() public {
        _fixtureWithEveryStageFunded();
        Claim memory was = _claim();

        uint256 fromFees = was.fees / 2;
        _writeDownBy(was.float + was.hub + fromFees);

        Claim memory now_ = _claim();
        assertEq(now_.float, 0, "the float is gone");
        assertEq(now_.hub, 0, "the hub is gone");
        assertEq(now_.fees, was.fees - fromFees, "the fees took the remainder");
        assertEq(now_.purse, was.purse, "the purse is untouched while any fee is left");
        assertEq(now_.beta, was.beta, "Beta is untouched");
        _assertBackingCoversBuckets("after the fee stage");
    }

    function test_writeDown_thePurseIsSpentLastAsAnEscrowDebit() public {
        _fixtureWithEveryStageFunded();
        Claim memory was = _claim();
        uint256 escrowBefore = meta.currency(idA).sU + meta.currency(idB).sU;
        uint256 fromPurse = was.purse / 2;

        _writeDownBy(was.float + was.hub + was.fees + fromPurse);

        Claim memory now_ = _claim();
        assertEq(now_.float + now_.hub + now_.fees, 0, "the three stages above are gone");
        assertEq(now_.purse, was.purse - fromPurse, "the purse took the remainder");
        assertEq(now_.beta, was.beta, "Beta is untouched");
        assertEq(meta.currency(idA).sU + meta.currency(idB).sU, escrowBefore - fromPurse, "the purse is an S_U debit");
        _assertBackingCoversBuckets("after the purse stage");
    }

    function test_writeDown_spreadsTheHubStageByEscrow() public {
        _fixtureWithEveryStageFunded();
        Claim memory was = _claim();
        uint256 hubA = meta.currency(idA).hU;
        uint256 hubB = meta.currency(idB).hU;
        DataTypes.Currency memory ca = meta.currency(idA);
        DataTypes.Currency memory cb = meta.currency(idB);
        uint256 eA = ca.sU + ca.qU + ca.bU + ca.hU;
        uint256 eB = cb.sU + cb.qU + cb.bU + cb.hU;
        assertEq(hubA, hubB, "equal hubs, so a hub-weighted split would be 50/50");
        assertGt(eA, eB, "unequal escrows");

        uint256 fromHub = was.hub / 2;
        _writeDownBy(was.float + fromHub);

        uint256 tookA = hubA - meta.currency(idA).hU;
        uint256 tookB = hubB - meta.currency(idB).hU;
        assertEq(tookA + tookB, fromHub, "the stage took what it was handed");
        assertApproxEqAbs(tookA, Math.mulDiv(fromHub, eA, eA + eB), 1, "the first currency paid its escrow share");
        assertGt(tookA, tookB, "the larger escrow carried more");
    }

    /// @dev A donation is backing no bucket claims: it absorbs first, and only the rest reaches the float
    function test_writeDown_slackAbsorbsFirstAndOnlyTheResidualReachesTheFloat() public {
        _fixtureWithEveryStageFunded();
        _donate(DONATION);
        Claim memory was = _claim();
        uint256 bite = 500e6;

        _writeDownBy(DONATION + bite);

        Claim memory now_ = _claim();
        assertEq(was.float - now_.float, bite, "the float paid the residual, not the loss");
        assertEq(now_.hub, was.hub, "nothing below the float was reached");
        assertEq(
            IKeeperWriteDown(address(meta)).writtenDown(address(venue)), DONATION + bite, "the whole fall is recorded"
        );
        _assertBackingCoversBuckets("after slack and the float shared the loss");
    }

    function test_writeDown_slackThatCoversTheWholeFallBooksNothing() public {
        _fixtureWithEveryStageFunded();
        _donate(DONATION);
        Claim memory was = _claim();
        uint256 marked = meta.aycMarked(address(venue));

        vm.expectEmit(true, false, false, true, address(meta));
        emit AdapterWrittenDown(address(venue), marked - DONATION, 0, EVIDENCE);
        _writeDownBy(DONATION);

        Claim memory now_ = _claim();
        assertEq(now_.float, was.float, "no bucket moved");
        assertEq(now_.hub, was.hub, "no bucket moved");
        assertEq(meta.aycMarked(address(venue)), marked - DONATION, "the watermark is still w");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), DONATION, "and the fall is recorded");
    }

    function test_writeDown_absorbsExactlyTheWholeVaultClaim() public {
        _fixtureWithEveryStageFunded();
        Claim memory was = _claim();
        uint256 marked = meta.aycMarked(address(venue));
        uint256 claim = _vaultClaim(was);

        _writeDownBy(claim);

        Claim memory now_ = _claim();
        assertEq(now_.float + now_.hub + now_.fees + now_.purse, 0, "every stage is spent");
        assertEq(now_.beta, was.beta, "Beta is exactly where it started");
        assertEq(meta.aycMarked(address(venue)), marked - claim, "the watermark is w");
        assertEq(BackingBound.mU(meta, _ids()), BackingBound.valueAum(meta), "the bound holds as an equality");
    }

    /// @dev One unit past the claim the write-down does not refuse: it books what the stages hold and escalates the
    /// rest, and the watermark is w
    function test_writeDown_escalatesOnePastTheVaultClaimRatherThanRefusing() public {
        _fixtureWithEveryStageFunded();
        Claim memory was = _claim();
        uint256 marked = meta.aycMarked(address(venue));
        uint256 claim = _vaultClaim(was);

        _writeDownBy(claim + 1);

        Claim memory now_ = _claim();
        assertEq(now_.float + now_.hub + now_.fees + now_.purse, 0, "the stages were spent, not unwound");
        assertEq(meta.aycMarked(address(venue)), marked - claim - 1, "the watermark is w");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), claim + 1, "the whole fall is recorded");
        _assertBackingCoversBuckets("the bound is restored inside the one call");
    }

    /// @dev The float the vault has reserved for its redemptions is the last stage of its claim: a write-down
    /// spends the free float, then the hubs, and leaves the reservation whole
    function test_writeDown_aReservedFloatIsLeftWholeWhileTheHubStillHolds() public {
        _fixtureWithEveryStageFunded();
        vm.prank(lp);
        uint256 reserved = meta.reserveFloat(type(uint256).max);
        assertGt(reserved, 0, "fixture: the vault reserved part of the float");
        Claim memory was = _claim();
        uint256 free = was.float - reserved;
        uint256 fromHub = was.hub / 2;

        _writeDownBy(free + fromHub);

        Claim memory now_ = _claim();
        assertEq(now_.float, reserved, "only the reservation is left of the float");
        assertEq(meta.aResU(), reserved, "and it is whole");
        assertEq(now_.hub, was.hub - fromHub, "the hub took the rest");
        _assertBackingCoversBuckets("with a reservation held");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The Curator's delay and the veto              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A Curator at the compiled maximum delay on a venue listed at the shortest window: scheduled when the
    /// silence is stamped, the write-down lands when it is admitted, a lead before the window ends, and not before
    function test_delayedCurator_schedulesAtTheSilenceAndLandsWhenItIsAdmitted() public {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        address curator = makeAddr("delayedCurator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, uint32(MAX_CURATOR_DELAY));
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Revert, 0);
        keeper.markYield();
        uint256 start = vm.getBlockTimestamp();

        bytes memory data = abi.encodeCall(IKeeperWriteDown.writeDown, (address(venue), 0, EVIDENCE));
        vm.prank(curator);
        governance.schedule(address(keeper), data, 0);

        bytes32 operation = governance.hashOperation(curator, address(keeper), data);
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(NOT_READY, operation));
        governance.execute(address(keeper), data);

        vm.warp(start + MAX_CURATOR_DELAY);
        assertEq(vm.getBlockTimestamp(), start + FREEZE_FLOOR - WRITE_DOWN_LEAD, "the delay ends when it is admitted");
        uint256 marked = meta.aycMarked(address(venue));
        vm.prank(curator);
        governance.execute(address(keeper), data);

        assertEq(meta.aycMarked(address(venue)), 0, "the scheduled write-down landed");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), marked, "and recorded the fall");
    }

    /// @dev A Curator whose delay is shorter than the window by more than the lead runs ahead of it, and the core
    /// refuses until the write-down is admitted
    function test_delayedCurator_aShorterDelayStillWaitsForTheLead() public {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        address curator = makeAddr("delayedCurator");
        uint32 delay = uint32(MAX_CURATOR_DELAY - 2 days);
        governance.grantRole(governance.CURATOR_ROLE(), curator, delay);
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Revert, 0);
        keeper.markYield();
        uint256 start = vm.getBlockTimestamp();

        bytes memory data = abi.encodeCall(IKeeperWriteDown.writeDown, (address(venue), 0, EVIDENCE));
        vm.prank(curator);
        governance.schedule(address(keeper), data, 0);
        vm.warp(start + delay);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(FREEZE_NOT_OVER, address(venue), start + FREEZE_FLOOR - WRITE_DOWN_LEAD));
        governance.execute(address(keeper), data);
    }

    function test_delayedCurator_cannotCallTheKeeperDirectly() public {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        address curator = makeAddr("delayedCurator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, uint32(MAX_CURATOR_DELAY));
        _silence();

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(VifiKeeper.NotAuthorized.selector, curator, IKeeperWriteDown.writeDown.selector)
        );
        IKeeperWriteDown(address(keeper)).writeDown(address(venue), 0, EVIDENCE);
    }

    function test_delayedCurator_theGuardianCancelsAScheduledWriteDown() public {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        address curator = makeAddr("delayedCurator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, uint32(MAX_CURATOR_DELAY));
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Revert, 0);
        keeper.markYield();
        uint256 start = vm.getBlockTimestamp();
        uint256 marked = meta.aycMarked(address(venue));

        bytes memory data = abi.encodeCall(IKeeperWriteDown.writeDown, (address(venue), 0, EVIDENCE));
        vm.prank(curator);
        governance.schedule(address(keeper), data, 0);
        // The test contract holds the Guardian role
        governance.cancel(curator, address(keeper), data);

        vm.warp(start + MAX_CURATOR_DELAY);
        vm.prank(curator);
        vm.expectRevert();
        governance.execute(address(keeper), data);
        assertEq(meta.aycMarked(address(venue)), marked, "the veto held");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The gas it needs                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A venue that burns every read to its cap: the write-down needs the same gas floor as the mark, refuses
    /// below it, and fits the transaction cap above it
    function test_writeDown_atTheTransactionGasCapWithAVenueThatBurnsEveryRead() public {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        uint256 cap = meta.admissionParams(address(venue)).readGas;
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, cap - 20_000);
        venue.script(IBaseAYCAdapter.priceUpdatedAt.selector, GasScriptedVenue.Mode.Burn, 0);
        venue.script(IBaseAYCAdapter.principal.selector, GasScriptedVenue.Mode.Spend, cap - 20_000);
        keeper.markYield();
        vm.warp(vm.getBlockTimestamp() + MAX_CURATOR_DELAY);
        uint256 marked = meta.aycMarked(address(venue));

        bytes memory data = abi.encodeCall(IKeeperWriteDown.writeDown, (address(venue), 0, EVIDENCE));
        uint256 snapshot = vm.snapshotState();
        (bool refused, bytes memory reason) = address(keeper).call{gas: 700_000}(data);
        assertFalse(refused, "below the floor the door refuses");
        assertEq(bytes4(reason), GAS_BELOW_FLOOR, "with the floor error, not a read cut short");
        assertEq(meta.aycMarked(address(venue)), marked, "and the venue is untouched");
        assertTrue(vm.revertToState(snapshot));

        uint256 gasBefore = gasleft();
        (bool ok,) = address(keeper).call{gas: TX_GAS - TX_EXTRA}(data);
        emit log_named_uint("gas of a write-down against a venue that burns every read", gasBefore - gasleft());
        assertTrue(ok, "the write-down fits the transaction cap");
        assertEq(meta.aycMarked(address(venue)), 0, "and it landed");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), marked, "recording the fall");
    }
}
