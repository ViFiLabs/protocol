// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MoneyFlowFixture, CURRENCY_COUNT} from "test/utils/MoneyFlowFixture.sol";
import {BackingBound} from "test/BackingBound.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi, AYC_ROUNDING_DUST, BUFFER_FLOOR_DIVISOR, USDC_TO_WAD} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Two currencies, three vault holders and a router against the real core, keeper, vault and Morpho venue.
/// Every action is bounded to what the core accepts. A refusal the design makes by name is counted apart, and any
/// other revert counts as a handler revert, which fails the campaign
/// @dev The handler holds the Allocator role, so it moves the hubs and the headroom and deploys idle USDC itself. It
/// never reads `msg.sender`: the actor of each action is picked from a fuzzed seed
contract MoneyFlowHandler is Test {
    uint256 internal constant MAX_BUY = 30_000e6; // USDC 6 dp
    uint256 internal constant MAX_EXACT_OUT = 4_000e6;
    uint256 internal constant MAX_DEPOSIT = 60_000e6;
    uint256 internal constant MAX_HUB_MOVE = 20_000e6;
    uint256 internal constant MAX_WARP = 30 days;
    uint256 internal constant MAX_PRINT_BPS = 300;
    uint256 internal constant BPS = 10_000;
    uint256 internal constant ROUTER_USDC = 10_000_000e6; // what the router holds between actions
    uint256 internal constant SHARES_PER_UNIT = 1e12; // one raw USDC unit of shares in an 18 decimal vault
    /// @dev Under this many shares a claim can price to zero raw units once the exit fee is taken off
    uint256 internal constant DUST_SHARES = 2 * SHARES_PER_UNIT;
    uint256 internal constant ACTOR_COUNT = 3;

    MetaVifi internal immutable i_core;
    VifiUSDC internal immutable i_vault;
    VifiKeeper internal immutable i_keeper;
    ERC4626Adapter internal immutable i_adapter;
    TestSwapper internal immutable i_router;
    ViFiLens internal immutable i_lens;
    address internal immutable i_gate;

    bytes32[CURRENCY_COUNT] internal ids;
    uint256[CURRENCY_COUNT] internal startRate;
    address[ACTOR_COUNT] internal actors; // the vault holders: the first is the seed depositor

    /// @dev Calls that landed and calls refused by name, per action
    mapping(bytes4 => uint256) public landed;
    mapping(bytes4 => uint256) public refused;
    uint256 public handlerReverts;
    bytes4 public firstRevertAction;
    bytes public firstRevertData;
    /// @dev The most the booked dollars exceeded the held ones right after a mark
    uint256 public maxUnbackedAfterMark;
    /// @dev The most venue gain a mark left unrecognized, USDC 6 dp: the venue's value above its watermark. A leak
    /// from the float lowers the room a mark has to credit a gain, so it shows here and not in the books
    uint256 public maxUnrecognizedAfterMark;
    /// @dev The venue gain the marks booked, USDC 6 dp, so a run that marked nothing is visible
    uint256 public yieldMarked;
    /// @dev The widest gap seen between the redemption supply and the escrow, in redemption-token wei. The core's
    /// check floors the supply to USDC, so a gap under 1e12 is its rounding, not a shortfall
    uint256 public maxCanonGap;

    constructor(
        MetaVifi core,
        VifiUSDC vault,
        VifiKeeper keeper,
        ERC4626Adapter adapter,
        TestSwapper router,
        ViFiLens lens,
        address gate,
        bytes32[CURRENCY_COUNT] memory currencyIds,
        address[ACTOR_COUNT] memory vaultHolders
    ) {
        i_core = core;
        i_vault = vault;
        i_keeper = keeper;
        i_adapter = adapter;
        i_router = router;
        i_lens = lens;
        i_gate = gate;
        ids = currencyIds;
        actors = vaultHolders;
        for (uint256 i = 0; i < CURRENCY_COUNT; i++) {
            startRate[i] = core.currency(currencyIds[i]).rateSource.rate(currencyIds[i]);
        }
        deal(Addresses.USDC, address(router), ROUTER_USDC, true);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Reads                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function booked() public view returns (uint256) {
        return BackingBound.mU(i_core, _idList());
    }

    function held() public view returns (uint256) {
        return BackingBound.valueAum(i_core);
    }

    function unbacked() public view returns (uint256) {
        uint256 b = booked();
        uint256 h = held();
        return b > h ? b - h : 0;
    }

    function _idList() internal view returns (bytes32[] memory list) {
        list = new bytes32[](CURRENCY_COUNT);
        for (uint256 i = 0; i < CURRENCY_COUNT; i++) {
            list[i] = ids[i];
        }
    }

    function _id(uint256 which) internal view returns (bytes32) {
        return ids[which % CURRENCY_COUNT];
    }

    function _actor(uint256 which) internal view returns (address) {
        return actors[which % ACTOR_COUNT];
    }

    /// @dev The refusals the design makes by name, for each action that has any. Every other action accepts none.
    /// `size` is the shares of a vault claim. A `ZeroAssets` from a claim of `DUST_SHARES` or more is a failure: the
    /// vault prices a claim that large to at least one raw unit, so a refusal for no assets means the core paid
    /// nothing on a priced claim
    function _isDesigned(bytes4 action, bytes4 s, uint256 size) internal view returns (bool) {
        if (action == this.deployHubToHeadroom.selector) return s == MetaVifi.DefendCapExceeded.selector;
        if (action == this.convertExcessHeadroom.selector) return s == MetaVifi.HeadroomWithinCap.selector;
        if (action == this.deployIdle.selector) return s == MetaVifi.FrictionExceedsFloat.selector;
        if (action == this.fulfillEpoch.selector) return s == VifiUSDC.AlreadyFulfilled.selector;
        if (action == this.redeem.selector) {
            return (s == VifiUSDC.ZeroAssets.selector && size < DUST_SHARES)
                || s == VifiUSDC.ClaimFrictionTooHigh.selector || s == MetaVifi.VenueCannotPay.selector
                || s == MetaVifi.FrictionExceedsFloat.selector;
        }
        return false;
    }

    function _refusal(bytes4 action, bytes memory reason) internal {
        _refusal(action, reason, 0);
    }

    function _refusal(bytes4 action, bytes memory reason, uint256 size) internal {
        bytes4 s = reason.length >= 4 ? bytes4(reason) : bytes4(0);
        if (_isDesigned(action, s, size)) {
            refused[action]++;
            return;
        }
        if (handlerReverts == 0) {
            firstRevertAction = action;
            firstRevertData = reason;
        }
        handlerReverts++;
    }

    /// @dev Called at the end of every action
    function _observe() internal {
        for (uint256 i = 0; i < CURRENCY_COUNT; i++) {
            DataTypes.Currency memory c = i_core.currency(ids[i]);
            uint256 supply = c.rt.totalSupply();
            uint256 escrow = c.sU * USDC_TO_WAD;
            if (supply > escrow && supply - escrow > maxCanonGap) maxCanonGap = supply - escrow;
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Expansion, contraction                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The router buys vFiat through the VARQ pool, exact-in or exact-out
    function expansion(uint256 seed, uint256 which, bool exactOut) external {
        bytes32 id = _id(which);
        uint256 usd = bound(seed, 1e6, MAX_BUY);
        if (exactOut) {
            // The fiat the dollars would buy at the street price, WAD
            uint256 fiat = Math.mulDiv(usd, i_lens.dMark(id), 1e6);
            try i_router.expand(id, int256(fiat), address(i_router)) {
                landed[this.expansion.selector]++;
            } catch (bytes memory reason) {
                _refusal(this.expansion.selector, reason);
            }
        } else {
            try i_router.expansion(id, usd, address(i_router)) {
                landed[this.expansion.selector]++;
            } catch (bytes memory reason) {
                _refusal(this.expansion.selector, reason);
            }
        }
        _topUpRouter();
        _observe();
    }

    /// @dev The router sells part of the vFiat it holds back through the VARQ pool, exact-in or exact-out
    function contraction(uint256 seed, uint256 which, bool exactOut) external {
        bytes32 id = _id(which);
        uint256 fiat = Math.mulDiv(i_core.currency(id).ft.balanceOf(address(i_router)), bound(seed, 1, 100), 100);
        if (fiat == 0) return;
        if (exactOut) {
            // A USDC target worth about half the fiat, so the exit does not run past the router's balance, and no
            // more than the pool pays out in one exact-out exit
            uint256 target = Math.min(Math.mulDiv(fiat, 1e6, i_lens.dMark(id)) / 2, MAX_EXACT_OUT);
            if (target == 0) return;
            try i_router.contract_(id, int256(target), address(i_router)) {
                landed[this.contraction.selector]++;
            } catch (bytes memory reason) {
                _refusal(this.contraction.selector, reason);
            }
        } else {
            try i_router.contraction(id, fiat, address(i_router)) {
                landed[this.contraction.selector]++;
            } catch (bytes memory reason) {
                _refusal(this.contraction.selector, reason);
            }
        }
        _observe();
    }

    function _topUpRouter() internal {
        if (IERC20(Addresses.USDC).balanceOf(address(i_router)) < ROUTER_USDC / 2) {
            deal(Addresses.USDC, address(i_router), ROUTER_USDC, true);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The float, hubs and headroom            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Moves float into a hub, at most the deployable float
    function pushToHub(uint256 seed, uint256 which) external {
        uint256 room = i_core.deployableFloat();
        if (room == 0) return;
        try i_core.pushToHub(_id(which), bound(seed, 1, Math.min(room, MAX_HUB_MOVE))) {
            landed[this.pushToHub.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.pushToHub.selector, reason);
        }
        _observe();
    }

    /// @dev Moves a hub's dollars back to the float
    function pullFromHub(uint256 seed, uint256 which) external {
        bytes32 id = _id(which);
        uint256 hub = i_core.currency(id).hU;
        if (hub == 0) return;
        try i_core.pullFromHub(id, bound(seed, 1, hub)) {
            landed[this.pullFromHub.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.pullFromHub.selector, reason);
        }
        _observe();
    }

    /// @dev Moves a hub's dollars into the escrow, as the Allocator, so the defend cap applies
    function deployHubToHeadroom(uint256 seed, uint256 which) external {
        bytes32 id = _id(which);
        uint256 hub = i_core.currency(id).hU;
        if (hub == 0) return;
        try i_core.deployHubToHeadroom(id, bound(seed, 1, hub)) {
            landed[this.deployHubToHeadroom.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.deployHubToHeadroom.selector, reason);
        }
        _observe();
    }

    /// @dev Moves the escrow above the reserve cap back to the hub. Anyone may call it
    function convertExcessHeadroom(uint256 which) external {
        try i_core.convertExcessHeadroom(_id(which)) {
            landed[this.convertExcessHeadroom.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.convertExcessHeadroom.selector, reason);
        }
        _observe();
    }

    /// @dev Deploys idle USDC to the venue, leaving the buffer floor idle
    function deployIdle(uint256 seed) external {
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(i_core));
        uint256 floor_ = i_core.navL() / BUFFER_FLOOR_DIVISOR;
        if (idle <= floor_) return;
        uint256 amount = bound(seed, 1, Math.min(idle - floor_, MAX_HUB_MOVE));
        try i_core.deployIdle(address(i_adapter), amount) {
            landed[this.deployIdle.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.deployIdle.selector, reason);
        }
        _observe();
    }

    /// @dev Books the venue's gain. The check is on the books right after the mark
    function mark() external {
        try i_keeper.markYield() returns (uint256 y) {
            landed[this.mark.selector]++;
            yieldMarked += y;
            uint256 gap = unbacked();
            if (gap > maxUnbackedAfterMark) maxUnbackedAfterMark = gap;
            uint256 live = i_adapter.valuationInUSDC();
            uint256 marked = i_core.aycMarked(address(i_adapter));
            if (live > marked && live - marked > maxUnrecognizedAfterMark) maxUnrecognizedAfterMark = live - marked;
        } catch (bytes memory reason) {
            _refusal(this.mark.selector, reason);
        }
        _observe();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The vault                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function deposit(uint256 seed, uint256 who) external {
        address actor = _actor(who);
        uint256 amount = bound(seed, 1_000e6, MAX_DEPOSIT);
        deal(Addresses.USDC, actor, amount, true);
        vm.startPrank(actor);
        IERC20(Addresses.USDC).approve(address(i_vault), amount);
        try i_vault.deposit(amount, actor) {
            landed[this.deposit.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.deposit.selector, reason);
        }
        vm.stopPrank();
        _observe();
    }

    /// @dev A holder queues a part of its shares
    function requestRedeem(uint256 seed, uint256 who) external {
        address actor = _actor(who);
        uint256 shares = Math.mulDiv(i_vault.balanceOf(actor), bound(seed, 1, 20), 100);
        if (shares == 0) return;
        vm.startPrank(actor);
        try i_vault.requestRedeem(shares, actor, actor) {
            landed[this.requestRedeem.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.requestRedeem.selector, reason);
        }
        vm.stopPrank();
        _observe();
    }

    /// @dev Waits for the settlement epoch to become eligible and prices it
    function fulfillEpoch() external {
        i_vault.rollOpenEpoch();
        (, uint64 eligible,,,,) = i_vault.epochAt(i_vault.settlementEpochIndex());
        if (vm.getBlockTimestamp() < eligible) vm.warp(eligible);
        vm.roll(block.number + 1);
        try i_vault.fulfillEpoch() {
            landed[this.fulfillEpoch.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.fulfillEpoch.selector, reason);
        }
        _observe();
    }

    /// @dev A holder claims a part of what its priced requests have been funded
    function redeem(uint256 seed, uint256 who) external {
        address actor = _actor(who);
        uint256 claimable = i_vault.maxRedeem(actor);
        if (claimable < SHARES_PER_UNIT) return;
        uint256 shares = seed % 3 == 0 ? claimable : bound(seed >> 8, SHARES_PER_UNIT, claimable);
        vm.prank(actor);
        try i_vault.redeem(shares, actor, actor) {
            landed[this.redeem.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.redeem.selector, reason, shares);
        }
        _observe();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The oracle and time                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An oracle print up to MAX_PRINT_BPS either way of the start rate
    function print(uint256 seed, uint256 which, bool down) external {
        uint256 b = bound(seed, 0, MAX_PRINT_BPS);
        uint256 rate = Math.mulDiv(startRate[which % CURRENCY_COUNT], down ? BPS - b : BPS + b, BPS);
        vm.mockCall(i_gate, abi.encodeCall(IRateSource.rate, (_id(which))), abi.encode(rate));
        landed[this.print.selector]++;
        _observe();
    }

    function warp(uint256 seed) external {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + bound(seed, 1, MAX_WARP));
        landed[this.warp.selector]++;
        _observe();
    }

    /// @dev A fixed opening script that drives every action once, so a run never lacks one whatever it draws
    function prelude() external {
        this.expansion(MAX_BUY, 0, false);
        this.expansion(10_000e6, 1, true);
        this.contraction(50, 0, false);
        this.contraction(30, 1, true);
        this.pushToHub(5_000e6, 0);
        this.pullFromHub(1_000e6, 0);
        this.deployHubToHeadroom(2_000e6, 1);
        this.convertExcessHeadroom(0);
        this.deployIdle(5_000e6);
        this.print(100, 0, true);
        this.deposit(20_000e6, 1);
        this.requestRedeem(10, 0);
        this.warp(1 days);
        this.mark();
        this.fulfillEpoch();
        this.redeem(0, 0);
    }
}

/// @notice The money flows of the core in any order: custody of the booked dollars, solvency of every currency's
/// escrow, and the place of every redemption token and parked fiat token, after every call
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract MoneyFlowInvariantTest is MoneyFlowFixture {
    /// @dev A currency's fields sit at these word offsets from the start of its struct in the core's `currencies`
    /// mapping, which `test_layout_` pins to the getters
    uint256 internal constant SU_OFFSET = 18;
    uint256 internal constant ZF_OFFSET = 19;
    uint256 internal constant XR_OFFSET = 29;
    /// @dev The venue gain a mark may leave unrecognized, USDC 6 dp. A mark credits its gain to each live currency by
    /// flooring the currency's share, which loses at most one unit for all but one currency, and the booked dollars
    /// may sit one unit above idle USDC plus the venue's watermark. The listing's rounding reserve is zero for a
    /// venue that declares a rounding bound of one unit
    uint256 internal constant UNRECOGNIZED_BOUND = CURRENCY_COUNT - 1 + AYC_ROUNDING_DUST;

    MoneyFlowHandler internal handler;
    bytes4[] internal actions;
    string[] internal actionNames;

    function setUp() public override {
        super.setUp();
        address[3] memory holders = [lp, makeAddr("moneyFlowHolderA"), makeAddr("moneyFlowHolderB")];
        handler = new MoneyFlowHandler(meta, vault, keeper, adapter, router, lens, gate, ids, holders);
        governance.grantRole(governance.ALLOCATOR_ROLE(), address(handler), 0);
        handler.prelude();

        _target(MoneyFlowHandler.expansion.selector, "expansion");
        _target(MoneyFlowHandler.contraction.selector, "contraction");
        _target(MoneyFlowHandler.pushToHub.selector, "pushToHub");
        _target(MoneyFlowHandler.pullFromHub.selector, "pullFromHub");
        _target(MoneyFlowHandler.deployHubToHeadroom.selector, "deployHubToHeadroom");
        _target(MoneyFlowHandler.convertExcessHeadroom.selector, "convertExcessHeadroom");
        _target(MoneyFlowHandler.deployIdle.selector, "deployIdle");
        _target(MoneyFlowHandler.mark.selector, "mark");
        _target(MoneyFlowHandler.deposit.selector, "deposit");
        _target(MoneyFlowHandler.requestRedeem.selector, "requestRedeem");
        _target(MoneyFlowHandler.fulfillEpoch.selector, "fulfillEpoch");
        _target(MoneyFlowHandler.redeem.selector, "redeem");
        _target(MoneyFlowHandler.print.selector, "print");
        _target(MoneyFlowHandler.warp.selector, "warp");
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: actions}));
        targetSender(makeAddr("moneyFlowSender"));
    }

    function _target(bytes4 selector, string memory name) internal {
        actions.push(selector);
        actionNames.push(name);
    }

    /// @dev Logs what the last run landed and was refused by name, so a campaign that silently stopped reaching an
    /// action is visible in `-vv` output
    function afterInvariant() public {
        for (uint256 i = 0; i < actions.length; i++) {
            emit log_named_uint(string.concat("landed ", actionNames[i]), handler.landed(actions[i]));
            emit log_named_uint(string.concat("refused ", actionNames[i]), handler.refused(actions[i]));
        }
        emit log_named_uint("venue gain the marks booked, USDC 6 dp", handler.yieldMarked());
        emit log_named_uint("max redemption-supply gap over the escrow, wei", handler.maxCanonGap());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Invariants                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev With no venue loss in the campaign, the booked dollars `A_U + T_U + sum E_U` never exceed the USDC
    /// balance plus the venue's value, but for the venue's one unit of rounding. Right after a mark they do not.
    /// @dev Between marks the venue's unmarked gain (over 100 USDC after a long warp) sits on the held side, so a
    /// leak smaller than it is invisible to the first check. The mark credits at most the room between the held and
    /// the booked dollars, so a leak leaves that much of the venue's gain unrecognized: the last check reads it
    function invariant_custody() public view {
        assertLe(handler.booked(), handler.held() + AYC_ROUNDING_DUST, "booked dollars exceed what the core holds");
        assertEq(handler.maxUnbackedAfterMark(), 0, "a mark left booked dollars with no backing");
        assertLe(
            handler.maxUnrecognizedAfterMark(),
            UNRECOGNIZED_BOUND,
            "a mark left venue gain unrecognized beyond rounding"
        );
    }

    /// @dev Every live currency's escrow covers its redemption supply, in the floored form the core checks. The lens's
    /// `cU` reads the same two fields with the same floor, so it adds no independent check and is not asserted
    function invariant_solvency() public view {
        for (uint256 i = 0; i < CURRENCY_COUNT; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            assertGe(c.sU, c.rt.totalSupply() / USDC_TO_WAD, "the escrow is below the redemption supply");
        }
    }

    /// @dev Every redemption token sits in the pool or the parked book, as the ledgers say, and the core holds the
    /// parked fiat it books
    function invariant_locations() public view {
        for (uint256 i = 0; i < CURRENCY_COUNT; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            assertEq(c.xR, c.rt.balanceOf(Addresses.POOL_MANAGER), "X_R is not what the PoolManager holds");
            assertEq(c.zR, c.rt.balanceOf(address(meta)), "Z_R is not what the core holds");
            assertEq(c.rt.totalSupply(), c.xR + c.zR, "the redemption supply is not X_R plus Z_R");
            assertGe(c.ft.balanceOf(address(meta)), c.zF, "the core holds less fiat than it parks");
        }
    }

    /// @dev No action reverted but for the refusals the design makes by name
    function invariant_noHandlerCallReverts() public view {
        assertEq(handler.handlerReverts(), 0, "a handler call reverted");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The opening script                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A per-run count would fail on runs that never draw an action, so the script drives each once and the
    /// campaign runs from the state it leaves
    function test_prelude_drivesEveryAction() public view {
        for (uint256 i = 0; i < actions.length; i++) {
            assertGt(handler.landed(actions[i]), 0, "an action never landed in the opening script");
        }
        assertEq(handler.handlerReverts(), 0, "an opening action reverted");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Mutants                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // Each mutant writes one fault into the core's ledgers and expects the invariant to fail on it, after the
    // invariant has passed on the clean state. They test the suite's own checks, so a fault no `src/` guard rejects
    // is written by hand.

    function _layoutSlot(string memory label) internal view returns (uint256) {
        string memory json = vm.readFile("out/MetaVifi.sol/MetaVifi.json");
        return
            vm.parseUint(
                vm.parseJsonString(json, string.concat(".storageLayout.storage[?(@.label=='", label, "')].slot"))
            );
    }

    function _currencySlot(bytes32 id, uint256 offset) internal view returns (bytes32) {
        return bytes32(uint256(keccak256(abi.encode(id, _layoutSlot("currencies")))) + offset);
    }

    function _write(bytes32 slot, uint256 value) internal {
        vm.store(address(meta), slot, bytes32(value));
    }

    /// @dev The offsets the mutants write at hold the fields the invariants read
    function test_layout_theCurrencyFieldsSitAtTheOffsetsTheMutantsWrite() public view {
        DataTypes.Currency memory c = meta.currency(ids[0]);
        assertEq(uint256(vm.load(address(meta), _currencySlot(ids[0], SU_OFFSET))), c.sU, "sU");
        assertEq(uint256(vm.load(address(meta), _currencySlot(ids[0], ZF_OFFSET))), c.zF, "zF");
        assertEq(uint256(vm.load(address(meta), _currencySlot(ids[0], XR_OFFSET))), c.xR, "xR");
        assertEq(uint256(vm.load(address(meta), bytes32(_layoutSlot("aU")))), meta.aU(), "aU");
    }

    /// @dev A dollar booked to the float with no USDC behind it, the smallest that clears the venue's unit of rounding
    function test_mutant_custody_aBookedDollarWithNoUsdcBehindIt() public {
        handler.mark();
        this.invariant_custody();

        uint256 slack = handler.held() - handler.booked();
        _write(bytes32(_layoutSlot("aU")), meta.aU() + slack + AYC_ROUNDING_DUST + 1);

        assertGt(handler.booked(), handler.held() + AYC_ROUNDING_DUST, "the fault books past the backing");
        vm.expectRevert();
        this.invariant_custody();
    }

    /// @dev A currency whose escrow is one unit below its redemption supply
    function test_mutant_solvency_anEscrowOneUnitShort() public {
        this.invariant_solvency();

        DataTypes.Currency memory c = meta.currency(ids[0]);
        _write(_currencySlot(ids[0], SU_OFFSET), c.rt.totalSupply() / USDC_TO_WAD - 1);

        assertLt(meta.currency(ids[0]).sU, c.rt.totalSupply() / USDC_TO_WAD, "the fault leaves the escrow short");
        vm.expectRevert();
        this.invariant_solvency();
    }

    /// @dev A leak the venue's unmarked gain hides from the books: the float pays out one unit more than it books, as
    /// a claim that debits one unit too little would, and the mark then recognizes less gain than the venue holds
    function test_mutant_custody_aLeakHiddenBehindTheUnmarkedGain() public {
        handler.warp(30 days);
        handler.mark();
        this.invariant_custody();

        handler.warp(30 days);
        _write(bytes32(_layoutSlot("aU")), meta.aU() + UNRECOGNIZED_BOUND + 1);
        assertGt(
            handler.held() - handler.booked(),
            UNRECOGNIZED_BOUND + 1,
            "the venue's unmarked gain covers the leak, so the books alone do not show it"
        );
        handler.mark();

        assertEq(handler.maxUnbackedAfterMark(), 0, "the books are backed after the mark");
        assertGt(handler.maxUnrecognizedAfterMark(), UNRECOGNIZED_BOUND, "the mark left the leak as unrecognized gain");
        vm.expectRevert(
            bytes(
                string.concat(
                    "a mark left venue gain unrecognized beyond rounding: ",
                    vm.toString(handler.maxUnrecognizedAfterMark()),
                    " > ",
                    vm.toString(UNRECOGNIZED_BOUND)
                )
            )
        );
        this.invariant_custody();
    }

    /// @dev A pooled redemption token the ledger does not count
    function test_mutant_locations_aRedemptionTokenTheLedgerForgot() public {
        this.invariant_locations();

        DataTypes.Currency memory c = meta.currency(ids[1]);
        _write(_currencySlot(ids[1], XR_OFFSET), c.xR + 1);

        assertEq(meta.currency(ids[1]).xR, c.rt.balanceOf(Addresses.POOL_MANAGER) + 1, "the ledger is one token ahead");
        vm.expectRevert(
            bytes(
                string.concat(
                    "X_R is not what the PoolManager holds: ", vm.toString(c.xR + 1), " != ", vm.toString(c.xR)
                )
            )
        );
        this.invariant_locations();
    }

    /// @dev Parked fiat the core does not hold
    function test_mutant_locations_parkedFiatTheCoreDoesNotHold() public {
        this.invariant_locations();

        DataTypes.Currency memory c = meta.currency(ids[1]);
        uint256 held = c.ft.balanceOf(address(meta));
        _write(_currencySlot(ids[1], ZF_OFFSET), held + 1);

        assertGt(meta.currency(ids[1]).zF, held, "the ledger parks one token more than the core holds");
        vm.expectRevert(
            bytes(
                string.concat(
                    "the core holds less fiat than it parks: ", vm.toString(held), " < ", vm.toString(held + 1)
                )
            )
        );
        this.invariant_locations();
    }

    /// @dev A refusal that is no designed one: the protocol pause refuses a deposit with an error the handler does
    /// not name
    function test_mutant_noHandlerCallReverts_anUnnamedRefusal() public {
        this.invariant_noHandlerCallReverts();

        meta.pause(true, bytes32(0), 1 days);
        handler.deposit(10_000e6, 1);

        assertEq(handler.handlerReverts(), 1, "the deposit counts as a revert");
        assertEq(handler.firstRevertAction(), MoneyFlowHandler.deposit.selector, "and it is the deposit");
        assertEq(bytes4(handler.firstRevertData()), VifiUSDC.ProtocolPaused.selector, "refused by the pause");
        vm.expectRevert();
        this.invariant_noHandlerCallReverts();
    }
}
