// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SignedMath} from "@openzeppelin/contracts/utils/math/SignedMath.sol";
import {BaseCustomCurve} from "@uniswap-hooks/src/base/BaseCustomCurve.sol";
import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {BalanceDelta, BalanceDeltaLibrary, toBalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, toBeforeSwapDelta} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {CurrencySettler} from "@uniswap-hooks/src/utils/CurrencySettler.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {IThetaSync} from "src/interfaces/core/IThetaSync.sol";
import {IssAMMEscrow} from "src/interfaces/IssAMMEscrow.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

// Floor on the ssAMM commitment lock, in seconds. ViFiFactory and Deploy.resolveCommitmentLock refuse a
// lock below it. File level, so the factory compares against this build's value rather than one a hook
// reports about itself.
uint256 constant SSAMM_MIN_COMMITMENT_LOCK = 1 days;

// Ceiling on the ssAMM commitment lock, in seconds. ViFiFactory and Deploy.resolveCommitmentLock refuse a
// lock above it. A lock near type(uint256).max overflows the unlock time a withdrawal request computes.
uint256 constant SSAMM_MAX_COMMITMENT_LOCK = 90 days;

// Shares locked at address(0) on the pool's first deposit, like UniswapV2's MINIMUM_LIQUIDITY. It keeps
// totalShares from returning to zero, which would let the next deposit re-initialize the pool. CoreLib
// subtracts it to count the shares Guarantors hold.
uint256 constant SSAMM_MINIMUM_LIQUIDITY = 1000;

/// @notice The ssAMM, a Uniswap v4 custom curve built on OpenZeppelin's BaseCustomCurve. The pool has no
/// tick liquidity: the hook holds both reserves in the PoolManager as ERC-6909 claims and prices swaps
/// against them
/// @dev Serves one pool: the base binds the first key and refuses any other, so each currency has its own
/// mined hook.
/// @dev The amplification is a constructor argument, but the decimal scales cannot be: the FT does not
/// exist yet when the hook is mined. They are read and frozen in _beforeInitialize instead.
/// @dev Guarantor claims are the shares ledger here; there is no LP token.
/// @dev The reserves are an internal ledger, never the hook's ERC-6909 balance. Claims are transferable,
/// so pricing off the balance would let a donation move the curve.
/// @dev Find this pool by the registered key (DataTypes.Currency.ssammKey), not by its two token
/// addresses. Anyone can initialize another v4 pool over the same pair with a different hook, and that
/// pool shares nothing with this one.
/// @dev Only the factory bound to this hook's core can initialize a pool that names it, so nobody else
/// can bind a mined hook to a key of their choosing.
/// @dev A swap is refused while the Guardian has paused the protocol or this pool's currency. The hook reads
/// the two pause deadlines from its core on every swap, so a pause ends on its own at its deadline. The
/// liquidity doors are gated by VifiKeeper, the contract users call, so the genesis deposit is not paused.
/// @dev An exit pays each leg on its own. A leg the token refuses is held as an ERC-6909 claim above the
/// reserves and recorded for its owner in the escrow ledger, so the other leg is still paid; see IssAMMEscrow.
contract ssAMMHook is BaseCustomCurve, IssAMMEscrow {
    using CurrencySettler for V4Currency;
    using SafeCast for uint256;

    error ZeroAmplification();
    /// @notice A pool naming this hook was initialized by an address other than the core's bound factory
    error NotFactory();
    error NoLiquidityToAdd();
    error InsufficientShares();
    error UnsupportedDecimals(address token, uint8 tokenDecimals);
    /// @notice bindCurrency was called a second time
    error AlreadyBound();
    /// @notice bindCurrency was called by an address other than the one that initialized this hook's pool
    error NotInitializer();
    /// @notice A function only the core may call was called by someone else. An unbound hook refuses every
    /// caller, since its core is still zero
    error NotCore();
    /// @notice The hook was asked to run a PoolManager callback; it never opens a lock of its own
    error NoUnlock();
    /// @notice removeLiquidity was called before the owner's commitment lock ran out
    /// @param unlockAt The first timestamp at which the owner's pending shares can be withdrawn
    error CommitmentLocked(uint256 unlockAt);
    error InsufficientReserves();
    error SwapAmountTooLarge();
    error SwapAmountTooSmall();
    error InvariantNotRestored();
    error InsufficientInitialLiquidity();
    error ShareRecipientNotAnAddress(bytes32 userInputSalt);

    /// @dev The largest amount either leg of a swap may carry, in token units and in WAD. v4 settles in
    /// int128, and scaling a 6 dp leg up to WAD must not overflow, so a larger trade reverts
    /// SwapAmountTooLarge instead of panicking.
    // forge-lint: disable-next-line(unsafe-typecast) , type(int128).max is a compile-time constant (2**127-1) that fits uint128 and uint256 exactly
    uint256 internal constant MAX_SWAP_AMOUNT = uint256(uint128(type(int128).max));

    /// @dev The most wei _solveReserve may add to a solved reserve before it reverts InvariantNotRestored.
    /// A gas cap and a backstop: past it the swap fails rather than settling on an invariant it did not
    /// restore.
    uint256 internal constant MAX_RESERVE_CORRECTION = 3;

    /// @dev USDC 6 dp to WAD; the core's rent accumulator is in WAD dollars per share. Declared here
    /// because the core imports this file, so this file cannot import it back.
    uint256 internal constant USDC_TO_WAD = 1e12;

    /// @dev The most gas one exit forwards to a token's transfer. A plain ERC-20, even behind a proxy, uses a
    /// small fraction of it. A token that burns gas or returns a huge revert reason then costs the exit at
    /// most this much, and its leg is held for a claim, which forwards all the gas it has.
    uint256 internal constant PAYOUT_ATTEMPT_GAS = 500_000;

    /// @dev The core whose bound factory may initialize this hook's pool. Fixed at deployment, so the mined
    /// address commits to it.
    address internal immutable i_core;

    /// @notice The pool's amplification, fixed at deployment
    uint256 public immutable amplification;

    /// @notice How long, in seconds, a Guarantor's shares stay in the pool after they ask to withdraw.
    /// Fixed at deployment
    uint256 public immutable commitmentLock;

    /// @dev 10 ** (18 - decimals) for each leg, frozen at initialization. At most 1e18, so both fit one
    /// slot.
    uint64 internal wadScale0;
    uint64 internal wadScale1;

    /// @dev Both legs in token units, never WAD: the FT is 18 dp and the fiat leg may be 6. Packed into
    /// one slot; a write that would exceed uint128 reverts rather than truncating the ledger.
    uint128 internal reserve0;
    uint128 internal reserve1;

    /// @notice Active shares in total, including the locked SSAMM_MINIMUM_LIQUIDITY row; pending shares
    /// are not counted
    uint256 public totalShares;

    /// @notice Each account's active shares
    mapping(address => uint256) public shares;

    /// @notice The core this hook reports rent to and reads the pause from, and the currency whose pool it is.
    /// Written once by bindCurrency, during createCurrency
    address public core;
    bytes32 public currencyId;

    /// @notice The address that initialized this hook's pool, the only one bindCurrency admits. Written
    /// once by _beforeInitialize
    address public initializer;

    /// @notice Each holder's rent debt, and the rent earned but not yet paid, both in WAD dollars, the
    /// unit of the core's rent accumulator. Converted to USDC once, at payout
    /// @dev The rent checkpoint runs wherever an active share balance moves: _mint, requestRemoveLiquidity
    /// and claimBook. Any new path that moves active shares must checkpoint first, or it reprices rent
    /// already earned.
    /// @dev Earned rent is moved to pending, not dropped, when the debt re-bases, so a Guarantor who burns
    /// their whole position through claimBook can still collect it.
    mapping(address => uint256) public rentDebtOf;
    mapping(address => uint256) public rentPendingOf;

    /// @notice Shares an owner has asked to withdraw. They are out of totalShares, so they earn no rent,
    /// but they still own their slice of the reserves until removeLiquidity pays it after unlockAt
    mapping(address => uint256) public pendingShares;

    /// @notice When an owner's pending shares become withdrawable; a second request restarts it
    mapping(address => uint256) public unlockAt;

    /// @notice Pending shares in total. Share pricing and payouts divide by totalShares + totalPending,
    /// since pending shares still own reserves
    uint256 public totalPending;

    /// @dev Each owner's escrowed legs, in token units, in key order. The pool holds them as ERC-6909 claims
    /// above the reserves, so no swap, share price or other owner's payout reads them.
    mapping(address => uint256) internal escrow0Of;
    mapping(address => uint256) internal escrow1Of;

    /// @dev The escrow ledger's totals per leg. A sweep leaves this much of the pool's claims in place.
    uint128 internal escrowTotal0;
    uint128 internal escrowTotal1;

    /// @dev BaseHook first checks that this address encodes getHookPermissions, so ZeroAmplification can
    /// fire only at a mined address. _commitmentLock is not bounded here; ViFiFactory refuses a lock outside
    /// SSAMM_MIN_COMMITMENT_LOCK and SSAMM_MAX_COMMITMENT_LOCK at registration.
    constructor(IPoolManager _poolManager, address _core, uint256 _a, uint256 _commitmentLock) BaseHook(_poolManager) {
        if (_a == 0) revert ZeroAmplification();
        i_core = _core;
        amplification = _a;
        commitmentLock = _commitmentLock;
    }

    /// @dev Admits only the factory bound to the hook's core, read at the call, so a stranger cannot bind
    /// the hook before the factory opens the currency's pool.
    /// @dev Binds the pool, which the base allows once, and freezes both legs' decimal scales. Both scales
    /// are read before anything is written, so code running inside either token's decimals() sees an
    /// unbound hook, never a half-configured one. Frozen because a leg whose decimals() changed would
    /// otherwise re-scale reserves already deposited.
    function _beforeInitialize(address sender, PoolKey calldata key, uint160 sqrtPriceX96)
        internal
        override
        returns (bytes4)
    {
        if (sender != IBindings(i_core).factory()) revert NotFactory();
        uint256 scale0 = wadScale(key.currency0);
        uint256 scale1 = wadScale(key.currency1);
        bytes4 selector = super._beforeInitialize(sender, key, sqrtPriceX96);
        // forge-lint: disable-next-line(unsafe-typecast) , wadScale refuses decimals above 18, so a scale is at most 1e18 and fits uint64
        wadScale0 = uint64(scale0);
        // forge-lint: disable-next-line(unsafe-typecast) , same bound as the line above
        wadScale1 = uint64(scale1);
        initializer = sender;
        return selector;
    }

    /// @dev Prices a deposit and writes the reserve half of the ledger. Both amounts are taken as offered:
    /// an imbalanced deposit is priced, not refused. The first deposit mints the pool's invariant D, less
    /// the SSAMM_MINIMUM_LIQUIDITY row locked from it; a later one mints shares in proportion to how far it
    /// raises D, so a skewed deposit earns fewer shares than a balanced one of the same size. Rounds down,
    /// in the pool's favour.
    /// @dev The reserves are written here, before the base pulls the legs in _modifyLiquidity, so a leg's
    /// transferFrom cannot observe a half-applied deposit.
    function _getAmountIn(AddLiquidityParams memory params)
        internal
        override
        returns (uint256 amount0, uint256 amount1, uint256 sharesMinted)
    {
        amount0 = params.amount0Desired;
        amount1 = params.amount1Desired;
        if (amount0 == 0 || amount1 == 0) revert NoLiquidityToAdd();

        (uint256 r0, uint256 r1) = (reserve0, reserve1);
        uint256 a = amplification;
        uint256 dAfter = ssAMMMath.d(_toWad(true, r0 + amount0), _toWad(false, r1 + amount1), a);
        // Pending shares still own reserves, so a joiner is priced against the whole supply, not the
        // active shares alone; otherwise the joiner would take a slice of the pending owners' reserves.
        uint256 supply = totalShares + totalPending;
        if (supply == 0) {
            if (dAfter <= SSAMM_MINIMUM_LIQUIDITY) revert InsufficientInitialLiquidity();
            sharesMinted = dAfter - SSAMM_MINIMUM_LIQUIDITY;
        } else {
            uint256 dBefore = ssAMMMath.d(_toWad(true, r0), _toWad(false, r1), a);
            // A deposit too small to raise D mints nothing and reverts NoLiquidityToAdd below,
            // rather than underflowing here.
            sharesMinted = dAfter > dBefore ? Math.mulDiv(supply, dAfter - dBefore, dBefore) : 0;
        }
        if (sharesMinted == 0) revert NoLiquidityToAdd();

        reserve0 = (r0 + amount0).toUint128();
        reserve1 = (r1 + amount1).toUint128();
    }

    /// @dev The share half of the ledger, run after the legs are pulled. A leg's transferFrom cannot
    /// re-enter a liquidity function: each admits only the core, the core admits them only from VifiKeeper,
    /// and VifiKeeper's own unlock reverts inside this lock. The core's nonReentrant refuses it as well.
    /// @dev The leg can still swap this pool before the shares are credited. That changes nothing: the
    /// shares were priced in _getAmountIn, and a swap does not lower D.
    /// @dev The core pays; the owner is userInputSalt. Shares have no transfer and no admin move, so a
    /// claim credited to the wrong address is lost for good.
    function _mint(AddLiquidityParams memory params, BalanceDelta, BalanceDelta, uint256 sharesMinted)
        internal
        override
    {
        address to = _shareRecipient(params.userInputSalt);
        uint256 index = _checkpointRent(to);

        uint256 supply = totalShares;
        if (supply == 0) {
            shares[address(0)] = SSAMM_MINIMUM_LIQUIDITY;
            supply = SSAMM_MINIMUM_LIQUIDITY;
        }
        totalShares = supply + sharesMinted;
        shares[to] += sharesMinted;

        // Re-base the debt on the new balance, so a new holder cannot collect rent that accrued before
        // they held shares. _checkpointRent above already banked what the old balance earned.
        rentDebtOf[to] = Math.mulDiv(shares[to], index, 1e18);
    }

    /// @notice Binds this hook to its core and currency. Called once, by the factory, inside createCurrency
    /// @dev Only the address that initialized the pool may bind, and only once. The check uses the
    /// recorded initializer, not core_, which the caller supplies. There is no re-binding: a re-pointed
    /// hook could send its rent accounting to a core that knows nothing of its shares. A zero core_ is
    /// refused, since the hook would read as unbound and could be bound again
    /// @param core_ The MetaVifi this pool's currency lives in
    /// @param id The currency id, keccak256(bytes(currencyName))
    function bindCurrency(address core_, bytes32 id) external {
        if (core != address(0)) revert AlreadyBound();
        if (msg.sender != initializer) revert NotInitializer();
        if (core_ == address(0)) revert Errors.ssAMM__ZeroCore();
        core = core_;
        currencyId = id;
    }

    /// @notice Settles one holder's rent: credits what their shares have earned, clears their pending rent
    /// and re-bases their debt
    /// @dev Core only, since it clears a balance against a payment only the core makes
    /// @param holder The Guarantor being paid
    /// @return owed The dollars the core owes the holder, USDC 6 dp
    function settleRent(address holder) external returns (uint256 owed) {
        if (msg.sender != core) revert NotCore();

        uint256 index = _rentIndex();
        uint256 owedWad = rentPendingOf[holder] + _earnedSince(holder, index);

        // The payout rounds down to USDC 6 dp and the remainder stays pending with the holder, so
        // repeated claims do not lose it.
        owed = owedWad / USDC_TO_WAD;
        rentPendingOf[holder] = owedWad - owed * USDC_TO_WAD;
        rentDebtOf[holder] = Math.mulDiv(shares[holder], index, 1e18);
    }

    /// @notice Returns the rent holder could claim now, USDC 6 dp; zero before the hook is bound
    function claimableRent(address holder) external view returns (uint256) {
        if (core == address(0)) return 0;
        return (rentPendingOf[holder] + _earnedSince(holder, _rentIndex())) / USDC_TO_WAD;
    }

    /// @dev The core's rent accumulator for this currency.
    function _rentIndex() internal view returns (uint256) {
        return IRent(core).rentIndex(currencyId);
    }

    /// @dev What holder's current shares have earned at index since their debt was last re-based. Clamped
    /// at zero, since a re-base after a burn can leave the debt a rounding step above the earned figure.
    function _earnedSince(address holder, uint256 index) internal view returns (uint256) {
        uint256 earned = Math.mulDiv(shares[holder], index, 1e18);
        uint256 debt = rentDebtOf[holder];
        return earned > debt ? earned - debt : 0;
    }

    /// @dev Run just before a balance moves: banks what the old balance earned as pending, so the move
    /// cannot reprice it. Returns the index so the caller re-bases the debt with the same one. Needs no
    /// bound check: every caller is core only, and an unbound hook's core is zero.
    function _checkpointRent(address holder) internal returns (uint256 index) {
        index = _rentIndex();
        uint256 earned = _earnedSince(holder, index);
        if (earned != 0) rentPendingOf[holder] += earned;
    }

    /// @dev The gate on every liquidity function. The core admits these only from its bound VifiKeeper,
    /// which names its own caller as the owner, except at genesis, where it names the Issuer.
    function _onlyCore() internal view {
        if (msg.sender != core) revert NotCore();
    }

    /// @dev Refuses a swap while the protocol or this pool's currency is paused, the protocol first, as the core
    /// does. Exclusive at the deadline: the pause deadline is the first live second. Two view calls to the core,
    /// which writes nothing and calls nothing back.
    function _whenNotPaused() internal view {
        ICircuitBreaker breaker = ICircuitBreaker(core);
        uint256 until = breaker.pausedUntil();
        if (block.timestamp < until) revert Errors.ssAMM__ProtocolPaused(until);
        bytes32 id = currencyId;
        until = breaker.pausedUntilOf(id);
        if (block.timestamp < until) revert Errors.ssAMM__CurrencyPaused(id, until);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Guarantor liquidity                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Deposits both legs for shares credited to the owner in userInputSalt. Core only, inside a
    /// lock that is already open
    /// @dev Runs the base body unchanged behind the gate, deadline and slippage check included. The core
    /// pays, approving this hook for the exact legs first. The owner is checked before either leg is pulled.
    function addLiquidity(AddLiquidityParams calldata params) public payable override returns (BalanceDelta delta) {
        _onlyCore();
        _shareRecipient(params.userInputSalt);
        return super.addLiquidity(params);
    }

    /// @notice Starts a Guarantor's withdrawal: banks their rent, moves sharesOut from active to pending,
    /// and starts the commitment lock. Core only
    /// @dev Pending shares stop earning rent at once but keep their slice of the reserves, including what
    /// the pool earns meanwhile, until removeLiquidity pays them. A second request adds to the pending
    /// balance and restarts the lock for all of it
    /// @param owner The Guarantor, named by VifiKeeper as its own caller
    /// @param sharesOut Active shares to move to pending, at most the owner's balance
    /// @return unlocksAt When the owner's pending shares become withdrawable
    function requestRemoveLiquidity(address owner, uint256 sharesOut) external returns (uint256 unlocksAt) {
        _onlyCore();
        if (sharesOut == 0 || sharesOut > shares[owner]) revert InsufficientShares();

        uint256 index = _checkpointRent(owner);
        shares[owner] -= sharesOut;
        totalShares -= sharesOut;
        pendingShares[owner] += sharesOut;
        totalPending += sharesOut;
        unlocksAt = block.timestamp + commitmentLock;
        unlockAt[owner] = unlocksAt;

        // Re-base the debt onto the shares still active, as _mint does. What the moved shares earned
        // is already pending, and they earn nothing from here on.
        rentDebtOf[owner] = Math.mulDiv(shares[owner], index, 1e18);
    }

    /// @notice Pays the owner in userInputSalt their pending shares' slice of both reserves, once the
    /// commitment lock has run. Core only
    /// @dev Pays the whole pending balance and ignores params.liquidity. No rent moves here; it was banked
    /// at the request. The ledgers move before the payout. Slippage bounds are in key order and are checked
    /// against the owner's slice, paid or held. A leg the token refuses is escrowed for the owner, and the
    /// returned delta carries only what was paid.
    function removeLiquidity(RemoveLiquidityParams calldata params)
        public
        override
        ensure(params.deadline)
        returns (BalanceDelta delta)
    {
        _onlyCore();
        address owner = _shareRecipient(params.userInputSalt);
        uint256 sharesOut = pendingShares[owner];
        if (sharesOut == 0) revert InsufficientShares();
        uint256 unlocksAt = unlockAt[owner];
        if (block.timestamp < unlocksAt) revert CommitmentLocked(unlocksAt);

        RemoveLiquidityParams memory burn = params;
        burn.liquidity = sharesOut;
        (uint256 amount0, uint256 amount1,) = _getAmountOut(burn);
        _burn(burn, BalanceDeltaLibrary.ZERO_DELTA, BalanceDeltaLibrary.ZERO_DELTA, sharesOut);

        if (amount0 < params.amount0Min || amount1 < params.amount1Min) revert TooMuchSlippage();

        (uint256 paid0, uint256 paid1) = _payOut(amount0, amount1, owner);
        delta = toBalanceDelta(paid0.toInt128(), paid1.toInt128());
    }

    /// @dev Clears the owner's pending shares, paid out in full, and their lock. No rent checkpoint, since
    /// pending shares earn none.
    function _burn(RemoveLiquidityParams memory params, BalanceDelta, BalanceDelta, uint256 sharesBurnt)
        internal
        override
    {
        address owner = _shareRecipient(params.userInputSalt);
        pendingShares[owner] -= sharesBurnt;
        totalPending -= sharesBurnt;
        delete unlockAt[owner];
    }

    /// @dev A pro-rata slice of both reserves, not a curve price, so a withdrawal cannot move the pool off
    /// its invariant. Divides by totalShares + totalPending, the whole supply that owns the reserves. The
    /// caller has already bounded params.liquidity. Rounds down on both legs, in favour of the holders who
    /// remain.
    function _getAmountOut(RemoveLiquidityParams memory params)
        internal
        override
        returns (uint256 amount0, uint256 amount1, uint256 sharesBurnt)
    {
        sharesBurnt = params.liquidity;
        uint256 supply = totalShares + totalPending;

        (uint256 r0, uint256 r1) = (reserve0, reserve1);
        amount0 = Math.mulDiv(r0, sharesBurnt, supply);
        amount1 = Math.mulDiv(r1, sharesBurnt, supply);

        // forge-lint: disable-next-line(unsafe-typecast) , amount0 is a pro-rata floor of r0, so the difference is at most r0, itself a uint128
        reserve0 = uint128(r0 - amount0);
        // forge-lint: disable-next-line(unsafe-typecast) , same bound as the line above
        reserve1 = uint128(r1 - amount1);
    }

    /// @notice Burns all of the owner's shares, active and pending, and pays their pro-rata slice of both
    /// reserves as they stand, with no commitment lock. Core only
    /// @dev The core allows it only for a terminated currency; this hook cannot see the currency's state,
    /// and on a live one it would skip the commitment lock. Both legs are paid as they stand, with no
    /// conversion or valuation. Rent survives: the checkpoint banks it as pending first, and the
    /// Guarantor collects it later through MetaVifi.claimRent. No deadline or slippage bound, since a
    /// pro-rata claim names no price. The ledgers move before the payout. A leg the token refuses is held
    /// for the owner in escrow instead of paid, and the claim reports it as zero; see IssAMMEscrow
    /// @param owner The Guarantor, named by VifiKeeper as its own caller
    /// @return amount0 The currency0 leg paid to the owner, rounded down; zero if the token refused it
    /// @return amount1 The currency1 leg paid to the owner, rounded down; zero if the token refused it
    function claimBook(address owner) external returns (uint256 amount0, uint256 amount1) {
        _onlyCore();
        uint256 active = shares[owner];
        uint256 pending = pendingShares[owner];
        if (active + pending == 0) revert InsufficientShares();

        _checkpointRent(owner);
        RemoveLiquidityParams memory params;
        params.liquidity = active + pending;
        (amount0, amount1,) = _getAmountOut(params);

        shares[owner] = 0;
        totalShares -= active;
        pendingShares[owner] = 0;
        totalPending -= pending;
        delete unlockAt[owner];
        // The debt re-bases onto the empty balance, so zero; what the shares earned is already pending.
        rentDebtOf[owner] = 0;

        (amount0, amount1) = _payOut(amount0, amount1, owner);
    }

    /// @inheritdoc IssAMMEscrow
    /// @dev Admits only the keeper bound to the core, which names its own caller as owner. The ledger clears
    /// before either transfer, and a transfer that fails reverts the call, so a failed claim leaves the escrow
    /// as it was. Both legs are paid by the PoolManager against the claims the pool kept when the exit
    /// could not pay them.
    function claimEscrow(address owner) external returns (uint256 amount0, uint256 amount1) {
        if (msg.sender != IBindings(core).keeper()) revert Errors.ssAMM__NotKeeper();
        amount0 = escrow0Of[owner];
        amount1 = escrow1Of[owner];
        if (amount0 == 0 && amount1 == 0) revert Errors.ssAMM__NothingEscrowed();

        delete escrow0Of[owner];
        delete escrow1Of[owner];
        escrowTotal0 -= amount0.toUint128();
        escrowTotal1 -= amount1.toUint128();
        emit EscrowClaimed(owner, amount0, amount1);

        PoolKey memory key = poolKey();
        if (amount0 != 0) _payInFull(key.currency0, amount0, owner);
        if (amount1 != 0) _payInFull(key.currency1, amount1, owner);
    }

    /// @notice Pays out the value no active or pending share owns: claims and tokens held above the reserve
    /// ledger and, once the locked SSAMM_MINIMUM_LIQUIDITY row is the only owner left, the reserves too.
    /// Core only, inside a lock that is already open
    /// @dev While any Guarantor share remains, the reserves are theirs and only the excess is swept. Once
    /// only the locked row remains, the reserves and the row reset together, so the next deposit takes the
    /// first-deposit branch; emptying the reserves under a standing row would make the next deposit divide
    /// by zero. The ledgers clear before either leg is paid
    /// @param to0 The recipient of the currency0 leg
    /// @param to1 The recipient of the currency1 leg
    /// @return amount0 The currency0 leg paid, claims and tokens together
    /// @return amount1 The currency1 leg paid
    function sweep(address to0, address to1) external returns (uint256 amount0, uint256 amount1) {
        _onlyCore();
        if (totalPending == 0 && totalShares == SSAMM_MINIMUM_LIQUIDITY) {
            reserve0 = 0;
            reserve1 = 0;
            shares[address(0)] = 0;
            totalShares = 0;
        }
        PoolKey memory key = poolKey();
        amount0 = _sweepLeg(key.currency0, reserve0 + escrowTotal0, to0);
        amount1 = _sweepLeg(key.currency1, reserve1 + escrowTotal1, to1);
    }

    /// @dev One leg of sweep: burns the ERC-6909 claims above owned, the reserve plus the escrowed legs, and
    /// pays them to the recipient, along with any of the token the hook holds directly.
    function _sweepLeg(V4Currency currency, uint256 owned, address to) internal returns (uint256 amount) {
        uint256 claims = poolManager.balanceOf(address(this), currency.toId()) - owned;
        if (claims > 0) {
            currency.settle(poolManager, address(this), claims, true);
            currency.take(poolManager, to, claims, false);
        }
        uint256 held = currency.balanceOfSelf();
        if (held > 0) currency.transfer(to, held);
        amount = claims + held;
    }

    /// @dev BaseCustomCurve settles inside an unlock of its own. This hook never opens one, so the
    /// settlement runs here inline, inside the lock VifiKeeper already holds. Reached only from the base's
    /// addLiquidity, so the payer is msg.sender, the core, which pays both legs.
    function _modifyLiquidity(bytes memory params)
        internal
        override
        returns (BalanceDelta callerDelta, BalanceDelta feesAccrued)
    {
        (int128 amount0, int128 amount1) = abi.decode(params, (int128, int128));
        callerDelta = _pullLegs(amount0, amount1, msg.sender);
        // A custom curve accrues no v4 range fees, as in BaseCustomCurve.
        feesAccrued = BalanceDeltaLibrary.ZERO_DELTA;
    }

    /// @dev The deposit half of BaseCustomCurve.unlockCallback, with the payer named: the payer pays the
    /// PoolManager and the hook takes the claim. Every settle has its take, so the hook's own deltas net to
    /// zero inside the caller's lock. Withdrawals go through _payOut.
    /// @return delta The legs as the payer sees them: negative paid
    function _pullLegs(int128 amount0, int128 amount1, address payer) internal returns (BalanceDelta delta) {
        PoolKey memory key = poolKey();
        int128 d0;
        int128 d1;
        if (amount0 > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amount0 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency0.settle(poolManager, payer, uint256(int256(amount0)), false);
            // forge-lint: disable-next-line(unsafe-typecast) , amount0 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency0.take(poolManager, address(this), uint256(int256(amount0)), true);
            d0 = -amount0;
        }
        if (amount1 > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amount1 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency1.settle(poolManager, payer, uint256(int256(amount1)), false);
            // forge-lint: disable-next-line(unsafe-typecast) , amount1 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency1.take(poolManager, address(this), uint256(int256(amount1)), true);
            d1 = -amount1;
        }
        emit HookModifyLiquidity(PoolId.unwrap(key.toId()), payer, d0, d1);
        delta = toBalanceDelta(d0, d1);
    }

    /// @dev Pays an exit's two legs to to, each on its own, and returns what was paid. A leg the token
    /// refuses is escrowed for to instead of reverting the exit; see _tryPay. The reserves and shares have
    /// already moved, so a held leg has left the book. Reached only from the core, which is locked, so
    /// nothing a token calls during its transfer can reach the ledger written afterwards.
    /// @dev A leg above int128, which v4 cannot pay, reverts here with the shares intact instead of being held
    /// where no claim could pay it.
    /// @return paid0 The currency0 leg paid, zero if the token refused it
    /// @return paid1 The currency1 leg paid, zero if the token refused it
    function _payOut(uint256 amount0, uint256 amount1, address to) internal returns (uint256 paid0, uint256 paid1) {
        amount0.toInt128();
        amount1.toInt128();
        PoolKey memory key = poolKey();
        if (amount0 != 0 && _tryPay(key.currency0, amount0, to)) paid0 = amount0;
        if (amount1 != 0 && _tryPay(key.currency1, amount1, to)) paid1 = amount1;

        uint256 held0 = amount0 - paid0;
        uint256 held1 = amount1 - paid1;
        if (held0 != 0 || held1 != 0) {
            escrow0Of[to] += held0;
            escrow1Of[to] += held1;
            escrowTotal0 = (escrowTotal0 + held0).toUint128();
            escrowTotal1 = (escrowTotal1 + held1).toUint128();
            emit LegEscrowed(to, held0, held1);
        }
        // A withdrawal reads positive received, where _pullLegs reports a deposit negative.
        emit HookModifyLiquidity(PoolId.unwrap(key.toId()), to, paid0.toInt128(), paid1.toInt128());
    }

    /// @dev One bounded attempt to pay amount of currency to to out of the PoolManager. The take comes first,
    /// so a failure leaves the hook's claim unburned: the PoolManager undoes the call's own delta, and the
    /// claim stays above the reserves, where the escrow ledger accounts for it. On success the claim is burned
    /// against the take, which nets the hook's delta to zero. The failure is caught without reading its
    /// reason, so a token's revert data is never copied here, and the gas forwarded is capped, so a token that
    /// burns gas or returns a huge reason costs the exit a fixed amount.
    function _tryPay(V4Currency currency, uint256 amount, address to) private returns (bool paid) {
        try poolManager.take{gas: PAYOUT_ATTEMPT_GAS}(currency, to, amount) {
            currency.settle(poolManager, address(this), amount, true);
            return true;
        } catch {
            return false;
        }
    }

    /// @dev Pays amount of currency to to, burning the hook's claim for it. A refused transfer reverts, with
    /// the token's own error wrapped by the PoolManager.
    function _payInFull(V4Currency currency, uint256 amount, address to) private {
        currency.take(poolManager, to, amount, false);
        currency.settle(poolManager, address(this), amount, true);
    }

    /// @notice Always reverts NoUnlock: this hook never opens a lock
    function unlockCallback(bytes calldata) public pure override returns (bytes memory) {
        revert NoUnlock();
    }

    /// @dev BaseCustomCurve's swap settlement, with HookSwap signed as IHookEvents defines it: the input leg
    /// positive, the output leg negative, ordered by currency. The base reports both legs positive, so a
    /// reader of the event cannot tell the direction. The accounting is the base's: the hook takes the input
    /// and settles the output against its claims, and the delta replaces v4's pricing.
    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta returnDelta, uint24)
    {
        bool exactInput = params.amountSpecified < 0;
        uint256 unspecifiedAmount = _getUnspecifiedAmount(params);
        uint256 swapFeeAmount = _getSwapFeeAmount(params, unspecifiedAmount);

        // The specified leg is the input on exact-in and the output on exact-out.
        (uint256 inAmount, uint256 outAmount) = exactInput
            ? (SignedMath.abs(params.amountSpecified), unspecifiedAmount)
            : (unspecifiedAmount, SignedMath.abs(params.amountSpecified));
        {
            (V4Currency input, V4Currency output) =
                params.zeroForOne ? (key.currency0, key.currency1) : (key.currency1, key.currency0);
            input.take(poolManager, address(this), inAmount, true);
            output.settle(poolManager, address(this), outAmount, true);
        }

        returnDelta = exactInput
            ? toBeforeSwapDelta(inAmount.toInt128(), -outAmount.toInt128())
            : toBeforeSwapDelta(-outAmount.toInt128(), inAmount.toInt128());
        _emitHookSwap(sender, key, params.zeroForOne, inAmount, outAmount, swapFeeAmount);

        return (this.beforeSwap.selector, returnDelta, 0);
    }

    /// @dev The fee is charged in the input currency.
    function _emitHookSwap(
        address sender,
        PoolKey calldata key,
        bool zeroForOne,
        uint256 inAmount,
        uint256 outAmount,
        uint256 swapFeeAmount
    ) private {
        (int128 amount0, int128 amount1) = zeroForOne
            ? (inAmount.toInt128(), -outAmount.toInt128())
            : (-outAmount.toInt128(), inAmount.toInt128());
        emit HookSwap(
            PoolId.unwrap(key.toId()),
            sender,
            amount0,
            amount1,
            zeroForOne ? swapFeeAmount.toUint128() : 0,
            zeroForOne ? 0 : swapFeeAmount.toUint128()
        );
    }

    /// @dev Prices one swap against this pool's own reserves; _beforeSwap pays it from them and returns a
    /// delta that replaces v4's pricing, since the pool has no tick liquidity. Returns the unspecified leg:
    /// the output on an exact-input swap, the input on an exact-output one. There is no swap fee.
    /// @dev Refuses first, before anything is priced or written, with ssAMM__ProtocolPaused or
    /// ssAMM__CurrencyPaused while the protocol or this pool's currency is paused. v4 re-throws that inside
    /// its WrappedError.
    /// @dev sqrtPriceLimitX96 is ignored: the hook zeroes the swap amount, so v4 never checks it. A
    /// swapper's slippage protection must come from the router's minimum output.
    /// @dev An exact input too small to price settles with zero output rather than reverting, so the
    /// router's minimum output is the swapper's guard. An exact output too small to charge for is refused.
    /// @dev A trade the curve cannot price, or that would leave reserves whose invariant cannot be solved,
    /// reverts with ssAMMMath's own error, DidNotConverge or OutOfDomain, inside v4's WrappedError. The hook
    /// itself refuses an empty pool, a trade that would empty a leg, an amount above v4's int128 settlement,
    /// and a swap on a terminated currency.
    function _getUnspecifiedAmount(SwapParams calldata params) internal override returns (uint256) {
        _whenNotPaused();
        bool zeroForOne = params.zeroForOne;
        (uint256 rIn, uint256 rOut) = zeroForOne ? (reserve0, reserve1) : (reserve1, reserve0);
        if (rIn == 0 || rOut == 0) revert InsufficientReserves();

        (uint256 amountIn, uint256 amountOut) = _quote(zeroForOne, rIn, rOut, params.amountSpecified);

        // The input leg can outgrow uint128, so its cast is checked. The output leg only shrinks from
        // a uint128 reserve, so its cast cannot truncate.
        uint128 newIn = (rIn + amountIn).toUint128();
        // forge-lint: disable-next-line(unsafe-typecast) , rOut - amountOut is at most rOut, itself a uint128
        uint128 newOut = uint128(rOut - amountOut);
        (reserve0, reserve1) = zeroForOne ? (newIn, newOut) : (newOut, newIn);
        // The core's theta solves D on the stored reserves in key order first, so a swap whose stored state that
        // solve cannot settle reverts here.
        ssAMMMath.d(_toWad(true, reserve0), _toWad(false, reserve1), amplification);
        // The core's theta reads this pool's invariant, so the core re-measures it after every swap.
        IThetaSync(core).syncTheta(currencyId);

        return params.amountSpecified < 0 ? amountOut : amountIn;
    }

    /// @dev The pool charges no swap fee.
    function _getSwapFeeAmount(SwapParams calldata, uint256) internal pure override returns (uint256) {
        return 0;
    }

    /// @dev The curve both ways: returns (amountIn, amountOut) in token units, whichever one
    /// amountSpecified named, pricing against D solved from the reserves as they stand. Rounds in the
    /// pool's favour: the output it pays rounds down, the input it charges rounds up.
    function _quote(bool zeroForOne, uint256 rIn, uint256 rOut, int256 amountSpecified)
        private
        view
        returns (uint256 amountIn, uint256 amountOut)
    {
        // forge-lint: disable-next-line(unsafe-typecast) , MAX_SWAP_AMOUNT is bounded by type(int128).max, well within int256's positive range
        if (amountSpecified > int256(MAX_SWAP_AMOUNT) || amountSpecified < -int256(MAX_SWAP_AMOUNT)) {
            revert SwapAmountTooLarge();
        }
        bool exactInput = amountSpecified < 0;
        // The specified leg is the input on an exact-input swap and the output on an exact-output
        // one, so it is currency0 exactly when those two flags agree.
        uint256 specifiedWad =
        // forge-lint: disable-next-line(unsafe-typecast) , both ternary arms are non-negative by construction: exactInput means amountSpecified < 0, so -amountSpecified > 0; otherwise amountSpecified >= 0 already, and both are bounded by MAX_SWAP_AMOUNT above
        _toWad(exactInput == zeroForOne, uint256(exactInput ? -amountSpecified : amountSpecified));
        if (specifiedWad > MAX_SWAP_AMOUNT) revert SwapAmountTooLarge();

        uint256 a = amplification;
        uint256 rInWad = _toWad(zeroForOne, rIn);
        uint256 rOutWad = _toWad(!zeroForOne, rOut);
        uint256 dInvariant = ssAMMMath.d(rInWad, rOutWad, a);

        if (exactInput) {
            // forge-lint: disable-next-line(unsafe-typecast) , exactInput means amountSpecified < 0, so -amountSpecified is positive and bounded by MAX_SWAP_AMOUNT above
            amountIn = uint256(-amountSpecified);
            uint256 newOutWad = _solveReserve(rInWad + specifiedWad, dInvariant, a);
            // The solved output reserve should never exceed the old one; the comparison clamps the
            // output to zero instead of underflowing if it ever did.
            amountOut = _fromWad(!zeroForOne, newOutWad < rOutWad ? rOutWad - newOutWad : 0, false);
            // A trade that would empty the output leg is refused: D cannot be solved with a leg at zero.
            if (amountOut >= rOut) revert InsufficientReserves();
        } else {
            // forge-lint: disable-next-line(unsafe-typecast) , the else arm of exactInput = amountSpecified < 0, so amountSpecified >= 0 here
            amountOut = uint256(amountSpecified);
            // Checked before the curve, which cannot price taking the whole leg.
            if (amountOut >= rOut) revert InsufficientReserves();
            uint256 newInWad = _solveReserve(rOutWad - specifiedWad, dInvariant, a);
            amountIn = _fromWad(zeroForOne, newInWad > rInWad ? newInWad - rInWad : 0, true);
            // An output too small to charge for would otherwise be handed over free.
            if (amountIn == 0) revert SwapAmountTooSmall();
            if (amountIn > MAX_SWAP_AMOUNT) revert SwapAmountTooLarge();
        }
    }

    /// @dev Solves the other reserve on the curve, then raises it a wei at a time until the pool's D is
    /// restored, so rounding stays in the pool's favour and a solve that already restored D is charged
    /// nothing. Past MAX_RESERVE_CORRECTION it reverts InvariantNotRestored rather than settle a swap that
    /// lowers D. Works for either leg, since d is symmetric in its two reserves.
    function _solveReserve(uint256 known, uint256 dInvariant, uint256 a) private pure returns (uint256 solved) {
        solved = ssAMMMath.y(known, dInvariant, a);
        // d divides by both reserves, so a leg solved to zero is returned as it is for the caller to
        // refuse.
        if (solved == 0) return 0;
        // Re-check D after every wei added.
        for (uint256 added = 0; added <= MAX_RESERVE_CORRECTION; added++) {
            if (ssAMMMath.d(known, solved, a) >= dInvariant) return solved;
            solved++;
        }
        revert InvariantNotRestored();
    }

    /// @dev The owner a liquidity call acts for, carried in userInputSalt: who _mint credits and whose
    /// pending shares a removal pays. BaseCustomCurve never reads the salt, since a custom curve has no tick
    /// position, so the field is free to carry it. The owner is never msg.sender, which is always the core.
    /// Zero, and any salt with bits above the low 160, are refused rather than truncated, since a claim
    /// credited to the wrong address could never be spent.
    function _shareRecipient(bytes32 userInputSalt) private pure returns (address) {
        if (userInputSalt == bytes32(0) || uint256(userInputSalt) > type(uint160).max) {
            revert ShareRecipientNotAnAddress(userInputSalt);
        }
        return address(uint160(uint256(userInputSalt)));
    }

    /// @dev Token units to WAD. With _fromWad, the only place this contract crosses the decimal gap:
    /// ssAMMMath works in WAD and the reserves are in token units, so every conversion goes through here
    /// rather than scaling inline.
    function _toWad(bool isCurrency0, uint256 amount) private view returns (uint256) {
        return amount * (isCurrency0 ? wadScale0 : wadScale1);
    }

    /// @dev WAD to token units through the same frozen factor. The caller picks the rounding: down for what
    /// the pool pays, up for what it charges.
    function _fromWad(bool isCurrency0, uint256 amountWad, bool roundUp) private view returns (uint256) {
        uint256 scale = isCurrency0 ? wadScale0 : wadScale1;
        return roundUp ? Math.ceilDiv(amountWad, scale) : amountWad / scale;
    }

    /// @notice Returns both reserves in token units, in the key's currency order
    function reserves() external view returns (uint256 r0, uint256 r1) {
        return (reserve0, reserve1);
    }

    /// @inheritdoc IssAMMEscrow
    function escrowOf(address owner) external view returns (uint256 amount0, uint256 amount1) {
        return (escrow0Of[owner], escrow1Of[owner]);
    }

    /// @inheritdoc IssAMMEscrow
    function escrowTotals() external view returns (uint256 amount0, uint256 amount1) {
        return (escrowTotal0, escrowTotal1);
    }

    /// @notice Returns 10 ** (18 - decimals) for a token, read live from its decimals(). Reverts
    /// UnsupportedDecimals above 18 decimals
    /// @dev Public because ViFiFactory needs a leg's scale before the pool exists, to compute the parity
    /// price initialize takes; the frozen wadScales pair is still zero then
    function wadScale(V4Currency currency) public view returns (uint256) {
        address token = V4Currency.unwrap(currency);
        uint8 dec = IERC20Metadata(token).decimals();
        if (dec > 18) revert UnsupportedDecimals(token, dec);
        return 10 ** (18 - dec);
    }

    /// @notice Returns the decimal scales both legs were frozen at, in the key's currency order; zero
    /// until the pool is initialized
    /// @dev The factory reads these to size the genesis seed, and the core to measure theta, so both use
    /// the pool's own frozen factor rather than a live decimals() read
    function wadScales() external view returns (uint256 scale0, uint256 scale1) {
        return (wadScale0, wadScale1);
    }
}
