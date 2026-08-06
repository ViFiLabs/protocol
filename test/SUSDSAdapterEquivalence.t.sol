// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ISSROracle} from "src/interfaces/ISSROracle.sol";
import {SUSDSOracleAdapter} from "src/SUSDSOracleAdapter.sol";
import {SUSDSVaultAdapter} from "src/SUSDSVaultAdapter.sol";
import {MockSSROracle, MockSavingsVault} from "test/utils/AYCMocks.sol";

/// @notice The two sUSDS adapters against each other.
/// @dev Each adapter's own suite proves it reads its chain correctly, and each
/// fork suite proves its chain has the surface it reads. Neither answers the
/// question those two raise together: **do they agree?** They are meant to be
/// two derivations of one asset's value, so a position of the same size at the
/// same rate must value the same however it is reached - otherwise the protocol
/// books a different custody figure depending on which chain a position sits
/// on, and I7 means something different per deployment.
///
/// The rate is the only thing that differs in form: the vault carries it as a
/// wad, the oracle as a ray, so the conversion between them is what is really
/// under test.
contract SUSDSAdapterEquivalenceTest is Test {
    /// @dev A ray is a wad shifted nine places. Both adapters divide by their
    /// own scale, so the same economic rate must be expressed in each.
    uint256 internal constant WAD_TO_RAY = 1e9;

    address internal constant CORE = address(0xC0FFEE);

    MockSavingsVault internal vault;
    MockSSROracle internal oracle;
    SUSDSVaultAdapter internal vaultAdapter;
    SUSDSOracleAdapter internal oracleAdapter;

    function setUp() public {
        vault = new MockSavingsVault();
        oracle = new MockSSROracle();
        vaultAdapter = new SUSDSVaultAdapter(IERC4626(address(vault)), CORE);
        oracleAdapter = new SUSDSOracleAdapter(IERC20(address(vault)), ISSROracle(address(oracle)), CORE);
    }

    /// @dev Sets one economic rate on both sources, each in its own precision.
    function _rate(uint256 wad) internal {
        vault.setRate(wad);
        oracle.setRate(wad * WAD_TO_RAY);
    }

    function test_equivalence_atPar() public {
        vault.setBalance(CORE, 1_000e18);
        _rate(1e18);

        assertEq(vaultAdapter.valuationInUSDC(), oracleAdapter.valuationInUSDC(), "the two derivations disagree");
    }

    /// @dev The live rate at the time of writing, on both chains: sUSDS has
    /// accrued about 10.5% since launch. Pinned as a worked example so a reader
    /// can check the agreement by hand rather than trusting the fuzz.
    function test_equivalence_atTheLiveRate() public {
        vault.setBalance(CORE, 1_000e18);
        _rate(1.105331198117626964e18);

        assertEq(vaultAdapter.valuationInUSDC(), 1_105_331_198, "the vault priced the worked example wrong");
        assertEq(oracleAdapter.valuationInUSDC(), 1_105_331_198, "the oracle priced it differently");
    }

    /// @dev An empty position is zero from either direction, and both short
    /// out before touching their rate source at all.
    function test_equivalence_emptyPosition() public {
        _rate(1.2e18);

        assertEq(vaultAdapter.valuationInUSDC(), 0);
        assertEq(oracleAdapter.valuationInUSDC(), 0);
    }

    /// @dev The property, across the domain a monotonic savings rate reaches.
    /// Exact equality, not approximate: both floor the same quantity, so any
    /// divergence is a bug in one of the two conversions rather than rounding.
    function test_fuzz_equivalence_bothDerivationsAgree(uint256 shares, uint256 rateWad) public {
        shares = bound(shares, 0, 1e30);
        rateWad = bound(rateWad, 1e18, 10e18); // monotonic, never below par
        vault.setBalance(CORE, shares);
        _rate(rateWad);

        assertEq(vaultAdapter.valuationInUSDC(), oracleAdapter.valuationInUSDC(), "the derivations diverged");
    }

    /// @dev And the sub-unit boundary specifically, where a flooring difference
    /// between the two would first show up.
    function test_fuzz_equivalence_agreesOnSubUnitDust(uint256 shares) public {
        shares = bound(shares, 0, 1e13); // below and around one USDC unit
        vault.setBalance(CORE, shares);
        _rate(1.105331198117626964e18);

        assertEq(vaultAdapter.valuationInUSDC(), oracleAdapter.valuationInUSDC(), "dust diverged");
    }
}
