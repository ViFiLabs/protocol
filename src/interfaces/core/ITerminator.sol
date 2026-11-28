// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Interface for currency termination on the core
interface ITerminator {
    /// @notice Emitted when the Guardian co-signs termination of a currency
    /// @param ccy The currency co-signed
    /// @param cosignedAt The timestamp of the co-sign
    event TerminationCosigned(bytes32 indexed ccy, uint256 cosignedAt);

    /// @notice Emitted by VifiKeeper when the Curator terminates a co-signed currency
    /// @param id The currency
    /// @param curator The Curator that called
    event TerminationDeclared(bytes32 indexed id, address indexed curator);

    /// @notice Emitted when a currency is terminated: its vpAMM position is unwound, its parked books
    /// are cancelled and its rate is locked
    /// @param id The currency
    /// @param lockedD The rate every later claim is settled at, WAD
    /// @param wF The circulating FT at termination, WAD
    /// @param vaultTake The amount the Vault's share was paid to the float, in USDC 6 dp
    event Terminated(bytes32 indexed id, uint256 lockedD, uint256 wF, uint256 vaultTake);

    /// @notice Emitted when a holder claims against a terminated currency
    /// @param ccy The currency
    /// @param holder The holder whose FT was burnt and who was paid
    /// @param fiat The FT burnt, WAD
    /// @param rBurnt DEPRECATED: always zero, since termination cancels the parked R. Kept so the event
    /// signature stays stable
    /// @param usdcOut The amount paid, in USDC 6 dp
    event Claimed(bytes32 indexed ccy, address indexed holder, uint256 fiat, uint256 rBurnt, uint256 usdcOut);

    /// @notice Co-signs termination of id, letting the Curator terminate it
    /// @dev Guardian only. Valid for seven days; calling again restarts that window
    /// @param id The currency to co-sign
    function cosignTermination(bytes32 id) external;

    /// @notice Terminates a co-signed currency on the Curator's behalf
    /// @dev VifiKeeper only. Reverts unless the Guardian's latest co-sign is still valid. It marks the AYC
    /// venues first, and reverts as a whole if the gas left is below what every venue read of the mark can
    /// use
    /// @param id The currency to terminate
    /// @return vaultTake The amount the Vault's share was paid to the float, in USDC 6 dp
    function declareTermination(bytes32 id) external returns (uint256 vaultTake);

    /// @notice Whether a live currency is close enough to termination to hold vault share pricing
    /// @dev True for a valid Guardian co-sign, theta below its floor now, or net breach time at least
    /// half the grace window. A terminated currency does not hold the gate
    /// @return pending Whether a live currency has a pending termination
    function terminationPending() external view returns (bool pending);

    /// @notice Terminates id when theta is below its floor and its net breach time reaches the grace window
    /// @dev VifiKeeper only. Never reverts on theta: it checkpoints a new breach, reports one still curing,
    /// clears one that has run out, or terminates. Time below the floor counts net of paused time, and a
    /// stretch below saves at most one grace window. Each second above the floor takes half a second off
    /// the saved total, rounded up once per stretch above. Reverts while the protocol or id is paused, and
    /// once id is terminated. A close marks the AYC venues first and reverts as a whole when the gas left
    /// is below what every venue read of the mark can use
    /// @param id The currency to check
    /// @return outcome What the call did
    /// @return vaultTake The amount the Vault's share was paid to the float when it terminates, else zero
    function enforceTermination(bytes32 id) external returns (DataTypes.ThetaOutcome outcome, uint256 vaultTake);

    /// @notice Burns fiatAmount of a terminated currency's FT and pays the caller in USDC
    /// @dev Only after termination, at the rate locked at termination. While a loss exceeds the Vault's
    /// books, every position and the Guarantors' rent, each claim is paid the share of the remaining
    /// holders' claims that custody still covers, and the rest of the claim is written off. That share is
    /// the same for every claimant whatever the order, and reads every AYC venue's value and idle USDC: a
    /// donation raises it, and a venue that recovers or falls before a claim moves it for that claim. Reverts
    /// while such a loss stands and any currency is still live, since its position equity stands in front of
    /// the holders: the permissionless VifiKeeper.realizeForLoss realizes it or closes the currency, and the
    /// claim can follow. When idle USDC does not cover the payment, the venues pay the rest, and before each
    /// venue it asks the call reverts as a whole if the gas left is below what that venue's capped calls can use
    /// @param id The terminated currency
    /// @param fiatAmount The FT to burn, WAD
    /// @return usdcOut The amount paid, in USDC 6 dp, which can be below the claim at the locked rate
    function claimFiat(bytes32 id, uint256 fiatAmount) external returns (uint256 usdcOut);

    /// @notice Returns when the Guardian co-signed termination of id
    /// @param id The currency
    /// @return The timestamp of the latest co-sign, or zero if there is none
    function cosignedAtOf(bytes32 id) external view returns (uint256);

    /// @notice Returns the theta of id: the reachable depth over the claim an exit may make on it
    /// @param id The currency
    /// @return The theta, WAD
    function theta(bytes32 id) external view returns (uint256);

    /// @notice Returns the theta floor of id
    /// @param id The currency
    /// @return The floor below which a breach starts, WAD
    function thetaMinOf(bytes32 id) external view returns (uint256);

    /// @notice Returns when id's open theta breach record was first measured
    /// @dev The record clears at the first clock update after time above the floor has run its net breach
    /// time down to zero, so until then this can still return a record with nothing left on it
    /// @param id The currency
    /// @return The timestamp of the record, or zero if no record is open
    function thetaBreachedAtOf(bytes32 id) external view returns (uint256);
}
