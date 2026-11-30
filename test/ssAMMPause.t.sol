// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Vm} from "@forge-std/Vm.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {SsammOnlySwapper} from "test/StaleExit.t.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";

/// @notice The Guardian pause on the ssAMM: a swap and a new deposit are refused while the protocol or the pool's
/// currency is paused, and every Guarantor and termination door stays open.
/// @dev Two currencies stand on one core, so a currency pause can be told apart from a global one and from a sibling.
/// Swaps go through `SsammOnlySwapper`, which calls the pool and nothing in the core, so the hook's own refusal is what
/// each swap test sees. The refusals are matched as exact bytes.
contract ssAMMPauseTest is ForkFixture {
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

    /// @dev The exact bytes of the hook's refusals. Spelled out rather than read off `Errors`, so the test pins the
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
    /*                   The doors that stay open                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Under a global pause a Guarantor can ask to leave, collect once the lock has run, and the excess above the
    /// ledger can be swept. The claims after a termination are pinned in `StaleExit.t.sol`.
    function test_pause_guarantorExitDoorsStayOpen() public {
        uint256 held = hookA.shares(issuer);
        vm.prank(issuer);
        uint256 unlocksAt = keeper.requestRemoveLiquidity(idA, held / 2);
        vm.warp(unlocksAt);

        meta.pause(true, bytes32(0), PAUSE_FOR);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is paused");
        _expectSwapRefused(idA, _protocolPaused(block.timestamp + PAUSE_FOR));

        keeper.sweepssAMM(idA);

        vm.prank(issuer);
        (uint256 ftOut, uint256 fiatOut) = keeper.removeLiquidity(idA, 0, 0);
        assertGt(ftOut, 0, "removeLiquidity pays the vFiat leg inside the pause");
        assertGt(fiatOut, 0, "and the rwaFiat leg");

        uint256 again = hookA.shares(issuer) / 2;
        vm.prank(issuer);
        keeper.requestRemoveLiquidity(idA, again);
        assertGt(hookA.pendingShares(issuer), 0, "and a new request is taken");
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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _openCurrency(string memory currencyName) internal returns (bytes32 id) {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        ssAMMHook hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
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
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        meta.pushToHub(id, GENESIS_HUB);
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

    /// @dev A deposit reverts in the hook, and the core and the keeper pass the revert on unchanged.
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
