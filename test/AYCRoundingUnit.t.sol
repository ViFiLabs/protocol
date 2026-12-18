// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {
    AYC_DEPOSIT_FRICTION_MAX,
    AYC_ROUNDING_UNIT,
    AYC_WITHDRAW_FRICTION_MAX
} from "src/interfaces/IBaseAYCAdapter.sol";
import {AYC_ROUNDING_DUST} from "src/MetaVifi.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {FractionalQuoteAYCAdapter, OverRoundedAYCAdapter, AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @dev Reads the adapter's own deposit and withdrawal tolerances, which are internal to it.
contract WithdrawToleranceProbe is FaultyAYCAdapter {
    constructor(address _metaVifi, address _usdc) FaultyAYCAdapter(_metaVifi, _usdc) {}

    function tolerance() external pure returns (uint256) {
        return WITHDRAW_FRICTION_MAX;
    }

    function depositTolerance() external pure returns (uint256) {
        return DEPOSIT_FRICTION_MAX;
    }
}

contract AYCRoundingUnitTest is Test {
    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal metaVifi;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        asset.mint(address(metaVifi), 100e6);
    }

    /// @dev The adapters read their admission row from the core, and this test stands in for it.
    function admissionParams(address) external pure returns (DataTypes.AdmissionParams memory p) {
        p.maxGainBps = 10_000;
    }

    function gainCeilingBps(address) external pure returns (uint256) {
        return 10_000;
    }

    function test_constants_dustIsTheUnitAndToleranceIsOneMore() public pure {
        assertEq(AYC_ROUNDING_UNIT, 1, "one raw USDC unit");
        assertEq(AYC_ROUNDING_DUST, AYC_ROUNDING_UNIT, "the pricing dust is the declared unit");
        assertEq(AYC_WITHDRAW_FRICTION_MAX, AYC_ROUNDING_UNIT + 1, "a part pull may consume one unit more");
        assertEq(AYC_DEPOSIT_FRICTION_MAX, AYC_ROUNDING_UNIT + 1, "a deposit may credit one unit less");
    }

    function test_adapters_depositToleranceIsTheSharedConstant() public {
        WithdrawToleranceProbe probe = new WithdrawToleranceProbe(address(this), address(asset));
        assertEq(probe.depositTolerance(), AYC_DEPOSIT_FRICTION_MAX);
    }

    function test_adapters_withdrawToleranceIsTheSharedConstant() public {
        WithdrawToleranceProbe probe = new WithdrawToleranceProbe(address(this), address(asset));
        assertEq(probe.tolerance(), AYC_WITHDRAW_FRICTION_MAX);
    }

    function test_adapters_erc4626DeclaresTheUnit() public {
        MockUSDC usdc = new MockUSDC();
        MockERC4626 vault = new MockERC4626(IERC20(address(usdc)), "venue", "venue");
        ERC4626Adapter adapter = new ERC4626Adapter(address(this), address(usdc), address(vault));
        assertEq(adapter.valuationRoundingBound(), AYC_ROUNDING_UNIT);
    }

    function test_listAdapter_acceptsTheUnit() public {
        FractionalQuoteAYCAdapter venue = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        assertEq(venue.valuationRoundingBound(), AYC_ROUNDING_UNIT);
        metaVifi.list(address(venue), 10e6);
        assertEq(metaVifi.admissionParams(address(venue)).exposureCap, 10e6);
    }

    function test_listAdapter_refusesOneUnitAboveTheBound() public {
        OverRoundedAYCAdapter venue = new OverRoundedAYCAdapter(address(metaVifi), address(asset));
        assertEq(venue.valuationRoundingBound(), AYC_ROUNDING_UNIT + 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__RoundingBoundTooHigh.selector, address(venue), AYC_ROUNDING_UNIT + 1)
        );
        metaVifi.list(address(venue), 10e6);
    }

    /// @dev A listing admits two venues at the suite caps, so the reserve stops at two units less the dust
    function test_deployIdle_reserveForTwoVenuesIsTwoUnitsLessTheDust() public {
        FractionalQuoteAYCAdapter[2] memory venues;
        for (uint256 i = 0; i < venues.length; i++) {
            venues[i] = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
            metaVifi.list(address(venues[i]), 20e6);
        }
        uint256 floatBefore = metaVifi.aU();

        metaVifi.deploy(address(venues[0]), 10e6);
        assertEq(metaVifi.roundingReserve(), 0, "one venue stays inside the dust");
        metaVifi.deploy(address(venues[1]), 10e6);

        uint256 expected = 2 * AYC_ROUNDING_UNIT - AYC_ROUNDING_DUST;
        assertEq(metaVifi.roundingReserve(), expected, "two venues");
        assertEq(metaVifi.roundingReserve(), 1, "two one-unit venues reserve one unit");
        assertEq(floatBefore - metaVifi.aU(), expected, "the float pays the reserve once");
    }

    function test_withdrawExact_consumptionAtTheToleranceIsAllowed() public {
        (WithdrawToleranceProbe venue, MockUSDC usdc) = _funded();
        venue.setWithdrawalLoss(AYC_WITHDRAW_FRICTION_MAX);
        assertEq(venue.withdrawExact(1e6, address(this)), 1e6 + AYC_WITHDRAW_FRICTION_MAX);
        assertEq(usdc.balanceOf(address(this)), 1e6);
    }

    function test_withdrawExact_consumptionOneAboveTheToleranceReverts() public {
        (WithdrawToleranceProbe venue,) = _funded();
        venue.setWithdrawalLoss(AYC_WITHDRAW_FRICTION_MAX + 1);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYCAdapter__WithdrawFrictionExceeded.selector, 1e6, 1e6 + AYC_WITHDRAW_FRICTION_MAX + 1
            )
        );
        venue.withdrawExact(1e6, address(this));
    }

    /// @dev Unoptimized, 1,000 runs took 0.31 seconds, so the default profile is capped at 16.
    /// forge-config: default.fuzz.runs = 16
    function test_fuzz_withdrawExact_passesExactlyUpToTheTolerance(uint256 loss) public {
        loss = bound(loss, 0, 2 * AYC_WITHDRAW_FRICTION_MAX);
        (WithdrawToleranceProbe venue,) = _funded();
        venue.setWithdrawalLoss(loss);
        if (loss > AYC_WITHDRAW_FRICTION_MAX) {
            vm.expectRevert(
                abi.encodeWithSelector(Errors.AYCAdapter__WithdrawFrictionExceeded.selector, 1e6, 1e6 + loss)
            );
            venue.withdrawExact(1e6, address(this));
        } else {
            assertEq(venue.withdrawExact(1e6, address(this)), 1e6 + loss);
        }
    }

    function test_deposit_frictionAtTheToleranceIsAllowed() public {
        (WithdrawToleranceProbe venue, MockUSDC usdc) = _funded();
        venue.setDepositLoss(AYC_DEPOSIT_FRICTION_MAX);
        usdc.mint(address(this), 1e6);
        usdc.approve(address(venue), 1e6);
        venue.deposit(1e6);
        assertEq(venue.principal(), 101e6);
        assertEq(venue.valuationInUSDC(), 101e6 - AYC_DEPOSIT_FRICTION_MAX);
    }

    function test_deposit_frictionOneAboveTheToleranceReverts() public {
        (WithdrawToleranceProbe venue, MockUSDC usdc) = _funded();
        venue.setDepositLoss(AYC_DEPOSIT_FRICTION_MAX + 1);
        usdc.mint(address(this), 1e6);
        usdc.approve(address(venue), 1e6);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYCAdapter__DepositFrictionExceeded.selector, 1e6, AYC_DEPOSIT_FRICTION_MAX + 1
            )
        );
        venue.deposit(1e6);
    }

    /// @dev Unoptimized, 1,000 runs took 0.31 seconds, so the default profile is capped at 16.
    /// forge-config: default.fuzz.runs = 16
    function test_fuzz_deposit_passesExactlyUpToTheTolerance(uint256 loss) public {
        loss = bound(loss, 0, 2 * AYC_DEPOSIT_FRICTION_MAX);
        (WithdrawToleranceProbe venue, MockUSDC usdc) = _funded();
        venue.setDepositLoss(loss);
        usdc.mint(address(this), 1e6);
        usdc.approve(address(venue), 1e6);
        if (loss > AYC_DEPOSIT_FRICTION_MAX) {
            vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__DepositFrictionExceeded.selector, 1e6, loss));
            venue.deposit(1e6);
        } else {
            venue.deposit(1e6);
            assertEq(venue.valuationInUSDC(), 101e6 - loss);
        }
    }

    function _funded() internal returns (WithdrawToleranceProbe venue, MockUSDC usdc) {
        usdc = new MockUSDC();
        venue = new WithdrawToleranceProbe(address(this), address(usdc));
        usdc.mint(address(this), 100e6);
        usdc.approve(address(venue), 100e6);
        venue.deposit(100e6);
    }
}

contract AYCRoundingUnitForkTest is Test {
    // The deployed premium bound does not matter to the rounding bound, so any value the constructor accepts will do.
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE"), Addresses.FORK_BLOCK);
    }

    function test_adapters_susdsDeclaresTheUnit() public {
        SusdsAdapter adapter =
            new SusdsAdapter(address(this), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
        assertEq(adapter.valuationRoundingBound(), AYC_ROUNDING_UNIT);
    }
}
