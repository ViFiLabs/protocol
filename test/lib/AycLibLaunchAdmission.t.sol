// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice How many venues the listing bound admits at the launch venues' gas caps, each listing checked with room to
/// double any one venue's caps. The caps are the rows of config.toml for the two launch venues: Prime reads 280,000
/// and withdraws 690,000, sUSDS reads 70,000 and withdraws 260,000. Each case lists in the order given until the
/// library refuses, and reports the count and the refusal. The figures restate the library's bound by hand
/// (`AYC_MAX_VENUES`, the vault's path to a mark with every venue at its full caps, and the room factor)
contract AycLibLaunchAdmissionTest is Test {
    uint256 internal constant PRIME_READ = 280_000;
    uint256 internal constant PRIME_WRITE = 690_000;
    uint256 internal constant SUSDS_READ = 70_000;
    uint256 internal constant SUSDS_WRITE = 260_000;
    // The transaction gas cap the bound holds a path to
    uint256 internal constant TX_GAS = 16_777_216;

    /// @dev Lists the venues in order on a fresh registry. count is how many the library admitted before it refused
    /// one, and refusal is the selector of that refusal, zero when every venue was admitted
    function _admitted(uint256[] memory readCaps, uint256[] memory writeCaps)
        internal
        returns (uint256 count, bytes4 refusal, uint256 needed)
    {
        AdapterAssetMock asset = new AdapterAssetMock();
        AycLibHarness metaVifi =
            new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        for (uint256 i = 0; i < readCaps.length; i++) {
            GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
            try metaVifi.listAdapter(
                address(v),
                DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, readCaps[i], writeCaps[i])
            ) {
                count++;
            } catch (bytes memory reason) {
                refusal = bytes4(reason);
                if (reason.length >= 36) {
                    assembly ("memory-safe") {
                        needed := mload(add(reason, 0x24))
                    }
                }
                return (count, refusal, needed);
            }
        }
    }

    function _caps(uint256 prime, uint256 light, bool primeFirst)
        internal
        pure
        returns (uint256[] memory reads, uint256[] memory writes)
    {
        uint256 n = prime + light;
        reads = new uint256[](n);
        writes = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            bool isPrime = primeFirst ? i < prime : i >= light;
            reads[i] = isPrime ? PRIME_READ : SUSDS_READ;
            writes[i] = isPrime ? PRIME_WRITE : SUSDS_WRITE;
        }
    }

    /// @dev Prime and sUSDS, the launch pair, are both admitted with room for either to double
    function test_launch_thePairIsAdmitted() public {
        (uint256[] memory r, uint256[] memory w) = _caps(1, 1, true);
        (uint256 count, bytes4 refusal,) = _admitted(r, w);
        assertEq(count, 2, "both launch venues are admitted");
        assertEq(refusal, bytes4(0), "and nothing is refused");
        (r, w) = _caps(1, 1, false);
        (count, refusal,) = _admitted(r, w);
        assertEq(count, 2, "in either listing order");
    }

    /// @dev Four sUSDS-weight venues are admitted and the fifth is refused for the venue limit, which names the limit
    function test_launch_fourLightVenuesAreAdmittedAndAFifthIsRefusedForTheLimit() public {
        (uint256[] memory r, uint256[] memory w) = _caps(0, 5, true);
        (uint256 count, bytes4 refusal, uint256 limit) = _admitted(r, w);
        console.log("sUSDS venues admitted", count);
        assertEq(count, 4);
        assertEq(refusal, Errors.AYC__VenueLimitReached.selector);
        assertEq(limit, 4, "the refusal names the limit");
    }

    /// @dev Prime beside three sUSDS-weight venues fills the four places: the venue limit is what stops a fifth
    function test_launch_oneHeavyBesideThreeLightFillsTheFourPlaces() public {
        (uint256[] memory r, uint256[] memory w) = _caps(1, 4, true);
        (uint256 count, bytes4 refusal, uint256 limit) = _admitted(r, w);
        console.log("one Prime then sUSDS venues admitted", count);
        assertEq(count, 4);
        assertEq(refusal, Errors.AYC__VenueLimitReached.selector);
        assertEq(limit, 4, "the refusal names the limit");
    }

    /// @dev Two Prime-weight venues are admitted and a third is refused for the room to double one of them. A light
    /// venue after two heavy ones still fits
    function test_launch_twoHeavyVenuesAreAdmittedAndNoThirdFollows() public {
        (uint256[] memory r, uint256[] memory w) = _caps(3, 0, true);
        (uint256 count, bytes4 refusal, uint256 needed) = _admitted(r, w);
        console.log("Prime venues admitted", count);
        console.log("the refusal needs gas", needed);
        assertEq(count, 2);
        assertEq(refusal, Errors.AYC__NoRaiseRoom.selector);
        assertGt(needed, TX_GAS, "the refused set needs more than one transaction");

        (r, w) = _caps(2, 1, true);
        (count, refusal, needed) = _admitted(r, w);
        assertEq(count, 3, "a light venue after two heavy ones is admitted");
        assertEq(refusal, bytes4(0), "and nothing is refused");
    }
}
