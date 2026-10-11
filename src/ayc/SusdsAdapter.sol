// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {Addresses} from "src/utils/Addresses.sol";

// THE DEPLOY-TIME RANGE for `SusdsAdapter.maxPremiumBps`, not the policy. Canon fixes
// per-asset admission values "inside the deploy-time ranges" (`core-maths.md:427`, the G-48
// pattern), so the outer bound is immutable in code while the value inside it is configured:
// see `config.toml`'s `[ayc].susds_max_premium_bps`. A premium bound past this is not a bound
// at all -- at 1.5 USDS per sUSDS the venue has decades of Sky Savings Rate accrual before par
// is that far away -- so anything above it is a typo rather than a policy.
//
// File level, not a contract member, so `script/helpers/Deploy.sol` can reach it by a named
// import and the figure lives in exactly one place (AGENTS.md section 12). Solidity does not
// admit `SusdsAdapter.MAX_PREMIUM_BPS` for a contract-level constant, which is what a first
// attempt at this tried. NatSpec is not valid on a file-level variable (solc 6546), which is
// why this block is `//` rather than `///` -- the same shape `MetaVifi`'s `USDC_TO_WAD` takes.
uint256 constant SUSDS_MAX_PREMIUM_BPS = 5_000;

interface IRhoProvider {
    /// @notice Returns the timestamp anchoring the current extrapolated rate.
    function getRho() external view returns (uint256 rho);
}

/// @notice The sUSDS venue: USDC in and out through Sky's PSM3, with the position held as
/// sUSDS. Three hooks against `BaseAYCAdapter`, which carries the core gate, the cost basis,
/// the plausibility ceiling and the USDC surface the core calls.
/// @dev THIS NEEDS ITS OWN SUBCLASS FOR ONE REASON: sUSDS's asset is USDS, not USDC. A venue
/// whose `asset()` is already the escrow asset is a plain ERC-4626 adapter — one contract
/// type covering every such vault, parameterized by the vault address. The PSM3 conversion
/// below is the entire difference, and it is why this venue is bespoke while Morpho, Yearn
/// and Euler would not be.
/// @dev The venue is fixed at compile time, so — uniquely among this POC's `src/` contracts
/// — it reads its addresses off `Addresses.sol` rather than taking them as constructor
/// arguments. A contract named `SusdsAdapter` whose venue is configurable is a
/// misconfiguration surface with no use: swapping venues means writing a new adapter.
/// @dev MAINNET ONLY: Sky has no Base Sepolia deployment — USDS, sUSDS and PSM3 all hold no
/// code there — so this adapter is never enrolled on 84532 and reads the mainnet constants.
/// That is also why the base's `usdc` argument is the mainnet one here.
/// @dev BOTH SWAP BOUNDS ARE ANCHORED ON PAR, NOT ON A LIVE QUOTE, and that is the whole
/// point of `maxPremiumBps` and its `SUSDS_MAX_PREMIUM_BPS` range. PSM3 prices sUSDS off
/// `IRateProviderLike(rateProvider).getConversionRate()` (`PSM3.sol:360`, `:373`), and it
/// reads that rate INSIDE the swap it is also asked to preview — so a bound computed from
/// `previewSwapExactIn` in the same transaction is the swap's own answer handed back to it
/// and can never bind, whatever the rate says. Par is the reference that does not come from
/// the venue: sUSDS is a savings vault over USDS, so its conversion rate is at or above
/// `1e27` by construction and one USDC can never legitimately buy less than
/// `1e12 / (1 + premium)` sUSDS wei, nor cost more than `1e12` sUSDS wei to buy back.
/// @dev A SWAP BOUND IS NOT ONE OF CANON'S ADMISSION PARAMETERS, and saying so is part of
/// the parameter's justification. Canon's AYC admission set is closed and enumerated — "a
/// single Curator lists an asset and fixes its per-asset parameters at admission — haircut,
/// staleness bound and fallback posture, publisher-trust band, harvest cadence, exposure
/// caps — inside the deploy-time ranges" (`core-maths.md:427`) — and a per-swap execution
/// bound is not a member of it. It is not an omission either: canon's instrument against a
/// venue that will not pay what it reports is the HAIRCUT, a continuous discount on the mark
/// rather than a bound on the trade. So `maxPremiumBps` is a ViFi addition the POC's shape
/// forces, not an instance of canon's set — and the shape is why. Canon's adapters are read
/// surfaces that only publish `valuationInUSDC`; this one moves money through PSM3, so it is
/// the only AYC surface in the design with a swap to bound at all.
/// @dev NOR DOES THE SIBLING NEED ONE. `ERC4626Adapter` cannot carry this defect: ERC-4626's
/// `deposit` and `withdraw` take no minimum-out or maximum-in argument, so there is no bound
/// slot to fill with the venue's own answer. Its exposure is the different one its own
/// `withdrawableNow` docblock states, and canon assigns that to the haircut too.
contract SusdsAdapter is BaseAYCAdapter {
    uint256 internal constant BPS = 10_000;

    /// @dev USDC is 6 dp and sUSDS is 18: `1e12` sUSDS wei per USDC unit is exactly par.
    uint256 internal constant USDC_TO_SUSDS = 1e12;

    error PremiumBoundTooLoose(uint256 bps);

    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    /// @notice How far above par sUSDS may be priced before `_deploy` refuses, in basis
    /// points. Read from `config.toml`'s `[ayc].susds_max_premium_bps` by
    /// `Deploy.resolveSusdsMaxPremiumBps` and passed in:
    /// section 8's second bucket, a ViFi decision an operator retunes per deployment and per
    /// venue. The operator sets it before Curator admission, and the constructor freezes it.
    /// The core registry separately fixes the gain ceiling at admission.
    /// @dev IT MUST BE REVISITED OVER THE VENUE'S LIFE, because the savings rate compounds
    /// into it. Measured at `Addresses.FORK_BLOCK` the live rate is
    /// `1.108156666934249563e27`, i.e. 1,082 bps of premium, so a bound under 1,082 refuses
    /// every deploy today and the headroom above it is finite. Refusing is the right failure:
    /// a rate nobody has looked at since deployment is exactly what this bound exists to stop
    /// the adapter paying.
    uint256 internal immutable maxPremiumBps;

    constructor(address _metaVifi, uint256 _maxPremiumBps) BaseAYCAdapter(_metaVifi, Addresses.USDC) {
        if (_maxPremiumBps > SUSDS_MAX_PREMIUM_BPS) revert PremiumBoundTooLoose(_maxPremiumBps);
        maxPremiumBps = _maxPremiumBps;
        i_usdc.approve(Addresses.PSM3, type(uint256).max);
        SUSDS.approve(Addresses.PSM3, type(uint256).max);
    }

    /// @dev PSM3 swaps atomically, so a withdrawal settles in the transaction that asks for
    /// it. Unlike a lending vault, there is no borrowed-out liquidity that could make a
    /// nominally synchronous venue fail to pay on the day it matters.
    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    /// @dev `rho` shows when the relay of Sky rate changes last refreshed. An old value does
    /// not prove the price is wrong because the provider extrapolates it from chi, ssr and rho.
    function priceUpdatedAt() external view override returns (uint256) {
        return IRhoProvider(PSM.rateProvider()).getRho();
    }

    /// @dev `swapExactOut(SUSDS, USDC, ...)` pays from the PSM's own USDC, held at its
    /// `pocket` (the address `setPocket` may deploy it from into a yield strategy), not from
    /// the PSM contract itself. That balance, not this venue's position, is the bound a
    /// withdrawal of any size actually meets.
    function withdrawableNow() external view override returns (uint256) {
        return i_usdc.balanceOf(PSM.pocket());
    }

    /// @dev `minAmountOut` IS PAR DISCOUNTED BY `maxPremiumBps`, never the live preview. The
    /// preview used to be passed here and protected nothing: `previewSwapExactIn` and
    /// `swapExactIn` both call `_getSwapQuote` against the same `getConversionRate()` read
    /// (`PSM3.sol:237`, `:122`), so the floor was the execution's own answer and
    /// `require(amountOut >= minAmountOut)` (`PSM3.sol:125`) could not fire on any rate.
    /// This floor is a fact about the asset instead: `usdcAmount` dollars buy at least
    /// `usdcAmount * 1e12` sUSDS wei at par, and at most `maxPremiumBps` less than that once
    /// the vault has accrued. A rate provider reporting sUSDS far above its true value hands
    /// this adapter dust for real dollars, and this line is what refuses it.
    /// @dev It rounds the floor DOWN, which loosens it by under a wei and is the direction
    /// that keeps an honest deploy alive; the window `maxPremiumBps` opens is hundreds of
    /// basis points wide, so a wei of rounding is not the term that matters.
    function _deploy(uint256 usdcAmount) internal override {
        uint256 atPar = usdcAmount * USDC_TO_SUSDS;
        uint256 minOut = (atPar * BPS) / (BPS + maxPremiumBps);
        PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, usdcAmount, minOut, address(this), 0);
    }

    /// @dev `swapExactOut`, so the core receives precisely what it asked for and PSM3's
    /// rounding lands on the position rather than on the payment.
    /// @dev `maxAmountIn` IS PAR EXACTLY, and it needs no tolerance in this direction. It
    /// used to be `SUSDS.balanceOf(address(this))` — "spend whatever it takes", which is the
    /// absence of a bound rather than a loose one. Buying `usdcAmount` USDC costs
    /// `usdcAmount * 1e12 * 1e27 / rate` sUSDS wei (`PSM3._convertToSUsds`), so at or above
    /// par it costs par or less, and `require(amountIn <= maxAmountIn)` (`PSM3.sol:148`)
    /// fires exactly when the rate has fallen BELOW par — a state a savings vault cannot
    /// honestly be in. Measured at `Addresses.FORK_BLOCK`: 100 USDC costs
    /// 90.239948e18 sUSDS against a par ceiling of 100e18, so the live margin is 10.8% and
    /// widens as the rate accrues.
    /// @dev A PSM3 EXIT FEE WOULD BE REFUSED BY NAME rather than silently paid, and that is
    /// deliberate. PSM3 charges none today (measured: 100 USDC round-trips to 99.999999, one
    /// raw unit of rounding and nothing else), and a fee that pushed the cost past par would
    /// mean the venue had started charging more than a dollar of sUSDS for a dollar of USDC.
    function _withdraw(uint256 usdcAmount, address to) internal override {
        uint256 maxIn = usdcAmount * USDC_TO_SUSDS;
        PSM.swapExactOut(Addresses.SUSDS, Addresses.USDC, usdcAmount, maxIn, to, 0);
    }

    /// @dev The whole sUSDS balance previewed back to USDC — what the venue would actually
    /// pay, not a notional mark on tokens the protocol could not convert. PSM3 rounds the
    /// preview down.
    function _grossValueUSD() internal view override returns (uint256) {
        uint256 bal = SUSDS.balanceOf(address(this));
        if (bal == 0) return 0;
        return PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, bal);
    }
}
