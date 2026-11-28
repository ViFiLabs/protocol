// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN, IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {GasVenueFixture} from "test/AYCGasBurningVenues.t.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice The mark, the termination doors and the status read with the registry full: ten scripted venues on the
/// real core, a currency that is due for termination, and every venue spending or burning the gas of its reads.
/// Needs no RPC
contract AYCTenVenuesMarkTest is GasVenueFixture {
    uint256 internal constant VENUE_COUNT = 10;
    bytes4 internal constant VALUATION = IBaseAYCAdapter.valuationInUSDC.selector;
    bytes4 internal constant PRICE = IBaseAYCAdapter.priceUpdatedAt.selector;

    GasScriptedVenue[] internal all;

    function _newVenue() internal override returns (address) {
        return address(new GasScriptedVenue(address(meta), Addresses.USDC));
    }

    function _burn(bytes4, uint256) internal override {}

    function setUp() public override {
        super.setUp();
        for (uint256 i = 0; i < venues.length; i++) {
            all.push(GasScriptedVenue(venues[i]));
        }
        for (uint256 i = venues.length; i < VENUE_COUNT; i++) {
            GasScriptedVenue v = new GasScriptedVenue(address(meta), Addresses.USDC);
            meta.listAdapter(
                address(v),
                DataTypes.AdmissionParams(4_000e6, 2_000, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
            );
            meta.deployIdle(address(v), 4_000e6);
            all.push(v);
        }
    }

    function _used(address target, bytes memory data) internal returns (bool ok, uint256 used) {
        uint256 snap = vm.snapshotState();
        uint256 before_ = gasleft();
        (ok,) = target.call{gas: TX_GAS}(data);
        used = before_ - gasleft();
        vm.revertToState(snap);
    }

    /// @dev Every venue's valuation and price time cost almost the read cap and answer
    function _spendReads() internal {
        for (uint256 i = 0; i < VENUE_COUNT; i++) {
            all[i].script(VALUATION, GasScriptedVenue.Mode.Spend, AYC_READ_GAS_MIN - 15_000);
            all[i].script(PRICE, GasScriptedVenue.Mode.Spend, AYC_READ_GAS_MIN - 15_000);
        }
    }

    function _burnReads() internal {
        for (uint256 i = 0; i < VENUE_COUNT; i++) {
            all[i].script(VALUATION, GasScriptedVenue.Mode.Burn, 0);
        }
    }

    function _assertEveryDoorCompletes(string memory label) internal {
        (bool ok,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.markYield, ()));
        assertTrue(ok, string.concat("markYield completes: ", label));
        (ok,) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.aycStatus, ()));
        assertTrue(ok, string.concat("aycStatus completes: ", label));
        assertTrue(_closes(), string.concat("enforceTermination closes the due currency: ", label));
        meta.cosignTermination(id);
        (ok,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.declareTermination, (id)));
        assertTrue(ok, string.concat("declareTermination completes: ", label));
        assertTrue(meta.currency(id).terminated, string.concat("and the currency is closed: ", label));
    }

    function _closes() internal returns (bool closed) {
        uint256 snap = vm.snapshotState();
        (bool ok,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.enforceTermination, (id)));
        closed = ok && meta.currency(id).terminated;
        vm.revertToState(snap);
    }

    function test_listing_tenVenuesAreListedAndTheEleventhIsRefused() public {
        assertEq(meta.adapterCount(), VENUE_COUNT);
        GasScriptedVenue eleventh = new GasScriptedVenue(address(meta), Addresses.USDC);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, VENUE_COUNT));
        meta.listAdapter(
            address(eleventh), DataTypes.AdmissionParams(0, 2_000, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
    }

    function test_everyDoorCompletesWithTenHonestVenues() public {
        _assertEveryDoorCompletes("honest");
    }

    /// @dev Ten venues whose valuation burns every gas it is given: each read costs its cap and the venue is silent
    function test_everyDoorCompletesWithTenBurningVenues() public {
        _burnReads();
        _assertEveryDoorCompletes("ten burners");
    }

    /// @dev Ten venues whose valuation and price time each cost almost the read cap and answer
    function test_everyDoorCompletesWithTenVenuesSpendingTwoReadCaps() public {
        _spendReads();
        _assertEveryDoorCompletes("ten venues spending two caps");
    }

    /// @dev The measurements the venue bound's overhead is sized from: the gas of a mark and of a termination on top
    /// of ten venues' reads. Ten honest venues use 504,669 and 743,444, and the gas the venue calls cost is a
    /// few thousand each, so the overhead is the rest; the allowance is 1,000,000
    function test_theMarkAndTerminationOverheadIsUnderTheAllowance() public {
        (bool ok1, uint256 mark) = _used(address(keeper), abi.encodeCall(keeper.markYield, ()));
        (bool ok2, uint256 enforce) = _used(address(keeper), abi.encodeCall(keeper.enforceTermination, (id)));
        assertTrue(ok1 && ok2);
        console.log("honest markYield", mark);
        console.log("honest enforceTermination", enforce);
        assertLt(mark, 1_000_000, "a mark over ten honest venues");
        assertLt(enforce, 1_000_000, "a termination over ten honest venues");
        _burnReads();
        (ok1, mark) = _used(address(keeper), abi.encodeCall(keeper.markYield, ()));
        (ok2, enforce) = _used(address(keeper), abi.encodeCall(keeper.enforceTermination, (id)));
        console.log("burning markYield", mark);
        console.log("burning enforceTermination", enforce);
        assertLt(mark - VENUE_COUNT * AYC_READ_GAS_MIN, 1_000_000, "the mark's own gas beside ten burned caps");
        assertLt(
            enforce - VENUE_COUNT * AYC_READ_GAS_MIN, 1_000_000, "the termination's own gas beside ten burned caps"
        );
    }

    /// @dev The mark refuses to start below its floor, which covers every venue's four reads
    function test_markYield_belowTheFloorOfTenVenuesRevertsAsAWhole() public {
        // 10 x 4 x 300,000 = 12,000,000 gas of caps, times 64/63
        (bool ok, bytes memory ret) = address(keeper).call{gas: 11_000_000}(abi.encodeCall(keeper.markYield, ()));
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector);
        (ok,) = address(keeper).call{gas: 13_500_000}(abi.encodeCall(keeper.markYield, ()));
        assertTrue(ok);
    }
}

/// @notice A payout on the real core with ten scripted venues: the vault draws more than idle USDC holds, so the
/// venues pay in listing order. Burners ahead of the paying venues use the transaction's gas, and a payout the gas
/// cannot carry reverts as a whole with the floor error
contract AYCTenVenuesFundTest is ForkFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant FLOAT = 100_000e6;
    uint256 internal constant VENUE_COUNT = 10;
    uint256 internal constant EACH = 9_000e6;

    bytes4 internal constant VALUATION = IBaseAYCAdapter.valuationInUSDC.selector;
    bytes4 internal constant LIQUIDITY = IBaseAYCAdapter.withdrawableNow.selector;
    bytes4 internal constant WITHDRAW = IBaseAYCAdapter.withdrawExact.selector;

    MetaVifi internal meta;
    GasScriptedVenue[VENUE_COUNT] internal venues;

    function setUp() public override {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);
        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        _runAt(Addresses.POOL_MANAGER, vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input"));
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), FLOAT);
        meta.putFloat(FLOAT);
        vm.stopPrank();
        for (uint256 i = 0; i < VENUE_COUNT; i++) {
            venues[i] = new GasScriptedVenue(address(meta), Addresses.USDC);
            _listAboveTheRamp(
                meta,
                address(venues[i]),
                DataTypes.AdmissionParams(EACH, 2_000, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
            );
            meta.deployIdle(address(venues[i]), EACH);
        }
    }

    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    function _draw(uint256 amount) internal returns (bool ok, bytes memory ret) {
        vm.prank(lp);
        (ok, ret) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.drawFloat, (amount)));
    }

    /// @dev A burner that costs the payout as much as its caps allow: both reads spend almost the read cap, and the
    /// withdrawal and the full-pull fallback each spend almost the write cap before refusing
    function _fullCostBurner(GasScriptedVenue v) internal {
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, AYC_READ_GAS_MIN - 15_000);
        v.script(LIQUIDITY, GasScriptedVenue.Mode.Spend, AYC_READ_GAS_MIN - 15_000);
        v.script(WITHDRAW, GasScriptedVenue.Mode.SpendThenFriction, AYC_WRITE_GAS_MIN - 15_000);
    }

    /// @dev What the vault can draw so that the honest venues pay all of it: the idle float and what the venues
    /// after the burners hold, less a little
    function _drawWithBurners(uint256 burners) internal view returns (uint256) {
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(meta));
        return idle + (VENUE_COUNT - burners) * EACH - 100e6;
    }

    function test_payout_throughTenHonestVenuesAtTheTransactionGasCap() public {
        uint256 amount = _drawWithBurners(0);
        (bool ok,) = _draw(amount);
        assertTrue(ok);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), amount);
    }

    /// @dev k full-cost burners ahead of the paying venues, k from 0 to 9. The payout is paid while the burners fit
    /// the transaction and reverts with the floor error from the first k that does not, with nothing paid, and the
    /// first refused k is the same whichever call is made. The count is logged
    function test_payout_getsPastBurnersUntilTheTransactionCannotAffordTheNextVenue() public {
        uint256 lastPaid;
        bool refused;
        for (uint256 k = 0; k < VENUE_COUNT; k++) {
            uint256 snap = vm.snapshotState();
            for (uint256 i = 0; i < k; i++) {
                _fullCostBurner(venues[i]);
            }
            uint256 amount = _drawWithBurners(k);
            (bool ok, bytes memory ret) = _draw(amount);
            if (ok) {
                assertFalse(refused, "a payout is paid after a smaller one was refused");
                assertEq(IERC20(Addresses.USDC).balanceOf(lp), amount, "paid in full");
                lastPaid = k;
            } else {
                refused = true;
                assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector, "a clean refusal, not an exhausted call");
                assertEq(IERC20(Addresses.USDC).balanceOf(lp), 0, "nothing was paid");
            }
            vm.revertToState(snap);
        }
        console.log("the payout gets past this many full-cost burners", lastPaid);
        assertTrue(refused, "nine burners cannot all be passed");
        assertGe(lastPaid, 4, "at least four full-cost burners are passed");
        assertLe(lastPaid, 7, "at most seven full-cost burners are passed");
    }

    /// @dev Burners that only burn their valuation read are cheap, and the payout passes all but the last venue
    function test_payout_getsPastNineVenuesThatBurnTheirValuationRead() public {
        for (uint256 i = 0; i < VENUE_COUNT - 1; i++) {
            venues[i].script(VALUATION, GasScriptedVenue.Mode.Burn, 0);
        }
        uint256 amount = IERC20(Addresses.USDC).balanceOf(address(meta)) + EACH - 100e6;
        (bool ok,) = _draw(amount);
        assertTrue(ok, "nine silent venues cost nine read caps and the tenth pays");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), amount);
    }

    /// @dev A payout below the first venue's floor reverts before any venue call
    function test_payout_belowTheFirstVenuesFloorRevertsBeforeAnyCall() public {
        uint256 amount = _drawWithBurners(0);
        vm.prank(lp);
        (bool ok, bytes memory ret) = address(meta).call{gas: 2_000_000}(abi.encodeCall(meta.drawFloat, (amount)));
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 0);
    }
}
