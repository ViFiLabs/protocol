// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {IExtsload} from "v4-core/src/interfaces/IExtsload.sol";
import {IExttload} from "v4-core/src/interfaces/IExttload.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars} from "src/utils/Money.sol";

/// @notice External surface of the ViFi protocol core.
/// @dev Raw persistent reads are inherited from `IExtsload` and transient
/// reads from `IExttload`: one slot, a contiguous range, or an arbitrary slot
/// list. Every result is untyped and layout-dependent, so callers must decode
/// it against this ViFiCore version's published ERC-7201 layout. Slot
/// addresses and batch sizes are caller-controlled; reads cannot mutate
/// state, while an excessive batch can exhaust the caller's gas.
interface IViFiCore is IExtsload, IExttload {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Event Definitions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Emitted once, at construction, recording the governance address the core is bound to.
     * @dev Emitted by the `ViFiCore` constructor.
     * @param governance The address that will administer the protocol.
     */
    event Deployed(address indexed governance);

    // ==== User operations ====

    /**
     * @notice Records gross USDC entering and vFiat delivered by an expansion.
     * @dev Emitted by `expansion` for both the direct-mint and vpAMM-forward-swap legs
     *      (spec 3.1; event surface spec 4).
     * @param ccy       The versioned currency id.
     * @param caller    The session actor; the settlement leg, not this primitive, chooses the recipient.
     * @param amountIn  Gross USDC received before the gamma skim, 6d.
     * @param amountOut Total vFiat delivered, 18d.
     */
    event Expansion(bytes32 indexed ccy, address indexed caller, uint256 amountIn, uint256 amountOut);

    /**
     * @notice Records vFiat returned and net USDC delivered by a contraction.
     * @dev Emitted by `contraction` (spec 3.2; event surface spec 4).
     * @param ccy       The versioned currency id.
     * @param caller    The session actor; the settlement leg, not this primitive, chooses whose
     *                  vFiat burns.
     * @param amountIn  vFiat received, 18d.
     * @param amountOut USDC delivered after the terminal fee skim, 6d.
     */
    event Contraction(bytes32 indexed ccy, address indexed caller, uint256 amountIn, uint256 amountOut);

    /**
     * @notice Records a swap between synthetic fiat and one listed rwaFiat wrapper.
     * @dev Emitted by `swap` (spec 3.3; event surface spec 4). Amounts are the
     *      18d book-domain legs, not the rwaFiat wrapper's native-decimal settlement amount.
     * @param ccy      The versioned currency id.
     * @param wrapper  The listed rwaFiat wrapper's book key.
     * @param synToRwa True for synthetic-to-rwaFiat and false for rwaFiat-to-synthetic.
     * @param amountIn The input leg in the book domain, 18d.
     * @param amountOut The output leg in the book domain, 18d.
     */
    event Swap(bytes32 indexed ccy, bytes32 indexed wrapper, bool synToRwa, uint256 amountIn, uint256 amountOut);

    /**
     * @notice Records a deposit into or matured release from a Guarantor book.
     * @dev Emitted by `modifyLiquidity` (spec 3.4; event surface spec 4).
     *      `type(int256).min` requests release of every matured cooldown entry.
     * @param ccy         The versioned currency id.
     * @param wrapper     The listed wrapper whose book changed.
     * @param who         The Guarantor whose commitment changed.
     * @param sharesDelta Signed book-share amount: positive deposits, negative matured releases.
     */
    event LiquidityModified(bytes32 indexed ccy, bytes32 indexed wrapper, address indexed who, int256 sharesDelta);

    /**
     * @notice Records vFiat redeemed against the frozen rate after termination.
     * @dev Emitted by `claimLocked` (spec 7.3; event surface spec 4). When the primitive lands,
     *      its indexed actor follows `Expansion`'s session-caller ruling.
     * @param ccy     The terminated versioned currency id.
     * @param holder  The holder whose vFiat is redeemed.
     * @param fiatIn  vFiat redeemed at `lockedRate`, 18d.
     * @param usdcOut USDC delivered, 6d.
     */
    event Claimed(bytes32 indexed ccy, address indexed holder, uint256 fiatIn, uint256 usdcOut);

    /**
     * @notice Records rent collected from a Guarantor book's `bU` allocation.
     * @dev Emitted by standalone `collect` and by every forced collection inside
     *      `modifyLiquidity` or `initiateCooldown` (spec 3.4; event surface spec 4).
     * @param ccy     The versioned currency id.
     * @param wrapper The listed wrapper whose book pays the rent.
     * @param holder  The Guarantor receiving the rent.
     * @param usdcOut USDC delivered from `bU`, 6d.
     */
    event Collected(bytes32 indexed ccy, bytes32 indexed wrapper, address indexed holder, uint256 usdcOut);

    /**
     * @notice Records Guarantor shares entering cooldown and their maturity.
     * @dev Emitted by `initiateCooldown` (spec 3.5; event surface spec 4). Rent
     *      stops at emission; principal becomes releasable at `releasableAt`.
     * @param ccy          The versioned currency id.
     * @param wrapper      The listed wrapper whose book is cooling down.
     * @param holder       The Guarantor beginning the cooldown.
     * @param gShares      The amount entering cooldown, in the book's share units.
     * @param releasableAt The Unix timestamp when the principal matures.
     */
    event CooldownInitiated(
        bytes32 indexed ccy, bytes32 indexed wrapper, address indexed holder, uint256 gShares, uint64 releasableAt
    );

    // ==== Keeper and capital ====

    /**
     * @notice Records a newly accepted oracle rate for a currency.
     * @dev Emitted by `poke` (spec 3.7.1; event surface spec 4); the operation
     *      has an all-zero conservation row.
     * @param ccy     The versioned currency id.
     * @param newRate The accepted O_R rate, 1e18-scaled.
     */
    event Poked(bytes32 indexed ccy, uint256 newRate);

    /**
     * @notice Records the signed change recognized from an adapter mark.
     * @dev Emitted by `mark` (spec 3.7.2; event surface spec 4). Positive `y`
     *      books headroom through P4; negative `y` walks the P4- loss waterfall.
     * @param adapter The adapter whose position was marked.
     * @param y       Valuation change plus harvest since the prior mark, signed 18d.
     */
    event Marked(address indexed adapter, int256 y);

    /**
     * @notice Records escrow reclassified from C_U into H_U.
     * @dev Emitted by `vent` (spec 3.7.3; event surface spec 4); the move is
     *      P_R-neutral and coverage-neutral.
     * @param ccy The versioned currency id.
     * @param e   The amount reclassified, 18d.
     */
    event Vented(bytes32 indexed ccy, uint256 e);

    /**
     * @notice Records one move across the airlock's closed capital graph.
     * @dev Emitted once per element by `reallocate` (spec 3.7.4; event surface spec 4).
     * @param ccy     The versioned currency id.
     * @param passage The airlock edge traversed.
     * @param amount  The amount moved, 18d.
     */
    event Reallocated(bytes32 indexed ccy, DataTypes.Passage passage, uint256 amount);

    // ==== Vault boundary ====

    /**
     * @notice Records the signed movement of the protocol's global USDC float.
     * @dev Emitted by `putFloat` and `drawFloat` (spec 3.6; event surface spec 4).
     *      One unindexed stream reconstructs the global float time series.
     * @param delta The A_U ledger change, signed 18d: positive for `putFloat`,
     *              negative for `drawFloat`.
     */
    event FloatMoved(int256 delta);

    // ==== Lifecycle ====

    /**
     * @notice Records atomic genesis of a versioned currency and its ERC-20 proxy.
     * @dev Emitted by `registerCurrency` (spec 7.1; event surface spec 4).
     * @param ccy       The newly registered versioned currency id.
     * @param fiatProxy The CREATE2 ERC20Proxy representing its ERC-6909 claims.
     */
    event CurrencyRegistered(bytes32 indexed ccy, address fiatProxy);

    /**
     * @notice Records creation of a currency's vpAMM or one listed wrapper book.
     * @dev Emitted for every book created by `registerCurrency` (spec 7.1.1;
     *      event surface spec 4).
     * @param ccy     The versioned currency id.
     * @param wrapper The listed wrapper key, or bytes32(0) for the vpAMM.
     * @param stable  False for the currency's sole vpAMM; true for an SSAMM book.
     */
    event PoolCreated(bytes32 indexed ccy, bytes32 indexed wrapper, bool stable);

    /**
     * @notice Records a currency entering its rate-locked terminal state.
     * @dev Emitted by `terminate` or `foreclose` (spec 7.3; event surface spec 4).
     *      A purely discretionary termination has `thetaBreachedAt == 0`; every
     *      foreclosure has a nonzero breach timestamp by construction.
     * @param ccy             The terminated versioned currency id.
     * @param lockedRate      The frozen redemption rate, 1e18-scaled.
     * @param thetaBreachedAt The exit-depth-floor breach Unix timestamp, or zero.
     */
    event Terminated(bytes32 indexed ccy, uint256 lockedRate, uint64 thetaBreachedAt);

    // ==== Governance ====

    /**
     * @notice Records appointment of a rotatable protocol role.
     * @dev Emitted by `setRole` (spec 9.1; event surface spec 4); the operation
     *      has an all-zero conservation row.
     * @param role The role appointed.
     * @param who  The address now holding the role.
     */
    event RoleSet(DataTypes.Role indexed role, address who);

    /**
     * @notice Records replacement of the protocol fee parameters.
     * @dev Emitted by `setFeeParams` (spec 9.1; event surface spec 4); beta is
     *      `1 - alpha`, both values are guardrail-clamped, and conservation is unchanged.
     * @param gamma    The total swap fee, BPS.
     * @param alphaBps The alpha share of the fee, BPS.
     */
    event FeeParamsSet(uint16 gamma, uint16 alphaBps);

    /**
     * @notice Records replacement of a currency's Curator-tunable runtime parameters.
     * @dev Emitted by `setCurrencyParams` (spec 9.2; event surface spec 4);
     *      the operation has an all-zero conservation row.
     * @param ccy    The versioned currency id.
     * @param params The runtime parameter bundle defined by `DataTypes.CurrencyParams`.
     */
    event CurrencyParamsSet(bytes32 indexed ccy, DataTypes.CurrencyParams params);

    /**
     * @notice Records an adapter admitted with its fixed per-asset parameters.
     * @dev Emitted by `listAdapter` (spec 9.2; event surface spec 4); the
     *      operation has an all-zero conservation row.
     * @param adapter The admitted adapter.
     * @param params  Its admission bundle: exposure cap **6d**, haircut BPS,
     *                trust band 1e18-scaled, cadence bounds, and timelock stamp.
     *                The cap is USDC's own unit, not the ledger's 18d, because
     *                it bounds `valuationInUSDC` - see `DataTypes.AdmissionParams`.
     */
    event AdapterListed(address indexed adapter, DataTypes.AdmissionParams params);

    /**
     * @notice Records one scheduled increase of an adapter's exposure cap.
     * @dev Emitted by `stepAdapterCap` (spec 9.2; event surface spec 4); the
     *      step follows the hardcoded ramp and leaves conservation unchanged.
     * @dev **`stepAdapterCap` is unbuilt and has no ticket.** Two things it
     *      must carry when it lands, recorded here because this event is the
     *      only surface that names it today. First, `newCap` is **6d**, USDC's
     *      own unit, matching `AdmissionParams.exposureCap`; a value entered at
     *      18d does not bind and the mis-set fails open. Second, stepping a cap
     *      DOWN is the protocol's only de-admission lever, and a cap below the
     *      position it bounds leaves value outside the ceiling that is supposed
     *      to bound it - so the step likely owes a reduction of the excess
     *      rather than only a number change. Neither is settled here: this PR
     *      rules what the cap means for admission and for the NAV weight on the
     *      hot path, not what de-listing does.
     * @param adapter The adapter whose cap changed.
     * @param newCap  The new exposure cap, 6d.
     */
    event AdapterCapStepped(address indexed adapter, uint256 newCap);

    /**
     * @notice Records a currency-scoped or protocol-wide pause and its automatic expiry.
     * @dev Emitted by `pause` and `pauseProtocol` (spec 9.4; event surface
     *      spec 4); the operation has an all-zero conservation row.
     * @param scope     The currency id, or bytes32(0) for a protocol-wide pause.
     * @param expiresAt The Unix timestamp when the pause expires automatically.
     */
    event PauseSet(bytes32 indexed scope, uint64 expiresAt);

    /**
     * @notice Records a pending timelocked core action vetoed by the Guardian.
     * @dev Emitted by `revokePending` inside the Guardian window (spec 9.4;
     *      event surface spec 4); the operation has an all-zero conservation row.
     * @param actionId The identifier of the revoked pending action.
     */
    event PendingRevoked(bytes32 indexed actionId);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Plan door ( flash accounting )            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Opens one flash-accounting session and calls the caller back with the supplied data.
     * @dev The caller must implement `IUnlockCallback`. The callback may invoke session-only
     *      primitives and clearing verbs; every resulting delta must be zero before the session
     *      closes or the entire call reverts. Callback data is caller-controlled and the core
     *      makes no claim about its encoding.
     * @param data The opaque bytes forwarded to `msg.sender`'s unlock callback.
     * @return result The callback's returned bytes.
     */
    function unlock(bytes calldata data) external returns (bytes memory result);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Direct door ( genesis and keepers )           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Atomically registers and opens one versioned currency (spec 7.1).
     * @dev Curator-gated, with governance as the interim superuser until #39.
     *      The admission pending row, delay, execution window, and Guardian
     *      veto land together in #46; `p` deliberately carries no `validAt`.
     *
     *      `ccy` must be non-address-shaped and `wrapper` address-shaped. All
     *      ledger amounts are 18d; `iR` and `zeta` are 1e18-scaled; fees are
     *      BPS. Genesis currently admits only the Vault leg (`uUser == 0`). It
     *      reads wrapper decimals and polls the supplied OracleGate during the
     *      call, so both external contracts are manipulation surfaces; any
     *      rejection, malformed reply, infeasible seed, or failed checkpoint
     *      reverts the entire registration with no partial state.
     * @param p The complete registration, wrapper-book, and runtime-parameter bundle.
     * @return currencyId The supplied versioned currency id, unchanged.
     * @return fiatProxy The predeployed proxy bound to the new currency.
     */
    function registerCurrency(DataTypes.RegistrationParams calldata p)
        external
        returns (bytes32 currencyId, address fiatProxy);

    /**
     * @notice Polls a currency's OracleGate and stores a newly accepted rate.
     * @dev Permissionless keeper primitive (spec 3.7.1). A gate rejection,
     *      revert, or off-ABI reply holds the last rate: it writes no Core
     *      storage and emits no event. The rate is gate- and source-controlled
     *      and must not be used as a settlement quote before acceptance. A
     *      fresh accepted print updates O_R in 1e18 scale and its Unix
     *      acceptance timestamp, which clears staleness degradation.
     * @dev The direct door holds the lock open across the gate call, so the
     *      configured gate can reach the session-interior verbs while it
     *      answers. That grants it nothing: this door is permissionless and so
     *      is `unlock`, so a hostile gate reaches the same state in one
     *      transaction without reentering, and whatever it does still faces
     *      the one checkpoint at close. The door that matters is shut the
     *      other way: the lock is taken on entry, so `poke` cannot run inside
     *      an open session and reprice it mid-flight.
     * @param ccy The registered versioned currency id whose gate is polled.
     */
    function poke(bytes32 ccy) external;

    /**
     * @notice Reclassifies reserve headroom above `RR_max` into the hub (spec 3.7.3, P5).
     * @dev Permissionless keeper entry. It fires only when `RR = S_U / S_R > RR_max` and
     *      reverts rather than doing nothing when the ceiling is not crossed. The amount is
     *      `e = S_U - floor(RR_max * S_R / 1e18)`, in 18d USD. The row lowers `S_U` by `e`
     *      and raises `H_U` by `e`, so `E_U` is unchanged. It leaves `P_R = S_F / S_R` and
     *      `rho = Y_F / X_R` unchanged by construction because it writes none of those four
     *      fields. The caller has no value-bearing input and receives no value.
     *
     *      **It is not third-party neutral, and that is accepted rather than overlooked.**
     *      `C_U` is the live funding budget the expansion primitive spends when `FR > 1`,
     *      so a due vent shortens the subsidised leg of any expansion that follows it and
     *      the next caller receives less vFiat than an unvented ledger would have paid.
     *      At `RR_max = 1e18` the buffer rests at zero and every expansion prices
     *      unsubsidised until yield or a deploy refills it. A keeper can therefore order a
     *      vent ahead of a queued expansion and change that caller's output. This is the
     *      P5 mechanism working, not a leak: the ceiling exists precisely to stop the
     *      protocol padding a repricing budget past `RR_max`, the keeper gains nothing by
     *      the reordering, and the value stays inside `E_U`. Integrators quoting an
     *      expansion must therefore treat the subsidy as a live protocol parameter and
     *      pass their own minimum-output bound, exactly as they would against any other
     *      permissionless state change.
     *
     *      `rrMax` has no production writer until `registerCurrency` / `setCurrencyParams`
     *      land in #36/#39, so this entry cannot fire in production before those tickets.
     *      The specification also applies `whenActive(ccy)`; that gate lands with #39/#54,
     *      as for the current `poke` and `mark` entries.
     * @param ccy The registered versioned currency id whose excess headroom is vented.
     */
    function vent(bytes32 ccy) external;

    /**
     * @notice Slides USD across one or more airlock passages atomically (spec 3.7.4).
     * @dev Takes the direct lock and checks the standing identities once at batch close. Amounts
     *      are 18d USD. Every move needs a registered, active, unpaused currency and the Allocator
     *      role or above: Curator and interim governance satisfy any Allocator gate, and the
     *      Guardian never does. The Owner role remains unwired until #39.
     *
     *      The defend budget bounds the headroom the Allocator commits per window, by whatever
     *      route: HubToHeadroom charges its whole amount, and HubToDepth charges the shortfall it
     *      adds to `C_U` under devaluation, so composing the two cannot deploy around the cap. Past
     *      `deployEpochCap` - itself clamped at 25% of the VFE's `E_U` - the move needs the Curator,
     *      and that escalation does not consume the Allocator budget. The window is anchored at its
     *      own first spend rather than on a calendar boundary, so no rollover admits two caps.
     *
     *      DepthToHub treats `amount` as a ceiling and emits its partial fill; every other passage
     *      executes the requested amount. HubToDepth against an empty pool parks the whole mint. An
     *      empty batch, a zero amount, or any failed move reverts.
     * @param moves Ordered airlock passages, currency ids, and requested 18d amounts.
     */
    function reallocate(DataTypes.Reallocation[] calldata moves) external;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Primitives ( spec 3.1 - 3.5 )             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Mints vFiat against USDC: the expansion primitive (spec 3.1, CM 5.1).
     * @dev Session-only and permissionless. The fee comes off the top, the remainder mints fiat
     *      at the oracle rate and redemption tokens at the funding-scaled rate, and the minted R
     *      swaps forward through the vpAMM for additional fiat; the fee splits alpha to `qU` and
     *      beta to `bU`, neither forming a delta leg. This books deltas rather than moving value:
     *      the caller owes USDC in its native 6d and is owed vFiat at 18d, and both legs must
     *      clear through the settlement verbs before the session closes. Holdings (`wF` and its
     *      `wTknF` mirror) book at take time, not here, so I2 and I9 hold only at lock close.
     *      Slippage and recipient protections are the caller's: this reverts on neither a poor
     *      rate nor a small output.
     * @param ccy The registered currency id to expand.
     * @param amountIn Gross USDC entering, in native 6d, before the fee skim.
     * @return delta The caller's position: `amount0` the USDC leg, negative in native 6d;
     *         `amount1` the vFiat leg, positive at 18d.
     */
    function expansion(bytes32 ccy, uint256 amountIn) external returns (BalanceDelta delta);

    /**
     * @notice Exits vFiat to USDC: the contraction primitive (spec 3.2, CM 5.2).
     * @dev Session-only and permissionless. The committed fiat splits at the exit quadratic
     *      into a pool leg and an exercise leg, the pool leg swaps in reverse for redemption
     *      tokens, those exercise against escrow at nominal par, and the fee skims terminally
     *      off the USD leg, alpha to `qU` and beta to `bU`, neither forming a delta leg. This
     *      books deltas rather than moving value: the caller owes vFiat at 18d and is owed
     *      USDC in its native 6d, and both legs must clear before the session closes. Holdings
     *      (`wF` and its `wTknF` mirror) unbook at settle time, not here, so I2 and I9 hold
     *      only at lock close. Rate-neutral by construction: the rate the remaining holders
     *      sit at is untouched. Slippage and recipient protections are the caller's.
     * @param ccy The registered currency id to exit.
     * @param amountIn The vFiat committed to the exit, 18d.
     * @return delta The caller's position: `amount0` the USDC leg, positive in native 6d;
     *         `amount1` the vFiat leg, negative at 18d.
     */
    function contraction(bytes32 ccy, uint256 amountIn) external returns (BalanceDelta delta);

    /**
     * @notice Trades vFiat against a wrapper's rwaFiat inside that wrapper's book (spec 3.3, CM 5.7).
     * @dev Session-only and permissionless. Prices on the StableSwap curve at the book's
     *      registration-fixed amplification, with the fee retained by the book, which is what
     *      raises the Guarantor share value. The protocol row is all zeros: no supply, escrow,
     *      bucket or NAV term moves, because both legs are user property. The vFiat leg moves
     *      between the two leaves of the circulating supply rather than in or out of it
     *      (`W_F = W^tkn_F + sum_w X^syn_F(w)`), so `W_F` is unchanged and I9 pairs the leaves
     *      at lock close. Both legs are 18d; the rwaFiat leg settles at its token's native scale.
     *      Which wrapper to route through is caller policy, never core logic, and the caller owns
     *      its own slippage bound: this reverts on neither a poor rate nor a small output.
     * @param ccy The registered currency id whose book is traded.
     * @param wrapper The listed wrapper's book key.
     * @param synToRwa True to sell vFiat for rwaFiat; false for the reverse.
     * @param amountIn The exact input leg, 18d in the book domain.
     * @return delta The caller's position: `amount0` the external rwaFiat leg, `amount1` the
     *         vFiat leg; negative is owed by the caller, positive owed to it.
     */
    function swap(bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn) external returns (BalanceDelta delta);

    /**
     * @notice Deposits two-leg liquidity into a wrapper book and mints a Guarantor commitment
     *         (spec 3.4, CM 5.7).
     * @dev Session-only and permissionless. Only the positive branch is live: a negative
     *      `sharesDelta` is the matured release and reverts until #44 lands. The commitment is
     *      priced ERC-4626-style over the book's internally tracked reserves, never `balanceOf`,
     *      and both legs round UP so an entrant never pays less than its proportional share.
     *      This books deltas rather than moving value: the caller owes both legs, at 18d, and
     *      both must clear before the session closes - there is no take, because shares mint as
     *      non-transferable book entries. The vFiat leg moves between the leaves of the
     *      circulating supply rather than in or out of it, so `W_F` is unchanged; the rwaFiat leg
     *      sits outside `S_F` entirely (I8). Crediting `who` is pure attribution and gift-safe,
     *      since a non-transferable share can only be handed to someone, never taken from them.
     *      Slippage protection is the caller's: this reverts on neither a poor share price nor a
     *      large leg, so a plan that does not bound its settle amounts can overpay.
     * @param ccy The registered currency id whose book is joined.
     * @param wrapper The listed wrapper's book key.
     * @param sharesDelta The commitment to mint, positive; negative reverts until #44.
     * @param who The address credited with the shares.
     * @return delta The caller's position: `amount0` the rwaFiat leg, `amount1` the vFiat leg,
     *         both negative because the depositor owes both.
     */
    function modifyLiquidity(bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who)
        external
        returns (BalanceDelta delta);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Settlement ( delta clearing, spec 2.1 )       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Snapshots the core's balance of an external token ahead of a transfer-in settle.
     * @dev External tokens only (USDC, rwaFiat wrappers); vFiat has no token to sync. Ungated
     *      and v4-verbatim by design: it writes only the transient synced-token pair, which dies
     *      with the transaction, so an out-of-session call is a harmless no-op rather than a
     *      threat. The v4 address(0) reset path is stripped - ViFiCore holds no native currency,
     *      so there is no native leg to reset toward.
     * @param currency The external token to snapshot, as v4's address-backed Currency.
     */
    function sync(Currency currency) external;

    /**
     * @notice Pays what the caller owes in the synced external token: credits the balance
     *         received since `sync` against the caller's negative delta.
     * @dev Session-gated (`onlyWhenUnlocked`): `_accountDelta` beneath it is ungated internal
     *      machinery, so this verb is the session boundary. Non-payable, unlike v4 - the native
     *      paths are stripped (spec 2.1) and a settle with no synced token reverts
     *      `VFC__TokenNotSynced`. Amounts are the token's NATIVE decimals (USDC 6d, rwaFiat d_i;
     *      spec 6.6) - no scaling happens here. The credit is the measured balance diff, so a
     *      fee-on-transfer token credits what arrived, not what was sent: senders of such tokens
     *      bear the fee themselves.
     * @return paid The balance diff credited, native decimals. Positive delta to msg.sender.
     */
    function settle() external returns (uint256 paid);

    /**
     * @notice Transfers out what the caller is owed in an external token.
     * @dev Session-gated (`onlyWhenUnlocked`); this verb is the session boundary over the
     *      ungated `_accountDelta`. External tokens only: a vFiat credit is realized by `mint`,
     *      never by transfer, and the type wall enforces it - this key derives from a 160-bit
     *      address, disjoint from every versioned vFiat id. Native decimals (spec 6.6). The
     *      debit books BEFORE the transfer (FRE-PI), so a reentrant callback observes the
     *      reduced delta; over-taking reverts the session at the close-assert if not repaid.
     * @param currency The external token to pay out.
     * @param to The recipient of the transfer.
     * @param amount The amount to pay out, native decimals; debits msg.sender's delta.
     */
    function take(Currency currency, address to, uint256 amount) external;

    /**
     * @notice Discharges a negative vFiat delta by burning the holder's ERC-6909 claim.
     * @dev The vFiat analog of `settle`; session-gated (`onlyWhenUnlocked`), the session
     *      boundary over the ungated `_accountDelta`. Burns under the 6909 allowance/operator
     *      surface (spec 6.3): burning from an account other than msg.sender requires that
     *      account's approval of msg.sender; the credit lands on msg.sender (the router), the
     *      claim leaves `from` - v4's exact target map. Books the holdings pair down (`wF`
     *      aggregate here, `wTknF` leaf in `_burn`; spec 5.1 write-map fn.3) and touches the
     *      currency for the close-assert: a session can span currencies no entry point can
     *      enumerate upfront, so the touched set builds per write. Amounts are 18d vFiat.
     *      The core emits the ERC-6909 `Transfer` at its own address; the currency's ERC20Proxy
     *      mirrors it as ERC-20 `Transfer(from, address(0), amount)` through the core-only
     *      `emitTransfer` hook landing with #53. One balance movement serves two audiences.
     * @param ccy The versioned currency id (spec 6.4 key space; 6909 id = uint256(ccy)).
     * @param from The claim holder burned from, under 6909 authorization.
     * @param amount The vFiat burned, 18d; credits msg.sender's delta.
     */
    function burn(bytes32 ccy, address from, uint256 amount) external;

    /**
     * @notice Realizes a positive vFiat delta by minting the ERC-6909 claim.
     * @dev The vFiat analog of `take`; session-gated (`onlyWhenUnlocked`), the session
     *      boundary over the ungated `_accountDelta`. Mints only against msg.sender's existing
     *      positive delta - an unearned mint leaves the session unsettled and the close-assert
     *      rejects it, so no registered-currency guard is needed. Books the holdings pair up
     *      (`wF` here, `wTknF` in `_mint`) and touches the currency, as `burn`. The ERC20Proxy
     *      exposes the claim as an ERC-20 (spec 6.3). Amounts are 18d vFiat. The core emits the
     *      ERC-6909 `Transfer` at its own address; the currency's ERC20Proxy mirrors it as ERC-20
     *      `Transfer(address(0), to, amount)` through the core-only `emitTransfer` hook landing
     *      with #53. One balance movement serves two audiences.
     * @param ccy The versioned currency id (spec 6.4 key space; 6909 id = uint256(ccy)).
     * @param to The recipient of the minted claim.
     * @param amount The vFiat minted, 18d; debits msg.sender's delta.
     */
    function mint(bytes32 ccy, address to, uint256 amount) external;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Returns the Vault claim's booked net asset value in 18-decimal USD.
     * @dev Sums the singleton float A_U and the seven NAV_LP ledger terms for every currency
     *      ever registered. AYC positions are not an additional summand: their haircutted value
     *      enters these buckets when booked. Every fixed-point division floors independently.
     *      Every registered VFE must satisfy S_R <= S_U; a live VFE must also have a positive
     *      denominator representable at WAD scale. Violating either ledger invariant can revert,
     *      so callers depend on registration and lifecycle transitions preserving both. Cost is
     *      O(currencies) over the append-only lifetime registry. This is a ledger valuation, not
     *      a settlement or bulk-exercise price; callers must apply the applicable Slippage Wall
     *      and use-site rounding before moving value. Token balances, native balances, and live
     *      adapter valuations do not affect this read.
     * @return The booked NAV in 18d USD; no 6d boundary conversion or rounding is applied.
     */
    function nav() external view returns (Dollars);

    /**
     * @notice Admits an AYC adapter and fixes its per-asset risk row (spec 2.4).
     * @dev PROVISIONAL on two axes, and a reviewer should weigh them apart. The **gate** stands in
     *      for spec 2.4's Curator behind a timelock and a Guardian veto, which the unbuilt modifier
     *      classes will express; the implementation's `onlyGovernance` NatSpec records that this is
     *      expected to be re-gated once the governance specification lands on docs#98. The
     *      **registry** it appends to is a separate open decision (#81), weighing a stored array
     *      against a caller-supplied list and against a running aggregate that would need no
     *      registry. `params.validAt` is accepted and deliberately unread, since the modifier that
     *      consumes it does not exist.
     *
     *      Admission is once per adapter and never undone here: the registry is append-only, so a
     *      de-admitted adapter still holding value stays in the custody sum. The exposure cap must
     *      be non-zero, because a zero cap is what marks an adapter absent from the set.
     * @param adapter The adapter being admitted; its address is its identity and its position key.
     * @param params The admission bundle fixed at listing.
     */
    function listAdapter(address adapter, DataTypes.AdmissionParams calldata params) external;

    /**
     * @notice The signed mark: books an adapter's valuation change, both directions (spec 3.7.2).
     * @dev Keeper entry, permissionless by design (D-I, "automation, not governance"): it only
     *      enforces a protocol-favorable transition, so the caller's identity is irrelevant. It
     *      keys on the adapter rather than a currency, because the adapter is the valuation source
     *      and the booking spreads across every VFE proportional to `E_U` (CM §5.5).
     *
     *      `y > 0` books as over-collateralization - `E_U' = E_U + y`, `S_U' = S_U + y`, hence
     *      `C_U' = C_U + y` - refilling the headroom (`C_U`) buffer before overflow reaches vault
     *      liquidity through `vent`. What books is the reading under the two gain ceilings
     *      below; what they defer re-presents at the next mark rather than being lost. The
     *      reserved G-50 yield-fee skim would tap here first; it is zero in the active
     *      configuration and unimplemented.
     *
     *      `y < 0` walks the three-tier seniority waterfall, and the order is the mechanism:
     *      unrecognized slack absorbs first with no bucket entry, then the Vault claim
     *      (`A_U -> H_U -> Q_U -> C_U`, the per-VFE stages spread proportional to `E_U`), then
     *      forced realization, which raises USD through the `DepthToHub` passage and writes it down
     *      where it lands. **The loss can never reach the Beta or Fiat claims through this call**:
     *      those sit behind collateral-driven termination, which is the third door into the
     *      termination procedure (spec 7.3) and is not built, so a residual surviving forced
     *      realization reverts the whole mark rather than booking part of it. Nothing is written
     *      when it does.
     *
     *      **Manipulation surface.** The custody side is read live - the core's own USDC balance
     *      plus each admitted adapter's `valuationInUSDC()` at its haircut; the exposure cap does
     *      not clamp the read (`AYCRegistry.netValuationOf`). Two ceilings bound what a reported
     *      gain can BOOK instead: the trust band - `booked * trustBand * elapsed`, the admission
     *      row's per-second publisher trust, integrated since the book last advanced - and
     *      recognized custody, so a gain never books past `value(AUM) - M_U` and I7 survives the
     *      branch that computed both sides. An over-reporting adapter therefore books at the
     *      band's rate however large it lies, same-block re-marks add nothing, and the ladder's
     *      order cannot be moved. A donation of USDC to the core defers recognition of a real
     *      impairment by exactly the donated amount. Losses book in full, immediately - only
     *      gains are throttled. An adapter that does not answer its own read reverts this call; a
     *      *sibling* that does not answer contributes its last booked balance instead (the
     *      silent-adapter posture is #115's ruling).
     * @param adapter The admitted adapter to mark; reverts if it was never admitted.
     */
    function mark(address adapter) external;

    /**
     * @notice The haircut USDC value of every admitted AYC adapter (spec 3.8).
     * @dev The term I7 sums against `USDC.balanceOf(core)` to cover `M_U`. Denominated in USDC's
     *      native 6d, matching that balance; the 18d crossing is the caller's.
     *
     *      Each adapter is read through a gas-capped `staticcall`, so a reverting or gas-heavy one
     *      contributes nothing rather than reverting the whole sum, and each is discounted by its
     *      own haircut before being added.
     *
     *      **The exposure cap does not bound this sum.** It bounds principal at deployment, and an
     *      AYC's value grows monotonically after that, so a healthy position passes its cap with
     *      certainty; clamping here would confiscate the yield the position exists to earn. A
     *      mis-reporting adapter is therefore NOT bounded by the cap on this path - the mark's
     *      gain ceilings bound what it can book (`mark`), and the remaining defences - staleness
     *      posture, the scoped circuit breaker, the silent-adapter policy - are #115's.
     *
     *      **`unreadable` is a fact, not a policy.** It counts admitted adapters that did not
     *      answer. Whether a non-zero count should fail a solvency assertion, be carried at last
     *      booked value, or be surfaced to a keeper is #81's ruling; this returns the number and
     *      takes no position. A caller treating `total` as complete while ignoring `unreadable`
     *      understates custody by exactly the silent adapters' value.
     * @return total The haircut, capped sum over adapters that answered, 6d.
     * @return unreadable How many admitted adapters did not answer.
     */
    function aycCustodyValuation() external view returns (uint256 total, uint256 unreadable);

    /**
     * @notice The address permitted to administer the protocol.
     * @dev Fixed at construction and immutable thereafter: there is no rotation path, so handing
     *      governance to a new address requires a redeploy. Validated non-zero at construction, so
     *      this never returns the zero address.
     * @return The governance address.
     */
    function governance() external view returns (address);

    /**
     * @notice The boundary asset expansion books its external settlement leg against.
     * @dev Fixed at construction and immutable thereafter. A router serving this core must bind
     *      the same address or its settlement plan would leave the core's external leg open.
     * @return The core's USDC boundary-asset address.
     */
    function usdc() external view returns (address);
}
