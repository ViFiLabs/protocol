// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {TEST_READ_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice `MetaVifi`, as `vifiUSDC` sees it: the float interface and a float.
/// @dev It implements the complete float interface, including live backing and reservation
/// release. First-party core access controls and custody checks are tested separately.
/// @dev THE MARK INJECTOR IS THE REASON THIS IS NOT JUST A LEDGER. NAV in production moves
/// through two channels that no vault action triggers -- dealer P&L and the signed collateral
/// mark -- and the vault's invariants are all claims about what happens WHILE that number moves
/// underneath it. `markNav` is how a test moves it, in both directions.
contract MockMetaVifi {
    using SafeERC20 for IERC20;

    IERC20 public immutable usdc;

    /// @dev The two reads the vault's upgrade guard makes of its core. Nothing upgrades a vault over this mock
    address public constant upgrader = address(0);
    address public constant poolManager = address(0);

    /// @notice Canon's `A_U`, the float ledger. USDC-6.
    uint256 public aU;

    /// @notice Everything in `N` that is not the float: the per-VFE marks, summed. USDC-6.
    /// @dev HELD SEPARATELY SO A MARK CAN MOVE WITHOUT MOVING THE FLOAT, which is exactly the
    /// production shape -- a collateral mark changes what the protocol is worth without changing
    /// what it can pay out today. A test that moved them together could not tell the two apart.
    uint256 public bookValue;

    /// @notice Canon's `psi_U`, the manager purse. USDC-6.
    uint256 public purse;

    uint256 public pausedUntil;

    bool public terminationPending;

    uint256 public depthNavCapBps;

    function setDepthNavCapBps(uint256 cap) external {
        depthNavCapBps = cap;
    }

    function setTerminationPending(bool pending) external {
        terminationPending = pending;
    }

    /// @notice When set, the float refuses to deliver more than this, whatever `aU` says.
    /// @dev THE DIFFERENCE BETWEEN CAPACITY AND DELIVERABILITY, which is what the delay rule is
    /// about. A float can be large and still undeliverable if the dollars are sitting in a venue
    /// that has not been unwound yet, and that is the state a short epoch is in.
    uint256 public deliverableCap;
    bool public capActive;

    constructor(IERC20 _usdc) {
        usdc = _usdc;
        venue = new MockAycVenue(this);
    }

    /*································· the vault boundary ······························*/

    function nav() external view returns (uint256) {
        return (aU + bookValue) * 1e12;
    }

    /// @notice Canon's `A^res_U`: float committed to fulfilled-but-uncollected redemptions.
    uint256 public aResU;

    /// @notice Ceiling-shaped, like the real one: it answers with what it could actually hold
    /// back, and a short float answers with less rather than reverting.
    /// @dev `deliverableCap` NARROWS WHAT CAN BE RESERVED, not what exists. That is the
    /// distinction the delay rule turns on -- a float can be large and still undeliverable while
    /// the dollars sit in a venue nobody has unwound yet, and that is exactly the state a short
    /// epoch is in.
    function reserveFloat(uint256 ceiling) external returns (uint256 reserved) {
        uint256 capacity = maxDraw();
        uint256 free = capacity > aResU ? capacity - aResU : 0;
        reserved = ceiling < free ? ceiling : free;
        aResU += reserved;
    }

    /// @notice What a non-vault consumer may take: the unreserved float.
    function deployableFloat() external view returns (uint256) {
        uint256 capacity = maxDraw();
        return capacity > aResU ? capacity - aResU : 0;
    }

    function putFloat(uint256 amount) external {
        aU += amount;
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @dev What a payout comes up short by, as the rounding the venues withhold: it is kept in the mock
    uint256 public drawShortfall;

    function setDrawShortfall(uint256 shortfall) external {
        drawShortfall = shortfall;
    }

    function drawFloat(uint256 amount) external returns (uint256) {
        require(amount <= maxDraw(), "MockMetaVifi: draw exceeds float");
        aU -= amount;
        // The one consumer that may reach into the reserve, because the reserve is for it.
        uint256 release = amount < aResU ? amount : aResU;
        aResU -= release;
        uint256 paid = amount - drawShortfall;
        usdc.safeTransfer(msg.sender, paid);
        return paid;
    }

    /// @dev An `A_U -> psi_U` reclassification, which is what canon's R-2 makes the fees. It is a
    /// MOVE and not a mint: `N` falls by exactly what the purse gains, so holders pay the fee
    /// through the price rather than through dilution.
    /// @dev Ceiling-shaped like the real one: books what the unreserved float covers.
    function accrueManagerFee(uint256 amount) external returns (uint256 booked) {
        uint256 free = this.deployableFloat();
        booked = amount < free ? amount : free;
        aU -= booked;
        purse += booked;
    }

    uint256 public unbookedLoss;

    function maxDraw() public view returns (uint256) {
        uint256 capacity = aU > unbookedLoss ? aU - unbookedLoss : 0;
        return capActive && deliverableCap < capacity ? deliverableCap : capacity;
    }

    function vaultLiquidity() external view returns (uint256 reserved, uint256 backing, bool lossMarked) {
        return (aResU, maxDraw() < aResU ? maxDraw() : aResU, unbookedLoss == 0);
    }

    function releaseFloat(uint256 amount) external {
        aResU -= amount;
    }

    /// @notice Commit float to a currency's hub, as `MetaVifi.pushToHub` does: `A_U` falls and the
    /// marked book rises by the same amount, so `nav()` does not move but the free float shrinks.
    function pushToBook(uint256 amount) external {
        aU -= amount;
        bookValue += amount;
    }

    function setUnbookedLoss(uint256 amount) external {
        unbookedLoss = amount;
    }

    /// @dev Books the loss down the ladder as the real core does (ruled 2026-10-06): stage 1 takes
    /// only the UNRESERVED float, the marked book stands in for the rest of the Vault claim, and
    /// whatever is left is past the Vault claim, where this build has no stage to book it.
    /// It stays unbooked, and `maxDraw` holds the reservation's draw back by it.
    function markLoss() external {
        uint256 loss = unbookedLoss;
        uint256 free = aU - aResU;
        uint256 fromFloat = loss < free ? loss : free;
        aU -= fromFloat;
        loss -= fromFloat;
        uint256 fromBook = loss < bookValue ? loss : bookValue;
        bookValue -= fromBook;
        unbookedLoss = loss - fromBook;
    }

    /// @notice Venue yield earned but not yet marked, USDC-6. `markYield` books it into the book.
    uint256 public unmarkedGain;

    uint256 public aycFrozenHeld;

    /// @notice How many marks the vault ran, so a test can see it marked before pricing.
    uint256 public marks;

    /// @notice The one listed venue, as the vault reads the registry: its count, its address, its
    /// watermark and its valuation.
    MockAycVenue public immutable venue;

    /// @notice The venue's watermark, USDC-6: the value the last mark booked it at.
    uint256 public venueMarked;

    /// @dev The mock is its own keeper and lists one venue. The venue's value is its watermark plus
    /// `unmarkedGain`, so a test can fund it with principal and then add a gain over the watermark.
    function keeper() external view returns (address) {
        return address(this);
    }

    /// @dev Whether the venue was delisted, which leaves the registry with no listed venue
    bool public venueDelisted;

    function adapterCount() external view returns (uint256) {
        return venueDelisted ? 0 : 1;
    }

    function adapters(uint256) external view returns (address) {
        return address(venue);
    }

    /// @dev Only the read gas cap is read by the vault; it is the compiled floor.
    function admissionParams(address) external pure returns (DataTypes.AdmissionParams memory params) {
        params.readGas = TEST_READ_GAS;
    }

    function aycMarked(address venueAddress) external view returns (uint256) {
        return venueAddress == address(venue) ? venueMarked : 0;
    }

    function venueValue() external view returns (uint256) {
        return venueMarked + unmarkedGain;
    }

    function aycStatus() external view returns (uint256 total, address[] memory unreadable, uint256 frozenHeld) {
        return (venueMarked + unmarkedGain, unreadable, aycFrozenHeld);
    }

    /// @notice Venue gain already paid out as USDC that no mark has booked, USDC-6. The next `markYield`
    /// books up to `pendingGainBookable` of it, as the real mark books it only into live currencies.
    uint256 public pendingGain;

    /// @dev What a mark can credit of `pendingGain`: all of it, or less where no live currency can take it.
    uint256 internal pendingGainBookable = type(uint256).max;

    /// @dev `VifiKeeper.markYield`, collapsed: the gain books into the marked book, as the real
    /// mark books it into the escrow, and the venue's watermark rises with it. A pending gain left the
    /// venue, so it books without moving the watermark.
    function markYield() external returns (uint256 y) {
        uint256 bookedPending = pendingGain < pendingGainBookable ? pendingGain : pendingGainBookable;
        y = unmarkedGain + bookedPending;
        bookValue += y;
        venueMarked += unmarkedGain;
        unmarkedGain = 0;
        pendingGain -= bookedPending;
        marks += 1;
    }

    /*····································· test hooks ··································*/

    function setUnmarkedGain(uint256 amount) external {
        unmarkedGain = amount;
    }

    function setVenueDelisted(bool value) external {
        venueDelisted = value;
    }

    function setPendingGain(uint256 amount) external {
        pendingGain = amount;
    }

    /// @dev Caps what a mark books of the pending gain, as a core with no live currency books none of it
    function setPendingGainBookable(uint256 amount) external {
        pendingGainBookable = amount;
    }

    /// @dev Funds the venue with principal the NAV already counts: the watermark rises and no ledger moves
    function setVenueMarked(uint256 amount) external {
        venueMarked = amount;
    }

    function setAycFrozenHeld(uint256 held) external {
        aycFrozenHeld = held;
    }

    /// @dev A pause with no end, or none, which is all the vault's gate distinguishes.
    function setPaused(bool value) external {
        pausedUntil = value ? type(uint256).max : 0;
    }

    function setDeliverableCap(uint256 cap, bool active) external {
        deliverableCap = cap;
        capActive = active;
    }

    /// @notice Move the marked book by `delta`, in USDC-6, in either direction.
    function markNav(int256 delta) external {
        if (delta >= 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch above admits only non-negative delta
            bookValue += uint256(delta);
        } else {
            // forge-lint: disable-next-line(unsafe-typecast) , delta is strictly negative here, so -delta is positive and checked arithmetic catches int256.min
            uint256 down = uint256(-delta);
            bookValue = down > bookValue ? 0 : bookValue - down;
        }
    }

    /// @notice Seed the book without routing dollars through the float.
    function seedBook(uint256 amount) external {
        bookValue += amount;
    }

    /// @notice Write the Vault claim down to nothing, book first and then the float.
    /// @dev THE FLOAT HAS TO BE REACHABLE FOR THIS TO BE THE REAL STATE. Canon's impairment
    /// ladder absorbs against `A_U` before it touches anything else, so a write-down that could
    /// only reduce the marked book would never reach the degenerate case the vault has to refuse
    /// -- a live supply with no equity behind it.
    function writeDownVaultClaim(uint256 amount) external {
        uint256 fromBook = amount > bookValue ? bookValue : amount;
        bookValue -= fromBook;
        uint256 rest = amount - fromBook;
        if (rest != 0) {
            aU = rest > aU ? 0 : aU - rest;
        }
    }
}

/// @notice The venue `MockMetaVifi` lists: the valuation the vault reads for each listed venue.
contract MockAycVenue {
    MockMetaVifi internal immutable i_metaVifi;

    constructor(MockMetaVifi _metaVifi) {
        i_metaVifi = _metaVifi;
    }

    function valuationInUSDC() external view returns (uint256) {
        return i_metaVifi.venueValue();
    }
}
