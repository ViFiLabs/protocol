// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {aycFrozenHeldOf} from "test/utils/AycViews.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @dev The sUSDS rate provider on Base: Sky's authorised oracle, which a relayer feeds by hand
interface ISsrOracle {
    struct SUSDSData {
        uint96 ssr;
        uint120 chi;
        uint40 rho;
    }

    function getSUSDSData() external view returns (SUSDSData memory);
    function getConversionRate() external view returns (uint256);
    function setSUSDSData(SUSDSData calldata nextData) external;
    function hasRole(bytes32 role, address account) external view returns (bool);
}

/// @notice The two launch venues listed from the committed `config.toml` on the pinned Base fork, Morpho Prime first and
/// sUSDS second, behind the real share vault. A claim that needs both venues is paid. With no relay of Sky's rate past
/// the age the core admits for sUSDS, the vault's price doors freeze for the window sUSDS was listed with, and a relay
/// reopens them.
contract AYCSecondVenueForkTest is ForkFixture {
    uint256 internal constant FLOAT = 12_000_000e6;
    // The shipped exposure cap of each venue, USDC 6 dp
    uint256 internal constant CAP = 500_000e6;
    uint256 internal constant SMALL_DEPOSIT = 1_000e6;
    // One tenth of the shares queued before the rate goes stale, so an epoch waits to be priced
    uint256 internal constant QUEUED_DIVISOR = 10;
    bytes32 internal constant AGING_TOPIC = keccak256("AdapterPriceAging(address,uint256,uint256)");
    // The slot of `_roles` in the rate provider's `AccessControl`
    uint256 internal constant ROLES_SLOT = 0;

    string internal toml;
    MetaVifi internal metaVifi;
    VifiUSDC internal vault;
    ERC4626Adapter internal prime;
    SusdsAdapter internal susds;
    uint256 internal shares;

    function setUp() public override {
        super.setUp();
        toml = vm.readFile("config.toml");
        metaVifi = _deployGovernedCore(RR_MAX);
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        // Morpho Prime lists first, on the empty core, at its shipped values
        prime = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        metaVifi.listAdapter(
            address(prime), Deploy.resolveAdmissionParams(toml, block.chainid, Addresses.MORPHO_PRIME_USDC)
        );

        vault = newVault(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        shares = _deposit(FLOAT);

        // sUSDS lists second, at its shipped values and under the real ramp: the float is the AUM it is bound by
        susds = Deploy.susdsAdapter(metaVifi, toml, block.chainid);
        metaVifi.listAdapter(address(susds), Deploy.resolveAdmissionParams(toml, block.chainid, Addresses.SUSDS));
        metaVifi.deployIdle(address(prime), CAP);
        metaVifi.deployIdle(address(susds), CAP);
    }

    function _deposit(uint256 assets) internal returns (uint256 minted) {
        fundUSDC(lp, assets);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        minted = vault.deposit(assets, lp);
        vm.stopPrank();
    }

    function _ssrOracle() internal view returns (ISsrOracle) {
        return ISsrOracle(IPSM3(Addresses.PSM3).rateProvider());
    }

    /// @dev One relay of Sky's rate: the oracle is given the same data it extrapolates to now, stamped now. Only the
    /// relayer's role is granted by writing storage; the oracle's own checks run
    function _relay() internal {
        ISsrOracle oracle = _ssrOracle();
        bytes32 role = keccak256("DATA_PROVIDER_ROLE");
        bytes32 members = keccak256(abi.encode(role, ROLES_SLOT));
        vm.store(address(oracle), keccak256(abi.encode(address(this), members)), bytes32(uint256(1)));
        assertTrue(oracle.hasRole(role, address(this)), "the relayer's role is granted");
        ISsrOracle.SUSDSData memory data = oracle.getSUSDSData();
        data.chi = uint120(oracle.getConversionRate());
        data.rho = uint40(block.timestamp);
        oracle.setSUSDSData(data);
    }

    function _mark() internal {
        keeper.markYield();
    }

    function _requireDoorsShut(uint256 held) internal {
        fundUSDC(lp, SMALL_DEPOSIT);
        vm.startPrank(lp);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, held));
        vault.deposit(SMALL_DEPOSIT, lp);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, held));
        vault.mint(SMALL_DEPOSIT, lp);
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, held));
        vault.fulfillEpoch();
    }

    function _requireDoorsOpen() internal {
        assertEq(aycFrozenHeldOf(metaVifi), 0, "nothing is held frozen");
        // A deposit of the amount and a mint of as many share units
        fundUSDC(lp, 2 * SMALL_DEPOSIT);
        vm.startPrank(lp);
        vault.deposit(SMALL_DEPOSIT, lp);
        vault.mint(SMALL_DEPOSIT, lp);
        vm.stopPrank();
        vault.fulfillEpoch();
    }

    /// @dev Queues a tenth of the shares, so that `fulfillEpoch` has an epoch to price once the doors are asked
    /// about it, and returns the sUSDS rate's last relay time
    function _queueAndRead() internal returns (uint256 relayedAt) {
        vm.prank(lp);
        vault.requestRedeem(shares / QUEUED_DIVISOR, lp, lp);
        relayedAt = susds.priceUpdatedAt();
        assertGt(relayedAt, 0, "the rate has been relayed");
        assertLe(relayedAt, block.timestamp, "and not in the future");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Listing and payout                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Both venues are listed in order from the config, and each holds its cap
    function test_listing_primeThenSusdsFromTheConfig() public view {
        assertEq(metaVifi.adapterCount(), 2);
        assertEq(metaVifi.adapters(0), address(prime), "Prime first");
        assertEq(metaVifi.adapters(1), address(susds), "sUSDS second");
        assertEq(metaVifi.admissionParams(address(prime)).freezeWindow, 7 days, "Prime freezes for the full window");
        assertEq(metaVifi.admissionParams(address(susds)).freezeWindow, 4 days, "sUSDS for the shortest");
        assertEq(metaVifi.admissionParams(address(susds)).maxAge, 30 days);
        assertEq(prime.principal(), CAP, "Prime holds its cap");
        assertEq(susds.principal(), CAP, "sUSDS holds its cap");
    }

    /// @dev The claim is the whole float, which the idle USDC cannot cover, so the payout takes from both venues
    function test_payout_aClaimThatNeedsBothVenuesIsPaid() public {
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();

        uint256 owed = vault.maxWithdraw(lp);
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(metaVifi));
        uint256 primeBefore = prime.valuationInUSDC();
        uint256 susdsBefore = susds.valuationInUSDC();
        assertGt(owed, idle, "not vacuous: idle USDC alone cannot pay the claim");
        assertGt(owed - idle, primeBefore, "and Prime alone cannot cover the rest");

        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);

        // The last claim is paid less the venue's own rounding, never more: one raw unit short was measured, and
        // the adapters bound a pull's loss at AYC_WITHDRAW_FRICTION_MAX
        uint256 received = IERC20(Addresses.USDC).balanceOf(lp) - before;
        assertLe(received, owed, "never more than owed");
        assertGe(received + AYC_WITHDRAW_FRICTION_MAX, owed, "the claim is paid to within the venue rounding");
        assertLt(prime.valuationInUSDC(), primeBefore, "Prime paid");
        assertLt(susds.valuationInUSDC(), susdsBefore, "and so did sUSDS");
        (, address[] memory unreadable,) = metaVifi.aycStatus();
        assertEq(unreadable.length, 0, "neither venue went silent");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       A rate not relayed                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev At exactly `maxAge` since the last relay the venue is still trusted, and one second later it is silent and
    /// its mark is held frozen. Prime, which has no relay, stays trusted.
    function test_stale_theDoorsShutOneSecondPastMaxAge() public {
        uint256 relayedAt = _queueAndRead();
        uint256 maxAge = metaVifi.admissionParams(address(susds)).maxAge;
        assertEq(maxAge, 30 days);

        vm.warp(relayedAt + maxAge);
        _requireDoorsOpen();

        vm.warp(relayedAt + maxAge + 1);
        (, address[] memory unreadable,) = metaVifi.aycStatus();
        assertEq(unreadable.length, 1, "one venue is silent");
        assertEq(unreadable[0], address(susds), "and it is sUSDS");
        uint256 held = aycFrozenHeldOf(metaVifi);
        assertEq(held, metaVifi.aycMarked(address(susds)), "its watermark is what is held frozen");
        assertGt(held, 0);
        _requireDoorsShut(held);
    }

    /// @dev With no relay the doors stay shut for the listed window counted from the first mark that saw the
    /// silence, and reopen at its end with the venue counted at its watermark
    function test_stale_noRelayKeepsTheDoorsShutForTheFreezeWindow() public {
        uint256 relayedAt = _queueAndRead();
        // The stamp is the time of the first mark that sees the silence, which is the time this test warps to
        uint256 stamp = relayedAt + metaVifi.admissionParams(address(susds)).maxAge + 1;
        vm.warp(stamp);
        uint256 held = aycFrozenHeldOf(metaVifi);

        _mark();
        assertEq(metaVifi.silentSince(address(susds)), stamp, "the mark stamped the silence");
        uint256 window = metaVifi.admissionParams(address(susds)).freezeWindow;
        assertEq(window, 4 days);

        vm.warp(stamp + window - 1);
        _requireDoorsShut(held);
        assertEq(metaVifi.silentSince(address(susds)), stamp, "the stamp stays");

        vm.warp(stamp + window);
        assertEq(metaVifi.aycMarked(address(susds)), held, "sUSDS is counted at its watermark");
        _requireDoorsOpen();
    }

    /// @dev The next relay clears the freeze at once, without waiting out the window, and the next mark clears the
    /// stamp
    function test_stale_theNextRelayReopensTheDoors() public {
        uint256 relayedAt = _queueAndRead();
        vm.warp(relayedAt + metaVifi.admissionParams(address(susds)).maxAge + 1);
        uint256 held = aycFrozenHeldOf(metaVifi);
        _mark();
        assertGt(metaVifi.silentSince(address(susds)), 0);
        _requireDoorsShut(held);

        _relay();
        assertEq(susds.priceUpdatedAt(), block.timestamp, "the relay is the venue's price time");
        assertLt(
            block.timestamp - metaVifi.silentSince(address(susds)),
            metaVifi.admissionParams(address(susds)).freezeWindow
        );
        _requireDoorsOpen();
        _mark();
        assertEq(metaVifi.silentSince(address(susds)), 0, "the next mark cleared the stamp");
        (, address[] memory unreadable,) = metaVifi.aycStatus();
        assertEq(unreadable.length, 0);
    }

    /// @dev The core warns at 70% of `maxAge`, 21 days after the last relay, while the venue is still trusted and
    /// the doors are open: the alert the monitor acts on, nine days before the venue goes stale
    function test_stale_theAgingWarningFiresAtTwentyOneDays() public {
        uint256 relayedAt = susds.priceUpdatedAt();

        vm.warp(relayedAt + 21 days - 1);
        vm.recordLogs();
        _mark();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics.length == 0 || logs[i].topics[0] != AGING_TOPIC, "no warning before 21 days");
        }

        vm.warp(relayedAt + 21 days);
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterPriceAging(address(susds), 21 days, 30 days);
        _mark();
        assertEq(aycFrozenHeldOf(metaVifi), 0, "the venue is still trusted and the doors open");
    }
}
