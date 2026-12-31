// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";

/// @notice Local synchronous venue whose value is its USDC balance.
contract LossyAYCAdapter is BaseAYCAdapter {
    constructor(address _metaVifi, address asset) BaseAYCAdapter(_metaVifi, asset) {}

    function lose(uint256 amount) external {
        i_usdc.transfer(address(0xdead), amount);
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

    function _deploy(uint256) internal override {}

    function _withdraw(uint256 amount, address to) internal override {
        i_usdc.transfer(to, amount);
    }

    function _withdrawAll(address to) internal override {
        i_usdc.transfer(to, i_usdc.balanceOf(address(this)));
    }

    function _grossValueUSD() internal view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }
}

/// @notice Opens the real keeper callback locally; no currency or pool delta exists in this test.
contract AycLossPoolUnlocker {
    function unlock(bytes calldata data) external returns (bytes memory) {
        return IUnlockCallback(msg.sender).unlockCallback(data);
    }
}

/// @notice Local vault/core/adapter test of a loss followed by an already-funded claim.
contract VifiUSDCAycLossTest is Test {
    MockUSDC internal usdc;
    MetaVifi internal metaVifi;
    VifiUSDC internal vault;
    LossyAYCAdapter internal venue;
    VifiKeeper internal keeper;
    address internal lp = makeAddr("lp");

    function setUp() public {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        VifiGovernance governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        AycLossPoolUnlocker pool = new AycLossPoolUnlocker();
        // No currency is registered, so the keeper only opens the mark callback.
        metaVifi = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        address(usdc),
                        address(pool),
                        1.5e18,
                        address(governance),
                        7 days,
                        1 days,
                        2_500,
                        MetaVifi.TerminationParams({
                            thetaMinFloor: 0.01e18,
                            thetaMinCeiling: 0.5e18,
                            graceWindow: 7 days,
                            graceWindowFloor: 1 days,
                            graceWindowCeiling: 30 days,
                            pendingLossWindow: 7 days
                        }),
                        address(this)
                    )
                ),
                DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
            )
        );
        governance.bindMetaVifi(address(metaVifi));

        // Factory and Permit2 are unused by markYield and realizeForLoss.
        keeper = new VifiKeeper(
            address(governance),
            IPoolManager(address(pool)),
            metaVifi,
            ViFiFactory(address(0)),
            ISignatureTransfer(address(0))
        );
        governance.bindKeeper(address(keeper));
        metaVifi.setKeeper(address(keeper));
        vault = newVault(address(metaVifi), address(usdc), address(governance), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        governance.bindVault(address(vault));

        venue = new LossyAYCAdapter(address(metaVifi), address(usdc));
        metaVifi.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(40e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );

        usdc.mint(lp, 101e6);
        vm.prank(lp);
        IERC20(address(usdc)).approve(address(vault), type(uint256).max);
    }

    function test_emptyingALossyVenueErasesTheLossAndFreezesTheVault() public {
        LossyAYCAdapter healthy = new LossyAYCAdapter(address(metaVifi), address(usdc));
        vm.prank(lp);
        vault.deposit(100e6, lp);
        metaVifi.listAdapter(
            address(healthy),
            DataTypes.AdmissionParams(5e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.deployIdle(address(venue), 40e6);
        metaVifi.deployIdle(address(healthy), 5e6);

        vm.prank(lp);
        vault.requestRedeem(95e18, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();

        venue.lose(3e6);
        vm.prank(lp);
        assertEq(vault.redeem(95e18, lp, lp), 95e6);
        assertEq(venue.principal(), 0);
        assertEq(metaVifi.aycMarked(address(venue)), 3e6, "the empty venue keeps its unbooked loss");
        uint256 remainingShares = vault.balanceOf(lp);
        vm.prank(lp);
        vault.requestRedeem(remainingShares, lp, lp);

        keeper.markYield();
        assertEq(metaVifi.aU(), 2e6, "the next mark charges the loss to the float");
        assertEq(metaVifi.aycMarked(address(venue)), 0, "the settled venue can be delisted");
        assertEq(metaVifi.aycMarked(address(healthy)), 2e6);
        (,, bool lossMarked) = metaVifi.vaultLiquidity();
        assertTrue(lossMarked, "the vault can price again");

        vm.prank(lp);
        vault.deposit(1e6, lp);
        (, eligible,,,,) = vault.epochAt(2);
        vm.warp(eligible);
        vault.fulfillEpoch();
    }

    function test_markThenPayEndsWithTheSameLossBooks() public {
        LossyAYCAdapter healthy = new LossyAYCAdapter(address(metaVifi), address(usdc));
        vm.prank(lp);
        vault.deposit(100e6, lp);
        metaVifi.listAdapter(
            address(healthy),
            DataTypes.AdmissionParams(5e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.deployIdle(address(venue), 40e6);
        metaVifi.deployIdle(address(healthy), 5e6);

        vm.prank(lp);
        vault.requestRedeem(95e18, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        venue.lose(3e6);

        keeper.markYield();
        assertEq(metaVifi.aU(), 97e6);
        assertEq(metaVifi.aycMarked(address(venue)), 37e6);
        vm.prank(lp);
        assertEq(vault.redeem(95e18, lp, lp), 95e6);
        assertEq(metaVifi.aU(), 2e6);
        assertEq(metaVifi.aycMarked(address(venue)), 0);
        assertEq(metaVifi.aycMarked(address(healthy)), 2e6);
        (,, bool lossMarked) = metaVifi.vaultLiquidity();
        assertTrue(lossMarked);
    }

    function test_vaultLiquidity_toleratesOnlyOneRawUnitOfResidual() public {
        vault.setFees(25, 25, 0, 0);
        vm.prank(lp);
        vault.deposit(100e6, lp);
        metaVifi.deployIdle(address(venue), 40e6);

        uint256 shares = vault.balanceOf(lp);
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        assertEq(metaVifi.aU(), metaVifi.aResU(), "the float is fully reserved");

        venue.lose(1);
        (uint256 reserved, uint256 backing, bool lossMarked) = metaVifi.vaultLiquidity();
        assertEq(backing, reserved, "one unit does not block priced claims");
        assertTrue(lossMarked, "one unit does not block share pricing");

        venue.lose(1);
        (reserved, backing, lossMarked) = metaVifi.vaultLiquidity();
        assertLt(backing, reserved, "two units reduce claim backing");
        assertFalse(lossMarked, "two units require a mark");
    }

    function test_oneRawUnitResidualKeepsThePricedClaimPayable() public {
        vault.setFees(25, 25, 0, 0);
        vm.prank(lp);
        vault.deposit(100e6, lp);
        metaVifi.deployIdle(address(venue), 40e6);

        uint256 shares = vault.balanceOf(lp);
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();

        venue.lose(1);
        assertEq(vault.claimableRedeemRequest(1, lp), shares);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);
        assertEq(usdc.balanceOf(lp), 100_500_624); // after the 25 bps entry and exit fees and the one raw unit lost
    }

    function test_oneUnitFinalClaimClosesAsAnExplicitDustWriteOff() public {
        vm.prank(lp);
        vault.deposit(100e6, lp);
        metaVifi.deployIdle(address(venue), 40e6);

        uint256 shares = vault.balanceOf(lp);
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();

        vm.prank(lp);
        vault.redeem(shares - 1e12, lp, lp);
        assertEq(metaVifi.aResU(), 1);
        assertEq(metaVifi.aU(), 1);
        assertEq(venue.valuationInUSDC(), 1);

        venue.lose(1);
        assertEq(vault.claimableRedeemRequest(1, lp), 1e12);
        uint256 balanceBefore = usdc.balanceOf(lp);
        vm.prank(lp);
        assertEq(vault.redeem(1e12, lp, lp), 1);
        assertEq(usdc.balanceOf(lp), balanceBefore, "the one-unit claim paid no cash");
        assertEq(vault.claimableRedeemRequest(1, lp), 0);
        assertEq(metaVifi.aResU(), 0);
        assertEq(metaVifi.aU(), 0);
    }
}
