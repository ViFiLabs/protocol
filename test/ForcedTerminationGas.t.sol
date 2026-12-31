// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {TEST_GAIN_RATE_BPS} from "test/utils/AycCaps.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The gas of the raise that closes every live currency, against the number of live currencies in the
/// registry, with the launch venue set at the gas caps of its rows in config.toml: Morpho Prime first, then
/// sUSDS-weight venues. A loss that takes the venues down to one USDC each passes every currency's equity, so one
/// markYield closes them all. The registry admits at most eight live currencies and four venues. The figures are
/// logged as `SWEEP` lines
abstract contract ForcedTerminationGasBase is ForcedTerminationFixture {
    // The most gas one transaction can use (2^24)
    uint256 internal constant TX_GAS = 16_777_216;
    // The base cost and the calldata of a markYield call, which the transaction pays before the call gets gas
    uint256 internal constant TX_BASE_GAS = 21_000 + 4 * 16;

    // The launch caps of config.toml's [ayc.gas.8453.<venue>] rows
    uint256 internal constant PRIME_READ_GAS = 280_000;
    uint256 internal constant PRIME_WRITE_GAS = 690_000;
    uint256 internal constant SUSDS_READ_GAS = 70_000;
    uint256 internal constant SUSDS_WRITE_GAS = 260_000;
    // The heaviest real call of each launch venue at the pinned block, cold and one call per transaction
    uint256 internal constant PRIME_READ_USED = 139_815;
    uint256 internal constant PRIME_WRITE_USED = 341_684;
    uint256 internal constant SUSDS_READ_USED = 34_749;
    uint256 internal constant SUSDS_WRITE_USED = 129_137;
    // A scaled cap is rounded up to this step, as the committed caps are
    uint256 internal constant CAP_STEP = 10_000;
    uint256 internal constant PERMILLE = 1_000;
    uint256 internal constant SUSDS_MAX_PREMIUM_BPS = 2_000;
    // The committed [ayc] listing values
    uint256 internal constant LAUNCH_MAX_AGE = 2_592_000;
    uint256 internal constant PRIME_FREEZE_WINDOW = 7 days;
    uint256 internal constant SUSDS_FREEZE_WINDOW = 4 days;
    // What each venue keeps after the loss, USDC (6 decimals)
    uint256 internal constant VENUE_REMAINDER = 1e6;
    // What goes to each sUSDS-weight venue when it is listed, USDC (6 decimals)
    uint256 internal constant SUSDS_DEPOSIT = 50_000e6;
    // The registry admits at most this many live currencies and this many venues
    uint256 internal constant LIVE_CURRENCY_LIMIT = 8;
    uint256 internal constant VENUE_LIMIT = 4;
    // The registry sizes up to which the sweep must fit one transaction at the launch venues' caps
    uint256 internal constant MUST_FIT_UP_TO = LIVE_CURRENCY_LIMIT;
    // The share of the transaction's gas, in percent, that a full registry of honest venues must leave unused: the
    // gap between the gas the transaction can use and the least limit under which the sweep still closes every
    // currency
    uint256 internal constant MIN_HEADROOM_PERCENT = 10;
    // The gas a scripted venue read leaves unspent of its cap
    uint256 internal constant READ_MARGIN = 20_000;

    SusdsAdapter[] internal susdsVenues;

    // Zero lists the venues at the committed caps. Otherwise each cap is the heaviest real call times this factor
    // in thousandths, rounded up to CAP_STEP
    uint256 internal capPermille;

    function _cap(uint256 committed, uint256 used) internal view returns (uint256) {
        if (capPermille == 0) return committed;
        return (used * capPermille / PERMILLE + CAP_STEP - 1) / CAP_STEP * CAP_STEP;
    }

    function _primeRead() internal view returns (uint256) {
        return _cap(PRIME_READ_GAS, PRIME_READ_USED);
    }

    function _primeWrite() internal view returns (uint256) {
        return _cap(PRIME_WRITE_GAS, PRIME_WRITE_USED);
    }

    function _susdsRead() internal view returns (uint256) {
        return _cap(SUSDS_READ_GAS, SUSDS_READ_USED);
    }

    function _susdsWrite() internal view returns (uint256) {
        return _cap(SUSDS_WRITE_GAS, SUSDS_WRITE_USED);
    }

    // The largest registry the sweep is measured at: the most live currencies the registry admits
    function _registryMax() internal pure virtual returns (uint256) {
        return LIVE_CURRENCY_LIMIT;
    }

    // The registry sizes the sweep is measured at
    function _measured(uint256 n) internal pure virtual returns (bool) {
        return n == 1 || n == 2 || n == 4 || n == 6 || n == 8;
    }

    // Not the parent's: it lists the venue at the suite's caps, which the registry only raises
    function setUp() public virtual override {
        ForkFixture.setUp();
        meta = _deployGovernedCore(RR_MAX);
        vault = newVault(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        _listFirst();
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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The venue set (hooks)                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // The first venue in the core's life, which the listing ramp does not bound: Morpho Prime
    function _listFirst() internal virtual {
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max,
                MAX_GAIN_BPS,
                TEST_GAIN_RATE_BPS,
                LAUNCH_MAX_AGE,
                PRIME_FREEZE_WINDOW,
                _primeRead(),
                _primeWrite()
            )
        );
    }

    // count sUSDS-weight venues after the first, each its own adapter on the same sUSDS and PSM3
    function _listRest(uint256 count) internal virtual {
        for (uint256 i = 0; i < count; i++) {
            SusdsAdapter s =
                new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, SUSDS_MAX_PREMIUM_BPS);
            _listAboveTheRamp(meta, address(s), _susdsParams());
            susdsVenues.push(s);
        }
    }

    function _susdsParams() internal view returns (DataTypes.AdmissionParams memory) {
        return DataTypes.AdmissionParams(
            OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, LAUNCH_MAX_AGE, SUSDS_FREEZE_WINDOW, _susdsRead(), _susdsWrite()
        );
    }

    // Puts the float into the venues: a fixed amount in each sUSDS-weight venue, the rest in the first
    function _deployVenues() internal virtual {
        for (uint256 i = 0; i < susdsVenues.length; i++) {
            meta.deployIdle(address(susdsVenues[i]), SUSDS_DEPOSIT);
        }
        meta.deployIdle(address(adapter), deployableIdleOf(meta));
    }

    // The loss: every venue falls to VENUE_REMAINDER
    function _loseVenues() internal virtual {
        _lose(address(adapter), address(adapter.vault()), adapter.valuationInUSDC());
        for (uint256 i = 0; i < susdsVenues.length; i++) {
            _lose(address(susdsVenues[i]), Addresses.SUSDS, susdsVenues[i].valuationInUSDC());
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Measurement                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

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

    // The buffer floor is idle USDC no venue loss reaches, so it falls too, to the same remainder
    function _loseIdle() internal {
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

    // The least gas limit under which the sweep still closes every currency, by bisection from the gas it used
    function _leastGas(uint256 n, uint256 used) internal returns (uint256 hi) {
        uint256 lo = used;
        hi = TX_GAS - TX_BASE_GAS;
        while (hi - lo > 1_000) {
            uint256 mid = (lo + hi) / 2;
            uint256 s = vm.snapshotState();
            Run memory r = _markUnder(mid);
            vm.revertToState(s);
            if (r.ok && r.closed == n) hi = mid;
            else lo = mid;
        }
    }

    function _measure(uint256 venues, uint256 n) internal returns (bool fits, uint256 least) {
        uint256 outer = vm.snapshotState();
        _deployVenues();
        _loseVenues();
        _loseIdle();
        assertGt(_unbooked(), _lossCeiling(), "the loss passes the equity of every currency");

        uint256 inner = vm.snapshotState();
        Run memory capped = _markUnder(TX_GAS - TX_BASE_GAS);
        vm.revertToState(inner);
        least = _wantLeast(venues) && capped.ok && capped.closed == n ? _leastGas(n, capped.used) : 0;
        Run memory free = _markUnder(200_000_000);
        vm.revertToState(outer);

        fits = capped.ok && capped.closed == n;
        console.log(
            string.concat(
                "SWEEP venues=",
                vm.toString(venues),
                " n=",
                vm.toString(n),
                " fits=",
                fits ? "1" : "0",
                " closed=",
                vm.toString(free.closed),
                " gas=",
                vm.toString(free.used),
                " txGas=",
                vm.toString(free.txGas),
                " leastGas=",
                vm.toString(least),
                " headroom=",
                vm.toString(least == 0 ? 0 : TX_GAS - TX_BASE_GAS - least),
                " cappedGas=",
                vm.toString(capped.used)
            )
        );
        if (!capped.ok) _logRefusal(capped.ret);
        assertEq(free.closed, n, "the loss closes every currency");
    }

    // Opens the registry one currency at a time and measures the sweep at the measured sizes. It stops at the first
    // size that does not fit when stopAtFailure is set
    function _sweep(uint256 venues, bool stopAtFailure) internal {
        _listRest(venues - 1);
        for (uint256 n = 1; n <= _registryMax(); n++) {
            _open(string.concat("C", vm.toString(n)));
            if (n == 1) id = ids[0];
            if (!_measured(n)) continue;
            (bool fits, uint256 least) = _measure(venues, n);
            if (_mustFit(venues, n)) {
                assertTrue(fits, "the sweep fits one transaction");
                if (least != 0) {
                    uint256 headroom = TX_GAS - TX_BASE_GAS - least;
                    assertGe(
                        headroom * 100 / TX_GAS,
                        MIN_HEADROOM_PERCENT,
                        "the sweep leaves headroom under the transaction's gas"
                    );
                }
            }
            if (stopAtFailure && !fits) return;
        }
    }

    // Whether the sweep must close every currency of this registry inside one transaction: honest venues, up to the
    // limits the registry admits
    function _mustFit(uint256 venues, uint256 n) internal pure virtual returns (bool) {
        return venues <= VENUE_LIMIT && n <= MUST_FIT_UP_TO;
    }

    // Whether the least gas that still closes every currency is looked for at a size that fits
    function _wantLeast(uint256 venues) internal pure virtual returns (bool) {
        return venues == VENUE_LIMIT;
    }

    // Lists the venues after the first, for a caller that must catch a refused listing
    function listRestExternal(uint256 count) external {
        require(msg.sender == address(this), "self");
        _listRest(count);
    }

    // Measures every size from one until two sizes in a row do not fit, and logs the largest that does. A venue set
    // the listing bound refuses is logged and skipped
    function _sweepAll(uint256 venues) internal {
        try this.listRestExternal(venues - 1) {}
        catch (bytes memory reason) {
            console.log("CAP venues", venues, "not listable");
            _logRefusal(reason);
            return;
        }
        uint256 largest;
        uint256 misses;
        for (uint256 n = 1; n <= _registryMax() && misses < 2; n++) {
            _open(string.concat("C", vm.toString(n)));
            if (n == 1) id = ids[0];
            (bool fits,) = _measure(venues, n);
            if (fits) {
                largest = n;
                misses = 0;
            } else {
                misses++;
            }
        }
        console.log("CAP venues", venues, "largest registry that fits", largest);
    }
}

/// @notice The launch venues at their real adapters on the pinned fork, every read at its honest cost
contract ForcedTerminationGasTest is ForcedTerminationGasBase {
    function test_forcedCloseSweep_onePrimeVenue_gas() public {
        _sweep(1, false);
    }

    function test_forcedCloseSweep_twoLaunchVenues_gas() public {
        _sweep(2, false);
    }
}

/// @notice The largest set the registry admits, Morpho Prime and three more sUSDS-weight venues, each its own real
/// adapter on sUSDS, closing the largest registry it admits: eight live currencies in one transaction, with honest
/// venues and room to spare
contract ForcedTerminationGasFourVenuesTest is ForcedTerminationGasBase {
    function test_forcedCloseSweep_fourLaunchVenues_gas() public {
        _sweep(VENUE_LIMIT, false);
    }
}

/// @notice The four-venue launch set with every venue spending its full read caps in every read: the valuation, the
/// price time and the principal each answer after almost their cap. The venues are scripted cash venues at the
/// launch caps, since the real adapters cannot be made to burn gas. Burning venues are not an honest set, so the
/// sweep is not required to fit
abstract contract ForcedTerminationGasBurningBase is ForcedTerminationGasBase {
    GasScriptedVenue[] internal burners;

    function _mustFit(uint256, uint256) internal pure virtual override returns (bool) {
        return false;
    }

    function _measured(uint256 n) internal pure virtual override returns (bool) {
        return n == 1 || n == 2 || n == 3 || n == 4 || n == 6 || n == 8;
    }

    function _listFirst() internal override {
        GasScriptedVenue v = new GasScriptedVenue(address(meta), Addresses.USDC);
        meta.listAdapter(
            address(v),
            DataTypes.AdmissionParams(
                type(uint256).max,
                MAX_GAIN_BPS,
                TEST_GAIN_RATE_BPS,
                LAUNCH_MAX_AGE,
                PRIME_FREEZE_WINDOW,
                _primeRead(),
                _primeWrite()
            )
        );
        burners.push(v);
    }

    function _listRest(uint256 count) internal override {
        for (uint256 i = 0; i < count; i++) {
            GasScriptedVenue v = new GasScriptedVenue(address(meta), Addresses.USDC);
            _listAboveTheRamp(meta, address(v), _susdsParams());
            burners.push(v);
        }
    }

    function _deployVenues() internal virtual override {
        for (uint256 i = 1; i < burners.length; i++) {
            meta.deployIdle(address(burners[i]), SUSDS_DEPOSIT);
        }
        meta.deployIdle(address(burners[0]), deployableIdleOf(meta));
    }

    function _loseVenues() internal virtual override {
        for (uint256 i = 0; i < burners.length; i++) {
            GasScriptedVenue v = burners[i];
            v.lose(IERC20(Addresses.USDC).balanceOf(address(v)) - VENUE_REMAINDER);
            uint256 spend = meta.admissionParams(address(v)).readGas - READ_MARGIN;
            v.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, spend);
            v.script(IBaseAYCAdapter.priceUpdatedAt.selector, GasScriptedVenue.Mode.Spend, spend);
            v.script(IBaseAYCAdapter.principal.selector, GasScriptedVenue.Mode.Spend, spend);
        }
    }
}

contract ForcedTerminationGasBurningTest is ForcedTerminationGasBurningBase {
    function test_forcedCloseSweep_fourBurningVenues_gas() public {
        _sweep(VENUE_LIMIT, false);
    }
}
