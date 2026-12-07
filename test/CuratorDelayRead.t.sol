// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";

/// @dev Any contract with code, standing in for the keeper the governance binds `writeDown` onto.
contract KeeperStub {}

/// @dev Exposes the helper's revert to `expectRevert`.
contract CuratorDelayWrapper {
    function curatorDelay(VifiGovernance gov, address curator, SafeBatch.Call[] memory calls)
        external
        view
        returns (uint32)
    {
        return Deploy.curatorDelay(gov, curator, calls);
    }
}

/// @notice The Curator execution delay the tooling uses is read from the live Curator role, at delay 0 and
/// at one day, and follows the role when the Owner changes it. No fork.
/// @dev `Deploy.curatorDelay` is what every propose script calls to choose between one direct batch and a
/// schedule-then-execute pair, and what the issuer-permit check measures its deadline against. The write-down
/// runbook reads the same number off the role. `config.toml` sets the delay once, at genesis; these tests
/// deploy a governance whose delay differs from the file's and check the helper answers with the role's.
contract CuratorDelayReadTest is Test {
    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");
    address internal venue = makeAddr("venue");

    uint32 internal constant EXPIRATION = 1 days;
    uint32 internal constant MAX_CURATOR_DELAY_CAP = 3 days;

    address internal keeper;
    CuratorDelayWrapper internal wrapper;

    function setUp() public {
        keeper = address(new KeeperStub());
        wrapper = new CuratorDelayWrapper();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Fixtures                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A governance whose Curator carries `curatorDelay` and whose keeper binder has run, so `writeDown`
    /// is a Curator function with that delay.
    function _governance(uint32 curatorDelay) internal returns (VifiGovernance g) {
        g = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
            }),
            VifiGovernance.Delays({curator: curatorDelay, grant: 0}),
            EXPIRATION
        );
        vm.prank(admin);
        g.bindKeeper(keeper);
    }

    function _writeDownData() internal view returns (bytes memory) {
        return abi.encodeCall(VifiKeeper.writeDown, (venue, 1e6, keccak256("evidence")));
    }

    function _writeDownBatch() internal view returns (SafeBatch.Call[] memory calls) {
        calls = new SafeBatch.Call[](1);
        calls[0] = SafeBatch.Call({to: keeper, value: 0, data: _writeDownData()});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The helper reads the live role              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Testnet posture: the role carries no delay, so the helper picks the direct batch.
    function test_curatorDelay_readsZeroFromAnImmediateRole() public {
        VifiGovernance g = _governance(0);
        assertEq(wrapper.curatorDelay(g, curator, _writeDownBatch()), 0, "no delay on the role");
    }

    /// @dev Mainnet posture, owner ruling 2026-12-07: one day.
    function test_curatorDelay_readsOneDayFromTheRole() public {
        VifiGovernance g = _governance(1 days);
        assertEq(wrapper.curatorDelay(g, curator, _writeDownBatch()), 1 days, "one day on the role");
    }

    /// @dev The role's own account read, `getAccess`, is the number the helper returns.
    function test_curatorDelay_matchesGetAccessOnTheCuratorRole() public {
        VifiGovernance g = _governance(1 days);
        (, uint32 currentDelay, uint32 pendingDelay,) = g.getAccess(g.CURATOR_ROLE(), curator);
        assertEq(currentDelay, 1 days, "getAccess current delay");
        assertEq(pendingDelay, 0, "nothing pending");
        assertEq(wrapper.curatorDelay(g, curator, _writeDownBatch()), currentDelay, "the helper agrees");
    }

    /// @dev The committed file says one day for mainnet and zero for Base Sepolia. A governance deployed with
    /// the other value is answered with its own, so the file is not a source for the tooling.
    function test_curatorDelay_ignoresTheConfigFile() public {
        string memory config = vm.readFile("config.toml");
        uint32 mainnetConfigured = Deploy.resolveDelays(config, Addresses.BASE).curator;
        uint32 testnetConfigured = Deploy.resolveDelays(config, Addresses.BASE_SEPOLIA).curator;
        assertEq(mainnetConfigured, 1 days, "the file says one day for mainnet");
        assertEq(testnetConfigured, 0, "and zero for testnet");

        assertEq(wrapper.curatorDelay(_governance(0), curator, _writeDownBatch()), 0, "role 0 beats file 1 day");
        assertEq(
            wrapper.curatorDelay(_governance(2 days), curator, _writeDownBatch()), 2 days, "role 2 days beats file"
        );
    }

    /// @dev Any delay the contract admits is returned as it stands.
    function test_fuzz_curatorDelay_followsTheRole(uint32 delay) public {
        delay = uint32(bound(delay, 0, MAX_CURATOR_DELAY_CAP));
        assertEq(wrapper.curatorDelay(_governance(delay), curator, _writeDownBatch()), delay, "the role's delay");
    }

    function test_curatorDelay_refusesAHolderOfNoRole() public {
        VifiGovernance g = _governance(1 days);
        vm.expectRevert(bytes("curator has no permission"));
        wrapper.curatorDelay(g, makeAddr("stranger"), _writeDownBatch());
    }

    function test_curatorDelay_refusesAnEmptyBatch() public {
        VifiGovernance g = _governance(1 days);
        vm.expectRevert(bytes("empty curator batch"));
        wrapper.curatorDelay(g, curator, new SafeBatch.Call[](0));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The helper follows a change of delay           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A longer delay takes effect at once, and a shorter one after the difference, as OpenZeppelin
    /// applies it. The helper reads whatever the role says at the time of the call.
    function test_curatorDelay_followsALaterChangeOfTheRole() public {
        VifiGovernance g = _governance(0);
        uint64 curatorRole = g.CURATOR_ROLE();
        assertEq(wrapper.curatorDelay(g, curator, _writeDownBatch()), 0, "starts immediate");

        vm.prank(owner);
        g.grantRole(curatorRole, curator, 1 days);
        assertEq(wrapper.curatorDelay(g, curator, _writeDownBatch()), 1 days, "a longer delay applies at once");

        vm.prank(owner);
        g.grantRole(curatorRole, curator, 0);
        assertEq(wrapper.curatorDelay(g, curator, _writeDownBatch()), 1 days, "a cut waits out the difference");

        vm.warp(block.timestamp + 1 days);
        assertEq(wrapper.curatorDelay(g, curator, _writeDownBatch()), 0, "and then the role is immediate");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*        What the runbook's timing rule rests on             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The write-down runbook schedules at `when` no earlier than now plus the live delay. A `when` one
    /// second short of it is refused, the delay itself is accepted, and `when` 0 takes the earliest time.
    function test_writeDown_scheduleWaitsTheLiveDelay() public {
        uint32 delay = 1 days;
        VifiGovernance g = _governance(delay);
        bytes memory data = _writeDownData();
        uint48 t = uint48(block.timestamp);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerUnauthorizedCall.selector, curator, keeper, VifiKeeper.writeDown.selector
            )
        );
        g.schedule(keeper, data, t + delay - 1);

        vm.prank(curator);
        (bytes32 id,) = g.schedule(keeper, data, 0);
        assertEq(g.getSchedule(id), t + delay, "when 0 is now plus the live delay");

        vm.prank(curator);
        g.cancel(curator, keeper, data);
        vm.prank(curator);
        (bytes32 id2,) = g.schedule(keeper, data, t + delay);
        assertEq(g.getSchedule(id2), t + delay, "exactly now plus the delay is accepted");
    }

    /// @dev With a role at delay 0 nothing is scheduled: `schedule` reverts and the Curator calls directly.
    function test_writeDown_scheduleRevertsAtDelayZero() public {
        VifiGovernance g = _governance(0);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerUnauthorizedCall.selector, curator, keeper, VifiKeeper.writeDown.selector
            )
        );
        g.schedule(keeper, _writeDownData(), 0);
    }
}
