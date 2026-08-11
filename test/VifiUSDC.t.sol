// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {VifiUSDC} from "src/VifiUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {MockToken} from "test/utils/TokenMocks.sol";
import {MockVifiUSDCCore, VifiUSDCHarness} from "test/utils/VifiUSDCMocks.sol";

contract VifiUSDCTest is Test {
    address internal constant OWNER = address(0xA11CE);
    address internal constant CURATOR = address(0xC0A7);
    address internal constant GUARDIAN = address(0x6A7D);
    address internal constant CONTROLLER = address(0xC017);
    address internal constant OTHER_CONTROLLER = address(0xC018);
    address internal constant OPERATOR = address(0x0B0B);
    address internal constant RECEIVER = address(0xBEEF);

    MockToken internal usdc;
    MockVifiUSDCCore internal coreMock;
    VifiUSDCHarness internal vault;

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
        coreMock = new MockVifiUSDCCore(address(usdc));
        vault =
            new VifiUSDCHarness(IViFiCore(address(coreMock)), IERC20Metadata(address(usdc)), OWNER, CURATOR, GUARDIAN);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_constructor_configuresTheShareLedger() public view {
        assertEq(vault.name(), "ViFi USDC");
        assertEq(vault.symbol(), "vifiUSDC");
        assertEq(vault.decimals(), 18);
        assertEq(vault.totalSupply(), 0);
        assertEq(vault.asset(), address(usdc));
        assertEq(vault.share(), address(vault));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       ERC-20 ledger                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_shareLedger_transfersEighteenDecimalShares() public {
        vault.mintShares(CONTROLLER, 100e18);

        vm.prank(CONTROLLER);
        assertTrue(vault.transfer(RECEIVER, 25e18));

        assertEq(vault.balanceOf(CONTROLLER), 75e18);
        assertEq(vault.balanceOf(RECEIVER), 25e18);
        assertEq(vault.totalSupply(), 100e18);
    }

    function test_shareLedger_allowanceRemainsSeparateFromOperatorApproval() public {
        vm.startPrank(CONTROLLER);
        assertTrue(vault.approve(OPERATOR, 12e18));
        assertTrue(vault.setOperator(OPERATOR, true));
        vm.stopPrank();

        assertEq(vault.allowance(CONTROLLER, OPERATOR), 12e18);
        assertTrue(vault.isOperator(CONTROLLER, OPERATOR));

        vm.prank(CONTROLLER);
        vault.setOperator(OPERATOR, false);

        assertEq(vault.allowance(CONTROLLER, OPERATOR), 12e18);
        assertFalse(vault.isOperator(CONTROLLER, OPERATOR));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Operator model                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_setOperator_setsAndRevokesTheCallersApproval() public {
        assertFalse(vault.isOperator(CONTROLLER, OPERATOR));

        vm.prank(CONTROLLER);
        assertTrue(vault.setOperator(OPERATOR, true));
        assertTrue(vault.isOperator(CONTROLLER, OPERATOR));

        vm.prank(CONTROLLER);
        assertTrue(vault.setOperator(OPERATOR, false));
        assertFalse(vault.isOperator(CONTROLLER, OPERATOR));
    }

    function test_setOperator_emitsTheStandardEvent() public {
        vm.expectEmit(true, true, false, true);
        emit IVifiUSDC.OperatorSet(CONTROLLER, OPERATOR, true);

        vm.prank(CONTROLLER);
        vault.setOperator(OPERATOR, true);
    }

    function test_setOperator_isIsolatedByController() public {
        vm.prank(CONTROLLER);
        vault.setOperator(OPERATOR, true);

        assertTrue(vault.isOperator(CONTROLLER, OPERATOR));
        assertFalse(vault.isOperator(OTHER_CONTROLLER, OPERATOR));
    }

    function test_setOperator_acceptsTheZeroAddressAsTheStandardDoes() public {
        vm.prank(CONTROLLER);
        vault.setOperator(address(0), true);

        assertTrue(vault.isOperator(CONTROLLER, address(0)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Live read surface                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_totalAssets_readsAndDownscalesLiveNav() public {
        coreMock.setNav(1_234e18 + 999_999_999_999);
        assertEq(vault.totalAssets(), 1_234e6);

        coreMock.setNav(900e18);
        assertEq(vault.totalAssets(), 900e6);
    }

    function test_convertAtEmptySupply_usesOneToOneValueAcrossTheDecimalBoundary() public view {
        assertEq(vault.convertToShares(5e6), 5e18);
        assertEq(vault.convertToAssets(5e18), 5e6);
        assertEq(vault.convertToAssets(5e18 + 999_999_999_999), 5e6);
    }

    function test_convertAtLivePrice_handlesAboveParAndBelowPar() public {
        vault.mintShares(CONTROLLER, 1_000e18);

        coreMock.setNav(1_250e18);
        assertEq(vault.convertToShares(10e6), 8e18);
        assertEq(vault.convertToAssets(8e18), 10e6);

        coreMock.setNav(800e18);
        assertEq(vault.convertToShares(10e6), 12.5e18);
        assertEq(vault.convertToAssets(10e18), 8e6);
    }

    function test_conversionsFollowNavChangesWithoutStoredPrices() public {
        vault.mintShares(CONTROLLER, 100e18);
        coreMock.setNav(100e18);
        assertEq(vault.convertToAssets(10e18), 10e6);

        coreMock.setNav(175e18);
        assertEq(vault.convertToAssets(10e18), 17.5e6);
        assertEq(vault.convertToShares(17.5e6), 10e18);
    }

    function test_zeroNavWithOutstandingShares_returnsZeroWithoutDividingByZero() public {
        vault.mintShares(CONTROLLER, 100e18);

        assertEq(vault.totalAssets(), 0);
        assertEq(vault.convertToShares(1e6), 0);
        assertEq(vault.convertToAssets(1e18), 0);
        assertEq(vault.previewDeposit(1e6), 0);
        assertEq(vault.previewMint(1e18), 0);
    }

    function test_coreNavFailure_propagatesAcrossTheTrustBoundary() public {
        coreMock.setNavDisabled(true);

        vm.expectRevert(bytes("MockVifiUSDCCore: nav disabled"));
        vault.totalAssets();
    }

    function test_maxFunctionsAreZeroUntilAssetMovingLegsLand() public view {
        assertEq(vault.maxDeposit(RECEIVER), 0);
        assertEq(vault.maxMint(RECEIVER), 0);
        assertEq(vault.maxWithdraw(CONTROLLER), 0);
        assertEq(vault.maxRedeem(CONTROLLER), 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Previews                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_previewDeposit_quotesAtLivePriceAndRoundsSharesDown() public {
        vault.mintShares(CONTROLLER, 3e18);
        coreMock.setNav(10e18);

        assertEq(vault.previewDeposit(1e6), 0.3e18);
        assertEq(vault.previewDeposit(1), 300_000_000_000);
    }

    function test_previewMint_quotesAtLivePriceAndRoundsAssetsUp() public {
        vault.mintShares(CONTROLLER, 3e18);
        coreMock.setNav(10e18);

        assertEq(vault.convertToAssets(1e18), 3_333_333);
        assertEq(vault.previewMint(1e18), 3_333_334);
        assertEq(vault.previewMint(3e18), 10e6);
    }

    function test_previewWithdraw_alwaysReverts() public {
        vm.expectRevert(Errors.VUSDC__AsyncRedeemPreview.selector);
        vault.previewWithdraw(0);

        vm.expectRevert(Errors.VUSDC__AsyncRedeemPreview.selector);
        vault.previewWithdraw(100e6);
    }

    function test_previewRedeem_alwaysReverts() public {
        vm.expectRevert(Errors.VUSDC__AsyncRedeemPreview.selector);
        vault.previewRedeem(0);

        vm.expectRevert(Errors.VUSDC__AsyncRedeemPreview.selector);
        vault.previewRedeem(100e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Fuzzing                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_fuzz_emptySupplyScalesSixDecimalsToEighteen(uint96 assets) public view {
        uint256 expectedShares = uint256(assets) * 1e12;

        assertEq(vault.convertToShares(assets), expectedShares);
        assertEq(vault.previewDeposit(assets), expectedShares);
    }

    function test_fuzz_liveConversionsRoundDown(uint256 assets, uint256 supply, uint256 nav18) public {
        assets = bound(assets, 0, 1e18);
        supply = bound(supply, 1e12, 1e30);
        nav18 = bound(nav18, 1e12, 1e30);
        vault.mintShares(CONTROLLER, supply);
        coreMock.setNav(nav18);

        uint256 expectedShares = assets * 1e12 * supply / nav18;
        uint256 expectedAssets = supply * nav18 / supply / 1e12;

        assertEq(vault.convertToShares(assets), expectedShares);
        assertEq(vault.convertToAssets(supply), expectedAssets);
    }

    function test_fuzz_previewMintRoundsUp(uint256 shares, uint256 supply, uint256 nav18) public {
        shares = bound(shares, 0, 1e24);
        supply = bound(supply, 1e12, 1e30);
        nav18 = bound(nav18, 1e12, 1e30);
        vault.mintShares(CONTROLLER, supply);
        coreMock.setNav(nav18);

        uint256 assets18 = _ceilDiv(shares * nav18, supply);
        uint256 expectedAssets = _ceilDiv(assets18, 1e12);

        assertEq(vault.previewMint(shares), expectedAssets);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Topology and snapshots                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_assetlessInvariant_holdsAcrossEveryCurrentMutation() public {
        vault.mintShares(CONTROLLER, 100e18);

        vm.startPrank(CONTROLLER);
        vault.approve(OPERATOR, 25e18);
        vault.setOperator(OPERATOR, true);
        vault.transfer(RECEIVER, 10e18);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(vault)), 0);
    }

    /// @dev Reads the shipped ABI off disk, so it depends on a prior `forge
    /// build` under the production profile. `forge coverage` compiles
    /// unoptimized for source mapping and writes no artifact to out/, which is
    /// why buildspecs/coverage.yml builds before it runs.
    function test_productionAbiHasNoAssetMovingPath() public view {
        string memory json = vm.readFile("out/VifiUSDC.sol/VifiUSDC.json");
        string[] memory methods = vm.parseJsonKeys(json, ".methodIdentifiers");
        string[] memory expected = _expectedProductionMethods();

        assertEq(methods.length, expected.length, "unexpected production ABI size");
        for (uint256 i = 0; i < expected.length; i++) {
            assertTrue(_contains(methods, expected[i]), expected[i]);
        }
    }

    function test_setOperator_gas() public {
        vm.prank(CONTROLLER);
        vault.setOperator(OPERATOR, true);
        vm.snapshotGasLastCall("VifiUSDC.setOperator approve");
    }

    function test_convertToShares_gas() public {
        vault.mintShares(CONTROLLER, 1_000e18);
        coreMock.setNav(1_250e18);
        vault.convertToShares(10e6);
        vm.snapshotGasLastCall("VifiUSDC.convertToShares");
    }

    function test_vifiUSDC_bytecodeSize() public {
        VifiUSDC production =
            new VifiUSDC(IViFiCore(address(coreMock)), IERC20Metadata(address(usdc)), OWNER, CURATOR, GUARDIAN);

        vm.snapshotValue("VifiUSDC bytecode size", address(production).code.length);
        assertLt(address(production).code.length, 24_576);
    }

    function _ceilDiv(uint256 value, uint256 denominator) internal pure returns (uint256) {
        if (value == 0) return 0;
        return (value - 1) / denominator + 1;
    }

    function _contains(string[] memory values, string memory expected) internal pure returns (bool) {
        bytes32 expectedHash = keccak256(bytes(expected));
        for (uint256 i = 0; i < values.length; i++) {
            if (keccak256(bytes(values[i])) == expectedHash) return true;
        }
        return false;
    }

    function _expectedProductionMethods() internal pure returns (string[] memory methods) {
        methods = new string[](29);
        methods[0] = "allowance(address,address)";
        methods[1] = "approve(address,uint256)";
        methods[2] = "asset()";
        methods[3] = "balanceOf(address)";
        methods[4] = "convertToAssets(uint256)";
        methods[5] = "convertToShares(uint256)";
        methods[6] = "core()";
        methods[7] = "curator()";
        methods[8] = "decimals()";
        methods[9] = "guardian()";
        methods[10] = "isOperator(address,address)";
        methods[11] = "maxDeposit(address)";
        methods[12] = "maxMint(address)";
        methods[13] = "maxRedeem(address)";
        methods[14] = "maxWithdraw(address)";
        methods[15] = "name()";
        methods[16] = "owner()";
        methods[17] = "previewDeposit(uint256)";
        methods[18] = "previewMint(uint256)";
        methods[19] = "previewRedeem(uint256)";
        methods[20] = "previewWithdraw(uint256)";
        methods[21] = "setOperator(address,bool)";
        methods[22] = "share()";
        methods[23] = "symbol()";
        methods[24] = "totalAssets()";
        methods[25] = "totalSupply()";
        methods[26] = "transfer(address,uint256)";
        methods[27] = "transferFrom(address,address,uint256)";
        methods[28] = "usdc()";
    }
}
