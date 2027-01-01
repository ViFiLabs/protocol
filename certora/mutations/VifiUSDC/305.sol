/* ── MUTATION VifiUSDC #305 ──────────────────────────────
 * @desc:   a fee change no longer marks the yield before it bills the elapsed fees, so the old performance rate is billed on a share price no mark refreshed.
 * @rules:  hlVuAFeeChangeBillsTheOldPerformanceRateOnlyAfterAMark
 * @conf:   certora/confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark.conf
 * @target: src/vault/VifiUSDC.sol
 * Was:     (setFees) if (totalSupply() != 0) _markBeforePricing();
 * Now:     // MUTATION: a fee change no longer marks the yield before it bills the elapsed fees
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Errors} from "src/utils/Errors.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {UUPSLogic} from "src/utils/UUPSLogic.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {IDepth, DEPTH_FEE_FLOOR_MULTIPLE, DEPTH_FEE_FLOOR_LEGS} from "src/interfaces/core/IDepth.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {IERC7540Operator, IERC7540Redeem} from "src/interfaces/erc7540/IERC7540.sol";
import {VifiUSDCStorage, USDC_TO_WAD, SHARE_PRICE_TO_USDC} from "src/vault/VifiUSDCStorage.sol";
import {ICustodian} from "src/interfaces/core/ICustodian.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";

/// @notice The VifiKeeper entry the vault calls to mark AYC yield in a fresh lock
interface IVifiKeeperMark {
    function markYield() external returns (uint256 y);
}

/// @notice vifiUSDC: an ERC-4626 share over the core's float, with synchronous deposits and ERC-7540
/// redemptions settled in epochs
/// @dev The core holds the USDC. Extends OZ ERC4626 and keeps its virtual-offset conversion, moved into WAD.
/// redeem and withdraw keep their ERC-4626 selectors with ERC-7540 controller semantics. The share carries
/// ERC-2612 permit for pools and routers that pull shares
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
    UUPSLogic,
    IVifiUSDC,
    IERC165,
    IERC7540Operator,
    IERC7540Redeem
{
    using SafeERC20 for IERC20;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Errors (existing ABI)                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Modifiers Definition                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Calls _onlyGovernance so the check's bytecode is emitted once
    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _metaVifi, address _usdc, address _governance)
        ERC20("", "")
        ERC20Permit("ViFi USDC")
        ERC4626(IERC20(_usdc))
        VifiUSDCStorage(_metaVifi, _usdc, _governance)
        UUPSLogic(_metaVifi, DataTypes.UpgradeKind.Vault)
    {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Initializer ( for vifiUSDC )               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IVifiUSDC
    function initialize(uint64 _cooldown, uint64 _epochLength) external initializer {
        _checkEpochTiming(_cooldown, _epochLength);
        cooldown = _cooldown;
        epochLength = _epochLength;

        // The first epoch opens now and closes one epoch length out. settlementEpoch starts level with it,
        // so epochs are settled in order from the first request.
        epochIndex = 1;
        settlementEpoch = 1;
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp is far below 2**64
        epochs[1].cutoffTime = uint64(block.timestamp) + _epochLength;
        epochs[1].eligibleTime = epochs[1].cutoffTime + _cooldown;

        // Started now, so the first accrual never reads a zero timestamp and bills for all time before it.
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp is far below 2**64
        lastFeeAccrual = uint64(block.timestamp);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Refused while a guarded function runs, so a venue call cannot change the logic part way through.
    function upgradeToAndCall(address newImplementation, bytes memory data) public payable override nonReentrant {
        super.upgradeToAndCall(newImplementation, data);
    }

    /// @inheritdoc IVifiUSDC
    function setEpochTiming(uint64 _cooldown, uint64 _epochLength) external onlyGovernance nonReentrant {
        _requireNotPaused();
        _checkEpochTiming(_cooldown, _epochLength);
        // Roll first, so the open epoch keeps the deadlines it opened with and the new timing applies
        // from the next one. A retiming must never move a cutoff a requester already relied on.
        _rollOpenEpoch();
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
        _requireNotPaused();
        if (_entryFeeBps > MAX_ENTRY_FEE_BPS) revert Errors.Vault__FeeAboveCap(_entryFeeBps, MAX_ENTRY_FEE_BPS);
        if (_exitFeeBps > MAX_EXIT_FEE_BPS) revert Errors.Vault__FeeAboveCap(_exitFeeBps, MAX_EXIT_FEE_BPS);
        if (_mgmtFeeBps > MAX_MGMT_FEE_BPS) revert Errors.Vault__FeeAboveCap(_mgmtFeeBps, MAX_MGMT_FEE_BPS);
        if (_perfFeeBps > MAX_PERF_FEE_BPS) revert Errors.Vault__FeeAboveCap(_perfFeeBps, MAX_PERF_FEE_BPS);
        // Each fee alone covers its share of the depth fee floor, so a deposit's entry fee plus whatever
        // exit fee its epoch later charges still meets the floor, even after a fee change.
        uint256 minimumLegFee =
            Math.ceilDiv(IDepth(i_metaVifi).depthNavCapBps() * DEPTH_FEE_FLOOR_MULTIPLE, DEPTH_FEE_FLOOR_LEGS);
        if (_entryFeeBps < minimumLegFee) revert Errors.Vault__EntryFeeBelowDepthFloor(_entryFeeBps, minimumLegFee);
        if (_exitFeeBps < minimumLegFee) revert Errors.Vault__ExitFeeBelowDepthFloor(_exitFeeBps, minimumLegFee);

        // MUTATION: a fee change no longer marks the yield before it bills the elapsed fees
        // Accrue fees on marked gain and elapsed time at the rates in effect before this call.
        _accrueTimeFees();

        if (perfFeeBps == 0 && _perfFeeBps != 0) {
            uint256 baseline = sharePrice();
            if (baseline > highWaterMark) highWaterMark = baseline;
        }
        entryFeeBps = _entryFeeBps;
        exitFeeBps = _exitFeeBps;
        // An open epoch nobody has joined has no queued request to protect, so it takes the new rate. An
        // epoch holding a request, open or past its cutoff, keeps the rate it opened with.
        uint64 open = epochIndex;
        if (epochs[open].sharesRequested == 0) epochs[open].exitFeeBps = _exitFeeBps;
        mgmtFeeBps = _mgmtFeeBps;
        perfFeeBps = _perfFeeBps;
        _settleFees();
        emit FeesSet(_entryFeeBps, _exitFeeBps, _mgmtFeeBps, _perfFeeBps);
    }

    /// @inheritdoc IERC7540Operator
    function setOperator(address operator, bool approved) external override returns (bool) {
        _requireNotPaused();
        if (operator == msg.sender) revert Errors.Vault__SelfOperator();
        operators[msg.sender][operator] = approved;
        emit OperatorSet(msg.sender, operator, approved);
        return true;
    }

    /// @inheritdoc IVifiUSDC
    function rollOpenEpoch() external returns (uint64) {
        _requireNotPaused();
        return _rollOpenEpoch();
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
        uint256 fee = _entryFee(assets);
        shares = _convertToShares(assets - fee, Math.Rounding.Floor);
        if (shares == 0) revert Errors.Vault__ZeroShares();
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
        if (shares == 0) revert Errors.Vault__ZeroShares();
        assets = _grossForShares(shares, liveNav());
        _checkDeposit(assets);
        _settleDeposit(assets, _entryFee(assets), shares, receiver);
    }

    /// @inheritdoc IERC7540Redeem
    function requestRedeem(uint256 shares, address controller, address owner)
        external
        override
        nonReentrant
        returns (uint256 requestId)
    {
        _requireNotPaused();
        if (shares == 0) revert Errors.Vault__ZeroShares();
        if (owner != msg.sender && !operators[owner][msg.sender]) revert Errors.Vault__NotAuthorized(owner);
        if (controller == address(0) || controller == address(this)) {
            revert Errors.Vault__InvalidController(controller);
        }

        uint64 epoch = _rollOpenEpoch();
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
        _rollOpenEpoch();

        uint64 epoch = settlementEpoch;
        Epoch storage current = epochs[epoch];
        if (current.fulfilled) revert Errors.Vault__AlreadyFulfilled(epoch);
        if (block.timestamp < current.eligibleTime) revert Errors.Vault__EpochNotEligible(epoch, current.eligibleTime);

        _markBeforePricing();
        _requireNoPendingTermination();
        _accrueTimeFees();

        uint256 batch = current.sharesRequested;
        uint256 supply = totalSupply();

        // Priced before the burn, while the escrowed shares are still in supply.
        // Deviates: price on NAV net of amounts still owed to earlier claimants, including funded claims
        // that have yet to be collected.
        uint256 price = Math.mulDiv(liveNav() + _virtualAssets(), 1e18, supply + 10 ** _decimalsOffset());

        uint256 grossObligations = Math.mulDiv(batch, price, SHARE_PRICE_TO_USDC);
        uint256 fee = Math.mulDiv(grossObligations, current.exitFeeBps, BPS, Math.Rounding.Ceil);

        current.pE = price;
        current.obligation = grossObligations - fee;
        current.fulfilled = true;
        outstandingObligation += current.obligation;

        if (batch != 0) _burn(address(this), batch);

        emit EpochFulfilled(epoch, price, batch, current.obligation);

        // Queued, not booked: the fee ranks behind the redeemers it was charged on, so it is booked
        // only after the epoch is funded, from float no epoch needs. _settleFees funds the epoch first.
        pendingFees += fee;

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
        _requireNotPaused();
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
        if (shares > available) revert Errors.Vault__ExceedsClaimable(shares, available);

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

        // An unfulfilled head request has no obligation yet. Refuse before dividing by it.
        uint256 obligation = epochs[epoch].obligation;
        if (obligation == 0) revert Errors.Vault__ExceedsClaimable(assets, 0);

        // Rounded up, so the claimant gives up the share dust and the epoch never pays more than it
        // was funded. The payout side rounds down; the two directions are deliberate.
        shares = Math.mulDiv(assets, epochs[epoch].sharesRequested, obligation, Math.Rounding.Ceil);

        uint256 available = _claimable(epoch, controller);
        if (shares > available) revert Errors.Vault__ExceedsClaimable(shares, available);

        _deliver(epoch, controller, receiver, shares, assets);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Passes only when VifiGovernance allows the call immediately. A role with an execution delay
    /// comes through AccessManager schedule and execute, where the manager itself is the caller
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert Errors.Vault__NotGovernance(msg.sender, msg.sig);
    }

    /// @dev Reverts while the core's global pause is in force. The vault reads no currency pause
    function _requireNotPaused() internal view {
        if (block.timestamp < ICircuitBreaker(i_metaVifi).pausedUntil()) revert Errors.Vault__ProtocolPaused();
    }

    function _rollOpenEpoch() internal returns (uint64) {
        uint64 index = epochIndex;
        uint64 cutoff = epochs[index].cutoffTime;

        // The window is half-open: a request at exactly the cutoff joins the next epoch, so no
        // timestamp belongs to two epochs.
        if (block.timestamp < cutoff) return index;

        // One epoch however long the vault sat idle: the next cutoff is the first grid point after
        // now. Cutoffs stay whole epoch lengths apart, never measured from now, so windows do not drift.
        uint64 length = epochLength;
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp is far below 2**64
        cutoff += ((uint64(block.timestamp) - cutoff) / length + 1) * length;
        uint64 eligible = cutoff + cooldown;

        index += 1;
        epochs[index].cutoffTime = cutoff;
        epochs[index].eligibleTime = eligible;
        epochs[index].exitFeeBps = exitFeeBps;
        epochIndex = index;
        emit EpochOpened(index, cutoff, eligible);
        return index;
    }

    /// @dev Blocks deposits and fulfilment, which set a price, while a silent AYC venue is frozen. Claims
    /// on a priced epoch keep their fixed price, so they stay open
    function _requireNotFrozen() internal view {
        (,, uint256 held) = IAYCRegistry(i_metaVifi).aycStatus();
        if (held != 0) revert Errors.AYC__VenueFrozen(held);
    }

    /// @dev The caller must be the controller or its operator. An ERC-20 allowance is not enough: it lets
    /// someone move shares, not decide where a controller's proceeds go
    function _authorized(address controller) internal view {
        if (msg.sender != controller && !operators[controller][msg.sender]) {
            revert Errors.Vault__NotAuthorized(controller);
        }
    }

    /// @dev Accrues the management and performance fees into pendingFees. Fees come out of NAV; no share
    /// is minted for them. Must run before any rate change, mint or burn, so a fee is never billed at a rate
    /// not then in force, nor charged to capital that arrived after it was earned. The high-water mark is
    /// set at the price before the performance fee and never lowered, so a drawdown and recovery is not
    /// billed twice
    function _accrueTimeFees() internal {
        uint64 last = lastFeeAccrual;
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp is far below 2**64
        uint64 present = uint64(block.timestamp);
        uint16 mgmt = mgmtFeeBps;
        uint16 perf = perfFeeBps;
        uint256 supply = totalSupply();
        lastFeeAccrual = present;
        if ((mgmt == 0 && perf == 0) || supply == 0) return;

        uint256 booked = liveNav();
        uint256 mgmtOwed; // WAD

        if (mgmt != 0 && present != last) {
            // One accrual never charges more than the NAV it is charged on, however long the gap.
            mgmtOwed = Math.min(Math.mulDiv(booked, uint256(mgmt) * (present - last), uint256(BPS) * 365 days), booked);
        }
        uint256 owed = mgmtOwed;
        // The performance check runs on every call, not once per block, so a fulfilment in the same
        // block as an earlier accrual still charges the gain its own mark booked. Only the
        // management fee waits for time to pass.
        if (perf != 0) {
            // Measured on the price after the management fee, or the management fee itself would be
            // billed as performance.
            uint256 net = booked > mgmtOwed ? booked - mgmtOwed : 0;
            uint256 price = Math.mulDiv(net + _virtualAssets(), 1e18, supply + 10 ** _decimalsOffset());
            if (price > highWaterMark) {
                owed += Math.mulDiv(Math.mulDiv(price - highWaterMark, supply, 1e18), perf, BPS);
                highWaterMark = price;
            }
        }

        // Floored to USDC, with the remainder carried to the next accrual so frequent accruals do not
        // round the fee away. Queued, not booked: the caller books it through _settleFees.
        owed += feeDustWad;
        pendingFees += owed / USDC_TO_WAD;
        feeDustWad = owed % USDC_TO_WAD;
    }

    /// @dev Funds the settlement epoch first, then books queued fees from the float left over. A fee ranks
    /// behind redeemers whose shares have burned, and one the float cannot cover waits rather than reverting
    function _settleFees() internal {
        // Funds first, fee or no fee, so fresh float reaches a priced epoch before anything else.
        _fund(settlementEpoch);
        uint256 pending = pendingFees;
        if (pending == 0) return;
        pendingFees = pending - ICustodian(i_metaVifi).accrueManagerFee(pending);
    }

    /// @dev 12, so shares have 18 decimals over 6-dp USDC. With _virtualAssets, the vault opens at one share
    /// per dollar
    function _decimalsOffset() internal pure override returns (uint8) {
        return 12;
    }

    /// @dev The virtual assets opposite the virtual shares, WAD: OZ's one asset unit, expressed in WAD
    function _virtualAssets() internal pure returns (uint256) {
        return USDC_TO_WAD;
    }

    /// @dev OZ's conversion, but dividing by the unrounded WAD liveNav rather than totalAssets. The 6-dp
    /// totalAssets is floored, and dividing by it would mint a depositor more shares than the NAV supports
    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view override returns (uint256) {
        return _toShares(assets, liveNav(), rounding);
    }

    /// @dev The inverse of _convertToShares, returning USDC 6 dp
    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view override returns (uint256) {
        return _toAssets(shares, liveNav(), rounding);
    }

    /// @dev _convertToShares at a given netted NAV, WAD
    function _toShares(uint256 assets, uint256 netNav, Math.Rounding rounding) internal view returns (uint256) {
        return
            Math.mulDiv(
                assets * USDC_TO_WAD, totalSupply() + 10 ** _decimalsOffset(), netNav + _virtualAssets(), rounding
            );
    }

    /// @dev _convertToAssets at a given netted NAV, WAD
    function _toAssets(uint256 shares, uint256 netNav, Math.Rounding rounding) internal view returns (uint256) {
        uint256 wad = Math.mulDiv(shares, netNav + _virtualAssets(), totalSupply() + 10 ** _decimalsOffset(), rounding);
        return rounding == Math.Rounding.Ceil ? Math.ceilDiv(wad, USDC_TO_WAD) : wad / USDC_TO_WAD;
    }

    /// @dev The netted NAV plus the gain each listed venue shows over its own watermark, WAD. A venue's
    /// principal is already in the NAV, so only the part over its watermark is added. A venue that does not
    /// answer adds nothing, and a loss in one venue never offsets a gain in another. The gain already paid
    /// out of a venue and not yet marked is added whole, and the mark books at most that much. It is never
    /// below the NAV a deposit prices at after its mark, so previews never promise more than a deposit or mint
    /// delivers
    function _previewNav() internal view returns (uint256) {
        uint256 unmarked; // USDC 6 dp
        uint256 count = IAYCRegistry(i_metaVifi).adapterCount();
        for (uint256 i = 0; i < count; i++) {
            address venue = IAYCRegistry(i_metaVifi).adapters(i);
            uint256 readGas = IAYCRegistry(i_metaVifi).admissionParams(venue).readGas;
            try IBaseAYCAdapter(venue).valuationInUSDC{gas: readGas}() returns (uint256 live) {
                uint256 marked = IRealizer(i_metaVifi).aycMarked(venue);
                if (live > marked) unmarked += live - marked;
            } catch {}
        }
        unmarked += IAYCRegistry(i_metaVifi).pendingGain();
        return liveNav() + unmarked * USDC_TO_WAD; // widening is exact
    }

    /// @dev The fee charged on gross USDC, rounded up to a raw unit.
    function _entryFee(uint256 assets) internal view returns (uint256) {
        return Math.mulDiv(assets, entryFeeBps, BPS, Math.Rounding.Ceil);
    }

    /// @dev The minimum gross USDC that leaves enough net assets after the rounded-up entry fee.
    function _grossForShares(uint256 shares, uint256 netNav) internal view returns (uint256) {
        uint256 net = _toAssets(shares, netNav, Math.Rounding.Ceil);
        return Math.mulDiv(net, BPS, BPS - entryFeeBps, Math.Rounding.Ceil);
    }

    /// @dev Whether a deposit or mint can go through: not paused, no termination pending, no frozen silent
    /// venue, no loss awaiting its mark, and a defined price
    function _depositOpen() internal view returns (bool) {
        if (_isPaused()) return false;
        (,, uint256 frozenHeld) = IAYCRegistry(i_metaVifi).aycStatus();
        if (frozenHeld != 0) return false;
        (,, bool lossMarked) = ICustodian(i_metaVifi).vaultLiquidity();
        if (!lossMarked || ITerminator(i_metaVifi).terminationPending()) return false;
        return _priceDefined();
    }

    /// @dev Asks the core to reserve up to what a priced epoch still owes and records what it reserved.
    /// The amount is never caller-supplied, so an epoch only becomes claimable against cash the core has
    /// set aside; the core's other uses of the float then stop short of it. Raising the cash is the
    /// keeper's job, not this contract's
    function _fund(uint64 epoch) internal returns (uint256 assets) {
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled) return 0;

        uint256 need = current.obligation - current.paid;
        if (need != 0) {
            assets = ICustodian(i_metaVifi).reserveFloat(need);
            if (assets != 0) {
                current.paid += assets;
                emit EpochFunded(epoch, assets, current.paid);
            }
        }

        // Epochs settle in order: the next is neither priced nor funded until this one is whole. Cash
        // goes first-come across epochs and pro rata within one, so no claim depends on call timing.
        if (current.paid == current.obligation && settlementEpoch == epoch) settlementEpoch = epoch + 1;
    }

    /// @dev Shares to USDC at the epoch's rate after the exit fee, rounded down.
    /// Deviates: converts at the obligation per share requested, not at pE. The obligation already has the
    /// exit fee taken out, and pE would pay it out a second time
    function _settlementAssets(uint64 epoch, uint256 shares) internal view returns (uint256) {
        Epoch storage current = epochs[epoch];
        return Math.mulDiv(shares, current.obligation, current.sharesRequested);
    }

    /// @dev Effects before interactions: the claim is written down before the float is released and drawn
    /// and the USDC sent, so a re-entrant call sees the money already counted as paid
    function _deliver(uint64 epoch, address controller, address receiver, uint256 shares, uint256 assets) internal {
        if (receiver == address(this)) revert Errors.Vault__ReceiverIsVault(receiver);
        if (shares == 0 || assets == 0) revert Errors.Vault__ZeroAssets();

        claimed[epoch][controller] += shares;
        epochClaimedShares[epoch] += shares;
        epochDelivered[epoch] += assets;
        outstandingObligation -= assets;
        uint256 release = _closeEpoch(epoch);

        if (release != 0) ICustodian(i_metaVifi).releaseFloat(release);
        uint256 paid = ICustodian(i_metaVifi).drawFloat(assets);
        if (paid == 0 && assets != 1) revert Errors.Vault__ZeroAssets();
        if (assets - paid > MAX_CLAIM_FRICTION) revert Errors.Vault__ClaimFrictionTooHigh(assets - paid);
        if (paid != 0) IERC20(i_usdc).safeTransfer(receiver, paid);

        emit Withdraw(msg.sender, receiver, controller, paid, shares);
    }

    /// @dev The controller's earliest request that can still pay, discharging the spent and dust requests
    /// it passes. The cursor only moves forward. Reverts Vault__NothingToClaim when none is left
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
        revert Errors.Vault__NothingToClaim();
    }

    /// @dev The controller's pro-rata share of what the epoch has been funded, less what it has claimed.
    /// Computed on demand, so funding writes one epoch counter instead of touching every redeemer
    function _claimable(uint64 epoch, address controller) internal view returns (uint256) {
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled || current.obligation == 0 || !_hasPayableRequest(epoch, controller)) return 0;
        // Floored, so the claims across an epoch can never add up to more than it was funded.
        uint256 taken = claimed[epoch][controller];
        uint256 entitled = Math.mulDiv(requested[epoch][controller], current.paid, current.obligation);
        uint256 available = entitled > taken ? entitled - taken : 0;
        (uint256 reserved, uint256 backing,) = ICustodian(i_metaVifi).vaultLiquidity();
        // Every claim waits while the float cannot cover the reservations, so early claimants cannot
        // drain what the others are owed.
        return backing < reserved || _settlementAssets(epoch, available) == 0 ? 0 : available;
    }

    function _prepareDeposit() internal {
        _requireNotPaused();
        _requireNotFrozen();
        _rollOpenEpoch();
        _markBeforePricing();
        _requireNoPendingTermination();
        _accrueTimeFees();
    }

    function _requireNoPendingTermination() internal view {
        if (ITerminator(i_metaVifi).terminationPending()) revert Errors.Vault__TerminationPending();
    }

    /// @dev Every price is set on a fresh mark. Reverts while a loss awaits marking; the keeper marks losses
    /// first. Books the AYC gain each venue's rate bound allows through VifiKeeper.markYield. A gain above a
    /// bound stays unbooked and is not in the price, so a deposit buys in below it and a redeemer is paid
    /// without it. Accepted: it arises only for a gain larger than a venue's allowance
    function _markBeforePricing() internal {
        (,, bool lossMarked) = ICustodian(i_metaVifi).vaultLiquidity();
        if (!lossMarked) revert Errors.Vault__LossNotMarked();
        IVifiKeeperMark(IBindings(i_metaVifi).keeper()).markYield();
    }

    function _checkDeposit(uint256 assets) internal view {
        if (assets == 0) revert Errors.Vault__ZeroAssets();
        if (totalSupply() == 0 && assets < MIN_FIRST_DEPOSIT) {
            revert Errors.Vault__FirstDepositTooSmall(assets, MIN_FIRST_DEPOSIT);
        }
        if (!_priceDefined()) revert Errors.Vault__PriceUndefined();
    }

    /// @dev Whether a deposit has a price that does not pay someone else's claim. With shares live, the
    /// holders' equity must be positive. With none, the NAV must still cover the unpaid obligations and
    /// pending fees, or new money would pay that shortfall; liveNav alone stops at zero and cannot tell an
    /// empty vault from one in deficit
    function _priceDefined() internal view returns (bool) {
        if (totalSupply() != 0) return liveNav() != 0;
        return ICustodian(i_metaVifi).nav() >= (outstandingObligation + pendingFees) * USDC_TO_WAD;
    }

    function _settleDeposit(uint256 assets, uint256 fee, uint256 shares, address receiver) internal {
        if (receiver == address(this)) revert Errors.Vault__ReceiverIsVault(receiver);
        if (totalSupply() == 0) {
            // Keep the old peak, and raise it to a higher entry price so new money is not billed as gain.
            uint256 baseline = Math.mulDiv(
                liveNav() + (assets - fee) * USDC_TO_WAD + _virtualAssets(), 1e18, shares + 10 ** _decimalsOffset()
            );
            if (baseline > highWaterMark) highWaterMark = baseline;
        }
        _mint(receiver, shares);
        IERC20(i_usdc).safeTransferFrom(msg.sender, address(this), assets);
        IERC20(i_usdc).forceApprove(i_metaVifi, assets);
        ICustodian(i_metaVifi).putFloat(assets);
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
        if (release != 0) ICustodian(i_metaVifi).releaseFloat(release);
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
        return block.timestamp < ICircuitBreaker(i_metaVifi).pausedUntil();
    }

    /// @dev Request ids are epoch indices. Rejects zero and ids that do not fit in uint64
    function _epochOf(uint256 requestId) internal pure returns (uint64 epoch, bool valid) {
        if (requestId == 0 || requestId > type(uint64).max) return (0, false);
        // forge-lint: disable-next-line(unsafe-typecast) , the line above returns for every value that would not fit
        return (uint64(requestId), true);
    }

    /// @dev The view form of _headEpoch: finds the head without moving the cursor or discharging anything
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
        uint256 booked = ICustodian(i_metaVifi).nav();
        // Unbooked fees are owed to the manager as the obligations are owed to claimants, so both
        // come off before the holders' price.
        uint256 senior = (outstandingObligation + pendingFees) * USDC_TO_WAD; // widening is exact
        // Zero rather than a revert: the NAV moves under obligations fixed at fulfilment and can fall
        // below them. A revert would break totalAssets, both conversions and the deposit gate at once.
        return booked > senior ? booked - senior : 0;
    }

    /// @inheritdoc IVifiUSDC
    function sharePrice() public view returns (uint256) {
        return Math.mulDiv(liveNav() + _virtualAssets(), 1e18, totalSupply() + 10 ** _decimalsOffset());
    }

    /// @dev The EIP-712 name, which the code holds. ERC20 keeps its own in storage that only a constructor
    /// writes, and a proxy runs no constructor of the logic.
    function name() public view override(ERC20, IERC20Metadata) returns (string memory) {
        return _EIP712Name();
    }

    /// @dev Kept in code for the same reason as name().
    function symbol() public pure override(ERC20, IERC20Metadata) returns (string memory) {
        return "vifiUSDC";
    }

    /// @dev Resolves the two ERC-20 inheritance paths to ERC4626's 18 decimals
    function decimals() public view override(ERC4626, ERC20) returns (uint8) {
        return ERC4626.decimals();
    }

    /// @inheritdoc IVifiUSDC
    function totalAssets() public view override(ERC4626, IVifiUSDC) returns (uint256) {
        return liveNav() / USDC_TO_WAD;
    }

    /// @inheritdoc IVifiUSDC
    function previewDeposit(uint256 assets) public view override(ERC4626, IVifiUSDC) returns (uint256) {
        return _toShares(assets - _entryFee(assets), _previewNav(), Math.Rounding.Floor);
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
        revert Errors.Vault__AsyncFlowHasNoPreview();
    }

    /// @inheritdoc IVifiUSDC
    function previewWithdraw(uint256) public pure override(ERC4626, IVifiUSDC) returns (uint256) {
        revert Errors.Vault__AsyncFlowHasNoPreview();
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

    /// @notice Returns whether this contract implements interfaceId
    /// @dev Claims ERC-165, ERC-4626, ERC-7575 and the two ERC-7540 interfaces; integrators take the
    /// asynchronous path on the redeem id. Ids are computed from inherited interfaces, never hardcoded. The
    /// ERC-7575 id is the ERC-4626 id plus share()
    function supportsInterface(bytes4 interfaceId) public pure override returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IERC4626).interfaceId
            || interfaceId == type(IERC4626).interfaceId ^ IVifiUSDC.share.selector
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
    /// @dev Walks from the settlement epoch to the open one, so an epoch behind one that is priced but not yet
    /// funded counts too. Only epochs from the settlement epoch on can be unpriced, and an epoch opens at most
    /// once per epoch length, so the walk is as long as the queue of unpriced epochs
    function eligibleUnstruckEpoch() external view returns (bool pending) {
        uint64 last = epochIndex;
        for (uint64 epoch = settlementEpoch; epoch <= last; epoch++) {
            Epoch storage current = epochs[epoch];
            if (block.timestamp >= current.eligibleTime && !current.fulfilled && current.sharesRequested != 0) {
                return true;
            }
        }
        return false;
    }

    /// @inheritdoc IVifiUSDC
    function outstandingObligationTotal() external view returns (uint256) {
        return outstandingObligation;
    }

    /// @inheritdoc IVifiUSDC
    /// @dev One read, no walk: an epoch is priced only while it is the settlement epoch, and the settlement
    /// epoch moves on once it is fully funded or closed, so no later epoch can be priced and unfunded. An
    /// unpriced epoch has obligation and paid at zero
    function fundingShortfall() external view returns (uint256) {
        Epoch storage current = epochs[settlementEpoch];
        return current.obligation - current.paid;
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
