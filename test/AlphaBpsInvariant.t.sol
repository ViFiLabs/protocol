// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {OtcBoundsModel} from "test/utils/OtcBoundsModel.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice One actor driving every path that books a fee, and the Curator changing the split between the fees. Each
/// fee is derived from the escrow books and the amounts that moved, so the check does not read the ledgers the split
/// writes to learn the fee. The ghosts record whether the vault's and the Guarantors' shares summed to the fee, took
/// the split in force when the fee was booked, and moved the rent index by the Guarantors' share, and whether a
/// change of the split touched any ledger
/// @dev The desk paths are used with doors shut afterwards, so each action books on the path it names. A desk fill
/// can be clipped and its rest booked through VARQ, which is two fees rounded separately. Each booking floors the
/// vault's share, and floors the rent index rise `floor(b x 1e30 / live)` of its own Guarantor share `b`. The sum of
/// two floors is at most the floor of the sum and at least one less, so a desk action allows one unit on the vault's
/// share and one wei on the rent index rise, measured against the floor of the combined shares; a VARQ action books
/// once and allows none of either
contract AlphaBpsHandler is Test {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant WHOLE_BPS = 10_000;
    uint256 internal constant START_USDC = 10_000_000e6;
    uint256 internal constant MAX_ENTRY = 3_000e6;
    uint256 internal constant MAX_FILL = 100e6;
    uint256 internal constant MIN_FIAT = 1e18;

    MetaVifi internal immutable i_metaVifi;
    TestSwapper internal immutable i_router;
    bytes32 internal immutable i_id;
    ssAMMHook internal immutable i_hook;

    /// @dev The split the handler last set, which the core must hold
    uint256 public alpha;
    uint256 public startFees; // the buckets' total at the start, USDC 6 dp
    uint256 public feesBooked; // the fees this handler derived, USDC 6 dp
    bool public splitBroken;
    bool public rentBroken;
    bool public setterRewrote;
    uint256 public entries;
    uint256 public exits;
    uint256 public forwards;
    uint256 public reverses;
    uint256 public deskForwards; // forward actions the desk filled, so the hub grew
    uint256 public deskReverses; // reverse actions the desk filled, so the hub paid
    uint256 public changes;

    struct Books {
        uint256 qU;
        uint256 bU;
        uint256 sU;
        uint256 hU;
        uint256 zF;
        uint256 rent;
    }

    constructor(MetaVifi metaVifi, TestSwapper router, bytes32 id) {
        i_metaVifi = metaVifi;
        i_router = router;
        i_id = id;
        DataTypes.Currency memory c = metaVifi.currency(id);
        i_hook = ssAMMHook(address(c.ssammKey.hooks));
        alpha = c.alphaBps;
        startFees = c.qU + c.bU;
        deal(Addresses.USDC, address(router), START_USDC, true);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Reads                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _books() internal view returns (Books memory b) {
        DataTypes.Currency memory c = i_metaVifi.currency(i_id);
        b = Books({qU: c.qU, bU: c.bU, sU: c.sU, hU: c.hU, zF: c.zF, rent: i_metaVifi.rentIndex(i_id)});
    }

    function _street() internal view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(i_id);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(i_metaVifi.poolManager(), c.vpammKey.toId());
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply())
            + CoreLib.rhoFromSqrtPrice(sqrtPriceX96, c.ftIsCurrency0);
    }

    function _fiat() internal view returns (uint256) {
        return i_metaVifi.currency(i_id).ft.balanceOf(address(i_router));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Accounting                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Checks one action's fee against the split in force: the two buckets took exactly the fee, the vault's
    /// share is the floor of the fee at alpha (less up to `slack` units when the action booked more than once), and
    /// the rent index rose by the Guarantors' share over the live shares (less up to `slack` wei for the same reason,
    /// since each booking floors its own rise)
    function _check(Books memory pre, uint256 fee, uint256 slack) internal {
        Books memory post = _books();
        uint256 dq = post.qU - pre.qU;
        uint256 db = post.bU - pre.bU;
        feesBooked += fee;
        if (dq + db != fee) splitBroken = true;
        uint256 exact = Math.mulDiv(fee, alpha, WHOLE_BPS);
        if (dq > exact || exact - dq > slack) splitBroken = true;
        uint256 live = i_hook.totalShares() - SSAMM_MINIMUM_LIQUIDITY;
        uint256 rise = db == 0 ? 0 : Math.mulDiv(db * USDC_TO_WAD, 1e18, live);
        uint256 got = post.rent - pre.rent;
        if (got > rise || rise - got > slack) rentBroken = true;
    }

    /// @dev Fits the desk to the setter's caps so a post goes through it: the hub back to a quarter of the
    /// provision and the forward floor to the lowest that leaves a quarter of it to sell. False when the parked fiat
    /// has grown so far that no floor does, and the action is skipped
    function _fit() internal returns (bool) {
        DataTypes.Currency memory c = i_metaVifi.currency(i_id);
        uint256 cap = OtcBoundsModel.capOf(c);
        if (c.hU > cap) i_metaVifi.pullFromHub(i_id, c.hU - cap);
        uint256 floorZF = OtcBoundsModel.floorAtCap(i_metaVifi, i_id);
        if (OtcBoundsModel.forwardCapacity(c, floorZF) > cap) return false;
        i_metaVifi.setOtcFloors(i_id, floorZF, 0);
        return true;
    }

    function _closeDoors() internal {
        i_metaVifi.setOtcPrices(i_id, 0, 0);
    }

    /// @dev The next block, two seconds on
    function _nextBlock() internal {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Handlers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An entry through VARQ with the doors shut
    function enter(uint256 seed) external {
        _nextBlock();
        _closeDoors();
        uint256 usd = bound(seed, 1e6, MAX_ENTRY);
        Books memory pre = _books();
        i_router.expansion(i_id, usd, address(i_router));
        Books memory post = _books();
        _check(pre, usd - ((post.sU + post.hU) - (pre.sU + pre.hU)), 0);
        entries++;
    }

    /// @dev An exit through VARQ with the doors shut, of up to half the fiat the actor holds; a no-op while the
    /// actor holds less than a unit
    function exit_(uint256 seed) external {
        uint256 held = _fiat();
        if (held < 2 * MIN_FIAT) return;
        _nextBlock();
        _closeDoors();
        uint256 fiatIn = bound(seed, MIN_FIAT, held / 2);
        Books memory pre = _books();
        uint256 usdcOut = i_router.contraction(i_id, fiatIn, address(i_router));
        Books memory post = _books();
        _check(pre, ((pre.sU + pre.hU) - (post.sU + post.hU)) - usdcOut, 0);
        exits++;
    }

    /// @dev A forward desk fill, then the doors shut again
    function forward(uint256 seed) external {
        _nextBlock();
        if (!_fit()) return;
        i_metaVifi.setOtcPrices(i_id, _street() / 2, 0);
        uint256 usd = bound(seed, 1e6, MAX_FILL);
        Books memory pre = _books();
        i_router.expansion(i_id, usd, address(i_router));
        Books memory post = _books();
        _check(pre, usd - ((post.sU + post.hU) - (pre.sU + pre.hU)), 1);
        _closeDoors();
        forwards++;
        if (post.hU > pre.hU) deskForwards++;
    }

    /// @dev A reverse desk fill of up to half the fiat the actor holds, then the doors shut again; a no-op while the
    /// actor holds less than a unit
    function reverse(uint256 seed) external {
        uint256 held = _fiat();
        if (held < 2 * MIN_FIAT) return;
        _nextBlock();
        if (!_fit()) return;
        i_metaVifi.setOtcPrices(i_id, 0, OtcBoundsModel.minReversePrice(i_metaVifi, i_id));
        uint256 fiatIn = bound(seed, MIN_FIAT, held / 2);
        Books memory pre = _books();
        uint256 usdcOut = i_router.contraction(i_id, fiatIn, address(i_router));
        Books memory post = _books();
        _check(pre, ((pre.sU + pre.hU) - (post.sU + post.hU)) - usdcOut, 1);
        _closeDoors();
        reverses++;
        if (post.hU < pre.hU) deskReverses++;
    }

    /// @dev The Curator sets the split: an edge about half the time, so zero and the cap are always in reach. No
    /// ledger moves
    function setSplit(uint256 seed) external {
        uint256 pick = seed % 4;
        uint256 a;
        if (pick == 0) {
            a = 0;
        } else if (pick == 1) {
            a = WHOLE_BPS;
        } else {
            a = bound(seed / 4, 0, WHOLE_BPS);
        }
        Books memory pre = _books();
        i_metaVifi.setAlphaBps(i_id, a);
        Books memory post = _books();
        if (
            pre.qU != post.qU || pre.bU != post.bU || pre.sU != post.sU || pre.hU != post.hU || pre.zF != post.zF
                || pre.rent != post.rent
        ) setterRewrote = true;
        alpha = a;
        changes++;
    }

    /// @dev Drives every action once, with a split that gives each side a share, so the campaign never starts
    /// without the paths it checks
    function prelude() external {
        i_metaVifi.setAlphaBps(i_id, 3_000);
        alpha = 3_000;
        // The desk fills come first, while the street price is at the reverse floor: the forward fill gives the
        // actor fiat to sell back through the reverse door
        this.forward(1_000e6);
        this.reverse(1);
        this.enter(2_000e6);
        this.exit_(1);
        this.setSplit(0);
        this.enter(2_000e6);
        this.setSplit(1);
        this.exit_(1);
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract AlphaBpsInvariantTest is OtcDeskFixture {
    AlphaBpsHandler internal handler;

    function setUp() public override {
        super.setUp();
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        handler = new AlphaBpsHandler(meta, router, id);
        governance.grantRole(governance.ALLOCATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.CURATOR_ROLE(), address(handler), 0);
        handler.prelude();

        bytes4[] memory selectors = new bytes4[](5);
        selectors[0] = AlphaBpsHandler.enter.selector;
        selectors[1] = AlphaBpsHandler.exit_.selector;
        selectors[2] = AlphaBpsHandler.forward.selector;
        selectors[3] = AlphaBpsHandler.reverse.selector;
        selectors[4] = AlphaBpsHandler.setSplit.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("alphaInvariantSender"));
    }

    /// @dev The opening script drove every path and both edges of the split, so the campaign never runs without
    /// them
    function test_prelude_drivesEveryPathAndTheSetter() public view {
        assertGt(handler.entries(), 0, "a VARQ entry");
        assertGt(handler.exits(), 0, "a VARQ exit");
        assertGt(handler.forwards(), 0, "a forward fill");
        assertGt(handler.reverses(), 0, "a reverse fill");
        assertGt(handler.deskForwards(), 0, "a forward fill by the desk");
        assertGt(handler.deskReverses(), 0, "a reverse fill by the desk");
        assertGt(handler.changes(), 0, "a change of the split");
    }

    /// @dev On every path the two buckets took exactly the fee, and the vault took the floor of it at the split in
    /// force when the fee was booked
    function invariant_alpha_theFeeSplitsByTheSplitInForceWithNoDust() public view {
        assertFalse(handler.splitBroken(), "a fee did not split by the split in force");
    }

    /// @dev The rent index rises by the Guarantors' share of each fee over the live shares, and by nothing else
    function invariant_alpha_theRentIndexRisesByTheGuarantorsShare() public view {
        assertFalse(handler.rentBroken(), "the rent index moved by other than the Guarantors' share");
    }

    /// @dev A change of the split rewrites no ledger: the buckets, the escrow, the hub, the parked book and the rent
    /// index all stand
    function invariant_alpha_aChangeRewritesNoLedger() public view {
        assertFalse(handler.setterRewrote(), "a change of the split rewrote a ledger");
    }

    /// @dev The buckets hold the start plus every fee booked since, whatever the splits in between
    function invariant_alpha_theBucketsHoldEveryFeeBooked() public view {
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.qU + c.bU, handler.startFees() + handler.feesBooked(), "the buckets lost or gained a unit");
    }

    /// @dev The core holds the split the Curator last set
    function invariant_alpha_theCoreHoldsTheLastSplitSet() public view {
        assertEq(meta.currency(id).alphaBps, handler.alpha(), "the split drifted from the last change");
    }
}
