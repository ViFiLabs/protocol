// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {TransientSlot} from "@openzeppelin/contracts/utils/TransientSlot.sol";
import {BaseCustomCurve} from "@uniswap-hooks/src/base/BaseCustomCurve.sol";
import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {BalanceDelta, BalanceDeltaLibrary, toBalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {CurrencySettler} from "@uniswap-hooks/src/utils/CurrencySettler.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";

/// @notice The one thing the hook needs from the core: canon's rent-per-share accumulator `a_B`
/// for the currency this pool belongs to. Declared inline rather than importing `MetaVifi`, which
/// imports this file back.
interface IRentIndex {
    function rentIndex(bytes32 id) external view returns (uint256);
}

// Canon's floor on the ssAMM commitment lock `tau`, seconds: "default 7d, min 1d"
// (`core-maths.md:514`). The one declaration: `ViFiFactory` refuses a hook whose `commitmentLock` is
// under it, and `Deploy.resolveCommitmentLock` refuses a config under it before mining a hook. It is
// file-level, not a member of `ssAMMHook`, because Solidity reads a contract's constant by name only
// from that contract and its heirs, and the factory must compare against this build's number rather
// than one a hook reports about itself. NatSpec is not valid on a file-level variable (solc 6546),
// which is why this block is `//` rather than `///`.
uint256 constant SSAMM_MIN_COMMITMENT_LOCK = 1 days;

// Shares permanently locked out of the pool's first deposit, sized on UniswapV2Pair's own
// `MINIMUM_LIQUIDITY`. The one declaration: `ssAMMHook` and `CoreLib.splitFee` both read it, the
// latter to count the live Guarantor shares (`totalShares` less this row). NatSpec is not valid on a
// file-level variable (solc 6546), which is why this block is `//` rather than `///`.
//
// This is NOT a defence against the classic first-depositor donation/inflation attack -- that attack
// works by moving the share PRICE, and this pool's price is read from its own reserve ledger, never
// from a token or claim balance, so a bare donation cannot move it here. What this locks is
// `totalShares` returning to exactly zero: without it, the sole holder right after genesis could
// burn the entire supply and leave `supply == 0`, and the next `addLiquidity` would take the
// `supply == 0` branch again, minting a fresh `D` as though the pool had never been funded -- i.e.
// the pool becomes re-initializable. Locked to `address(0)` rather than to this contract, mirroring
// UniswapV2Pair exactly: nothing can ever call `removeLiquidity` as the zero address, so the credit
// is unspendable by construction rather than by a convention the hook would have to keep enforcing.
uint256 constant SSAMM_MINIMUM_LIQUIDITY = 1000;

/// @notice The ssAMM as a Uniswap v4 custom curve, derived
/// from OpenZeppelin's `BaseCustomCurve`. The pool carries NO tick liquidity: the hook
/// custodies both reserves itself, inside the PoolManager as ERC-6909 claims, and prices
/// swaps against them.
/// @dev ONE hook serves ONE POOL, and the base decides that. `BaseCustomAccounting` stores a single
/// `PoolKey` (`BaseCustomAccounting.sol:105`) and binds it one-shot in `_beforeInitialize`
/// (`:318-326`), so the topology is the base's, not a choice made here. Capital efficiency is
/// unaffected: every ssAMM pairs currency *i*'s FT against its own rwaFiat, so no two pools
/// ever shared a token and no cross-pool netting was available to lose. The cost is one
/// off-chain CREATE2 mine per currency, since a hook's permissions live in its address bits
/// and a contract cannot mine at runtime.
/// @dev `A^ss` is a constructor immutable, and the decimal SCALES cannot be. They derive from
/// the two legs' `decimals()`, and the FT does not exist until `createCurrency` runs -- while
/// the caller must mine this hook's address BEFORE that, so every constructor argument has to
/// be computable ahead of the currency. The scales are therefore read in `_beforeInitialize`,
/// which is handed the `PoolKey`.
/// @dev The Issuer's G-book claim `S_G` is the `shares` row. With the
/// reserves inside the hook there is no LP token to hand over, so the claim has to be recorded
/// where the reserves are.
/// @dev The reserves are an INTERNAL LEDGER, never `poolManager.balanceOf(address(this), ...)`.
/// ERC-6909 claims are freely transferable, so anyone may send this hook a claim on either
/// leg; a hook that priced off its claim balance would let that donation move the curve. The
/// ledger only ever moves by a deposit, a withdrawal or a swap this contract itself priced.
/// @dev **Competing-`PoolKey` trust assumption, written down rather than guarded
/// because no hook can guard it.** `PoolManager.initialize` is permissionless, so anyone may
/// stand up a rival v4 pool over the same two token addresses with a different hook, or with
/// none at all -- v4 keys a pool by the FULL `PoolKey`, so that rival pool is a wholly
/// separate object. Against a single-pool hook the assumption is STRONGER than it would be
/// against one hook serving every currency: a
/// rival key naming THIS hook cannot even be initialized, because `_beforeInitialize` reverts
/// `AlreadyInitialized` on the second binding, so the rival must name a different hook and
/// therefore cannot reach these reserves, these shares or this price at all. The residual risk
/// lands on whoever resolves "the pool for this pair" by token addresses alone rather than by
/// the registered key -- a router or a user, not this contract. `MetaVifi.Currency.ssammKey`
/// is the protocol's own defence against that: every first-party path reads the pool to swap
/// against from the registry's stored key rather than deriving one from the two token
/// addresses, so it can never be pointed at the rival pool by construction.
/// @dev The one thing a permissionless `initialize` CAN do to a mined-but-unbound hook is bind
/// it first, to a key of the attacker's choosing. That is a griefing DoS on one mined address
/// and never a compromise: the factory's own `initialize` then reverts `AlreadyInitialized`
/// and the currency is opened against a freshly mined hook instead.
contract ssAMMHook is BaseCustomCurve {
    using CurrencySettler for V4Currency;
    using SafeCast for uint256;

    error ZeroAmplification();
    error NoLiquidityToAdd();
    error InsufficientShares();
    error UnsupportedDecimals(address token, uint8 tokenDecimals);
    /// @notice `bindCurrency` was called a second time. One core, one id, once.
    error AlreadyBound();
    /// @notice `bindCurrency` was called by someone other than the address that initialized this
    /// hook's pool. That address is the factory registering the currency, which opens the pool and
    /// binds the hook in the same `createCurrency`.
    error NotInitializer();
    /// @notice A door only the core may call was called by someone else: the rent settlement, and
    /// every liquidity entry (D115). An unbound hook refuses here too, since its `core` is zero and
    /// no caller is the zero address, so no share can move before the hook knows whom to ask for
    /// the rent accumulator.
    error NotCore();
    /// @notice The hook was asked to run a PoolManager callback. It never opens a lock (D104,
    /// D115): every liquidity entry runs inside the lock VifiKeeper already holds, so there is no
    /// callback this contract could be waiting for.
    error NoUnlock();
    /// @notice `removeLiquidity` was called before the owner's commitment lock ran out.
    /// @param unlockAt The first timestamp at which the owner's pending shares can be withdrawn.
    error CommitmentLocked(uint256 unlockAt);
    error InsufficientReserves();
    error SwapAmountTooLarge();
    error SwapAmountTooSmall();
    error InvariantNotRestored();
    error InsufficientInitialLiquidity();
    error ShareRecipientNotAnAddress(bytes32 userInputSalt);

    /// @dev The largest amount either leg of a swap may carry, in token units AND in WAD.
    /// `amountSpecified` is free input, and v4 settles in `int128`, so nothing above this can
    /// be paid whatever the curve says. The WAD half is the one that does real work: a 6-dp
    /// leg scales up by 1e12 on the way in, so an amount that fits a token-unit `int128` can
    /// still overflow the SCALING itself -- measured, an exact-input swap of 1e70 fiat units
    /// reverts `Panic(0x11)` from `_toWad` with this bound removed, which is exactly the
    /// anonymous failure an unpriceable trade must not produce.
    // forge-lint: disable-next-line(unsafe-typecast) , type(int128).max is a compile-time constant (2**127-1) that fits uint128 and uint256 exactly
    uint256 internal constant MAX_SWAP_AMOUNT = uint256(uint128(type(int128).max));

    /// @dev The most wei `_solveReserve` may add to a solved reserve before it gives up and
    /// reverts. `d` is increasing in both its reserves, so the correction always terminates on
    /// its own -- this is a gas cap and a backstop, not a correctness knob, and past it the
    /// swap fails loudly rather than settling on an invariant it did not restore. The measured
    /// worst over 320_000 sampled trades (A from 1 to 10_000, reserves 1e3 to 1e27 WAD, skew to
    /// 1e24:1) is TWO; this carries one wei of headroom over that.
    /// @dev Re-measured against the regime the deep walks actually live in, since a uniform
    /// sample over that whole grid draws `A = 1` once in ten thousand: 120_000 trades with `A`
    /// in 1..8, both legs 18 dp, and an exact-input trade against near-balanced reserves of
    /// 1e18 to 1e23 WAD split 20.9% / 78.9% / 0.152% across walk depths 0 / 1 / 2, with
    /// nothing at 3 or beyond. The bound's own liveness is measured too, by mutation: at 1
    /// `test_swap_correctsMoreThanOneWeiWhenTheSolverNeedsIt` reverts `InvariantNotRestored`;
    /// at 2 the whole suite is green. So 3 is one wei clear of the deepest walk any test
    /// drives, and `InvariantNotRestored` is unreached at it -- see `_solveReserve`.
    uint256 internal constant MAX_RESERVE_CORRECTION = 3;

    /// @dev The gap between USDC's 6 decimals and WAD, which the rent accounting carries because
    /// `MetaVifi`'s accumulator is in WAD dollars per share. Declared rather than imported: the core
    /// imports this file, so this file cannot import it back.
    uint256 internal constant USDC_TO_WAD = 1e12;

    /// @dev The transient slot of `movedThisTransaction` (#234). One flag, not a map: the hook
    /// serves one currency, so the flag is already per currency.
    bytes32 internal constant MOVED_SLOT = keccak256("vifi.ssAMMHook.moved");

    /// @notice `A^ss` for this pool, registration-fixed.
    uint256 public immutable amplification;

    /// @notice Canon's commitment lock `tau`, seconds (D117): how long a Guarantor's shares stay
    /// pool-active after they ask to leave. Registration-fixed like `amplification`, and part of the
    /// initcode the CREATE2 miner hashes for the same reason.
    uint256 public immutable commitmentLock;

    /// @dev `10 ** (18 - decimals)` per leg, frozen when the pool bound itself. Packed into one
    /// slot: `wadScale` refuses a leg wider than WAD, so a scale is at most `1e18`, inside `uint64`.
    uint64 internal wadScale0;
    uint64 internal wadScale1;

    /// @dev Both legs in TOKEN units -- never WAD. FT is 18 dp and the fiat leg 6, and
    /// conflating the two is the decimal bug this design has already hit twice.
    /// @dev Packed into one slot, since every swap reads and writes both. A `uint128` leg holds
    /// about 3.4e38 token units, far beyond any currency's 18-dp supply; a write that would exceed
    /// it reverts through `toUint128` rather than truncating the ledger.
    uint128 internal reserve0;
    uint128 internal reserve1;

    /// @notice The G-book's total claim on the pool, `S_G` summed over its holders.
    uint256 public totalShares;

    /// @notice One account's claim. The Issuer's row is `S_G`.
    mapping(address => uint256) public shares;

    /// @notice The core this hook reports rent to, and the currency it is the G-book of. Written
    /// once by `bindCurrency`, during `createCurrency`.
    /// @dev A BINDER AND NOT A CONSTRUCTOR ARGUMENT, deliberately. `A^ss` is part of the initcode
    /// the CREATE2 miner hashes, so a constructor argument would move the mined address and with it
    /// `Deploy.minessAMMHook`, `03_PrepareCurrency` and the factory's own hook check -- a lot of
    /// surface disturbed for a property the binder gives too.
    address public core;
    bytes32 public currencyId;

    /// @notice The address that initialized this hook's pool, the only one `bindCurrency` admits.
    /// Written once by `_beforeInitialize`, which the base already makes one-shot.
    address public initializer;

    /// @notice Canon's per-holder rent debt `d_i` and the rent already earned but not yet paid, both
    /// in WAD DOLLARS -- the accumulator's own unit, since a 6-dp numerator over a WAD-scale share
    /// count floors to zero. The conversion to USDC happens once, at the payout.
    /// @dev THE DEBT LIVES HERE AND THE ACCUMULATOR LIVES IN THE CORE, and each write is where that
    /// contract is already writing: `a_B` moves on the fee path, which is the core's, and `d_i`
    /// moves when a share balance moves, which is this contract's. The alternative -- the core
    /// holding `d_i` and this hook calling it on both paths -- puts the writes in the core's storage
    /// and makes the core carry a hook-to-id reverse mapping it does not have.
    /// @dev THE CHECKPOINT IS IN THIS CONTRACT, AT EVERY PLACE AN ACTIVE ROW MOVES: `_mint`,
    /// `requestRemoveLiquidity` and `claimBook`. Those are the only three, since the pending release
    /// moves no active row, so no route to a share change can skip it.
    /// @dev PENDING IS CREDITED RATHER THAN THE DEBT MERELY RE-BASED, and D96 is why. Canon makes
    /// rent status-invariant -- live rent while active, residual rent after termination -- and a
    /// Guarantor who burns their whole position through `claimBook` before claiming would otherwise
    /// lose every unclaimed dollar of it: at zero shares `g_i * a_B - d_i` is zero at best. The
    /// pending balance is what makes the rent survive the position.
    mapping(address => uint256) public rentDebtOf;
    mapping(address => uint256) public rentPendingOf;

    /// @notice Canon's pending class (`core-maths.md:514`): shares an owner has asked to withdraw.
    /// They have left `totalShares`, so they earn no rent, and they still own their slice of the
    /// reserves until `removeLiquidity` pays it out after `unlockAt`.
    mapping(address => uint256) public pendingShares;

    /// @notice When an owner's pending shares become withdrawable. A second request restarts it.
    mapping(address => uint256) public unlockAt;

    /// @notice The pending class summed over its owners. Share pricing and pro-rata payouts use
    /// `totalShares + totalPending`, since pending shares still own reserves (D118).
    uint256 public totalPending;

    /// @dev `BaseHook`'s own constructor runs first and validates that this contract's address
    /// really does encode `getHookPermissions`, so `ZeroAmplification` fires only at a mined
    /// address. That ordering is not worth fighting: `_a` is part of the initcode the miner
    /// hashes, so a different `A` is a different mined address either way.
    /// @dev `_commitmentLock` is not bounded here. `ViFiFactory` refuses a hook whose lock is under
    /// `SSAMM_MIN_COMMITMENT_LOCK` at registration, which is where a hook becomes a currency's.
    constructor(IPoolManager _poolManager, uint256 _a, uint256 _commitmentLock) BaseHook(_poolManager) {
        if (_a == 0) revert ZeroAmplification();
        amplification = _a;
        commitmentLock = _commitmentLock;
    }

    /// @dev Binds the pool and freezes the decimal scale of both its legs, once and forever.
    /// The base half of this reverts `AlreadyInitialized` on any second key
    /// (`BaseCustomAccounting.sol:320`), which is what makes the hook single-pool.
    /// @dev Both scales are read into locals BEFORE anything is written, and the base's
    /// binding runs between the reads and the writes. Each `wadScale` calls out to a token
    /// this contract has never seen, so no half-written configuration may be observable while
    /// one is outstanding -- a pool published with its second leg still scaling to zero prices
    /// every trade against it wrong. Reading first means an observer inside either
    /// `decimals()` sees an unbound hook with both scales at zero, which is the truth.
    /// @dev Frozen rather than read per call: the factor is a property of the token, one
    /// external call is enough, and a leg whose `decimals()` moved underneath a live pool
    /// would silently re-scale reserves already deposited.
    function _beforeInitialize(address sender, PoolKey calldata key, uint160 sqrtPriceX96)
        internal
        override
        returns (bytes4)
    {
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

    /// @dev The deposit quote AND the reserve half of the ledger. Both amounts are taken
    /// exactly as offered -- this is a stableswap, so an imbalanced pair is priced rather than
    /// refused or trimmed to a ratio.
    /// @dev The first deposit mints `D` itself, which at balanced reserves is exactly the two
    /// legs summed in WAD. Every later deposit is pro-rata on `D`:
    /// `shares = (totalShares + totalPending) * (D_after - D_before) / D_before`. Pro-rata on the SUM of the
    /// legs would be a different rule -- it would pay the same for a skewed deposit as for a
    /// balanced one of equal size, which is value the pool did not receive.
    /// @dev Rounding floors, so the residue stays with the pool rather than with the
    /// depositor.
    /// @dev The reserves are written HERE rather than in `_mint`, and that is the FRE-PI
    /// ordering the base leaves us: `BaseCustomAccounting.addLiquidity` calls this, then
    /// `_modifyLiquidity` (which pulls both legs), then `_mint`. Effects that must not be
    /// observable as half-applied by a hostile leg's `transferFrom` therefore have to land
    /// before the pull, not after it.
    /// @dev The first deposit is additionally short `SSAMM_MINIMUM_LIQUIDITY` (see the
    /// constant's own comment for what that does and does not defend against). `totalShares`
    /// still ends up at `dAfter` -- the lock is a split of the first mint, not a reduction of
    /// it.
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
        // Pending shares still own reserves, so a joiner is priced against the whole supply that
        // owns `dBefore`, not against `S_G` alone (D118). Pricing against `S_G` would hand the
        // joiner a slice of the pending owners' reserves.
        uint256 supply = totalShares + totalPending;
        if (supply == 0) {
            if (dAfter <= SSAMM_MINIMUM_LIQUIDITY) revert InsufficientInitialLiquidity();
            sharesMinted = dAfter - SSAMM_MINIMUM_LIQUIDITY;
        } else {
            uint256 dBefore = ssAMMMath.d(_toWad(true, r0), _toWad(false, r1), a);
            // D is strictly increasing in both reserves, so `dAfter > dBefore` holds for any
            // deposit large enough to move it past Newton's 1-wei tolerance. Written as a
            // comparison rather than as a bare subtraction so a deposit too small to move it
            // reverts by name instead of underflowing.
            sharesMinted = dAfter > dBefore ? Math.mulDiv(supply, dAfter - dBefore, dBefore) : 0;
        }
        if (sharesMinted == 0) revert NoLiquidityToAdd();

        reserve0 = (r0 + amount0).toUint128();
        reserve1 = (r1 + amount1).toUint128();
        _markMoved();
    }

    /// @dev The share half of the ledger, run after the base's external call. A leg whose
    /// `transferFrom` runs code cannot re-enter a liquidity door: every liquidity entry admits only
    /// the core, the core admits its liquidity doors only from the bound VifiKeeper, and every
    /// VifiKeeper entry opens a lock of its own, which reverts `AlreadyUnlocked` inside the one this
    /// transfer runs in (`v4-core/src/PoolManager.sol:105`). The core's shared `nonReentrant` guard
    /// on `addLiquidity`, `removeLiquidity` and `claimBook` refuses the same re-entry again.
    /// @dev IT CAN STILL SWAP THIS POOL. While the keeper's lock is open, any contract may call
    /// `PoolManager.swap` without a lock of its own, so a hostile leg can swap the ssAMM between
    /// `_getAmountIn` (reserves already written) and here (shares not yet credited). That moves no
    /// value: the shares were priced in `_getAmountIn`, and a swap conserves `D`, so what those
    /// shares own is the same with or without it.
    /// @dev The core always PAYS; the owner is `userInputSalt` (D115). The core holds the legs for
    /// the length of one call and the owner VifiKeeper named must end up holding the shares, and
    /// this ledger has no transfer and no admin move, so a claim credited to the wrong address is
    /// stranded for good.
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

        // AND THE DEBT IS RE-BASED ON THE NEW BALANCE, which is what stops a Guarantor who mints
        // after an accrual collecting rent that accrued before they held anything -- other
        // Guarantors' money. `_checkpointRent` above has already banked what the OLD balance earned.
        rentDebtOf[to] = Math.mulDiv(shares[to], index, 1e18);
    }

    /// @notice Binds this hook to the core it reports rent to and the currency it is the G-book of.
    /// Called once, by the factory, inside `createCurrency`.
    /// @dev ONE-SHOT AND CALLER-ANCHORED: only the address that initialized this hook's pool may
    /// bind (`NotInitializer`), and a second call is refused whoever makes it (`AlreadyBound`). The
    /// factory initializes the pool and binds the hook inside the same `createCurrency`, so the
    /// initializer is the factory; the anchor is recorded by `_beforeInitialize` rather than read
    /// off `core_`, which is caller-supplied and could name a fake core reporting any factory.
    /// @dev WHAT IS LEFT is the pre-existing initialize grief the contract header describes: a
    /// stranger who initializes a key naming a mined-but-unbound hook first becomes its initializer
    /// and strands that hook, so the currency is opened on a freshly mined one. It is a DoS on one
    /// mined address, never a compromise. There is no re-binding, for
    /// `MetaVifi`'s own pointer reason -- a hook that could be re-pointed could have its rent
    /// accounting redirected to a core that knows nothing about the shares it holds.
    /// @param core_ The `MetaVifi` this pool's currency lives in.
    /// @param id The currency id, `keccak256(bytes(currencyName))`.
    function bindCurrency(address core_, bytes32 id) external {
        if (core != address(0)) revert AlreadyBound();
        if (msg.sender != initializer) revert NotInitializer();
        core = core_;
        currencyId = id;
    }

    /// @notice Settles one holder's rent: credits what their shares have earned, zeroes the pending
    /// balance and re-bases the debt. Returns what the core owes them.
    /// @dev THE CORE'S TO CALL AND NOBODY ELSE'S, because it zeroes a balance against a payment only
    /// the core can make. A permissionless version would let anyone throw away a holder's rent.
    /// @param holder The Guarantor being paid.
    /// @return owed The dollars the core owes them, USDC 6 dp.
    function settleRent(address holder) external returns (uint256 owed) {
        if (msg.sender != core) revert NotCore();

        uint256 index = _rentIndex();
        uint256 owedWad = rentPendingOf[holder] + _earnedSince(holder, index);

        // THE PAYOUT FLOORS TO 6 dp AND THE REMAINDER STAYS WITH THE HOLDER, rather than being
        // dropped into the bucket. The accumulator carries WAD dollars because a 6-dp numerator over
        // a WAD-scale share count floors to zero, so every claim would otherwise round away up to a
        // cent of somebody's rent -- and the rent is a stream, so that residue recurs.
        owed = owedWad / USDC_TO_WAD;
        rentPendingOf[holder] = owedWad - owed * USDC_TO_WAD;
        rentDebtOf[holder] = Math.mulDiv(shares[holder], index, 1e18);
    }

    /// @notice What `holder` could claim right now, without moving anything.
    function claimableRent(address holder) external view returns (uint256) {
        if (core == address(0)) return 0;
        return (rentPendingOf[holder] + _earnedSince(holder, _rentIndex())) / USDC_TO_WAD;
    }

    /// @dev The accumulator, read from the core. It is the only thing this hook asks the core for,
    /// and it is a `view` -- the writes it drives are all local.
    function _rentIndex() internal view returns (uint256) {
        return IRentIndex(core).rentIndex(currencyId);
    }

    /// @dev Canon's `g_i * a_B - d_i` for one holder at a given index: what their CURRENT shares
    /// have earned since their debt was last re-based. Clamped at zero rather than subtracting into
    /// a panic, because a re-base after a burn can leave the debt above the earned figure by the
    /// rounding of one `mulDiv`.
    function _earnedSince(address holder, uint256 index) internal view returns (uint256) {
        uint256 earned = Math.mulDiv(shares[holder], index, 1e18);
        uint256 debt = rentDebtOf[holder];
        return earned > debt ? earned - debt : 0;
    }

    /// @dev The checkpoint, run IMMEDIATELY BEFORE a balance moves: everything the old balance has
    /// earned becomes pending, so the change cannot reprice it. The caller re-bases the debt after
    /// the move with the same index, which is why the index is returned rather than read twice.
    /// @dev It needs no bound check of its own: every caller is behind `_onlyCore`, and an unbound
    /// hook's `core` is zero, which no caller can be.
    function _checkpointRent(address holder) internal returns (uint256 index) {
        index = _rentIndex();
        uint256 earned = _earnedSince(holder, index);
        if (earned != 0) rentPendingOf[holder] += earned;
    }

    /// @dev The core gate every liquidity entry takes (D115). The core admits these doors only
    /// from the VifiKeeper address its one-shot `setKeeper` bound (D112), and VifiKeeper names the
    /// owner as its own caller, so an owner is always the account that asked, except at genesis,
    /// where `VifiKeeper.createCurrency` names the Issuer.
    function _onlyCore() internal view {
        if (msg.sender != core) revert NotCore();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Guarantor liquidity                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Deposits both legs for shares credited to the owner in `userInputSalt`. Only the
    /// core may call it, inside a lock that is already open (D115).
    /// @dev The base's body runs unchanged behind the gate: the deadline, the "is this pool open"
    /// read, `_getAmountIn`, the settlement in `_modifyLiquidity`, `_mint`, and the slippage check.
    /// The core is the payer, so it approves this hook for the exact legs before the call.
    /// @dev The owner is checked up front, before either leg is pulled, so a malformed salt is
    /// refused as a requirement rather than after the settlement.
    function addLiquidity(AddLiquidityParams calldata params) public payable override returns (BalanceDelta delta) {
        _onlyCore();
        _shareRecipient(params.userInputSalt);
        return super.addLiquidity(params);
    }

    /// @notice Canon's Guarantor cooldown (`core-maths.md:514`): settles the owner's rent, moves
    /// `sharesOut` of their shares out of `S_G` into their pending balance and starts `tau`.
    /// @dev The shares leave `totalShares` here, so they stop earning rent at once and the rent per
    /// remaining share rises (canon's backfill incentive, `:539`). They stay in the pool's supply
    /// through `totalPending`, so they keep owning their slice of the reserves, and whatever the
    /// pool earns meanwhile, until `removeLiquidity` pays them out.
    /// @dev A second request adds to the pending balance and restarts `tau` for all of it, so a
    /// Guarantor cannot keep one old request open and slip new shares out through it early.
    /// @param owner The Guarantor, named by VifiKeeper as its own caller.
    /// @param sharesOut Active shares to move to pending, at most the owner's row.
    /// @return unlocksAt When the owner's pending shares become withdrawable.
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

        // The debt re-bases onto the shares still active, as `_mint` does: what the moved shares
        // earned is already in `rentPendingOf`, and they earn nothing from here on.
        rentDebtOf[owner] = Math.mulDiv(shares[owner], index, 1e18);
    }

    /// @notice Canon's release (`core-maths.md:515`): pays the owner in `userInputSalt` the pro-rata
    /// slice of both reserves their pending shares own, once `tau` has run.
    /// @dev IT PAYS THE WHOLE PENDING BALANCE AND DOES NOT READ `params.liquidity`. The amount was
    /// fixed at the request, and a partial release would only leave the rest waiting on nothing.
    /// @dev No rent moves here: it settled at the request (`:515`).
    /// @dev FRE-PI: the reserve and share ledgers move before the payout. The slippage bounds are
    /// the base's, in key order.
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

        delta = _moveLegs(-amount0.toInt128(), -amount1.toInt128(), owner);
        if (amount0 < params.amount0Min || amount1 < params.amount1Min) revert TooMuchSlippage();
    }

    /// @dev The pending half of the burn: the owner's pending row is paid out in full, so it and
    /// its clock clear. No rent checkpoint, since pending shares earn none.
    function _burn(RemoveLiquidityParams memory params, BalanceDelta, BalanceDelta, uint256 sharesBurnt)
        internal
        override
    {
        address owner = _shareRecipient(params.userInputSalt);
        pendingShares[owner] -= sharesBurnt;
        totalPending -= sharesBurnt;
        delete unlockAt[owner];
    }

    /// @dev The balanced unwind, and deliberately not a curve computation: a pro-rata claim on
    /// the reserves is exactly what a share is, and pricing it would let a withdrawal move the
    /// pool off its own invariant.
    /// @dev The denominator is `totalShares + totalPending`, the whole supply that owns the
    /// reserves (D118). The caller has already bounded `params.liquidity` by what the owner holds.
    /// @dev Rounding floors on both legs, so the residue stays with the remaining holders.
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
        _markMoved();
    }

    /// @notice The Guarantor's in-kind claim on the G-book after termination: burns all of the
    /// owner's shares, active and pending alike, and pays their pro-rata slice of BOTH reserves as
    /// the reserves stand, with no `tau` (D117).
    /// @dev THE CORE ADMITS IT ONLY ON A TERMINATED CURRENCY, and that gate is what keeps it from
    /// being a way round `tau` on a live one. The hook has no view of the core's lifecycle, so the
    /// check lives on the core's side of the call.
    /// @dev THE RWA LEG IS DELIVERED AS IT STANDS: no conversion, no make-whole, and no valuation
    /// of it by the protocol. A share is a pro-rata claim on the reserves, whatever the reserves
    /// have become, so if the fiat leg is a corpse token the Guarantor receives the corpse. Pricing
    /// the exit instead would move the pool off its own invariant and pay the leaver out of the
    /// holders who stayed.
    /// @dev THE RENT SURVIVES THE CLAIM. `_checkpointRent` banks what the active shares earned into
    /// `rentPendingOf` before the row moves, and a Guarantor who takes their whole book still
    /// collects it afterwards through `MetaVifi.claimRent` (D96).
    /// @dev No deadline and no slippage bound: the owner names no price, and a pro-rata claim on
    /// current reserves is not a quote, so a minimum would only let a Guarantor refuse their own
    /// book. FRE-PI: every ledger moves before the payout.
    /// @param owner The Guarantor, named by VifiKeeper as its own caller.
    /// @return amount0 The `currency0` leg paid to the owner, floored.
    /// @return amount1 The `currency1` leg paid to the owner, floored.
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
        // The debt re-bases onto the empty row, zero, and what the shares earned is already pending.
        rentDebtOf[owner] = 0;

        _moveLegs(-amount0.toInt128(), -amount1.toInt128(), owner);
    }

    /// @notice Pays out the value no live or pending share owns (#81): the claims and tokens held
    /// above the reserve ledger, and, once the locked `address(0)` row is the only owner left, the
    /// reserves too. Only the core may call it, inside a lock that is already open.
    /// @dev THE RESERVES MOVE ONLY WHEN NO GUARANTOR REMAINS. While any share is active or pending
    /// the reserves are theirs pro-rata (D118), so the sweep reaches only what sits above the
    /// ledger, which no share was ever priced against. Once only the locked row is left, it owns
    /// everything, and it can never be redeemed, so the reserves are as unowned as a donation.
    /// @dev THE ROW RESETS WITH THEM. Emptying the reserves under a standing locked row would brick
    /// the pool, since the next deposit divides by `dBefore = 0`. With both the reserves and the
    /// supply at zero, the next deposit takes the genesis branch and relocks the row, which is
    /// what `SSAMM_MINIMUM_LIQUIDITY` guards: the pool reopening while it still held value.
    /// @dev FRE-PI: the ledgers clear before either leg is paid.
    /// @param to0 The recipient of the `currency0` leg.
    /// @param to1 The recipient of the `currency1` leg.
    /// @return amount0 The `currency0` leg paid, claims and tokens together.
    /// @return amount1 The `currency1` leg paid.
    function sweep(address to0, address to1) external returns (uint256 amount0, uint256 amount1) {
        _onlyCore();
        if (totalPending == 0 && totalShares == SSAMM_MINIMUM_LIQUIDITY) {
            reserve0 = 0;
            reserve1 = 0;
            shares[address(0)] = 0;
            totalShares = 0;
        }
        PoolKey memory key = poolKey();
        amount0 = _sweepLeg(key.currency0, reserve0, to0);
        amount1 = _sweepLeg(key.currency1, reserve1, to1);
    }

    /// @dev One leg of `sweep`: the ERC-6909 claims above `reserve` are burned and taken to `to`,
    /// and any of the token held directly is transferred to it.
    function _sweepLeg(V4Currency currency, uint256 reserve, address to) internal returns (uint256 amount) {
        uint256 claims = poolManager.balanceOf(address(this), currency.toId()) - reserve;
        if (claims > 0) {
            currency.settle(poolManager, address(this), claims, true);
            currency.take(poolManager, to, claims, false);
        }
        uint256 held = currency.balanceOfSelf();
        if (held > 0) currency.transfer(to, held);
        amount = claims + held;
    }

    /// @dev `BaseCustomCurve` settles inside an `unlock` of its own. This hook never opens one
    /// (D104, D115), so the base's `unlockCallback` body runs here instead, inline, inside the
    /// lock VifiKeeper already holds. It is reached only from the base's `addLiquidity`, so the
    /// counterparty is `msg.sender`, the core, which pays both legs.
    function _modifyLiquidity(bytes memory params)
        internal
        override
        returns (BalanceDelta callerDelta, BalanceDelta feesAccrued)
    {
        (int128 amount0, int128 amount1) = abi.decode(params, (int128, int128));
        callerDelta = _moveLegs(amount0, amount1, msg.sender);
        // A custom curve carries no v4 range fees, as in the base (`BaseCustomCurve.sol:241`).
        feesAccrued = BalanceDeltaLibrary.ZERO_DELTA;
    }

    /// @dev The body of `BaseCustomCurve.unlockCallback`, with the counterparty named rather than
    /// decoded from callback data. A negative amount is a withdrawal: the hook burns its ERC-6909
    /// claim and the PoolManager pays `counterparty` the token. A positive amount is a deposit:
    /// `counterparty` pays the PoolManager with `transferFrom` and the hook takes the claim. Every
    /// settle has its take, so the hook's own deltas net to zero inside the caller's lock.
    /// @return delta The legs as the caller sees them: positive received, negative paid.
    function _moveLegs(int128 amount0, int128 amount1, address counterparty) internal returns (BalanceDelta delta) {
        PoolKey memory key = poolKey();
        int128 d0;
        int128 d1;
        if (amount0 < 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amount0 < 0 was just checked, so -amount0 is positive and within int128's magnitude
            key.currency0.settle(poolManager, address(this), uint256(int256(-amount0)), true);
            // forge-lint: disable-next-line(unsafe-typecast) , amount0 < 0 was just checked, so -amount0 is positive and within int128's magnitude
            key.currency0.take(poolManager, counterparty, uint256(int256(-amount0)), false);
            d0 = -amount0;
        }
        if (amount1 < 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amount1 < 0 was just checked, so -amount1 is positive and within int128's magnitude
            key.currency1.settle(poolManager, address(this), uint256(int256(-amount1)), true);
            // forge-lint: disable-next-line(unsafe-typecast) , amount1 < 0 was just checked, so -amount1 is positive and within int128's magnitude
            key.currency1.take(poolManager, counterparty, uint256(int256(-amount1)), false);
            d1 = -amount1;
        }
        if (amount0 > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amount0 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency0.settle(poolManager, counterparty, uint256(int256(amount0)), false);
            // forge-lint: disable-next-line(unsafe-typecast) , amount0 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency0.take(poolManager, address(this), uint256(int256(amount0)), true);
            d0 = -amount0;
        }
        if (amount1 > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , amount1 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency1.settle(poolManager, counterparty, uint256(int256(amount1)), false);
            // forge-lint: disable-next-line(unsafe-typecast) , amount1 > 0 was just checked, so the int256 widening and uint256 reinterpretation are both exact
            key.currency1.take(poolManager, address(this), uint256(int256(amount1)), true);
            d1 = -amount1;
        }
        emit HookModifyLiquidity(PoolId.unwrap(key.toId()), counterparty, d0, d1);
        delta = toBalanceDelta(d0, d1);
    }

    /// @notice Refuses every callback: this hook never unlocks (D115).
    function unlockCallback(bytes calldata) public pure override returns (bytes memory) {
        revert NoUnlock();
    }

    /// @notice The custom curve: prices one swap against this pool's own reserves. The base
    /// pays it out of them and assembles the `BeforeSwapDelta` that REPLACES v4's pricing
    /// rather than adjusting it (`BaseCustomCurve.sol:86-149`), which it has to -- the pool
    /// carries no tick liquidity for v4 to price against.
    /// @dev Returns the UNSPECIFIED leg, which is the output on an exact-input swap and the
    /// input on an exact-output one. The rule underneath both is one rule -- the hook is OWED
    /// the input and OWES the output -- and the base's mirrored sign pairs are what leave v4 a
    /// zero-amount swap to run.
    /// @dev `f^ss = 0`, so `_getSwapFeeAmount` is zero and there is no fee term anywhere.
    /// @dev `params.sqrtPriceLimitX96` is ACCEPTED AND IGNORED, and cannot be otherwise here.
    /// The hook zeroes the swap amount, and `Pool.swap` returns on a zero amount BEFORE it
    /// validates the limit, so the field never reaches the code that would enforce it. A
    /// caller therefore gets NO slippage protection from it: protection has to come from the
    /// router's own `amountOutMinimum`. Enforcing the limit in here would be a second slippage
    /// mechanism competing with that one, against a price the pool's own slot0 no longer
    /// tracks -- the curve is the hook's reserves, and nothing moves slot0 when they move.
    /// @dev A trade the curve cannot price reverts from wherever it failed, deliberately.
    /// `ssAMMMath` names `DidNotConverge` (extreme skew, which Curve's own solver shares) and
    /// `OutOfDomain` (an unrepresentable pair) precisely so a caller can tell an unpriceable
    /// trade from a defect, and both reach the router intact inside v4's `WrappedError`.
    /// Re-labelling them here as one "unpriceable" error would throw that distinction away and
    /// hide a real bug behind the same selector as a legitimate no-route. What the hook refuses
    /// itself is only what would otherwise reach `ssAMMMath` as arithmetic rather than as a
    /// curve: an empty pool, a trade that would empty a leg, an amount larger than v4's own
    /// `int128` settlement, and an exact output too small to charge for.
    /// @dev AN EXACT INPUT THAT PRICES TO NOTHING SETTLES AT ZERO, it is not refused. The pool
    /// keeps the input and pays no output, which costs the pool nothing; whether a trade that
    /// returns nothing is worth sending is the swapper's question, answered by its router's
    /// `amountOutMinimum` (#101). Only the exact-output cliff below stays refused, because there
    /// the pool would hand over output for no input.
    function _getUnspecifiedAmount(SwapParams calldata params) internal override returns (uint256) {
        bool zeroForOne = params.zeroForOne;
        (uint256 rIn, uint256 rOut) = zeroForOne ? (reserve0, reserve1) : (reserve1, reserve0);
        if (rIn == 0 || rOut == 0) revert InsufficientReserves();

        (uint256 amountIn, uint256 amountOut) = _quote(zeroForOne, rIn, rOut, params.amountSpecified);

        // The input leg can outgrow `uint128`, so it is cast checked. The output leg only shrinks
        // from a `uint128` reserve, so its cast cannot truncate.
        uint128 newIn = (rIn + amountIn).toUint128();
        // forge-lint: disable-next-line(unsafe-typecast) , rOut - amountOut is at most rOut, itself a uint128
        uint128 newOut = uint128(rOut - amountOut);
        (reserve0, reserve1) = zeroForOne ? (newIn, newOut) : (newOut, newIn);
        _markMoved();

        return params.amountSpecified < 0 ? amountOut : amountIn;
    }

    /// @dev `f^ss` is fixed at zero, so the hook charges the curve's price and nothing
    /// on top of it.
    function _getSwapFeeAmount(SwapParams calldata, uint256) internal pure override returns (uint256) {
        return 0;
    }

    /// @dev The curve, both ways round: returns the pair `(amountIn, amountOut)` in TOKEN
    /// units whichever of the two `amountSpecified` named. `d` is solved from the reserves as
    /// they stand, so every swap prices against the pool's own current invariant.
    /// @dev Rounding favours the pool on both branches -- the output it pays floors, the input
    /// it charges ceils -- so the residue of the 1e12 between an 18-dp and a 6-dp leg stays
    /// with the liquidity rather than with the swapper. That is also why a round trip through
    /// the pair returns strictly less than it sent, with `f^ss = 0` and no fee anywhere.
    function _quote(bool zeroForOne, uint256 rIn, uint256 rOut, int256 amountSpecified)
        private
        view
        returns (uint256 amountIn, uint256 amountOut)
    {
        // forge-lint: disable-next-line(unsafe-typecast) , MAX_SWAP_AMOUNT is bounded by type(int128).max (line 131), well within int256's positive range
        if (amountSpecified > int256(MAX_SWAP_AMOUNT) || amountSpecified < -int256(MAX_SWAP_AMOUNT)) {
            revert SwapAmountTooLarge();
        }
        bool exactInput = amountSpecified < 0;
        // The specified leg is the INPUT on an exact-input swap and the OUTPUT on an
        // exact-output one, so it is `currency0` exactly when those two flags agree.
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
            // `y` is strictly decreasing in `x`, so a solved curve cannot put the new output
            // reserve above the old one. Written as a comparison rather than as a bare
            // subtraction so a solver that did would revert by name instead of underflowing.
            amountOut = _fromWad(!zeroForOne, newOutWad < rOutWad ? rOutWad - newOutWad : 0, false);
            // Only reachable by draining the output leg to under one of its own token units;
            // refused because a leg at zero leaves a pool `d` can no longer be solved for.
            if (amountOut >= rOut) revert InsufficientReserves();
        } else {
            // forge-lint: disable-next-line(unsafe-typecast) , the else arm of exactInput = amountSpecified < 0, so amountSpecified >= 0 here
            amountOut = uint256(amountSpecified);
            // Checked BEFORE the curve: `y` goes to zero only as `x` goes to infinity, so the
            // whole leg has no finite price, and `y(0, ...)` divides by zero rather than
            // saying so.
            if (amountOut >= rOut) revert InsufficientReserves();
            uint256 newInWad = _solveReserve(rOutWad - specifiedWad, dInvariant, a);
            amountIn = _fromWad(zeroForOne, newInWad > rInWad ? newInWad - rInWad : 0, true);
            // An output too small to charge for would otherwise be handed over free.
            if (amountIn == 0) revert SwapAmountTooSmall();
            if (amountIn > MAX_SWAP_AMOUNT) revert SwapAmountTooLarge();
        }
    }

    /// @dev The counter-reserve on the curve, rounded so the residue stays with the POOL.
    /// @dev `ssAMMMath.y` closes to within one wei of a root that is irrational, and its
    /// recurrence floors at every step, so its answer lands BELOW that root about seven times
    /// in ten (measured, 3_000 sampled trades). Below the root is the swapper's side of it:
    /// on an exact-input swap the output leg is left short and the swapper is paid a sub-wei
    /// too much, on an exact-output swap the input leg is short and it is charged a sub-wei
    /// too little. Either way `D` falls. The rule that the residue stays protocol-side binds
    /// whatever this POC relaxes about style, and one wei against a 1e21 reserve is immaterial
    /// in size and entirely material in direction -- it is the class of error that compounds.
    /// @dev The correction is DERIVED rather than applied flat. It raises the solved reserve
    /// only while the pool's own invariant is actually short, so the three trades in ten whose
    /// solve already landed on or above the root are charged nothing; a blanket wei would tax
    /// those, and would still be a wei short of the seven sampled trades in a thousand where
    /// `y` lands two wei under the root. The test for shortness is `ssAMMMath.d` on the
    /// candidate pair, which is the invariant in the terms the contract itself keeps it.
    /// @dev The loop re-checks after every wei rather than trusting the first, because one wei
    /// is NOT always enough to satisfy that test either: at low `A` and heavy skew, roughly
    /// four sampled trades in ten thousand need a second, and
    /// `test_swap_correctsMoreThanOneWeiWhenTheSolverNeedsIt` is one of them.
    /// `MAX_RESERVE_CORRECTION` bounds the walk, and past it `InvariantNotRestored` refuses
    /// the swap rather than letting it settle on an invariant this did not restore.
    /// @dev That revert is UNREACHED at the shipped bound and must not be read as if a test
    /// defended it. No input has been found needing a fourth wei -- the two measurements on
    /// `MAX_RESERVE_CORRECTION` above, 440_000 sampled trades between them, top out at two --
    /// and no test in the suite drives it. It is live code rather than dead: lowering the
    /// bound to 1 makes `test_swap_correctsMoreThanOneWeiWhenTheSolverNeedsIt` revert with
    /// this selector, measured. The walk's depth is `y`'s terminal error in wei -- bounded by
    /// its `within1` termination and one floor per step, so about two -- plus up to one more
    /// from `d`'s own one-wei convergence tolerance wherever `dD/dy` is near 1. Both bounds
    /// are arguments about a tail, not a wall: they say a fourth wei is very unlikely, never
    /// that it cannot happen. A guard over a tail has to be a revert, because the alternative
    /// is an under-corrected swap settling silently -- the leak this function exists to close.
    /// @dev Direction-agnostic on purpose: `ssAMMMath` solves a curve and has no notion of a
    /// swapper, and `d` is symmetric in its two reserves, so this reads the same whichever leg
    /// was solved for. Only `_quote` knows which one is the output.
    function _solveReserve(uint256 known, uint256 dInvariant, uint256 a) private pure returns (uint256 solved) {
        solved = ssAMMMath.y(known, dInvariant, a);
        // A leg solved to nothing is not a reserve pair `d` can be asked about -- it divides by
        // each of them -- so it is handed back untouched for the caller's own
        // `InsufficientReserves` to name. Reachable: `y` floors to zero once the input reserve
        // passes `sqrt(D^3 / 4 A n^n)`, which is inside `MAX_SWAP_AMOUNT`.
        if (solved == 0) return 0;
        // Re-checked after EVERY wei rather than once. One is usually enough and is sometimes
        // two; a single unverified bump would under-correct silently, which is the same leak
        // in a smaller size. `d` is asked about the CANDIDATE pair, so it can exhaust its own
        // budget where that pair is extreme: a trade draining more than ~99.99% of a leg
        // reverts `DidNotConverge` rather than settling. That is the fail-closed posture
        // `_getUnspecifiedAmount` documents, reached one level down.
        for (uint256 added = 0; added <= MAX_RESERVE_CORRECTION; added++) {
            if (ssAMMMath.d(known, solved, a) >= dInvariant) return solved;
            solved++;
        }
        revert InvariantNotRestored();
    }

    /// @dev The owner a liquidity entry acts for: who `_mint` credits and whose pending row a
    /// removal pays. `BaseCustomCurve` never reads `userInputSalt`: neither `_getAddLiquidity`
    /// (`BaseCustomCurve.sol:55-63`) nor its `unlockCallback` (`:179-242`) touches it, because a
    /// custom curve has no v4 tick position for a salt to distinguish. So the field is free
    /// here, and carrying the owner in it is what lets the core pay for shares an owner ends up
    /// holding without this hook adding an entry point the base does not have (D115).
    /// @dev The owner is never `msg.sender`, which is always the core. Zero is refused, since the
    /// core always names an owner and a claim credited to the zero address could never be spent.
    /// A salt with bits above the bottom 160 is refused rather than truncated, since silently
    /// crediting `bytes32("...")` masked down to an address would strand the claim the same way.
    function _shareRecipient(bytes32 userInputSalt) private pure returns (address) {
        if (userInputSalt == bytes32(0) || uint256(userInputSalt) > type(uint160).max) {
            revert ShareRecipientNotAnAddress(userInputSalt);
        }
        return address(uint160(uint256(userInputSalt)));
    }

    /// @dev Token units -> WAD, and with `_fromWad` below the ONE place in this contract where
    /// the decimal gap is crossed. `ssAMMMath` is WAD-native and asset-blind; the reserves are
    /// token units; two independent conversions of an 18-dp / 6-dp pair is precisely the
    /// defect that produced two separate zero-leg bugs in this design's predecessor, so every
    /// call site goes through here rather than scaling inline.
    function _toWad(bool isCurrency0, uint256 amount) private view returns (uint256) {
        return amount * (isCurrency0 ? wadScale0 : wadScale1);
    }

    /// @dev WAD -> token units, the inverse of `_toWad` through the same stored factor: v4
    /// settles in token units, so the curve's answer has to come back down. `roundUp` is the
    /// caller's to choose because the direction that favours the pool differs by leg -- the
    /// output the pool pays rounds DOWN, the input it charges rounds UP.
    function _fromWad(bool isCurrency0, uint256 amountWad, bool roundUp) private view returns (uint256) {
        uint256 scale = isCurrency0 ? wadScale0 : wadScale1;
        return roundUp ? Math.ceilDiv(amountWad, scale) : amountWad / scale;
    }

    /// @notice Both legs of the pool, in TOKEN units, in the key's own currency order.
    function reserves() external view returns (uint256 r0, uint256 r1) {
        return (reserve0, reserve1);
    }

    /// @notice True once anything has moved this book's reserves in the current transaction: a
    /// swap, a deposit or a withdrawal.
    /// @dev The book's rwa leg is theta's numerator, so `MetaVifi`'s rule door defers a read this
    /// transaction has moved (#234). Liquidity moves set it as well as swaps: a deposit is real
    /// TVL, but a sale of FT into the book in a later lock takes the rwa back out while the
    /// depositor keeps its shares, so a deposit is half a round trip all the same.
    function movedThisTransaction() external view returns (bool) {
        return TransientSlot.tload(TransientSlot.asBoolean(MOVED_SLOT));
    }

    /// @dev Called at every write of the reserves, so no path that moves them can miss it.
    function _markMoved() private {
        TransientSlot.tstore(TransientSlot.asBoolean(MOVED_SLOT), true);
    }

    /// @notice One leg's scale factor, `10 ** (18 - decimals)`, derived live from the token.
    /// A leg wider than WAD is refused BY NAME, because `18 - decimals` would otherwise
    /// underflow into an anonymous panic.
    /// @dev Public, and not merely the private helper `_beforeInitialize` uses, because
    /// `ViFiFactory` has to know one leg's scale BEFORE the pool exists. The parity price is
    /// an ARGUMENT to `poolManager.initialize`, and that call is what runs `_beforeInitialize`
    /// and freezes `wadScales()` -- so a factory reading the frozen pair would read `(0, 0)`
    /// and divide by zero. This function is a pure function of the token's `decimals()` and
    /// does not depend on the binding, so it answers before it as well as after.
    /// @dev Exposing this derivation rather than letting the factory write its own is the
    /// point: `wadScales()`'s own note explains why one number derived in three places, with
    /// nothing checking any of them against the others, is the defect to avoid. This is that
    /// one derivation, read by both callers.
    function wadScale(V4Currency currency) public view returns (uint256) {
        address token = V4Currency.unwrap(currency);
        uint8 dec = IERC20Metadata(token).decimals();
        if (dec > 18) revert UnsupportedDecimals(token, dec);
        return 10 ** (18 - dec);
    }

    /// @notice The decimal scales this pool's two legs were FROZEN at, `10 ** (18 - dec)`
    /// each, in the key's own currency order. `(0, 0)` until the pool is initialized.
    /// @dev Exposed because `ViFiFactory` needs the same factor twice -- to price the pool at
    /// value parity and to size the Issuer's genesis seed -- and re-deriving it there from a
    /// live `decimals()` made three independent derivations of one number with nothing
    /// checking any of them against the others. The freeze is the whole point (`_beforeInitialize`
    /// says why): a leg whose `decimals()` moves would silently re-scale reserves already
    /// deposited, and a caller reading live would move with it while this contract did not.
    /// Reading it back is what turns that agreement from a comment into a fact.
    function wadScales() external view returns (uint256 scale0, uint256 scale1) {
        return (wadScale0, wadScale1);
    }
}
