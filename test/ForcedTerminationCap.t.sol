// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {ForcedTerminationGasBase, ForcedTerminationGasBurningBase} from "test/ForcedTerminationGas.t.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";

/// @notice The largest registry the forced-close sweep fits one transaction at, for one to five venues, with the
/// venue caps set to the heaviest real call times a factor. Honest venues use their real adapters. The figures are
/// logged as `SWEEP` and `CAP` lines
abstract contract ForcedTerminationCapHonest is ForcedTerminationGasBase {
    function _registryMax() internal pure override returns (uint256) {
        return 24;
    }

    function _wantLeast(uint256) internal pure override returns (bool) {
        return false;
    }

    function test_cap_honest_1venue() public {
        _sweepAll(1);
    }

    function test_cap_honest_2venues() public {
        _sweepAll(2);
    }

    function test_cap_honest_3venues() public {
        _sweepAll(3);
    }

    function test_cap_honest_4venues() public {
        _sweepAll(4);
    }

    function test_cap_honest_5venues() public {
        _sweepAll(5);
    }
}

/// @notice The same with every venue spending its full read cap in every read
abstract contract ForcedTerminationCapBurning is ForcedTerminationGasBurningBase {
    function _registryMax() internal pure override returns (uint256) {
        return 24;
    }

    function _wantLeast(uint256) internal pure override returns (bool) {
        return false;
    }

    function test_cap_burning_1venue() public {
        _sweepAll(1);
    }

    function test_cap_burning_2venues() public {
        _sweepAll(2);
    }

    function test_cap_burning_3venues() public {
        _sweepAll(3);
    }

    function test_cap_burning_4venues() public {
        _sweepAll(4);
    }

    function test_cap_burning_5venues() public {
        _sweepAll(5);
    }
}

// The launch caps are twice the heaviest real call, so the factor 2 rows reproduce them
contract ForcedTerminationCapHonestTwoTest is ForcedTerminationCapHonest {
    constructor() {
        capPermille = 2_000;
    }
}

contract ForcedTerminationCapHonestThreeTest is ForcedTerminationCapHonest {
    constructor() {
        capPermille = 3_000;
    }
}

contract ForcedTerminationCapHonestOneAndHalfTest is ForcedTerminationCapHonest {
    constructor() {
        capPermille = 1_500;
    }
}

contract ForcedTerminationCapBurningTwoTest is ForcedTerminationCapBurning {
    constructor() {
        capPermille = 2_000;
    }
}

contract ForcedTerminationCapBurningThreeTest is ForcedTerminationCapBurning {
    constructor() {
        capPermille = 3_000;
    }
}

contract ForcedTerminationCapBurningOneAndHalfTest is ForcedTerminationCapBurning {
    constructor() {
        capPermille = 1_500;
    }
}

/// @notice Reads every venue call twice in one transaction and logs the gas of each, the first at cold access and the
/// second warm
contract ReadProbe {
    function probe(address venue, bytes4 selector) external view returns (uint256 first, uint256 second) {
        uint256 g = gasleft();
        (bool ok,) = venue.staticcall(abi.encodePacked(selector));
        first = g - gasleft();
        g = gasleft();
        (bool ok2,) = venue.staticcall(abi.encodePacked(selector));
        second = g - gasleft();
        require(ok && ok2, "probe");
    }
}

/// @notice What each read the mark makes costs on the real launch adapters, cold and warm, against the launch caps
contract ForcedTerminationVenueReadTest is ForcedTerminationGasBase {
    ReadProbe internal probe;

    function _registryMax() internal pure override returns (uint256) {
        return 1;
    }

    function _logRead(string memory name, address venue, bytes4 selector, uint256 cap) internal view {
        (uint256 cold, uint256 warm) = probe.probe(venue, selector);
        console.log(name, "cold", cold);
        console.log(name, "warm", warm);
        console.log(name, "cap", cap);
    }

    function test_venueReads_gas() public {
        _listRest(1);
        _deployVenues();
        probe = new ReadProbe();
        address prime = address(adapter);
        address susds = address(susdsVenues[0]);
        _logRead("PRIMEREAD valuationInUSDC", prime, IBaseAYCAdapter.valuationInUSDC.selector, PRIME_READ_GAS);
        _logRead("PRIMEREAD priceUpdatedAt", prime, IBaseAYCAdapter.priceUpdatedAt.selector, PRIME_READ_GAS);
        _logRead("PRIMEREAD principal", prime, IBaseAYCAdapter.principal.selector, PRIME_READ_GAS);
        _logRead("PRIMEREAD withdrawableNow", prime, IBaseAYCAdapter.withdrawableNow.selector, PRIME_READ_GAS);
        _logRead("SUSDSREAD valuationInUSDC", susds, IBaseAYCAdapter.valuationInUSDC.selector, SUSDS_READ_GAS);
        _logRead("SUSDSREAD priceUpdatedAt", susds, IBaseAYCAdapter.priceUpdatedAt.selector, SUSDS_READ_GAS);
        _logRead("SUSDSREAD principal", susds, IBaseAYCAdapter.principal.selector, SUSDS_READ_GAS);
        _logRead("SUSDSREAD withdrawableNow", susds, IBaseAYCAdapter.withdrawableNow.selector, SUSDS_READ_GAS);
    }
}

/// @notice How many capped calls of each read the forced-close sweep makes on each venue, by the registry size. A
/// read is scripted to spend a share of its cap, and the extra gas of the sweep over its unscripted run, divided by
/// the venues' whole caps, is the number of calls to that read per venue. The counts are logged as `CALLS` lines, in
/// hundredths
contract ForcedTerminationCallCountTest is ForcedTerminationGasBurningBase {
    uint256 internal constant FULL = 1_000;
    uint256 internal constant HUNDREDTHS = 100;
    uint256 internal constant NO_GAS_LIMIT = 200_000_000;

    function _registryMax() internal pure override returns (uint256) {
        return 8;
    }

    function _wantLeast(uint256) internal pure override returns (bool) {
        return false;
    }

    // The gas of one sweep with each read spending the given share of its cap less the margin, in thousandths, and
    // the sum of those caps over the venues
    function _usedWith(uint256 valuation, uint256 priceTime, uint256 basis)
        internal
        returns (uint256 used, uint256 caps)
    {
        uint256 snap = vm.snapshotState();
        _deployVenues();
        _loseVenues();
        _loseIdle();
        for (uint256 i = 0; i < burners.length; i++) {
            uint256 full = meta.admissionParams(address(burners[i])).readGas - READ_MARGIN;
            caps += full;
            burners[i].script(
                IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, full * valuation / FULL
            );
            burners[i].script(
                IBaseAYCAdapter.priceUpdatedAt.selector, GasScriptedVenue.Mode.Spend, full * priceTime / FULL
            );
            burners[i].script(IBaseAYCAdapter.principal.selector, GasScriptedVenue.Mode.Spend, full * basis / FULL);
        }
        used = _markUnder(NO_GAS_LIMIT).used;
        vm.revertToState(snap);
    }

    function _count(uint256 venues, uint256 n) internal {
        (uint256 none,) = _usedWith(0, 0, 0);
        (uint256 v, uint256 caps) = _usedWith(FULL, 0, 0);
        (uint256 p,) = _usedWith(0, FULL, 0);
        (uint256 b,) = _usedWith(0, 0, FULL);
        console.log("CALLS venues", venues, "n", n);
        console.log("  valuationInUSDC x100 per venue", (v - none) * HUNDREDTHS / caps);
        console.log("  priceUpdatedAt x100 per venue", (p - none) * HUNDREDTHS / caps);
        console.log("  principal x100 per venue", (b - none) * HUNDREDTHS / caps);
    }

    function _countSizes(uint256 venues) internal {
        _listRest(venues - 1);
        for (uint256 n = 1; n <= _registryMax(); n++) {
            _open(string.concat("C", vm.toString(n)));
            if (n == 1) id = ids[0];
            if (n == 1 || n == 2 || n == 3 || n == 4 || n == 6 || n == 8) _count(venues, n);
        }
    }

    function test_calls_1venue() public {
        _countSizes(1);
    }

    function test_calls_2venues() public {
        _countSizes(2);
    }

    function test_calls_5venues() public {
        _countSizes(5);
    }
}

/// @notice The costliest venue behaviour the registry's own bound counts: the first venue really loses and answers
/// with its full cap spent, and every other venue answers its valuation after almost its cap, then burns its whole
/// cap on the price time and fails, so each read of it goes on to a principal read at its full cap too. Three
/// capped calls to each of those venues in every read
contract ForcedTerminationCapMixedTest is ForcedTerminationGasBurningBase {
    uint256 internal constant SMALL_DEPOSIT = 1_000e6;

    function _registryMax() internal pure override returns (uint256) {
        return 24;
    }

    function _wantLeast(uint256) internal pure override returns (bool) {
        return false;
    }

    // The other venues hold little, so the first venue's loss alone passes every currency's equity
    function _deployVenues() internal override {
        for (uint256 i = 1; i < burners.length; i++) {
            meta.deployIdle(address(burners[i]), SMALL_DEPOSIT);
        }
        meta.deployIdle(address(burners[0]), deployableIdleOf(meta));
    }

    function _loseVenues() internal override {
        for (uint256 i = 0; i < burners.length; i++) {
            GasScriptedVenue v = burners[i];
            uint256 spend = meta.admissionParams(address(v)).readGas - READ_MARGIN;
            v.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, spend);
            v.script(IBaseAYCAdapter.principal.selector, GasScriptedVenue.Mode.Spend, spend);
            if (i == 0) {
                v.lose(IERC20(Addresses.USDC).balanceOf(address(v)) - VENUE_REMAINDER);
                v.script(IBaseAYCAdapter.priceUpdatedAt.selector, GasScriptedVenue.Mode.Spend, spend);
            } else {
                v.script(IBaseAYCAdapter.priceUpdatedAt.selector, GasScriptedVenue.Mode.Burn, 0);
            }
        }
    }

    function test_cap_mixed_1venue() public {
        _sweepAll(1);
    }

    function test_cap_mixed_2venues() public {
        _sweepAll(2);
    }

    function test_cap_mixed_3venues() public {
        _sweepAll(3);
    }

    function test_cap_mixed_4venues() public {
        _sweepAll(4);
    }

    function test_cap_mixed_5venues() public {
        _sweepAll(5);
    }
}
