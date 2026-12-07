// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for marking the AYC position and realizing its losses on the core
interface IRealizer {
    /// @notice Emitted when depth is pulled out of the live currencies to cover an AYC loss
    /// @dev Emitted by realizeForLoss, and by markYield when its loss escalates
    /// @param residual The unbooked loss at the call, in USDC 6 dp
    /// @param realized The amount raised from positions and written down, in USDC 6 dp
    /// @param unmet The part of the loss not placed, in USDC 6 dp. With no close due, what the live currencies
    /// could not raise. Once a close was due, what is past the Guarantors' rent and every holder's claim
    event Realized(uint256 residual, uint256 realized, uint256 unmet);

    /// @notice Emitted when a mark leaves a loss standing past what the vault's claim can absorb
    /// @dev Emitted once per mark: by markYield, and by declareTermination and enforceTermination for the mark they
    /// make before their close. The figure is the whole loss that stands past the claim when the mark ends, with each
    /// venue's fall counted once. It is a level, not a flow: a loss that stays unbooked is reported again by every
    /// later mark until it is placed, so never add the figures up. A close does not book it. A close that the raise
    /// forces makes its own marks and emits nothing for them: this event reports the mark that began the raise, and
    /// Realized reports the raise. A raise that a mark starts is always reported here first. Not emitted when the
    /// claim covers the loss. Informational: do not use it to decide a payment
    /// @param shortfall The loss standing past the vault's claim, in USDC 6 dp
    event ShortfallUnbooked(uint256 shortfall);

    /// @notice Emitted when a loss lowers a currency's rent book
    /// @param ccy The currency whose rent book was written down
    /// @param amount The rent written off, in USDC 6 dp
    event RentWrittenDown(bytes32 indexed ccy, uint256 amount);

    /// @notice Emitted when a loss lowers a closed currency's holders' claims
    /// @dev The cut is final: a later gain or loss does not reverse it
    /// @param ccy The currency whose claims were written down
    /// @param amount The claims written off, in USDC 6 dp
    event ClaimsWrittenDown(bytes32 indexed ccy, uint256 amount);

    /// @notice Marks the AYC position, crediting any gain to the currencies and absorbing any loss
    /// @dev VifiKeeper only. A loss the ledgers cannot absorb escalates into realizeForLoss, which can
    /// unwind depth, terminate currencies and write the Guarantors' rent and the holders' claims down. A mark
    /// that finds no shortfall measures the books against the backing it read, with no further venue call: it ends
    /// an open pending-loss record when at most the rounding allowance is unplaced, books a loss that the vault's
    /// claim covers, and sends a loss past the claim to the raise, which closes currencies once the window has run.
    /// A loss that stands past the claim after the mark is reported by ShortfallUnbooked before any raise, and
    /// again by each later mark while it stands. Each venue read runs under a fixed gas cap. Reverts as a whole,
    /// before any venue call, when the gas left is below what every venue read of the mark can use; give the
    /// transaction that gas or more. An escalation into the raise follows the same rule, for its write-down and for
    /// the mark of each currency it terminates
    /// @return y The gain recognized, in USDC 6 dp
    function markYield() external returns (uint256 y);

    /// @notice Pulls depth out of every live currency, pro rata, until the AYC loss is covered
    /// @dev VifiKeeper only. Raises what the pools can give up now. A currency is terminated only when the
    /// loss passes the unreserved float plus the live currencies' equity at exit value, read before the
    /// pulls, or when a loss above the rounding allowance of the claim gates (two raw USDC units for each registered
    /// currency) has stood pending for longer than pendingLossWindow.
    /// A loss that equity covers but the pools could not raise stays pending, cuts nobody, and the
    /// vault refuses share operations until a later mark places it, the venue recovers, or the window ends and
    /// the live currencies close in registry order until it is booked. Once a close was
    /// due, what the positions cannot cover writes the Guarantors' rent down, in proportion to each
    /// currency's rent. Once no currency is live, what the rent cannot cover writes the closed currencies'
    /// claims down, in proportion to each escrow, and a holder is paid the share that is left. A loss past
    /// every claim stays unbooked, and the vault's redeemers and the manager purse wait for it. Reverts as a
    /// whole when the gas left is below what the venue reads of a write-down can use, or what the venue
    /// reads of the mark that each currency it terminates makes can use
    /// @return realized The amount raised and written down, in USDC 6 dp
    /// @return unmet The part of the loss not placed, in USDC 6 dp. With no close due, what the live
    /// currencies could not raise. Once a close was due, what is past the Guarantors' rent and every holder's
    /// claim
    function realizeForLoss() external returns (uint256 realized, uint256 unmet);

    /// @notice Returns when the loss that is still unbooked was first found, or zero when none is pending
    /// @dev A raise that leaves a loss above the rounding allowance of the claim gates unplaced opens the record,
    /// and a raise or a mark that finds no such loss ends it. A venue silent at a mark counts at its watermark and
    /// hides its loss, so such a mark can end it. It is read at marks and raises, so it can lag the books until the
    /// next one. Monitor it: the
    /// record plus pendingLossWindow is when a currency closes. Informational: do not use it to decide a payment
    /// @return The timestamp the record was opened, or zero
    function pendingLossSince() external view returns (uint256);

    /// @notice Returns how long a loss above the rounding allowance may stay unbooked before the raise closes
    /// currencies to book it
    /// @dev Set at deployment inside a compiled range, and no role can change it
    /// @return The window, in seconds
    function pendingLossWindow() external view returns (uint256);

    /// @notice Returns what the AYC position at venue was worth at its last mark
    /// @param venue The AYC adapter
    /// @return The value at the last mark, in USDC 6 dp
    function aycMarked(address venue) external view returns (uint256);

    /// @notice Returns the amount realizeForLoss would pull out of id at the current state
    /// @dev Reads the vpAMM position, which a swap moves; not a settlement or termination quote
    /// @param id The currency
    /// @return The amount, in USDC 6 dp
    function realizationShare(bytes32 id) external view returns (uint256);
}
