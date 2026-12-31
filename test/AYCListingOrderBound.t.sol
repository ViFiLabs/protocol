// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {BackingBound} from "test/BackingBound.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {DEPTH_FEE_FLOOR_LEGS, DEPTH_FEE_FLOOR_MULTIPLE} from "src/interfaces/core/IDepth.sol";

/// @notice The bound of Cyfrin #28: when slack covers part of a loss over two venues, `markYield` lowers the
/// watermarks in listing order, so the order decides which venue's watermark falls. The total written down does
/// not depend on the order, `nav()` ends the same in both orders once both venues recover, and a deposit made
/// while slack sits outside `nav()` gains at most its share of that slack
/// @dev Runs on a local chain and needs no RPC. ForkFixture supplies the suite's deployment helpers and its fork is
/// replaced in setUp. Every ViFi contract is the real one: the core, the share vault, the keeper and two ERC-4626
/// venues behind the real adapters. The two venues are identical, so running the same state in the other listing
/// order means giving each venue the other's loss. A loss is a transfer out of a venue's vault, a recovery is USDC
/// minted into it, and slack is a plain USDC donation to the core, the one way slack arrives with no venue gain
contract AYCListingOrderBoundTest is ForkFixture {
    uint256 internal constant FLOAT = 400_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant VENUE_DEPLOYED = 20_000e6;
    // The first listing is exempt from the ramp and takes a wide cap. The second is bound by the ramp's initial share
    // of the AUM, so it takes just what it is funded with
    uint256 internal constant VENUE_CAP = 100_000e6;
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    // A mark books at most a venue's base at the listed gain rate for seven days, 76.7e6 on VENUE_DEPLOYED. A fall
    // of at most MAX_FALL on one venue is therefore booked back in one mark
    uint256 internal constant MAX_FALL = 40e6;
    uint256 internal constant MARK_WAIT = 7 days;
    // Marks after a recovery. The first books what a venue's watermark fell by, the next what was left unbooked
    uint256 internal constant RECOVERY_MARKS = 4;
    // The vault's fee caps, bps
    uint256 internal constant MAX_ENTRY_FEE_BPS = 100;
    uint256 internal constant MAX_EXIT_FEE_BPS = 100;
    uint256 internal constant MAX_MGMT_FEE_BPS = 200;
    uint256 internal constant MAX_PERF_FEE_BPS = 2_000;
    // One raw unit of share rounding on the way in and one on the way out, and one for the vault's virtual asset
    uint256 internal constant SHARE_ROUNDING = 3;
    address internal constant BURN = address(0xdead);

    IERC20 internal constant USDC = IERC20(Addresses.USDC);

    MetaVifi internal meta;
    ViFiFactory internal factory;
    VifiUSDC internal vault;
    MockERC4626 internal firstVault;
    MockERC4626 internal secondVault;
    ERC4626Adapter internal first;
    ERC4626Adapter internal second;
    bytes32 internal id;
    address internal bob = makeAddr("bob");
    address internal donor = makeAddr("donor");

    /// @dev What one listing order leaves behind
    struct Outcome {
        uint256 fall; // the value the two venues lost, USDC 6 dp
        uint256 slack; // value(AUM) less the booked claims before the loss, USDC 6 dp
        uint256 written; // what the mark lowered the two watermarks by, USDC 6 dp
        uint256 navAfterMark; // nav() after the loss mark, WAD
        uint256 navEnd; // nav() after both venues recovered and the marks ran, WAD
        uint256 markedFirst; // the first venue's watermark after the loss mark
        uint256 markedSecond; // the second venue's watermark after the loss mark
        uint256 marksEnd; // the two watermarks after the recovery marks
    }

    function setUp() public override {
        _startLocalChain();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        vault = newVault(address(meta), Addresses.USDC, meta.governance(), 1 days, 2 days);
        VifiGovernance(meta.governance()).bindVault(address(vault));
        meta.setVault(address(vault));

        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        USDC.approve(address(vault), FLOAT);
        vault.deposit(FLOAT, lp);
        vm.stopPrank();

        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        firstVault = new MockERC4626(USDC, "first", "first");
        secondVault = new MockERC4626(USDC, "second", "second");
        first = _list(firstVault, VENUE_CAP);
        second = _list(secondVault, VENUE_DEPLOYED);
        assertEq(meta.adapters(0), address(first), "fixture: the first venue is listed first");
        assertEq(meta.adapters(1), address(second), "fixture: the second venue is listed second");
        meta.deployIdle(address(first), VENUE_DEPLOYED);
        meta.deployIdle(address(second), VENUE_DEPLOYED);
    }

    function _list(MockERC4626 venueVault, uint256 cap) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(venueVault));
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                cap, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /// @dev Stands up what ForkFixture would have read from the Base fork, at the same addresses
    function _startLocalChain() internal {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);
        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        bytes memory poolManagerInitcode = vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input");
        _runAt(Addresses.POOL_MANAGER, poolManagerInitcode);
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        _runAt(Addresses.CNGN, abi.encodePacked(type(MockFiat).creationCode, abi.encode("cNGN", "cNGN", uint8(6))));
    }

    /// @dev Runs a constructor at a chosen address
    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    /*  moving the venues and the backing  */

    /// @dev A venue's vault loses USDC, as a lending vault does when a market it supplies takes bad debt
    function _lose(MockERC4626 venueVault, uint256 amount) internal {
        vm.prank(address(venueVault));
        USDC.transfer(BURN, amount);
    }

    /// @dev The same USDC comes back into the vault
    function _recover(MockERC4626 venueVault, uint256 amount) internal {
        MockUSDC(Addresses.USDC).mint(address(venueVault), amount);
    }

    /// @dev A plain transfer to the core: backing that no bucket carries
    function _donate(uint256 amount) internal {
        fundUSDC(donor, amount);
        vm.prank(donor);
        USDC.transfer(address(meta), amount);
    }

    function _wait() internal {
        vm.warp(vm.getBlockTimestamp() + MARK_WAIT);
    }

    function _ids() internal view returns (bytes32[] memory ids) {
        ids = new bytes32[](1);
        ids[0] = id;
    }

    function _venueValue() internal view returns (uint256) {
        return first.valuationInUSDC() + second.valuationInUSDC();
    }

    function _watermarks() internal view returns (uint256) {
        return meta.aycMarked(address(first)) + meta.aycMarked(address(second));
    }

    /// @dev value(AUM) less every booked claim, USDC 6 dp, floored at zero
    function _slack() internal view returns (uint256) {
        uint256 value = BackingBound.valueAum(meta);
        uint256 booked = BackingBound.mU(meta, _ids());
        return value > booked ? value - booked : 0;
    }

    /// @dev One listing order: slack, then the first venue loses lossFirst and the second lossSecond, one mark
    /// books the loss, both venues recover, and marks a week apart book what the recovery allows
    function _run(uint256 lossFirst, uint256 lossSecond, uint256 donation) internal returns (Outcome memory o) {
        _donate(donation);
        o.slack = _slack();
        uint256 valueBefore = _venueValue();
        uint256 marksBefore = _watermarks();

        _lose(firstVault, lossFirst);
        _lose(secondVault, lossSecond);
        o.fall = valueBefore - _venueValue();

        keeper.markYield();
        o.written = marksBefore - _watermarks();
        o.markedFirst = meta.aycMarked(address(first));
        o.markedSecond = meta.aycMarked(address(second));
        o.navAfterMark = meta.nav();

        _recover(firstVault, lossFirst);
        _recover(secondVault, lossSecond);
        for (uint256 i = 0; i < RECOVERY_MARKS; i++) {
            _wait();
            keeper.markYield();
        }
        o.navEnd = meta.nav();
        o.marksEnd = _watermarks();
    }

    /// @dev What the loss leaves for the vault's claim: the fall past the slack
    function _expectedWritten(Outcome memory o) internal pure returns (uint256) {
        return o.fall > o.slack ? o.fall - o.slack : 0;
    }

    /*  the total written down  */

    /// @dev The same two-venue state in both listing orders. Slack covers part of the loss, so the order decides which
    /// watermark falls, and the total written down is the fall past the slack either way. Once both venues recover and
    /// the marks have run, nav() is the same
    /// @dev Unoptimized, 1,000 runs took 6.09 seconds, so the default profile is capped at 256.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_markYield_totalWrittenDownDoesNotDependOnListingOrder(
        uint256 firstSeed,
        uint256 secondSeed,
        uint256 slackSeed
    ) public {
        uint256 a = bound(firstSeed, 1, MAX_FALL);
        uint256 b = bound(secondSeed, 1, MAX_FALL);
        uint256 donation = bound(slackSeed, 0, a + b);

        uint256 snapshot = vm.snapshotState();
        Outcome memory ab = _run(a, b, donation);
        vm.revertToState(snapshot);
        Outcome memory ba = _run(b, a, donation);

        assertApproxEqAbs(ab.fall, ba.fall, 1, "fixture: the two orders lose the same value");
        assertApproxEqAbs(ab.written, _expectedWritten(ab), 1, "the total is the fall past the slack");
        assertApproxEqAbs(ba.written, _expectedWritten(ba), 1, "in the other order too");
        assertApproxEqAbs(ab.written, ba.written, 1, "so the total does not depend on the listing order");
        assertApproxEqAbs(ab.navAfterMark, ba.navAfterMark, 1e12, "nav() after the loss mark agrees");
        assertApproxEqAbs(ab.navEnd, ba.navEnd, 1e12, "nav() ends the same once both venues recover");
        assertApproxEqAbs(ab.marksEnd, ba.marksEnd, 1, "and so do the watermarks");
    }

    /// @dev Not vacuous: the order does decide which watermark falls. Slack of 25 covers part of the 40 lost, so 15 is
    /// written down. Listed first, the venue that lost 30 takes the 15 and the venue behind it keeps its watermark.
    /// With the losses swapped the first venue takes the 10 it lost and the second the other 5
    function test_markYield_listingOrderDecidesWhichWatermarkFallsButNotTheTotal() public {
        uint256 w0 = meta.aycMarked(address(first));
        assertEq(w0, meta.aycMarked(address(second)), "fixture: equal watermarks");

        uint256 snapshot = vm.snapshotState();
        Outcome memory ab = _run(30e6, 10e6, 25e6);
        vm.revertToState(snapshot);
        Outcome memory ba = _run(10e6, 30e6, 25e6);

        assertApproxEqAbs(ab.written, 15e6, 2, "fixture: 15 is written down");
        assertApproxEqAbs(ba.written, 15e6, 2, "in both orders");
        assertApproxEqAbs(w0 - ab.markedFirst, 15e6, 2, "the first venue takes all 15");
        assertEq(ab.markedSecond, w0, "and the second keeps its watermark");
        assertApproxEqAbs(w0 - ba.markedFirst, 10e6, 2, "swapped, the first takes its own 10");
        assertApproxEqAbs(w0 - ba.markedSecond, 5e6, 2, "and the second the other 5");
        assertApproxEqAbs(ab.navEnd, ba.navEnd, 1e12, "nav() ends the same");
    }

    /*  a deposit while slack sits outside nav()  */

    /// @dev The first venue gains and the second loses, a mark books what the venues' rates allow after `age`, a
    /// deposit buys in, and a week later the next mark books what was left. Returns the slack outside nav() and nav()
    /// at the deposit, and what the deposit's shares are worth at the end
    function _depositWhileSlackIsOutside(uint256 gain, uint256 loss, uint256 age, uint256 deposit)
        internal
        returns (uint256 slack, uint256 navAtDeposit, uint256 valueAfter)
    {
        _recover(firstVault, gain);
        _lose(secondVault, loss);
        vm.warp(vm.getBlockTimestamp() + age);
        keeper.markYield();

        slack = _slack();
        navAtDeposit = meta.nav();

        fundUSDC(bob, deposit);
        vm.startPrank(bob);
        USDC.approve(address(vault), deposit);
        uint256 shares = vault.deposit(deposit, bob);
        vm.stopPrank();

        _wait();
        keeper.markYield();
        valueAfter = vault.convertToAssets(shares);
    }

    /// @dev Each fee at a value the vault accepts: the entry and exit fees between the depth floor and their caps, the
    /// management and performance fees between zero and theirs
    function _setFees(uint256 feeSeed) internal {
        uint256 floorBps = Math.ceilDiv(meta.depthNavCapBps() * DEPTH_FEE_FLOOR_MULTIPLE, DEPTH_FEE_FLOOR_LEGS);
        uint256 entry = bound(feeSeed, floorBps, MAX_ENTRY_FEE_BPS);
        uint256 exit = bound(feeSeed >> 16, floorBps, MAX_EXIT_FEE_BPS);
        uint256 mgmt = bound(feeSeed >> 32, 0, MAX_MGMT_FEE_BPS);
        uint256 perf = bound(feeSeed >> 48, 0, MAX_PERF_FEE_BPS);
        // forge-lint: disable-next-line(unsafe-typecast) , each value is bounded by its fee cap, all far below uint16 max
        vault.setFees(uint16(entry), uint16(exit), uint16(mgmt), uint16(perf));
    }

    /// @dev A deposit made while slack sits outside nav() gains no more than deposit * slack / nav(), whatever the
    /// fees. The gain is what its shares redeem for after the mark that books the slack, less the deposit. The
    /// tolerance is the share rounding on the way in and out and the vault's one virtual asset unit
    /// @dev Unoptimized, 1,000 runs took 3.26 seconds, so the default profile is capped at 256.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_deposit_gainsAtMostItsShareOfTheSlackOutsideNav(
        uint256 gainSeed,
        uint256 lossSeed,
        uint256 ageSeed,
        uint256 depositSeed,
        uint256 feeSeed,
        bool withFees
    ) public {
        uint256 gain = bound(gainSeed, 0, MAX_FALL);
        uint256 loss = bound(lossSeed, 0, MAX_FALL);
        uint256 age = bound(ageSeed, 1 hours, 3 days);
        uint256 deposit = bound(depositSeed, 1_000e6, 200_000e6);
        if (withFees) _setFees(feeSeed);

        (uint256 slack, uint256 navAtDeposit, uint256 valueAfter) =
            _depositWhileSlackIsOutside(gain, loss, age, deposit);

        uint256 gained = valueAfter > deposit ? valueAfter - deposit : 0;
        uint256 ceiling = Math.mulDiv(deposit, slack, navAtDeposit / 1e12);
        assertLe(gained, ceiling + SHARE_ROUNDING, "the deposit gains at most its share of the slack");
    }

    /// @dev Not vacuous: 40 of gain on the first venue, one day of allowance booked, the rest outside nav(). The deposit
    /// does gain, and no more than the bound
    function test_deposit_gainsItsShareOfTheSlackOutsideNav() public {
        (uint256 slack, uint256 navAtDeposit, uint256 valueAfter) =
            _depositWhileSlackIsOutside(MAX_FALL, 0, 1 days, 10_000e6);

        uint256 gained = valueAfter - 10_000e6;
        uint256 ceiling = Math.mulDiv(10_000e6, slack, navAtDeposit / 1e12);
        console.log("slack outside nav() (raw USDC)", slack);
        console.log("deposit gain (raw USDC)       ", gained);
        console.log("bound (raw USDC)              ", ceiling);
        assertGt(slack, 20e6, "fixture: most of the gain sits outside nav()");
        assertGt(gained, 0, "the deposit gains something");
        assertLe(gained, ceiling + SHARE_ROUNDING, "and no more than deposit * slack / nav()");
        assertGe(gained * 100, ceiling * 95, "the bound is nearly reached here, so it is not slack of its own");
    }
}
