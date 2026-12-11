// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {SusdsAdapter, SUSDS_MAX_PREMIUM_BPS} from "src/ayc/SusdsAdapter.sol";
import {Errors} from "src/utils/Errors.sol";
import {Psm3IdentityMock} from "test/utils/Psm3IdentityMock.sol";
import {ApproveRefusingToken} from "test/utils/ApproveRefusingToken.sol";

/// @notice The `SusdsAdapter` constructor's refusals, with no fork: the three addresses are arguments, so each
/// zero and each PSM3 that names other tokens is refused by its exact error.
contract SusdsAdapterConstructorTest is Test {
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;

    address internal metaVifi = makeAddr("metaVifi");
    address internal usdc;
    address internal susds;
    address internal otherToken;
    address internal psm;

    function setUp() public {
        usdc = address(new MockUSDC());
        susds = address(new MockFiat("Mock sUSDS", "sUSDS", 18));
        otherToken = address(new MockFiat("Other", "OTH", 18));
        psm = address(new Psm3IdentityMock(usdc, susds));
    }

    function test_constructor_storesTheInjectedAddressesAndApprovesPsm() public {
        SusdsAdapter adapter = new SusdsAdapter(metaVifi, usdc, susds, psm, MAX_PREMIUM_BPS);

        assertEq(address(adapter.usdc()), usdc, "usdc");
        assertEq(adapter.maxPremiumBps(), MAX_PREMIUM_BPS, "premium bound");
        assertEq(adapter.susds(), susds, "sUSDS getter");
        assertEq(adapter.psm(), psm, "PSM3 getter");
        assertEq(IERC20(usdc).allowance(address(adapter), psm), type(uint256).max, "usdc approval to the PSM");
        assertEq(IERC20(susds).allowance(address(adapter), psm), type(uint256).max, "sUSDS approval to the PSM");
    }

    function test_constructor_revertsForZeroMetaVifi() public {
        vm.expectRevert(Errors.AYCAdapter__ZeroMetaVifi.selector);
        new SusdsAdapter(address(0), usdc, susds, psm, MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsForZeroUsdc() public {
        vm.expectRevert(Errors.AYCAdapter__ZeroUsdc.selector);
        new SusdsAdapter(metaVifi, address(0), susds, psm, MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsForZeroSusds() public {
        vm.expectRevert(Errors.SusdsAdapter__ZeroSusds.selector);
        new SusdsAdapter(metaVifi, usdc, address(0), psm, MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsForZeroPsm() public {
        vm.expectRevert(Errors.SusdsAdapter__ZeroPsm.selector);
        new SusdsAdapter(metaVifi, usdc, susds, address(0), MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsForAPsmAnsweringAWrongUsdc() public {
        address wrongUsdcPsm = address(new Psm3IdentityMock(otherToken, susds));

        vm.expectRevert(abi.encodeWithSelector(Errors.SusdsAdapter__PsmUsdcMismatch.selector, usdc, otherToken));
        new SusdsAdapter(metaVifi, usdc, susds, wrongUsdcPsm, MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsForAPsmAnsweringAWrongSusds() public {
        address wrongSusdsPsm = address(new Psm3IdentityMock(usdc, otherToken));

        vm.expectRevert(abi.encodeWithSelector(Errors.SusdsAdapter__PsmSusdsMismatch.selector, susds, otherToken));
        new SusdsAdapter(metaVifi, usdc, susds, wrongSusdsPsm, MAX_PREMIUM_BPS);
    }

    /// @dev The two token arguments in each other's place: the PSM3 answers the right pair, so it is the usdc check
    /// that refuses.
    function test_constructor_revertsForSwappedTokenArguments() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.SusdsAdapter__PsmUsdcMismatch.selector, susds, usdc));
        new SusdsAdapter(metaVifi, susds, usdc, psm, MAX_PREMIUM_BPS);
    }

    /// @dev A PSM3 whose own tokens are swapped passes neither binding check; the usdc one comes first.
    function test_constructor_revertsForAPsmThatBindsTheTokensTheOtherWayRound() public {
        address reversedPsm = address(new Psm3IdentityMock(susds, usdc));

        vm.expectRevert(abi.encodeWithSelector(Errors.SusdsAdapter__PsmUsdcMismatch.selector, usdc, susds));
        new SusdsAdapter(metaVifi, usdc, susds, reversedPsm, MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsWhenUsdcRefusesTheApproval() public {
        address refusing = address(new ApproveRefusingToken());
        address refusingPsm = address(new Psm3IdentityMock(refusing, susds));

        vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, refusing));
        new SusdsAdapter(metaVifi, refusing, susds, refusingPsm, MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsWhenSusdsRefusesTheApproval() public {
        address refusing = address(new ApproveRefusingToken());
        address refusingPsm = address(new Psm3IdentityMock(usdc, refusing));

        vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, refusing));
        new SusdsAdapter(metaVifi, usdc, refusing, refusingPsm, MAX_PREMIUM_BPS);
    }

    function test_constructor_revertsForAPremiumBoundAboveTheMaximum() public {
        vm.expectRevert(
            abi.encodeWithSelector(Errors.SusdsAdapter__PremiumBoundTooLoose.selector, SUSDS_MAX_PREMIUM_BPS + 1)
        );
        new SusdsAdapter(metaVifi, usdc, susds, psm, SUSDS_MAX_PREMIUM_BPS + 1);
    }
}
