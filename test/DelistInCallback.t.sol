// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ReentryFixture} from "test/utils/ReentryFixture.sol";
import {PausableRedeemVault} from "test/utils/AdversarialVaults.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {CoreCaller} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The Curator as a Safe whose signatures are collected: it makes one fixed call, and anyone can submit it
contract SignedCuratorCall {
    address internal immutable i_target;
    bytes internal s_data;

    constructor(address target, bytes memory data) {
        i_target = target;
        s_data = data;
    }

    function submit() external {
        (bool ok, bytes memory reason) = i_target.call(s_data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(reason, 32), mload(reason))
            }
        }
    }
}

/// @notice A direct caller that submits the Curator's call in its `varqCallback`, then pays only what the core's
/// balance still lacks
contract ShortPayer is CoreCaller {
    SignedCuratorCall internal immutable i_call;
    bytes public reason;
    uint256 public paid;

    constructor(address pm, address core, SignedCuratorCall call_) CoreCaller(pm, core) {
        i_call = call_;
    }

    function varqCallback(bytes32, address token, uint256 owed, bytes calldata) external override {
        uint256 before = IERC20(token).balanceOf(address(metaVifi));
        try i_call.submit() {}
        catch (bytes memory r) {
            reason = r;
        }
        uint256 got = IERC20(token).balanceOf(address(metaVifi)) - before;
        paid = got < owed ? owed - got : 0;
        if (paid != 0) IERC20(token).transfer(address(metaVifi), paid);
    }
}

/// @notice A delisting sweeps what the venue still holds to the core. The core measures a direct caller's payment as
/// the rise of its own balance around `varqCallback`, so the sweep must not run in there
contract DelistInCallbackTest is ReentryFixture {
    uint256 internal constant SWEPT = 5_000e6; // 6d

    SignedCuratorCall internal curator;
    ShortPayer internal payer;

    function _fiatAddress() internal pure override returns (address) {
        return address(type(uint160).max);
    }

    /// @dev Lists a venue at a zero cap and sends its adapter shares worth SWEPT, which the core counts nowhere
    function _listVenueWithUncountedValue() internal {
        _createCurrency();
        IERC20 usdc = IERC20(Addresses.USDC);
        IERC4626 venue = new PausableRedeemVault(usdc);
        ERC4626Adapter adapter = new ERC4626Adapter(address(metaVifi), Addresses.USDC, address(venue));
        metaVifi.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(0, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        fundUSDC(address(this), SWEPT);
        usdc.approve(address(venue), SWEPT);
        venue.deposit(SWEPT, address(adapter));
        assertEq(adapter.valuationInUSDC(), 0, "the core counts none of it");

        curator = new SignedCuratorCall(address(metaVifi), abi.encodeCall(MetaVifi.delistAdapter, (address(adapter))));
        VifiGovernance governance = VifiGovernance(metaVifi.governance());
        governance.grantRole(governance.CURATOR_ROLE(), address(curator), 0);
        payer = new ShortPayer(Addresses.POOL_MANAGER, address(metaVifi), curator);
        fundUSDC(address(payer), SWEPT);
    }

    function _coreUsdc() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(metaVifi));
    }

    function test_delistAdapter_insideVarqCallback_refusesAndTheCallerPaysInFull() public {
        _listVenueWithUncountedValue();
        uint256 before = _coreUsdc();

        payer.expand(id, -int256(SWEPT), makeAddr("recipient"));

        assertEq(
            payer.reason(),
            abi.encodeWithSelector(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector),
            "the delisting is refused in the callback"
        );
        assertEq(payer.paid(), SWEPT, "the caller pays the whole expansion");
        assertEq(_coreUsdc() - before, SWEPT, "the core holds the payment");

        // The same call goes through after the expansion, and the core keeps the payment and the sweep
        curator.submit();
        assertEq(_coreUsdc() - before, 2 * SWEPT, "the core keeps the sweep");
    }
}
