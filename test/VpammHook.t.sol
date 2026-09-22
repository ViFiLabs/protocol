// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {OutsiderSwapper} from "./utils/OutsiderSwapper.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {VpammHook} from "src/VpammHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";

/// @notice The door, end to end: a registered vpAMM behind `VpammHook` refuses an outsider and
/// still serves the core.
/// @dev THE ADVERSARY IS A REAL CONTRACT TAKING v4's LOCK, not a prank through a first-party
/// path. #178 was never "somebody calls a ViFi function"; it was that `poolManager.swap` is
/// permissionless and `MetaVifi.rho(id)` reads the resulting `slot0`. Every refusal asserted
/// below is asserted against that.
contract VpammHookTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    VpammHook internal door;
    OutsiderSwapper internal outsider;
    address internal rateSource;

    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant MINT_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev `setRouter(address(this))` so the test can drive the REAL `expansion`, not a
    /// harness shortcut. Task 7's second half is that the core's own legs still execute, and a
    /// leg reached through `exposed_swapVpamm` would prove the library runs without proving the
    /// gated production path does.
    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        meta.setRouter(address(this));
        factory = new ViFiFactory(meta, MAX_GAMMA);
        meta.setFactory(address(factory));
        outsider = new OutsiderSwapper(IPoolManager(Addresses.POOL_MANAGER));
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        return _createNgn("NGN");
    }

    /// @dev The code IS the currency id (`keccak256(bytes(p.code))`), so a test that wants
    /// two currencies has to name them apart or the second registration answers `CurrencyExists`.
    function _createNgn(string memory code) internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                code: code,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Binds the door BEFORE the currency, which is the only order that works: `PoolId`
    /// hashes the `hooks` field, so the pool is behind the door or it is a different pool.
    function _createNgnBehindTheDoor() internal returns (bytes32 id) {
        return _createNgnBehindTheDoor("NGN");
    }

    function _createNgnBehindTheDoor(string memory code) internal returns (bytes32 id) {
        door = _deployVpammHook(address(meta));
        meta.setVpammHook(address(door));
        id = _createNgn(code);
        assertEq(address(meta.currency(id).vpammKey.hooks), address(door), "the key names the door");
    }

    /// @dev The outsider's attempt, with the revert captured rather than expected: v4 wraps a
    /// reverting hook's reason (`CustomRevert.bubbleUpAndRevertWith`), so the inner selector has
    /// to be searched for rather than matched against the top-level revert.
    function _attemptOutsiderSwap(bytes32 id) internal returns (bytes memory reason) {
        MetaVifi.Currency memory c = meta.currency(id);
        try outsider.swap(c.vpammKey, !c.ftIsCurrency0, -int256(1_000e18)) {
            revert("the outsider's swap was not refused");
        } catch (bytes memory r) {
            reason = r;
        }
    }

    /// @dev `realizationShare` REVERTS ON A HEALTHY PROTOCOL (`ForcedRealizationNotRequired`), so
    /// the thing to hold steady across the attempt is its ANSWER, which on this fixture is that
    /// revert. Comparing the raw returndata covers both arms: an outsider who moved the gauge
    /// far enough to make a forced realization "required" would change the answer from that
    /// error to a number, and this would catch it.
    function _realizationShareAnswer(bytes32 id) internal view returns (bytes memory) {
        try meta.realizationShare(id) returns (uint256 v) {
            return abi.encode(true, v);
        } catch (bytes memory err) {
            return abi.encode(false, err);
        }
    }

    function _contains(bytes memory haystack, bytes4 needle) internal pure returns (bool) {
        for (uint256 i = 0; i + 4 <= haystack.length; i++) {
            if (
                haystack[i] == needle[0] && haystack[i + 1] == needle[1] && haystack[i + 2] == needle[2]
                    && haystack[i + 3] == needle[3]
            ) return true;
        }
        return false;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The door refuses, by name                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_beforeSwap_refusesAnOutsiderByName() public {
        bytes32 id = _createNgnBehindTheDoor();
        bytes memory reason = _attemptOutsiderSwap(id);
        assertTrue(
            _contains(reason, VpammHook.UnauthorizedVpammSwap.selector),
            "the refusal is the door's own named error, not an incidental failure"
        );
    }

    /// @dev THE DISCRIMINATOR, and without it the test above proves nothing. An outsider that
    /// simply cannot pay would also fail on a pool with no door, so "it reverted" is not
    /// evidence the door is what stopped it. On an UNDOORED pool the same call gets past
    /// `beforeSwap` entirely and dies later, in v4's own settlement, with a different error --
    /// which is what makes the named refusal above attributable to the hook.
    function test_anUndooredPoolFailsForADifferentReason() public {
        bytes32 id = _createNgn(); // no `setVpammHook`, so the key names address(0)
        assertEq(address(meta.currency(id).vpammKey.hooks), address(0), "this pool has no door");

        bytes memory reason = _attemptOutsiderSwap(id);
        assertFalse(
            _contains(reason, VpammHook.UnauthorizedVpammSwap.selector),
            "an undoored pool cannot possibly answer the door's error"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             And still serves the core's own legs            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A DOOR AND NOT A WALL. A gate that refused everything would pass the refusal test
    /// above while breaking the protocol, so this drives the real `onlyRouter` `expansion`
    /// through the same pool the outsider was just refused on.
    function test_expansion_stillExecutesBehindTheDoor() public {
        bytes32 id = _createNgnBehindTheDoor();
        _attemptOutsiderSwap(id);

        fundUSDC(address(this), MINT_IN);
        IERC20(Addresses.USDC).approve(address(meta), MINT_IN);
        uint256 ftOut = meta.expansion(id, MINT_IN, address(this));

        assertGt(ftOut, 0, "the core's own leg swapped through the door it just refused an outsider at");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The reads it protects                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev THE HOLE IN CANON'S RULING, ASSERTED DIRECTLY. docs#145 scoped Remark 8a to share
    /// operations, so it never reached the three reads that decide who gets terminated and who
    /// absorbs a loss. They have no per-surface rule and no downstream mitigation issue the way
    /// the deposit and fulfilment surfaces do, so until canon rules on them the door is their
    /// only protection -- which is why this is stated on the reads themselves rather than left
    /// to follow from `navL()` below.
    function test_outsiderCannotSteerTerminationAdmissionOrTheWaterfall() public {
        bytes32 id = _createNgnBehindTheDoor();

        uint256 liquidBefore = meta.liquidCapacity(id);
        uint256 residualBefore = meta.residualDepth(id);
        bytes memory shareBefore = _realizationShareAnswer(id);

        _attemptOutsiderSwap(id);

        assertEq(meta.liquidCapacity(id), liquidBefore, "no VFE can be pushed toward its Delta^max_R floor");
        assertEq(meta.residualDepth(id), residualBefore, "S^res_R is not an outsider's to move");
        assertEq(_realizationShareAnswer(id), shareBefore, "no sibling's realization share can be shifted");
    }

    /// @dev The catch-all above the three. `navL()` is the vault's NAV, the denominator of every
    /// share price, the basis of every epoch settlement, and the input to the buffer floor, so
    /// it is asserted separately to catch any path that moves it without going through them.
    function test_navL_isUnchangedByAnOutsiderAttempt() public {
        bytes32 id = _createNgnBehindTheDoor();

        uint256 navBefore = meta.navL();
        uint256 floorBefore = meta.bufferFloor();

        _attemptOutsiderSwap(id);

        assertEq(meta.navL(), navBefore, "navL is not an outsider's to move");
        assertEq(meta.bufferFloor(), floorBefore, "and neither is the buffer floor that reads it");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        marksClean                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev IT IS A MIGRATION-COMPLETENESS READ AND THIS IS THE PAIR THAT SHOWS IT. Both
    /// currencies are live and healthy; the only difference is whether the door was bound
    /// before the pool was opened, which is exactly the distinction #197's degrade arm and
    /// #201's gate need to branch on.
    function test_marksClean_separatesADooredPoolFromAnUndooredOne() public {
        bytes32 undoored = _createNgn("OLD");
        assertFalse(meta.marksClean(undoored), "a pool opened before the door was bound is not protected");

        bytes32 doored = _createNgnBehindTheDoor("NEW");
        assertTrue(meta.marksClean(doored), "a pool opened behind the door is");
        assertFalse(meta.marksClean(undoored), "and binding the door later does not retroactively protect the first");
    }

    /// @dev THE VAULT'S READ. `vifiUSDC` prices against `nav()`, one sum over every currency,
    /// so a single unmigrated currency is enough to dirty every deposit -- which is the
    /// conjunction this pair pins, and the reason an unmigrated deployment degrades ALL deposits
    /// rather than some.
    function test_marksCleanAggregate_isFalseIfAnyContributingPoolIsUndoored() public {
        bytes32 undoored = _createNgn("OLD");
        _createNgnBehindTheDoor("NEW");

        assertTrue(meta.marksClean(meta.currencyIds(1)), "the doored currency is clean on its own");
        assertFalse(meta.marksClean(undoored), "the undoored one is not");
        assertFalse(meta.marksClean(), "so the sum the vault prices against is not");
    }

    /// @dev THE BRACKET, AT THE READ THE VAULT ACTUALLY CALLS. vifiUSDC's deposit gate is this
    /// aggregate, so a user's expansion on any one currency has to dirty it for the block --
    /// otherwise expansion, deposit, contraction in one transaction passes the gate.
    function test_marksCleanAggregate_isFalseInTheBlockOfAUserRoutedMoveOnAnyCurrency() public {
        door = _deployVpammHook(address(meta));
        meta.setVpammHook(address(door));
        bytes32 moved = _createNgn("MOV");
        _createNgn("STL");
        assertTrue(meta.marksClean(), "both behind the door, untouched");

        _userExpansion(moved, MINT_IN);
        assertFalse(meta.marksClean(), "one user-routed move dirties the sum the vault prices off");

        vm.roll(block.number + 1);
        assertTrue(meta.marksClean(), "and the next block reads clean again");
    }

    function test_marksCleanAggregate_isTrueWhenEveryPoolIsDoored() public {
        _createNgnBehindTheDoor("ONE");
        assertTrue(meta.marksClean(), "one currency, behind the door");
    }

    /// @dev With nothing registered `nav()` is the float alone, and the float has no pool to
    /// move. False here would degrade every deposit into a fresh deployment's first epoch.
    function test_marksCleanAggregate_isTrueForAnEmptyRegistry() public view {
        assertEq(meta.vpammHook(), address(0), "not even bound");
        assertTrue(meta.marksClean(), "an empty sum cannot be dirtied");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          The half the door cannot see: user-routed legs      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A user's expansion through the permissionless router, as this fixture's bound router.
    function _userExpansion(bytes32 id, uint256 usdcIn) internal returns (uint256 ftOut) {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        return meta.expansion(id, usdcIn, address(this));
    }

    /// @dev THE BRACKET THE DOOR ALONE MISSED. The expansion passes the hook as the core's own
    /// swap, so a door-only gate answered clean straight through it; this is the assertion that
    /// build would have failed.
    function test_marksClean_isFalseInTheBlockOfAUserRoutedExpansion() public {
        bytes32 id = _createNgnBehindTheDoor();
        assertTrue(meta.marksClean(id), "behind the door and untouched: clean");

        _userExpansion(id, MINT_IN);

        assertFalse(meta.marksClean(id), "a user moved it this block, through the door");
    }

    /// @dev Per block, not per transaction and not forever: the gate is canon's "in the same
    /// block", so the next block reads clean again.
    function test_marksClean_clearsInTheNextBlock() public {
        bytes32 id = _createNgnBehindTheDoor();
        _userExpansion(id, MINT_IN);
        assertFalse(meta.marksClean(id), "dirty in the block of the move");

        vm.roll(block.number + 1);
        assertTrue(meta.marksClean(id), "and clean in the next");
    }

    /// @dev The exit leg is user-chosen too, so it records on the same terms as the entry leg.
    function test_marksClean_isFalseInTheBlockOfAUserRoutedContraction() public {
        bytes32 id = _createNgnBehindTheDoor();
        uint256 ftOut = _userExpansion(id, MINT_IN);
        vm.roll(block.number + 1);
        assertTrue(meta.marksClean(id), "clean again before the exit");

        uint256 exitF = ftOut / 2;
        IERC20(address(meta.currency(id).ft)).approve(address(meta), exitF);
        meta.contraction(id, exitF, address(this));

        assertFalse(meta.marksClean(id), "the exit dirtied it for this block");
    }

    /// @dev PER CURRENCY: a user moving one pool says nothing about another's marks. The vault's
    /// aggregate read is where that becomes "any", not here.
    function test_marksClean_isPerCurrency() public {
        door = _deployVpammHook(address(meta));
        meta.setVpammHook(address(door));
        bytes32 moved = _createNgn("MOV");
        bytes32 still = _createNgn("STL");

        _userExpansion(moved, MINT_IN);

        assertFalse(meta.marksClean(moved), "the pool a user moved is dirty");
        assertTrue(meta.marksClean(still), "the one nobody touched is not");
    }

    /// @dev A PROTOCOL LEG DOES NOT RECORD. `removeDepth` is Allocator-gated and moves the pool by
    /// design; a gate that tripped on the protocol's own legs would trip on the very corrections
    /// Definition 12 requires a price to be struck after.
    function test_marksClean_isNotDirtiedByAProtocolLeg() public {
        bytes32 id = _createNgnBehindTheDoor();
        meta.removeDepth(id, 1e18);
        assertTrue(meta.marksClean(id), "the protocol's own leg leaves the marks clean");
    }

    /// @dev An unbound core answers false for everything, which is the honest reading of a
    /// deployment with no door rather than a failure.
    function test_marksClean_isFalseWhileTheCoreIsUnbound() public {
        bytes32 id = _createNgn();
        assertEq(meta.vpammHook(), address(0), "nothing was bound");
        assertFalse(meta.marksClean(id), "so nothing is clean");
    }
}
