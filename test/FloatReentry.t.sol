// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {ReentryFixture} from "test/utils/ReentryFixture.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice A venue that calls the core once in the middle of a withdrawal
contract CallingVenue is ERC4626 {
    address internal s_target;
    bytes internal s_data;
    bytes public reason;
    bool public called;

    constructor(IERC20 usdc) ERC20("Calling venue", "CALL") ERC4626(usdc) {}

    function arm(address target, bytes calldata data) external {
        s_target = target;
        s_data = data;
    }

    function withdraw(uint256 assets, address receiver, address owner) public override returns (uint256 shares) {
        shares = super.withdraw(assets, receiver, owner);
        if (s_target == address(0) || called) return shares;
        called = true;
        (, reason) = s_target.call(s_data);
    }
}

/// @notice The core holds the float in memory across a venue call when it pays a draw or a manager fee, and writes it
/// back afterwards. A hub move that ran during the call would lose its side of the float
contract FloatReentryTest is ReentryFixture {
    uint256 internal constant HUB = 20_000e6; // 6d
    uint256 internal constant MOVED = 15_000e6; // 6d
    uint256 internal constant DEPLOYED = 600_000e6; // 6d
    uint256 internal constant PULLED = 1_000e6; // 6d
    uint256 internal constant FEE = 100e6; // 6d

    CallingVenue internal venue;

    function _fiatAddress() internal pure override returns (address) {
        return address(type(uint160).max);
    }

    /// @dev Most of the float sits in the venue, and the venue itself may move the hub
    function _ready() internal {
        _createCurrency();
        metaVifi.pushToHub(id, HUB);
        venue = new CallingVenue(IERC20(Addresses.USDC));
        ERC4626Adapter adapter = new ERC4626Adapter(address(metaVifi), Addresses.USDC, address(venue));
        metaVifi.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(900_000e6, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.deployIdle(address(adapter), DEPLOYED);
        VifiGovernance governance = VifiGovernance(metaVifi.governance());
        governance.grantRole(governance.ALLOCATOR_ROLE(), address(venue), 0);
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(metaVifi));
    }

    /// @dev The float and the hub after a call, against the same call with no hub move inside it
    function _assertHubMoveRefused(bytes memory hubMove, function() internal pay) internal {
        uint256 snap = vm.snapshotState();
        pay();
        assertFalse(venue.called(), "no call in the control");
        uint256 float = metaVifi.aU();
        uint256 hub = metaVifi.currency(id).hU;
        vm.revertToState(snap);

        venue.arm(address(metaVifi), hubMove);
        pay();
        assertTrue(venue.called(), "the venue called the core");
        assertEq(
            venue.reason(),
            abi.encodeWithSelector(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector),
            "the hub move is refused"
        );
        assertEq(metaVifi.aU(), float, "the float");
        assertEq(metaVifi.currency(id).hU, hub, "the hub");
    }

    function _payDraw() internal {
        uint256 amount = _idle() + PULLED;
        vm.prank(address(vault));
        metaVifi.drawFloat(amount);
    }

    /// @dev Books a fee, then draws the idle USDC so that the fee is paid out of the venue
    function _payFee() internal {
        vm.prank(address(vault));
        metaVifi.accrueManagerFee(FEE);
        uint256 idle = _idle();
        vm.prank(address(vault));
        metaVifi.drawFloat(idle);
        metaVifi.collectManagerFee(makeAddr("manager"), FEE);
    }

    function test_drawFloat_hubPullInsideTheWithdrawal_isRefused() public {
        _ready();
        _assertHubMoveRefused(abi.encodeCall(MetaVifi.pullFromHub, (id, MOVED)), _payDraw);
    }

    function test_drawFloat_hubPushInsideTheWithdrawal_isRefused() public {
        _ready();
        _assertHubMoveRefused(abi.encodeCall(MetaVifi.pushToHub, (id, MOVED)), _payDraw);
    }

    function test_collectManagerFee_hubPullInsideTheWithdrawal_isRefused() public {
        _ready();
        _assertHubMoveRefused(abi.encodeCall(MetaVifi.pullFromHub, (id, MOVED)), _payFee);
    }

    function test_collectManagerFee_hubPushInsideTheWithdrawal_isRefused() public {
        _ready();
        _assertHubMoveRefused(abi.encodeCall(MetaVifi.pushToHub, (id, MOVED)), _payFee);
    }
}
