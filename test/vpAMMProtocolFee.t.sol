// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {IV4FeeController, IOwned} from "test/utils/IV4FeeController.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {CoreCaller} from "test/TestSwapper.sol";
import {OutsiderSwapper} from "test/OutsiderSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

/// @notice A Uniswap protocol fee on the vpAMM pool changes nothing: the hook consumes the whole specified amount of
/// every swap, so v4 swaps nothing and charges no fee, and no token leaves the core's custody. Every mode keeps
/// running with the fee at its ceiling, in either direction or both
/// @dev The PoolManager is the pinned Base fork's own, so the fee is set the way v4 allows it: as the
/// PoolManager's fee controller, or through a controller the PoolManager's owner installs, or through the real
/// controller's own override
contract vpAMMProtocolFeeTest is OtcDeskFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @dev v4 packs two fees in one `uint24`: the low 12 bits price zeroForOne, the high 12 bits oneForZero, each
    /// at most 1000 pips
    uint24 internal constant FEE_ZERO_FOR_ONE = 1;
    uint24 internal constant FEE_ONE_FOR_ZERO = 1 << 12;
    uint24 internal constant FEE_BOTH = FEE_ZERO_FOR_ONE | FEE_ONE_FOR_ZERO;
    uint24 internal constant FEE_MAX_ZERO_FOR_ONE = 1000;
    uint24 internal constant FEE_MAX_ONE_FOR_ZERO = 1000 << 12;
    uint24 internal constant FEE_MAX = FEE_MAX_ZERO_FOR_ONE | FEE_MAX_ONE_FOR_ZERO;
    uint256 internal constant MAX_FIELD = 1000;

    /// @dev One mode of each direction, sized well inside the pool and the float
    uint256 internal constant EXPAND_USDC = 1_000e6;
    uint256 internal constant EXPAND_FT = 100_000e18;
    uint256 internal constant CONTRACT_FT = 100_000e18;
    uint256 internal constant CONTRACT_USDC = 50e6;
    uint256 internal constant DOOR_USDC = 1_000_000e6;
    uint256 internal constant DOOR_FT = 10_000_000e18;
    /// @dev The fuzzed swap sizes, inside the pool and the float
    uint256 internal constant MIN_SWAP_USDC = 1e4;
    uint256 internal constant MAX_SWAP_USDC = 1_000e6;
    uint256 internal constant MIN_SWAP_FT = 1e17;
    uint256 internal constant MAX_SWAP_FT = 100_000e18;
    /// @dev A reverse request just past what the desk fills at the street in this state, measured: the desk takes
    /// about 8.48M FT of it and the exit takes the rest
    uint256 internal constant REVERSE_PARTIAL_FT = 10_000_000e18;
    uint256 internal constant REVERSE_PARTIAL_USDC = 8_000e6;
    /// @dev The FT an exact-out reverse request for REVERSE_PARTIAL_USDC needs, rounded up: about 11.2M, measured
    uint256 internal constant REVERSE_EXACT_OUT_FT = 20_000_000e18;
    /// @dev What the router is funded with for a run of calls, well above any one of them
    uint256 internal constant ROUTER_USDC = 10_000e6;
    uint256 internal constant ROUTER_FT = 1_000_000e18;

    /// @dev The Allocator door prices below the street, so the desk is open and fills what the floor allows
    uint256 internal constant FLOOR_NEAR_GENESIS = 0.999e18;
    bytes32 internal constant OTC_FILLED_TOPIC =
        keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");

    IPoolManager internal immutable pm = IPoolManager(Addresses.POOL_MANAGER);
    CoreCaller internal door;
    PoolKey internal vpammKey;
    address internal varqHook;

    function setUp() public override {
        super.setUp();
        DataTypes.Currency memory c = meta.currency(id);
        vpammKey = c.vpammKey;
        varqHook = address(c.varqKey.hooks);

        door = new CoreCaller(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(door), DOOR_USDC);
        // The door holds FT for the contraction modes. It is dealt, not bought, so the pool and the desk's
        // reference price stay where genesis left them
        deal(address(c.ft), address(door), DOOR_FT);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Sets the fee as the PoolManager's own fee controller, the only address v4 lets do it
    function _setFee(uint24 fee) internal {
        vm.prank(pm.protocolFeeController());
        pm.setProtocolFee(vpammKey, fee);
    }

    function _fee() internal view returns (uint24 fee) {
        (,, fee,) = pm.getSlot0(vpammKey.toId());
    }

    function _wrap(address hook, bytes memory inner) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            hook,
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /// @dev The four modes through the core's own door, each served; the exact-out ones return what they cost
    function _assertDoorServes() internal {
        uint256 ftOut = door.expand(id, -int256(EXPAND_USDC), user);
        assertGt(ftOut, 0, "the exact-in expansion paid FT");
        (uint256 usdcIn, uint256 ftExact) = door.expandIO(id, int256(EXPAND_FT), user);
        assertEq(ftExact, EXPAND_FT, "the exact-out expansion paid the FT asked for");
        assertGt(usdcIn, 0, "and charged USDC");
        uint256 usdcOut = door.contract_(id, -int256(CONTRACT_FT), user);
        assertGt(usdcOut, 0, "the exact-in contraction paid USDC");
        (uint256 ftIn, uint256 usdcExact) = door.contractIO(id, int256(CONTRACT_USDC), user);
        assertEq(usdcExact, CONTRACT_USDC, "the exact-out contraction paid the USDC asked for");
        assertGt(ftIn, 0, "and took FT");
    }

    /// @dev The four modes through the VARQ pool, the route a user's router takes, each served
    function _assertPoolServes() internal {
        fundUSDC(address(router), ROUTER_USDC);
        deal(address(meta.currency(id).ft), address(router), ROUTER_FT);
        assertGt(router.expand(id, -int256(EXPAND_USDC), user), 0, "the exact-in expansion is served");
        assertGt(router.expand(id, int256(EXPAND_FT), user), 0, "the exact-out expansion is served");
        assertGt(router.contract_(id, -int256(CONTRACT_FT), user), 0, "the exact-in contraction is served");
        assertGt(router.contract_(id, int256(CONTRACT_USDC), user), 0, "the exact-out contraction is served");
    }

    /// @dev The protocol's fee ledger holds nothing, and the PoolManager's tokens are exactly the pool's ledger
    function _assertNoFeeAccrued() internal view {
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(pm.protocolFeesAccrued(V4Currency.wrap(address(c.rt))), 0, "no RT accrued to the protocol");
        assertEq(pm.protocolFeesAccrued(V4Currency.wrap(address(c.ft))), 0, "no FT accrued to the protocol");
        assertEq(c.rt.balanceOf(Addresses.POOL_MANAGER), c.xR, "the PoolManager's RT is the X_R ledger");
    }

    /// @dev Opens the forward door at half the street and caps what it may sell, so a large request fills a
    /// little through the desk and runs the rest through the vpAMM
    function _openForwardDesk() internal {
        _post(_street(id) / 2, 0);
        meta.setOtcFloors(id, FLOOR_NEAR_GENESIS, 0);
    }

    /// @dev Reads the desk's fill off the recorded logs: whether it filled, and how much USDC it took of the request
    function _otcFill(Vm.Log[] memory logs) internal pure returns (bool seen, uint256 amountIn, uint256 filled) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == OTC_FILLED_TOPIC) {
                (, amountIn, filled,,) = abi.decode(logs[i].data, (uint256, uint256, uint256, uint256, uint256));
                seen = true;
            }
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*               Served, through the core's door              */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Expansion and contraction, exact-in and exact-out, are each served and accrue no fee, for a fee in
    /// either direction alone, in both, and at the ceiling v4 allows
    function test_door_everyModeIsServedWhileAFeeIsSet() public {
        uint24[6] memory fees =
            [FEE_ZERO_FOR_ONE, FEE_ONE_FOR_ZERO, FEE_BOTH, FEE_MAX_ZERO_FOR_ONE, FEE_MAX_ONE_FOR_ZERO, FEE_MAX];
        for (uint256 i = 0; i < fees.length; i++) {
            _setFee(fees[i]);
            assertEq(_fee(), fees[i], "the PoolManager carries the fee set");
            _assertDoorServes();
            _assertNoFeeAccrued();
        }
    }

    /// @dev The whole range of valid fees and of swap sizes, not the six fees and fixed amounts above: any nonzero
    /// low or high field leaves an exact-in expansion, an exact-in contraction and an exact-out contraction served,
    /// with nothing accrued
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 64
    function test_fuzz_door_servesForAnyNonzeroFeeAtAnySwapSize(
        uint256 zeroForOne,
        uint256 oneForZero,
        uint256 usdcIn,
        uint256 ftIn,
        uint256 usdcOut
    ) public {
        zeroForOne = bound(zeroForOne, 0, MAX_FIELD);
        oneForZero = bound(oneForZero, 0, MAX_FIELD);
        if (zeroForOne == 0 && oneForZero == 0) zeroForOne = 1;
        usdcIn = bound(usdcIn, MIN_SWAP_USDC, MAX_SWAP_USDC);
        ftIn = bound(ftIn, MIN_SWAP_FT, MAX_SWAP_FT);
        usdcOut = bound(usdcOut, 1, CONTRACT_USDC);
        // forge-lint: disable-next-line(unsafe-typecast) , both fields are at most 1000, so the packed value fits 24 bits
        uint24 fee = uint24(zeroForOne | (oneForZero << 12));
        _setFee(fee);
        door.expand(id, -int256(usdcIn), user);
        door.contract_(id, -int256(ftIn), user);
        door.contractIO(id, int256(usdcOut), user);
        _assertNoFeeAccrued();
    }

    /// @dev A fee on, off, and on again leaves every mode served, with nothing carried over
    function test_door_followsTheFeeEachTimeItChanges() public {
        _assertDoorServes();
        _setFee(FEE_MAX);
        _assertDoorServes();
        _setFee(0);
        _assertDoorServes();
        _setFee(FEE_ONE_FOR_ZERO);
        _assertDoorServes();
        _assertNoFeeAccrued();
    }

    /// @dev The fee at its ceiling takes nothing from the caller or the pool beyond the swap itself: what the
    /// door pays and gets back is the same with and without the fee
    function test_door_pricesTheSameWithAndWithoutTheFee() public {
        uint256 snap = vm.snapshotState();
        uint256 ftOutNoFee = door.expand(id, -int256(EXPAND_USDC), user);
        (uint256 usdcInNoFee,) = door.expandIO(id, int256(EXPAND_FT), user);
        vm.revertToState(snap);

        _setFee(FEE_MAX);
        assertEq(door.expand(id, -int256(EXPAND_USDC), user), ftOutNoFee, "the exact-in expansion pays the same");
        (uint256 usdcInFee,) = door.expandIO(id, int256(EXPAND_FT), user);
        assertEq(usdcInFee, usdcInNoFee, "and the exact-out expansion charges the same");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Served, through the pool                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A user's router trades the VARQ pool, whose hook calls the core, which swaps the vpAMM: all four modes
    /// are served with a fee set on the vpAMM
    function test_varqPool_everyModeIsServedWhileAFeeIsSet() public {
        _setFee(FEE_BOTH);
        _assertPoolServes();
        _assertNoFeeAccrued();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The OTC desk                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A request the desk fills only in part sends the rest through the vpAMM, and it is served: the desk
    /// fills a part and the mint and the swap take the rest
    function test_otc_aForwardRemainderIsServedWhileAFeeIsSet() public {
        _openForwardDesk();
        uint256 request = 5_000e6;
        _setFee(FEE_BOTH);
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();

        fundUSDC(address(router), request);
        vm.recordLogs();
        router.expansion(id, request, user);
        (bool seen, uint256 amountIn, uint256 filled) = _otcFill(vm.getRecordedLogs());
        assertTrue(seen, "the desk filled");
        assertEq(amountIn, request, "the event carries the whole request");
        assertGt(filled, 0, "a part");
        assertLt(filled, request, "but not all of it, so the vpAMM ran the remainder");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "and the mint ran");
        _assertNoFeeAccrued();
    }

    /// @dev The exact-out forward request is served the same way when the desk cannot fill the whole FT target
    function test_otc_anExactOutForwardRemainderIsServedWhileAFeeIsSet() public {
        _openForwardDesk();
        uint256 ftTarget = 5_000_000e18;
        _setFee(FEE_ONE_FOR_ZERO);

        fundUSDC(address(router), 100_000e6);
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        vm.recordLogs();
        router.expand(id, int256(ftTarget), user);
        (bool seen,,) = _otcFill(vm.getRecordedLogs());
        assertTrue(seen, "the desk filled a part");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "and the mint ran for the rest");
        _assertNoFeeAccrued();
    }

    /// @dev A request the desk fills whole never reaches the vpAMM, so no protocol fee is charged on it and it is
    /// served while the fee is set. The pool is not touched
    function test_otc_aForwardFillThatNeverReachesThePoolIsServedWhileAFeeIsSet() public {
        _post(_street(id) / 2, 0);
        _setFee(FEE_MAX);
        uint160 priceBefore = _sqrtPrice();
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();

        uint256 fiatOut = _asRouter(id, 1_000e6, user, true);

        assertGt(fiatOut, 0, "the desk paid");
        assertEq(meta.currency(id).ft.totalSupply(), supplyBefore, "no issuance");
        assertEq(_sqrtPrice(), priceBefore, "the vpAMM price did not move");
        _assertNoFeeAccrued();
    }

    /// @dev The reverse desk's whole fill is served while the fee is set, for the same reason
    function test_otc_aReverseFillThatNeverReachesThePoolIsServedWhileAFeeIsSet() public {
        _post(0, _street(id) / 2);
        _setFee(FEE_MAX);
        uint160 priceBefore = _sqrtPrice();

        uint256 usdOut = _asRouter(id, 1_000e18, user, false);

        assertGt(usdOut, 0, "the hub paid");
        assertEq(_sqrtPrice(), priceBefore, "the vpAMM price did not move");
        _assertNoFeeAccrued();
    }

    /// @dev A reverse request past what the desk fills runs the rest through the vpAMM exit, which is served
    function test_otc_aReverseRemainderIsServedWhileAFeeIsSet() public {
        _post(0, _street(id) / 2);
        uint256 fiatIn = REVERSE_PARTIAL_FT;
        deal(address(meta.currency(id).ft), address(router), fiatIn);
        _setFee(FEE_BOTH);

        vm.recordLogs();
        router.contraction(id, fiatIn, user);
        (bool seen, uint256 amountIn, uint256 filled) = _otcFill(vm.getRecordedLogs());
        assertTrue(seen, "the desk filled");
        assertEq(amountIn, fiatIn, "the event carries the whole request");
        assertLt(filled, fiatIn, "but not all of it, so the vpAMM ran the remainder");
        _assertNoFeeAccrued();
    }

    /// @dev An exact-out reverse request for more USDC than the desk pays is served the same way
    function test_otc_anExactOutReverseRemainderIsServedWhileAFeeIsSet() public {
        _post(0, _street(id) / 2);
        deal(address(meta.currency(id).ft), address(router), REVERSE_EXACT_OUT_FT);
        _setFee(FEE_ONE_FOR_ZERO);

        vm.recordLogs();
        router.contract_(id, int256(REVERSE_PARTIAL_USDC), user);
        (bool seen,,) = _otcFill(vm.getRecordedLogs());
        assertTrue(seen, "the desk filled a part");
        _assertNoFeeAccrued();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   What keeps running                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Adding depth moves reserves, not a swap, and pays no protocol fee
    function test_depth_addDepthRunsWhileAFeeIsSet() public {
        _setFee(FEE_MAX);
        DataTypes.Currency memory before = meta.currency(id);

        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, 1_000e6, 1, type(uint160).max);

        assertGt(rPooled, 0, "the pool took R");
        assertGt(fPooled, 0, "and F");
        assertEq(meta.currency(id).xR, before.xR + rPooled, "the X_R ledger is the pool's real holding");
        assertEq(meta.currency(id).xR, before.rt.balanceOf(Addresses.POOL_MANAGER), "ledger equals custody");
        assertEq(pm.protocolFeesAccrued(V4Currency.wrap(address(before.rt))), 0, "no fee accrued");
    }

    /// @dev Removing depth is the same primitive, and the termination unwind uses it
    function test_depth_removeDepthRunsWhileAFeeIsSet() public {
        _setFee(FEE_MAX);
        DataTypes.Currency memory before = meta.currency(id);

        (uint256 rExercised,) = keeper.removeDepth(id, 100e18);

        assertGt(rExercised, 0, "R left the pool");
        assertEq(meta.currency(id).xR, meta.currency(id).rt.balanceOf(Addresses.POOL_MANAGER), "ledger equals custody");
        assertLt(meta.currency(id).xR, before.xR, "the reserves shrank");
        assertEq(pm.protocolFeesAccrued(V4Currency.wrap(address(before.rt))), 0, "no fee accrued");
    }

    /// @dev The wind-down never swaps the vpAMM: a termination withdraws the whole reserves, and a holder claims at
    /// the locked rate. Both run with the fee at its ceiling, and the unwind leaves the same pool ledger it leaves
    /// with no fee
    function test_termination_andClaimFiatRunWhileAFeeIsSet() public {
        address holder = makeAddr("holder");
        uint256 fiat = _asRouter(id, 5_000e6, holder, true);
        _nextBlock();

        uint256 snap = vm.snapshotState();
        _terminate();
        uint256 xRWithNoFee = meta.currency(id).xR;
        vm.revertToState(snap);

        _setFee(FEE_MAX);
        _terminate();
        assertEq(meta.currency(id).xR, xRWithNoFee, "the unwind leaves the same ledger as with no fee");
        assertEq(meta.currency(id).xR, meta.currency(id).rt.balanceOf(Addresses.POOL_MANAGER), "ledger equals custody");

        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(holder);
        vm.prank(holder);
        meta.claimFiat(id, fiat / 2);
        assertGt(IERC20(Addresses.USDC).balanceOf(holder), usdcBefore, "the holder was paid");
        assertEq(pm.protocolFeesAccrued(V4Currency.wrap(address(meta.currency(id).rt))), 0, "no fee accrued");
    }

    /// @dev The Guardian co-signs and the Curator declares, the governance door into the wind-down
    function _terminate() internal {
        address guardian = makeAddr("guardian");
        address curator = makeAddr("curator");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        vm.prank(guardian);
        meta.cosignTermination(id);
        vm.prank(curator);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "the currency closed");
    }

    /// @dev Only the core trades the vpAMM: a stranger gets the door's own refusal, with the fee set
    function test_outsiderSwapIsStillRefusedAsUnauthorized() public {
        OutsiderSwapper outsider = new OutsiderSwapper(pm);
        DataTypes.Currency memory c = meta.currency(id);
        deal(address(c.ft), address(outsider), 1_000e18);
        deal(address(c.rt), address(outsider), 1_000e18);
        _setFee(FEE_BOTH);

        vm.expectRevert(
            _wrap(
                address(vpammDoor), abi.encodeWithSignature("vpAMM__UnauthorizedvpAMMSwap(address)", address(outsider))
            )
        );
        outsider.swap(vpammKey, true, -1e18);
    }

    /// @dev The runbook's read of the fee: the pool's state word at `keccak256(poolId . 6)`, shifted right by 184
    /// bits and masked to 24 bits, is the packed protocol fee
    function test_runbookSlotReadMatchesThePoolsFee() public {
        bytes32 slot = keccak256(abi.encode(PoolId.unwrap(vpammKey.toId()), uint256(6)));
        assertEq((uint256(pm.extsload(slot)) >> 184) & 0xFFFFFF, 0, "the read is zero with no fee");

        _setFee(FEE_MAX);
        assertEq((uint256(pm.extsload(slot)) >> 184) & 0xFFFFFF, FEE_MAX, "and the packed fee once one is set");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Who can set the fee                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The PoolManager's owner can install any controller, and that controller's fee changes nothing the
    /// core does
    function test_aNewControllerCanSetTheFeeAndTheCoreIsServed() public {
        vm.prank(IOwned(Addresses.POOL_MANAGER).owner());
        pm.setProtocolFeeController(address(this));
        pm.setProtocolFee(vpammKey, FEE_BOTH);

        _assertDoorServes();
        _assertNoFeeAccrued();

        pm.setProtocolFee(vpammKey, 0);
        _assertDoorServes();
    }

    /// @dev The real controller: its fee setter's override and the permissionless `triggerFeeUpdate` put a fee on
    /// the vpAMM, which changes nothing the core does, and clearing the override and triggering again takes it off
    function test_theRealControllersOverrideSwitchesTheFeeOnAndOff() public {
        IV4FeeController controller = IV4FeeController(pm.protocolFeeController());
        bytes32 poolId = PoolId.unwrap(vpammKey.toId());
        assertEq(_fee(), 0, "the pool opens with no protocol fee");

        vm.prank(controller.feeSetter());
        controller.setPoolOverride(poolId, FEE_BOTH);
        controller.triggerFeeUpdate(vpammKey);
        assertEq(_fee(), FEE_BOTH, "the controller wrote the override into the pool");
        _assertDoorServes();
        _assertNoFeeAccrued();

        vm.prank(controller.feeSetter());
        controller.clearPoolOverride(poolId);
        controller.triggerFeeUpdate(vpammKey);
        assertEq(_fee(), 0, "clearing the override and triggering again takes it off");
        _assertDoorServes();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             A fee on the VARQ and ssAMM pools              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every hook of a currency consumes the whole specified amount of its swaps, so a fee at the ceiling on
    /// the vpAMM, VARQ and ssAMM pools together changes neither what the composed routes pay nor the protocol's fee
    /// ledger of any token they touch
    function test_everyPool_aFeeAtTheCeilingChangesNoRouteAndAccruesNothing() public {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 snap = vm.snapshotState();
        (uint256 fiatNoFee, uint256 usdcNoFee) = _roundTrip();
        vm.revertToState(snap);

        uint256[4] memory accruedBefore = _accrued();
        _setFeeOn(c.vpammKey, FEE_MAX);
        _setFeeOn(c.varqKey, FEE_MAX);
        _setFeeOn(c.ssammKey, FEE_MAX);
        assertEq(_feeOf(c.vpammKey), FEE_MAX, "the vpAMM carries the fee");
        assertEq(_feeOf(c.varqKey), FEE_MAX, "the VARQ pool carries the fee");
        assertEq(_feeOf(c.ssammKey), FEE_MAX, "the ssAMM pool carries the fee");

        (uint256 fiatFee, uint256 usdcFee) = _roundTrip();

        assertGt(fiatFee, 0, "USDC bought fiat");
        assertGt(usdcFee, 0, "and the fiat sold back for USDC");
        assertEq(fiatFee, fiatNoFee, "the USDC to fiat route pays the same with the fee set");
        assertEq(usdcFee, usdcNoFee, "and so does the fiat to USDC route");
        uint256[4] memory accruedAfter = _accrued();
        for (uint256 i = 0; i < accruedAfter.length; i++) {
            assertEq(accruedAfter[i], accruedBefore[i], "no token's protocol fee ledger moved");
        }
    }

    /// @dev The fee on the VARQ pool alone, and on the ssAMM pool alone, each leave the composed round trip served
    /// and the ledger still
    function test_eachPool_aFeeAtTheCeilingLeavesTheRoundTripServed() public {
        DataTypes.Currency memory c = meta.currency(id);
        PoolKey[2] memory keys = [c.varqKey, c.ssammKey];
        for (uint256 i = 0; i < keys.length; i++) {
            uint256 snap = vm.snapshotState();
            uint256[4] memory accruedBefore = _accrued();
            _setFeeOn(keys[i], FEE_MAX);
            (uint256 fiat, uint256 usdc) = _roundTrip();
            assertGt(fiat, 0, "USDC bought fiat");
            assertGt(usdc, 0, "and the fiat sold back for USDC");
            uint256[4] memory accruedAfter = _accrued();
            for (uint256 j = 0; j < accruedAfter.length; j++) {
                assertEq(accruedAfter[j], accruedBefore[j], "no token's protocol fee ledger moved");
            }
            vm.revertToState(snap);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Internals                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _setFeeOn(PoolKey memory key, uint24 fee) internal {
        vm.prank(pm.protocolFeeController());
        pm.setProtocolFee(key, fee);
    }

    function _feeOf(PoolKey memory key) internal view returns (uint24 fee) {
        (,, fee,) = pm.getSlot0(key.toId());
    }

    /// @dev The protocol's fee ledger of USDC, the fiat token, the redemption token and the Issuer's rwaFiat
    function _accrued() internal view returns (uint256[4] memory a) {
        DataTypes.Currency memory c = meta.currency(id);
        a[0] = pm.protocolFeesAccrued(V4Currency.wrap(Addresses.USDC));
        a[1] = pm.protocolFeesAccrued(V4Currency.wrap(address(c.ft)));
        a[2] = pm.protocolFeesAccrued(V4Currency.wrap(address(c.rt)));
        a[3] = pm.protocolFeesAccrued(V4Currency.wrap(c.rwaFiat));
    }

    /// @dev USDC to fiat through the VARQ pool and the ssAMM in one lock, then all of that fiat back to USDC
    function _roundTrip() internal returns (uint256 fiatOut, uint256 usdcOut) {
        uint256 usdcIn = 1_000e6;
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).approve(address(router), usdcIn);
        fiatOut = router.usdcToFiat(id, usdcIn, 0, address(this));
        IERC20(meta.currency(id).rwaFiat).approve(address(router), fiatOut);
        usdcOut = router.fiatToUsdc(id, fiatOut, 0, address(this));
    }

    function _sqrtPrice() internal view returns (uint160) {
        return VpammReads.sqrtPriceX96(vpammKey);
    }
}
