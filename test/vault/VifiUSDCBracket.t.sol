// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ContractionFixture} from "test/Contraction.t.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice What a redeemer gains by bracketing fulfillEpoch with an expansion and a contraction, at the
/// committed vault configuration: NGN registered at gamma = 0 (the launch gamma is 20 bps), the committed vault
/// fees and the committed epoch timings
/// @dev fulfillEpoch is permissionless, so the redeemer picks the block the epoch is struck in. The core's NAV
/// prices circulating fiat at its gross exit value, which is what a contraction pays for it, so moving the pool
/// before the strike moves no share price. These tests measure that on a Base fork, for the audit's bracket and
/// for the mirror bracket that exits fiat another holder left outstanding, and fail if a bracket ever pays.
contract VifiUSDCBracketTest is ContractionFixture {
    VifiUSDC internal vault;
    bytes32 internal id;

    address internal stayer = makeAddr("stayer");
    address internal redeemer = makeAddr("redeemer");
    address internal holder = makeAddr("holder");

    uint256 internal stayerShares;
    uint256 internal redeemerShares;
    uint256 internal holderFt;

    /// @dev The fixture's setUp with the real vault in place of the lp stand-in. The vault takes its epoch
    /// timings and fees from config.toml.
    function setUp() public override {
        ForkFixture.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        string memory toml = vm.readFile("config.toml");
        (uint64 cooldown, uint64 epochLength) = Deploy.vaultEpochs(toml);
        vault = newVault(address(meta), Addresses.USDC, address(governance), cooldown, epochLength);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        (uint16 entry, uint16 exit_, uint16 mgmt, uint16 perf) = Deploy.vaultFees(toml);
        vault.setFees(entry, exit_, mgmt, perf);
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    /// @dev Two holders put the float in, then NGN is created out of it. The genesis draws 90,000 USDC from
    /// the float, so the two deposits must total at least 100,000.
    /// @dev A third holder then expands displaceUsdc, if any, and keeps the fiat: the pool sits away from
    /// where it opened, as it does whenever anyone holds fiat.
    function _world(uint256 stayerUsdc, uint256 redeemerUsdc, uint256 displaceUsdc) internal {
        stayerShares = _depositInto(stayer, stayerUsdc);
        redeemerShares = _depositInto(redeemer, redeemerUsdc);
        id = _createCurrency("NGN", PROVISION);
        holderFt = displaceUsdc == 0 ? 0 : _expansion(id, displaceUsdc, holder);
    }

    function _depositInto(address who, uint256 assets) internal returns (uint256 shares) {
        fundUSDC(who, assets);
        vm.startPrank(who);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        shares = vault.deposit(assets, who);
        vm.stopPrank();
    }

    /// @dev Contracts all of ft, or as much as the exit accepts. The exit can fall one wei short of the
    /// redemption tokens it asked for, so a full-size exit is retried a little smaller, down to a dust of
    /// at most 0.001 fiat. Returns the USDC paid and the dust left unsold.
    function _contractAll(uint256 ft) internal returns (uint256 usdcOut, uint256 dust) {
        _fundRouterWithFt(meta.currency(id), redeemer, ft);
        for (uint256 k = 0; k < 6; k++) {
            dust = k == 0 ? 0 : 10 ** (3 * k);
            try router.contraction(id, ft - dust, redeemer) returns (uint256 paid) {
                return (paid, dust);
            } catch {}
        }
        revert("no exit size worked");
    }

    enum Mode {
        Honest, // waits for the strike
        Forward, // expands, strikes, contracts: the bracket the audit describes
        OwnFiat, // buys fiat before queueing, holds it across the strike, contracts it after
        Borrowed // contracts the fiat another holder already has, strikes, buys it back for that holder
    }

    /// @dev One run, USDC 6 dp unless noted. total is every dollar the redeemer ends with, its claim at the
    /// strike included, with all fiat sold.
    struct Outcome {
        uint256 pE; // the strike price, WAD
        uint256 obligation; // what the redeemer's batch is owed at the strike
        uint256 legs; // the USDC the redeemer holds once the bracket's legs are done
        int256 total;
        int256 shortfallFt; // fiat wei the holder is short after the borrowed fiat is bought back
        uint256 stayerValue; // what the stayers' shares are worth at the end
    }

    /// @dev The redeemer queues every share and holds capital USDC, then plays mode around the strike. Every
    /// run ends with the redeemer's fiat sold and its claim counted at the obligation the strike fixed, so
    /// the totals compare like with like. The claim is not paid out: how fast it pays depends on the float,
    /// not on the price.
    function _run(uint256 capital, Mode mode) internal returns (Outcome memory o) {
        uint256 held;
        if (mode == Mode.OwnFiat) held = _expansion(id, capital, redeemer);

        vm.prank(redeemer);
        vault.requestRedeem(redeemerShares, redeemer, redeemer);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);

        uint256 usdc;
        int256 shortfallFt;
        if (mode == Mode.Honest) {
            usdc = capital;
            vault.fulfillEpoch();
        } else if (mode == Mode.Forward) {
            uint256 ft = _expansion(id, capital, redeemer);
            vault.fulfillEpoch();
            (usdc,) = _contractAll(ft);
        } else if (mode == Mode.OwnFiat) {
            vault.fulfillEpoch();
            (usdc,) = _contractAll(held);
        } else {
            IERC20 fiat = IERC20(address(meta.currency(id).ft));
            vm.prank(holder);
            fiat.transfer(redeemer, holderFt);
            (uint256 sold, uint256 dust) = _contractAll(holderFt);
            vault.fulfillEpoch();
            // The proceeds buy the fiat back, exact-in, and go to the holder. Whatever the pool gives for them
            // is what the holder gets back; the gap to what was borrowed is reported in shortfallFt.
            vm.prank(redeemer);
            IERC20(Addresses.USDC).transfer(address(router), sold);
            uint256 back = router.expansion(id, sold, holder);
            shortfallFt = int256(holderFt - dust) - int256(back);
            usdc = IERC20(Addresses.USDC).balanceOf(redeemer) + capital; // the capital stays unspent
        }

        (,,, uint256 price, uint256 obligation,) = vault.epochAt(1);
        o.pE = price;
        o.obligation = obligation;
        o.legs = usdc;
        o.total = int256(usdc + obligation);
        o.shortfallFt = shortfallFt;
        o.stayerValue = Math.mulDiv(stayerShares, vault.sharePrice(), 1e30);
    }

    /// @dev Plays every mode from the same state, restoring it after each.
    function _measure(uint256 capital) internal returns (Outcome[4] memory out) {
        for (uint256 m = 0; m < 4; m++) {
            if (Mode(m) == Mode.Borrowed && holderFt == 0) continue; // nothing to borrow
            uint256 pristine = vm.snapshotState();
            out[m] = _run(capital, Mode(m));
            vm.revertToState(pristine);
        }
    }

    /// @dev Wei-level rounding between the runs, USDC 6 dp: a tenth of a cent
    int256 internal constant DUST = 1_000;

    /// @dev How far a bracket may move the strike price, WAD. One part in a billion is a tenth of a cent
    /// on a 100,000 USDC claim
    uint256 internal constant PRICE_TOLERANCE = 1e9;

    function _gain(Outcome memory honest, Outcome memory played) internal pure returns (int256) {
        return played.total - honest.total;
    }

    function _stayersLoss(Outcome memory honest, Outcome memory played) internal pure returns (int256) {
        return int256(honest.stayerValue) - int256(played.stayerValue);
    }

    function _row(string memory label, Outcome memory honest, Outcome memory played) internal {
        emit log_string(string.concat(
                "    ",
                label,
                ": strike price ",
                vm.toString(played.pE / 1e12),
                " vs ",
                vm.toString(honest.pE / 1e12),
                " (1e-6) | redeemer GAIN ",
                vm.toString(_gain(honest, played)),
                " | stayers lose ",
                vm.toString(_stayersLoss(honest, played))
            ));
    }

    /// @dev The audit's bracket, an expansion before the strike and a contraction after it. The expansion
    /// leaves the strike price where it was, and the round trip returns the capital to within rounding, so the
    /// bracket pays nothing at any size.
    function test_bracket_forward_paysNothing() public {
        _world(100_000e6, 100_000e6, 0);
        uint256[4] memory sizes = [uint256(1_000e6), 10_000e6, 40_000e6, 80_000e6];
        for (uint256 i = 0; i < sizes.length; i++) {
            Outcome[4] memory o = _measure(sizes[i]);
            _row(string.concat("forward ", vm.toString(sizes[i] / 1e6)), o[0], o[1]);
            assertGe(int256(o[1].legs), int256(sizes[i]) - DUST, "the bracket's legs did not run at size");
            assertApproxEqAbs(o[1].pE, o[0].pE, PRICE_TOLERANCE, "the expansion moved the strike price");
            assertLe(_gain(o[0], o[1]), DUST, "the bracket paid");
            assertLe(_stayersLoss(o[0], o[1]), DUST, "the stayers lost to the bracket");
        }
    }

    /// @dev Fiat the redeemer bought before queueing and holds across the strike, so the pool sits displaced
    /// when the epoch is struck. The strike price still does not move, and the contraction after it returns the
    /// capital to within rounding.
    function test_bracket_ownFiat_paysNothing() public {
        _world(100_000e6, 100_000e6, 0);
        Outcome[4] memory o = _measure(20_000e6);
        _row("own fiat 20000", o[0], o[2]);
        assertGe(int256(o[2].legs), int256(20_000e6) - DUST, "the bracket's legs did not run at size");
        assertApproxEqAbs(o[2].pE, o[0].pE, PRICE_TOLERANCE, "holding fiat across the strike moved the strike price");
        assertLe(_gain(o[0], o[2]), DUST, "the own-fiat bracket paid");
        assertLe(_stayersLoss(o[0], o[2]), DUST, "the stayers lost to the own-fiat bracket");
    }

    /// @dev The mirror bracket on fiat another holder left outstanding: the redeemer contracts that holder's
    /// fiat, strikes with the pool restored to where it opened, and buys the fiat back. The pool sits away from
    /// its opening price while the holder keeps the fiat, and the strike price still does not move, so the
    /// bracket pays nothing and the stayers lose nothing, whatever the displacement.
    function test_bracket_borrowedFiat_paysNothing() public {
        uint256[3] memory displaced = [uint256(10_000e6), 40_000e6, 80_000e6];
        uint256 world = vm.snapshotState();
        for (uint256 d = 0; d < displaced.length; d++) {
            _world(100_000e6, 100_000e6, displaced[d]);
            assertGt(holderFt, 0, "no fiat was left outstanding");
            Outcome[4] memory o = _measure(1_000e6); // the capital only feeds the other modes
            _row(string.concat("borrowed, displaced ", vm.toString(displaced[d] / 1e6)), o[0], o[3]);
            assertApproxEqAbs(o[3].pE, o[0].pE, PRICE_TOLERANCE, "the exit of the holder's fiat moved the strike price");
            assertLe(_gain(o[0], o[3]), DUST, "the borrowed-fiat bracket paid");
            assertLe(_stayersLoss(o[0], o[3]), DUST, "the stayers lost to the borrowed-fiat bracket");
            vm.revertToState(world);
            world = vm.snapshotState();
        }
    }

    /// forge-config: default.fuzz.runs = 50
    /// forge-config: pr.fuzz.runs = 300
    /// forge-config: ci.fuzz.runs = 600
    /// forge-config: nightly.fuzz.runs = 2000
    /// @dev A run builds the whole world and plays four brackets on a fork. Over the expansion size, the
    /// displacement another holder leaves and the redeemer's share of the vault: no bracket pays more than
    /// rounding, and none takes more than the stayers lose.
    function testFuzz_bracket_noBracketPays(uint256 expandUsdc, uint256 displaceUsdc, uint256 redeemerUsdc) public {
        expandUsdc = bound(expandUsdc, 1e6, 80_000e6);
        displaceUsdc = bound(displaceUsdc, 1e6, 80_000e6);
        redeemerUsdc = bound(redeemerUsdc, 20_000e6, 180_000e6);
        _world(200_000e6 - redeemerUsdc, redeemerUsdc, displaceUsdc);

        Outcome[4] memory o = _measure(expandUsdc);
        assertLe(_gain(o[0], o[1]), DUST, "the audit's bracket paid");
        assertLe(_gain(o[0], o[2]), DUST, "the own-fiat bracket paid");
        assertLe(_gain(o[0], o[3]), DUST, "the borrowed-fiat mirror paid");
        assertLe(_gain(o[0], o[3]), _stayersLoss(o[0], o[3]) + DUST, "the redeemer took more than the stayers lost");
    }
}
