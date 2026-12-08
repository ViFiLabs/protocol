// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {WideShareVault} from "test/utils/AdversarialVaults.sol";

/// @notice Wraps the internal `Deploy` readers so `vm.expectRevert` can catch their reverts.
contract DeployHardeningWrapper {
    function vaultEpochs(string memory toml) external pure returns (uint64, uint64) {
        return Deploy.vaultEpochs(toml);
    }

    function vaultFees(string memory toml) external pure returns (uint16, uint16, uint16, uint16) {
        return Deploy.vaultFees(toml);
    }

    function resolveAycVenue(string memory toml, uint256 chainId, address supplied) external view returns (address) {
        return Deploy.resolveAycVenue(toml, chainId, supplied);
    }
}

/// @notice Config values that do not fit their type must be refused, never cut down to fit. An AYC
/// venue is custody, so only the network default or a venue the tagged config approves may be used.
contract DeployHardeningTest is Test {
    DeployHardeningWrapper internal wrapper;

    /// @dev Two addresses that hold code, standing in for a listed venue and a look-alike.
    address internal listed;
    address internal lookAlike;

    function setUp() public {
        wrapper = new DeployHardeningWrapper();
        listed = address(wrapper);
        lookAlike = address(this);
        _quoteAtPar(listed);
    }

    /// @dev Gives a bare address the one venue view the deploy check reads, at par: 1 USDC mints 1e6 share units.
    function _quoteAtPar(address venue) internal {
        vm.mockCall(venue, abi.encodeCall(IERC4626.previewDeposit, (1e6)), abi.encode(uint256(1e6)));
    }

    function test_vaultFees_readsInRangeValues() public view {
        (uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) = wrapper.vaultFees(_fees("25", "30", "0", "0"));
        assertEq(entry, 25);
        assertEq(exit, 30);
        assertEq(mgmt, 0);
        assertEq(perf, 0);
    }

    /// @dev Each fee alone must cover half of five times the depth cap, so the whole floor on one fee fails.
    function test_vaultFees_requiresEachFeeToCoverHalfTheDepthFloor() public {
        vm.expectRevert(bytes("entry fee floor"));
        wrapper.vaultFees(_fees("24", "25", "0", "0"));
        vm.expectRevert(bytes("exit fee floor"));
        wrapper.vaultFees(_fees("25", "24", "0", "0"));
        vm.expectRevert(bytes("entry fee floor"));
        wrapper.vaultFees(_fees("0", "50", "0", "0"));
        vm.expectRevert(bytes("exit fee floor"));
        wrapper.vaultFees(_fees("50", "0", "0", "0"));
        (uint16 entry, uint16 exit,,) = wrapper.vaultFees(_fees("25", "25", "0", "0"));
        assertEq(uint256(entry) + exit, 50);
    }

    /// @dev A row with no entry or exit fee never parses, so `applyVaultFees` always has a fee to apply.
    function test_vaultFees_refusesAZeroEntryAndExitRow() public {
        vm.expectRevert(bytes("entry fee floor"));
        wrapper.vaultFees(_fees("0", "0", "0", "0"));
        vm.expectRevert(bytes("entry fee floor"));
        wrapper.vaultFees(_fees("0", "0", "50", "50"));
    }

    /// @dev 65_561 is 2^16 + 25. A plain cast turns it into 25 and the deploy goes ahead.
    function test_vaultFees_refusesAValueThatWrapsUint16() public {
        vm.expectRevert(abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 16, 65_561));
        wrapper.vaultFees(_fees("65561", "0", "0", "0"));
    }

    function test_vaultEpochs_readsInRangeValues() public view {
        (uint64 cooldown, uint64 epochLength) = wrapper.vaultEpochs(_epochs("86400", "172800"));
        assertEq(cooldown, 1 days);
        assertEq(epochLength, 2 days);
    }

    /// @dev 2^64 + 86_400 wraps to one day under a plain cast.
    function test_vaultEpochs_refusesAValueThatWrapsUint64() public {
        string memory wraps = '"18446744073709638016"';
        vm.expectRevert(
            abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 64, uint256(2 ** 64) + 86_400)
        );
        wrapper.vaultEpochs(_epochs(wraps, "172800"));
    }

    function test_resolveAycVenue_unmappedChainTakesAListedVenue() public view {
        assertEq(wrapper.resolveAycVenue(_venues(84_532, listed), Addresses.BASE_SEPOLIA, listed), listed);
    }

    function test_resolveAycVenue_unmappedChainRefusesNoArgument() public {
        vm.expectRevert(bytes("venue: unmapped on this chain, pass it"));
        wrapper.resolveAycVenue(_venues(84_532, listed), Addresses.BASE_SEPOLIA, address(0));
    }

    function test_resolveAycVenue_unmappedChainRefusesAnUnlistedVenue() public {
        vm.expectRevert(bytes("venue: not approved for this chain"));
        wrapper.resolveAycVenue(_venues(84_532, listed), Addresses.BASE_SEPOLIA, lookAlike);
    }

    function test_resolveAycVenue_refusesAChainWithNoVenueTable() public {
        vm.expectRevert(bytes("venue: not approved for this chain"));
        wrapper.resolveAycVenue("[ayc]\nexposure_cap = 0\n", Addresses.BASE_SEPOLIA, listed);
    }

    function test_resolveAycVenue_refusesAListedVenueWithoutCode() public {
        address empty = makeAddr("no code");
        vm.expectRevert(bytes("venue"));
        wrapper.resolveAycVenue(_venues(84_532, empty), Addresses.BASE_SEPOLIA, empty);
    }

    function test_resolveAycVenue_mappedChainDefaultsToTheNetworkVenue() public {
        vm.etch(Addresses.MORPHO_PRIME_USDC, hex"00");
        _quoteAtPar(Addresses.MORPHO_PRIME_USDC);
        assertEq(wrapper.resolveAycVenue("", Addresses.BASE, address(0)), Addresses.MORPHO_PRIME_USDC);
        assertEq(wrapper.resolveAycVenue("", Addresses.BASE, Addresses.MORPHO_PRIME_USDC), Addresses.MORPHO_PRIME_USDC);
    }

    /// @dev The look-alike case: a venue that passes `asset() == USDC` but is not the default or listed.
    function test_resolveAycVenue_mappedChainRefusesAnUnlistedOverride() public {
        vm.etch(Addresses.MORPHO_PRIME_USDC, hex"00");
        _quoteAtPar(Addresses.MORPHO_PRIME_USDC);
        vm.expectRevert(bytes("venue: not approved for this chain"));
        wrapper.resolveAycVenue("", Addresses.BASE, lookAlike);
    }

    function test_resolveAycVenue_mappedChainTakesAListedOverride() public view {
        assertEq(wrapper.resolveAycVenue(_venues(8453, listed), Addresses.BASE, listed), listed);
    }

    function test_resolveAycVenue_shippedConfigListsTheSepoliaMock() public {
        address mock = 0x8d54c28C9bC204456c54C33e7e0304e1Ab0EbfC5;
        vm.etch(mock, hex"00");
        _quoteAtPar(mock);
        assertEq(wrapper.resolveAycVenue(vm.readFile("config.toml"), Addresses.BASE_SEPOLIA, mock), mock);
    }

    function test_resolveAycVenue_shippedConfigAddsNoBaseVenue() public {
        vm.etch(Addresses.MORPHO_PRIME_USDC, hex"00");
        _quoteAtPar(Addresses.MORPHO_PRIME_USDC);
        string memory config = vm.readFile("config.toml");
        assertEq(wrapper.resolveAycVenue(config, Addresses.BASE, address(0)), Addresses.MORPHO_PRIME_USDC);
        vm.expectRevert(bytes("venue: not approved for this chain"));
        wrapper.resolveAycVenue(config, Addresses.BASE, lookAlike);
    }

    /// @dev A share unit worth more than one raw USDC mints fewer than 1e6 share units for 1 USDC. A seed share plus
    /// a donation to an empty vault is the cheapest way to make one.
    function test_resolveAycVenue_refusesAVenueWhoseShareUnitIsWorthMoreThanOneRawUnit() public {
        (MockUSDC usdc, MockERC4626 vault) = _vault();
        usdc.mint(address(this), 1_000e6 + 1);
        usdc.approve(address(vault), type(uint256).max);
        vault.deposit(1, address(this));
        usdc.transfer(address(vault), 1_000e6);
        assertLt(vault.previewDeposit(1e6), 1e6);

        vm.expectRevert(bytes("venue: share unit above 1 raw USDC"));
        wrapper.resolveAycVenue(_venues(84_532, address(vault)), Addresses.BASE_SEPOLIA, address(vault));
    }

    /// @dev The edge: a share unit worth exactly one raw USDC passes, and one raw unit of donation on a million
    /// shares tips it over.
    function test_resolveAycVenue_takesAShareUnitAtOneRawUnitAndRefusesJustAbove() public {
        (MockUSDC usdc, MockERC4626 vault) = _vault();
        usdc.mint(address(this), 1_000e6 + 1);
        usdc.approve(address(vault), type(uint256).max);
        vault.deposit(1_000e6, address(this));
        assertEq(vault.previewDeposit(1e6), 1e6);
        assertEq(
            wrapper.resolveAycVenue(_venues(84_532, address(vault)), Addresses.BASE_SEPOLIA, address(vault)),
            address(vault)
        );

        usdc.transfer(address(vault), 1);
        assertEq(vault.previewDeposit(1e6), 1e6 - 1);
        vm.expectRevert(bytes("venue: share unit above 1 raw USDC"));
        wrapper.resolveAycVenue(_venues(84_532, address(vault)), Addresses.BASE_SEPOLIA, address(vault));
    }

    /// @dev An empty vault and a vault with 18-decimal shares, the launch venue's granularity, both pass.
    function test_resolveAycVenue_takesAnEmptyVaultAndAWideShareVault() public {
        (MockUSDC usdc, MockERC4626 empty) = _vault();
        WideShareVault wide = new WideShareVault(IERC20(address(usdc)));
        assertEq(
            wrapper.resolveAycVenue(_venues(84_532, address(empty)), Addresses.BASE_SEPOLIA, address(empty)),
            address(empty)
        );
        assertEq(
            wrapper.resolveAycVenue(_venues(84_532, address(wide)), Addresses.BASE_SEPOLIA, address(wide)),
            address(wide)
        );
    }

    function _vault() internal returns (MockUSDC usdc, MockERC4626 vault) {
        usdc = new MockUSDC();
        vault = new MockERC4626(IERC20(address(usdc)), "v", "v");
    }

    function _venues(uint256 chainId, address approved) internal pure returns (string memory) {
        return string.concat("[ayc.venues.", vm.toString(chainId), "]\napproved = [\"", vm.toString(approved), "\"]\n");
    }

    function _fees(string memory entry, string memory exit, string memory mgmt, string memory perf)
        internal
        pure
        returns (string memory)
    {
        return string.concat(
            "[vault_fees]\nentry_bps = ",
            entry,
            "\nexit_bps = ",
            exit,
            "\nmanagement_bps = ",
            mgmt,
            "\nperformance_bps = ",
            perf,
            "\n"
        );
    }

    function _epochs(string memory cooldown, string memory epochLength) internal pure returns (string memory) {
        return
            string.concat(
                "[vault_epochs]\ncooldown_seconds = ", cooldown, "\nepoch_length_seconds = ", epochLength, "\n"
            );
    }
}
