// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {OracleFixture} from "test/utils/OracleFixture.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

contract OracleGateTest is OracleFixture {
    function setUp() public {
        deployOracle();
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

        string memory context = '{"extractedParameters":{"rate":"129.35"}}';
        oracle.publishRate(CCY, abi.encode(signedProof("http", moved, context, uint32(block.timestamp))));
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
        uint64 timestamp = uint64(block.timestamp);
        assertTrue(publish(CCY, at(11_000), timestamp));
        assertEq(gate.rate(CCY), at(11_000));
        assertEq(_state().moveAccumBps, 1_000);
        vm.warp(uint256(timestamp) + guard.tauStale + 1);
        assertTrue(gate.isStale(CCY));
        assertTrue(publish(CCY, at(11_000), timestamp + guard.tauStale + 1));
        assertFalse(gate.isStale(CCY));
    }

    function test_poke_returnsTheAcceptedRateAndWindowTotal() public {
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintAccepted(CCY, at(10_500), uint64(block.timestamp), 500);
        assertTrue(publish(CCY, at(10_500), uint64(block.timestamp)));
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
        uint64 start = uint64(block.timestamp);
        assertTrue(publish(CCY, at(11_000), start));
        vm.warp(uint256(start) + 1);
        assertTrue(publish(CCY, at(12_100), start + 1));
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
        uint64 start = uint64(block.timestamp);
        assertTrue(publish(CCY, at(11_000), start));
        vm.warp(uint256(start) + 1);
        assertTrue(publish(CCY, at(12_100), start + 1));
        vm.warp(uint256(start) + 2);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, at(13_310));
        assertFalse(publish(CCY, at(13_310), start + 2));
        assertEq(gate.rate(CCY), at(12_100));
        assertEq(_state().moveAccumBps, 2_000);
    }

    function test_poke_refreshesAnUnchangedPrintAfterBudgetRetune() public {
        uint64 start = uint64(block.timestamp);
        assertTrue(publish(CCY, at(11_000), start));
        vm.warp(start + 1);
        assertTrue(publish(CCY, at(12_100), start + 1));
        uint64 end = _state().windowEnd;
        gate.setMoveBudgetBps(CCY, 1_500);
        assertEq(_state().moveAccumBps, 2_000);

        vm.warp(start + 2);
        assertTrue(publish(CCY, at(12_100), start + 2), "unchanged print should refresh");
        DataTypes.OracleGateState memory refreshed = _state();
        assertEq(refreshed.acceptedAt, start + 2);
        assertEq(refreshed.acceptedPublishedAt, start + 2);
        assertEq(refreshed.moveAccumBps, 2_000);
        assertEq(refreshed.windowEnd, end);

        vm.warp(start + 3);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.MOVE_BUDGET, at(12_101));
        assertFalse(publish(CCY, at(12_101), start + 3));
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
    /// re-judges the same proven print without a new proof.
    function test_poke_reJudgesARejectedPrintAfterRetune() public {
        assertFalse(publish(CCY, at(11_500), uint64(block.timestamp)));
        gate.setBandBps(CCY, 2_000);
        vm.prank(address(0xBEEF));
        (bool accepted,,) = gate.poke(CCY);
        assertTrue(accepted);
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
        assertTrue(publish(CCY, offered, uint64(block.timestamp)));
        assertEq(gate.rate(CCY), offered);
    }

    function test_fuzz_poke_freshBudgetCoversTheBand(uint256 bandSeed, uint256 budgetSeed, uint256 rateSeed, bool rises)
        public
    {
        DataTypes.OracleGuardParams memory limits = guard;
        limits.bandBps = uint64(bound(bandSeed, gate.BAND_BPS_MIN(), gate.BAND_BPS_MAX()));
        limits.moveBudgetBps =
            uint64(bound(budgetSeed, Math.max(limits.bandBps, gate.MOVE_BPS_MIN()), gate.MOVE_BPS_MAX()));
        uint256 anchorRate = bound(rateSeed, 1e18, 10_000e18);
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

    function test_poke_gas() public {
        oracle.publishRate(CCY, abi.encode(proofFor(rateText(at(11_500)), uint32(block.timestamp))));
        gate.setBandBps(CCY, 2_000);
        gate.poke(CCY);
        vm.snapshotGasLastCall("OracleGate.poke");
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
        assertTrue(publish(CCY, at(11_000), start));
        vm.warp(start + 1);
        assertTrue(publish(CCY, at(12_100), start + 1));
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
