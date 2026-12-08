// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {CoreCaller} from "test/TestSwapper.sol";

// PoC: AycLib::fund clears a venue's watermark when a pull exceeds it, so the venue's unbooked gain is
// paid out as plain USDC and no mark ever books it.
//
// Save as test/cyfrin-pocs/UnbookedGain.t.sol and run:
//
//   forge test --match-path test/cyfrin-pocs/UnbookedGain.t.sol -vv
//
// It needs no RPC. It runs on a local chain and uses only what the repository already holds: the
// contracts under src, ForkFixture's deployment helpers, CoreCaller from test/TestSwapper.sol, the
// Permit2 test bytecode vendored with v4-periphery, and Uniswap's PoolManager creation code from the
// deployment record vendored at lib/v4-periphery/broadcast. Every ViFi contract in it is the real one.

/// @notice Runs on a local chain and needs no RPC. ForkFixture supplies the suite's deployment helpers and
/// its fork is replaced in setUp. Every ViFi contract is the real one. Two ERC-4626 venues: the first holds
/// most of the USDC and the second 22,000
contract UnbookedGainTest is ForkFixture {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant GAIN = 50e6;
    // What a payout takes from the second venue above its 22,000 watermark: half of the gain
    uint256 internal constant PAID_GAIN = 25e6;

    IERC20 internal constant USDC = IERC20(Addresses.USDC);

    MetaVifi internal meta;
    ViFiFactory internal factory;
    CoreCaller internal holder;
    bytes32 internal id;

    /// @dev The core with a 400,000 USDC float, one currency, and an FT holder who bought 60,000 USDC of
    /// FT. The holder is a direct caller of the core and pays its exits from its own FT
    function _core() internal {
        _startLocalChain();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        holder = new CoreCaller(Addresses.POOL_MANAGER, address(meta));
        _deployKeeper(meta, factory);
        meta.setVault(address(this));
        fundUSDC(address(this), 400_000e6);
        USDC.approve(address(meta), type(uint256).max);
        meta.putFloat(400_000e6);

        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: 66650670505745287797,
                buffer: 0.5e18,
                gamma: 0,
                thetaMin: THETA_MIN,
                alphaBps: 10_000,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        id = keccak256(bytes("NGN"));
        fundUSDC(address(holder), 60_000e6);
        holder.expand(id, -int256(60_000e6), address(holder));
    }

    function _list(MockERC4626 vault, uint256 cap) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(vault));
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

    MockERC4626 internal firstVault;
    MockERC4626 internal secondVault;
    ERC4626Adapter internal first;
    ERC4626Adapter internal second;
    uint256 internal keptIdle;

    function setUp() public override {
        _core();
        firstVault = new MockERC4626(USDC, "first", "first");
        secondVault = new MockERC4626(USDC, "second", "second");
        first = _list(firstVault, 500_000e6);
        second = _list(secondVault, 22_000e6);
        meta.deployIdle(address(second), 22_000e6);
        // The core keeps its buffer floor idle, so the first venue takes every other idle dollar. A payout then
        // draws on that idle USDC before it reaches the second venue.
        meta.deployIdle(address(first), USDC.balanceOf(address(meta)) - meta.navL() / BUFFER_FLOOR_DIVISOR);
        keptIdle = USDC.balanceOf(address(meta));

        // The second venue earns 50 USDC that no mark has booked yet, inside one week's gain allowance of its
        // 22,000 USDC, which has passed since it was funded.
        MockUSDC(Addresses.USDC).mint(address(secondVault), GAIN);
        vm.warp(vm.getBlockTimestamp() + 7 days);

        // The first venue is fully lent out and cannot pay, as in the suite's own
        // test_contraction_revertsWhenTheVenueCannotPay, so payouts reach the second venue.
        vm.mockCallRevert(address(firstVault), abi.encodeWithSelector(IERC4626.withdraw.selector), "lent out");
    }

    function _escrow() internal view returns (uint256) {
        return meta.currency(id).sU;
    }

    /// @dev What the second venue reads above its watermark: the gain no mark has booked
    function _gap() internal view returns (uint256) {
        uint256 live = second.valuationInUSDC();
        uint256 watermark = meta.aycMarked(address(second));
        return live > watermark ? live - watermark : 0;
    }

    /// @dev CONTROL. The mark runs first and books the whole 50 to the currency's escrow, which is inside the
    /// venue's allowance. The payout that follows changes nothing about it
    function test_control_markBeforeThePayoutBooksTheWholeGain() public {
        uint256 escrowBefore = _escrow();
        keeper.markYield();
        uint256 booked = _escrow() - escrowBefore;
        console.log("gain booked (raw)", booked);
        assertApproxEqAbs(booked, GAIN, 2, "the whole gain is booked");
    }

    /// @dev A payout of 22,025 USDC reaches the second venue before the mark. It is more than the venue's
    /// 22,000 watermark, so AycLib::fund sets the watermark to zero. The venue is left worth 25 over that
    /// watermark, and the other 25 left with the payout and waits in pendingGain. The next mark books the 25 that
    /// left. The 25 the venue still holds waits on the bound of its cut base. Together every unit of the 50 is booked,
    /// carried or unbooked, once, and nothing stays pending
    function test_pullAboveTheWatermarkBooksTheWholeGainOnce() public {
        uint256 exit = 22_000e6 + PAID_GAIN + keptIdle; // the idle USDC pays first, so the venue is asked for 22,025
        console.log("watermark before (raw)", meta.aycMarked(address(second)));
        console.log("value before (raw)", second.valuationInUSDC());
        uint256 escrowBefore = _escrow();

        holder.contract_(id, int256(exit), address(holder));
        assertEq(meta.aycMarked(address(second)), 0, "the payout cleared the watermark");
        assertApproxEqAbs(meta.pendingGain(), PAID_GAIN, 2, "the core reports the gain that left with the payout");

        keeper.markYield();
        uint256 booked = _escrow() + exit - escrowBefore;
        console.log("gain booked by the next mark (raw)", booked);
        assertGe(booked, PAID_GAIN - 2, "the part that left with the payout is booked");
        assertApproxEqAbs(booked + _gap(), GAIN, 2, "booked and unbooked are the whole gain");
        assertEq(meta.pendingGain(), 0, "and none of it is pending");

        // Later marks do not count the gain twice, with the first venue paying again or not.
        vm.clearMockedCalls();
        vm.warp(vm.getBlockTimestamp() + 1 days);
        keeper.markYield();
        assertApproxEqAbs(_escrow() + exit - escrowBefore + _gap(), GAIN, 2, "the gain is booked once");
    }

    function test_pendingGainWaitsWhenAnotherVenueIsSilentAtTheMark() public {
        uint256 exit = 22_000e6 + PAID_GAIN + keptIdle;
        uint256 escrowBefore = _escrow();
        holder.contract_(id, int256(exit), address(holder));

        vm.mockCallRevert(address(first), abi.encodeWithSignature("valuationInUSDC()"), "silent");
        keeper.markYield();
        assertApproxEqAbs(_escrow() + exit - escrowBefore, 0, 2, "the silent venue leaves no backing slack");
        assertGt(meta.pendingGain(), 0, "the paid-out gain is still pending");

        vm.clearMockedCalls();
        keeper.markYield();
        assertGe(_escrow() + exit - escrowBefore, PAID_GAIN - 2, "pending gain is booked after recovery");
        assertApproxEqAbs(_escrow() + exit - escrowBefore + _gap(), GAIN, 2, "and the gain is whole");
        assertEq(meta.pendingGain(), 0, "and none of it is pending");
        assertEq(keeper.markYield(), 0, "the gain is not booked twice");
    }
}
