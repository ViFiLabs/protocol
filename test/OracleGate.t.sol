// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {OracleFixture} from "test/utils/OracleFixture.sol";
import {DateText} from "test/utils/DateText.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {Claims} from "@reclaim/Claims.sol";
import {StringUtils} from "@reclaim/StringUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Publishes two genuine proofs and reads the gate's rate after each, all in one call, the way a
/// trade inside the publisher's own transaction would see it.
contract SelectivePublisherProbe {
    function publishTwiceAndRead(
        OracleZk zk,
        IRateSource source,
        bytes32 id,
        bytes calldata older,
        bytes calldata newer
    ) external returns (uint256 afterOlder, uint256 afterNewer) {
        zk.publishRate(id, older);
        afterOlder = source.rate(id);
        zk.publishRate(id, newer);
        afterNewer = source.rate(id);
    }
}

contract OracleGateTest is OracleFixture {
    string internal constant NEW_PREFIX = "https://www.replacement-source.example/";
    string internal constant NEW_REQUEST =
        '{"method":"GET","responseMatches":[],"url":"https://www.replacement-source.example/fx/kes"}';

    uint256 internal constant REPLACEMENT_KEY = 0xB0B;

    uint64 internal delay;

    // The ruled bounds as literals, so the regressions below compile and fail on a gate that has none.
    uint256 internal constant RATE_FLOOR_WAD = 1e18;
    uint256 internal constant RATE_CEILING_WAD = 100_000e18;
    // RejectReason.OUT_OF_RANGE, the value appended after PENDING_RESET.
    uint256 internal constant OUT_OF_RANGE_REASON = 7;
    bytes4 internal constant RESET_OUTSIDE_SELECTOR =
        bytes4(keccak256("OracleGate__ResetPrintOutsideAdmittedRates(uint256)"));

    function setUp() public {
        deployOracle();
        delay = gate.ACTIVATION_DELAY();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Registration                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_constructor_deploysItsOwnOracleZk() public view {
        assertEq(oracle.gate(), address(gate));
        assertGt(address(oracle).code.length, 0);
    }

    function test_registerAndBind_seedTheGateAndBindTheSource() public view {
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.acceptedRate, genesisRate);
        assertEq(state.acceptedAt, block.timestamp);
        assertEq(state.acceptedPublishedAt, 0);
        assertEq(state.windowEnd, block.timestamp + guard.tauM);
        assertEq(state.guard.bandBps, guard.bandBps);
        (address v, string memory url, bytes32 hash) = oracle.proofRequests(CCY);
        assertEq(v, address(verifier));
        assertEq(url, url);
        assertEq(hash, keccak256(bytes(request)));
    }

    function test_registerCurrency_checksAuthorityIdentityAndSeed() public {
        bytes32 id = keccak256("NGN");
        vm.prank(address(0xBEEF));
        vm.expectPartialRevert(Errors.Oracle__NotAuthorized.selector);
        gate.registerCurrency(id, genesisRate, guard);
        vm.expectRevert(Errors.Oracle__ZeroCurrency.selector);
        gate.registerCurrency(bytes32(0), genesisRate, guard);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__CurrencyAlreadyRegistered.selector, CCY));
        gate.registerCurrency(CCY, genesisRate, guard);
        vm.expectRevert(Errors.OracleGate__BadGenesisRate.selector);
        gate.registerCurrency(id, 0, guard);
        vm.expectRevert(Errors.OracleGate__BadGenesisRate.selector);
        gate.registerCurrency(id, uint256(type(uint128).max) + 1, guard);
        DataTypes.OracleGuardParams memory limits = guard;
        limits.tauStale = limits.tauO;
        vm.expectRevert(Errors.OracleGate__IncoherentTiming.selector);
        gate.registerCurrency(id, genesisRate, limits);
    }

    /// @dev Both bounds are exclusive. The floor, the ceiling, and Cyfrin's three witnesses (1,000 wei, the
    /// 3.4e38 high rate, and a rate above uint128) are refused with the exact error; one wei inside each
    /// bound registers
    function test_registerCurrency_refusesRatesOutsideTheAdmittedRange() public {
        uint256 floor = RATE_FLOOR_WAD;
        uint256 ceiling = RATE_CEILING_WAD;
        bytes32 id = keccak256("EDGE");
        uint256[5] memory refused =
            [uint256(1_000), floor, ceiling, 340_000_000_000_000_000_000_000_000_000_000_000_000, type(uint256).max];
        for (uint256 i = 0; i < refused.length; i++) {
            vm.expectRevert(Errors.OracleGate__BadGenesisRate.selector);
            gate.registerCurrency(id, refused[i], guard);
        }
        gate.registerCurrency(id, floor + 1, guard);
        assertEq(gate.rate(id), floor + 1, "one wei above the floor registers");
        gate.registerCurrency(keccak256("EDGE_HI"), ceiling - 1, guard);
        assertEq(gate.rate(keccak256("EDGE_HI")), ceiling - 1, "one wei below the ceiling registers");
        gate.registerCurrency(keccak256("EDGE_TENK"), 10_000e18, guard);
        assertEq(gate.rate(keccak256("EDGE_TENK")), 10_000e18, "10,000 fiat per USD registers");
    }

    function test_rateBounds_areTheRuledConstants() public view {
        assertEq(gate.RATE_FLOOR(), 1e18, "the floor is one fiat per USD");
        assertEq(gate.RATE_CEILING(), 100_000e18, "the ceiling is 100,000 fiat per USD");
        assertEq(uint256(DataTypes.RejectReason.OUT_OF_RANGE), OUT_OF_RANGE_REASON, "appended after PENDING_RESET");
    }

    function test_fuzz_registerCurrency_admitsExactlyTheOpenRange(uint256 rateWad) public {
        bytes32 id = keccak256("FUZZ");
        if (rateWad > RATE_FLOOR_WAD && rateWad < RATE_CEILING_WAD) {
            gate.registerCurrency(id, rateWad, guard);
            assertEq(gate.rate(id), rateWad);
        } else {
            vm.expectRevert(Errors.OracleGate__BadGenesisRate.selector);
            gate.registerCurrency(id, rateWad, guard);
        }
    }

    function test_registerCurrency_refusesBandAboveMoveBudget() public {
        bytes32 id = keccak256("NGN");
        DataTypes.OracleGuardParams memory limits = guard;
        limits.moveBudgetBps = limits.bandBps - 1;
        _assertBandAboveMoveBudget(abi.encodeCall(IOracleGate.registerCurrency, (id, genesisRate, limits)));

        limits.moveBudgetBps = limits.bandBps;
        gate.registerCurrency(id, genesisRate, limits);
        assertEq(gate.currencyState(id).guard.bandBps, limits.moveBudgetBps);
    }

    /// @dev The genesis rate is a governance seed: it needs no proof and no source. Until a source is
    /// bound, no print can move it, and it degrades to stale after tauStale like any other rate.
    function test_registerCurrency_acceptsTheGenesisRateWithoutASource() public {
        bytes32 id = keccak256("NGN");
        gate.registerCurrency(id, 1_491e18, guard);
        assertEq(gate.rate(id), 1_491e18);
        assertFalse(gate.isStale(id));
        (address v,,) = oracle.proofRequests(id);
        assertEq(v, address(0));

        bytes memory proof = abi.encode(proofFor("1500", uint32(block.timestamp)));
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofRequestUnbound.selector, id));
        oracle.publishRate(id, proof);
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(id);
        assertFalse(accepted);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));

        vm.warp(block.timestamp + guard.tauStale + 1);
        assertTrue(gate.isStale(id));
        assertEq(gate.rate(id), 1_491e18);
    }

    function test_bindProofRequest_checksAuthorityAndRegistration() public {
        bytes32 id = keccak256("NGN");
        DataTypes.RateProofRequestParams memory src = source(address(verifier));
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__CurrencyNotRegistered.selector, id));
        gate.bindProofRequest(id, src);
        gate.registerCurrency(id, 1_491e18, guard);
        vm.prank(address(0xBEEF));
        vm.expectPartialRevert(Errors.Oracle__NotAuthorized.selector);
        gate.bindProofRequest(id, src);
        gate.bindProofRequest(id, src);
        (address v,, bytes32 hash) = oracle.proofRequests(id);
        assertEq(v, address(verifier));
        assertEq(hash, keccak256(bytes(request)));
    }

    /// @dev A bank that changes its API is handled by rebinding: after it, only the new request
    /// can publish, and the old request's proofs are refused.
    function test_bindProofRequest_replacesTheRequestSoOnlyTheNewOnePublishes() public {
        string memory moved =
            '{"method":"GET","url":"https://www.centralbank.go.ke/api/v2/usd","responseMatches":[{"type":"regex","value":"\\"usd\\":\\"(?<rate>[0-9.]+)\\""}]}';
        DataTypes.RateProofRequestParams memory src = source(address(verifier));
        src.parametersHash = keccak256(bytes(moved));
        gate.bindProofRequest(CCY, src);
        (,, bytes32 hash) = oracle.proofRequests(CCY);
        assertEq(hash, keccak256(bytes(moved)));

        bytes memory oldRequest = abi.encode(proofFor("129.35", uint32(block.timestamp)));
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, oldRequest);

        string memory context = proofContext("129.35", DateText.format(block.timestamp));
        oracle.publishRate(CCY, abi.encode(signedProof("http", moved, context, uint32(block.timestamp))));
        assertEq(gate.rate(CCY), genesisRate, "the accepted print waits its delay");
        vm.warp(vm.getBlockTimestamp() + delay);
        assertEq(gate.rate(CCY), 129.35e18);
    }

    /// @dev A source OracleZk refuses changes nothing: the currency keeps its genesis rate, unbound.
    function test_bindProofRequest_refusesBadRequestsAndKeepsTheGenesisRate() public {
        bytes32 id = keccak256("NGN");
        gate.registerCurrency(id, 1_491e18, guard);
        vm.expectPartialRevert(Errors.Oracle__InvalidDependency.selector);
        gate.bindProofRequest(id, source(address(0)));
        DataTypes.RateProofRequestParams memory src = source(address(verifier));
        src.trustedUrlPrefix = "http://bank.test/";
        vm.expectRevert(Errors.OracleZk__InvalidProofRequest.selector);
        gate.bindProofRequest(id, src);
        src = source(address(verifier));
        src.parametersHash = bytes32(0);
        vm.expectRevert(Errors.OracleZk__InvalidProofRequest.selector);
        gate.bindProofRequest(id, src);
        assertEq(gate.rate(id), 1_491e18);
        (address v,,) = oracle.proofRequests(id);
        assertEq(v, address(0));
    }

    function test_registerProofRequest_onlyTheGateCanRegister() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__OnlyGate.selector, address(this)));
        oracle.registerProofRequest(keccak256("NGN"), source(address(verifier)));
    }

    function test_registerCurrency_gas() public {
        gate.registerCurrency(keccak256("NGN"), genesisRate, guard);
        vm.snapshotGasLastCall("OracleGate.registerCurrency");
        gate.bindProofRequest(keccak256("NGN"), source(address(verifier)));
        vm.snapshotGasLastCall("OracleGate.bindProofRequest");
        vm.snapshotValue("OracleGate bytecode size", address(gate).code.length);
        vm.snapshotValue("OracleZk bytecode size", address(oracle).code.length);
    }

    function test_guardSetters_gas() public {
        gate.setGuard(CCY, guard);
        vm.snapshotGasLastCall("OracleGate.setGuard");
        gate.setBandBps(CCY, 1_500);
        vm.snapshotGasLastCall("OracleGate.setBandBps");
        gate.setMoveBudgetBps(CCY, 3_000);
        vm.snapshotGasLastCall("OracleGate.setMoveBudgetBps");
        gate.setTauO(CCY, 12 hours);
        vm.snapshotGasLastCall("OracleGate.setTauO");
        gate.setTauM(CCY, 2 days);
        vm.snapshotGasLastCall("OracleGate.setTauM");
        gate.setTauStale(CCY, 4 days);
        vm.snapshotGasLastCall("OracleGate.setTauStale");
    }

    function test_views_gas() public {
        gate.rate(CCY);
        vm.snapshotGasLastCall("OracleGate.rate");
        gate.isStale(CCY);
        vm.snapshotGasLastCall("OracleGate.isStale");
        gate.isBound(CCY);
        vm.snapshotGasLastCall("OracleGate.isBound");
        oracle.latestPrint(CCY);
        vm.snapshotGasLastCall("OracleZk.latestPrint");
        oracle.proofRequests(CCY);
        vm.snapshotGasLastCall("OracleZk.proofRequests");
    }

    function test_latestPrint_storedPrint_gas() public {
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(at(10_500)), uint32(block.timestamp))));
        oracle.latestPrint(CCY);
        vm.snapshotGasLastCall("OracleZk.latestPrintStored");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            Poke                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_rate_genesisAndStaleness() public {
        assertEq(gate.rate(CCY), genesisRate);
        assertFalse(gate.isStale(CCY));
        vm.warp(block.timestamp + guard.tauStale);
        assertFalse(gate.isStale(CCY));
        vm.warp(block.timestamp + 1);
        assertTrue(gate.isStale(CCY));
        assertEq(gate.rate(CCY), genesisRate);
    }

    function test_rate_unregisteredReadsZeroAndStale() public view {
        assertEq(gate.rate(keccak256("NGN")), 0);
        assertTrue(gate.isStale(keccak256("NGN")));
    }

    function test_poke_revertsForAnUnregisteredCurrency() public {
        bytes32 id = keccak256("NGN");
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__CurrencyNotRegistered.selector, id));
        gate.poke(id);
    }

    function test_poke_acceptsBoundPrintAndRefreshesClock() public {
        uint64 timestamp = uint64(vm.getBlockTimestamp());
        assertTrue(publishLive(CCY, at(11_000), timestamp));
        assertEq(gate.rate(CCY), at(11_000));
        assertEq(_state().moveAccumBps, 1_000);
        assertEq(_state().acceptedAt, timestamp + delay, "the clock starts when the print goes live");
        vm.warp(uint256(timestamp) + delay + guard.tauStale + 1);
        assertTrue(gate.isStale(CCY));
        uint64 refreshAt = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(11_000), refreshAt), "an unchanged print goes live at once");
        assertFalse(gate.isStale(CCY));
        assertEq(_state().acceptedAt, refreshAt);
    }

    function test_poke_returnsTheAcceptedRateAndWindowTotal() public {
        uint64 timestamp = uint64(vm.getBlockTimestamp());
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintAccepted(CCY, at(10_500), timestamp, 500, timestamp + delay);
        assertTrue(publish(CCY, at(10_500), timestamp));
        (bool accepted, uint256 newRate, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted);
        assertEq(newRate, 0);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.ALREADY_ACCEPTED));
    }

    function test_poke_rejectsOutOfBandAndHoldsLast() public {
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.DEVIATION, at(11_100));
        assertFalse(publish(CCY, at(11_100), uint64(block.timestamp)));
        assertEq(gate.rate(CCY), genesisRate);
        assertEq(_state().moveAccumBps, 0);
    }

    function test_poke_rejectsWalkBeyondBudgetWithoutMutatingWindow() public {
        uint64 start = uint64(vm.getBlockTimestamp());
        assertTrue(publishLive(CCY, at(11_000), start));
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        uint64 oldWindow = _state().windowEnd;
        vm.warp(uint256(oldWindow) + 1);
        // A rejected print must not reset the accumulator, even after rollover.
        assertFalse(publish(CCY, at(14_000), oldWindow + 1));
        assertEq(_state().windowEnd, oldWindow);
        assertEq(_state().moveAccumBps, 2_000);
        vm.warp(uint256(oldWindow) + 2);
        assertTrue(publish(CCY, at(13_310), oldWindow + 2));
        assertEq(_state().moveAccumBps, 1_000);
        assertGt(_state().windowEnd, oldWindow);
    }

    function test_poke_rejectsBudgetInsideWindow() public {
        uint64 start = uint64(vm.getBlockTimestamp());
        assertTrue(publishLive(CCY, at(11_000), start));
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        uint64 third = uint64(vm.getBlockTimestamp()) + 1;
        vm.warp(third);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, at(13_310));
        assertFalse(publish(CCY, at(13_310), third));
        assertEq(gate.rate(CCY), at(12_100));
        assertEq(_state().moveAccumBps, 2_000);
    }

    function test_poke_refreshesAnUnchangedPrintAfterBudgetRetune() public {
        uint64 start = uint64(vm.getBlockTimestamp());
        assertTrue(publishLive(CCY, at(11_000), start));
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        uint64 end = _state().windowEnd;
        gate.setMoveBudgetBps(CCY, 1_500);
        assertEq(_state().moveAccumBps, 2_000);

        uint64 refreshAt = uint64(vm.getBlockTimestamp()) + 1;
        vm.warp(refreshAt);
        assertTrue(publish(CCY, at(12_100), refreshAt), "unchanged print should refresh");
        DataTypes.OracleGateState memory refreshed = _state();
        assertEq(refreshed.acceptedAt, refreshAt, "an unchanged print is live at once");
        assertEq(refreshed.acceptedPublishedAt, refreshAt);
        assertEq(refreshed.pendingRate, 0, "nothing waits");
        assertEq(refreshed.moveAccumBps, 2_000);
        assertEq(refreshed.windowEnd, end);

        vm.warp(refreshAt + 1);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, at(12_101));
        assertFalse(publish(CCY, at(12_101), refreshAt + 1));
        assertEq(_state().acceptedAt, refreshed.acceptedAt);
        assertEq(_state().moveAccumBps, refreshed.moveAccumBps);

        vm.warp(end);
        assertTrue(publish(CCY, at(12_100), end));
        assertEq(_state().moveAccumBps, 0);
        assertEq(_state().windowEnd, end + guard.tauM);
    }

    function test_poke_rejectsMissingAndExpiredPrints() public {
        uint64 start = uint64(block.timestamp);
        (,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));
        vm.warp(uint256(start) + 2 * guard.tauO + 2);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.STALE_PUBLICATION, genesisRate);
        assertFalse(publish(CCY, genesisRate, start + guard.tauO));
        assertEq(gate.rate(CCY), genesisRate);
    }

    /// @dev The band-walk: a real cliff beyond `b` is rejected, the Curator widens `b`, and anyone
    /// re-judges the same proven print without a new proof. It then waits its delay like any print.
    function test_poke_reJudgesARejectedPrintAfterRetune() public {
        assertFalse(publish(CCY, at(11_500), uint64(vm.getBlockTimestamp())));
        gate.setBandBps(CCY, 2_000);
        vm.prank(address(0xBEEF));
        (bool accepted,,) = gate.poke(CCY);
        assertTrue(accepted);
        assertEq(gate.rate(CCY), genesisRate);
        activate(CCY);
        assertEq(gate.rate(CCY), at(11_500));
        assertEq(_state().moveAccumBps, 1_500);
    }

    /// @dev One gate, many currencies: a move in one leaves every other currency's state alone.
    function test_poke_keepsCurrenciesIsolated() public {
        bytes32 other = keccak256("NGN");
        gate.registerCurrency(other, 1_491e18, guard);
        assertTrue(publish(CCY, at(11_000), uint64(block.timestamp)));
        DataTypes.OracleGateState memory untouched = gate.currencyState(other);
        assertEq(untouched.acceptedRate, 1_491e18);
        assertEq(untouched.moveAccumBps, 0);
        assertEq(untouched.acceptedPublishedAt, 0);
        (, uint64 otherPrint) = oracle.latestPrint(other);
        assertEq(otherPrint, 0);
    }

    function test_fuzz_poke_admitsInBandMove(uint256 offered) public {
        offered = bound(offered, at(9_000), at(11_000));
        assertTrue(publish(CCY, offered, uint64(vm.getBlockTimestamp())));
        assertEq(gate.rate(CCY), offered == genesisRate ? offered : genesisRate, "a move waits its delay");
        vm.warp(vm.getBlockTimestamp() + delay);
        assertEq(gate.rate(CCY), offered);
    }

    function test_fuzz_poke_freshBudgetCoversTheBand(uint256 bandSeed, uint256 budgetSeed, uint256 rateSeed, bool rises)
        public
    {
        DataTypes.OracleGuardParams memory limits = guard;
        limits.bandBps = uint64(bound(bandSeed, gate.BAND_BPS_MIN(), gate.BAND_BPS_MAX()));
        limits.moveBudgetBps =
            uint64(bound(budgetSeed, Math.max(limits.bandBps, gate.MOVE_BPS_MIN()), gate.MOVE_BPS_MAX()));
        // Held far enough inside the admitted rates that the widest band edge is admitted too
        uint256 anchorRate = bound(rateSeed, 2e18, 7_999e18);
        bytes32 id = keccak256("BAND");
        gate.registerCurrency(id, anchorRate, limits);

        uint256 deviation = Math.mulDiv(anchorRate, limits.bandBps, 10_000);
        uint256 edgeRate = rises ? anchorRate + deviation : anchorRate - deviation;
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (id)),
            abi.encode(edgeRate, uint64(vm.getBlockTimestamp()))
        );
        (bool accepted, uint256 observedRate,) = gate.poke(id);
        assertTrue(accepted, "the band's edge fits in a fresh window");
        assertEq(observedRate, edgeRate);
        assertEq(gate.currencyState(id).moveAccumBps, Math.ceilDiv(deviation * 10_000, anchorRate));
    }

    /// @dev A print at or past either bound is refused with OUT_OF_RANGE even when the band and the budget
    /// admit it. It is never pending and never live, the live rate does not move, and the live rate then
    /// goes stale like any rate with no accepted print
    function test_poke_refusesAPrintOutsideTheAdmittedRange() public {
        uint256 floor = RATE_FLOOR_WAD;
        uint256 ceiling = RATE_CEILING_WAD;
        DataTypes.OracleGuardParams memory limits = guard;
        limits.bandBps = gate.BAND_BPS_MAX();
        limits.moveBudgetBps = gate.MOVE_BPS_MAX();
        bytes32 hiId = keccak256("EDGE_HI");
        bytes32 loId = keccak256("EDGE_LO");
        gate.registerCurrency(hiId, ceiling - 1, limits);
        gate.registerCurrency(loId, floor + 1, limits);
        uint256[2] memory offered = [ceiling, floor];
        bytes32[2] memory ids = [hiId, loId];
        for (uint256 i = 0; i < 2; i++) {
            vm.mockCall(
                address(oracle),
                abi.encodeCall(IOracleZk.latestPrint, (ids[i])),
                abi.encode(offered[i], uint64(vm.getBlockTimestamp()))
            );
            vm.expectEmit(true, false, false, true, address(gate));
            emit IOracleGate.PrintRejected(ids[i], DataTypes.RejectReason(OUT_OF_RANGE_REASON), offered[i]);
            (bool accepted, uint256 newRate, DataTypes.RejectReason reason) = gate.poke(ids[i]);
            assertFalse(accepted, "an out-of-range print is refused");
            assertEq(newRate, 0);
            assertEq(uint256(reason), OUT_OF_RANGE_REASON);
            assertFalse(gate.isPending(ids[i]), "and never pending");
            assertEq(gate.currencyState(ids[i]).pendingRate, 0);
        }
        vm.warp(vm.getBlockTimestamp() + delay + 1);
        assertEq(gate.rate(hiId), ceiling - 1, "the live rate did not move");
        assertEq(gate.rate(loId), floor + 1, "the live rate did not move");
        vm.warp(vm.getBlockTimestamp() + limits.tauStale);
        assertTrue(gate.isStale(hiId), "the live rate ages like any rate with no accepted print");
    }

    /// @dev The two rates just inside the bounds are judged by the band like any print
    function test_poke_admitsAPrintOneWeiInsideEitherBound() public {
        uint256 floor = RATE_FLOOR_WAD;
        uint256 ceiling = RATE_CEILING_WAD;
        DataTypes.OracleGuardParams memory limits = guard;
        limits.bandBps = gate.BAND_BPS_MAX();
        limits.moveBudgetBps = gate.MOVE_BPS_MAX();
        bytes32 hiId = keccak256("EDGE_HI");
        bytes32 loId = keccak256("EDGE_LO");
        gate.registerCurrency(hiId, ceiling - 1_000, limits);
        gate.registerCurrency(loId, floor + 1_000, limits);
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (hiId)),
            abi.encode(ceiling - 1, uint64(vm.getBlockTimestamp()))
        );
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (loId)),
            abi.encode(floor + 1, uint64(vm.getBlockTimestamp()))
        );
        (bool hiOk, uint256 hiRate,) = gate.poke(hiId);
        (bool loOk, uint256 loRate,) = gate.poke(loId);
        assertTrue(hiOk && loOk, "a print inside the bounds is judged by the band");
        assertEq(hiRate, ceiling - 1);
        assertEq(loRate, floor + 1);
    }

    /// @dev Whatever the print, the gate serves it only when it lies inside the admitted rates
    function test_fuzz_poke_neverServesAPrintOutsideTheAdmittedRange(uint256 printSeed, bool high) public {
        uint256 floor = RATE_FLOOR_WAD;
        uint256 ceiling = RATE_CEILING_WAD;
        DataTypes.OracleGuardParams memory limits = guard;
        limits.bandBps = gate.BAND_BPS_MAX();
        limits.moveBudgetBps = gate.MOVE_BPS_MAX();
        bytes32 id = keccak256("FUZZ");
        uint256 anchorRate = high ? ceiling - 1 : floor + 1;
        gate.registerCurrency(id, anchorRate, limits);
        uint256 printRate = high ? bound(printSeed, ceiling - 1, type(uint256).max) : bound(printSeed, 1, floor + 1);
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (id)),
            abi.encode(printRate, uint64(vm.getBlockTimestamp()))
        );
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(id);
        if (printRate <= floor || printRate >= ceiling) {
            assertFalse(accepted);
            assertEq(uint256(reason), OUT_OF_RANGE_REASON);
        }
        vm.warp(vm.getBlockTimestamp() + delay);
        uint256 served = gate.rate(id);
        assertTrue(served > floor && served < ceiling, "the served rate is always inside the admitted range");
    }

    /// @dev The Curator's reset adopts only a print inside the admitted rates, even when its own range
    /// would cover it. The floor, the ceiling and a rate above uint128 revert; one wei inside each adopts
    function test_resetAnchor_refusesAPrintOutsideTheAdmittedRange() public {
        uint256 floor = RATE_FLOOR_WAD;
        uint256 ceiling = RATE_CEILING_WAD;
        bytes32 id = keccak256("RESET");
        gate.registerCurrency(id, 5_000e18, guard);
        uint256[3] memory refused = [ceiling, uint256(type(uint128).max) + 1, floor];
        for (uint256 i = 0; i < refused.length; i++) {
            if (i == 2) {
                // The floor side is judged from a low live rate.
                id = keccak256("RESET_LOW");
                gate.registerCurrency(id, 2e18, guard);
            }
            vm.mockCall(
                address(oracle),
                abi.encodeCall(IOracleZk.latestPrint, (id)),
                abi.encode(refused[i], uint64(vm.getBlockTimestamp()))
            );
            gate.approveAnchorReset(id, 0, type(uint256).max);
            vm.expectRevert(abi.encodeWithSelector(RESET_OUTSIDE_SELECTOR, refused[i]));
            gate.resetAnchor(id, 0, type(uint256).max);
        }
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (id)),
            abi.encode(floor + 1, uint64(vm.getBlockTimestamp()))
        );
        gate.resetAnchor(id, 0, type(uint256).max);
        assertEq(gate.currencyState(id).pendingRate, floor + 1, "one wei above the floor is adopted");
        bytes32 hiId = keccak256("RESET_HIGH");
        gate.registerCurrency(hiId, 5_000e18, guard);
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (hiId)),
            abi.encode(ceiling - 1, uint64(vm.getBlockTimestamp()))
        );
        approveAndReset(hiId, 0, type(uint256).max);
        assertEq(gate.currencyState(hiId).pendingRate, ceiling - 1, "one wei below the ceiling is adopted");
    }

    /// @dev A print outside the admitted rates that arrives while a reset is pending is refused with
    /// OUT_OF_RANGE, not PENDING_RESET. After the reset goes live the same stored print is refused again,
    /// so it never becomes pending or live
    function test_poke_namesTheRangeNotThePendingResetForAnOutOfRangePrint() public {
        bytes32 id = keccak256("RANGE_DURING_RESET");
        gate.registerCurrency(id, 2e18, guard);
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (id)),
            abi.encode(3e18, uint64(vm.getBlockTimestamp()))
        );
        approveAndReset(id, 0, type(uint256).max);
        assertTrue(gate.isPending(id), "a reset is pending");
        vm.warp(vm.getBlockTimestamp() + 10);
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (id)),
            abi.encode(RATE_FLOOR_WAD - 1, uint64(vm.getBlockTimestamp()))
        );
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(id);
        assertFalse(accepted);
        assertEq(uint256(reason), OUT_OF_RANGE_REASON, "the range is named first");
        vm.warp(vm.getBlockTimestamp() + delay + 1);
        (accepted,, reason) = gate.poke(id);
        assertFalse(accepted);
        assertEq(uint256(reason), OUT_OF_RANGE_REASON, "and again once the reset is live");
        assertEq(gate.rate(id), 3e18, "the reset is live, the out-of-range print never is");
        assertEq(gate.currencyState(id).pendingRate, 0);
    }

    function test_poke_gas() public {
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(at(11_500)), uint32(block.timestamp))));
        gate.setBandBps(CCY, 2_000);
        gate.poke(CCY);
        vm.snapshotGasLastCall("OracleGate.poke");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Activation                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_poke_holdsAnAcceptedPrintPendingUntilTheDeadline() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_500), t));
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, at(10_500));
        assertEq(state.pendingDeadline, t + delay);
        assertEq(state.pendingPublishedAt, t);
        assertEq(state.pendingChargeBps, 500);
        assertEq(state.pendingChargeWindowEnd, state.windowEnd);
        assertEq(state.moveAccumBps, 500, "the pending print is charged when it is accepted");
        assertEq(state.acceptedRate, genesisRate);
        assertTrue(gate.isPending(CCY));
        assertEq(gate.lastAcceptedPublishedAt(CCY), t);

        vm.warp(t + delay - 1);
        assertEq(gate.rate(CCY), genesisRate, "one second before the deadline the live rate is served");
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(10_500), "at the deadline the pending print is served");
        assertTrue(gate.isPending(CCY), "and it counts as pending until a poke commits it");
        assertEq(_state().acceptedRate, genesisRate, "storage still holds the old live rate");

        // A late poke commits the print as live from its deadline, not from the poke.
        vm.warp(t + delay + 5 hours);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintActivated(CCY, at(10_500), t);
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted, "no newer print was published");
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.ALREADY_ACCEPTED));
        state = _state();
        assertEq(state.acceptedRate, at(10_500));
        assertEq(state.acceptedAt, t + delay);
        assertEq(state.acceptedPublishedAt, t);
        assertEq(state.pendingRate, 0);
        assertEq(state.pendingDeadline, 0);
        assertEq(state.pendingPublishedAt, 0);
        assertEq(state.pendingChargeWindowEnd, 0);
        assertEq(state.pendingChargeBps, 0);
        assertEq(state.moveAccumBps, 500, "the charge stays spent");
        assertFalse(gate.isPending(CCY));
    }

    /// @dev A trade inside the publisher's own transaction sees only the live rate, whichever genuine
    /// proofs it publishes and in whatever order. The newer proof replaces the older one, and the older
    /// one can never be published again.
    function test_publishRate_aPublisherCannotPriceItsOwnTransactionAtAnOlderPrint() public {
        uint32 t0 = uint32(vm.getBlockTimestamp());
        vm.warp(t0 + 10);
        bytes memory older = abi.encode(proofFor(rateText(at(11_000)), t0 + 1));
        bytes memory newer = abi.encode(proofFor(rateText(genesisRate + 1), t0 + 5));
        SelectivePublisherProbe probe = new SelectivePublisherProbe();
        (uint256 afterOlder, uint256 afterNewer) = probe.publishTwiceAndRead(oracle, gate, CCY, older, newer);
        assertEq(afterOlder, genesisRate, "the older print does not price the transaction");
        assertEq(afterNewer, genesisRate, "nor does the newer one");
        assertEq(_state().pendingRate, genesisRate + 1, "the newer print replaced the older one");
        assertEq(_state().pendingDeadline, t0 + 10 + delay);
        assertEq(_state().moveAccumBps, 1, "only the newer print's move is charged");

        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t0 + 1, t0 + 5));
        oracle.publishRate(CCY, older);
        vm.warp(t0 + 10 + delay);
        assertEq(gate.rate(CCY), genesisRate + 1);
    }

    function test_poke_aReplacementKeepsTheFirstDeadlineAndTakesBackTheReplacedCharge() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_900), t));
        assertEq(_state().moveAccumBps, 900);

        uint64 t2 = t + 30 minutes;
        vm.warp(t2);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintAccepted(CCY, at(9_700), t2, 300, t + delay);
        assertTrue(publish(CCY, at(9_700), t2), "a reversal in band of the live rate replaces the print");
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, at(9_700));
        assertEq(state.pendingPublishedAt, t2);
        assertEq(state.pendingDeadline, t + delay, "the first deadline is kept");
        assertEq(state.pendingChargeBps, 300, "the whole move from the live rate is charged");
        assertEq(state.moveAccumBps, 300, "the replaced charge was taken back first");

        vm.warp(t + delay - 1);
        assertEq(gate.rate(CCY), genesisRate);
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(9_700), "the replacement goes live at the first deadline");
    }

    /// @dev A replacement one wei from the live rate is still a move: it is charged one bps, rounded
    /// up, and the total falls from the replaced print's charge to that one bps.
    function test_poke_aReplacementBackTowardsTheLiveRateLowersTheTotal() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(11_000), t));
        assertEq(_state().moveAccumBps, 1_000);
        vm.warp(t + 1);
        assertTrue(publish(CCY, genesisRate + 1, t + 1));
        assertEq(_state().pendingChargeBps, 1);
        assertEq(_state().moveAccumBps, 1);
        assertEq(_state().pendingDeadline, t + delay);
    }

    function test_poke_aReplacementAcrossAWindowRolloverKeepsTheFirstDeadline() public {
        uint64 end = _state().windowEnd;
        uint64 t = end - 30 minutes;
        vm.warp(t);
        assertTrue(publish(CCY, at(10_500), t));
        assertEq(_state().moveAccumBps, 500, "charged to the window that ends at end");

        uint64 t2 = end + 10 minutes;
        vm.warp(t2);
        assertTrue(publish(CCY, at(10_800), t2));
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.windowEnd, end + guard.tauM, "the window rolled");
        assertEq(state.moveAccumBps, 800, "the ended window gives nothing back and the new one pays the move");
        assertEq(state.pendingChargeWindowEnd, end + guard.tauM);
        assertEq(state.pendingDeadline, t + delay, "the first deadline is kept across the rollover");

        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(10_800));
    }

    /// @dev A retune after the charged window ended rolls the window, so the current window does not hold
    /// the pending print's charge. A replacement, and a rebind, then take nothing back from it.
    function test_poke_aReplacementAfterARetuneRolledTheWindowTakesNothingBack() public {
        uint64 end = _state().windowEnd;
        uint64 t = end - 10 minutes;
        vm.warp(t);
        assertTrue(publish(CCY, at(10_500), t));
        vm.warp(end + 5 minutes);
        gate.setGuard(CCY, guard);
        assertEq(_state().windowEnd, end + guard.tauM, "the retune rolled the ended window");
        assertEq(_state().moveAccumBps, 0);
        assertEq(_state().pendingChargeWindowEnd, end, "the charge sits in the ended window");
        uint256 snapshot = vm.snapshotState();

        assertTrue(publish(CCY, at(10_800), end + 5 minutes));
        assertEq(_state().moveAccumBps, 800, "nothing is taken back from the new window");
        assertEq(_state().pendingDeadline, t + delay);

        vm.revertToState(snapshot);
        _bindNewSource();
        assertEq(_state().pendingRate, 0);
        assertEq(_state().moveAccumBps, 0, "a rebind takes nothing back either");
    }

    /// @dev A newer reading more than one band from the live rate does not replace the pending print.
    /// The pending print goes live first, and the newer reading goes live one delay later.
    function test_poke_aMoveBeyondTheLiveBandWaitsASecondDelay() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_900), t));
        vm.warp(t + 10 minutes);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.DEVIATION, at(11_200));
        assertFalse(publish(CCY, at(11_200), t + 10 minutes), "12% from the live rate is out of band");
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, at(10_900), "a refused print leaves the pending print in place");
        assertEq(state.pendingDeadline, t + delay);
        assertEq(state.moveAccumBps, 900);

        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(10_900), "the pending print goes live first");
        (bool accepted,,) = gate.poke(CCY);
        assertTrue(accepted, "the poke commits it and judges the stored newer print against it");
        state = _state();
        assertEq(state.acceptedRate, at(10_900));
        assertEq(state.pendingRate, at(11_200));
        assertEq(state.pendingDeadline, t + 2 * delay, "the newer print waits its own delay");
        uint256 step = Math.mulDiv(at(11_200) - at(10_900), 10_000, at(10_900), Math.Rounding.Ceil);
        assertEq(state.pendingChargeBps, step);
        assertEq(state.moveAccumBps, 900 + step);

        vm.warp(t + 2 * delay - 1);
        assertEq(gate.rate(CCY), at(10_900));
        vm.warp(t + 2 * delay);
        assertEq(gate.rate(CCY), at(11_200));
    }

    function test_poke_aReplacementOverTheBudgetLeavesThePendingPrint() public {
        assertTrue(publishLive(CCY, at(11_000), uint64(vm.getBlockTimestamp())));
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        assertEq(_state().moveAccumBps, 2_000);
        uint256 live = gate.rate(CCY);
        uint256 pending = live * 10_450 / 10_000;
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, pending, t));
        assertEq(_state().moveAccumBps, 2_450);

        uint256 newer = live * 10_600 / 10_000;
        vm.warp(t + 10 minutes);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, newer);
        assertFalse(publish(CCY, newer, t + 10 minutes), "2,000 + 600 bps passes the 2,500 bps budget");
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, pending);
        assertEq(state.pendingChargeBps, 450);
        assertEq(state.moveAccumBps, 2_450, "the refused replacement takes nothing back");
        assertEq(state.pendingDeadline, t + delay);
    }

    function test_poke_anUnchangedPrintSupersedesThePendingPrint() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_500), t));
        uint64 t2 = t + 10 minutes;
        vm.warp(t2);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintAccepted(CCY, genesisRate, t2, 0, t2);
        assertTrue(publish(CCY, genesisRate, t2));
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, 0, "the pending print is gone");
        assertEq(state.acceptedAt, t2, "the unchanged print is live at once");
        assertEq(state.acceptedPublishedAt, t2);
        assertEq(state.moveAccumBps, 0, "the superseded charge was taken back");
        assertFalse(gate.isPending(CCY));

        vm.warp(t + delay);
        assertEq(gate.rate(CCY), genesisRate, "the superseded print never goes live");
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t, t2));
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(at(10_500)), uint32(t))));
    }

    /// @dev A pending print does not refresh the live rate's freshness. Its own age counts from its
    /// deadline, when it went live.
    /// @dev The bank stops publishing and the feeder keeps proving its last record: each proof is fresh by claim
    /// time and carries the one old date. Daily proofs renew the live rate until that date is older than the
    /// limit, then every proof is refused and the stale fallback starts tauStale after the last renewal.
    function test_stalledSource_doesNotRenewStaleness() public {
        uint256 limit = SOURCE_AGE_LIMIT;
        uint256 start = vm.getBlockTimestamp();
        uint256 observed = start / 1 days * 1 days;
        string memory date = DateText.format(observed);
        uint256 lastRenewed = start;
        for (uint256 day = 1; day <= 11; day++) {
            vm.warp(start + day * 1 days);
            bytes memory proof = abi.encode(proofForDate(rateText(genesisRate), date, uint32(vm.getBlockTimestamp())));
            if (vm.getBlockTimestamp() - observed > limit) {
                vm.expectPartialRevert(SOURCE_TOO_OLD);
                oracle.publishRate(CCY, proof);
            } else {
                oracle.publishRate(CCY, proof);
                lastRenewed = vm.getBlockTimestamp();
            }
            assertEq(_state().acceptedAt, lastRenewed, "only a proof inside the limit renews the live rate");
            assertEq(gate.isStale(CCY), vm.getBlockTimestamp() - lastRenewed > guard.tauStale);
        }
        assertEq(lastRenewed, start + 7 days, "the last renewal");
        assertTrue(gate.isStale(CCY), "the stale fallback starts");
        // A proof of a new record renews it at once.
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(genesisRate), uint32(vm.getBlockTimestamp()))));
        assertFalse(gate.isStale(CCY));
    }

    /// @dev A holiday gap of the bank's kind: its last record stands for five days, and the feeder's proofs carry
    /// that record's date throughout. The currency stays fresh, and the next record renews it as usual.
    function test_holidayGap_keepsTheCurrencyFresh() public {
        uint256 start = vm.getBlockTimestamp();
        string memory date = DateText.format(start);
        for (uint256 day = 1; day <= 5; day++) {
            vm.warp(start + day * 1 days);
            oracle.publishRate(
                CCY, abi.encode(proofForDate(rateText(genesisRate), date, uint32(vm.getBlockTimestamp())))
            );
            assertEq(_state().acceptedAt, vm.getBlockTimestamp(), "each proof renews the live rate");
            assertFalse(gate.isStale(CCY));
        }
        vm.warp(start + 5 days + 12 hours);
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(at(10_200)), uint32(vm.getBlockTimestamp()))));
        assertEq(_state().pendingRate, at(10_200), "the new record is judged as any print");
    }

    function test_isStale_countsFromWhenTheRateWentLive() public {
        uint64 registeredAt = _state().acceptedAt;
        uint64 t = registeredAt + guard.tauStale - 10 minutes;
        vm.warp(t);
        assertTrue(publish(CCY, at(10_500), t));
        vm.warp(registeredAt + guard.tauStale + 1);
        assertTrue(gate.isStale(CCY), "a pending print does not refresh the live rate");
        assertEq(gate.rate(CCY), genesisRate);
        vm.warp(t + delay);
        assertFalse(gate.isStale(CCY), "the print is fresh once it is live");
        vm.warp(t + delay + guard.tauStale);
        assertFalse(gate.isStale(CCY));
        vm.warp(t + delay + guard.tauStale + 1);
        assertTrue(gate.isStale(CCY), "its age counts from its deadline");
    }

    function test_setGuard_keepsAPendingPrintAsItWasJudged() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_900), t));
        gate.setBandBps(CCY, 500);
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(10_900), "a retune does not re-judge the pending print");
    }

    /// @dev Prints reach the gate in any order and at any age, including older than one it accepted.
    /// The gate accepts only prints newer than the newest it accepted, and the rate it serves never
    /// moves back in publication time.
    function test_fuzz_poke_theLiveRateNeverStepsBackInPublicationTime(uint256 seed) public {
        uint64 served = _servedPublishedAt();
        uint64 newest = gate.lastAcceptedPublishedAt(CCY);
        for (uint256 i = 0; i < 24; i++) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            vm.warp(vm.getBlockTimestamp() + r % (2 * delay));
            uint64 publishedAt = uint64(vm.getBlockTimestamp() - (r >> 64) % (3 * delay));
            uint256 liveRate = gate.rate(CCY);
            uint256 printRate = (r >> 128) % 8 == 0 ? liveRate : liveRate * (8_800 + (r >> 136) % 2_401) / 10_000;
            vm.mockCall(
                address(oracle), abi.encodeCall(IOracleZk.latestPrint, (CCY)), abi.encode(printRate, publishedAt)
            );
            (bool accepted,,) = gate.poke(CCY);
            if (accepted) {
                assertGt(publishedAt, newest, "only a newer print is accepted");
                newest = publishedAt;
            }
            assertEq(gate.lastAcceptedPublishedAt(CCY), newest);
            uint64 nowServed = _servedPublishedAt();
            assertGe(nowServed, served, "the served rate never steps back");
            assertLe(nowServed, newest);
            served = nowServed;
        }
    }

    /// @dev The age limit is read when the gate accepts a print, and the print then waits the activation delay.
    /// A print at exactly the oldest accepted age goes live that much later than its signed time, and a print one
    /// second older is refused
    function test_poke_aPrintAtTheOldestAcceptedAgeGoesLiveTauOPlusTheDelayAfterItsSignedTime() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        uint64 latest = t + guard.tauO + delay;
        uint256 snap = vm.snapshotState();
        vm.warp(t + guard.tauO + 1);
        assertFalse(publish(CCY, at(10_500), t), "one second past tauO is refused");
        assertFalse(gate.isPending(CCY));
        vm.revertToState(snap);

        vm.warp(t + guard.tauO);
        assertTrue(publish(CCY, at(10_500), t), "exactly tauO is accepted");
        vm.warp(latest - 1);
        assertEq(gate.rate(CCY), genesisRate);
        vm.warp(latest);
        assertEq(gate.rate(CCY), at(10_500));
        gate.poke(CCY);
        assertEq(_state().acceptedAt - _state().acceptedPublishedAt, guard.tauO + delay);
    }

    /// @dev Over any legal guard, any accepted age, and a print that waits, moves nothing or replaces a waiting one,
    /// the print goes live no later than tauO plus the activation delay after its signed time, at the tauO in force
    /// when it was accepted
    function test_fuzz_poke_aPrintGoesLiveAtMostTauOPlusTheDelayAfterItsSignedTime(
        uint256 guardSeed,
        uint256 ageSeed,
        uint256 stepSeed,
        uint256 gapSeed,
        bool replaced
    ) public {
        DataTypes.OracleGuardParams memory limits = _fuzzGuard(guardSeed);
        gate.setGuard(CCY, limits);
        // 0 to 25 bps, inside the narrowest band and budget; 0 is an unchanged print, which goes live at once
        uint256 step = bound(stepSeed, 0, 25);
        uint64 publishedAt = uint64(vm.getBlockTimestamp());
        uint256 age = bound(ageSeed, 0, limits.tauO);
        vm.warp(publishedAt + age);
        assertTrue(publish(CCY, at(10_000 + step), publishedAt), "an age up to tauO is accepted");

        if (replaced && step != 0) {
            // A newer print before the deadline takes its place and keeps the first deadline
            uint256 gap = bound(gapSeed, 1, delay - 1);
            vm.warp(vm.getBlockTimestamp() + gap);
            // Signed after the first print was accepted, so it is newer than it
            publishedAt = uint64(vm.getBlockTimestamp() - bound(uint256(keccak256(abi.encode(gapSeed))), 0, gap - 1));
            step += 1;
            assertTrue(publish(CCY, at(10_000 + step), publishedAt), "the replacement is accepted");
        }

        uint64 liveAt = step == 0 ? _state().acceptedAt : _state().pendingDeadline;
        assertLe(liveAt, publishedAt + limits.tauO + delay, "live at most tauO + delay after its signed time");
        if (step != 0) {
            vm.warp(liveAt - 1);
            assertEq(gate.rate(CCY), genesisRate, "not before the deadline");
        }
        vm.warp(liveAt);
        assertEq(gate.rate(CCY), at(10_000 + step), "served from the deadline");
    }

    /// @dev A reset takes a print up to tauO old and then waits the same delay, so it can go live as late after its
    /// signed time as an ordinary print, and no later
    function test_fuzz_resetAnchor_aResetGoesLiveAtMostTauOPlusTheDelayAfterItsSignedTime(uint256 ageSeed) public {
        uint64 publishedAt = _storeAStep(at(13_000));
        uint256 age = bound(ageSeed, 0, guard.tauO);
        vm.warp(publishedAt + age);
        approveAndReset(CCY, at(13_000), at(13_000));
        uint64 liveAt = _state().pendingDeadline;
        assertEq(liveAt, publishedAt + age + delay);
        assertLe(liveAt, publishedAt + guard.tauO + delay);
        vm.warp(liveAt - 1);
        assertEq(gate.rate(CCY), genesisRate);
        vm.warp(liveAt);
        assertEq(gate.rate(CCY), at(13_000));
    }

    /// @dev The window's budget is charged when the print is accepted, while the gate still serves the old rate.
    /// Going live charges nothing more, and the charge never passes the budget
    function test_fuzz_poke_theMoveBudgetIsChargedBeforeThePrintIsLive(uint256 stepSeed, bool rises) public {
        // Short of the band edge, so the rounded deviation of a fall stays inside the band
        uint256 step = bound(stepSeed, 1, guard.bandBps - 1);
        uint256 printRate = at(rises ? 10_000 + step : 10_000 - step);
        uint256 deviation = rises ? printRate - genesisRate : genesisRate - printRate;
        uint256 charge = Math.mulDiv(deviation, 10_000, genesisRate, Math.Rounding.Ceil);
        uint64 t = uint64(vm.getBlockTimestamp());

        assertTrue(publish(CCY, printRate, t));
        assertEq(_state().moveAccumBps, charge, "charged at acceptance");
        assertLe(charge, guard.moveBudgetBps);
        assertEq(gate.rate(CCY), genesisRate, "while the old rate is still served");
        assertEq(_state().acceptedPublishedAt, 0, "and no published print has been live yet");

        vm.warp(t + delay - 1);
        assertEq(gate.rate(CCY), genesisRate);
        assertEq(_state().moveAccumBps, charge);
        vm.warp(t + delay);
        gate.poke(CCY);
        assertEq(gate.rate(CCY), printRate);
        assertEq(_state().moveAccumBps, charge, "going live charges nothing more");
    }

    /// @dev A reset charges the window's whole budget when it is accepted, while the old rate is still served
    function test_resetAnchor_chargesTheWholeBudgetBeforeTheResetIsLive() public {
        uint64 publishedAt = _storeAStep(at(13_000));
        assertEq(_state().moveAccumBps, 0, "a refused print charges nothing");
        approveAndReset(CCY, at(13_000), at(13_000));
        assertEq(_state().moveAccumBps, guard.moveBudgetBps);
        vm.warp(publishedAt + delay - 1);
        assertEq(gate.rate(CCY), genesisRate);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Rebinding the source                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The old source spends 2,000 bps, then a third 10% print is stored and refused on the budget
    /// shortly before the window ends. Returns the live rate, when it went live, and the window end.
    function _storeARetiredPrint() internal returns (uint256 accepted, uint64 liveAt, uint32 retiredAt, uint64 end) {
        end = _state().windowEnd;
        uint64 t0 = uint64(vm.getBlockTimestamp());
        vm.warp(t0 + 20);
        assertTrue(publishLive(CCY, at(11_000), t0 + 10), "first print accepted");
        assertTrue(publishLive(CCY, gate.rate(CCY) * 11_000 / 10_000, uint64(vm.getBlockTimestamp())));
        accepted = gate.rate(CCY);
        liveAt = _state().acceptedAt;
        assertEq(_state().moveAccumBps, 2_000, "2,000 bps spent");
        retiredAt = uint32(end - 100);
        vm.warp(retiredAt);
        assertFalse(publish(CCY, accepted * 11_000 / 10_000, retiredAt), "rejected on the move budget");
        (uint256 stored,) = oracle.latestPrint(CCY);
        assertEq(stored, accepted * 11_000 / 10_000, "the refused print is stored");
    }

    /// @dev After the Curator retires a source, nothing it proved can become the live rate, and its
    /// stored print does not hold back the new source.
    function test_bindProofRequest_aRetiredPrintIsNeverJudged() public {
        (uint256 accepted, uint64 liveAt, uint32 retiredAt, uint64 end) = _storeARetiredPrint();
        _bindNewSource();
        (uint256 stored, uint64 storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, 0, "the retired print is deleted");
        assertEq(storedAt, 0);
        assertEq(gate.rate(CCY), accepted, "the live rate is kept");
        assertEq(_state().acceptedAt, liveAt, "and so is its clock");

        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(accepted), retiredAt + 1)));

        vm.warp(end);
        vm.prank(makeAddr("anyone"));
        (bool ok,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(ok, "after the window rolls there is nothing to activate");
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));
        assertEq(gate.rate(CCY), accepted);
        assertEq(_state().acceptedAt, liveAt, "the staleness clock does not restart");

        // The new source may publish a reading older than the retired print, as long as it is newer
        // than the live rate.
        oracle.publishRate(CCY, abi.encode(_newSourceProof(accepted, retiredAt - 50)));
        assertEq(_state().acceptedPublishedAt, retiredAt - 50, "an unchanged new-source print is live");
    }

    function test_bindProofRequest_aRetiredPrintCannotDelayTheStaleFallback() public {
        (uint256 accepted, uint64 liveAt, uint32 retiredAt,) = _storeARetiredPrint();
        _bindNewSource();
        uint256 staleAt = uint256(liveAt) + guard.tauStale + 1;
        uint256 lastActivation = uint256(retiredAt) + guard.tauO;
        assertLt(lastActivation, staleAt, "the retired print would have been activatable before the stale moment");

        vm.warp(lastActivation);
        (bool ok,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(ok);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));
        vm.warp(staleAt);
        assertTrue(gate.isStale(CCY), "the stale fallback starts on time");
        assertEq(gate.rate(CCY), accepted);
    }

    function test_bindProofRequest_dropsAPendingPrintFromTheRetiredSource() public {
        uint64 t = uint64(vm.getBlockTimestamp()) + 1 hours;
        vm.warp(t);
        assertTrue(publish(CCY, at(10_500), t));
        vm.warp(t + 30 minutes);
        _bindNewSource();
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, 0, "the pending print is dropped");
        assertEq(state.pendingDeadline, 0);
        assertEq(state.moveAccumBps, 0, "its charge is taken back from the open window");
        assertEq(state.acceptedRate, genesisRate);
        assertEq(state.acceptedPublishedAt, 0, "the live rate's signed time is unchanged");
        assertFalse(gate.isPending(CCY));
        assertEq(gate.lastAcceptedPublishedAt(CCY), t, "the dropped print's signed time stays the floor");

        vm.warp(t + delay);
        assertEq(gate.rate(CCY), genesisRate, "the dropped print never goes live");

        // The new source cannot publish a reading signed before the dropped print, and can publish a later one.
        Reclaim.Proof memory earlier = _newSourceProof(at(10_200), uint32(t - 1));
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t - 1, t));
        oracle.publishRate(CCY, abi.encode(earlier));
        oracle.publishRate(CCY, abi.encode(_newSourceProof(at(10_200), uint32(t + 30 minutes))));
        assertEq(_state().pendingRate, at(10_200));
        assertEq(_state().moveAccumBps, 200);
    }

    /// @dev A rebind that keeps the request drops the pending print. Its proof still fits, so it must not
    /// publish again. The live rate's own signed time stays no later than the time it was accepted.
    function test_bindProofRequest_aDroppedPrintIsNeverAcceptedAgain() public {
        uint64 s = uint64(vm.getBlockTimestamp()) + 1 hours;
        vm.warp(s);
        bytes memory proof = abi.encode(proofFor(rateText(at(10_500)), uint32(s)));
        oracle.publishRate(CCY, proof);
        assertEq(_state().pendingRate, at(10_500), "the print is pending");

        vm.warp(s + 30 minutes);
        gate.bindProofRequest(CCY, source(address(verifier)));
        assertEq(_state().pendingRate, 0, "the rebind drops it");

        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, s, s));
        oracle.publishRate(CCY, proof);
        assertEq(gate.lastAcceptedPublishedAt(CCY), s, "the dropped print's signed time stays the floor");
        DataTypes.OracleGateState memory state = _state();
        assertLe(state.acceptedPublishedAt, state.acceptedAt, "the live rate was signed before it was accepted");

        oracle.publishRate(CCY, abi.encode(proofFor(rateText(at(10_200)), uint32(s + 1))));
        assertEq(_state().pendingRate, at(10_200), "a later proof publishes");
    }

    /// @dev Nothing is pending at a later rebind, so it leaves the dropped print's floor as it is. The older
    /// print that the dropped one had replaced stays refused too.
    function test_bindProofRequest_aLaterRebindKeepsTheDroppedFloor() public {
        uint64 s = uint64(vm.getBlockTimestamp()) + 1 hours;
        vm.warp(s);
        bytes memory superseded = abi.encode(proofFor(rateText(at(10_600)), uint32(s)));
        oracle.publishRate(CCY, superseded);
        uint64 newest = s + 10 minutes;
        vm.warp(newest);
        bytes memory dropped = abi.encode(proofFor(rateText(at(9_600)), uint32(newest)));
        oracle.publishRate(CCY, dropped);
        assertEq(_state().pendingRate, at(9_600), "the newer print replaced the older one");

        vm.warp(s + 20 minutes);
        gate.bindProofRequest(CCY, source(address(verifier)));
        assertEq(_state().pendingRate, 0, "the rebind drops it");
        // Away to the new source and back again, with nothing pending at either rebind.
        _bindNewSource();
        gate.bindProofRequest(CCY, source(address(verifier)));
        assertEq(gate.lastAcceptedPublishedAt(CCY), newest, "the later rebinds keep the floor");

        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, s, newest));
        oracle.publishRate(CCY, superseded);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, newest, newest));
        oracle.publishRate(CCY, dropped);
    }

    function test_bindProofRequest_atTheActivationBoundary() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_500), t));
        uint256 snapshot = vm.snapshotState();

        vm.warp(t + delay - 1);
        _bindNewSource();
        assertEq(gate.rate(CCY), genesisRate, "one second before the deadline the pending print is dropped");
        assertEq(_state().moveAccumBps, 0);
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), genesisRate);

        vm.revertToState(snapshot);
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(10_500), "at the deadline the gate already serves it");
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintActivated(CCY, at(10_500), t);
        _bindNewSource();
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.acceptedRate, at(10_500), "a served print is kept as the live rate");
        assertEq(state.acceptedAt, t + delay);
        assertEq(state.pendingRate, 0);
        assertEq(state.moveAccumBps, 500, "its charge stays spent");
        assertEq(gate.rate(CCY), at(10_500), "the served rate does not step back");
    }

    function test_bindProofRequest_takesNoChargeBackFromAnEndedWindow() public {
        uint64 end = _state().windowEnd;
        uint64 t = end - 10 minutes;
        vm.warp(t);
        assertTrue(publish(CCY, at(10_500), t));
        vm.warp(end + 5 minutes);
        _bindNewSource();
        assertEq(_state().pendingRate, 0);
        assertEq(_state().moveAccumBps, 500, "the ended window's total is left as it was");
        assertEq(_state().windowEnd, end);

        oracle.publishRate(CCY, abi.encode(_newSourceProof(at(10_300), uint32(end + 5 minutes))));
        assertEq(_state().moveAccumBps, 300, "the next print starts the new window from zero");
        assertEq(_state().windowEnd, end + guard.tauM);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Re-anchoring                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Cyfrin #5. The source reprices 66% in one print, beyond the widest band. With the guard at its
    /// compiled maximums every daily print is still refused, and the currency pins and turns stale. The
    /// Curator then adopts the proven print in one step, and the gate serves it after the activation delay.
    function test_resetAnchor_recoversAStepBeyondTheWidestBand() public {
        uint64 t0 = uint64(vm.getBlockTimestamp());
        uint256 newLevel = at(16_600);
        uint64 t1 = t0 + 1 hours;
        vm.warp(t1);
        assertFalse(publish(CCY, newLevel, t1));
        DataTypes.OracleGuardParams memory limits = guard;
        limits.bandBps = gate.BAND_BPS_MAX();
        limits.moveBudgetBps = gate.MOVE_BPS_MAX();
        gate.setGuard(CCY, limits);
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.DEVIATION));
        uint64 last;
        for (uint256 i = 1; i <= 4; i++) {
            last = t1 + uint64(i) * 1 days;
            vm.warp(last);
            assertFalse(publish(CCY, newLevel, last));
        }
        assertEq(gate.rate(CCY), genesisRate, "the finding: the gate keeps the pre-step rate");
        assertTrue(gate.isStale(CCY), "and the currency is stale");

        gate.approveAnchorReset(CCY, at(16_000), at(17_000));
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.AnchorReset(CCY, newLevel, last);
        gate.resetAnchor(CCY, at(16_000), at(17_000));
        assertTrue(gate.isPending(CCY));
        assertEq(gate.rate(CCY), genesisRate, "the reset waits its delay");
        vm.warp(last + delay);
        assertEq(gate.rate(CCY), newLevel, "the gate serves the proven print");
        assertFalse(gate.isStale(CCY), "and the currency is fresh again");
        gate.poke(CCY);
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.acceptedRate, newLevel);
        assertEq(state.acceptedAt, last + delay);
        assertEq(state.acceptedPublishedAt, last);
        assertEq(state.moveAccumBps, limits.moveBudgetBps, "the reset holds the window's whole budget");
        assertFalse(gate.isPending(CCY));
    }

    function test_resetAnchor_refusesACallerWithoutTheCuratorRoleAndAnUnregisteredCurrency() public {
        _storeAStep(at(13_000));
        vm.prank(address(0xBEEF));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Oracle__NotAuthorized.selector, address(0xBEEF), gate.resetAnchor.selector)
        );
        gate.resetAnchor(CCY, 0, type(uint256).max);
        bytes32 id = keccak256("NGN");
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__CurrencyNotRegistered.selector, id));
        gate.resetAnchor(id, 0, type(uint256).max);
    }

    /// @dev A print inside the band goes through poke and the move budget, so the reset refuses it, up to
    /// and including the band's edge. One wei past the edge is out of band, and the reset adopts it.
    function test_resetAnchor_refusesAPrintInBandOfTheLiveRate() public {
        assertTrue(publishLive(CCY, at(11_000), uint64(vm.getBlockTimestamp())));
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        uint256 live = gate.rate(CCY);
        uint256 edge = live + Math.mulDiv(live, guard.bandBps, 10_000);
        uint64 t = uint64(vm.getBlockTimestamp()) + 1;
        vm.warp(t);
        assertFalse(publish(CCY, edge, t), "the edge print is refused by the spent budget");
        assertEq(_state().pendingRate, 0);
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetPrintInBand.selector, edge, live));
        gate.resetAnchor(CCY, 0, type(uint256).max);

        vm.warp(t + 1);
        assertFalse(publish(CCY, edge + 1, t + 1));
        gate.resetAnchor(CCY, 0, type(uint256).max);
        assertEq(_state().pendingRate, edge + 1);
    }

    /// @dev A pending print past its deadline is already the served rate, so the band is measured from it,
    /// not from the stored live rate a poke has not yet replaced.
    function test_resetAnchor_measuresTheBandFromTheServedRate() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_900), t));
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(10_900));
        // 9.2% above the served rate, and 19% above the stored live rate.
        uint256 printRate = at(11_900);
        vm.mockCall(address(oracle), abi.encodeCall(IOracleZk.latestPrint, (CCY)), abi.encode(printRate, t + delay));
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetPrintInBand.selector, printRate, at(10_900)));
        gate.resetAnchor(CCY, 0, type(uint256).max);
    }

    function test_resetAnchor_refusesAPrintOutsideTheApprovedRange() public {
        uint256 step = at(13_000);
        _storeAStep(step);
        gate.approveAnchorReset(CCY, step + 1, at(14_000));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.OracleGate__ResetPrintOutOfRange.selector, step, step + 1, at(14_000))
        );
        gate.resetAnchor(CCY, step + 1, at(14_000));
        gate.approveAnchorReset(CCY, at(12_000), step - 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.OracleGate__ResetPrintOutOfRange.selector, step, at(12_000), step - 1)
        );
        gate.resetAnchor(CCY, at(12_000), step - 1);
        approveAndReset(CCY, step, step);
        assertEq(_state().pendingRate, step, "both ends of the range are inside it");
    }

    function test_resetAnchor_refusesAPrintOlderThanTauO() public {
        uint64 t = _storeAStep(at(13_000));
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
        uint256 snapshot = vm.snapshotState();
        vm.warp(t + guard.tauO + 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetPrintStale.selector, t));
        gate.resetAnchor(CCY, 0, type(uint256).max);

        vm.revertToState(snapshot);
        vm.warp(t + guard.tauO);
        gate.resetAnchor(CCY, 0, type(uint256).max);
        assertEq(_state().pendingPublishedAt, t, "a print exactly tauO old is still fresh");
    }

    /// @dev The reset adopts only a print newer than the newest the gate accepted, pending or live: not a
    /// print the gate already took, not the same print a second time, and not a print a rebind deleted.
    function test_resetAnchor_refusesAPrintThatIsNotNewer() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_500), t));
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetPrintNotNewer.selector, t, t));
        gate.resetAnchor(CCY, 0, type(uint256).max);

        vm.warp(t + 1);
        _storeAStep(at(13_000));
        gate.resetAnchor(CCY, 0, type(uint256).max);
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetPrintNotNewer.selector, t + 1, t + 1));
        gate.resetAnchor(CCY, 0, type(uint256).max);

        _bindNewSource();
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetNoPrint.selector, CCY));
        gate.resetAnchor(CCY, 0, type(uint256).max);
    }

    /// @dev The adopted print's signed time is the order key. Before the reset an older genuine reading
    /// still publishes; after it, that reading reverts, while the reset waits and once it is live.
    function test_resetAnchor_anOlderReadingRevertsAfterTheReset() public {
        uint64 t = uint64(vm.getBlockTimestamp()) + 1 hours;
        vm.warp(t);
        bytes memory older = abi.encode(proofFor(rateText(at(10_200)), uint32(t - 10 minutes)));
        _storeAStep(at(13_000));
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
        uint256 snapshot = vm.snapshotState();
        oracle.publishRate(CCY, older);
        assertEq(_state().pendingRate, at(10_200), "control: before the reset the older reading publishes");
        vm.revertToState(snapshot);

        gate.resetAnchor(CCY, 0, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t - 10 minutes, t));
        oracle.publishRate(CCY, older);
        vm.warp(t + delay);
        gate.poke(CCY);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t - 10 minutes, t));
        oracle.publishRate(CCY, older);
    }

    /// @dev Once the reset is live, no print moves the rate before the charged window ends; an unchanged
    /// print still refreshes, and the next window starts from zero.
    function test_resetAnchor_aSameWindowPrintIsRefusedByTheChargedBudget() public {
        uint64 end = _state().windowEnd;
        uint256 step = at(13_000);
        uint64 t = _storeAStep(step);
        approveAndReset(CCY, step, step);
        assertEq(_state().moveAccumBps, guard.moveBudgetBps);

        uint64 t2 = t + delay;
        vm.warp(t2);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, step + 1);
        assertFalse(publish(CCY, step + 1, t2), "one wei is a move, and the window has no budget left");
        assertEq(_state().acceptedRate, step, "the publish committed the reset first");

        vm.warp(t2 + 1);
        assertTrue(publish(CCY, step, t2 + 1), "an unchanged print still refreshes");
        assertEq(_state().acceptedAt, t2 + 1);
        assertEq(_state().moveAccumBps, guard.moveBudgetBps);

        vm.warp(end);
        assertTrue(publish(CCY, step * 10_500 / 10_000, end), "the next window starts from zero");
        assertEq(_state().moveAccumBps, 500);
    }

    /// @dev The reset waits a full delay of its own, and no print a poke judges replaces it, not even one
    /// equal to the live rate. From its deadline it is the served rate, and it counts as pending, which keeps
    /// the OTC desk shut, until a poke commits it.
    function test_resetAnchor_waitsAFullDelayAndNoPokeReplacesIt() public {
        uint256 step = at(13_000);
        uint64 t = _storeAStep(step);
        approveAndReset(CCY, step, step);
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, step);
        assertEq(state.pendingDeadline, t + delay);
        assertEq(state.pendingPublishedAt, t);
        assertTrue(state.pendingReset);
        assertEq(state.pendingChargeBps, 0);
        assertEq(state.pendingChargeWindowEnd, 0);
        assertEq(state.moveAccumBps, guard.moveBudgetBps);
        assertTrue(gate.isPending(CCY));
        assertEq(gate.lastAcceptedPublishedAt(CCY), t);

        vm.warp(t + 10 minutes);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.PENDING_RESET, at(10_500));
        assertFalse(publish(CCY, at(10_500), t + 10 minutes), "a print in band of the live rate waits");
        vm.warp(t + 20 minutes);
        assertFalse(publish(CCY, step * 10_100 / 10_000, t + 20 minutes), "a newer reading of the step waits");
        vm.warp(t + 30 minutes);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.PENDING_RESET, genesisRate);
        assertFalse(publish(CCY, genesisRate, t + 30 minutes), "an unchanged print waits too");
        state = _state();
        assertEq(state.pendingRate, step, "the reset is still pending");
        assertEq(state.pendingDeadline, t + delay, "with its own deadline");
        assertEq(state.moveAccumBps, guard.moveBudgetBps, "and its charge");
        assertEq(state.acceptedAt, t, "the refused unchanged print did not refresh the live rate");

        vm.warp(t + delay - 1);
        assertEq(gate.rate(CCY), genesisRate);
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), step, "at its deadline the gate serves the reset");
        assertTrue(gate.isPending(CCY), "and it counts as pending until a poke");
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintActivated(CCY, step, t);
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted, "the stored print is then judged against the reset");
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.DEVIATION));
        assertFalse(gate.isPending(CCY));
        assertEq(_state().acceptedRate, step);
        assertEq(_state().acceptedAt, t + delay);
    }

    /// @dev The reset replaces an ordinary pending print and takes its charge back first, and the replaced
    /// print's deadline does not carry over. The give-back shows when a retune has left the spent total above
    /// the budget: the reset then holds the budget, not the old total.
    function test_resetAnchor_replacesAPendingPrintAndTakesItsChargeBack() public {
        assertTrue(publishLive(CCY, at(11_000), uint64(vm.getBlockTimestamp())));
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        uint256 live = gate.rate(CCY);
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, live * 10_450 / 10_000, t));
        assertEq(_state().moveAccumBps, 2_450);
        gate.setMoveBudgetBps(CCY, 2_000);
        assertEq(_state().moveAccumBps, 2_450, "a retune keeps the spent total");

        vm.warp(t + 30 minutes);
        uint256 step = live * 13_000 / 10_000;
        _storeAStep(step);
        approveAndReset(CCY, step, step);
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, step, "the reset replaced the pending print");
        assertEq(state.pendingDeadline, t + 30 minutes + delay, "with a full delay of its own");
        assertEq(state.moveAccumBps, 2_000, "the replaced 450 bps came back before the reset took the budget");

        vm.warp(t + delay);
        assertEq(gate.rate(CCY), live, "the replaced print never goes live");
        vm.warp(t + 30 minutes + delay);
        assertEq(gate.rate(CCY), step);
    }

    /// @dev A reset pending its delay can be replaced only by another reset, which waits a delay of its own.
    function test_resetAnchor_aNewerResetReplacesAPendingOneWithAFullDelay() public {
        uint64 t = _storeAStep(at(13_000));
        approveAndReset(CCY, at(13_000), at(13_000));
        vm.warp(t + 30 minutes);
        assertFalse(publish(CCY, at(13_100), t + 30 minutes));
        approveAndReset(CCY, at(13_100), at(13_100));
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, at(13_100));
        assertEq(state.pendingPublishedAt, t + 30 minutes);
        assertEq(state.pendingDeadline, t + 30 minutes + delay);
        assertTrue(state.pendingReset);
        assertEq(state.moveAccumBps, guard.moveBudgetBps);
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), genesisRate, "the first reset never goes live");
        vm.warp(t + 30 minutes + delay);
        assertEq(gate.rate(CCY), at(13_100));
    }

    /// @dev A rebind inside the reset's delay deletes it, as it deletes any print of the retired request,
    /// and the reset's charge stays spent. From its deadline on, a rebind commits it.
    function test_resetAnchor_aRebindInsideTheDelayDeletesItAndKeepsTheCharge() public {
        uint256 step = at(13_000);
        uint64 t = _storeAStep(step);
        approveAndReset(CCY, step, step);
        uint256 snapshot = vm.snapshotState();

        vm.warp(t + delay - 1);
        _bindNewSource();
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.pendingRate, 0);
        assertFalse(state.pendingReset);
        assertEq(state.acceptedRate, genesisRate);
        assertEq(state.moveAccumBps, guard.moveBudgetBps, "the reset's charge stays spent");
        assertFalse(gate.isPending(CCY));
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), genesisRate, "the deleted reset never goes live");
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, at(10_500));
        oracle.publishRate(CCY, abi.encode(_newSourceProof(at(10_500), uint32(t + delay))));

        vm.revertToState(snapshot);
        vm.warp(t + delay);
        _bindNewSource();
        state = _state();
        assertEq(state.acceptedRate, step, "from its deadline a rebind commits the reset");
        assertEq(state.acceptedAt, t + delay);
        assertEq(state.acceptedPublishedAt, t);
        assertFalse(state.pendingReset);
        assertEq(state.moveAccumBps, guard.moveBudgetBps);
    }

    /// @dev A bare reset over a matured ordinary print that no poke has committed commits that print first.
    /// Without it the reset would delete the print and the gate would serve the older stored rate for the
    /// reset's hour, a step back in publication time.
    function test_resetAnchor_commitsAMaturedUncommittedPrintBeforeItReplacesIt() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertTrue(publish(CCY, at(10_500), t), "an in-band print is accepted and pending");
        vm.warp(t + 10 minutes);
        assertFalse(publish(CCY, at(14_000), t + 10 minutes), "the step is refused and stored");
        vm.warp(t + delay);
        assertEq(gate.rate(CCY), at(10_500), "the matured print is served");
        assertEq(_state().pendingRate, at(10_500), "and no poke has committed it");

        approveAndReset(CCY, at(14_000), at(14_000));
        assertEq(gate.rate(CCY), at(10_500), "the served rate does not step back during the reset's hour");
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.acceptedRate, at(10_500), "the matured print was committed");
        assertEq(state.acceptedPublishedAt, t);
        assertEq(state.pendingRate, at(14_000));
        assertTrue(state.pendingReset);
        vm.warp(t + 2 * delay);
        assertEq(gate.rate(CCY), at(14_000));
    }

    /// @dev Refused prints do not roll the move window, so the window can be long over when the Curator
    /// resets. The reset then charges the window that holds it, and the first in-band print after the reset
    /// goes live is refused by the budget instead of moving the rate again.
    function test_resetAnchor_afterAnExpiredWindowChargesTheWindowHoldingIt() public {
        uint64 end = _state().windowEnd;
        uint64 tauM = _state().guard.tauM;
        vm.warp(uint256(end) + 1);
        uint256 step = at(13_000);
        uint64 t = uint64(vm.getBlockTimestamp());
        assertFalse(publish(CCY, step, t), "the step is refused and stored");
        assertEq(_state().windowEnd, end, "a refused print does not roll the window");

        approveAndReset(CCY, step, step);
        DataTypes.OracleGateState memory state = _state();
        assertEq(state.windowEnd, end + tauM, "the window rolled to the one holding the reset");
        assertEq(state.moveAccumBps, guard.moveBudgetBps);

        vm.warp(t + delay);
        assertEq(gate.rate(CCY), step);
        uint256 inBand = step * 10_100 / 10_000;
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, inBand);
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(inBand), uint32(t + delay))));
        assertEq(gate.rate(CCY), step, "the rate does not move again in that window");
    }

    /// @dev The reset holds the window's budget, or the spent total when a retune has left that above the
    /// budget. It never lowers a spent total, so a later raise of the budget cannot reopen the window.
    function test_resetAnchor_holdsTheLargerOfTheSpentTotalAndTheBudget() public {
        assertTrue(publishLive(CCY, at(11_000), uint64(vm.getBlockTimestamp())));
        uint256 snapshot = vm.snapshotState();

        // Part of the budget spent: the reset takes the whole budget.
        assertEq(_state().moveAccumBps, 1_000);
        uint256 step = gate.rate(CCY) * 16_000 / 10_000;
        _storeAStep(step);
        approveAndReset(CCY, step, step);
        assertEq(_state().moveAccumBps, guard.moveBudgetBps, "the total rises to the budget");

        // Over-spent through a retune with nothing pending: the total stays.
        vm.revertToState(snapshot);
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        assertEq(_state().moveAccumBps, 2_000);
        gate.setMoveBudgetBps(CCY, 1_500);
        assertEq(_state().moveAccumBps, 2_000, "a retune keeps the spent total");
        assertFalse(gate.isPending(CCY));
        step = gate.rate(CCY) * 16_000 / 10_000;
        _storeAStep(step);
        approveAndReset(CCY, step, step);
        assertEq(_state().moveAccumBps, 2_000, "the total stays above the budget");
        gate.setMoveBudgetBps(CCY, 2_100);
        assertEq(_state().moveAccumBps, 2_000);
    }

    /// @dev A step from -90% to +900% of the live rate, at any legal guard, from any point in the window,
    /// with or without an ordinary print pending, adopted at any age up to tauO. Once the reset is live the
    /// gate serves the proven print, and the window it was charged to holds exactly the budget.
    function test_fuzz_resetAnchor_adoptsAProvenStepAtEveryLegalGuard(
        uint256 stepSeed,
        bool rises,
        uint256 guardSeed,
        uint256 stateSeed
    ) public {
        DataTypes.OracleGuardParams memory limits = _fuzzGuard(guardSeed);
        bytes32 id = keccak256("RESET");
        // Held so that the largest step, +900% or -90%, lands inside the admitted rates
        uint256 anchorRate = bound(stateSeed, 11e18, 999e18);
        gate.registerCurrency(id, anchorRate, limits);
        gate.bindProofRequest(id, source(address(verifier)));
        vm.warp(vm.getBlockTimestamp() + uint256(keccak256(abi.encode(stateSeed, 1))) % limits.tauM);
        bool withPending = uint256(keccak256(abi.encode(stateSeed, 2))) % 2 == 0;
        if (withPending) {
            uint256 edge = anchorRate + Math.mulDiv(anchorRate, limits.bandBps, 10_000);
            assertTrue(publish(id, edge, uint64(vm.getBlockTimestamp())), "a band-edge print fits a fresh window");
        }

        uint256 stepBps = bound(stepSeed, limits.bandBps + 1, rises ? 90_000 : 9_000);
        uint256 printRate = rises ? anchorRate * (10_000 + stepBps) / 10_000 : anchorRate * (10_000 - stepBps) / 10_000;
        vm.warp(vm.getBlockTimestamp() + 1);
        uint64 publishedAt = uint64(vm.getBlockTimestamp());
        assertFalse(publish(id, printRate, publishedAt), "the band refuses the step");
        // With an ordinary print pending, the Curator acts before its deadline, so the print it replaces is
        // still pending and the live rate is still the anchor.
        uint256 maxAge = withPending ? delay - 2 : limits.tauO;
        vm.warp(publishedAt + uint256(keccak256(abi.encode(stateSeed, 3))) % (maxAge + 1));

        approveAndReset(id, printRate, printRate);
        DataTypes.OracleGateState memory state = gate.currencyState(id);
        assertEq(state.moveAccumBps, limits.moveBudgetBps, "the window holds exactly the budget");
        uint64 chargedEnd = state.windowEnd;
        vm.warp(state.pendingDeadline);
        assertEq(gate.rate(id), printRate, "the gate serves the proven print");
        assertFalse(gate.isStale(id));
        gate.poke(id);
        state = gate.currencyState(id);
        (uint256 proven, uint64 provenAt) = oracle.latestPrint(id);
        assertEq(state.acceptedRate, proven, "the live rate is a proven print");
        assertEq(state.acceptedPublishedAt, provenAt);
        assertEq(proven, printRate);
        if (vm.getBlockTimestamp() < chargedEnd) assertEq(state.moveAccumBps, limits.moveBudgetBps);
    }

    function test_resetAnchor_gas() public {
        _storeAStep(at(13_000));
        approveAndReset(CCY, at(13_000), at(13_000));
        vm.snapshotGasLastCall("OracleGate.resetAnchor");
    }

    function test_approveAnchorReset_gas() public {
        gate.approveAnchorReset(CCY, at(13_000), at(13_000));
        vm.snapshotGasLastCall("OracleGate.approveAnchorReset");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Witness rotation                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A print stored and refused for the move budget while the old epoch was current is not judged
    /// after the verifier rotates, even once the window rolls and the print is still younger than tauO.
    function test_poke_doesNotJudgeAPrintOfARetiredEpochAfterTheWindowRolls() public {
        (uint64 windowEnd,, uint256 before, uint256 offered, bytes memory oldProof, uint32 oldEpoch) =
            _storeABudgetRefusedPrint();
        uint32 newEpoch = _rotate();
        assertEq(newEpoch, oldEpoch + 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ClaimEpochNotCurrent.selector, oldEpoch, newEpoch));
        oracle.publishRate(CCY, oldProof);

        vm.warp(windowEnd);
        vm.prank(makeAddr("permissionless poker"));
        (bool accepted, uint256 newRate, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted, "a print of a retired epoch must not be accepted");
        assertEq(newRate, 0);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));
        assertEq(_state().pendingRate, 0, "nothing is pending");
        vm.warp(windowEnd + delay);
        assertEq(gate.rate(CCY), before, "the rate stays");
        assertTrue(offered != before);
    }

    /// @dev The rotation costs an honest feed one publication: a print signed under the new epoch is judged at
    /// once, against the window as it stands.
    function test_poke_judgesAPrintPublishedAgainUnderTheNewEpoch() public {
        (uint64 windowEnd,, uint256 before,,,) = _storeABudgetRefusedPrint();
        _rotate();
        vm.warp(windowEnd);

        uint256 honest = before * 10_500 / 10_000;
        oracle.publishRate(CCY, abi.encode(_proofSignedBy(REPLACEMENT_KEY, honest, uint32(vm.getBlockTimestamp()))));
        assertEq(_state().pendingRate, honest, "a new-epoch print is judged in the publishing call");
        assertEq(gate.rate(CCY), before);
        activate(CCY);
        assertEq(gate.rate(CCY), honest);
    }

    /// @dev A print refused out of band stays stored for a later retune. After a rotation that retune finds
    /// no print to judge.
    function test_poke_aRetunedBandDoesNotRevivePrintOfARetiredEpoch() public {
        assertFalse(publish(CCY, at(11_500), uint64(vm.getBlockTimestamp())));
        _rotate();
        gate.setBandBps(CCY, 2_000);
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));
        assertEq(_state().pendingRate, 0);
    }

    /// @dev The Curator cannot adopt a print of a retired epoch as a reset: the call refuses it as no print.
    /// A print published again under the new epoch can be adopted.
    function test_resetAnchor_cannotAdoptAPrintOfARetiredEpoch() public {
        uint64 signedAt = uint64(vm.getBlockTimestamp()) + 10;
        vm.warp(signedAt);
        uint256 step = at(15_000); // outside the band of the live rate: refused and stored
        assertFalse(publish(CCY, step, signedAt));
        (uint256 stored,) = oracle.latestPrint(CCY);
        assertEq(stored, step, "stored before the rotation");

        _rotate();
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetNoPrint.selector, CCY));
        gate.resetAnchor(CCY, 0, type(uint256).max);
        assertEq(_state().pendingRate, 0);

        vm.warp(signedAt + 1);
        oracle.publishRate(CCY, abi.encode(_proofSignedBy(REPLACEMENT_KEY, step, uint32(signedAt + 1))));
        gate.resetAnchor(CCY, 0, type(uint256).max);
        assertEq(_state().pendingRate, step);
        assertTrue(_state().pendingReset);
    }

    /// @dev The accepted bound: a print the gate already accepted as pending goes live after the delay even
    /// if its epoch retires inside the delay. It needed a witness key held before its retirement, moves the
    /// rate by at most one band step, and a Curator rebind inside the delay drops it.
    function test_poke_aPrintPendingAtTheRotationStillGoesLiveAfterTheDelay() public {
        uint64 signedAt = uint64(vm.getBlockTimestamp()) + 10;
        vm.warp(signedAt);
        uint256 offered = at(10_500);
        assertTrue(publish(CCY, offered, signedAt));
        uint64 deadline = _state().pendingDeadline;
        assertEq(deadline, signedAt + delay);

        _rotate();
        assertEq(_state().pendingRate, offered, "still pending after the rotation");

        vm.warp(deadline - 1);
        assertEq(gate.rate(CCY), genesisRate, "the delay still holds");
        vm.warp(deadline);
        assertEq(gate.rate(CCY), offered, "a pending print of a retired epoch goes live at its deadline");
        gate.poke(CCY);
        assertEq(_state().acceptedRate, offered, "and the next poke commits it");
        assertLe(_state().acceptedRate - genesisRate, genesisRate * guard.bandBps / 10_000, "by at most one band step");
    }

    /// @dev An honest print under the new epoch, published inside the delay, replaces the pending print of the
    /// retired epoch and keeps its deadline, so the retired print never goes live.
    function test_poke_anHonestNewEpochPrintReplacesAPendingPrintOfARetiredEpoch() public {
        uint64 signedAt = uint64(vm.getBlockTimestamp()) + 10;
        vm.warp(signedAt);
        assertTrue(publish(CCY, at(11_000), signedAt));
        uint64 deadline = _state().pendingDeadline;

        _rotate();
        vm.warp(signedAt + 60);
        uint256 honest = at(10_100);
        oracle.publishRate(CCY, abi.encode(_proofSignedBy(REPLACEMENT_KEY, honest, uint32(signedAt + 60))));
        assertEq(_state().pendingRate, honest, "the new-epoch print replaces the pending print");
        assertEq(_state().pendingDeadline, deadline, "and keeps the first deadline");

        vm.warp(deadline - 1);
        assertEq(gate.rate(CCY), genesisRate, "the delay still holds");
        vm.warp(deadline);
        assertEq(gate.rate(CCY), honest, "the honest print goes live, not the retired one");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Tuning                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_setters_checkAuthorityRangesAndClockCoherence() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Oracle__NotAuthorized.selector, address(0xBEEF), gate.setBandBps.selector)
        );
        gate.setBandBps(CCY, 500);

        vm.expectRevert(Errors.OracleGate__BandOutOfRange.selector);
        gate.setBandBps(CCY, 49);
        vm.expectRevert(Errors.OracleGate__MoveBudgetOutOfRange.selector);
        gate.setMoveBudgetBps(CCY, 5_001);
        vm.expectRevert(Errors.OracleGate__TauOOutOfRange.selector);
        gate.setTauO(CCY, 30 minutes);
        vm.expectRevert(Errors.OracleGate__TauMOutOfRange.selector);
        gate.setTauM(CCY, 8 days);
        vm.expectRevert(Errors.OracleGate__TauStaleOutOfRange.selector);
        gate.setTauStale(CCY, 15 days);
        gate.setTauO(CCY, 1 hours);
        gate.setTauStale(CCY, 24 hours);
        vm.expectRevert(Errors.OracleGate__IncoherentTiming.selector);
        gate.setTauO(CCY, 24 hours);
        gate.setBandBps(CCY, 2_500);
        gate.setMoveBudgetBps(CCY, 5_000);
        gate.setTauM(CCY, 6 hours);
        assertEq(_state().moveAccumBps, 0);
    }

    function test_setGuard_requiresTheBudgetToCoverTheBand() public {
        DataTypes.OracleGuardParams memory limits = guard;
        limits.bandBps = 1_600;
        limits.moveBudgetBps = 1_599;
        _assertBandAboveMoveBudget(abi.encodeCall(IOracleGate.setGuard, (CCY, limits)));

        gate.setMoveBudgetBps(CCY, guard.bandBps);
        _assertBandAboveMoveBudget(abi.encodeCall(IOracleGate.setBandBps, (CCY, guard.bandBps + 1)));
        _assertBandAboveMoveBudget(abi.encodeCall(IOracleGate.setMoveBudgetBps, (CCY, guard.bandBps - 1)));

        limits.moveBudgetBps = limits.bandBps;
        gate.setGuard(CCY, limits);
        assertEq(_state().guard.bandBps, limits.bandBps);
        assertEq(_state().guard.moveBudgetBps, limits.moveBudgetBps);
    }

    function test_setters_revertForAnUnregisteredCurrency() public {
        bytes32 id = keccak256("NGN");
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__CurrencyNotRegistered.selector, id));
        gate.setBandBps(id, 1_500);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__CurrencyNotRegistered.selector, id));
        gate.setGuard(id, guard);
    }

    function test_setGuard_rollsExpiredWindowBeforeChangingDuration() public {
        assertTrue(publish(CCY, at(11_000), uint64(block.timestamp)));
        uint64 oldEnd = _state().windowEnd;
        assertEq(_state().moveAccumBps, 1_000);

        vm.warp(uint256(oldEnd) + 1);
        DataTypes.OracleGuardParams memory limits = guard;
        limits.tauM = 6 hours;
        gate.setGuard(CCY, limits);

        assertEq(gate.rate(CCY), at(11_000));
        assertEq(_state().moveAccumBps, 0);
        assertEq(_state().windowEnd, oldEnd + guard.tauM);
        assertEq(_state().guard.tauM, 6 hours);
    }

    function test_setBandBps_usesCuratorRoleAfterBinding() public {
        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = gate.setBandBps.selector;
        governance.setTargetFunctionRole(address(gate), selectors, 1);
        governance.grantRole(1, address(0xBEEF), 0);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Oracle__NotAuthorized.selector, address(this), gate.setBandBps.selector)
        );
        gate.setBandBps(CCY, 1_500);
        vm.prank(address(0xBEEF));
        gate.setBandBps(CCY, 1_500);
        assertEq(_state().guard.bandBps, 1_500);
    }

    function test_constructor_refusesCodelessGovernance() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Oracle__InvalidDependency.selector, address(0)));
        new OracleGate(address(0));
    }

    function _assertBandAboveMoveBudget(bytes memory callData) internal {
        (bool ok, bytes memory reason) = address(gate).call(callData);
        assertFalse(ok, "a band above the move budget must be refused");
        assertEq(reason, abi.encodeWithSelector(Errors.OracleGate__BandAboveMoveBudget.selector));
    }

    function _state() internal view returns (DataTypes.OracleGateState memory) {
        return gate.currencyState(CCY);
    }

    /// @dev The signed time behind the rate the gate serves now.
    function _servedPublishedAt() internal view returns (uint64) {
        DataTypes.OracleGateState memory state = _state();
        if (state.pendingRate != 0 && vm.getBlockTimestamp() >= state.pendingDeadline) {
            return state.pendingPublishedAt;
        }
        return state.acceptedPublishedAt;
    }

    /// @dev Publishes a 30%-class step at now that the band refuses, so it is stored and not accepted.
    function _storeAStep(uint256 rate) internal returns (uint64 publishedAt) {
        publishedAt = uint64(vm.getBlockTimestamp());
        assertFalse(publish(CCY, rate, publishedAt), "the band refuses the step");
        (uint256 stored, uint64 storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, rate);
        assertEq(storedAt, publishedAt);
    }

    /// @dev Any guard inside the compiled bounds that registration accepts.
    function _fuzzGuard(uint256 seed) internal view returns (DataTypes.OracleGuardParams memory limits) {
        limits.bandBps =
            uint64(bound(uint256(keccak256(abi.encode(seed, 0))), gate.BAND_BPS_MIN(), gate.BAND_BPS_MAX()));
        limits.moveBudgetBps = uint64(
            bound(
                uint256(keccak256(abi.encode(seed, 1))),
                Math.max(limits.bandBps, gate.MOVE_BPS_MIN()),
                gate.MOVE_BPS_MAX()
            )
        );
        limits.tauO = uint64(bound(uint256(keccak256(abi.encode(seed, 2))), gate.TAU_O_MIN(), gate.TAU_O_MAX()));
        limits.tauM = uint64(bound(uint256(keccak256(abi.encode(seed, 3))), gate.TAU_M_MIN(), gate.TAU_M_MAX()));
        limits.tauStale = uint64(
            bound(
                uint256(keccak256(abi.encode(seed, 4))),
                Math.max(limits.tauO + 1, gate.TAU_STALE_MIN()),
                gate.TAU_STALE_MAX()
            )
        );
    }

    /// @dev A proof of the replacement request, signed by the same witness set.
    function _newSourceProof(uint256 rate, uint32 timestamp) internal view returns (Reclaim.Proof memory) {
        return signedProof("http", NEW_REQUEST, proofContext(rateText(rate), DateText.format(timestamp)), timestamp);
    }

    function _bindNewSource() internal {
        gate.bindProofRequest(
            CCY,
            DataTypes.RateProofRequestParams(
                address(verifier),
                DataTypes.SourceDateFormat.MonthNameDayYear,
                SOURCE_AGE_LIMIT,
                NEW_PREFIX,
                keccak256(bytes(NEW_REQUEST))
            )
        );
    }

    /// @dev Rotates the verifier to a fresh epoch whose witness is `REPLACEMENT_KEY`.
    function _rotate() internal returns (uint32 newEpoch) {
        Reclaim.Witness[] memory witnesses = new Reclaim.Witness[](1);
        witnesses[0] = Reclaim.Witness(vm.addr(REPLACEMENT_KEY), "replacement");
        verifier.addNewEpoch(witnesses, 1);
        return verifier.currentEpoch();
    }

    /// @dev A proof of the bound request for the verifier's current epoch, signed by `key`.
    function _proofSignedBy(uint256 key, uint256 rate, uint32 timestamp)
        internal
        view
        returns (Reclaim.Proof memory proof)
    {
        proof = proofFor(rateText(rate), timestamp);
        bytes memory content = Claims.serialise(proof.signedClaim.claim);
        bytes32 digest = keccak256(
            abi.encodePacked("\x19Ethereum Signed Message:\n", StringUtils.uint2str(content.length), content)
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        proof.signedClaim.signatures[0] = abi.encodePacked(r, s, v);
    }

    /// @dev Two accepted 10% moves spend 2,000 of the 2,500 bps budget, then a third 10% print signed just
    /// before the window ends is stored and refused for the budget. Returns the window end, the third
    /// print's signed time, the live rate, the offered rate, its encoded proof and the epoch it names.
    function _storeABudgetRefusedPrint()
        internal
        returns (uint64 windowEnd, uint64 signedAt, uint256 before, uint256 offered, bytes memory proof, uint32 epoch)
    {
        windowEnd = _state().windowEnd;
        uint64 t0 = uint64(vm.getBlockTimestamp());
        epoch = verifier.currentEpoch();
        vm.warp(t0 + 1);
        assertTrue(publishLive(CCY, at(11_000), t0 + 1));
        uint256 first = gate.rate(CCY);
        vm.warp(vm.getBlockTimestamp() + 1);
        assertTrue(publishLive(CCY, first * 11_000 / 10_000, uint64(vm.getBlockTimestamp())));
        before = gate.rate(CCY);
        assertEq(_state().moveAccumBps, 2_000);

        vm.warp(windowEnd - 100);
        signedAt = uint64(vm.getBlockTimestamp());
        offered = before * 11_000 / 10_000;
        proof = abi.encode(proofFor(rateText(offered), uint32(signedAt)));
        oracle.publishRate(CCY, proof);
        (uint256 stored,) = oracle.latestPrint(CCY);
        assertEq(stored, offered, "stored before the rotation");
        assertEq(_state().pendingRate, 0, "refused, so nothing is pending");
        assertTrue(gate.lastAcceptedPublishedAt(CCY) != signedAt, "and it is not the accepted ordering key");
    }
}

/// @notice Stands in for the Curator Safe: it schedules the reset, and its execution can publish a fresh
/// proof and execute the scheduled reset in one transaction.
contract CuratorSafeProbe {
    function schedule(AccessManager governance, address target, bytes calldata data) external {
        governance.schedule(target, data, 0);
    }

    function execute(AccessManager governance, address target, bytes calldata data) external {
        governance.execute(target, data);
    }

    function publishAndExecute(
        OracleZk zk,
        bytes32 currencyId,
        bytes calldata proof,
        AccessManager governance,
        address target,
        bytes calldata data
    ) external {
        zk.publishRate(currencyId, proof);
        governance.execute(target, data);
    }
}

/// @notice The reset under the real governance: a delayed Curator Safe and a Guardian that can cancel.
contract OracleResetGovernanceTest is OracleFixture {
    uint32 internal constant CURATOR_DELAY = 12 hours;

    VifiGovernance internal vifiGovernance;
    CuratorSafeProbe internal safe;
    address internal guardian;

    function setUp() public {
        safe = new CuratorSafeProbe();
        guardian = makeAddr("guardian");
        VifiGovernance.Appointment memory appointment = VifiGovernance.Appointment({
            admin: address(this),
            owner: address(this),
            curator: address(safe),
            allocator: address(this),
            guardian: guardian
        });
        vifiGovernance =
            new VifiGovernance(appointment, VifiGovernance.Delays({curator: CURATOR_DELAY, grant: 0}), 7 days);
        deployOracleUnder(vifiGovernance);
        bytes4[] memory curated = new bytes4[](1);
        curated[0] = IOracleGate.resetAnchor.selector;
        vifiGovernance.setTargetFunctionRole(address(gate), curated, vifiGovernance.CURATOR_ROLE());
        bytes4[] memory guarded = new bytes4[](1);
        guarded[0] = IOracleGate.approveAnchorReset.selector;
        vifiGovernance.setTargetFunctionRole(address(gate), guarded, vifiGovernance.GUARDIAN_ROLE());
    }

    /// @dev The Curator cannot call the reset at once. A scheduled reset waits the Curator delay, and the
    /// Guardian can cancel it inside that delay, so it never executes.
    function test_resetAnchor_waitsTheCuratorDelayAndTheGuardianCanCancel() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertFalse(publish(CCY, at(13_000), t));
        bytes memory data = abi.encodeCall(IOracleGate.resetAnchor, (CCY, at(12_500), at(13_500)));
        bytes32 operation = vifiGovernance.hashOperation(address(safe), address(gate), data);

        vm.prank(address(safe));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Oracle__NotAuthorized.selector, address(safe), gate.resetAnchor.selector)
        );
        gate.resetAnchor(CCY, at(12_500), at(13_500));

        safe.schedule(vifiGovernance, address(gate), data);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerNotReady.selector, operation));
        safe.execute(vifiGovernance, address(gate), data);

        vm.prank(guardian);
        vifiGovernance.cancel(address(safe), address(gate), data);
        vm.warp(t + CURATOR_DELAY);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerNotScheduled.selector, operation));
        safe.execute(vifiGovernance, address(gate), data);
        assertEq(gate.rate(CCY), genesisRate);
        assertFalse(gate.isPending(CCY));
    }

    /// @dev Anyone holding a genuine older reading can publish it inside the Curator delay. It is in band,
    /// so it becomes the pending print, and a reset that reads only the stored print reverts. The Safe's one
    /// transaction publishes a fresh official proof first, so the reset adopts it inside the approved range,
    /// replaces the older reading, and that reading can never publish again.
    function test_resetAnchor_aFrontRunOlderProofBlocksABareResetButNotTheAtomicPublish() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        bytes memory preStep = abi.encode(proofFor(rateText(at(10_200)), uint32(t)));
        vm.warp(t + 1 hours);
        assertFalse(publish(CCY, at(13_000), t + 1 hours), "the step is refused by the band");
        bytes memory data = abi.encodeCall(IOracleGate.resetAnchor, (CCY, at(12_500), at(13_500)));
        safe.schedule(vifiGovernance, address(gate), data);
        vm.prank(guardian);
        gate.approveAnchorReset(CCY, at(12_500), at(13_500));

        uint64 executeAt = t + 1 hours + CURATOR_DELAY;
        vm.warp(executeAt - 10 minutes);
        oracle.publishRate(CCY, preStep);
        assertEq(gate.currencyState(CCY).pendingRate, at(10_200), "the older reading is pending");

        vm.warp(executeAt);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetPrintNotNewer.selector, t, t));
        safe.execute(vifiGovernance, address(gate), data);

        // The source drifted during the delay; the range the Curator approved covers it.
        bytes memory fresh = abi.encode(proofFor(rateText(at(13_050)), uint32(executeAt)));
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.AnchorReset(CCY, at(13_050), executeAt);
        safe.publishAndExecute(oracle, CCY, fresh, vifiGovernance, address(gate), data);
        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        assertEq(state.pendingRate, at(13_050));
        assertTrue(state.pendingReset);
        assertEq(state.moveAccumBps, guard.moveBudgetBps, "the reset holds the whole budget");

        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t, executeAt));
        oracle.publishRate(CCY, preStep);
        vm.warp(executeAt + gate.ACTIVATION_DELAY());
        assertEq(gate.rate(CCY), at(13_050));
    }

    /// @dev A delayed Curator that executes its scheduled reset with no Guardian approval standing reverts
    /// with the approval error, and the gate keeps its rate. The same schedule executes once the Guardian
    /// approves the range, as long as the approval is given inside its lapse before the execution.
    function test_resetAnchor_aDelayedCuratorNeedsTheGuardiansApprovalAtExecution() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertFalse(publish(CCY, at(13_000), t));
        bytes memory data = abi.encodeCall(IOracleGate.resetAnchor, (CCY, at(12_500), at(13_500)));
        safe.schedule(vifiGovernance, address(gate), data);
        vm.warp(t + CURATOR_DELAY);
        bytes memory fresh = abi.encode(proofFor(rateText(at(13_000)), uint32(t + CURATOR_DELAY)));

        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ResetNotApproved.selector, CCY));
        safe.publishAndExecute(oracle, CCY, fresh, vifiGovernance, address(gate), data);
        assertFalse(gate.isPending(CCY));
        assertEq(gate.rate(CCY), genesisRate);

        vm.prank(guardian);
        gate.approveAnchorReset(CCY, at(12_500), at(13_500));
        safe.publishAndExecute(oracle, CCY, fresh, vifiGovernance, address(gate), data);
        assertTrue(gate.isPending(CCY));
        assertEq(gate.currencyState(CCY).pendingRate, at(13_000));
        assertEq(gate.resetApproval(CCY).approvedAt, 0, "the approval is used up");
    }

    /// @dev The Guardian's approval does not bypass its veto: a scheduled reset the Guardian approved and then
    /// cancelled never executes.
    function test_resetAnchor_anApprovedResetStillFallsToTheGuardiansCancel() public {
        uint64 t = uint64(vm.getBlockTimestamp());
        assertFalse(publish(CCY, at(13_000), t));
        bytes memory data = abi.encodeCall(IOracleGate.resetAnchor, (CCY, at(12_500), at(13_500)));
        bytes32 operation = vifiGovernance.hashOperation(address(safe), address(gate), data);
        safe.schedule(vifiGovernance, address(gate), data);
        vm.startPrank(guardian);
        gate.approveAnchorReset(CCY, at(12_500), at(13_500));
        vifiGovernance.cancel(address(safe), address(gate), data);
        vm.stopPrank();

        vm.warp(t + CURATOR_DELAY);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerNotScheduled.selector, operation));
        safe.execute(vifiGovernance, address(gate), data);
        assertFalse(gate.isPending(CCY));
    }

    /// @dev Each signer holds only its own door: the Guardian cannot reset, the Curator cannot approve.
    function test_resetAnchor_noSignerHoldsBothDoors() public {
        vm.prank(guardian);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Oracle__NotAuthorized.selector, guardian, IOracleGate.resetAnchor.selector)
        );
        gate.resetAnchor(CCY, 0, type(uint256).max);

        vm.prank(address(safe));
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Oracle__NotAuthorized.selector, address(safe), IOracleGate.approveAnchorReset.selector
            )
        );
        gate.approveAnchorReset(CCY, 0, type(uint256).max);
    }
}

contract OracleZeroMoveHandler is Test {
    OracleGate internal immutable i_gate;
    bytes32 internal immutable i_currency;
    address internal immutable i_curator;
    uint256 public refreshes;

    constructor(OracleGate _gate, bytes32 _currency, address _curator) {
        i_gate = _gate;
        i_currency = _currency;
        i_curator = _curator;
    }

    function retune(uint256 bandSeed, uint256 budgetSeed) external {
        DataTypes.OracleGuardParams memory limits = i_gate.currencyState(i_currency).guard;
        limits.bandBps = uint64(bound(bandSeed, i_gate.BAND_BPS_MIN(), i_gate.BAND_BPS_MAX()));
        limits.moveBudgetBps =
            uint64(bound(budgetSeed, Math.max(limits.bandBps, i_gate.MOVE_BPS_MIN()), i_gate.MOVE_BPS_MAX()));
        vm.prank(i_curator);
        i_gate.setGuard(i_currency, limits);
    }

    function refresh(uint256 elapsedSeed) external {
        DataTypes.OracleGateState memory before = i_gate.currencyState(i_currency);
        uint64 publishedAt = uint64(vm.getBlockTimestamp() + bound(elapsedSeed, 1, 2 days));
        vm.warp(publishedAt);
        vm.mockCall(
            i_gate.zk(),
            abi.encodeCall(IOracleZk.latestPrint, (i_currency)),
            abi.encode(before.acceptedRate, publishedAt)
        );

        (bool accepted,,) = i_gate.poke(i_currency);
        DataTypes.OracleGateState memory afterRefresh = i_gate.currencyState(i_currency);
        assertTrue(accepted, "a newer unchanged print is accepted");
        assertEq(afterRefresh.acceptedAt, publishedAt);
        assertEq(afterRefresh.moveAccumBps, publishedAt < before.windowEnd ? before.moveAccumBps : 0);
        refreshes++;
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract OracleZeroMoveInvariantTest is OracleFixture {
    OracleZeroMoveHandler internal handler;
    uint256 internal anchor;

    function setUp() public {
        deployOracle();
        uint64 start = uint64(vm.getBlockTimestamp());
        assertTrue(publishLive(CCY, at(11_000), start));
        assertTrue(publishLive(CCY, at(12_100), uint64(vm.getBlockTimestamp())));
        gate.setMoveBudgetBps(CCY, 1_500);
        anchor = gate.rate(CCY);

        handler = new OracleZeroMoveHandler(gate, CCY, address(this));
        bytes4[] memory selectors = new bytes4[](2);
        selectors[0] = OracleZeroMoveHandler.refresh.selector;
        selectors[1] = OracleZeroMoveHandler.retune.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    function invariant_zeroMovePrintsStayFreshAndGuardStaysAdmissible() public view {
        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        assertEq(state.acceptedRate, anchor);
        assertFalse(gate.isStale(CCY));
        assertLe(state.guard.bandBps, state.guard.moveBudgetBps);
    }

    function afterInvariant() public view {
        assertGt(handler.refreshes(), 0, "the campaign refreshed the oracle");
    }
}

/// @notice Drives the gate through real OracleZk publications: prints in and out of band, in any order
/// newer than the gate's floor, pokes, waits across deadlines and windows, source rebinds, and Curator
/// resets to a step beyond the band.
/// @dev Every action is shaped so it cannot revert. The ghosts record what one step of the served rate
/// looked like, so the invariants can check it after the fact.
contract OraclePendingHandler is Test {
    uint256 internal constant BPS = 10_000;
    uint256 internal constant WITNESS_KEY = 0xA11CE;
    /// @dev Prints land within this many bps of the served rate, wider than the shipped 1,000 bps band.
    uint256 internal constant SPREAD_BPS = 1_500;
    /// @dev The largest step a reset takes, in bps of the served rate, so a long run keeps rates sane.
    uint256 internal constant MAX_STEP_BPS = 5_000;
    /// @dev A reset steps back towards genesis once the served rate is this many times away from it.
    uint256 internal constant DRIFT_LIMIT = 2;
    /// @dev The oldest print the handler publishes, in seconds; prints older than tauO are refused anyway.
    uint256 internal constant MAX_AGE = 2 hours;
    /// @dev The longest gap between the two prints of a pair, well inside the activation delay.
    uint256 internal constant MAX_GAP = 30 minutes;
    /// @dev The source age the handler's requests carry, and the most days back an in-age date may name: five
    /// whole days plus the print's own age stay under it. It equals the age the fixture binds, so a request carries
    /// the same age before and after a rebind.
    uint256 internal constant SOURCE_AGE = 8 days;
    uint256 internal constant MAX_DAYS_BACK = 5;
    /// @dev How far past the age a stale source's date may sit, in days.
    uint256 internal constant MAX_EXTRA_STALE_DAYS = 30;
    string internal constant ALT_REQUEST =
        '{"method":"GET","url":"https://www.centralbank.go.ke/api/v2/usd","responseMatches":[]}';

    OracleGate internal immutable i_gate;
    OracleZk internal immutable i_zk;
    Reclaim internal immutable i_verifier;
    bytes32 internal immutable i_currency;
    address internal immutable i_curator;
    address internal immutable i_guardian;
    uint256 internal immutable i_genesis;
    string internal s_url;
    string internal s_request;
    bool internal s_onAlt;
    uint256 internal s_resetRate;
    uint64 internal s_resetPublishedAt;

    uint256 public servedRate;
    uint64 public servedPublishedAt;
    uint256 public steps;
    uint256 public bandBreaches;
    uint256 public stepBacks;
    uint256 public replacements;
    uint256 public rejections;
    uint256 public rebinds;
    /// @dev The highest order floor the gate has reported, and how often it then reported a lower one. The
    /// second must stay zero.
    uint64 public highestFloor;
    uint256 public floorFalls;
    /// @dev Prints published carrying a source date earlier than the claim's own day, inside the age.
    uint256 public olderDated;
    /// @dev Proofs whose source record was past the age, refused with the age error.
    uint256 public staleRefusals;
    /// @dev Stale-source proofs that stored a print, moved the gate's floor or were refused for another reason. Must stay zero.
    uint256 public staleBreaches;
    uint256 public resets;
    uint256 public resetSteps;
    uint256 public resetMisses;
    /// @dev Guardian approvals given, by the approving actions and by the approved resets.
    uint256 public approvals;
    /// @dev Curator resets refused for want of a standing, fresh approval of their exact range.
    uint256 public refusedResets;
    /// @dev Curator resets that went through with no such approval standing. Must stay zero.
    uint256 public unapprovedResets;
    /// @dev Refused resets whose error was not the one the approval's state calls for. Must stay zero.
    uint256 public wrongRefusals;
    /// @dev Approved resets after which the approval still stood. Must stay zero.
    uint256 public reusableApprovals;

    constructor(
        OracleGate _gate,
        Reclaim _verifier,
        bytes32 _currency,
        address _curator,
        address _guardian,
        string memory _url,
        string memory _request
    ) {
        i_gate = _gate;
        i_zk = OracleZk(_gate.zk());
        i_verifier = _verifier;
        i_currency = _currency;
        i_curator = _curator;
        i_guardian = _guardian;
        s_url = _url;
        s_request = _request;
        (servedRate, servedPublishedAt) = _served();
        i_genesis = servedRate;
    }

    function publish(uint256 rateSeed, uint256 ageSeed) external {
        _publish(rateSeed, ageSeed, 0);
        _observe();
    }

    /// @dev A print signed now whose source record is up to MAX_DAYS_BACK days old, as after a weekend or holiday.
    function publishOlderDate(uint256 rateSeed, uint256 daysSeed) external {
        _publish(rateSeed, type(uint256).max, bound(daysSeed, 1, MAX_DAYS_BACK));
        olderDated++;
        _observe();
    }

    /// @dev A proof signed now whose source record is older than the age: it must be refused with the age
    /// error, store nothing and leave the gate's newest accepted print where it was.
    function publishStaleSource(uint256 rateSeed, uint256 extraSeed) external {
        uint64 publishedAt = _timeAboveFloor();
        uint256 printRate = servedRate * bound(rateSeed, BPS - SPREAD_BPS, BPS + SPREAD_BPS) / BPS;
        uint256 newestStaleDay = (vm.getBlockTimestamp() - SOURCE_AGE - 1) / 1 days;
        string memory staleDate = DateText.format((newestStaleDay - bound(extraSeed, 0, MAX_EXTRA_STALE_DAYS)) * 1 days);
        uint64 floor = i_gate.lastAcceptedPublishedAt(i_currency);
        (uint256 storedBefore,) = i_zk.latestPrint(i_currency);
        try i_zk.publishRate(i_currency, abi.encode(_proofOn(printRate, uint32(publishedAt), staleDate))) {
            staleBreaches++;
        } catch (bytes memory reason) {
            if (bytes4(reason) == Errors.OracleZk__SourceObservationTooOld.selector) staleRefusals++;
            else staleBreaches++;
        }
        (uint256 storedAfter,) = i_zk.latestPrint(i_currency);
        if (i_gate.lastAcceptedPublishedAt(i_currency) != floor || storedAfter != storedBefore) staleBreaches++;
        _observe();
    }

    /// @dev A print, then a newer reading a few minutes later, inside the first one's delay.
    function publishPair(uint256 rateSeed, uint256 newerRateSeed, uint256 gapSeed) external {
        _publish(rateSeed, type(uint256).max, 0);
        _observe();
        vm.warp(vm.getBlockTimestamp() + bound(gapSeed, 1, MAX_GAP));
        _publish(newerRateSeed, type(uint256).max, 0);
        _observe();
    }

    function _publish(uint256 rateSeed, uint256 ageSeed, uint256 daysBack) internal {
        uint64 floor = i_gate.lastAcceptedPublishedAt(i_currency);
        if (vm.getBlockTimestamp() <= floor) vm.warp(uint256(floor) + 1);
        // Mostly fresh prints: no older than MAX_AGE, and always newer than the floor.
        uint256 oldest = Math.max(uint256(floor) + 1, vm.getBlockTimestamp() - MAX_AGE);
        uint64 publishedAt = uint64(bound(ageSeed, oldest, vm.getBlockTimestamp()));
        uint256 printRate = servedRate * bound(rateSeed, BPS - SPREAD_BPS, BPS + SPREAD_BPS) / BPS;
        DataTypes.OracleGateState memory before = i_gate.currencyState(i_currency);
        bool replacing = before.pendingRate != 0 && vm.getBlockTimestamp() < before.pendingDeadline;

        i_zk.publishRate(i_currency, abi.encode(_proofDated(printRate, uint32(publishedAt), daysBack)));

        if (i_gate.lastAcceptedPublishedAt(i_currency) != publishedAt) rejections++;
        else if (replacing && i_gate.currencyState(i_currency).pendingRate != 0) replacements++;
    }

    function poke() external {
        i_gate.poke(i_currency);
        _observe();
    }

    function wait(uint256 seed) external {
        vm.warp(vm.getBlockTimestamp() + bound(seed, 1, 6 hours));
        _observe();
    }

    function rebind() external {
        DataTypes.OracleGateState memory before = i_gate.currencyState(i_currency);
        // A rebind deletes a reset still inside its delay, so that reset can never be served.
        if (before.pendingReset && vm.getBlockTimestamp() < before.pendingDeadline) s_resetPublishedAt = 0;
        s_onAlt = !s_onAlt;
        bytes32 hash = keccak256(bytes(s_onAlt ? ALT_REQUEST : s_request));
        vm.prank(i_curator);
        i_gate.bindProofRequest(
            i_currency,
            DataTypes.RateProofRequestParams(
                address(i_verifier), DataTypes.SourceDateFormat.MonthNameDayYear, uint64(SOURCE_AGE), s_url, hash
            )
        );
        rebinds++;
        _observe();
    }

    /// @dev The source steps beyond the band of the served rate, the Guardian approves a range around that
    /// print, and the Curator adopts the proof in the same transaction, the way the Safes batch the two.
    function reset(uint256 stepSeed, uint256 directionSeed) external {
        _approvedReset(stepSeed, directionSeed);
        _observe();
    }

    /// @dev The Guardian approves an arbitrary range and no reset follows, so approvals stand, lapse and
    /// are replaced between the resets.
    function approveOnly(uint256 minSeed, uint256 maxSeed) external {
        uint256 minPrint = bound(minSeed, 0, i_gate.RATE_CEILING());
        uint256 maxPrint = bound(maxSeed, minPrint, i_gate.RATE_CEILING());
        vm.prank(i_guardian);
        i_gate.approveAnchorReset(i_currency, minPrint, maxPrint);
        approvals++;
    }

    /// @dev The source steps beyond the band and the Curator tries to adopt it without the Guardian's
    /// approval: with whatever approval stands (none, or one for another range), with one that has
    /// lapsed, and with one a reset has already used up. Each attempt must be refused with the error the
    /// approval's state calls for, and the rate must not move.
    function resetUnapproved(uint256 stepSeed, uint256 directionSeed, uint256 kindSeed) external {
        uint256 kind = kindSeed % 4;
        if (kind == 1) {
            // An approval one wei off the print the Curator then names.
            (uint256 preview,) = _step(stepSeed, directionSeed);
            vm.prank(i_guardian);
            i_gate.approveAnchorReset(i_currency, preview + 1, preview + 1);
            approvals++;
        } else if (kind == 2) {
            // A wide approval that lapses before the Curator acts.
            uint256 ceiling = i_gate.RATE_CEILING();
            vm.prank(i_guardian);
            i_gate.approveAnchorReset(i_currency, 1, ceiling);
            approvals++;
            vm.warp(vm.getBlockTimestamp() + i_gate.RESET_APPROVAL_LAPSE());
        }
        uint256 printRate;
        if (kind == 3) {
            // The first reset is approved and uses its approval up; the second has none.
            printRate = _approvedReset(stepSeed, directionSeed);
            _observe();
            vm.warp(vm.getBlockTimestamp() + 1);
        }
        uint64 publishedAt = _timeAboveFloor();
        if (kind != 3) (printRate,) = _step(stepSeed, directionSeed);
        i_zk.publishRate(i_currency, abi.encode(_proof(printRate, uint32(publishedAt))));

        bytes4 expected = _expectedRefusal(printRate, printRate);
        // A matching, fresh approval is a legitimate reset, which reset() drives.
        if (expected != bytes4(0)) {
            vm.prank(i_curator);
            try i_gate.resetAnchor(i_currency, printRate, printRate) {
                unapprovedResets++;
            } catch (bytes memory reason) {
                refusedResets++;
                if (bytes4(reason) != expected) wrongRefusals++;
            }
        }
        _observe();
    }

    /// @dev Approves a range around a print beyond the band, publishes it and resets to it. Afterwards the
    /// approval must be used up.
    function _approvedReset(uint256 stepSeed, uint256 directionSeed) internal returns (uint256 printRate) {
        uint64 publishedAt = _timeAboveFloor();
        (printRate,) = _step(stepSeed, directionSeed);
        uint256 slack = uint256(keccak256(abi.encode(stepSeed, directionSeed))) % (printRate / 10);
        i_zk.publishRate(i_currency, abi.encode(_proof(printRate, uint32(publishedAt))));
        vm.prank(i_guardian);
        i_gate.approveAnchorReset(i_currency, printRate - slack, printRate + slack);
        approvals++;
        vm.prank(i_curator);
        i_gate.resetAnchor(i_currency, printRate - slack, printRate + slack);
        if (i_gate.resetApproval(i_currency).approvedAt != 0) reusableApprovals++;
        (s_resetRate, s_resetPublishedAt) = (printRate, publishedAt);
        resets++;
    }

    /// @dev A print beyond the band of the served rate, so the band alone refuses it; a reset towards genesis
    /// once the served rate has drifted far from it.
    function _step(uint256 stepSeed, uint256 directionSeed) internal view returns (uint256 printRate, bool rises) {
        uint256 live = i_gate.rate(i_currency);
        uint256 bandBps = i_gate.currencyState(i_currency).guard.bandBps;
        rises = live < i_genesis / DRIFT_LIMIT || (live <= i_genesis * DRIFT_LIMIT && directionSeed % 2 == 0);
        uint256 stepBps = bound(stepSeed, bandBps + 1, MAX_STEP_BPS);
        printRate = rises ? live * (BPS + stepBps) / BPS : live * (BPS - stepBps) / BPS;
    }

    /// @dev Moves now past the newest accepted print's signed time, and returns it as the next print's time.
    function _timeAboveFloor() internal returns (uint64) {
        uint64 floor = i_gate.lastAcceptedPublishedAt(i_currency);
        if (vm.getBlockTimestamp() <= floor) vm.warp(uint256(floor) + 1);
        return uint64(vm.getBlockTimestamp());
    }

    /// @dev The error selector a reset to this range must revert with given the approval that stands, or
    /// zero when the approval would let it through.
    function _expectedRefusal(uint256 minPrint, uint256 maxPrint) internal view returns (bytes4) {
        DataTypes.OracleResetApproval memory approval = i_gate.resetApproval(i_currency);
        if (approval.approvedAt == 0) return Errors.OracleGate__ResetNotApproved.selector;
        if (vm.getBlockTimestamp() - approval.approvedAt >= i_gate.RESET_APPROVAL_LAPSE()) {
            return Errors.OracleGate__ResetApprovalExpired.selector;
        }
        if (approval.minPrint != minPrint || approval.maxPrint != maxPrint) {
            return Errors.OracleGate__ResetApprovalRangeMismatch.selector;
        }
        return bytes4(0);
    }

    /// @dev Records one step of the served rate: an ordinary step must stay within one band of the rate it
    /// replaced, a reset must land on the print it adopted, and no step may move back in publication time.
    /// The order floor must not fall on any action.
    function _observe() internal {
        uint64 floor = i_gate.lastAcceptedPublishedAt(i_currency);
        if (floor < highestFloor) floorFalls++;
        else highestFloor = floor;
        (uint256 rate, uint64 publishedAt) = _served();
        if (publishedAt < servedPublishedAt) stepBacks++;
        if (rate != servedRate) {
            steps++;
            if (s_resetPublishedAt != 0 && publishedAt == s_resetPublishedAt) {
                resetSteps++;
                if (rate != s_resetRate) resetMisses++;
            } else {
                uint256 deviation = rate > servedRate ? rate - servedRate : servedRate - rate;
                uint64 bandBps = i_gate.currencyState(i_currency).guard.bandBps;
                if (deviation > Math.mulDiv(servedRate, bandBps, BPS)) bandBreaches++;
            }
        }
        (servedRate, servedPublishedAt) = (rate, publishedAt);
    }

    function _served() internal view returns (uint256 rate, uint64 publishedAt) {
        DataTypes.OracleGateState memory state = i_gate.currencyState(i_currency);
        if (state.pendingRate != 0 && vm.getBlockTimestamp() >= state.pendingDeadline) {
            return (state.pendingRate, state.pendingPublishedAt);
        }
        return (state.acceptedRate, state.acceptedPublishedAt);
    }

    function _proof(uint256 rate, uint32 timestamp) internal view returns (Reclaim.Proof memory) {
        return _proofDated(rate, timestamp, 0);
    }

    /// @dev A proof whose source record is the day `daysBack` days before the claim's own day.
    function _proofDated(uint256 rate, uint32 timestamp, uint256 daysBack)
        internal
        view
        returns (Reclaim.Proof memory)
    {
        return _proofOn(rate, timestamp, DateText.format(timestamp - daysBack * 1 days));
    }

    function _proofOn(uint256 rate, uint32 timestamp, string memory date)
        internal
        view
        returns (Reclaim.Proof memory proof)
    {
        string memory context =
            string.concat('{"extractedParameters":{"rate":"', _rateText(rate), '","date":"', date, '"}}');
        proof.claimInfo = Claims.ClaimInfo("http", s_onAlt ? ALT_REQUEST : s_request, context);
        proof.signedClaim.claim = Claims.CompleteClaimData({
            identifier: Claims.hashClaimInfo(proof.claimInfo),
            owner: address(this),
            timestampS: timestamp,
            epoch: i_verifier.currentEpoch()
        });
        bytes memory content = Claims.serialise(proof.signedClaim.claim);
        bytes32 digest = keccak256(
            abi.encodePacked("\x19Ethereum Signed Message:\n", StringUtils.uint2str(content.length), content)
        );
        (uint8 v, bytes32 r, bytes32 sig) = vm.sign(WITNESS_KEY, digest);
        proof.signedClaim.signatures = new bytes[](1);
        proof.signedClaim.signatures[0] = abi.encodePacked(r, sig, v);
    }

    function _rateText(uint256 wad) internal pure returns (string memory) {
        bytes memory fraction = bytes(vm.toString(wad % 1e18 + 1e18));
        bytes memory digits = new bytes(18);
        for (uint256 i = 0; i < 18; i++) {
            digits[i] = fraction[i + 1];
        }
        return string.concat(vm.toString(wad / 1e18), ".", string(digits));
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract OraclePendingInvariantTest is OracleFixture {
    OraclePendingHandler internal handler;
    address internal curator;
    address internal guardian;

    function setUp() public {
        curator = makeAddr("curator");
        guardian = makeAddr("guardian");
        VifiGovernance.Appointment memory appointment = VifiGovernance.Appointment({
            admin: address(this), owner: address(this), curator: curator, allocator: address(this), guardian: guardian
        });
        VifiGovernance roles = new VifiGovernance(appointment, VifiGovernance.Delays({curator: 0, grant: 0}), 7 days);
        deployOracleUnder(roles);
        bytes4[] memory curated = new bytes4[](2);
        curated[0] = IOracleGate.bindProofRequest.selector;
        curated[1] = IOracleGate.resetAnchor.selector;
        roles.setTargetFunctionRole(address(gate), curated, roles.CURATOR_ROLE());
        bytes4[] memory guarded = new bytes4[](1);
        guarded[0] = IOracleGate.approveAnchorReset.selector;
        roles.setTargetFunctionRole(address(gate), guarded, roles.GUARDIAN_ROLE());

        handler = new OraclePendingHandler(gate, verifier, CCY, curator, guardian, url, request);
        bytes4[] memory selectors = new bytes4[](10);
        selectors[8] = OraclePendingHandler.publishOlderDate.selector;
        selectors[9] = OraclePendingHandler.publishStaleSource.selector;
        selectors[0] = OraclePendingHandler.publish.selector;
        selectors[1] = OraclePendingHandler.publishPair.selector;
        selectors[2] = OraclePendingHandler.poke.selector;
        selectors[3] = OraclePendingHandler.wait.selector;
        selectors[4] = OraclePendingHandler.rebind.selector;
        selectors[5] = OraclePendingHandler.reset.selector;
        selectors[6] = OraclePendingHandler.approveOnly.selector;
        selectors[7] = OraclePendingHandler.resetUnapproved.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    function invariant_aWindowNeverSpendsMoreThanItsBudget() public view {
        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        assertLe(state.moveAccumBps, state.guard.moveBudgetBps);
    }

    /// @dev An ordinary activation moves the served rate by at most one band. A reset is the one exception:
    /// it may move by any amount, onto the proven print it adopted.
    function invariant_oneActivationMovesTheLiveRateByAtMostOneBand() public view {
        assertEq(handler.bandBreaches(), 0, "an ordinary served step passed the band");
        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        if (state.pendingRate == 0 || state.pendingReset) return;
        uint256 live = state.acceptedRate;
        uint256 deviation = state.pendingRate > live ? state.pendingRate - live : live - state.pendingRate;
        assertLe(deviation, Math.mulDiv(live, state.guard.bandBps, 10_000), "the pending print is in band");
        assertEq(state.pendingChargeBps, Math.mulDiv(deviation, 10_000, live, Math.Rounding.Ceil));
    }

    /// @dev No rate moves beyond the band without a Guardian approval. A Curator reset with no standing,
    /// fresh approval of its exact range is always refused with the error that approval's state calls for.
    /// An approved reset uses its approval up, and every served reset is one the Guardian approved.
    function invariant_noResetMovesTheRateWithoutAnApproval() public view {
        assertEq(handler.unapprovedResets(), 0, "a reset went through without an approval");
        assertEq(handler.wrongRefusals(), 0, "a refusal named the wrong approval error");
        assertEq(handler.reusableApprovals(), 0, "an approval survived its reset");
        assertLe(handler.resetSteps(), handler.resets(), "a reset step was served without an approved reset");
        assertLe(handler.resets(), handler.approvals(), "more resets than approvals");
    }

    /// @dev A proof whose source record is past the age never stores a print or moves the gate's floor.
    function invariant_aStaleSourceNeverStoresOrAdvancesAPrint() public view {
        assertEq(handler.staleBreaches(), 0, "a stale source was stored, advanced the floor or failed unexpectedly");
    }

    function invariant_theLiveRateNeverGoesBackInPublicationTime() public view {
        assertEq(handler.stepBacks(), 0, "the served rate moved back in publication time");
        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        if (state.pendingRate != 0) assertGt(state.pendingPublishedAt, state.acceptedPublishedAt);
    }

    /// @dev The signed time a new proof must pass never goes down, so a print the gate accepted is never
    /// published again, a print a rebind dropped included.
    function invariant_theOrderFloorNeverFalls() public view {
        assertEq(handler.floorFalls(), 0, "the order floor fell");
    }

    /// @dev A served reset is the print it adopted. While it waits it records no charge of its own to give
    /// back, and its window's total is the whole budget, which nothing lowers before it goes live.
    function invariant_aResetLandsOnItsPrintAndHoldsTheBudget() public view {
        assertEq(handler.resetMisses(), 0, "a served reset is not the print it adopted");
        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        if (!state.pendingReset) return;
        assertGt(state.pendingRate, 0);
        assertEq(state.pendingChargeBps, 0);
        assertEq(state.pendingChargeWindowEnd, 0);
        assertEq(state.moveAccumBps, state.guard.moveBudgetBps, "a pending reset holds the whole budget");
    }

    /// @dev A random run need not reach every path: a rebind drops a pending print, and a spent window refuses
    /// moves. So each run ends with one pass of the handler's own actions down every path, from wherever the
    /// run left the gate, and the invariants are checked after each action.
    function afterInvariant() public {
        uint256 steps = handler.steps();
        uint256 replacements = handler.replacements();
        uint256 rejections = handler.rejections();
        uint256 rebinds = handler.rebinds();
        uint256 resets = handler.resets();
        uint256 resetSteps = handler.resetSteps();

        handler.rebind();
        _checkInvariants();
        // A print with an older source date, then proofs whose source record is past the age: the stale ones are
        // refused and change nothing.
        uint256 olderDated = handler.olderDated();
        uint256 staleRefusals = handler.staleRefusals();
        handler.publishOlderDate(10_000, 3);
        _checkInvariants();
        handler.publishStaleSource(10_000, 0);
        _checkInvariants();
        handler.publishStaleSource(10_000, type(uint256).max);
        _checkInvariants();
        // 15% below the served rate, outside the shipped 1,000 bps band.
        handler.publish(8_500, type(uint256).max);
        _checkInvariants();
        // Waits out the move window, so a budget the run spent cannot refuse the pair below.
        while (vm.getBlockTimestamp() < gate.currencyState(CCY).windowEnd) {
            handler.wait(type(uint256).max);
            _checkInvariants();
        }
        // A print 5% above the served rate, then a 2.5% one a second later that replaces it.
        handler.publishPair(10_500, 10_250, 1);
        _checkInvariants();
        // Past the first print's deadline the replacement is the served rate.
        handler.wait(gate.ACTIVATION_DELAY());
        _checkInvariants();
        handler.poke();
        _checkInvariants();
        // A print 2.5% above the served rate is still pending when the source is rebound, so the rebind drops it.
        handler.publish(10_250, type(uint256).max);
        _checkInvariants();
        assertTrue(gate.isPending(CCY), "a print is pending for the rebind to drop");
        handler.rebind();
        _checkInvariants();
        // A step of 30% beyond the served rate, adopted by a reset, served after its own delay, then committed.
        handler.reset(3_000, 0);
        _checkInvariants();
        handler.wait(gate.ACTIVATION_DELAY());
        _checkInvariants();
        handler.poke();
        _checkInvariants();
        // The Curator alone, each time against the approval approveOnly just left: kind 0 a standing approval
        // for another range, kind 1 one a wei off the print, kind 2 one that has lapsed, kind 3 a used-up one,
        // which reads as no approval.
        uint256 refusedResets = handler.refusedResets();
        for (uint256 kind = 0; kind < 4; kind++) {
            handler.approveOnly(kind, kind + 1);
            _checkInvariants();
            handler.resetUnapproved(3_000, kind, kind);
            _checkInvariants();
        }

        // Each path is reached from this run's end state, not only somewhere in the campaign.
        assertGt(handler.steps(), steps, "the run moved the served rate");
        assertGt(handler.replacements(), replacements, "the run replaced a pending print");
        assertGt(handler.rejections(), rejections, "the run saw a refused print");
        assertGt(handler.rebinds(), rebinds, "the run rebound the source");
        assertEq(handler.olderDated(), olderDated + 1, "the run published an older-dated print");
        assertEq(handler.staleRefusals(), staleRefusals + 2, "the run refused two stale sources");
        assertGt(handler.resets(), resets, "the run reset the anchor");
        assertGt(handler.resetSteps(), resetSteps, "the run served a reset");
        assertEq(handler.refusedResets(), refusedResets + 4, "the Curator alone was refused four times");
    }

    function _checkInvariants() internal view {
        invariant_aWindowNeverSpendsMoreThanItsBudget();
        invariant_oneActivationMovesTheLiveRateByAtMostOneBand();
        invariant_noResetMovesTheRateWithoutAnApproval();
        invariant_theLiveRateNeverGoesBackInPublicationTime();
        invariant_aResetLandsOnItsPrintAndHoldsTheBudget();
        invariant_aStaleSourceNeverStoresOrAdvancesAPrint();
        invariant_theOrderFloorNeverFalls();
    }
}
