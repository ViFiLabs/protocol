// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {TEST_GAIN_RATE_BPS} from "test/utils/AycCaps.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The gas of the raise that closes every live currency, against the number of currencies in the
/// registry, with the launch venue set: Morpho Prime alone, then Morpho Prime and sUSDS, each at the gas caps of
/// its row in config.toml. A loss that takes the venues down to one USDC each passes every currency's equity, so
/// one markYield closes them all. The figures are logged as `SWEEP` lines
contract ForcedTerminationGasTest is ForcedTerminationFixture {
    // The most gas one transaction can use (2^24)
    uint256 internal constant TX_GAS = 16_777_216;
    // The base cost and the calldata of a markYield call, which the transaction pays before the call gets gas
    uint256 internal constant TX_BASE_GAS = 21_000 + 4 * 16;

    // The launch caps of config.toml's [ayc.gas.8453.<venue>] rows
    uint256 internal constant PRIME_READ_GAS = 280_000;
    uint256 internal constant PRIME_WRITE_GAS = 690_000;
    uint256 internal constant SUSDS_READ_GAS = 70_000;
    uint256 internal constant SUSDS_WRITE_GAS = 260_000;
    uint256 internal constant SUSDS_MAX_PREMIUM_BPS = 2_000;
    // The committed [ayc] listing values
    uint256 internal constant LAUNCH_MAX_AGE = 2_592_000;
    uint256 internal constant PRIME_FREEZE_WINDOW = 7 days;
    uint256 internal constant SUSDS_FREEZE_WINDOW = 4 days;
    // What each venue keeps after the loss, USDC (6 decimals)
    uint256 internal constant VENUE_REMAINDER = 1e6;
    // What goes to sUSDS when it is listed, USDC (6 decimals)
    uint256 internal constant SUSDS_DEPOSIT = 50_000e6;
    // The registry sizes up to which the sweep must fit one transaction at the launch venues' caps
    uint256 internal constant MUST_FIT_UP_TO = 8;

    SusdsAdapter internal susds;

    // The largest registry the sweep is measured at
    function _registryMax() internal pure virtual returns (uint256) {
        return 16;
    }

    // The registry sizes the sweep is measured at: the powers of two up to eight, then every size above nine
    function _measured(uint256 n) internal pure virtual returns (bool) {
        return n == 1 || n == 2 || n == 4 || n == 8 || n >= 10;
    }

    // Not the parent's: it lists the venue at the suite's caps, which the registry only raises
    function setUp() public virtual override {
        ForkFixture.setUp();
        meta = _deployGovernedCore(RR_MAX);
        vault = new VifiUSDC(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max,
                MAX_GAIN_BPS,
                TEST_GAIN_RATE_BPS,
                LAUNCH_MAX_AGE,
                PRIME_FREEZE_WINDOW,
                PRIME_READ_GAS,
                PRIME_WRITE_GAS
            )
        );
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        // The float every currency's provision is drawn from
        uint256 deposit = (_registryMax() + 1) * PROVISION + PAD;
        fundUSDC(lp, deposit);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), deposit);
        vault.deposit(deposit, lp);
        vm.stopPrank();
    }

    function _listSusds() internal {
        susds = new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, SUSDS_MAX_PREMIUM_BPS);
        _listAboveTheRamp(
            meta,
            address(susds),
            DataTypes.AdmissionParams(
                OPEN_CAP,
                MAX_GAIN_BPS,
                TEST_GAIN_RATE_BPS,
                LAUNCH_MAX_AGE,
                SUSDS_FREEZE_WINDOW,
                SUSDS_READ_GAS,
                SUSDS_WRITE_GAS
            )
        );
    }

    function _closed() internal view returns (uint256 count) {
        for (uint256 i = 0; i < ids.length; i++) {
            if (meta.currency(ids[i]).terminated) count++;
        }
    }

    // Moves all but VENUE_REMAINDER of a venue's value out of its adapter, as a loss the venue really reports
    function _lose(address venue, address token, uint256 value) internal {
        uint256 held = IERC20(token).balanceOf(venue);
        uint256 burn = held - held * VENUE_REMAINDER / value;
        vm.prank(venue);
        IERC20(token).transfer(address(0xdead), burn);
    }

    // The loss: every venue falls to VENUE_REMAINDER
    function _loseAll(bool withSusds) internal {
        _lose(address(adapter), address(adapter.vault()), adapter.valuationInUSDC());
        if (withSusds) _lose(address(susds), Addresses.SUSDS, susds.valuationInUSDC());
        // The buffer floor is idle USDC no venue loss reaches, so it falls too, to the same remainder
        uint256 idleLoss = _idle() - VENUE_REMAINDER;
        vm.prank(address(meta));
        IERC20(Addresses.USDC).transfer(address(0xdead), idleLoss);
    }

    struct Run {
        bool ok;
        uint256 used;
        uint256 txGas;
        uint256 closed;
        bytes ret;
    }

    // One markYield from the keeper under a gas limit, in its own transaction under --isolate
    function _markUnder(uint256 g) internal returns (Run memory r) {
        uint256 before_ = gasleft();
        (r.ok, r.ret) = address(keeper).call{gas: g}(abi.encodeCall(keeper.markYield, ()));
        r.used = before_ - gasleft();
        Vm.Gas memory last = vm.lastFrameGas();
        r.txGas = last.gasTotalUsed;
        r.closed = r.ok ? _closed() : 0;
    }

    // What a refused call reports: the gas floor's figures, or the selector of another error
    function _logRefusal(bytes memory ret) internal pure {
        bytes4 sel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
        if (sel == Errors.AYC__GasBelowFloor.selector) {
            bytes memory args = new bytes(ret.length - 4);
            for (uint256 i = 0; i < args.length; i++) {
                args[i] = ret[i + 4];
            }
            (uint256 available, uint256 required) = abi.decode(args, (uint256, uint256));
            console.log("  refused: gas floor, available / required", available, required);
        } else {
            console.logBytes4(sel);
        }
    }

    function _measure(uint256 venues, uint256 n) internal {
        uint256 outer = vm.snapshotState();
        if (venues == 2) meta.deployIdle(address(susds), SUSDS_DEPOSIT);
        meta.deployIdle(address(adapter), deployableIdleOf(meta));
        _loseAll(venues == 2);
        assertGt(_unbooked(), _lossCeiling(), "the loss passes the equity of every currency");

        uint256 inner = vm.snapshotState();
        Run memory capped = _markUnder(TX_GAS - TX_BASE_GAS);
        vm.revertToState(inner);
        Run memory free = _markUnder(200_000_000);
        vm.revertToState(outer);

        console.log(
            string.concat(
                "SWEEP venues=",
                vm.toString(venues),
                " n=",
                vm.toString(n),
                " fits=",
                capped.ok && capped.closed == n ? "1" : "0",
                " closed=",
                vm.toString(free.closed),
                " gas=",
                vm.toString(free.used),
                " txGas=",
                vm.toString(free.txGas),
                " cappedGas=",
                vm.toString(capped.used)
            )
        );
        if (!capped.ok) _logRefusal(capped.ret);
        assertEq(free.closed, n, "the loss closes every currency");
        if (n <= MUST_FIT_UP_TO) assertTrue(capped.ok && capped.closed == n, "the sweep fits one transaction");
    }

    function _sweep(uint256 venues) internal {
        if (venues == 2) _listSusds();
        for (uint256 n = 1; n <= _registryMax(); n++) {
            _open(string.concat("C", vm.toString(n)));
            if (n == 1) id = ids[0];
            if (_measured(n)) _measure(venues, n);
        }
    }

    function test_forcedCloseSweep_onePrimeVenue_gas() public {
        _sweep(1);
    }

    function test_forcedCloseSweep_twoLaunchVenues_gas() public {
        _sweep(2);
    }
}
