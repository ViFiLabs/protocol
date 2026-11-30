// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {
    EmptyRevertRedeemVault,
    GasBurningRedeemVault,
    HeavyRedeemVault,
    ReasonedHeavyRedeemVault
} from "test/utils/AdversarialVaults.sol";
import {DelistVenueFixture} from "test/utils/DelistVenueFixture.sol";

/// @notice A delisting whose caller gives it too little gas must not read as a venue that refused the sweep, as long
/// as the venue's sweep fits its write cap. The gas the caller gives is stepped from too little to plenty, and each
/// step is a fresh delisting of an emptied venue whose adapter holds a gift. The `test_acceptedLimit_` cases pin the
/// limit of that rule, a sweep that needs more than the cap. Runs on a local chain with the real core and the real
/// `ERC4626Adapter`
contract AYCDelistSweepGasTest is DelistVenueFixture {
    // The gas the caller gives, from below the floor to well above what any of the venues below needs
    uint256 internal constant SCAN_FROM = 100_000;
    uint256 internal constant SCAN_TO = 1_200_000;
    // Spelled out, so that the cases below name the exact bytes the library must use
    bytes4 internal constant SWEEP_FAILED_SILENTLY = bytes4(keccak256("AYC__SweepFailedSilently(address)"));
    // What the heavy venue's redeem burns before it pays, under the 750,000 write cap the venues are listed with
    uint256 internal constant HEAVY_BURN = 600_000;
    // The burns of the accepted-limit cases: a sweep that needs less than that cap, and one that needs more
    uint256 internal constant UNDER_CAP_BURN = 700_000;
    uint256 internal constant OVER_CAP_BURN = 800_000;

    /// @dev What one scan counted
    struct Tally {
        uint256 steps;
        uint256 reverted;
        // Delisted, and the gift is in the core
        uint256 swept;
        // Delisted, and the gift is still in the adapter
        uint256 delistedWithoutSweeping;
        // The lowest gas that delisted, zero if none did
        uint256 lowestDelisting;
        // The lowest and the highest gas that delisted without the sweep, zero if none did
        uint256 lowestUnswept;
        uint256 highestUnswept;
    }

    function setUp() public override {
        _setUpCore();
    }

    function _venue(IERC4626 vault) internal returns (ERC4626Adapter adapter) {
        adapter = _emptyVenue(vault);
        _gift(vault, address(adapter), GIFT);
    }

    function _floor() internal pure returns (uint256) {
        return Math.mulDiv(TEST_WRITE_GAS, 64, 63, Math.Rounding.Ceil);
    }

    function _scan(IERC4626 vault, ERC4626Adapter adapter, uint256 step) internal returns (Tally memory t) {
        for (uint256 gas = SCAN_FROM; gas <= SCAN_TO; gas += step) {
            uint256 snap = vm.snapshotState();
            uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));
            (bool ok,) = address(meta).call{gas: gas}(abi.encodeCall(MetaVifi.delistAdapter, (address(adapter))));
            t.steps++;
            if (!ok) {
                t.reverted++;
            } else {
                if (t.lowestDelisting == 0) t.lowestDelisting = gas;
                if (vault.balanceOf(address(adapter)) == 0 && USDC_TOKEN.balanceOf(address(meta)) - idleBefore == GIFT)
                {
                    t.swept++;
                } else {
                    t.delistedWithoutSweeping++;
                    if (t.lowestUnswept == 0) t.lowestUnswept = gas;
                    t.highestUnswept = gas;
                }
            }
            vm.revertToState(snap);
        }
    }

    function _log(string memory label, Tally memory t) internal pure {
        console.log(label);
        console.log("  steps / reverted / swept:", t.steps, t.reverted, t.swept);
        console.log("  delisted without sweeping:", t.delistedWithoutSweeping);
        console.log("  lowest gas that delisted:", t.lowestDelisting);
        console.log("  lowest / highest gas that delisted without sweeping:", t.lowestUnswept, t.highestUnswept);
    }

    /// @dev A venue that can pay, whose redeem costs about 600,000 gas: every step either reverts or sweeps, and the
    /// lowest gas that delists is the floor, not the cost of the sweep
    function test_delistAdapter_aVenueThatCanPayIsNeverDelistedWithoutItsSweep() public {
        HeavyRedeemVault vault = new HeavyRedeemVault(USDC_TOKEN, HEAVY_BURN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        Tally memory t = _scan(vault, adapter, 1_000);
        _log("venue that can pay, redeem burns 600k", t);

        assertEq(t.delistedWithoutSweeping, 0, "no step delists without sweeping");
        assertGt(t.swept, 0, "the steps with plenty of gas sweep");
        assertGt(t.reverted, 0, "and the steps with too little revert");
        assertEq(t.reverted + t.swept, t.steps);
        assertGt(t.lowestDelisting, _floor(), "the gas given must cover the floor and what the delisting spends first");
    }

    /// @dev The limit of the floor, and the condition under which it holds. A venue whose sweep needs less than the
    /// 750,000 write cap it is listed with, and that answers a cut-short step with a reason, is never delisted
    /// unswept, for any gas the caller gives. This is the control of the accepted limit below
    function test_acceptedLimit_aSweepUnderItsCapIsNeverDelistedUnswept() public {
        ReasonedHeavyRedeemVault vault = new ReasonedHeavyRedeemVault(USDC_TOKEN, UNDER_CAP_BURN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        Tally memory t = _scan(vault, adapter, 1_000);
        _log("accepted limit, control: sweep under its cap, burns 700k", t);

        assertEq(t.delistedWithoutSweeping, 0, "no step delists without sweeping");
        assertGt(t.swept, 0, "the steps with plenty of gas sweep");
    }

    /// @dev ACCEPTED LIMIT, not a guarantee. A venue whose sweep needs more than its 750,000 write cap, and that
    /// answers a cut-short step with a reason, is delisted without its sweep for some caller gas just above the
    /// floor. The value stays in the adapter and a relisting and a second delisting recover it. The Curator must set
    /// the write cap above the venue's full sweep. The count is not a bound on the harm and is expected to change
    /// with the venue's cost. Every such step lies between the floor and the scan's top, so more gas never hurts
    function test_acceptedLimit_aSweepAboveItsCapCanBeDelistedUnsweptJustAboveTheFloor() public {
        ReasonedHeavyRedeemVault vault = new ReasonedHeavyRedeemVault(USDC_TOKEN, OVER_CAP_BURN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        Tally memory t = _scan(vault, adapter, 1_000);
        _log("accepted limit: sweep above its cap, burns 800k", t);

        assertGt(t.delistedWithoutSweeping, 0, "some steps delist without the sweep");
        assertGt(t.swept, 0, "and the steps with plenty of gas still sweep");
        assertGt(t.lowestUnswept, _floor(), "none is below the floor");
        assertLt(t.highestUnswept, SCAN_TO, "and plenty of gas sweeps");
    }

    /// @dev A venue that can pay and answers a cut-short step with a reason. Without the floor, the steps that cut
    /// the heavy step short return revert data, which reads as a refusal, so the delisting would go through without
    /// its sweep
    function test_delistAdapter_aVenueThatAnswersAStarvedStepWithAReasonIsNeverDelistedWithoutItsSweep() public {
        ReasonedHeavyRedeemVault vault = new ReasonedHeavyRedeemVault(USDC_TOKEN, HEAVY_BURN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        Tally memory t = _scan(vault, adapter, 1_000);
        _log("venue that can pay, answers a starved step with a reason", t);

        assertEq(t.delistedWithoutSweeping, 0, "no step delists without sweeping");
        assertGt(t.swept, 0, "the steps with plenty of gas sweep");
        assertGt(t.reverted, 0, "and the steps with too little revert");
        assertEq(t.reverted + t.swept, t.steps);
    }

    /// @dev A venue that burns all the gas it is given in redeem: no step delists, whatever gas the caller gives
    function test_delistAdapter_aVenueThatBurnsAllItsGasIsNeverDelisted() public {
        GasBurningRedeemVault vault = new GasBurningRedeemVault(USDC_TOKEN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        Tally memory t = _scan(vault, adapter, 5_000);
        _log("venue that burns all its gas in redeem", t);

        assertEq(t.delistedWithoutSweeping, 0, "no step delists without sweeping");
        assertEq(t.swept, 0);
        assertEq(t.reverted, t.steps, "every step reverts");
    }

    /// @dev A venue that reverts with no data in redeem: no step delists
    function test_delistAdapter_aVenueThatRevertsWithNoDataIsNeverDelisted() public {
        EmptyRevertRedeemVault vault = new EmptyRevertRedeemVault(USDC_TOKEN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        Tally memory t = _scan(vault, adapter, 5_000);
        _log("venue that reverts with no data in redeem", t);

        assertEq(t.delistedWithoutSweeping, 0, "no step delists without sweeping");
        assertEq(t.swept, 0);
        assertEq(t.reverted, t.steps, "every step reverts");
    }

    /// @dev With enough gas, a venue that reverts with no data fails the delisting for its silence and not for a
    /// want of gas
    function test_delistAdapter_withEnoughGasAVenueThatRevertsWithNoDataRevertsTheDelisting() public {
        EmptyRevertRedeemVault vault = new EmptyRevertRedeemVault(USDC_TOKEN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        vm.expectRevert(abi.encodeWithSelector(SWEEP_FAILED_SILENTLY, address(adapter)));
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 1, "the venue stays listed");
    }

    /// @dev The same for a venue that burns all its gas: the call has gas left to revert with the named error
    function test_delistAdapter_withEnoughGasAVenueThatBurnsAllItsGasRevertsTheDelisting() public {
        GasBurningRedeemVault vault = new GasBurningRedeemVault(USDC_TOKEN);
        ERC4626Adapter adapter = _venue(IERC4626(address(vault)));

        vm.expectRevert(abi.encodeWithSelector(SWEEP_FAILED_SILENTLY, address(adapter)));
        meta.delistAdapter{gas: 3_000_000}(address(adapter));
        assertEq(meta.adapterCount(), 1, "the venue stays listed");
    }
}
