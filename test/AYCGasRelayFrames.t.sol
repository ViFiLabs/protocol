// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {AYC_KEEP_EXPOSURE_CAP} from "src/interfaces/core/IAYCRegistry.sol";
import {AYC_RAISE_ROOM_FACTOR} from "src/lib/AycLib.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice A smart-account stand-in: forwards a call with all its gas, as an account's execute does
contract GasRelay {
    function exec(address target, bytes calldata data) external returns (bytes memory) {
        (bool ok, bytes memory ret) = target.call(data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        return ret;
    }
}

/// @notice A payout through the deepest real path. A contraction runs router -> PoolManager.unlock -> router
/// callback -> PoolManager.swap -> VARQ hook -> core -> AycLib.fund, and a smart account adds frames in front of the
/// router, each of which keeps 1/64 of the gas it forwards before each venue's floor is checked. The listing bound
/// admits two venues at the suite caps with room to double either, so a contraction that reaches `fund` through
/// two venues and three relays still fits a transaction at the 2^24 gas cap, before and after any one venue's caps
/// are doubled.
/// @dev Runs on a local chain and needs no RPC. The venues are honest scripted venues holding USDC.
contract AYCGasRelayFramesTest is ForkFixture {
    uint256 internal constant TX_GAS = 16_777_216; // 2^24
    // A transaction adds 21,000 intrinsic gas and its calldata, at most 16 gas a byte over about 100 bytes
    uint256 internal constant TX_EXTRA = 21_000 + 100 * 16;
    // The largest suite-cap venue set the bound admits, and the relay frames it allows for
    uint256 internal constant VENUES = 2;
    uint256 internal constant RELAYS = 3;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PAD = PROVISION / 50;
    uint256 internal constant PREMIUM = 66650670505745287797;
    // USDC spread over the venues, so idle USDC ends near the same figure whatever the venue count
    uint256 internal constant SPREAD = 118_800e6;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    GasScriptedVenue[] internal venues;
    bytes32 internal id;
    uint256 internal ftHeld;

    function setUp() public override {
        _startLocalChain();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));

        fundUSDC(lp, PROVISION + PAD);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), PROVISION + PAD);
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
        // The router holds the fiat tokens, so its contraction pays from its own balance
        fundUSDC(address(router), 10_000e6);
        ftHeld = router.expansion(id, 10_000e6, address(router));
    }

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

    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    /// @dev Lists n honest venues at the suite caps and deploys the same share of SPREAD into each
    function _listVenues(uint256 n) internal {
        uint256 each = SPREAD / n;
        for (uint256 i = 0; i < n; i++) {
            GasScriptedVenue v = new GasScriptedVenue(address(meta), Addresses.USDC);
            venues.push(v);
            _listAboveTheRamp(
                meta,
                address(v),
                DataTypes.AdmissionParams(
                    each, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
                )
            );
            meta.deployIdle(address(v), each);
        }
    }

    /// @dev The contraction through k relays in front of the router, started with gas g, as one call
    function _contractVia(uint256 k, uint256 g) internal returns (bool ok) {
        uint256 snap = vm.snapshotState();
        bytes memory data = abi.encodeCall(router.contraction, (id, ftHeld, address(0xBEEF)));
        address target = address(router);
        for (uint256 i = 0; i < k; i++) {
            GasRelay r = new GasRelay();
            data = abi.encodeCall(GasRelay.exec, (target, data));
            target = address(r);
        }
        (ok,) = target.call{gas: g}(data);
        vm.revertToState(snap);
    }

    /// @dev Idle USDC is below the payout, so the contraction reaches `fund` and pulls from the venues
    function _assertReachesTheVenues() internal {
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(meta));
        uint256 snap = vm.snapshotState();
        (bool ok, bytes memory ret) =
            address(router).call(abi.encodeCall(router.contraction, (id, ftHeld, address(0xBEEF))));
        vm.revertToState(snap);
        assertTrue(ok, "the contraction succeeds with plenty of gas");
        assertGt(abi.decode(ret, (uint256)), idle, "and pays more than idle USDC, so it pulls from the venues");
    }

    /// @dev The least call gas, by bisection, at which the contraction through k relays succeeds
    function _least(uint256 k) internal returns (uint256 lo) {
        lo = 100_000;
        uint256 hi = 40_000_000;
        require(_contractVia(k, hi), "fails even at 40M");
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            if (_contractVia(k, mid)) hi = mid;
            else lo = mid;
        }
        return hi;
    }

    /// @dev Two suite-cap venues, the most the listing bound admits at the suite caps with room: a contraction through zero to three relays
    /// succeeds at a transaction gas limit of exactly 2^24
    function test_contraction_twoSuiteCapVenuesThroughThreeRelaysFitsTheTransactionGasCap() public {
        _listVenues(VENUES);
        _assertReachesTheVenues();
        for (uint256 k = 0; k <= RELAYS; k++) {
            assertTrue(_contractVia(k, TX_GAS - TX_EXTRA), "the contraction fits 2^24 gas");
        }
    }

    /// @dev The headroom that remains, measured: the least gas of the deepest case is under the limit by more than
    /// the 64/63 of one more relay frame, so the bound's allowance is not just met but has slack
    function test_contraction_theLeastGasOfTheDeepestCaseLeavesHeadroom() public {
        _listVenues(VENUES);
        uint256 least = _least(RELAYS);
        assertLe(least + TX_EXTRA, TX_GAS, "fits");
        assertLt(least + TX_EXTRA + 300_000, TX_GAS, "with more than one more relay frame to spare");
    }

    /// @dev The room a listing keeps is used: with any one venue's caps doubled, the largest raise the room reserves
    /// for it, the contraction through three relays still fits 2^24 gas
    function test_contraction_afterAnyOneVenueIsDoubledItStillFitsTheTransactionGasCap() public {
        _listVenues(VENUES);
        for (uint256 i = 0; i < VENUES; i++) {
            uint256 snap = vm.snapshotState();
            meta.stepAdapterCap(
                address(venues[i]),
                AYC_KEEP_EXPOSURE_CAP,
                AYC_RAISE_ROOM_FACTOR * TEST_READ_GAS,
                AYC_RAISE_ROOM_FACTOR * TEST_WRITE_GAS
            );
            _assertReachesTheVenues();
            for (uint256 k = 0; k <= RELAYS; k++) {
                assertTrue(_contractVia(k, TX_GAS - TX_EXTRA), "the contraction fits 2^24 gas");
            }
            vm.revertToState(snap);
        }
    }

    /// @dev The third suite-cap venue is refused at listing: no venue could then double its caps inside one transaction
    function test_listAdapter_theThirdVenueIsRefusedForWantOfRoom() public {
        _listVenues(VENUES);
        GasScriptedVenue third = new GasScriptedVenue(address(meta), Addresses.USDC);
        vm.expectPartialRevert(Errors.AYC__NoRaiseRoom.selector);
        meta.listAdapter(
            address(third),
            DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }
}
