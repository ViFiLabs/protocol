// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Errors} from "src/utils/Errors.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {IERC7540Operator, IERC7540Redeem} from "src/interfaces/erc7540/IERC7540.sol";
import {VifiUSDCStorage, USDC_TO_WAD, SHARE_PRICE_TO_USDC} from "src/vault/VifiUSDCStorage.sol";

/// @notice The whole of `MetaVifi`'s surface that `vifiUSDC` reaches, and the whole of the
/// coupling between the two contracts. Declared inline rather than imported from `MetaVifi`, which
/// would drag the entire v4 stack into a contract that touches none of it.
/// @dev NAMED FOR THE SURFACE, NOT THE CONTRACT. `src/interfaces/IMetaVifi.sol` already exists and
/// is `MetaVifi`'s event declaration site; this is the float-facing slice the vault consumes, which
/// is a different and much smaller thing. Calling it `IVifiCore` was wrong twice over -- the core
/// is `MetaVifi`, and this was never the whole of it.
/// @dev THIS LIST IS THE ACCESS INVARIANT, ENFORCED BY TOPOLOGY RATHER THAN BY DISCIPLINE. Canon
/// requires that the share ledger reach no VFE bucket, no AYC position and no Guarantor book
/// (`core-maths.md` section 5.4). Here that is not a rule anyone has to remember: `drawFloat` is
/// the only asset-moving function on the far side of this boundary, it reaches `A_U` and nothing
/// else, and no other function that moves value is declared. A path that does not exist cannot be
/// taken by mistake.
interface IMetaVifiFloat {
    /// @dev Canon's `N = A_U + Sum_i NAV_LP(i)` (Definition 11), 18 dp WAD, unfloored. The ONE
    /// NAV read: every share operation in this contract prices against it.
    function nav() external view returns (uint256);

    /// @dev The protocol-wide Guardian pause, as its deadline: the protocol is stopped while
    /// `block.timestamp < pausedUntil()` and live from that instant on, the same exclusive reading
    /// `MetaVifi` gates its own doors with. Per-VFE pauses deliberately do NOT gate this contract:
    /// one impaired VFE is a sourcing problem for the keeper, not a reason to freeze a share
    /// ledger that spans all of them.
    function pausedUntil() external view returns (uint256);

    /// @dev Reserve up to `ceiling` of the unreserved float against this vault's fulfilled
    /// obligations, returning what was actually held back. Ceiling-shaped, so a short float
    /// answers with less rather than reverting -- which is the delay rule, not a failure.
    function reserveFloat(uint256 ceiling) external returns (uint256 reserved);

    /// @dev Deposited USDC into `A_U`. MetaVifi PULLS, so the caller approves first.
    function putFloat(uint256 amount) external;

    /// @dev USDC out of `A_U`, to pay a claim. The one privileged asset-moving call on this
    /// boundary, and the reason the boundary is auditable at all. It returns what it sent, which is
    /// `amount` less a few units of venue rounding when the free float cannot absorb them.
    function drawFloat(uint256 amount) external returns (uint256 delivered);

    /// @dev Books up to `amount` of fees as an `A_U -> psi_U` reclassification, as much as the
    /// unreserved float covers, and returns what it booked. Never called while every fee is zero.
    function accrueManagerFee(uint256 amount) external returns (uint256 booked);

    /**
     * @notice Release unused claim reserves when an epoch closes.
     * @dev    Claim payouts round down. After all shares are discharged, a funded remainder can
     *         stay reserved even though no claim can collect it. This releases that remainder
     *         for protocol use. It reduces aResU without changing aU or transferring USDC.
     *         It does not reduce active claim debt or cover a loss.
     *         Only the bound vault may call. Reverts if amount exceeds the remaining reserve.
     * @param  amount Reserved USDC to release (6 decimals).
     */
    function releaseFloat(uint256 amount) external;

    /**
     * @notice Read the shared reservation and its current backing.
     * @dev    Backing uses live custody values from external venues. It can change between calls.
     *         A loss changes payment capacity, not the fixed obligation. This is not a settlement price.
     * @return reserved   Nominal reservations, in raw USDC units.
     * @return backing    Live payable backing, in raw USDC units, at most reserved.
     * @return lossMarked True if there is no unbooked custody gap.
     */
    function vaultLiquidity() external view returns (uint256 reserved, uint256 backing, bool lossMarked);

    /// @dev The bound `VifiKeeper`, whose permissionless `markYield` this vault runs before it
    /// prices a deposit or a strike. A view: it adds no value-moving path across this boundary.
    function keeper() external view returns (address);

    /// @dev The bound AYC venue, its realizable value (USDC 6 dp) and its marked watermark. Read
    /// only by the previews, to bound the gain the next mark will book.
    function adapter() external view returns (address);
    /// @dev The AYC value, the silent venues, and the held silent-venue value that closes every
    /// door striking a vault price, USDC 6 dp.
    function aycStatus() external view returns (uint256 total, address[] memory unreadable, uint256 frozenHeld);
    function aycMarked(address venue) external view returns (uint256);
}

/// @notice The one `VifiKeeper` door this vault calls: `MetaVifi.markYield` inside a fresh lock.
interface IVifiKeeperMark {
    function markYield() external returns (uint256 y);
}

/// @notice `vifiUSDC`: the assetless ERC-7540 share ledger over `MetaVifi`'s float.
/// @dev DEPOSITS ARE SYNCHRONOUS AND REDEMPTIONS ARE NOT, and the asymmetry is structural rather
/// than incidental: an inflow needs no sourcing and an outflow does. A deposit mints at the live
/// price; a redemption joins an epoch, waits out a cooldown sized to the slowest admitted AYC's
/// redemption latency, and is priced when it is paid.
/// @dev THE CUTOFF FIXES QUANTITY AND NEVER PRICE. That one rule is what the epoch machine exists
/// for. A request-time price is precisely the bank-run subsidy -- it pays the first mover out at a
/// stale-high mark and leaves the loss with whoever stayed -- so a request here stores a share
/// count, and the price is discovered at payment from the corrected marks.
/// @dev NOTHING IS LOCKED AND THERE IS NO EXITER-SPECIFIC HAIRCUT. A pending redeemer bears the
/// same NAV movement as a holder who stayed, from request until the price is struck. Note what
/// that does and does not forbid: canon rules out a PRICE that differs for the person leaving,
/// not a disclosed, symmetric, capped fee, which Definition 14 provides for and which ships here
/// at zero.
/// @dev IT EXTENDS OZ's `ERC4626` RATHER THAN RESTATING IT. The synchronous half of this vault is
/// an ordinary 4626 vault whose assets happen to live on another contract, and `ERC4626` is
/// already vendored and audited. Inheriting it takes the `asset`/`decimals` plumbing, the
/// deposit/mint entry points, the max/preview surface and the `IERC4626` events off this file, and
/// -- the reason that matters -- it takes the virtual-offset conversion SHAPE off it too. The
/// hand-rolled version of that arithmetic opened this vault at a thousand shares per dollar until
/// it was caught.
/// @dev THE ASYNC HALF IS OURS AND OVERRIDES CLEANLY. `withdraw` and `redeem` keep their 4626
/// selectors and take ERC-7540's `controller` semantics, the two async previews revert by design,
/// and `maxWithdraw`/`maxRedeem` answer from the claimant's head epoch instead of its balance.
/// @dev THE SHARE CARRIES ERC-2612 PERMIT, and the reason is that this contract is immutable.
/// Permit buys nothing for `vifiUSDC`'s own flows -- ERC-7540's operator model already covers
/// delegation, and covers it better -- so its value is entirely external: the vifiUSDC-USDC
/// secondary pool, routers and aggregators that want to pull shares in one transaction. That
/// makes the decision asymmetric rather than balanced. Adding it costs a few hundred bytes
/// against thirteen kilobytes of margin; omitting it is permanent for this deployment, and
/// undoing that omission means redeploying and migrating every share.
/*
 __     ___  __ _ _   _ ____  ____   ____
 \ \   / (_)/ _(_) | | / ___||  _ \ / ___|
  \ \ / /| | |_| | | | \___ \| | | | |
   \ V / | |  _| | |_| |___) | |_| | |___
    \_/  |_|_| |_|\___/|____/|____/ \____|
*/
contract VifiUSDC is
    ReentrancyGuardTransient,
    ERC4626,
    ERC20Permit,
    VifiUSDCStorage,
    IVifiUSDC,
    IERC165,
    IERC7540Operator,
    IERC7540Redeem
{
    using SafeERC20 for IERC20;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Errors (existing ABI)                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    error NotGovernance(address caller, bytes4 selector);

    error ProtocolPaused();

    error NotAuthorized(address controller);

    error SelfOperator();

    error FeeAboveCap(uint16 given, uint16 cap);

    error ZeroAssets();

    /// @dev A claim lost more than `MAX_CLAIM_FRICTION` to venue rounding, so it is refused.
    error ClaimFrictionTooHigh(uint256 lost);

    error ZeroShares();

    error PriceUndefined();

    error FirstDepositTooSmall(uint256 given, uint256 floor);

    error AlreadyFulfilled(uint64 epoch);

    error EpochNotEligible(uint64 epoch, uint64 eligibleTime);

    error ExceedsClaimable(uint256 requested, uint256 claimable);

    error NothingToClaim();

    error AsyncFlowHasNoPreview();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Modifiers Definition                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Delegates to an internal check rather than inlining the comparison, which is the
    /// house pattern for a modifier used more than once: the body is emitted once instead of at
    /// every site, and against a 24 KB wall that is not a micro-optimization.
    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _metaVifi, address _usdc, address _governance, uint64 _cooldown, uint64 _epochLength)
        ERC20("ViFi USDC", "vifiUSDC")
        ERC20Permit("ViFi USDC")
        ERC4626(IERC20(_usdc))
        VifiUSDCStorage(_metaVifi, _usdc, _governance, _cooldown, _epochLength)
    {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IVifiUSDC
    function setEpochTiming(uint64 _cooldown, uint64 _epochLength) external onlyGovernance nonReentrant {
        _checkEpochTiming(_cooldown, _epochLength);
        // Roll first, so the change takes effect from the NEXT epoch to open rather than
        // retroactively. An epoch already open keeps the deadlines it was opened with, which is
        // what stops a retiming from moving a cutoff someone has already committed against.
        rollOpenEpoch();
        cooldown = _cooldown;
        epochLength = _epochLength;
        emit EpochTimingSet(_cooldown, _epochLength);
    }

    /// @inheritdoc IVifiUSDC
    function setFees(uint16 _entryFeeBps, uint16 _exitFeeBps, uint16 _mgmtFeeBps, uint16 _perfFeeBps)
        external
        onlyGovernance
        nonReentrant
    {
        if (_entryFeeBps > MAX_ENTRY_FEE_BPS) revert FeeAboveCap(_entryFeeBps, MAX_ENTRY_FEE_BPS);
        if (_exitFeeBps > MAX_EXIT_FEE_BPS) revert FeeAboveCap(_exitFeeBps, MAX_EXIT_FEE_BPS);
        if (_mgmtFeeBps > MAX_MGMT_FEE_BPS) revert FeeAboveCap(_mgmtFeeBps, MAX_MGMT_FEE_BPS);
        if (_perfFeeBps > MAX_PERF_FEE_BPS) revert FeeAboveCap(_perfFeeBps, MAX_PERF_FEE_BPS);

        // Settle what the OLD rates earned before the new ones take effect, or a raise would bill
        // the elapsed stretch at a rate that was not in force for it.
        _accrueTimeFees();

        if (perfFeeBps == 0 && _perfFeeBps != 0) {
            uint256 baseline = sharePrice();
            if (baseline > highWaterMark) highWaterMark = baseline;
        }
        entryFeeBps = _entryFeeBps;
        exitFeeBps = _exitFeeBps;
        mgmtFeeBps = _mgmtFeeBps;
        perfFeeBps = _perfFeeBps;
        _settleFees();
        emit FeesSet(_entryFeeBps, _exitFeeBps, _mgmtFeeBps, _perfFeeBps);
    }

    /// @inheritdoc IERC7540Operator
    function setOperator(address operator, bool approved) external override returns (bool) {
        if (operator == msg.sender) revert SelfOperator();
        operators[msg.sender][operator] = approved;
        emit OperatorSet(msg.sender, operator, approved);
        return true;
    }

    /// @inheritdoc IVifiUSDC
    function rollOpenEpoch() public returns (uint64) {
        uint64 index = epochIndex;
        uint64 cutoff = epochs[index].cutoffTime;

        // `>=` rather than `>`: a request landing exactly ON the cutoff belongs to the next
        // batch. The window is half-open, so the instant that closes one opens the next and no
        // timestamp belongs to both.
        if (block.timestamp < cutoff) return index;

        // One epoch, however long the vault sat idle: the next cutoff is the first grid point past
        // now, found arithmetically so no backlog can grow. Cutoffs stay a whole number of
        // `epochLength`s apart, never measured from `block.timestamp`, so windows do not drift.
        uint64 length = epochLength;
        cutoff += ((uint64(block.timestamp) - cutoff) / length + 1) * length;
        uint64 eligible = cutoff + cooldown;

        index += 1;
        epochs[index].cutoffTime = cutoff;
        epochs[index].eligibleTime = eligible;
        epochIndex = index;
        emit EpochOpened(index, cutoff, eligible);
        return index;
    }

    /// @inheritdoc IVifiUSDC
    function deposit(uint256 assets, address receiver)
        public
        override(ERC4626, IVifiUSDC)
        nonReentrant
        returns (uint256 shares)
    {
        _prepareDeposit();
        _checkDeposit(assets);
        uint256 fee = Math.mulDiv(assets, entryFeeBps, BPS);
        shares = _convertToShares(assets - fee, Math.Rounding.Floor);
        if (shares == 0) revert ZeroShares();
        _settleDeposit(assets, fee, shares, receiver);
    }

    /// @inheritdoc IVifiUSDC
    function mint(uint256 shares, address receiver)
        public
        override(ERC4626, IVifiUSDC)
        nonReentrant
        returns (uint256 assets)
    {
        _prepareDeposit();
        if (shares == 0) revert ZeroShares();
        assets = _grossForShares(shares, liveNav());
        _checkDeposit(assets);
        _settleDeposit(assets, Math.mulDiv(assets, entryFeeBps, BPS), shares, receiver);
    }

    /// @inheritdoc IERC7540Redeem
    function requestRedeem(uint256 shares, address controller, address owner)
        external
        override
        nonReentrant
        returns (uint256 requestId)
    {
        _requireNotPaused();
        if (shares == 0) revert ZeroShares();
        if (owner != msg.sender && !operators[owner][msg.sender]) revert NotAuthorized(owner);

        uint64 epoch = rollOpenEpoch();
        _transfer(owner, address(this), shares);

        if (!epochQueued[epoch][controller]) {
            epochQueued[epoch][controller] = true;
            controllerEpochs[controller].push(epoch);
        }
        requested[epoch][controller] += shares;
        epochs[epoch].sharesRequested += shares;

        emit RedeemRequest(controller, owner, epoch, msg.sender, shares);
        return epoch;
    }

    /// @inheritdoc IVifiUSDC
    function fulfillEpoch() external nonReentrant {
        _requireNotPaused();
        _requireNotFrozen();
        rollOpenEpoch();

        uint64 epoch = settlementEpoch;
        Epoch storage current = epochs[epoch];
        if (current.fulfilled) revert AlreadyFulfilled(epoch);
        if (block.timestamp < current.eligibleTime) revert EpochNotEligible(epoch, current.eligibleTime);

        _markBeforePricing();
        _accrueTimeFees();

        uint256 batch = current.sharesRequested;
        uint256 supply = totalSupply();

        // Priced before the burn, while the escrowed shares are still outstanding.
        // Deviates: priced against the netted NAV, not the gross one. A prior epoch's undelivered
        // cash is routinely still owed (`outstandingObligation` clears as claimants collect), and
        // gross would over-price this batch by it.
        uint256 price = Math.mulDiv(liveNav() + _virtualAssets(), 1e18, supply + 10 ** _decimalsOffset());

        uint256 grossObligations = Math.mulDiv(batch, price, SHARE_PRICE_TO_USDC);
        uint256 fee = Math.mulDiv(grossObligations, exitFeeBps, BPS);

        current.pE = price;
        current.obligation = grossObligations - fee;
        current.fulfilled = true;
        outstandingObligation += current.obligation;

        if (batch != 0) _burn(address(this), batch);

        emit EpochFulfilled(epoch, price, batch, current.obligation);

        // Queued, not booked. The fee ranks behind the redeemers it was charged on: booking it
        // here, before `_fund`, let it take free float an epoch needed, and reverted the strike
        // outright when an earlier reservation held every free dollar.
        pendingFees += fee;

        _fund(epoch);
        _settleFees();
    }

    /// @inheritdoc IVifiUSDC
    function fund() external nonReentrant returns (uint256 assets) {
        _requireNotPaused();
        assets = _fund(settlementEpoch);
        _settleFees();
    }

    /// @inheritdoc IVifiUSDC
    function clearDust(address controller) external nonReentrant {
        uint64[] storage list = controllerEpochs[controller];
        uint256 index = claimHead[controller];
        for (uint256 count = 0; count < MAX_DUST_CLEAR && index < list.length; count++) {
            if (_hasPayableRequest(list[index], controller)) break;
            _dischargeDust(list[index], controller);
            index++;
        }
        claimHead[controller] = index;
    }

    /// @inheritdoc IVifiUSDC
    function redeem(uint256 shares, address receiver, address controller)
        public
        override(ERC4626, IVifiUSDC)
        nonReentrant
        returns (uint256 assets)
    {
        _requireNotPaused();
        _authorized(controller);

        uint64 epoch = _headEpoch(controller);
        uint256 available = _claimable(epoch, controller);
        if (shares > available) revert ExceedsClaimable(shares, available);

        assets = _settlementAssets(epoch, shares);
        _deliver(epoch, controller, receiver, shares, assets);
    }

    /// @inheritdoc IVifiUSDC
    function withdraw(uint256 assets, address receiver, address controller)
        public
        override(ERC4626, IVifiUSDC)
        nonReentrant
        returns (uint256 shares)
    {
        _requireNotPaused();
        _authorized(controller);

        uint64 epoch = _headEpoch(controller);

        // An unfulfilled head request has no obligation yet. Refuse before division.
        uint256 obligation = epochs[epoch].obligation;
        if (obligation == 0) revert ExceedsClaimable(assets, 0);

        // Rounded UP: the claimant gives up the extra share-dust rather than the epoch paying out
        // more than its funded share. This is the discharge side of the rounding, and it points
        // the opposite way to the payout side on purpose.
        shares = Math.mulDiv(assets, epochs[epoch].sharesRequested, obligation, Math.Rounding.Ceil);

        uint256 available = _claimable(epoch, controller);
        if (shares > available) revert ExceedsClaimable(shares, available);

        _deliver(epoch, controller, receiver, shares, assets);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `MetaVifi`'s gate, verbatim: `VifiGovernance` maps each selector to a role, and only
    /// an immediate answer passes. A delayed role (the Curator, when its delay is nonzero) reaches
    /// this through `AccessManager.schedule` then `execute`, where `canCall` answers true for the
    /// manager itself while it runs the scheduled operation.
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotGovernance(msg.sender, msg.sig);
    }

    /// @dev Deposit, request, fulfilment, funding, and collection read the current deadline.
    /// Collection also stops during a global pause. The core sets the automatic expiry.
    function _requireNotPaused() internal view {
        if (block.timestamp < IMetaVifiFloat(i_metaVifi).pausedUntil()) revert ProtocolPaused();
    }

    /// @dev Closes the doors that strike a price while a silent venue holds a watermark nothing
    /// confirms. Claims of a struck epoch keep their fixed price, so they stay open.
    function _requireNotFrozen() internal view {
        (,, uint256 held) = IMetaVifiFloat(i_metaVifi).aycStatus();
        if (held != 0) revert Errors.AYC__VenueFrozen(held);
    }

    /// @dev The one authorization rule behind every request and every claim: you are the
    /// principal, or the principal has approved you. An ERC-20 allowance is deliberately NOT
    /// sufficient -- it authorizes moving shares, not standing in someone's place to direct where
    /// their redemption proceeds land.
    function _authorized(address controller) internal view {
        if (msg.sender != controller && !operators[controller][msg.sender]) revert NotAuthorized(controller);
    }

    /// @dev The two time-based fees, settled lazily on touch. Both are `A_U -> psi_U`
    /// reclassifications (canon's R-2), so `N` falls with `A_U` and the holders pay them by
    /// price rather than by dilution -- no share is ever minted to a manager here.
    /// @dev IT SETTLES BEFORE ANY RATE CHANGE AND BEFORE ANY MINT OR BURN, which is what keeps it
    /// honest in both directions: a raise cannot bill the elapsed stretch at a rate that was not
    /// in force for it, and a depositor cannot arrive just before a large accrual and pay a share
    /// of a fee that was earned on someone else's capital.
    /// @dev THE HIGH-WATER MARK IS TAKEN PRE-FEE AND NEVER RESET (canon's Remark 9). Pre-fee is
    /// marginally the conservative side -- the next gain must clear the peak the fee was charged
    /// at, not the price left behind after charging it -- and retaining it across drawdowns stops a
    /// drawdown and recovery from being billed twice as a gain.
    function _accrueTimeFees() internal {
        uint64 last = lastFeeAccrual;
        uint64 present = uint64(block.timestamp);
        uint16 mgmt = mgmtFeeBps;
        uint16 perf = perfFeeBps;
        uint256 supply = totalSupply();
        lastFeeAccrual = present;
        if ((mgmt == 0 && perf == 0) || supply == 0) return;

        uint256 booked = liveNav();
        uint256 mgmtOwed; // WAD

        if (mgmt != 0 && present != last) {
            mgmtOwed = Math.mulDiv(booked, uint256(mgmt) * (present - last), uint256(BPS) * 365 days);
        }
        uint256 owed = mgmtOwed;
        // The performance check runs on every call, not once per block: a strike in the block of
        // an earlier touch must still charge the gain its own mark just booked. The management
        // fee is time-based, so it alone waits for the clock.
        if (perf != 0) {
            // The gain base is the price after the management fee comes off. The base is the
            // share-price gain, and no dollar is taxed twice; the price before it would bill the
            // management fee itself as performance.
            uint256 net = booked > mgmtOwed ? booked - mgmtOwed : 0;
            uint256 price = Math.mulDiv(net + _virtualAssets(), 1e18, supply + 10 ** _decimalsOffset());
            if (price > highWaterMark) {
                owed += Math.mulDiv(Math.mulDiv(price - highWaterMark, supply, 1e18), perf, BPS);
                highWaterMark = price;
            }
        }

        // Floored, so the residue stays with the holders and the backing behind the senior claims
        // holds. The sub-unit remainder carries to the next accrual, or frequent touches would
        // floor the fee away. Queued, not booked: the caller settles it (`_settleFees`).
        owed += feeDustWad;
        pendingFees += owed / USDC_TO_WAD;
        feeDustWad = owed % USDC_TO_WAD;
    }

    /// @dev Books the queued fees, as much as the unreserved float covers, AFTER the settlement
    /// epoch has taken what it can. That ordering is the whole point (#231 review): a fee is the
    /// manager's claim and ranks behind redeemers whose shares have burned, so it may never take
    /// float an epoch is waiting on, and a fee the float cannot cover waits instead of reverting.
    function _settleFees() internal {
        // Funds first, fee or no fee. Fresh float goes to a struck epoch before anything else can
        // take it, whether or not a fee is waiting behind it.
        _fund(settlementEpoch);
        uint256 pending = pendingFees;
        if (pending == 0) return;
        pendingFees = pending - IMetaVifiFloat(i_metaVifi).accrueManagerFee(pending);
    }

    /// @dev Twelve, so `decimals()` answers 18 over a 6-dp asset and the virtual share side is
    /// `10**12`. Paired with `_virtualAssets()`'s `1e12` WAD, the ratio is one share per dollar,
    /// which is canon's Definition 11 opening price.
    function _decimalsOffset() internal pure override returns (uint8) {
        return 12;
    }

    /// @dev The virtual assets standing opposite the virtual shares, in WAD.
    /// @dev IT IS `1e12` AND NOT OZ's `1`, because the denominator here is WAD rather than the
    /// 6-dp `totalAssets()` OZ divides by. One 6-dp asset unit IS `1e12` WAD, so this is the same
    /// virtual asset expressed in the domain the override works in, and the pair's ratio -- which
    /// is what sets the opening price -- is unchanged.
    function _virtualAssets() internal pure returns (uint256) {
        return USDC_TO_WAD;
    }

    /// @dev Shares from assets at the live netted ratio, both terms WAD. `assets` arrives as
    /// USDC-6 and is widened exactly; the virtual offset is added to both sides so a supply of
    /// zero is not a special case in the arithmetic.
    /// @dev OZ's conversion, moved into the WAD domain. The shape is theirs -- `totalSupply()`
    /// plus the virtual shares over the assets plus the virtual assets -- and only the denominator
    /// changes: it divides by the UNFLOORED WAD nav rather than by the 6-dp `totalAssets()`.
    /// @dev THAT IS NOT A PREFERENCE, IT IS THE POLICY. vificore section 6.6 rules on it directly:
    /// "flooring `N` understates it, which on the deposit path mints more shares and so rounds
    /// toward the depositor, against the policy". `totalAssets()` must return asset units to
    /// satisfy ERC-4626, so using it as the divisor would reintroduce exactly the floor that
    /// `nav()` exists to avoid.
    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view override returns (uint256) {
        return _toShares(assets, liveNav(), rounding);
    }

    /// @dev Assets from shares at the same ratio, returning USDC-6.
    /// @dev The inverse, in the same domain and with the same pair.
    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view override returns (uint256) {
        return _toAssets(shares, liveNav(), rounding);
    }

    /// @dev `_convertToShares` at a given netted nav, WAD.
    function _toShares(uint256 assets, uint256 netNav, Math.Rounding rounding) internal view returns (uint256) {
        return
            Math.mulDiv(
                assets * USDC_TO_WAD, totalSupply() + 10 ** _decimalsOffset(), netNav + _virtualAssets(), rounding
            );
    }

    /// @dev `_convertToAssets` at a given netted nav, WAD.
    function _toAssets(uint256 shares, uint256 netNav, Math.Rounding rounding) internal view returns (uint256) {
        uint256 wad = Math.mulDiv(shares, netNav + _virtualAssets(), totalSupply() + 10 ** _decimalsOffset(), rounding);
        return rounding == Math.Rounding.Ceil ? Math.ceilDiv(wad, USDC_TO_WAD) : wad / USDC_TO_WAD;
    }

    /// @dev The netted nav a deposit would price at after `_markBeforePricing`, WAD, as an upper
    /// bound: the venue's whole unmarked gain, though the mark books at most that (it floors the
    /// split and books nothing with no live escrow). An upper bound is the side ERC-4626 needs, since
    /// a higher nav previews no more shares for a deposit and no fewer assets for a mint.
    function _previewNav() internal view returns (uint256) {
        IMetaVifiFloat core = IMetaVifiFloat(i_metaVifi);
        (uint256 live,,) = core.aycStatus();
        uint256 marked = core.aycMarked(core.adapter());
        return liveNav() + (live > marked ? (live - marked) * USDC_TO_WAD : 0); // widening is exact
    }

    /// @dev The gross USDC-6 a mint of `shares` costs at `netNav`: assets rounded up, then grossed
    /// up by the floor-based entry fee.
    function _grossForShares(uint256 shares, uint256 netNav) internal view returns (uint256) {
        uint256 net = _toAssets(shares, netNav, Math.Rounding.Ceil);
        return net == 0 ? 0 : Math.mulDiv(net - 1, BPS, BPS - entryFeeBps) + 1;
    }

    /// @dev Whether a deposit or mint can go through: not paused, no frozen silent venue, no
    /// unbooked loss (the mark would refuse), and a defined price (`_priceDefined`).
    function _depositOpen() internal view returns (bool) {
        if (_isPaused()) return false;
        (,, uint256 frozenHeld) = IMetaVifiFloat(i_metaVifi).aycStatus();
        if (frozenHeld != 0) return false;
        (,, bool lossMarked) = IMetaVifiFloat(i_metaVifi).vaultLiquidity();
        return lossMarked && _priceDefined();
    }

    /// @dev The delay rule in one function. What it deliberately does NOT do is decide or trigger
    /// sourcing: Tier-0 netting, Tier-1 AYC redemption, Tier-2 depth reallocation and the Tier-3
    /// recall are entirely core-side and keeper-driven. This contract's whole view of that
    /// machinery is one number -- what the float can currently deliver.
    /// @dev THE AMOUNT IS NEITHER SUPPLIED NOR READ. A caller-supplied amount would let anyone
    /// mark an epoch claimable against cash that is not there, turning `claimableRedeemRequest`
    /// into a promise `drawFloat` then refuses to keep. But this does not read the float either:
    /// it passes what the epoch still owes as a CEILING and takes back what the core actually
    /// held aside, so the float never crosses this boundary as a number and section 4's crossing
    /// table gains no read.
    /// @dev `epochs[E].paid` THEREFORE BINDS THE CORE, which is docs#139's ruling. A reservation
    /// is not a relocation: the dollars stay fungible in `A_U` where later deposits keep
    /// replenishing them, and what changes is only that every NON-vault consumer now queues
    /// behind cash this contract has already published as claimable.
    function _fund(uint64 epoch) internal returns (uint256 assets) {
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled) return 0;

        uint256 need = current.obligation - current.paid;
        if (need != 0) {
            assets = IMetaVifiFloat(i_metaVifi).reserveFloat(need);
            if (assets != 0) {
                current.paid += assets;
                emit EpochFunded(epoch, assets, current.paid);
            }
        }

        // STRICT SERIALIZATION: `E+1` neither funds nor prices until `E` is whole. Cash priority
        // is FIFO across epochs and pro-rata within one, so no redeemer's price or position ever
        // depends on when they happened to call.
        if (current.paid == current.obligation && settlementEpoch == epoch) settlementEpoch = epoch + 1;
    }

    /// @dev Shares to USDC at the epoch's NET realized rate, `obligation / R_E`, and deliberately
    /// NOT at `pE`.
    /// @dev THIS IS WHERE THE EXIT FEE WOULD OTHERWISE BE PAID TWICE. Fulfilment strikes
    /// `obligation = gross - exitFee` and books the fee to the purse, so `paid` funds the NET
    /// payable; the spec's section 7.6 then converts the claim at the GROSS `pE`, which delivers
    /// the fee a second time and breaks INV13 by exactly that amount on every epoch with a
    /// nonzero exit fee. `obligation / R_E` is the net per-share payout, and it makes the bound
    /// hold by construction rather than by a check: summing the floored claims over an epoch's
    /// controllers gives at most `(R_E * paid/obligation) * (obligation/R_E) = paid`. With the
    /// fee at zero the two rates coincide exactly, which is why this has never surfaced.
    function _settlementAssets(uint64 epoch, uint256 shares) internal view returns (uint256) {
        Epoch storage current = epochs[epoch];
        return Math.mulDiv(shares, current.obligation, current.sharesRequested);
    }

    /// @dev Effects then interactions, with the draw last. The core's own lock guards the
    /// settlement, and by the time it is reached this contract has already written down what it
    /// owes -- a re-entrant caller sees a ledger that no longer counts the money being paid.
    function _deliver(uint64 epoch, address controller, address receiver, uint256 shares, uint256 assets) internal {
        if (shares == 0 || assets == 0) revert ZeroAssets();

        claimed[epoch][controller] += shares;
        epochClaimedShares[epoch] += shares;
        epochDelivered[epoch] += assets;
        outstandingObligation -= assets;
        uint256 release = _closeEpoch(epoch);

        if (release != 0) IMetaVifiFloat(i_metaVifi).releaseFloat(release);
        uint256 paid = IMetaVifiFloat(i_metaVifi).drawFloat(assets);
        if (paid == 0) revert ZeroAssets();
        if (assets - paid > MAX_CLAIM_FRICTION) revert ClaimFrictionTooHigh(assets - paid);
        IERC20(i_usdc).safeTransfer(receiver, paid);

        emit Withdraw(msg.sender, receiver, controller, paid, shares);
    }

    /// @dev A controller's earliest epoch that still owes it something, advancing the cursor past
    /// the ones it has emptied. O(1) amortised: the cursor only ever moves forward, so an epoch
    /// is walked past exactly once across the lifetime of the account.
    function _headEpoch(address controller) internal returns (uint64) {
        uint64[] storage list = controllerEpochs[controller];
        uint256 index = claimHead[controller];
        uint256 length = list.length;

        while (index < length) {
            uint64 epoch = list[index];
            if (_hasPayableRequest(epoch, controller)) {
                if (index != claimHead[controller]) claimHead[controller] = index;
                return epoch;
            }
            _dischargeDust(epoch, controller);
            index += 1;
        }

        claimHead[controller] = index;
        revert NothingToClaim();
    }

    /// @dev What `controller` may take from `epoch` right now: its pro-rata share of whatever has
    /// been funded, less what it has already taken. Derived on demand from four numbers rather
    /// than stored, which is why fulfilment touches one epoch-level counter instead of iterating
    /// redeemers, and why a claim is O(1) however many there are.
    function _claimable(uint64 epoch, address controller) internal view returns (uint256) {
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled || current.obligation == 0 || !_hasPayableRequest(epoch, controller)) return 0;
        // FLOORED, and that floor is load-bearing: a sum of floors never exceeds the floor of the
        // sum, so an epoch can never owe out more than it was funded, by construction.
        uint256 taken = claimed[epoch][controller];
        uint256 entitled = Math.mulDiv(requested[epoch][controller], current.paid, current.obligation);
        uint256 available = entitled > taken ? entitled - taken : 0;
        (uint256 reserved, uint256 backing,) = IMetaVifiFloat(i_metaVifi).vaultLiquidity();
        // Keep the funded pro-rata rate stable. An impaired shared reservation suspends
        // collection until backing returns; repeated claims cannot drain other controllers.
        return backing < reserved || _settlementAssets(epoch, available) == 0 ? 0 : available;
    }

    function _prepareDeposit() internal {
        _requireNotPaused();
        _requireNotFrozen();
        rollOpenEpoch();
        _markBeforePricing();
        _accrueTimeFees();
    }

    /// @dev EVERY PRICE THIS VAULT STRIKES IS STRUCK ON A FRESH MARK (2026-10-08). An unbooked
    /// loss refuses, as the strike already did (ruled 2026-10-06): the loss flow runs through the
    /// keeper first. An unbooked gain is booked here, through the keeper's own permissionless door,
    /// so a depositor cannot buy in below it and a strike cannot pay a redeemer out below it. Without
    /// this, depositing and then calling `VifiKeeper.markYield` in one transaction took a slice of
    /// yield the existing holders earned (audit findings 2, 4, 14 and 19).
    function _markBeforePricing() internal {
        (,, bool lossMarked) = IMetaVifiFloat(i_metaVifi).vaultLiquidity();
        if (!lossMarked) revert Errors.Vault__LossNotMarked();
        IVifiKeeperMark(IMetaVifiFloat(i_metaVifi).keeper()).markYield();
    }

    function _checkDeposit(uint256 assets) internal view {
        if (assets == 0) revert ZeroAssets();
        if (totalSupply() == 0 && assets < MIN_FIRST_DEPOSIT) {
            revert FirstDepositTooSmall(assets, MIN_FIRST_DEPOSIT);
        }
        if (!_priceDefined()) revert PriceUndefined();
    }

    /// @dev Whether a deposit has a price that does not pay someone else's claim. With shares
    /// live, the holders' equity must be positive. With none, the NAV must still cover what the
    /// queue and the purse are owed, or the new dollars would make up the old redeemers' shortfall
    /// (2026-10-08 audit findings 10 and 11): `liveNav()` saturates at zero and cannot tell an empty
    /// vault from one in deficit.
    function _priceDefined() internal view returns (bool) {
        if (totalSupply() != 0) return liveNav() != 0;
        return IMetaVifiFloat(i_metaVifi).nav() >= (outstandingObligation + pendingFees) * USDC_TO_WAD;
    }

    function _settleDeposit(uint256 assets, uint256 fee, uint256 shares, address receiver) internal {
        if (totalSupply() == 0) {
            // Preserve the old peak and exclude any higher new entry price from gains.
            uint256 baseline = Math.mulDiv(
                liveNav() + (assets - fee) * USDC_TO_WAD + _virtualAssets(), 1e18, shares + 10 ** _decimalsOffset()
            );
            if (baseline > highWaterMark) highWaterMark = baseline;
        }
        _mint(receiver, shares);
        IERC20(i_usdc).safeTransferFrom(msg.sender, address(this), assets);
        IERC20(i_usdc).forceApprove(i_metaVifi, assets);
        IMetaVifiFloat(i_metaVifi).putFloat(assets);
        pendingFees += fee;
        _settleFees();
        emit Deposit(msg.sender, receiver, assets, shares);
    }

    function _hasPayableRequest(uint64 epoch, address controller) internal view returns (bool) {
        if (!epochs[epoch].fulfilled) return true;
        uint256 remaining = requested[epoch][controller] - claimed[epoch][controller];
        return remaining != 0 && _settlementAssets(epoch, remaining) != 0;
    }

    function _dischargeDust(uint64 epoch, address controller) internal {
        uint256 remaining = requested[epoch][controller] - claimed[epoch][controller];
        if (remaining == 0) return;
        claimed[epoch][controller] += remaining;
        epochClaimedShares[epoch] += remaining;
        uint256 release = _closeEpoch(epoch);
        if (release != 0) IMetaVifiFloat(i_metaVifi).releaseFloat(release);
    }

    function _closeEpoch(uint64 epoch) internal returns (uint256 release) {
        Epoch storage current = epochs[epoch];
        if (epochClaimedShares[epoch] != current.sharesRequested) return 0;
        outstandingObligation -= current.obligation - epochDelivered[epoch];
        release = current.paid - epochDelivered[epoch];
        // Closure discharges dust even when the last raw asset unit was never funded.
        if (settlementEpoch == epoch) settlementEpoch = epoch + 1;
    }

    function _isPaused() internal view returns (bool) {
        return block.timestamp < IMetaVifiFloat(i_metaVifi).pausedUntil();
    }

    /// @dev Request ids are epoch indices. Reject ids that cannot fit in uint64.
    function _epochOf(uint256 requestId) internal pure returns (uint64 epoch, bool valid) {
        if (requestId == 0 || requestId > type(uint64).max) return (0, false);
        // forge-lint: disable-next-line(unsafe-typecast) , the line above returns for every value that would not fit
        return (uint64(requestId), true);
    }

    /// @dev The read-only half of `_headEpoch`, which cannot write the cursor.
    function _peekHead(address controller) internal view returns (uint64 epoch, bool found) {
        uint64[] storage list = controllerEpochs[controller];
        uint256 length = list.length;
        for (uint256 index = claimHead[controller]; index < length; index++) {
            uint64 candidate = list[index];
            if (_hasPayableRequest(candidate, controller)) {
                return (candidate, true);
            }
        }
        return (0, false);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                User facing Getter functions                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IERC7540Operator
    function isOperator(address controller, address operator) external view override returns (bool) {
        return operators[controller][operator];
    }

    /// @inheritdoc IVifiUSDC
    function pendingManagerFees() external view returns (uint256) {
        return pendingFees;
    }

    /// @inheritdoc IVifiUSDC
    function liveNav() public view returns (uint256) {
        uint256 booked = IMetaVifiFloat(i_metaVifi).nav();
        // Fees charged but not yet booked are owed to the manager just as the obligation is owed
        // to the queue, so both come off before the holders' price.
        uint256 senior = (outstandingObligation + pendingFees) * USDC_TO_WAD; // widening is exact
        // Saturates rather than reverting: `nav()` keeps moving under an obligation struck once,
        // so it can fall below it with no write-down. A revert would take down `totalAssets`, both
        // conversions and the deposit gate at once. At the floor the holders' equity is zero.
        return booked > senior ? booked - senior : 0;
    }

    /// @inheritdoc IVifiUSDC
    function sharePrice() public view returns (uint256) {
        return Math.mulDiv(liveNav() + _virtualAssets(), 1e18, totalSupply() + 10 ** _decimalsOffset());
    }

    /// Use the ERC-4626 decimal count across both ERC-20 inheritance paths.
    function decimals() public view override(ERC4626, ERC20) returns (uint8) {
        return ERC4626.decimals();
    }

    /// @inheritdoc IVifiUSDC
    function totalAssets() public view override(ERC4626, IVifiUSDC) returns (uint256) {
        return liveNav() / USDC_TO_WAD;
    }

    /// @inheritdoc IVifiUSDC
    function previewDeposit(uint256 assets) public view override(ERC4626, IVifiUSDC) returns (uint256) {
        return _toShares(assets - Math.mulDiv(assets, entryFeeBps, BPS), _previewNav(), Math.Rounding.Floor);
    }

    /// @inheritdoc IVifiUSDC
    function previewMint(uint256 shares) public view override(ERC4626, IVifiUSDC) returns (uint256) {
        return _grossForShares(shares, _previewNav());
    }

    /// @inheritdoc IVifiUSDC
    function maxDeposit(address) public view override(ERC4626, IVifiUSDC) returns (uint256) {
        return _depositOpen() ? type(uint256).max : 0;
    }

    /// @inheritdoc IVifiUSDC
    function maxMint(address) public view override(ERC4626, IVifiUSDC) returns (uint256) {
        return _depositOpen() ? type(uint256).max : 0;
    }

    /// @inheritdoc IVifiUSDC
    function previewRedeem(uint256) public pure override(ERC4626, IVifiUSDC) returns (uint256) {
        revert AsyncFlowHasNoPreview();
    }

    /// @inheritdoc IVifiUSDC
    function previewWithdraw(uint256) public pure override(ERC4626, IVifiUSDC) returns (uint256) {
        revert AsyncFlowHasNoPreview();
    }

    /// @inheritdoc IVifiUSDC
    function maxRedeem(address controller) public view override(ERC4626, IVifiUSDC) returns (uint256) {
        if (_isPaused()) return 0;
        (uint64 epoch, bool found) = _peekHead(controller);
        return found ? _claimable(epoch, controller) : 0;
    }

    /// @inheritdoc IVifiUSDC
    function maxWithdraw(address controller) public view override(ERC4626, IVifiUSDC) returns (uint256) {
        if (_isPaused()) return 0;
        (uint64 epoch, bool found) = _peekHead(controller);
        return found ? _settlementAssets(epoch, _claimable(epoch, controller)) : 0;
    }

    /// @inheritdoc IERC7540Redeem
    function pendingRedeemRequest(uint256 requestId, address controller) external view override returns (uint256) {
        (uint64 epoch, bool valid) = _epochOf(requestId);
        if (!valid) return 0;

        Epoch storage current = epochs[epoch];
        uint256 total = requested[epoch][controller];
        if (!current.fulfilled) return total;
        if (current.obligation == 0 || !_hasPayableRequest(epoch, controller)) return 0;
        return total - claimed[epoch][controller] - _claimable(epoch, controller);
    }

    /// @inheritdoc IERC7540Redeem
    function claimableRedeemRequest(uint256 requestId, address controller) external view override returns (uint256) {
        (uint64 epoch, bool valid) = _epochOf(requestId);
        return valid ? _claimable(epoch, controller) : 0;
    }

    /// @notice Whether this contract implements `interfaceId`.
    /// @dev ERC-7540 requires this, and it is not decoration: an integrator BRANCHES on it,
    /// taking the asynchronous path when the redeem id answers true. A wrong id is therefore
    /// worse than a missing one -- it routes a caller down a path the vault does not implement.
    /// @dev EVERY ID IS COMPUTED FROM AN INTERFACE THIS CONTRACT INHERITS, never pasted as a
    /// 4-byte constant. `VifiUSDC` lists `IERC7540Operator` and `IERC7540Redeem` among its bases,
    /// so the compiler refuses to build if a signature here drifts from the one whose selector
    /// feeds `type(...).interfaceId`. The published id and the implemented surface cannot
    /// disagree, which a hardcoded constant cannot promise.
    /// @dev ERC-7575's id is deliberately NOT claimed. `share()` below answers the part of that
    /// standard this vault needs, but the rest of its surface is not implemented, and claiming an
    /// id for a surface that is only partly there is the same failure as publishing a wrong one.
    function supportsInterface(bytes4 interfaceId) public pure override returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IERC4626).interfaceId
            || interfaceId == type(IERC7540Operator).interfaceId || interfaceId == type(IERC7540Redeem).interfaceId;
    }

    /// @inheritdoc IVifiUSDC
    function share() external view returns (address) {
        return address(this);
    }

    /// @inheritdoc IVifiUSDC
    function openEpochIndex() external view returns (uint64) {
        return epochIndex;
    }

    /// @inheritdoc IVifiUSDC
    function settlementEpochIndex() external view returns (uint64) {
        return settlementEpoch;
    }

    /// @inheritdoc IVifiUSDC
    function outstandingObligationTotal() external view returns (uint256) {
        return outstandingObligation;
    }

    /// @inheritdoc IVifiUSDC
    function epochAt(uint64 index)
        external
        view
        returns (
            uint64 cutoffTime,
            uint64 eligibleTime,
            uint256 sharesRequested,
            uint256 pE,
            uint256 obligation,
            uint256 paid
        )
    {
        Epoch storage current = epochs[index];
        return (
            current.cutoffTime,
            current.eligibleTime,
            current.sharesRequested,
            current.pE,
            current.obligation,
            current.paid
        );
    }

    /// @inheritdoc IVifiUSDC
    function epochTiming() external view returns (uint64, uint64) {
        return (cooldown, epochLength);
    }

    /// @inheritdoc IVifiUSDC
    function fees() external view returns (uint16, uint16, uint16, uint16) {
        return (entryFeeBps, exitFeeBps, mgmtFeeBps, perfFeeBps);
    }
}
