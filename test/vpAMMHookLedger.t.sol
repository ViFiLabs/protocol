// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IHookEvents} from "@uniswap-hooks/src/interfaces/IHookEvents.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {vpAMMHook, VPAMM_DUST} from "src/hooks/vpAMMHook.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {Errors} from "src/utils/Errors.sol";
import {MisbehavingCore} from "test/utils/MisbehavingCore.sol";
import {V4ReferenceDeployer} from "test/utils/V4ReferenceDeployer.sol";

/// @notice A token anyone can mint, for the hook's two legs
contract LedgerToken is ERC20 {
    constructor() ERC20("Ledger", "LDG") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @notice The vpAMM hook's reserve ledger, fork free: a hook built with MisbehavingCore as its core, on a
/// local PoolManager. Covers deposit, withdraw, swap and the two views: the ratio test, the both-or-neither
/// rule, the claims check, the key check, the core-only door, the stored price for an empty or dust pool, and
/// the exact amounts and key order of a swap
contract vpAMMHookLedgerTest is V4ReferenceDeployer {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant X = 1_000e18;
    uint256 internal constant Y = 1_500e18;

    /// @dev sqrt(1) * 2^96, the opening price of the pool: the hook never reads it
    uint160 internal constant SQRT_PRICE_1_1 = 79228162514264337593543950336;

    IPoolManager internal manager;
    MisbehavingCore internal core;
    vpAMMHook internal hook;
    LedgerToken internal token0;
    LedgerToken internal token1;
    PoolKey internal key;
    PoolId internal id;

    function setUp() public {
        manager = IPoolManager(_deployReferenceManager());
        core = new MisbehavingCore(manager);
        // A hook address must carry the hook's permission bits, so the hook is built at one that does.
        address hookAddr = address(uint160(Deploy.VPAMM_HOOK_FLAGS) | (uint160(0x4444) << 144));
        deployCodeTo("src/hooks/vpAMMHook.sol:vpAMMHook", abi.encode(manager, address(core)), hookAddr);
        hook = vpAMMHook(hookAddr);

        LedgerToken a = new LedgerToken();
        LedgerToken b = new LedgerToken();
        (token0, token1) = address(a) < address(b) ? (a, b) : (b, a);
        key = PoolKey({
            currency0: V4Currency.wrap(address(token0)),
            currency1: V4Currency.wrap(address(token1)),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(hookAddr)
        });
        id = key.toId();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What the core does: pays both legs, mints them to the hook as claims, and deposits them
    function _deposit(uint256 a0, uint256 a1) internal {
        _runDeposit(a0, a1, a0, a1);
    }

    /// @dev A deposit whose claims differ from its amounts
    function _runDeposit(uint256 claim0, uint256 claim1, uint256 a0, uint256 a1) internal {
        token0.mint(address(core), claim0);
        token1.mint(address(core), claim1);
        core.run(address(hook), key, claim0, claim1, abi.encodeCall(IvpAMMHook.deposit, (key, a0, a1)));
    }

    function _withdraw(uint256 a0, uint256 a1) internal {
        core.run(address(hook), key, 0, 0, abi.encodeCall(IvpAMMHook.withdraw, (key, a0, a1)));
    }

    function _claims(LedgerToken token) internal view returns (uint256) {
        return manager.balanceOf(address(hook), uint256(uint160(address(token))));
    }

    function _assertReserves(uint256 r0, uint256 r1, string memory what) internal view {
        (uint256 x, uint256 y) = hook.reserves(id);
        assertEq(x, r0, string.concat(what, ": currency0 reserve"));
        assertEq(y, r1, string.concat(what, ": currency1 reserve"));
    }

    function _assertPrice(uint256 p0, uint256 p1, string memory what) internal view {
        (uint256 x, uint256 y) = hook.priceReserves(id);
        assertEq(x, p0, string.concat(what, ": currency0 price reserve"));
        assertEq(y, p1, string.concat(what, ": currency1 price reserve"));
    }

    function _assertClaimsEqualTheLedger() internal view {
        (uint256 r0, uint256 r1) = hook.reserves(id);
        assertEq(_claims(token0), r0, "claims on currency0 equal the ledger");
        assertEq(_claims(token1), r1, "claims on currency1 equal the ledger");
    }

    /// @dev Opens the pool in the PoolManager as the core's factory does, so the core can swap it
    function _openPool() internal {
        core.initialize(key, SQRT_PRICE_1_1);
    }

    /// @dev The core swaps the pool and returns what each of its token balances moved by, in key order. It is
    /// funded far beyond any input, so a failure is the pool's
    function _swap(bool zeroForOne, int256 amountSpecified) internal returns (int256 delta0, int256 delta1) {
        token0.mint(address(core), 1e31);
        token1.mint(address(core), 1e31);
        uint256 held0 = token0.balanceOf(address(core));
        uint256 held1 = token1.balanceOf(address(core));
        core.run(address(core), key, 0, 0, abi.encodeCall(MisbehavingCore.swap, (key, zeroForOne, amountSpecified)));
        delta0 = int256(token0.balanceOf(address(core))) - int256(held0);
        delta1 = int256(token1.balanceOf(address(core))) - int256(held1);
    }

    /// @dev v4 re-throws a reverting hook inside WrappedError
    function _wrapped(bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(hook),
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Deposit and view                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_hook_namesItsCore() public view {
        assertEq(hook.metaVifi(), address(core), "the core the hook admits");
    }

    function test_views_areZeroForAPoolNeverSeeded() public view {
        _assertReserves(0, 0, "unseeded");
        _assertPrice(0, 0, "unseeded");
    }

    /// @notice The first deposit seeds the ledger at any price and emits the deposit with negative amounts
    function test_deposit_seedsAPoolNeverSeeded() public {
        token0.mint(address(core), X);
        token1.mint(address(core), Y);
        vm.expectEmit(true, true, false, true, address(hook));
        emit IHookEvents.HookModifyLiquidity(PoolId.unwrap(id), address(core), -int128(int256(X)), -int128(int256(Y)));
        core.run(address(hook), key, X, Y, abi.encodeCall(IvpAMMHook.deposit, (key, X, Y)));
        _assertReserves(X, Y, "seeded");
        _assertPrice(X, Y, "seeded");
        assertEq(_claims(token0), X, "claims on currency0");
        assertEq(_claims(token1), Y, "claims on currency1");
    }

    /// @notice A pair on the price lands; the ledger adds up
    function test_deposit_acceptsAPairOnThePrice() public {
        _deposit(X, Y);
        _deposit(10e18, 15e18);
        _assertReserves(X + 10e18, Y + 15e18, "after a second deposit");
        assertEq(_claims(token0), X + 10e18, "claims follow");
        assertEq(_claims(token1), Y + 15e18, "claims follow");
    }

    /// @notice A pair one unit either side of the price in the cheaper token is the widest accepted
    function test_deposit_acceptsTheEdgeOfTheRatioTest() public {
        _deposit(X, Y);
        // |a0 * Y - a1 * X| must be below max(X, Y) = Y: one wei of currency1 over the exact pair is X apart.
        _deposit(10e18, 15e18 + 1);
        _assertReserves(X + 10e18, Y + 15e18 + 1, "one wei over");
    }

    /// @notice A pair off the price reverts with the skew and the room
    function test_deposit_revertsOffThePrice() public {
        _deposit(X, Y);
        token0.mint(address(core), 10e18);
        token1.mint(address(core), 16e18);
        // |10e18 * 1500e18 - 16e18 * 1000e18| = 1e39, against a room of 1500e18.
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__SliceOffPrice.selector, 1e39, Y));
        core.run(address(hook), key, 10e18, 16e18, abi.encodeCall(IvpAMMHook.deposit, (key, 10e18, 16e18)));
    }

    /// @notice A pair that is on the price in a skewed way, one leg only, reverts
    function test_deposit_revertsOnOneLegOnly() public {
        _deposit(X, Y);
        token0.mint(address(core), 1e18);
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__SliceOffPrice.selector, 1e18 * Y, Y));
        core.run(address(hook), key, 1e18, 0, abi.encodeCall(IvpAMMHook.deposit, (key, 1e18, 0)));
    }

    /// @notice An empty deposit changes nothing
    function test_deposit_ofNothingChangesNothing() public {
        _deposit(X, Y);
        _deposit(0, 0);
        _assertReserves(X, Y, "after an empty deposit");
    }

    /// @notice A first deposit with one leg only would leave one reserve at zero
    function test_deposit_revertsWhenItLeavesOneLegEmpty() public {
        token0.mint(address(core), X);
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__ReservesUnbalanced.selector, X, 0));
        core.run(address(hook), key, X, 0, abi.encodeCall(IvpAMMHook.deposit, (key, X, 0)));
    }

    /// @notice A deposit whose claims are short of the ledger reverts with the claims and the reserve
    function test_deposit_revertsWhenTheClaimsAreShort() public {
        token0.mint(address(core), X);
        token1.mint(address(core), Y - 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__ClaimsShort.selector, Y - 1, Y));
        core.run(address(hook), key, X, Y - 1, abi.encodeCall(IvpAMMHook.deposit, (key, X, Y)));
    }

    /// @notice A deposit above uint128 reverts before anything moves
    function test_deposit_revertsAboveUint128() public {
        vm.expectRevert(abi.encodeWithSignature("SafeCastOverflow()"));
        core.run(
            address(hook),
            key,
            0,
            0,
            abi.encodeCall(IvpAMMHook.deposit, (key, uint256(type(uint128).max) + 1, uint256(type(uint128).max) + 1))
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:*/
    /*                        Withdraw                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A withdrawal pays the core the tokens, burns the hook's claims and emits positive amounts
    function test_withdraw_paysTheCoreAndBurnsTheClaims() public {
        _deposit(X, Y);
        uint256 held0 = token0.balanceOf(address(core));
        uint256 held1 = token1.balanceOf(address(core));
        vm.expectEmit(true, true, false, true, address(hook));
        emit IHookEvents.HookModifyLiquidity(
            PoolId.unwrap(id), address(core), int128(int256(100e18)), int128(int256(150e18))
        );
        _withdraw(100e18, 150e18);
        _assertReserves(X - 100e18, Y - 150e18, "after the withdrawal");
        assertEq(token0.balanceOf(address(core)) - held0, 100e18, "the core received currency0");
        assertEq(token1.balanceOf(address(core)) - held1, 150e18, "the core received currency1");
        assertEq(_claims(token0), X - 100e18, "claims burned");
        assertEq(_claims(token1), Y - 150e18, "claims burned");
    }

    /// @notice A withdrawal off the live ratio reverts
    function test_withdraw_revertsOffTheLiveRatio() public {
        _deposit(X, Y);
        // |100e18 * 1500e18 - 151e18 * 1000e18| = 1e39 against a room of 1500e18.
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__SliceOffPrice.selector, 1e39, Y));
        _withdraw(100e18, 151e18);
    }

    /// @notice A withdrawal above the ledger underflows
    function test_withdraw_revertsAboveTheLedger() public {
        _deposit(X, Y);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x11));
        _withdraw(X + 10e18, Y + 15e18);
    }

    /// @notice A withdrawal from a pool never seeded underflows rather than paying anything
    function test_withdraw_revertsOnAPoolNeverSeeded() public {
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x11));
        _withdraw(1, 1);
    }

    /// @notice A withdrawal that takes one reserve whole and not the other reverts
    function test_withdraw_revertsWhenItLeavesOneLegEmpty() public {
        _deposit(2, 10);
        // (2, 6) passes the ratio test against (2, 10): |2 * 10 - 6 * 2| = 8 < 10.
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__ReservesUnbalanced.selector, 0, 4));
        _withdraw(2, 6);
    }

    /// @notice A withdrawal of everything empties the pool exactly
    function test_withdraw_ofEverythingEmptiesThePool() public {
        _deposit(X, Y);
        _withdraw(X, Y);
        _assertReserves(0, 0, "emptied");
        assertEq(_claims(token0), 0, "no claims left");
        assertEq(_claims(token1), 0, "no claims left");
    }

    /// @notice A withdrawal of nothing from an empty pool is allowed and changes nothing
    function test_withdraw_ofNothingFromAnEmptyPool() public {
        _withdraw(0, 0);
        _assertReserves(0, 0, "still empty");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Doors and the key                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Anyone but the core is refused at both doors
    function test_doors_refuseEveryoneButTheCore() public {
        bytes memory err = abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMLiquidity.selector, address(this));
        vm.expectRevert(err);
        hook.deposit(key, 1, 1);
        vm.expectRevert(err);
        hook.withdraw(key, 1, 1);
    }

    /// @notice A key that names another hook is refused at both doors, even from the core
    function test_doors_refuseAKeyNamingAnotherHook() public {
        PoolKey memory other = key;
        other.hooks = IHooks(address(0xBEEF));
        bytes memory err = abi.encodeWithSelector(Errors.vpAMM__KeyNotThisHook.selector);
        vm.expectRevert(err);
        core.run(address(hook), other, 0, 0, abi.encodeCall(IvpAMMHook.deposit, (other, 1, 1)));
        vm.expectRevert(err);
        core.run(address(hook), other, 0, 0, abi.encodeCall(IvpAMMHook.withdraw, (other, 1, 1)));
    }

    /// @notice A second pool on the same hook has a ledger of its own
    function test_pools_haveSeparateLedgers() public {
        _deposit(X, Y);
        PoolKey memory second = key;
        second.fee = 100;
        PoolId secondId = second.toId();
        token0.mint(address(core), 7e18);
        token1.mint(address(core), 3e18);
        core.run(address(hook), second, 7e18, 3e18, abi.encodeCall(IvpAMMHook.deposit, (second, 7e18, 3e18)));
        (uint256 r0, uint256 r1) = hook.reserves(secondId);
        assertEq(r0, 7e18, "second pool currency0");
        assertEq(r1, 3e18, "second pool currency1");
        _assertReserves(X, Y, "first pool untouched");
    }

    /// @notice Claims sent to the hook beyond its ledger move nothing, and a full withdrawal leaves them
    function test_claimsAboveTheLedger_areIgnoredAndStayStranded() public {
        _deposit(X, Y);
        token0.mint(address(core), 5e18);
        token1.mint(address(core), 5e18);
        // Mints 5e18 of each claim to the hook outside any deposit, as a donor would.
        core.run(address(hook), key, 5e18, 5e18, abi.encodeCall(IvpAMMHook.deposit, (key, 0, 0)));
        _assertReserves(X, Y, "the ledger ignores the extra claims");
        _assertPrice(X, Y, "and so does the price");
        _withdraw(X, Y);
        assertEq(_claims(token0), 5e18, "the extra claims stay with the hook");
        assertEq(_claims(token1), 5e18, "the extra claims stay with the hook");
        _assertReserves(0, 0, "emptied");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Stored price: empty and dust               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice An emptied pool keeps its price, and a refill is checked against it
    function test_storedPrice_holdsAnEmptiedPoolsPrice() public {
        _deposit(X, Y);
        _withdraw(X, Y);
        _assertReserves(0, 0, "emptied");
        _assertPrice(X, Y, "an emptied pool prices at the pair it held");

        // A refill off the stored price reverts, on it lands and clears the stored pair.
        token0.mint(address(core), 2e18);
        token1.mint(address(core), 4e18);
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__SliceOffPrice.selector, 4e18 * X - 2e18 * Y, Y));
        core.run(address(hook), key, 2e18, 4e18, abi.encodeCall(IvpAMMHook.deposit, (key, 2e18, 4e18)));
        _deposit(2e18, 3e18);
        _assertReserves(2e18, 3e18, "refilled");
        _assertPrice(2e18, 3e18, "a refilled pool prices at its live reserves");
    }

    /// @notice A withdrawal that leaves a leg under the dust size stores the price it started at
    function test_storedPrice_holdsADustPoolsPrice() public {
        _deposit(X, Y);
        // 1500e18 * (1000e18 - 5) / 1000e18 floors to 1500e18 - 8, so the pool is left with (5, 8): 1.6 per
        // unit, against a price of 1.5.
        _withdraw(X - 5, Y - 8);
        _assertReserves(5, 8, "dust");
        _assertPrice(X, Y, "a dust pool prices at the pair it held");

        // A second withdrawal does not overwrite the stored pair.
        _withdraw(3, 4);
        _assertReserves(2, 4, "less dust");
        _assertPrice(X, Y, "the first stored pair stays");
    }

    /// @notice A deposit that lifts only one leg over the dust size leaves the stored pair, one that lifts
    /// both clears it
    function test_storedPrice_clearsWhenBothLegsPassTheDustSize() public {
        _deposit(X, Y);
        _withdraw(X - 5, Y - 8);
        // On the stored price, 1.5 per unit. Currency1 clears the dust size but currency0 does not.
        _deposit(7e11, 1.05e12);
        _assertPrice(X, Y, "still stored: currency0 is under the dust size");
        _deposit(4e11, 6e11);
        (uint256 r0, uint256 r1) = hook.reserves(id);
        assertGe(r0, VPAMM_DUST, "both legs are over the dust size");
        assertGe(r1, VPAMM_DUST, "both legs are over the dust size");
        _assertPrice(r0, r1, "the stored pair is gone");
    }

    /// @notice A pool left at exactly the dust size is not dust
    function test_storedPrice_isNotSetAtExactlyTheDustSize() public {
        _deposit(X, Y);
        // Leaves (1e12, 1.5e12): both legs at the dust size.
        _withdraw(X - VPAMM_DUST, Y - 1.5e12);
        _assertReserves(VPAMM_DUST, 1.5e12, "at the dust size");
        _assertPrice(VPAMM_DUST, 1.5e12, "live reserves price it");
    }

    /// @notice A withdrawal that leaves only currency0 under the dust size stores the price it started at
    function test_storedPrice_holdsWhenOnlyCurrency0IsDust() public {
        _deposit(1_000e18, 1.5e24);
        // Leaves (5e11, 7.5e14), on the ratio: currency0 is under the dust size and currency1 is not.
        _withdraw(1_000e18 - 5e11, 1.5e24 - 7.5e14);
        _assertReserves(5e11, 7.5e14, "one leg is dust");
        _assertPrice(1_000e18, 1.5e24, "the pair it came from prices the pool");
    }

    /// @notice The mirror: only currency1 under the dust size
    function test_storedPrice_holdsWhenOnlyCurrency1IsDust() public {
        _deposit(1.5e24, 1_000e18);
        _withdraw(1.5e24 - 7.5e14, 1_000e18 - 5e11);
        _assertReserves(7.5e14, 5e11, "one leg is dust");
        _assertPrice(1.5e24, 1_000e18, "the pair it came from prices the pool");
    }

    /// @notice A withdrawal that leaves one leg under the dust size and the other above stores the price, for
    /// either leg and any size of dust
    function test_fuzz_storedPrice_holdsWhenOneLegIsDust(uint256 dust, bool currency0IsDust) public {
        // The other leg is 1,500 times the dust leg, so it must clear the dust size.
        dust = bound(dust, 7e8, VPAMM_DUST - 1);
        (uint256 big, uint256 small) = (1_000e18, 1.5e24);
        if (currency0IsDust) {
            _deposit(big, small);
            _withdraw(big - dust, small - 1_500 * dust);
            _assertReserves(dust, 1_500 * dust, "one leg is dust");
            _assertPrice(big, small, "the pair it came from prices the pool");
        } else {
            _deposit(small, big);
            _withdraw(small - 1_500 * dust, big - dust);
            _assertReserves(1_500 * dust, dust, "one leg is dust");
            _assertPrice(small, big, "the pair it came from prices the pool");
        }
    }

    /// @notice A swap leaves the stored pair alone, and a withdrawal is checked against the live reserves, so
    /// the core can still pull everything from a dust pool whose live ratio has moved off the stored price
    function test_storedPrice_aSwapKeepsItAndAFullWithdrawalStillEmptiesThePool() public {
        _openPool();
        _deposit(1_000e18, 1.5e24);
        // Leaves (9e11, 1.35e15): currency0 is dust, so the opening pair is stored.
        _withdraw(1_000e18 - 9e11, 1.5e24 - 1.35e15);
        _assertPrice(1_000e18, 1.5e24, "stored");

        // Selling 2e11 of currency0 lifts both legs to the dust size and moves the live ratio far off the price.
        _swap(true, -2e11);
        (uint256 r0, uint256 r1) = hook.reserves(id);
        assertGe(r0, VPAMM_DUST, "currency0 is back over the dust size");
        assertGe(r1, VPAMM_DUST, "so is currency1");
        _assertPrice(1_000e18, 1.5e24, "a swap does not clear the stored pair");

        // A check against the stored pair would refuse this: the live ratio is far from it.
        _withdraw(r0, r1);
        _assertReserves(0, 0, "emptied");
        assertEq(_claims(token0), 0, "no claims left on currency0");
        assertEq(_claims(token1), 0, "no claims left on currency1");
        _assertPrice(1_000e18, 1.5e24, "an emptied pool still prices at the stored pair");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Swap                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Exact-in of currency0: the core pays 100 and receives the floored curve output
    function test_swap_exactInOfCurrency0() public {
        _openPool();
        _deposit(X, Y);
        (int256 d0, int256 d1) = _swap(true, -100e18);
        assertEq(d0, -100e18, "the core paid the whole specified amount");
        assertEq(d1, 136363636363636363636, "and received the curve output, rounded down");
        _assertReserves(X + 100e18, Y - 136363636363636363636, "the ledger moved by the same amounts");
        _assertClaimsEqualTheLedger();
    }

    /// @notice Exact-in of currency1
    function test_swap_exactInOfCurrency1() public {
        _openPool();
        _deposit(X, Y);
        (int256 d0, int256 d1) = _swap(false, -150e18);
        assertEq(d1, -150e18, "the core paid the whole specified amount");
        assertEq(d0, 90909090909090909090, "and received the curve output, rounded down");
        _assertReserves(X - 90909090909090909090, Y + 150e18, "the ledger moved by the same amounts, in key order");
        _assertClaimsEqualTheLedger();
    }

    /// @notice Exact-out of currency1: the core receives the whole specified amount and pays the rounded up input
    function test_swap_exactOutOfCurrency1() public {
        _openPool();
        _deposit(X, Y);
        (int256 d0, int256 d1) = _swap(true, 100e18);
        assertEq(d1, 100e18, "the core received the whole specified amount");
        assertEq(d0, -71428571428571428572, "and paid the curve input, rounded up");
        _assertReserves(X + 71428571428571428572, Y - 100e18, "the ledger moved by the same amounts");
        _assertClaimsEqualTheLedger();
    }

    /// @notice Exact-out of currency0
    function test_swap_exactOutOfCurrency0() public {
        _openPool();
        _deposit(X, Y);
        (int256 d0, int256 d1) = _swap(false, 100e18);
        assertEq(d0, 100e18, "the core received the whole specified amount");
        assertEq(d1, -166666666666666666667, "and paid the curve input, rounded up");
        _assertReserves(X - 100e18, Y + 166666666666666666667, "the ledger moved by the same amounts, in key order");
        _assertClaimsEqualTheLedger();
    }

    /// @notice A swap emits HookSwap with the input leg positive and the output leg negative, in key order
    function test_swap_emitsHookSwap() public {
        _openPool();
        _deposit(X, Y);
        token0.mint(address(core), 100e18);
        vm.expectEmit(true, true, false, true, address(hook));
        emit IHookEvents.HookSwap(PoolId.unwrap(id), address(core), 100e18, -136363636363636363636, 0, 0);
        core.run(address(core), key, 0, 0, abi.encodeCall(MisbehavingCore.swap, (key, true, -100e18)));
    }

    /// @notice A swap that would take a whole reserve, or any of an empty pool, reverts with the reserves error
    function test_swap_refusesTheWholeReserveAndAnEmptyPool() public {
        _openPool();
        token0.mint(address(core), 1e30);
        token1.mint(address(core), 1e30);
        bytes memory inner = abi.encodeWithSelector(Errors.vpAMM__InsufficientReserves.selector);
        // An empty pool: exact-in has no output reserve to price on.
        vm.expectRevert(_wrapped(inner));
        core.run(address(core), key, 0, 0, abi.encodeCall(MisbehavingCore.swap, (key, true, -1e18)));

        _deposit(X, Y);
        vm.expectRevert(_wrapped(inner));
        core.run(address(core), key, 0, 0, abi.encodeCall(MisbehavingCore.swap, (key, true, int256(Y))));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Fuzz                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Every slice the maths produces is accepted by the hook, and the ledger and the claims stay equal
    function test_fuzz_slicesFromTheMathsAreAccepted(uint256 x, uint256 y, uint256 seed) public {
        x = bound(x, 1e18, 1e30);
        y = bound(y, 1e18, 1e30);
        _deposit(x, y);
        uint256 ledger0 = x;
        uint256 ledger1 = y;
        for (uint256 i = 0; i < 8; i++) {
            uint256 rnd = uint256(keccak256(abi.encode(seed, i)));
            if (rnd & 1 == 0) {
                (uint256 r, uint256 f) = vpAMMMath.depositSlice(
                    ledger0, ledger1, (rnd >> 8) % (2 * ledger0 + 1), (rnd >> 136) % (2 * ledger1 + 1)
                );
                _deposit(r, f);
                ledger0 += r;
                ledger1 += f;
            } else {
                (uint256 r, uint256 f) = vpAMMMath.withdrawSlice(ledger0, ledger1, (rnd >> 8) % (ledger0 / 2 + 1));
                _withdraw(r, f);
                ledger0 -= r;
                ledger1 -= f;
            }
            _assertReserves(ledger0, ledger1, "the ledger follows the slices");
            assertEq(_claims(token0), ledger0, "claims equal the ledger");
            assertEq(_claims(token1), ledger1, "claims equal the ledger");
        }
    }

    /// @notice All four swap modes pay exactly what the maths prices on the ledger before the swap, move the
    /// ledger by those amounts in key order, never lower the product of the reserves, and keep the claims equal
    /// to the ledger
    function test_fuzz_swap_fourModes(uint256 x, uint256 y, uint256 amount, bool zeroForOne, bool exactIn) public {
        x = bound(x, 1e18, 1e30);
        y = bound(y, 1e18, 1e30);
        _openPool();
        _deposit(x, y);
        uint256 paid;
        uint256 received;
        // The scopes below keep the coverage build, which compiles without via_ir, within the stack.
        {
            (uint256 reserveIn, uint256 reserveOut) = zeroForOne ? (x, y) : (y, x);
            if (exactIn) {
                amount = bound(amount, 1, 2 * reserveIn);
                paid = amount;
                received = vpAMMMath.amountOut(reserveIn, reserveOut, amount);
            } else {
                amount = bound(amount, 1, reserveOut * 9 / 10);
                received = amount;
                paid = vpAMMMath.amountIn(reserveIn, reserveOut, amount);
            }
        }
        {
            (int256 d0, int256 d1) = _swap(zeroForOne, exactIn ? -int256(amount) : int256(amount));
            (int256 deltaIn, int256 deltaOut) = zeroForOne ? (d0, d1) : (d1, d0);
            assertEq(deltaIn, -int256(paid), "the core paid exactly the maths' input");
            assertEq(deltaOut, int256(received), "and received exactly the maths' output");
        }

        (uint256 n0, uint256 n1) = hook.reserves(id);
        (uint256 expect0, uint256 expect1) = zeroForOne ? (x + paid, y - received) : (x - received, y + paid);
        assertEq(n0, expect0, "currency0 reserve moved by its leg");
        assertEq(n1, expect1, "currency1 reserve moved by its leg");
        assertGe(n0 * n1, x * y, "the product of the reserves never falls");
        _assertClaimsEqualTheLedger();
    }

    /// @notice A deposit lands exactly when its cross-product gap is under the larger reserve, and reverts with
    /// the gap and the room otherwise
    function test_fuzz_depositRatioBoundary(uint256 x, uint256 y, uint256 a0, uint256 extra) public {
        x = bound(x, 1e12, 1e24);
        y = bound(y, 1e12, 1e24);
        a0 = bound(a0, 1, 1e24);
        extra = bound(extra, 0, 3);
        _deposit(x, y);
        // The least currency1 that carries the price's share, plus extra units: a gap of a1 * x - a0 * y.
        uint256 a1 = (a0 * y + x - 1) / x + extra;
        uint256 skew = a1 * x - a0 * y;
        uint256 room = x > y ? x : y;
        token0.mint(address(core), a0);
        token1.mint(address(core), a1);
        bytes memory call_ = abi.encodeCall(IvpAMMHook.deposit, (key, a0, a1));
        if (skew >= room) vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__SliceOffPrice.selector, skew, room));
        core.run(address(hook), key, a0, a1, call_);
    }
}
