// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Vm} from "@forge-std/Vm.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {SsammOnlySwapper} from "test/StaleExit.t.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";

/// @notice The Guardian pause on the ssAMM: all six user doors (swap, deposit, request, removal, book claim and sweep)
/// are refused while the protocol or the pool's currency is paused, and the genesis deposit is not.
/// @dev Two currencies stand on one core, so a currency pause can be told apart from a global one and from a sibling.
/// Swaps go through `SsammOnlySwapper`, which calls the pool and nothing in the core, so the hook's own refusal is what
/// each swap test sees. The other five doors are `VifiKeeper`'s. The refusals are matched as exact bytes.
contract ssAMMPauseTest is ForkFixture {
    /// @dev The four Guarantor doors `VifiKeeper` gates, in the order a Guarantor uses them.
    enum Door {
        Request,
        Remove,
        ClaimBook,
        Sweep
    }

    MetaVifi internal meta;
    ViFiFactory internal factory;
    SsammOnlySwapper internal swapper;
    ssAMMHook internal hookA;
    ssAMMHook internal hookB;
    bytes32 internal idA;
    bytes32 internal idB;
    address internal trader = makeAddr("trader");

    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant GENESIS_HUB = 50_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The rwaFiat a swap sells, 6 decimals: about 700 USDC at the genesis rate, a few percent of the pool.
    uint256 internal constant SWAP_FIAT_IN = 1_000_000e6;

    /// @dev The rwaFiat the pool holds is 6 decimals and the vFiat is 18, and the pool prices them at parity, so one
    /// vFiat unit pairs with 1e-12 rwaFiat units.
    uint256 internal constant FIAT_SCALE = 1e12;

    uint256 internal constant PAUSE_FOR = 1 days;

    /// @dev The shares a `Door.Request` asks to move, set by `_prepare` so the door call itself is the next call.
    uint256 internal requestShares;

    /// @dev The exact bytes of the refusals, the hook's for a swap and `VifiKeeper`'s for the other doors. Spelled out rather than read off `Errors`, so the test pins the
    /// ABI and not just the name.
    bytes4 internal constant PROTOCOL_PAUSED = bytes4(keccak256("ssAMM__ProtocolPaused(uint256)"));
    bytes4 internal constant CURRENCY_PAUSED = bytes4(keccak256("ssAMM__CurrencyPaused(bytes32,uint256)"));

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        swapper = new SsammOnlySwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        idA = _openCurrency("NGN");
        hookA = ssAMMHook(address(meta.currency(idA).ssammKey.hooks));
        idB = _openCurrency("NGN2");
        hookB = ssAMMHook(address(meta.currency(idB).ssammKey.hooks));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Swaps and deposits                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Not paused, both currencies swap and take deposits. The positive control for every refusal below.
    function test_pause_noneLetsBothCurrenciesTradeAndTakeDeposits() public {
        assertGt(_swap(idA), 0, "the first currency swaps");
        assertGt(_swap(idB), 0, "and the second");
        assertGt(_deposit(idA, _swap(idA)), 0, "the first currency takes a deposit");
        assertGt(_deposit(idB, _swap(idB)), 0, "and the second");
    }

    /// @dev A currency pause refuses a swap on that currency's pool, with the currency and the deadline in the error.
    /// @dev Killed by: no gate in the swap path; a gate that never reads `pausedUntilOf`.
    function test_swap_currencyPauseRefusesThatCurrency() public {
        meta.pause(false, idA, PAUSE_FOR);
        _expectSwapRefused(idA, _currencyPaused(idA, block.timestamp + PAUSE_FOR));
    }

    /// @dev A currency pause refuses a deposit on that currency.
    /// @dev Killed by: no gate in `addLiquidity`; a gate that never reads `pausedUntilOf`.
    function test_addLiquidity_currencyPauseRefusesThatCurrency() public {
        uint256 vfiat = _swap(idA);
        meta.pause(false, idA, PAUSE_FOR);
        _expectDepositRefused(idA, vfiat, _currencyPaused(idA, block.timestamp + PAUSE_FOR));
    }

    /// @dev A pause on one currency leaves its sibling's pool open, for a swap and for a deposit.
    /// @dev Killed by: a gate that reads another currency's pause, or one shared by every hook.
    function test_pause_currencyPauseLeavesTheSiblingOpen() public {
        uint256 vfiatB = _swap(idB);
        meta.pause(false, idA, PAUSE_FOR);

        assertGt(_swap(idB), 0, "the sibling still swaps");
        assertGt(_deposit(idB, vfiatB), 0, "and still takes a deposit");
    }

    /// @dev A global pause refuses a swap on every currency, with the global error.
    /// @dev Killed by: no gate in the swap path; a gate that never reads the global `pausedUntil`.
    function test_swap_globalPauseRefusesEveryCurrency() public {
        meta.pause(true, bytes32(0), PAUSE_FOR);
        bytes memory refused = _protocolPaused(block.timestamp + PAUSE_FOR);
        _expectSwapRefused(idA, refused);
        _expectSwapRefused(idB, refused);
    }

    /// @dev A global pause refuses a deposit on every currency.
    /// @dev Killed by: no gate in `addLiquidity`; a gate that never reads the global `pausedUntil`.
    function test_addLiquidity_globalPauseRefusesEveryCurrency() public {
        uint256 vfiatA = _swap(idA);
        uint256 vfiatB = _swap(idB);
        meta.pause(true, bytes32(0), PAUSE_FOR);
        bytes memory refused = _protocolPaused(block.timestamp + PAUSE_FOR);
        _expectDepositRefused(idA, vfiatA, refused);
        _expectDepositRefused(idB, vfiatB, refused);
    }

    /// @dev Both scopes on: the global one is named, as the core names it first.
    function test_swap_bothScopesNameTheGlobalPause() public {
        meta.pause(false, idA, PAUSE_FOR);
        meta.pause(true, bytes32(0), 2 * PAUSE_FOR);
        _expectSwapRefused(idA, _protocolPaused(block.timestamp + 2 * PAUSE_FOR));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Deadline and release                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A currency pause is exclusive at its deadline: refused one second before it, open at it, with no call in
    /// between. A swap and a deposit follow the same instant.
    /// @dev Killed by: a deadline test of `<=` instead of `<`.
    function test_pause_currencyPauseIsExclusiveAtTheDeadlineAndExpiresOnItsOwn() public {
        uint256 vfiat = _swap(idA);
        meta.pause(false, idA, PAUSE_FOR);
        uint256 until = block.timestamp + PAUSE_FOR;

        vm.warp(until - 1);
        _expectSwapRefused(idA, _currencyPaused(idA, until));
        _expectDepositRefused(idA, vfiat, _currencyPaused(idA, until));

        vm.warp(until);
        assertGt(_swap(idA), 0, "open at the deadline");
        assertGt(_deposit(idA, vfiat), 0, "and takes a deposit at it");
    }

    /// @dev The same boundary for the global pause.
    /// @dev Killed by: a deadline test of `<=` instead of `<` on the global read.
    function test_pause_globalPauseIsExclusiveAtTheDeadlineAndExpiresOnItsOwn() public {
        uint256 vfiat = _swap(idA);
        meta.pause(true, bytes32(0), PAUSE_FOR);
        uint256 until = block.timestamp + PAUSE_FOR;

        vm.warp(until - 1);
        _expectSwapRefused(idA, _protocolPaused(until));
        _expectDepositRefused(idA, vfiat, _protocolPaused(until));

        vm.warp(until);
        assertGt(_swap(idA), 0, "open at the deadline");
        assertGt(_deposit(idA, vfiat), 0, "and takes a deposit at it");
    }

    /// @dev `pause(..., 0)` releases a currency pause at once, in the block it is called.
    function test_pause_zeroDurationReleasesACurrencyAtOnce() public {
        uint256 vfiat = _swap(idA);
        meta.pause(false, idA, PAUSE_FOR);
        _expectSwapRefused(idA, _currencyPaused(idA, block.timestamp + PAUSE_FOR));

        meta.pause(false, idA, 0);
        assertGt(_swap(idA), 0, "the swap runs in the block of the release");
        assertGt(_deposit(idA, vfiat), 0, "and so does the deposit");
    }

    /// @dev `pause(..., 0)` releases the global pause at once.
    function test_pause_zeroDurationReleasesTheGlobalPauseAtOnce() public {
        uint256 vfiat = _swap(idB);
        meta.pause(true, bytes32(0), PAUSE_FOR);
        _expectSwapRefused(idB, _protocolPaused(block.timestamp + PAUSE_FOR));

        meta.pause(true, bytes32(0), 0);
        assertGt(_swap(idB), 0, "the swap runs in the block of the release");
        assertGt(_deposit(idB, vfiat), 0, "and so does the deposit");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     A refused swap                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A swap refused by the pause moves no reserve, no share, no theta and no breach clock, and the trader keeps
    /// the rwaFiat. The book is thinned by a mock so the breach clock is a live variable: the same swap without the pause
    /// opens it, which the control shows.
    function test_swap_refusedByAPauseMovesNoThetaAndNoReserve() public {
        (uint256 r0, uint256 r1) = hookA.reserves();
        uint256 shares = hookA.totalShares();
        uint256 theta = meta.theta(idA);
        _thinTheBook(idA, THETA_MIN / 2);

        uint256 snap = vm.snapshotState();
        _swap(idA);
        assertGt(meta.thetaBreachedAtOf(idA), 0, "control: a swap on a thin book opens the breach clock");
        vm.revertToState(snap);

        meta.pause(false, idA, PAUSE_FOR);
        _expectSwapRefused(idA, _currencyPaused(idA, block.timestamp + PAUSE_FOR));
        assertEq(meta.thetaBreachedAtOf(idA), 0, "the refused swap opened no breach clock");
        assertEq(IERC20(Addresses.CNGN).balanceOf(trader), SWAP_FIAT_IN, "and the trader keeps the rwaFiat");

        vm.clearMockedCalls();
        (uint256 s0, uint256 s1) = hookA.reserves();
        assertEq(s0, r0, "reserve 0 did not move");
        assertEq(s1, r1, "reserve 1 did not move");
        assertEq(hookA.totalShares(), shares, "shares did not move");
        assertEq(meta.theta(idA), theta, "theta did not move");
    }

    /// @dev After the pause ends the pool trades again, with no call from anyone.
    function test_swap_tradesAgainAfterThePauseEnds() public {
        meta.pause(false, idA, PAUSE_FOR);
        _expectSwapRefused(idA, _currencyPaused(idA, block.timestamp + PAUSE_FOR));

        vm.warp(block.timestamp + PAUSE_FOR);
        (uint256 r0Before, uint256 r1Before) = hookA.reserves();
        assertGt(_swap(idA), 0, "the swap pays out");
        (uint256 r0After, uint256 r1After) = hookA.reserves();
        assertTrue(r0After != r0Before && r1After != r1Before, "and moved both reserves");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The Guarantor doors                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Each door is refused under a currency pause, one second before the deadline, and works at the deadline with
    /// no call between, and works at once after `pause(..., 0)`. The shared body is `_checkDoor`.
    /// @dev Killed by: the door's gate removed; the currency scope not read; a deadline test of `<=`.
    function test_requestRemoveLiquidity_followsACurrencyPause() public {
        _checkDoor(Door.Request, false);
    }

    function test_removeLiquidity_followsACurrencyPause() public {
        _checkDoor(Door.Remove, false);
    }

    function test_claimBook_followsACurrencyPause() public {
        _checkDoor(Door.ClaimBook, false);
    }

    function test_sweepssAMM_followsACurrencyPause() public {
        _checkDoor(Door.Sweep, false);
    }

    /// @dev The same under a global pause, which is read first and names the protocol.
    /// @dev Killed by: the door's gate removed; the global scope not read; a deadline test of `<=`.
    function test_requestRemoveLiquidity_followsAGlobalPause() public {
        _checkDoor(Door.Request, true);
    }

    function test_removeLiquidity_followsAGlobalPause() public {
        _checkDoor(Door.Remove, true);
    }

    function test_claimBook_followsAGlobalPause() public {
        _checkDoor(Door.ClaimBook, true);
    }

    function test_sweepssAMM_followsAGlobalPause() public {
        _checkDoor(Door.Sweep, true);
    }

    /// @dev A pause on one currency leaves its sibling's four doors open.
    /// @dev Killed by: a gate that reads another currency's pause, or that reads only the global one for a sibling.
    function test_doors_aCurrencyPauseLeavesTheSiblingsDoorsOpen() public {
        for (uint256 d = 0; d < 4; d++) {
            uint256 snap = vm.snapshotState();
            _prepare(Door(d), idB);
            meta.pause(false, idA, PAUSE_FOR);
            _doorCall(Door(d), idB);
            vm.revertToState(snap);
        }
    }

    /// @dev The doors of a paused currency refuse only that currency: the pause on the sibling does not reach it.
    function test_doors_aCurrencyPauseStillRefusesItsOwnDoorsWhileTheSiblingPaysOut() public {
        _prepare(Door.Request, idA);
        meta.pause(false, idA, PAUSE_FOR);
        _expectDoorRefused(Door.Request, idA, _currencyPaused(idA, block.timestamp + PAUSE_FOR));
        _prepare(Door.Request, idB);
        _doorCall(Door.Request, idB);
        assertGt(hookB.pendingShares(issuer), 0, "the sibling's request is taken");
        assertEq(hookA.pendingShares(issuer), 0, "and the paused currency's is not");
    }

    /// @dev A termination claim is the same under a pause: `claimBook` of a closed currency is refused while the pause
    /// is on and pays the same after it, and so does the sweep of a closed currency.
    /// @dev Killed by: the `claimBook` or `sweepssAMM` gate removed.
    function test_claimBookAndSweep_afterATerminationFollowAPause() public {
        _prepare(Door.ClaimBook, idA);
        assertTrue(meta.currency(idA).terminated, "not vacuous: the currency is closed");
        meta.pause(true, bytes32(0), PAUSE_FOR);
        bytes memory refused = _protocolPaused(block.timestamp + PAUSE_FOR);
        _expectDoorRefused(Door.ClaimBook, idA, refused);
        _expectDoorRefused(Door.Sweep, idA, refused);

        vm.warp(block.timestamp + PAUSE_FOR);
        _doorCall(Door.Sweep, idA);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(issuer);
        _doorCall(Door.ClaimBook, idA);
        assertGt(IERC20(Addresses.CNGN).balanceOf(issuer) - fiatBefore, 0, "the claim pays once the pause has ended");
    }

    /// @dev Under a global pause all four Guarantor doors are refused together, and a swap and a deposit with them.
    /// Released, the same sequence runs.
    function test_pause_guarantorDoorsAreRefusedUnderAGlobalPause() public {
        _prepare(Door.Remove, idA);
        meta.pause(true, bytes32(0), PAUSE_FOR);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is paused");
        bytes memory refused = _protocolPaused(block.timestamp + PAUSE_FOR);
        _expectSwapRefused(idA, refused);
        _expectDoorRefused(Door.Sweep, idA, refused);
        _expectDoorRefused(Door.Remove, idA, refused);
        requestShares = hookA.shares(issuer) / 2;
        _expectDoorRefused(Door.Request, idA, refused);

        meta.pause(true, bytes32(0), 0);
        _doorCall(Door.Sweep, idA);
        _doorCall(Door.Remove, idA);
        _doorCall(Door.Request, idA);
        assertGt(hookA.pendingShares(issuer), 0, "released, a new request is taken");
    }

    /// @dev A request made before a pause is not lost by it. The commitment lock is not moved by a pause: the unlock
    /// time stays where the request put it, and nothing restarts. A request that matures inside a pause waits for the
    /// pause to end and is paid at once after it.
    function test_requestRemoveLiquidity_aRequestMaturingInsideAPauseIsPaidAtOnceAfterIt() public {
        uint256 shares = hookA.shares(issuer) / 2;
        vm.prank(issuer);
        uint256 unlocksAt = keeper.requestRemoveLiquidity(idA, shares);
        assertEq(hookA.unlockAt(issuer), unlocksAt, "the request set the unlock time");

        vm.warp(unlocksAt - PAUSE_FOR / 2);
        meta.pause(true, bytes32(0), PAUSE_FOR);
        uint256 until = block.timestamp + PAUSE_FOR;
        assertGt(until, unlocksAt, "not vacuous: the cooldown matures inside the pause");

        vm.warp(unlocksAt);
        _expectDoorRefused(Door.Remove, idA, _protocolPaused(until));
        assertEq(hookA.unlockAt(issuer), unlocksAt, "the pause did not move the unlock time");
        assertEq(hookA.pendingShares(issuer), shares, "and the pending shares are where they were");

        vm.warp(until);
        _doorCall(Door.Remove, idA);
        assertEq(hookA.pendingShares(issuer), 0, "paid at once when the pause has ended, with no new wait");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The genesis                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A currency can still be admitted while a sibling is paused: the genesis deposit does not come through the
    /// keeper's user door. The new currency's Issuer holds the genesis shares.
    /// @dev Killed by: the deposit gate put back in the hook, or in the core's `addLiquidity`, reading a pause that
    /// belongs to the sibling.
    function test_createCurrency_underASiblingsPauseSeeds() public {
        meta.pause(false, idA, PAUSE_FOR);
        bytes32 idC = _openCurrency("NGN3");
        assertGt(ssAMMHook(address(meta.currency(idC).ssammKey.hooks)).shares(issuer), 0, "the Issuer holds the seed");
    }

    /// @dev `createCurrency` under a global pause either seeds the currency or stops at the core's own registration
    /// gate. It never stops at a deposit refusal: the seed's deposit raises no `ssAMM__ProtocolPaused`.
    function test_createCurrency_underAGlobalPauseNeverStopsAtTheDeposit() public {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        ViFiFactory.CurrencyParams memory p = _params("NGN3", address(_deployHookFor(SSAMM_A)));
        VifiKeeper.IssuerPermit memory permit = _seedPermit(keeper, p, type(uint256).max, type(uint256).max);

        meta.pause(true, bytes32(0), PAUSE_FOR);
        try keeper.createCurrency(p, permit) returns (bytes32 idC) {
            assertGt(hookOf(idC).shares(issuer), 0, "the seed went in under the pause");
        } catch (bytes memory reason) {
            assertEq(bytes4(reason), MetaVifi.ProtocolPaused.selector, "it stopped at the core's registration gate");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The theta clock                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The pause still tolls the cure window, as it did when the ssAMM stayed open: five paused days of seven are
    /// not counted, so a currency in breach is still open after the window plus a second. The same breach without the
    /// pause closes.
    function test_theta_pauseStillTollsTheCureWindow() public {
        _thinTheBook(idA, THETA_MIN / 2);
        (DataTypes.ThetaOutcome first,) = keeper.enforceTermination(idA);
        assertEq(uint256(first), uint256(DataTypes.ThetaOutcome.Checkpointed), "the first call starts the clock");

        uint256 start = block.timestamp;
        uint256 snap = vm.snapshotState();
        meta.pause(false, idA, 5 days);
        vm.warp(start + GRACE_WINDOW + 1);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(idA);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "two days of cure are still owed");
        assertFalse(meta.currency(idA).terminated, "so the venue is still open");

        vm.revertToState(snap);
        vm.warp(start + GRACE_WINDOW + 1);
        keeper.enforceTermination(idA);
        assertTrue(meta.currency(idA).terminated, "control: with no pause the window has run");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Gas                              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Logs the gas of one ssAMM swap through the pool and of one deposit through the keeper, so the cost of the
    /// pause read is the difference between two runs of this test.
    function test_swapAndAddLiquidity_gas() public {
        _fundTrader(SWAP_FIAT_IN);
        vm.prank(trader);
        swapper.fiatToVfiat(idA, SWAP_FIAT_IN, trader);
        Vm.Gas memory swapGas = vm.lastCallGas();
        console.log("ssAMM swap, call gas", swapGas.gasTotalUsed);

        uint256 vfiat = IERC20(address(meta.currency(idA).ft)).balanceOf(trader);
        _deposit(idA, vfiat);
        Vm.Gas memory depositGas = vm.lastCallGas();
        console.log("ssAMM deposit, call gas", depositGas.gasTotalUsed);
    }

    /// @dev Logs the gas of each of the four Guarantor doors through the keeper, so the cost of the keeper's pause read
    /// is the difference between two runs of this test.
    function test_doors_gas() public {
        _prepare(Door.Request, idA);
        _doorCall(Door.Request, idA);
        console.log("requestRemoveLiquidity, call gas", vm.lastCallGas().gasTotalUsed);

        vm.warp(hookA.unlockAt(issuer));
        _doorCall(Door.Remove, idA);
        console.log("removeLiquidity, call gas", vm.lastCallGas().gasTotalUsed);

        _doorCall(Door.Sweep, idA);
        console.log("sweepssAMM, call gas", vm.lastCallGas().gasTotalUsed);

        _prepare(Door.ClaimBook, idB);
        _doorCall(Door.ClaimBook, idB);
        console.log("claimBook, call gas", vm.lastCallGas().gasTotalUsed);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _openCurrency(string memory currencyName) internal returns (bytes32 id) {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        id = _admit(_params(currencyName, address(_deployHookFor(SSAMM_A))));
        meta.pushToHub(id, GENESIS_HUB);
    }

    function _params(string memory currencyName, address hook) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: currencyName,
            rwaFiat: Addresses.CNGN,
            rateSource: _gateFor(currencyName),
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: hook,
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
    }

    function hookOf(bytes32 id) internal view returns (ssAMMHook) {
        return ssAMMHook(address(meta.currency(id).ssammKey.hooks));
    }

    /// @dev Puts `id` in the state where `door` would pay, before any pause: a matured request for `Remove`, a closed
    /// currency for `ClaimBook`, the share count for `Request`. A `Sweep` needs nothing.
    function _prepare(Door door, bytes32 id) internal {
        if (door == Door.Request) {
            requestShares = hookOf(id).shares(issuer) / 10;
        } else if (door == Door.Remove) {
            uint256 held = hookOf(id).shares(issuer);
            vm.prank(issuer);
            vm.warp(keeper.requestRemoveLiquidity(id, held / 2));
        } else if (door == Door.ClaimBook) {
            meta.cosignTermination(id);
            keeper.declareTermination(id);
        }
    }

    /// @dev Calls `door` as the account it is made for. It makes no other external call, so a `vm.expectRevert` set
    /// just before it lands on the door.
    function _doorCall(Door door, bytes32 id) internal {
        if (door == Door.Request) {
            vm.prank(issuer);
            keeper.requestRemoveLiquidity(id, requestShares);
        } else if (door == Door.Remove) {
            vm.prank(issuer);
            keeper.removeLiquidity(id, 0, 0);
        } else if (door == Door.ClaimBook) {
            vm.prank(issuer);
            keeper.claimBook(id);
        } else {
            keeper.sweepssAMM(id);
        }
    }

    function _expectDoorRefused(Door door, bytes32 id, bytes memory inner) internal {
        vm.expectRevert(inner);
        _doorCall(door, id);
    }

    /// @dev Everything a door could move for `id`: the book, the pool and the Issuer's position and balances.
    function _stateOf(bytes32 id) internal view returns (bytes32) {
        ssAMMHook hook = hookOf(id);
        (uint256 r0, uint256 r1) = hook.reserves();
        return keccak256(
            abi.encode(
                meta.currency(id),
                r0,
                r1,
                hook.totalShares(),
                hook.totalPending(),
                hook.shares(issuer),
                hook.pendingShares(issuer),
                hook.unlockAt(issuer),
                IERC20(address(meta.currency(id).ft)).balanceOf(issuer),
                IERC20(Addresses.CNGN).balanceOf(issuer)
            )
        );
    }

    /// @dev The whole life of one door under one scope: refused with the scope's error and no state change, refused one
    /// second before the deadline, open at the deadline with no call in between, and open at once after `pause(..., 0)`.
    function _checkDoor(Door door, bool isGlobal) internal {
        _prepare(door, idA);
        bytes32 scope = isGlobal ? bytes32(0) : idA;
        meta.pause(isGlobal, scope, PAUSE_FOR);
        uint256 until = block.timestamp + PAUSE_FOR;
        bytes memory refused = isGlobal ? _protocolPaused(until) : _currencyPaused(idA, until);

        bytes32 before = _stateOf(idA);
        _expectDoorRefused(door, idA, refused);
        assertEq(_stateOf(idA), before, "a refused call changes no state");

        vm.warp(until - 1);
        _expectDoorRefused(door, idA, refused);

        uint256 snap = vm.snapshotState();
        vm.warp(until);
        _doorCall(door, idA);
        vm.revertToState(snap);

        vm.warp(until - 1);
        meta.pause(isGlobal, scope, 0);
        _doorCall(door, idA);
    }

    /// @dev Gives the trader `fiat` rwaFiat and approves the swapper and the keeper for it.
    function _fundTrader(uint256 fiat) internal {
        deal(Addresses.CNGN, trader, fiat);
        vm.startPrank(trader);
        IERC20(Addresses.CNGN).approve(address(swapper), fiat);
        IERC20(Addresses.CNGN).approve(address(keeper), fiat);
        vm.stopPrank();
    }

    /// @dev Sells `SWAP_FIAT_IN` rwaFiat to `id`'s pool and returns the vFiat the trader receives.
    function _swap(bytes32 id) internal returns (uint256 vfiatOut) {
        _fundTrader(SWAP_FIAT_IN);
        vm.prank(trader);
        vfiatOut = swapper.fiatToVfiat(id, SWAP_FIAT_IN, trader);
    }

    /// @dev Deposits `vfiat` and its parity amount of rwaFiat into `id`'s pool as the trader; returns the shares.
    function _deposit(bytes32 id, uint256 vfiat) internal returns (uint256 shares) {
        uint256 fiat = vfiat / FIAT_SCALE;
        deal(Addresses.CNGN, trader, fiat);
        IERC20 vfiatToken = IERC20(address(meta.currency(id).ft));
        vm.startPrank(trader);
        vfiatToken.approve(address(keeper), vfiat);
        IERC20(Addresses.CNGN).approve(address(keeper), fiat);
        shares = keeper.addLiquidity(id, vfiat, fiat, 0);
        vm.stopPrank();
    }

    function _expectSwapRefused(bytes32 id, bytes memory inner) internal {
        _fundTrader(SWAP_FIAT_IN);
        // Built before the prank: reading the hook off the core is a call, and would use the prank up.
        bytes memory refused = _viaSsamm(id, inner);
        vm.prank(trader);
        vm.expectRevert(refused);
        swapper.fiatToVfiat(id, SWAP_FIAT_IN, trader);
    }

    /// @dev The keeper refuses a deposit before any leg moves, so the revert comes out of the keeper unchanged.
    function _expectDepositRefused(bytes32 id, uint256 vfiat, bytes memory inner) internal {
        uint256 fiat = vfiat / FIAT_SCALE;
        deal(Addresses.CNGN, trader, fiat);
        IERC20 vfiatToken = IERC20(address(meta.currency(id).ft));
        vm.startPrank(trader);
        vfiatToken.approve(address(keeper), vfiat);
        IERC20(Addresses.CNGN).approve(address(keeper), fiat);
        vm.expectRevert(inner);
        keeper.addLiquidity(id, vfiat, fiat, 0);
        vm.stopPrank();
    }

    function _protocolPaused(uint256 until) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(PROTOCOL_PAUSED, until);
    }

    function _currencyPaused(bytes32 id, uint256 until) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(CURRENCY_PAUSED, id, until);
    }

    /// @dev A hook refusal as a swap surfaces it: v4 re-throws the hook's revert inside `WrappedError`.
    function _viaSsamm(bytes32 id, bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(meta.currency(id).ssammKey.hooks),
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /// @dev Thins the book to `thetaWad` by mocking the hook's reserve read, so the core measures a breach.
    function _thinTheBook(bytes32 id, uint256 thetaWad) internal {
        ssAMMHook hook = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 standing = meta.theta(id);
        vm.mockCall(
            address(hook),
            abi.encodeWithSelector(ssAMMHook.reserves.selector),
            abi.encode(Math.mulDiv(r0, thetaWad, standing), Math.mulDiv(r1, thetaWad, standing))
        );
    }
}
