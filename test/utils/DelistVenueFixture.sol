// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Vm} from "@forge-std/Vm.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";

/// @notice A local chain with the real core and the real `ERC4626Adapter`, and no RPC. A venue is emptied through the
/// core's own payout path, so its basis, watermark and valuation are all zero, and any address can then send its
/// adapter shares. The Curator's two doors, `_list` and `_delist`, are overridable so a suite can run them through a
/// real delay.
abstract contract DelistVenueFixture is ForkFixture {
    uint256 internal constant PRINCIPAL = 50_000e6;
    uint256 internal constant GIFT = 1e6;
    IERC20 internal constant USDC_TOKEN = IERC20(Addresses.USDC);

    // Declared here, not in the interface, so that a test compiles against a tree that has not got them yet
    bytes32 internal constant SWEPT_TOPIC = keccak256("AdapterSwept(address,uint256)");
    bytes32 internal constant SWEEP_FAILED_TOPIC = keccak256("AdapterSweepFailed(address,bytes4)");
    bytes32 internal constant DELISTED_TOPIC = keccak256("AdapterDelisted(address)");

    MetaVifi internal meta;
    address internal stranger = makeAddr("stranger");

    function _setUpCore() internal {
        _startLocalChain();
        meta = _deployCore();
        // One address holds every role in the fixture except, where a suite delays it, the Curator's
        meta.setVault(address(this));
        fundUSDC(address(this), PRINCIPAL);
        USDC_TOKEN.approve(address(meta), type(uint256).max);
        meta.putFloat(PRINCIPAL);
    }

    function _deployCore() internal virtual returns (MetaVifi) {
        return _deployGovernedCore(RR_MAX);
    }

    /// @dev The Curator's listing door
    function _list(address adapter, DataTypes.AdmissionParams memory params) internal virtual {
        meta.listAdapter(adapter, params);
    }

    /// @dev The Curator's delisting door
    function _delist(address adapter) internal virtual {
        meta.delistAdapter(adapter);
    }

    function _params(uint256 exposureCap) internal pure returns (DataTypes.AdmissionParams memory) {
        return
            DataTypes.AdmissionParams(
                exposureCap, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            );
    }

    /// @dev Lists the venue, deploys the float above the buffer floor and draws the whole counted value back
    function _emptyVenue(IERC4626 vault) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(vault));
        _list(address(adapter), _params(type(uint256).max));
        meta.deployIdle(address(adapter), deployableIdleOf(meta));
        uint256 live = IBaseAYCAdapter(address(adapter)).valuationInUSDC();
        meta.drawFloat(live + USDC_TOKEN.balanceOf(address(meta)));
        assertEq(IBaseAYCAdapter(address(adapter)).principal(), 0, "the basis is zero");
        assertEq(meta.aycMarked(address(adapter)), 0, "the watermark is zero");
        assertEq(vault.balanceOf(address(adapter)), 0, "the full pull left no share behind");
    }

    /// @dev Any address deposits `usdc` into the venue and sends the shares to the adapter
    function _gift(IERC4626 vault, address adapter, uint256 usdc) internal returns (uint256 shares) {
        fundUSDC(stranger, usdc);
        vm.startPrank(stranger);
        USDC_TOKEN.approve(address(vault), usdc);
        shares = vault.deposit(usdc, stranger);
        IERC20(address(vault)).transfer(adapter, shares);
        vm.stopPrank();
    }

    /// @dev The first topic of each log the core emitted, in order
    function _coreTopics(Vm.Log[] memory logs) internal view returns (bytes32[] memory topics) {
        uint256 count;
        bytes32[] memory scratch = new bytes32[](logs.length);
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(meta)) scratch[count++] = logs[i].topics[0];
        }
        topics = new bytes32[](count);
        for (uint256 i = 0; i < count; i++) {
            topics[i] = scratch[i];
        }
    }

    function _count(bytes32[] memory topics, bytes32 topic) internal pure returns (uint256 n) {
        for (uint256 i = 0; i < topics.length; i++) {
            if (topics[i] == topic) n++;
        }
    }

    /// @dev The one `AdapterSweepFailed` the core emitted, as the adapter it names and the reason it carries
    function _sweepFailed(Vm.Log[] memory logs) internal view returns (address adapter, bytes4 reason) {
        uint256 found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(meta) && logs[i].topics[0] == SWEEP_FAILED_TOPIC) {
                found++;
                adapter = address(uint160(uint256(logs[i].topics[1])));
                reason = abi.decode(logs[i].data, (bytes4));
            }
        }
        assertEq(found, 1, "exactly one AdapterSweepFailed");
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
}
