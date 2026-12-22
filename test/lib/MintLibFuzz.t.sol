// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {EPSILON, USDC_TO_WAD} from "src/MetaVifi.sol";
import {SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {MAX_ALPHA_BPS} from "src/interfaces/core/IRent.sol";
import {ORACLE_RATE_CEILING, ORACLE_RATE_FLOOR} from "src/oracle/OracleGateStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MintLibHarness} from "test/utils/MintLibHarness.sol";

/// @notice Bounded fuzz of `MintLib`'s mint of one currency, through a harness that exposes its internal
/// functions: the two legs a mint issues (the fiat leg at the oracle rate, the redemption leg at the funding
/// rate) and the way the entry fee is split between the vault, the Guarantors and the escrow. The core's own
/// doors are exercised by the fork suites; this is the arithmetic at the boundary of the admitted rates.
contract MintLibFuzzTest is Test {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant BPS = 10_000;
    /// @dev The largest entry the fuzz draws, USDC 6 dp: one billion dollars
    uint256 internal constant MAX_USDC_IN = 1e15;
    /// @dev The largest headroom the fuzz draws, USDC 6 dp
    uint256 internal constant MAX_HEADROOM = 1e15;
    /// @dev The fee ceiling a factory admits at registration, WAD
    uint256 internal constant MAX_GAMMA = 5e16;
    /// @dev The redemption supply bounds the fuzz draws, WAD: one token to a trillion
    uint256 internal constant MIN_SUPPLY = 1e18;
    uint256 internal constant MAX_SUPPLY = 1e30;
    /// @dev The funding rate the fuzz draws, WAD: well under par to twenty times par
    uint256 internal constant MIN_FUNDING_RATE = 0.05e18;
    uint256 internal constant MAX_FUNDING_RATE = 20e18;

    MintLibHarness internal harness;

    function setUp() public {
        harness = new MintLibHarness();
    }

    /// @dev What one seeded mint was run against
    struct Legs {
        uint256 rate;
        uint256 supplyR;
        uint256 supplyF;
        uint256 headroom;
        uint256 lambda;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         The two legs                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Over the admitted rates, any entry issues the fiat leg at the oracle rate rounded down, and a
    /// redemption leg that is under par below par funding and above par only by the subsidy, which is under the
    /// funded share of the premium and under the headroom. The escrow grows by the whole input, both parked books
    /// by what was minted, and the headroom stays non-negative.
    function test_fuzz_mintLegs_followTheOracleAndFundingRules(
        uint256 rate,
        uint256 supplyR,
        uint256 fundingRate,
        uint256 headroom,
        uint256 usdcIn
    ) public {
        _assertLegs(rate, supplyR, fundingRate, headroom, usdcIn);
    }

    /// @notice Neither leg shrinks as the entry grows, from the same state
    function test_fuzz_mintLegs_neverShrinkWithTheInput(
        uint256 rate,
        uint256 supplyR,
        uint256 fundingRate,
        uint256 headroom,
        uint256 usdcA,
        uint256 usdcB
    ) public {
        _seedLegs(rate, supplyR, fundingRate, headroom);
        uint256 a = bound(usdcA, 0, MAX_USDC_IN);
        uint256 b = bound(usdcB, a, MAX_USDC_IN);

        uint256 snap = vm.snapshotState();
        (uint256 ftA, uint256 rtA) = harness.mintLegs(a);
        vm.revertToState(snap);
        (uint256 ftB, uint256 rtB) = harness.mintLegs(b);

        assertLe(ftA, ftB, "the fiat leg");
        assertLe(rtA, rtB, "the redemption leg");
    }

    /// @notice The lowest and highest admitted rates, the smallest and largest supplies, no headroom and a lot of
    /// it, at the smallest and largest entries: every case issues without overflow
    function test_mintLegs_atTheEdgesOfTheAdmittedRanges() public {
        uint256[2] memory rates = [ORACLE_RATE_FLOOR + 1, ORACLE_RATE_CEILING - 1];
        uint256[2] memory supplies = [MIN_SUPPLY, MAX_SUPPLY];
        uint256[2] memory fundingRates = [MIN_FUNDING_RATE, MAX_FUNDING_RATE];
        uint256[2] memory headrooms = [uint256(0), MAX_HEADROOM];
        uint256[3] memory entries = [uint256(0), 1, MAX_USDC_IN];
        for (uint256 a = 0; a < 2; a++) {
            for (uint256 b = 0; b < 2; b++) {
                for (uint256 c = 0; c < 2; c++) {
                    for (uint256 d = 0; d < 2; d++) {
                        for (uint256 e = 0; e < 3; e++) {
                            harness = new MintLibHarness();
                            _assertLegs(rates[a], supplies[b], fundingRates[c], headrooms[d], entries[e]);
                        }
                    }
                }
            }
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The fee                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Whatever the fee rate, the split and the number of live Guarantor shares, the escrow and the two fee
    /// books sum to the input exactly. The vault's share is its bps share of the fee rounded down and the
    /// Guarantors take the rest. With no live share the whole fee is the vault's. The rent per share rises by the
    /// Guarantors' share over the live shares rounded down, so the rent owed never exceeds the Guarantors' share
    /// and falls short of it by less than one raw unit.
    function test_fuzz_mint_splitsTheFeeWithoutLosingADollar(
        uint256 gamma,
        uint256 alphaBps,
        uint256 shares,
        uint256 usdcIn
    ) public {
        gamma = bound(gamma, 0, MAX_GAMMA);
        alphaBps = bound(alphaBps, 0, MAX_ALPHA_BPS);
        shares = bound(shares, 0, MAX_SUPPLY);
        usdcIn = bound(usdcIn, 0, MAX_USDC_IN);
        uint256 rate = (ORACLE_RATE_FLOOR + ORACLE_RATE_CEILING) / 2;
        // A par state: the funding rate is one and the escrow is exactly the redemption supply
        harness.seed(
            gamma, alphaBps, MAX_SUPPLY / USDC_TO_WAD, Math.mulDiv(MAX_SUPPLY, rate, WAD), MAX_SUPPLY, rate, shares
        );

        DataTypes.Currency memory before_ = harness.currency();
        uint256 rentBefore = harness.rentPerShare(harness.ID());
        harness.mint(usdcIn);
        DataTypes.Currency memory after_ = harness.currency();
        uint256 rentRise = harness.rentPerShare(harness.ID()) - rentBefore;

        uint256 toVault = after_.qU - before_.qU;
        uint256 toGuarantors = after_.bU - before_.bU;
        uint256 fee = toVault + toGuarantors;
        assertLe(fee, usdcIn, "the fee never exceeds the input");
        assertGe(fee * WAD, usdcIn * gamma, "the fee is never below its exact value");
        assertLt(fee * WAD, usdcIn * gamma + WAD, "and is within a wei of it");
        assertEq(after_.sU - before_.sU + fee, usdcIn, "the escrow and the two fee books sum to the input exactly");

        uint256 live = shares > SSAMM_MINIMUM_LIQUIDITY ? shares - SSAMM_MINIMUM_LIQUIDITY : 0;
        if (live == 0) {
            assertEq(toGuarantors, 0, "with no live Guarantor share the whole fee is the vault's");
            assertEq(rentRise, 0, "and no rent accrues");
        } else {
            assertEq(toVault, Math.mulDiv(fee, alphaBps, BPS), "the vault's share is its bps share, rounded down");
            // rent is in WAD per share: the Guarantors' dollars, scaled to 18 decimals, over the live shares
            uint256 owed = toGuarantors * USDC_TO_WAD * WAD;
            assertLe(rentRise * live, owed, "the rent owed never exceeds the Guarantors' share");
            assertGt((rentRise + 1) * live, owed, "and falls short of it by less than one raw unit per share");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Bounds the seeds, builds a currency at the funding rate they name and seeds the harness with it. The
    /// fiat supply is the redemption supply at the rate times the funding rate, and the escrow is the redemption
    /// supply in dollars plus the headroom. The returned lambda is the funding rate the core quotes: one when a rate
    /// above one has no headroom to fund it.
    function _seedLegs(uint256 rate, uint256 supplyR, uint256 fundingRate, uint256 headroom)
        internal
        returns (Legs memory l)
    {
        l.rate = bound(rate, ORACLE_RATE_FLOOR + 1, ORACLE_RATE_CEILING - 1);
        l.supplyR = bound(supplyR, MIN_SUPPLY, MAX_SUPPLY);
        l.supplyF = Math.mulDiv(
            Math.mulDiv(l.supplyR, l.rate, WAD), bound(fundingRate, MIN_FUNDING_RATE, MAX_FUNDING_RATE), WAD
        );
        l.headroom = bound(headroom, 0, MAX_HEADROOM);

        uint256 protocolRate = Math.mulDiv(l.supplyF, WAD, l.supplyR);
        l.lambda = Math.mulDiv(protocolRate, WAD, l.rate);
        if (l.lambda > WAD && l.headroom * USDC_TO_WAD <= Math.mulDiv(l.supplyR, EPSILON, WAD)) l.lambda = WAD;

        harness.seed(0, 0, l.supplyR / USDC_TO_WAD + l.headroom, l.supplyF, l.supplyR, l.rate, 0);
    }

    function _assertLegs(uint256 rate, uint256 supplyR, uint256 fundingRate, uint256 headroom, uint256 usdcIn)
        internal
    {
        Legs memory l = _seedLegs(rate, supplyR, fundingRate, headroom);
        usdcIn = bound(usdcIn, 0, MAX_USDC_IN);
        uint256 deltaU = usdcIn * USDC_TO_WAD;
        DataTypes.Currency memory before_ = harness.currency();

        (uint256 ftOut, uint256 rtOut) = harness.mintLegs(usdcIn);

        // The fiat leg is the input at the oracle rate whatever the funding rate is, rounded down
        assertLe(ftOut * WAD, deltaU * l.rate, "the fiat leg is never above the input at the oracle rate");
        assertGt((ftOut + 1) * WAD, deltaU * l.rate, "and is within a floor of it");

        // The share of the input the funding rate applies to is what the supply can absorb
        uint256 funded = Math.min(deltaU, l.supplyR);
        if (l.lambda <= WAD) {
            assertLe(rtOut, deltaU, "at or under par funding the redemption leg is never above par");
            assertGe(rtOut, Math.mulDiv(deltaU, l.lambda, WAD), "and is never below the input at the funding rate");
            // Rounded down: never above the exact value, and within a floor of it
            assertLe(rtOut * WAD + funded * (WAD - l.lambda), deltaU * WAD, "the redemption leg rounds down");
            assertGt((rtOut + 1) * WAD + funded * (WAD - l.lambda), deltaU * WAD, "by less than a wei");
        } else {
            assertGe(rtOut, deltaU, "above par funding the redemption leg is never below par");
            assertLe(rtOut - deltaU, Math.mulDiv(deltaU, l.lambda - WAD, WAD), "and exceeds par by under the premium");
            assertLe((rtOut - deltaU) * WAD, funded * (l.lambda - WAD), "and by under the funded share of it");
            assertLe(rtOut - deltaU, l.headroom * USDC_TO_WAD, "and by under the headroom");
        }

        DataTypes.Currency memory after_ = harness.currency();
        assertEq(after_.sU - before_.sU, usdcIn, "the escrow grows by the whole input");
        assertEq(after_.zF - before_.zF, ftOut, "the parked fiat grows by the fiat minted");
        assertEq(after_.zR - before_.zR, rtOut, "the parked redemption tokens grow by what was minted");
        assertEq(after_.ft.totalSupply(), l.supplyF + ftOut, "the fiat supply grows by the fiat minted");
        assertEq(after_.rt.totalSupply(), l.supplyR + rtOut, "the redemption supply grows by what was minted");
        assertGe(after_.sU, after_.rt.totalSupply() / USDC_TO_WAD, "the headroom stays non-negative");
    }
}
