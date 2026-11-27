// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// One raw USDC unit: the most a venue's quote rounding may move a valuation, and the most a listing may declare.
uint256 constant AYC_ROUNDING_UNIT = 1;
// A part pull may consume one raw unit more than it pays, because the venue value is read before and after it.
uint256 constant AYC_WITHDRAW_FRICTION_MAX = AYC_ROUNDING_UNIT + 1;
// A deposit may credit this many raw units less than it sends. Morpho Prime loses at most one, sUSDS at most two.
uint256 constant AYC_DEPOSIT_FRICTION_MAX = AYC_ROUNDING_UNIT + 1;
// The least gas the core may forward to a venue read, and the gas the launch venue gets. The heaviest measured
// cold read, Morpho Prime's valuation at 145,515 gas, is under half of it. A venue that needs more reads as
// silent until the Curator raises its cap.
uint256 constant AYC_READ_GAS_MIN = 300_000;
// The most gas a venue read may be given: four times the floor, so a venue that grows heavier has room to be
// raised, and the venue set must still fit one transaction.
uint256 constant AYC_READ_GAS_MAX = 1_200_000;
// The least gas the core may forward to a venue's exact withdrawal, which reads the venue's value twice, and the
// gas the launch venue gets. The heaviest measured cold withdrawal, Morpho Prime at 364,173 gas, is under half
// of it. A venue that needs more refuses until the Curator raises its cap.
uint256 constant AYC_WRITE_GAS_MIN = 750_000;
// The most gas a venue's exact withdrawal may be given: four times the floor.
uint256 constant AYC_WRITE_GAS_MAX = 3_000_000;

/// @notice Interface for an AYC venue adapter: the core deposits USDC into a yield venue through it and
/// withdraws exact USDC amounts back
interface IBaseAYCAdapter {
    /// @notice Pulls usdcIn USDC from the core and deposits it into the venue
    /// @dev Core only; the core approves the adapter first. Adds usdcIn to the cost basis. Reverts, undoing the
    /// whole deposit, when the venue credits more than two raw USDC units less than usdcIn. A venue is
    /// supported only if it takes a deposit at par: a share unit worth at most one raw USDC, no deposit or
    /// withdrawal fee, and total assets far above the exposure cap. A venue that charges a fee is refused
    /// by this check
    /// @param usdcIn The amount, in USDC 6 dp
    function deposit(uint256 usdcIn) external;

    /// @notice Pays exactly usdcOut USDC from the venue to to
    /// @dev Core only. Cuts the cost basis by the share of the capped value paid out. The remaining basis is
    /// floored, so the cut rounds up. Reverts unless to receives exactly usdcOut, if the venue's value cannot
    /// be read before or after the payment, or if the value consumed exceeds usdcOut by more than two raw
    /// USDC units. A pull of the whole counted value empties the venue; value above the gain ceiling stays
    /// in it until the core sweeps it at delisting. The core forwards at most the venue's write gas cap to
    /// the call, and reads at most four bytes of a revert
    /// @param usdcOut The amount to pay, in USDC 6 dp; zero leaves the basis unchanged
    /// @param to The recipient
    /// @return consumed The fall in valuationInUSDC across the call, in USDC 6 dp; at most two raw units
    /// above usdcOut on success
    function withdrawExact(uint256 usdcOut, address to) external returns (uint256 consumed);

    /// @notice Pays the whole position out of the venue to to
    /// @dev Core only, and only while the cost basis is zero. Redeems everything the adapter holds, so value
    /// left above the gain ceiling by a full pull, and anything sent to the adapter since, goes to to. The
    /// basis stays zero, so the USDC paid renews no gain allowance. The call pays what the venue pays and
    /// does not revert when that is less than the quoted value. It reverts when the venue cannot redeem
    /// @param to The recipient
    /// @return paid The USDC that to received, in USDC 6 dp
    function sweep(address to) external returns (uint256 paid);

    /// @notice Returns what the position would pay out, capped at the cost basis plus the admission row's gain
    /// ceiling
    /// @dev Read from the venue's own preview, which the venue's rate and tokens sent to the adapter can move,
    /// and which can revert. Never use it as a settlement price or as proof the venue can pay. The core
    /// forwards at most the venue's read gas cap to each venue read, here and in priceUpdatedAt,
    /// withdrawableNow and principal; a venue that needs more reads as silent until the Curator raises it
    /// @return value The value, in USDC 6 dp, rounded down
    function valuationInUSDC() external view returns (uint256 value);

    /// @notice Returns the largest raw USDC rounding loss in one valuation read
    /// @dev Admission accepts at most one unit. The Curator must verify the adapter's venue math before
    /// listing it; this bound excludes real changes in the venue's asset value
    /// @return bound Maximum rounding loss, in raw USDC units
    function valuationRoundingBound() external view returns (uint256 bound);

    /// @notice Returns when the venue's price source was last updated
    /// @dev The core compares it with the admission row's maximum price age
    /// @return updatedAt The update time, in Unix seconds
    function priceUpdatedAt() external view returns (uint256 updatedAt);

    /// @notice Returns whether a withdrawal settles within the calling transaction
    /// @dev Admission refuses a venue that returns false. True does not mean the venue has the liquidity
    /// @return synchronous Whether withdrawals settle synchronously
    function isSynchronous() external view returns (bool synchronous);

    /// @notice Returns the USDC the venue could pay out now, which can be less than its value
    /// @dev A lending vault values its shares at the share price, not at its idle cash, and a swap-based venue
    /// pays from a pool balance that moves on its own. The core caps a pull by this, so one illiquid venue
    /// does not revert an exit others can cover. Some venues report zero while a withdrawal would still
    /// succeed, so treat zero as unknown, not as illiquid
    /// @return amount The amount, in USDC 6 dp
    function withdrawableNow() external view returns (uint256 amount);

    /// @notice Returns the core, the only address that may move the position
    /// @return core The core
    function metaVifi() external view returns (address core);

    /// @notice Returns the token the adapter takes and pays out
    /// @return token The USDC token
    function usdc() external view returns (IERC20 token);

    /// @notice Returns the remaining cost basis
    /// @dev Deposits add to it and withdrawals cut it in proportion to the capped value paid out. The
    /// remaining basis is floored, so a cut rounds up. It caps valuationInUSDC and the core's exposure
    /// checks; it is not a value or a promise of cash
    /// @return basis The basis, in USDC 6 dp
    function principal() external view returns (uint256 basis);
}
