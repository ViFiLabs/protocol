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

    /// @notice Emitted by VifiKeeper when the Curator closes a paused currency at a lock rate it chose
    /// @param id The currency
    /// @param curator The Curator that called
    /// @param lockedD The rate the Curator asked every claim to be settled at, WAD
    event TerminationRateDeclared(bytes32 indexed id, address indexed curator, uint256 lockedD);

    /// @notice Emitted when a currency is terminated: its vpAMM reserves are withdrawn, its parked books
    /// are cancelled and its rate is locked
    /// @param id The currency
    /// @param lockedD The rate every later claim is settled at, WAD
    /// @param wF The circulating FT at termination, WAD
    /// @param vaultTake The amount the Vault's share was paid to the float, in USDC 6 dp
    event Terminated(bytes32 indexed id, uint256 lockedD, uint256 wF, uint256 vaultTake);

    /// @notice Emitted when the Curator moves a currency's theta floor
    /// @param id The currency
    /// @param oldFloor The floor before the change, WAD, a fraction of the genesis D
    /// @param newFloor The floor after the change, WAD, a fraction of the genesis D
    event ThetaMinSet(bytes32 indexed id, uint256 oldFloor, uint256 newFloor);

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
    /// use. A loss that mark leaves past the vault's claim is reported by IRealizer.ShortfallUnbooked and is
    /// not booked by the close
    /// @param id The currency to terminate
    /// @return vaultTake The amount the Vault's share was paid to the float, in USDC 6 dp
    function declareTermination(bytes32 id) external returns (uint256 vaultTake);

    /// @notice Terminates a co-signed, paused currency at a lock rate the Curator chose
    /// @dev VifiKeeper only. Needs the same valid Guardian co-sign as declareTermination, and reverts with
    /// Core__NotPaused unless the protocol or id is paused. lockedD is the rate every holder is paid at, fiat
    /// per redemption token, WAD, so a claim pays its fiat divided by lockedD. The Curator chooses it, inside a
    /// band the call checks: no lower than the protocol rate and no higher than the average rate an exit of all
    /// the circulating fiat would pay through the vpAMM. With no circulating fiat, or when that exit buys no
    /// redemption token, the upper bound is the live spot, the protocol rate plus the vpAMM premium. A rate
    /// outside the band reverts with Core__LockedDOutOfBand. At any rate it also reverts, with
    /// Core__TerminateAtLossStands, while a loss past the vault's claim stands, and, with Core__TerminateAtVenueSilent,
    /// while a venue that holds value does not answer. The rest of the close is declareTermination's:
    /// it marks the AYC venues first, reverts as a whole if the gas left is below what every venue read of the
    /// mark can use, and reports a loss that mark leaves past the vault's claim by IRealizer.ShortfallUnbooked
    /// @param id The currency to terminate
    /// @param lockedD The rate to lock, fiat per redemption token, WAD
    /// @return vaultTake The amount the Vault's share was paid to the float, in USDC 6 dp
    function terminateAt(bytes32 id, uint256 lockedD) external returns (uint256 vaultTake);

    /// @notice Whether a live currency is close enough to termination to hold vault share pricing
    /// @dev True for a valid Guardian co-sign, theta below its floor now, or net breach time at least
    /// half the grace window. A terminated currency does not hold the gate
    /// @return pending Whether a live currency has a pending termination
    function terminationPending() external view returns (bool pending);

    /// @notice Terminates id when theta is below its floor and its net breach time reaches the grace window
    /// @dev VifiKeeper only. Never reverts on theta: it checkpoints a new breach, reports one still curing,
    /// clears one that has run out, or terminates. Time below the floor counts net of paused time, and when a
    /// stretch below ends, the saved total is capped at one grace window. Each second above the floor takes
    /// half a second off the saved total, rounded up once per stretch above. Reverts while the protocol or id
    /// is paused, and once id is terminated. A close marks the AYC venues first and reverts as a whole when
    /// the gas left is below what every venue read of the mark can use. A loss that mark leaves past the
    /// vault's claim is reported by IRealizer.ShortfallUnbooked and is not booked by the close
    /// @param id The currency to check
    /// @return outcome What the call did
    /// @return vaultTake The amount the Vault's share was paid to the float when it terminates, else zero
    function enforceTermination(bytes32 id) external returns (DataTypes.ThetaOutcome outcome, uint256 vaultTake);

    /// @notice Burns fiatAmount of a terminated currency's FT and pays the caller in USDC
    /// @dev Only after termination, at the rate locked at termination. Reverts while the protocol or id is
    /// paused: the claim waits for the pause to end, and the pause itself does not change it. A loss past the
    /// Vault's books, every position and the Guarantors' rent is written off the holders' claims when the raise
    /// runs. Claims made between two such write-offs are paid the same share of their value. Reverts while such a
    /// loss stands
    /// that the raise has not written off yet: realizeForLoss writes it off once a close is due, and until then
    /// the claim waits for a later mark to place the loss or for the venue to recover. Reverts with
    /// Core__ClaimWaitsForFrozenVenue while an unreadable or stale venue still carries a nonzero last mark inside
    /// its freeze window, the state in which the vault refuses to price. The window runs from the first mark that
    /// sees the silence, so the refusal lasts until that mark and its window have passed, or until the venue
    /// answers again; after that the claim pays again. Before it reads the venues for that check, and before each
    /// venue it pays from when idle USDC does not cover the payment,
    /// the call reverts as a whole if the gas left is below what that read or that venue's capped calls can use.
    /// A venue's rounding on the payout is borne by the Vault, not the holders; the call reverts with
    /// Core__FrictionExceedsFloat when the Vault's books cannot bear it, and a claim up to ViFiLens.idleUSDC pulls
    /// nothing from a venue
    /// @param id The terminated currency
    /// @param fiatAmount The FT to burn, WAD
    /// @return usdcOut The amount paid, in USDC 6 dp, which can be below the claim at the locked rate
    function claimFiat(bytes32 id, uint256 fiatAmount) external returns (uint256 usdcOut);

    /// @notice Returns when the Guardian co-signed termination of id
    /// @param id The currency
    /// @return The timestamp of the latest co-sign, or zero if there is none
    function cosignedAtOf(bytes32 id) external view returns (uint256);

    /// @notice Moves id's theta floor
    /// @dev Curator only, through VifiGovernance behind the Curator's execution delay; the Guardian can cancel it
    /// while it waits. Reverts for an unknown or a terminated currency, and for a floor outside the range fixed
    /// at construction. The breach clock is brought up to now at the old floor before the write and again at the
    /// new floor after it, so time already spent below the old floor stays on the record. Raising the floor
    /// above the current theta starts a breach at once and holds the vault's share gate shut while it stands;
    /// lowering it can end one. A raise over a record that is still running down resumes the time saved on it,
    /// less the recovery already earned, so the close can fall due sooner than a full grace window after the
    /// raise
    /// @param id The currency
    /// @param thetaMin The new floor, WAD, as a fraction of the genesis D
    function setThetaMin(bytes32 id, uint256 thetaMin) external;

    /// @notice Returns the theta of id: the ssAMM pool's invariant D now over its D at genesis
    /// @dev Moves with the pool's size: a Guarantor withdrawal, the sweep that empties the pool and a deposit.
    /// A swap, an expansion or a contraction does not move it beyond rounding. Reads as type(uint256).max
    /// before the genesis D is recorded and as zero for an empty or one-sided pool; never reverts. It does not
    /// measure how much rwaFiat the pool can pay out
    /// @param id The currency
    /// @return The theta, WAD
    function theta(bytes32 id) external view returns (uint256);

    /// @notice Returns the ssAMM pool's invariant D at genesis, which theta is measured against
    /// @dev Written once, from the Issuer's seed deposit, and never overwritten by a later deposit
    /// @param id The currency
    /// @return The genesis D, WAD, or zero before the seed
    function genesisDOf(bytes32 id) external view returns (uint256);

    /// @notice Returns the theta floor of id
    /// @param id The currency
    /// @return The floor below which a breach starts, WAD, as a fraction of the genesis D. The Issuer's signed
    /// value at admission, then whatever the Curator set
    function thetaMinOf(bytes32 id) external view returns (uint256);

    /// @notice Returns when id's open theta breach record was first measured
    /// @dev The record clears at the first clock update after time above the floor has run its net breach
    /// time down to zero, so until then this can still return a record with nothing left on it
    /// @param id The currency
    /// @return The timestamp of the record, or zero if no record is open
    function thetaBreachedAtOf(bytes32 id) external view returns (uint256);
}
