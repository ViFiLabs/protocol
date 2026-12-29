// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

using CoreStateLib for CoreLayoutProbe;

/// @notice Writes the core's variables by name, so a reader with a wrong slot number reads something else
contract CoreLayoutProbe is MetaVifi {
    constructor(address gov, TerminationParams memory bounds)
        MetaVifi(Addresses.USDC, Addresses.POOL_MANAGER, 1.5e18, gov, 7 days, 1 days, 2_500, bounds, msg.sender)
    {}

    function setWords(bytes32 id, uint256 value) external {
        cosignedAtOf[id] = value;
        defendSpentOf[id] = value + 1;
        genesisDOf[id] = value + 2;
        depthNextAt = value + 3;
        pendingLossSince = value + 4;
    }

    function setSilentSince(address venue, uint256 value) external {
        ayc.silentSince[venue] = value;
    }

    function setOtc(bytes32 ccy, DataTypes.OtcState memory state) external {
        otcOf[ccy] = state;
    }

    function setThetaClock(bytes32 id, DataTypes.ThetaClock memory clock) external {
        thetaClockOf[id] = clock;
    }
}

/// @notice Each slot number in CoreStateLib against the variable the compiler put there. The observer word of
/// the OTC desk lives in OtcLib's own namespace and is read back by the OTC suites
contract CoreStateLibTest is ForkFixture {
    bytes32 internal constant ID = keccak256("NGN");
    bytes32 internal constant OTHER = keccak256("GHS");

    CoreLayoutProbe internal probe;

    function setUp() public override {
        super.setUp();
        probe = new CoreLayoutProbe(address(_deployGovernance(address(this))), _terminationParams());
    }

    function test_wordReaders_readTheVariableOfTheSameName() public {
        probe.setWords(ID, 100);
        assertEq(probe.cosignedAtOf(ID), 100, "cosignedAtOf");
        assertEq(probe.defendSpentOf(ID), 101, "defendSpentOf");
        assertEq(probe.genesisDOf(ID), 102, "genesisDOf");
        assertEq(probe.depthNextAt(), 103, "depthNextAt");
        assertEq(probe.pendingLossSince(), 104, "pendingLossSince");
        assertEq(probe.cosignedAtOf(OTHER), 0, "keyed by currency");
    }

    function test_silentSince_readsTheRegistryMapping() public {
        probe.setSilentSince(address(this), 100);
        assertEq(probe.silentSince(address(this)), 100);
        assertEq(probe.silentSince(address(probe)), 0, "keyed by venue");
    }

    function test_otc_readsEveryPackedField() public {
        probe.setOtc(ID, DataTypes.OtcState({pFwd: 1, floorZF: 2, floorZR: 3, pRev: type(uint128).max}));
        DataTypes.OtcState memory state = probe.otc(ID);
        assertEq(state.pFwd, 1, "pFwd");
        assertEq(state.floorZF, 2, "floorZF");
        assertEq(state.floorZR, 3, "floorZR");
        assertEq(state.pRev, type(uint128).max, "pRev");
    }

    function test_thetaBreachedAtOf_readsOnlyTheFirstFieldOfTheClock() public {
        probe.setThetaClock(
            ID,
            DataTypes.ThetaClock({
                breachedAt: 100,
                since: type(uint40).max,
                heldSince: type(uint40).max,
                belowFor: type(uint40).max,
                pausedFor: type(uint40).max,
                pauseStartedAt: type(uint40).max,
                below: true
            })
        );
        assertEq(probe.thetaBreachedAtOf(ID), 100);
    }
}
