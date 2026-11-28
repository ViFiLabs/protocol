// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Pins an accepted state: a holder cycling one thin currency's theta keeps the vault's gate shut
/// with no termination due, so `deposit`, `mint` and `fulfillEpoch` are refused (liveness loss only).
/// Governance ends it by terminating that currency. These tests pass on purpose
contract ThetaGateCycleTest is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    /// @dev The actor's USDC: enough circulating FT to take theta under the 5% floor
    uint256 internal constant DIP_IN = 1_000_000e6;
    /// @dev A trade far too small to move theta, used to show VARQ stays open under the gate
    uint256 internal constant SMALL_TRADE = 1_000e6;

    /// @dev Timeline, seconds, with a 7-day grace window (604,800 s, half = 302,400 s).
    /// The first stretch below ends one hour short of the window, so the saved total is 601,200
    uint256 internal constant FIRST_BELOW = 7 days - 1 hours;
    /// @dev A stretch above runs the saved total down by ceil(594,000 / 2) = 297,000 to 304,200,
    /// still at or above half the window, so the record alone holds the gate
    uint256 internal constant ABOVE = 7 days - 3 hours;
    /// @dev A later stretch below adds 297,000 and takes the total back to 601,200, under the window
    uint256 internal constant REPEAT_BELOW = 297_000;
    uint256 internal constant CYCLES = 3;

    /// @dev The test's own clock. Under via-IR a read of `block.timestamp` inside one test call can be
    /// folded to its first value, so every warp goes through `_warpBy` and every time read uses `clock`
    uint256 internal clock;
    uint256 internal blk;

    MetaVifi internal meta;
    VifiUSDC internal vault;
    TestSwapper internal router; // the actor's wallet and router
    bytes32 internal id;
    uint64 internal eligible;

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vault = new VifiUSDC(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(type(uint256).max, 2_000, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        vault.setFees(25, 25, 0, 0);

        id = _createCurrency("NGN", GAMMA_20BPS);
        clock = block.timestamp;
        blk = block.number;
        assertFalse(meta.terminationPending(), "setup: the gate is open before the actor acts");
    }

    /// @notice The actor dips, lifts before the window, and re-dips while the saved record still holds
    /// the gate. The gate stays shut for more than five grace windows, theta sits above the floor for
    /// two thirds of that time, and the permissionless door never closes the currency. A redemption
    /// request and a VARQ trade still work under the gate
    function test_terminationPending_staysShutWhileThetaIsCycled() public {
        uint256 start = clock;
        _dip();
        _queueRedemption();

        _hold(FIRST_BELOW, true);
        _lift();
        _runCycles(CYCLES);

        assertGt(clock - start, 5 * GRACE_WINDOW, "the hold did not outlast five grace windows");
        assertFalse(meta.currency(id).terminated, "the currency was terminated during the hold");
        assertTrue(meta.terminationPending(), "the gate reopened at the end of the hold");
        assertEq(vault.maxDeposit(makeAddr("depositor")), 0, "a deposit could land at the end of the hold");
        assertEq(vault.maxMint(makeAddr("depositor")), 0, "a mint could land at the end of the hold");
        _assertStrikeRefused();
        (,,, uint256 price,,) = vault.epochAt(1);
        assertEq(price, 0, "the queued epoch was priced during the hold");

        uint256 shares = vault.balanceOf(lp) / 4;
        vm.prank(lp);
        assertGt(vault.requestRedeem(shares, lp, lp), 0, "a redemption request was refused under the gate");

        uint256 ftOut = router.expansion(id, SMALL_TRADE, address(router));
        assertGt(ftOut, 0, "VARQ expansion was refused under the gate");
        assertGt(router.contraction(id, ftOut, address(router)), 0, "VARQ contraction was refused under the gate");
        assertTrue(meta.terminationPending(), "the gate opened on a small VARQ round trip");
    }

    /// @notice Control: the same first dip and lift with no re-dip. The record runs under half the
    /// window and the queued epoch is priced, so the re-dips are what hold the gate
    function test_terminationPending_reopensWhenTheCycleStops() public {
        _dip();
        _queueRedemption();
        _hold(FIRST_BELOW, true);
        _lift();

        _warpBy(ABOVE);
        assertTrue(meta.terminationPending(), "control: the saved record did not hold the gate after the lift");

        // 601,200 - ceil(e / 2) < 302,400 once e > 597,600
        _warpBy(2 hours);
        assertGe(meta.theta(id), THETA_MIN, "control: theta is not above the floor");
        assertFalse(meta.terminationPending(), "control: the gate stayed shut without a re-dip");
        vault.fulfillEpoch();
        (,,, uint256 price,,) = vault.epochAt(1);
        assertGt(price, 0, "control: the queued epoch was not priced once the gate reopened");
        assertFalse(meta.currency(id).terminated, "control: the currency was terminated");
    }

    /// @notice A Guardian co-sign and a Curator `declareTermination` close the cycled currency, which
    /// stops it holding the gate, and the queued epoch is priced
    function test_declareTermination_endsAHeldGateAfterACosign() public {
        _dip();
        _queueRedemption();
        _hold(FIRST_BELOW, true);
        _lift();
        _runCycles(1);
        assertTrue(meta.terminationPending(), "setup: the cycle did not hold the gate");
        _assertStrikeRefused();

        address guardian = makeAddr("guardian");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        vm.prank(guardian);
        meta.cosignTermination(id);
        assertTrue(meta.terminationPending(), "the co-sign alone must keep the gate shut");

        address curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        vm.prank(curator);
        keeper.declareTermination(id);

        assertTrue(meta.currency(id).terminated, "the currency was not closed");
        assertFalse(meta.terminationPending(), "a closed currency still holds the gate");
        vault.fulfillEpoch();
        (,,, uint256 price,,) = vault.epochAt(1);
        assertGt(price, 0, "the queued epoch was not priced once the currency closed");
    }

    /*  helpers  */

    function _createCurrency(string memory name, uint256 gamma) internal returns (bytes32) {
        address rateSource = _gateFor(name);
        ssAMMHook hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: name,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    /// @dev Each cycle is a stretch above, a re-dip and a lift
    function _runCycles(uint256 count) internal {
        for (uint256 i = 0; i < count; i++) {
            _hold(ABOVE, false);
            _dip();
            _hold(REPEAT_BELOW, true);
            _lift();
        }
    }

    /// @dev The actor expands its whole USDC balance and holds the FT, taking theta under the floor
    function _dip() internal {
        uint256 bal = IERC20(Addresses.USDC).balanceOf(address(router));
        if (bal == 0) {
            fundUSDC(address(router), DIP_IN);
            bal = DIP_IN;
        }
        router.expansion(id, bal, address(router));
        assertLt(meta.theta(id), THETA_MIN, "the dip did not take theta under the floor");
        assertTrue(meta.terminationPending(), "the dip did not shut the gate");
        assertEq(vault.maxDeposit(makeAddr("depositor")), 0, "a deposit could land during the dip");
    }

    /// @dev The actor contracts all of its FT back to USDC, lifting theta over the floor
    function _lift() internal {
        uint256 ft = IERC20(address(meta.currency(id).ft)).balanceOf(address(router));
        router.contraction(id, ft, address(router));
        assertGe(meta.theta(id), THETA_MIN, "the lift did not restore theta above the floor");
        assertTrue(meta.terminationPending(), "the saved record did not hold the gate after the lift");
    }

    /// @dev A holder queues half its shares; requests stay open under the gate
    function _queueRedemption() internal {
        uint256 shares = vault.balanceOf(lp) / 2;
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, eligible,,,,) = vault.epochAt(1);
    }

    function _warpBy(uint256 dt) internal {
        clock += dt;
        vm.warp(clock);
        blk += 1;
        vm.roll(blk);
    }

    /// @dev Advances `duration` in three steps: one hour in, the midpoint and the end of the phase.
    /// At each step an honest watcher calls the permissionless door, and the gate must still be shut
    /// with no termination. The end of a phase is where the clock is closest to its limit: in a dip the
    /// net breach is one hour short of the window, and in a lift the record is just above half of it
    function _hold(uint256 duration, bool below) internal {
        uint256 end = clock + duration;
        uint256[3] memory at = [clock + 1 hours, clock + duration / 2, end];
        for (uint256 i = 0; i < 3; i++) {
            _warpBy(at[i] - clock);

            if (below) assertLt(meta.theta(id), THETA_MIN, "theta left the floor during a held dip");
            else assertGe(meta.theta(id), THETA_MIN, "theta fell under the floor during a stretch above");

            (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
            assertTrue(outcome != DataTypes.ThetaOutcome.Closed, "the permissionless door closed the currency");
            assertFalse(meta.currency(id).terminated, "the currency was terminated during the hold");
            assertTrue(meta.terminationPending(), "the share gate opened during the hold");
            if (clock >= eligible) _assertStrikeRefused();
        }
    }

    function _assertStrikeRefused() internal {
        try vault.fulfillEpoch() {
            assertTrue(false, "fulfillEpoch priced the queue during the hold");
        } catch (bytes memory err) {
            assertEq(
                keccak256(err),
                keccak256(abi.encodeWithSelector(Errors.Vault__TerminationPending.selector)),
                "fulfillEpoch reverted for a reason other than the pending-termination gate"
            );
        }
    }
}
