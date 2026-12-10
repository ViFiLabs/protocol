// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {CoreCaller} from "test/TestSwapper.sol";
import {deployableIdleOf, idleFloorOf} from "test/utils/AycViews.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice A lending vault that can pay only `liquid` of what its shares are worth, and reports that in one
/// of three ways. Zero is what Morpho Vaults V2, the default venue, reports
contract PartlyLiquidVault is ERC4626 {
    enum Report {
        Zero,
        Honest,
        Overstated
    }

    Report public report;
    uint256 public liquid = type(uint256).max;

    constructor(IERC20 asset_) ERC20("Venue", "VEN") ERC4626(asset_) {}

    function set(Report report_, uint256 liquid_) external {
        report = report_;
        liquid = liquid_;
    }

    function maxWithdraw(address owner) public view override returns (uint256) {
        uint256 value = convertToAssets(balanceOf(owner));
        if (report == Report.Zero) return 0;
        if (report == Report.Overstated) return type(uint256).max / 2;
        return value < liquid ? value : liquid;
    }

    function withdraw(uint256 assets, address receiver, address owner) public override returns (uint256 shares) {
        require(assets <= liquid, "lent out");
        liquid -= assets;
        shares = previewWithdraw(assets);
        _withdraw(_msgSender(), receiver, owner, assets, shares);
    }
}

/// @notice An exit on the real core with two real `ERC4626Adapter` venues, where the first venue can pay only
/// part of its position and may report that wrongly. Nothing is idle: the first venue holds most of the USDC
/// and can pay 6,000 of it, the second holds 5,000, and a holder exits for 10,000. The core runs on a local
/// chain and needs no RPC.
contract AYCPartlyLiquidVenueTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PAD = PROVISION / 50;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SECOND_VENUE = 5_000e6;
    uint256 internal constant FIRST_LIQUID = 6_000e6;
    uint256 internal constant EXIT = 10_000e6;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    CoreCaller internal holder;
    PartlyLiquidVault internal firstVault;
    PartlyLiquidVault internal secondVault;
    ERC4626Adapter internal first;
    ERC4626Adapter internal second;
    IERC20 internal usdc = IERC20(Addresses.USDC);
    bytes32 internal id;
    // What the holder already holds when the exits under test start
    uint256 internal holderStart;

    function setUp() public override {
        _startLocalChain();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        holder = new CoreCaller(Addresses.POOL_MANAGER, address(meta));

        fundUSDC(lp, PROVISION + PAD);
        vm.startPrank(lp);
        usdc.approve(address(meta), PROVISION + PAD);
        meta.putFloat(PROVISION + PAD);
        vm.stopPrank();
        ssAMMHook hook = _deployHookFor(1_000);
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
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        // A holder with 12,000 USDC of FT. It calls the core directly and pays exits from its own FT.
        fundUSDC(address(holder), 12_000e6);
        holder.expand(id, -int256(12_000e6), address(holder));

        // Two venues. Everything idle above the buffer floor is deployed.
        firstVault = new PartlyLiquidVault(usdc);
        secondVault = new PartlyLiquidVault(usdc);
        first = new ERC4626Adapter(address(meta), Addresses.USDC, address(firstVault));
        second = new ERC4626Adapter(address(meta), Addresses.USDC, address(secondVault));
        meta.listAdapter(
            address(first),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        meta.listAdapter(
            address(second),
            DataTypes.AdmissionParams(
                SECOND_VENUE, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        meta.deployIdle(address(second), SECOND_VENUE);
        meta.deployIdle(address(first), deployableIdleOf(meta));
        // The buffer floor stays idle after the deployment. A first exit pays it out, so each exit below
        // is paid by the venues alone.
        assertEq(usdc.balanceOf(address(meta)), idleFloorOf(meta), "only the buffer floor is idle");
        _exit(usdc.balanceOf(address(meta)));
        assertEq(usdc.balanceOf(address(meta)), 0, "nothing idle");
        holderStart = usdc.balanceOf(address(holder));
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

    /// @dev An exit for exactly usdcOut
    function _exit(uint256 usdcOut) internal {
        holder.contract_(id, int256(usdcOut), address(holder));
    }

    /// @dev CONTROL. The first venue can pay 6,000 and says so, so the core takes 6,000 from it and the other
    /// 4,000 from the second venue in one pass. This holds with or without the retry.
    function test_control_anHonestReportLetsThePartlyLiquidVenuePayWhatItCan() public {
        firstVault.set(PartlyLiquidVault.Report.Honest, FIRST_LIQUID);
        uint256 secondBefore = second.valuationInUSDC();
        _exit(EXIT);
        console.log("paid by the first venue (raw) ", FIRST_LIQUID - firstVault.liquid());
        console.log("paid by the second venue (raw)", secondBefore - second.valuationInUSDC());
        assertEq(firstVault.liquid(), 0, "the first venue paid all it could");
        assertApproxEqAbs(secondBefore - second.valuationInUSDC(), EXIT - FIRST_LIQUID, 2, "the second paid the rest");
    }

    /// @dev The first venue reports zero, as the default venue does. The core asks it for the whole 10,000 and it
    /// refuses. The second venue pays its 5,000, and the first venue is then asked for the 5,000 that are left.
    function test_exit_isPaidWhenAZeroReportingVenueRefusedTheWholeAmount() public {
        firstVault.set(PartlyLiquidVault.Report.Zero, FIRST_LIQUID);
        uint256 secondBefore = second.valuationInUSDC();
        _exit(EXIT);
        assertEq(FIRST_LIQUID - firstVault.liquid(), EXIT - SECOND_VENUE, "the first venue paid 5,000 on the retry");
        assertApproxEqAbs(secondBefore - second.valuationInUSDC(), SECOND_VENUE, 2, "the second venue paid all it held");
        assertEq(usdc.balanceOf(address(holder)) - holderStart, EXIT, "the holder received the exit");
    }

    /// @dev The same happens when the report is above what the venue can pay.
    function test_exit_isPaidWhenAnOverstatingVenueRefusedTheWholeAmount() public {
        firstVault.set(PartlyLiquidVault.Report.Overstated, FIRST_LIQUID);
        uint256 secondBefore = second.valuationInUSDC();
        _exit(EXIT);
        assertEq(FIRST_LIQUID - firstVault.liquid(), EXIT - SECOND_VENUE, "the first venue paid 5,000 on the retry");
        assertApproxEqAbs(secondBefore - second.valuationInUSDC(), SECOND_VENUE, 2, "the second venue paid all it held");
        assertEq(usdc.balanceOf(address(holder)) - holderStart, EXIT, "the holder received the exit");
    }

    /// @dev Exiting in two pieces still works, and each piece is paid by one venue.
    function test_exit_splittingStillPays() public {
        firstVault.set(PartlyLiquidVault.Report.Zero, FIRST_LIQUID);
        uint256 secondBefore = second.valuationInUSDC();
        _exit(EXIT / 2);
        assertEq(firstVault.liquid(), FIRST_LIQUID - EXIT / 2, "the first venue paid the first half");
        _exit(EXIT / 2);
        assertApproxEqAbs(secondBefore - second.valuationInUSDC(), EXIT / 2, 2, "the second venue paid the second half");
    }

    /// @dev Both venues report zero and both are partly liquid: 6,000 and 4,000 of the 10,000 they hold. A
    /// payout of 9,000 asks each for more than it can pay, nothing is paid on the first pass, and the retry does
    /// not run. This limit stays.
    function test_exit_twoZeroReportingPartlyLiquidVenuesStillRevert() public {
        firstVault.set(PartlyLiquidVault.Report.Zero, FIRST_LIQUID);
        secondVault.set(PartlyLiquidVault.Report.Zero, 4_000e6);
        vm.expectPartialRevert(Errors.Core__VenueCannotPay.selector);
        _exit(9_000e6);
    }

    /// @dev One venue, the launch shape: a payout above its liquidity cannot be paid in any order, so the
    /// revert is a true liquidity limit.
    function test_exit_aSinglePartlyLiquidVenueRevertsAboveItsLiquidity() public {
        firstVault.set(PartlyLiquidVault.Report.Zero, FIRST_LIQUID);
        secondVault.set(PartlyLiquidVault.Report.Zero, 0);
        vm.expectPartialRevert(Errors.Core__VenueCannotPay.selector);
        _exit(FIRST_LIQUID + 1);
        _exit(FIRST_LIQUID);
        assertEq(firstVault.liquid(), 0);
    }
}
