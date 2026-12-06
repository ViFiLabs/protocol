// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IBaseAYCAdapter, AYC_ROUNDING_UNIT} from "src/interfaces/IBaseAYCAdapter.sol";
import {Addresses} from "src/utils/Addresses.sol";

// The largest maxPremiumBps the constructor accepts. The deployed value comes from config.toml.
// File level so the deploy helper can import it.
uint256 constant SUSDS_MAX_PREMIUM_BPS = 5_000;

interface IRhoProvider {
    /// @notice Returns the timestamp anchoring the current extrapolated rate.
    function getRho() external view returns (uint256 rho);
}

/// @notice The sUSDS venue adapter: USDC in and out through Sky's PSM3, with the position held as sUSDS
/// @dev Base mainnet only, since Sky has no Base Sepolia deployment; its addresses are compile-time
/// constants. Both swap bounds are set from par rather than a PSM3 quote: PSM3 reads its rate inside the
/// swap, so a quote taken in the same transaction can never bind it. sUSDS never trades below par, so par
/// bounds both directions
contract SusdsAdapter is BaseAYCAdapter {
    uint256 internal constant BPS = 10_000;

    /// @dev USDC is 6 dp and sUSDS is 18, so 1e12 sUSDS wei per USDC unit is par
    uint256 internal constant USDC_TO_SUSDS = 1e12;

    error PremiumBoundTooLoose(uint256 bps);

    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    /// @notice How far above par sUSDS may be priced before _deploy refuses, in bps. Set from config.toml
    /// at deployment and fixed by the constructor
    /// @dev The savings rate keeps raising sUSDS's premium over par. Once it passes this bound every deposit
    /// reverts and a new adapter is needed; that is the intended failure
    uint256 internal immutable i_maxPremiumBps;

    constructor(address _metaVifi, uint256 _maxPremiumBps) BaseAYCAdapter(_metaVifi, Addresses.USDC) {
        if (_maxPremiumBps > SUSDS_MAX_PREMIUM_BPS) revert PremiumBoundTooLoose(_maxPremiumBps);
        i_maxPremiumBps = _maxPremiumBps;
        i_usdc.approve(Addresses.PSM3, type(uint256).max);
        SUSDS.approve(Addresses.PSM3, type(uint256).max);
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev PSM3 swaps atomically, so a withdrawal settles in the calling transaction
    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    /// @inheritdoc IBaseAYCAdapter
    function valuationRoundingBound() external pure override returns (uint256) {
        return AYC_ROUNDING_UNIT;
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev The rate provider's rho: when Sky's rate was last relayed. The provider extrapolates from it, so
    /// an old value does not mean a wrong price
    function priceUpdatedAt() external view override returns (uint256) {
        return IRhoProvider(PSM.rateProvider()).getRho();
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev The USDC at the PSM's pocket, which pays withdrawals; that balance, not the position, bounds them
    function withdrawableNow() external view override returns (uint256) {
        return i_usdc.balanceOf(PSM.pocket());
    }

    /// @dev The premium bound, in bps, so the listing proposal can check a deployed adapter against config
    function maxPremiumBps() external view returns (uint256) {
        return i_maxPremiumBps;
    }

    /// @dev The minimum out is par less the premium bound, never a live preview, which reads the same rate as the
    /// swap and so cannot bind. It refuses a rate provider that prices sUSDS far above its value
    function _deploy(uint256 usdcAmount) internal override {
        uint256 atPar = usdcAmount * USDC_TO_SUSDS;
        uint256 minOut = (atPar * BPS) / (BPS + i_maxPremiumBps);
        PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, usdcAmount, minOut, address(this), 0);
    }

    /// @dev swapExactOut, so the core receives exactly what it asked for and PSM3's rounding lands on the
    /// position. The maximum in is par: a swap costing more, from a rate below par or a fee, reverts
    function _withdraw(uint256 usdcAmount, address to) internal override {
        uint256 maxIn = usdcAmount * USDC_TO_SUSDS;
        PSM.swapExactOut(Addresses.SUSDS, Addresses.USDC, usdcAmount, maxIn, to, 0);
    }

    /// @dev Swaps the whole sUSDS balance with the same par bound as a withdrawal, so a rate below par
    /// reverts. A balance too small to buy one raw USDC unit stays in the adapter
    function _withdrawAll(address to) internal override {
        uint256 bal = SUSDS.balanceOf(address(this));
        if (bal == 0 || PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, bal) == 0) return;
        PSM.swapExactIn(Addresses.SUSDS, Addresses.USDC, bal, bal / USDC_TO_SUSDS, to, 0);
    }

    /// @dev The whole sUSDS balance previewed back to USDC through PSM3, rounded down
    function _grossValueUSD() internal view override returns (uint256) {
        uint256 bal = SUSDS.balanceOf(address(this));
        if (bal == 0) return 0;
        return PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, bal);
    }
}
