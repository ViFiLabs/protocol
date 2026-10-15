// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {MetaVifi} from "src/MetaVifi.sol";

/// @notice The core's AYC registry, asset movements, and isolated valuation reads.
/// @dev External library bodies execute by DELEGATECALL. The core supplies storage pointers
/// and its immutable USDC token. Admission rows are fixed; listing order is payment order.
library AycLib {
    using SafeERC20 for IERC20;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function listAdapter(
        DataTypes.AycRegistry storage registry,
        IERC20 usdc,
        address venue,
        DataTypes.AdmissionParams calldata params
    ) external {
        require(venue != address(0), Errors.AYC__ZeroAdapter());
        require(!registry.listed[venue], Errors.AYC__AlreadyListed(venue));
        require(venue.code.length != 0, Errors.AYC__AdapterHasNoCode(venue));
        require(params.maxGainBps <= 10_000, Errors.AYC__GainCeilingOutOfRange(params.maxGainBps));
        BaseAYCAdapter candidate = BaseAYCAdapter(venue);
        address core = candidate.metaVifi();
        require(core == address(this), Errors.AYC__WrongCore(address(this), core));
        address asset = address(candidate.usdc());
        require(asset == address(usdc), Errors.AYC__WrongUsdc(address(usdc), asset));
        require(candidate.isSynchronous(), Errors.AYC__AsynchronousAdapter(venue));

        registry.listed[venue] = true;
        registry.params[venue] = params;
        registry.venues.push(venue);
        emit IAYCRegistry.AdapterListed(venue, params);
    }

    /// @dev Removal keeps the listing order of the other venues, because that order is the payment
    /// order. `marked[venue]` is zero here, so a later relisting starts with no watermark.
    function delistAdapter(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue
    ) external {
        require(registry.listed[venue], Errors.AYC__NotListed(venue));
        // A failed read cannot prove the venue is empty, so an unreadable venue stays listed.
        (uint256 live, bool readable) = read(venue, marked[venue]);
        require(readable, Errors.AYC__UnreadableVenue(venue));
        uint256 principal = BaseAYCAdapter(venue).principal();
        uint256 watermark = marked[venue];
        require(
            principal == 0 && watermark == 0 && live == 0, Errors.AYC__VenueNotEmpty(venue, principal, watermark, live)
        );

        delete registry.listed[venue];
        delete registry.params[venue];
        uint256 n = registry.venues.length;
        uint256 i = 0;
        while (registry.venues[i] != venue) i++;
        for (; i + 1 < n; i++) {
            registry.venues[i] = registry.venues[i + 1];
        }
        registry.venues.pop();
        emit IAYCRegistry.AdapterDelisted(venue);
    }

    function deployIdle(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        IERC20 usdc,
        address venue,
        uint256 amount
    ) external returns (uint256 friction) {
        require(registry.listed[venue], Errors.AYC__NotListed(venue));
        BaseAYCAdapter adapter = BaseAYCAdapter(venue);
        uint256 principal = adapter.principal();
        uint256 cap = registry.params[venue].exposureCap;
        require(
            cap != 0 && amount <= cap && principal <= cap - amount,
            Errors.AYC__ExposureCapExceeded(venue, principal, amount, cap)
        );
        uint256 beforeValue = adapter.valuationInUSDC();
        usdc.forceApprove(venue, amount);
        adapter.deposit(amount);
        uint256 afterValue = adapter.valuationInUSDC();
        if (afterValue >= beforeValue) {
            uint256 realized = Math.min(afterValue - beforeValue, amount);
            marked[venue] += realized;
            friction = amount - realized;
        } else {
            uint256 consumed = beforeValue - afterValue;
            marked[venue] = consumed >= marked[venue] ? 0 : marked[venue] - consumed;
            friction = amount + consumed;
        }
    }

    function fund(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        IERC20 usdc,
        uint256 amount
    ) external returns (uint256 friction) {
        uint256 idle = usdc.balanceOf(address(this));
        if (idle >= amount || registry.venues.length == 0) return 0;
        bytes memory lastReason;
        uint256 n = registry.venues.length;
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            (uint256 live, bool readable) = read(venue, marked[venue]);
            if (!readable) {
                emit IAYCRegistry.AdapterUnreadable(venue, marked[venue]);
                continue;
            }
            uint256 pull = Math.min(amount - idle, live);
            // Cap by what the venue reports it can pay right now, so a position only partly
            // liquid pays what it can instead of the whole pull reverting and skipping the
            // venue entirely (the venue is tried again, for the rest, on a later call). A
            // reported zero is read as "unknown" rather than "illiquid": some conformant
            // venues misreport zero while a withdrawal would still succeed
            // (`ERC4626Adapter.withdrawableNow`'s own docblock measures this on the default
            // venue), and a failed read is the same "unknown".
            uint256 withdrawable = _withdrawableNow(venue);
            if (withdrawable != 0) pull = Math.min(pull, withdrawable);
            if (pull == 0) continue;
            try BaseAYCAdapter(venue).withdrawExact(pull, address(this)) returns (uint256 consumed) {
                marked[venue] = consumed >= marked[venue] ? 0 : marked[venue] - consumed;
                if (consumed > pull) friction += consumed - pull;
            } catch (bytes memory reason) {
                lastReason = reason;
                continue;
            }
            idle = usdc.balanceOf(address(this));
            if (idle >= amount) return friction;
        }
        revert MetaVifi.VenueCannotPay(idle, amount, lastReason);
    }

    /// @dev Assign a stage-3 write-down to venues with losses that remain after stages 1 and 2.
    /// A venue with no readable loss keeps its mark. Any amount caused by another asset stays
    /// unassigned: a later AYC recovery cannot restore a loss that did not come from AYC.
    function lowerWatermarksForRaise(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        uint256 realized
    ) external {
        uint256 remaining = realized;
        for (uint256 i = 0; i < registry.venues.length && remaining != 0; i++) {
            address venue = registry.venues[i];
            uint256 prior = marked[venue];
            (uint256 live, bool readable) = read(venue, prior);
            if (!readable || live >= prior) continue;
            uint256 reduction = Math.min(remaining, prior - live);
            marked[venue] = prior - reduction;
            remaining -= reduction;
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Valuation Functions                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function snapshot(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        external
        view
        returns (uint256 total, uint256[] memory values, bool[] memory readable)
    {
        uint256 n = registry.venues.length;
        values = new uint256[](n);
        readable = new bool[](n);
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            (values[i], readable[i]) = read(venue, marked[venue]);
            total += values[i];
        }
    }

    function value(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        external
        view
        returns (uint256 total)
    {
        uint256 n = registry.venues.length;
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            (uint256 live,) = read(venue, marked[venue]);
            total += live;
        }
    }

    function status(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        external
        view
        returns (uint256 total, address[] memory unreadable)
    {
        uint256 n = registry.venues.length;
        address[] memory failed = new address[](n);
        uint256 count;
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            (uint256 live, bool readable) = read(venue, marked[venue]);
            total += live;
            if (!readable) failed[count++] = venue;
        }
        unreadable = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            unreadable[i] = failed[i];
        }
    }

    function read(address venue, uint256 fallbackValue) internal view returns (uint256 venueValue, bool readable) {
        try BaseAYCAdapter(venue).valuationInUSDC() returns (uint256 live) {
            return (live, true);
        } catch {
            return (fallbackValue, false);
        }
    }

    /// @dev A failed read is "unknown", the same as a reported zero; `fund` does not cap a
    /// pull on either. `type(uint256).max` signals that, so the caller's own `Math.min`
    /// against `live` is the only bound that survives it.
    function _withdrawableNow(address venue) private view returns (uint256 amount) {
        try BaseAYCAdapter(venue).withdrawableNow() returns (uint256 reported) {
            return reported;
        } catch {
            return type(uint256).max;
        }
    }
}
