// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";

/// @notice Canonical read lens over `MetaVifi` (spec 3.8.1, the StateView
/// pattern): unprivileged, replaceable, holding no state but the core
/// address. Every getter is a named read over the core's own public surface,
/// decoded into canon's quantities.
/// @dev EVERY VALUE IS A LIVE READ of booked ledger state. Reads move with
/// swaps, marks and fee growth inside a block and MUST NOT be treated as
/// settlement prices or hard floors by integrators: quote, then settle
/// through the core's own guarded paths. A redeploy supersedes the lens
/// without any core change; consumers pin it by address.
/// @dev THE READ MECHANISM IS THE CORE'S ABI, NOT ITS STORAGE. The core
/// publishes the whole registry entry through `currency(id)` and the float
/// through `aU()`, so the lens derives nothing from storage slots: there is
/// no layout assumption to drift, no `extsload` on the core to pay bytes for,
/// and a struct change the core compiles is a lens this file re-reads, not a
/// silent misread.
/// @dev DROPPED FROM THE SUPERSEDED LENS DESIGN, WITH THE REASONS:
/// - `circulatingSupply` and `supplyBreakdown`: the supply tree of the old
///   architecture no longer exists. `wF` is derived on demand as
///   `ft.totalSupply() - yF - zF` (`src/lib/TerminationLib.sol:67`), and its
///   `yF` pool leg is readable only through the core's internal position
///   mark. Nothing consumes `wF` between events, so the lens publishes no
///   number the core itself does not keep.
/// - `vFiatBalanceOf`: the vFiat is a real ERC-20 (`src/tokens/FT.sol`), so
///   `IERC20.balanceOf` is the read and needs no lens.
/// - `currencyDelta`: the only deltas on `main` are v4's own, readable
///   through `poolManager.currencyDelta` (`src/ViFiRouter.sol:339`) and
///   meaningful only inside a lock. The core exposes no transient surface a
///   lens could read through.
/// @dev DEFERRED FROM THIS PASS, NOT DROPPED, AND WHY:
/// - `navL`, `navLP`: they reach the core's internal marks (`_marks`, `_lambda`,
///   `_realizationShare`). Re-deriving them here would be a second implementation of protocol
///   maths that can drift from the core's own, so they stay on the core's ABI until a lens can
///   call them without restating the formula.
/// - `rr`, `pR`, `rho`, `dMark`: derived ratios the core already publishes. A later lens pass
///   can add them; `rho` needs a PoolManager `slot0` read this lens does not make today.
/// - `maxDraw`: not a separate quantity. It returns `aU` under a second selector, and the lens
///   already publishes `aU` as `float()`.
interface IViFiLens {
    /**
     * @notice The core this lens decodes.
     * @return core_ The immutable core binding.
     */
    function core() external view returns (MetaVifi core_);

    /**
     * @notice Lens suite version, recorded per deployment (see #63 posture).
     * @return version_ Semver string, e.g. "1.0.0".
     */
    function version() external pure returns (string memory version_);

    /**
     * @notice A_U, the singleton allocatable USDC float.
     * @dev Live booked value, USDC 6 dp; excludes AYC positions and every
     * per-currency bucket. Not a custody read: donations do not move it.
     * Equals `MetaVifi.maxDraw()`, the core's own ceiling for a withdrawal.
     * @return aU The float. // USDC 6 dp
     */
    function float() external view returns (uint256 aU);

    /**
     * @notice The six raw per-currency books in one call: `S_U`, `H_U`, `Q_U`, `B_U`, `Z_F`, `Z_R`.
     * @dev ONE FETCH, NOT SIX. The core publishes the whole registry entry through
     * `currency(id)`, so a single read here returns every raw book; a per-field getter would
     * re-fetch the same struct once per field. The four USD books are 6 dp, the two parked books
     * are WAD, and all six are live reads with the same caveat as every getter here.
     * @param id The versioned currency id.
     * @return sU Escrowed dollars (`core-maths.md:72`). // USDC 6 dp
     * @return hU Hub dollars, allocated but not yet deployed. // USDC 6 dp
     * @return qU Vault income: the alpha-share of fees. // USDC 6 dp
     * @return bU Guarantor rent owed: the beta-share (Proposition 9). // USDC 6 dp
     * @return zF Parked fiat, marked through `_marks`. // WAD
     * @return zR Parked redemption, marked at `rho/D`, never at par. // WAD
     */
    function books(bytes32 id)
        external
        view
        returns (uint256 sU, uint256 hU, uint256 qU, uint256 bU, uint256 zF, uint256 zR);

    /**
     * @notice E_U, the four-term escrow sum for one currency:
     * `S_U + Q_U + B_U + H_U` (`core-maths.md:147`).
     * @dev Live booked value, USDC 6 dp. The denominator the booked-claims
     * bound `M_U` is measured against. The sum of the four USD books `books(id)` returns.
     * @param id The versioned currency id.
     * @return eU Escrowed dollars plus every fee bucket. // USDC 6 dp
     */
    function eU(bytes32 id) external view returns (uint256 eU);

    /**
     * @notice C_U, one currency's convergence purse `S_U - S_R` (`core-maths.md:72`), USDC 6 dp.
     * @dev Live booked value. This is the over-collateralization that funds repricing: canonical
     * issuance spends it at `lambda > 1` and fills it at `lambda < 1`. It reverts
     * `MetaVifi.HeadroomNegative` when `S_U < S_R`, which canon reads as insolvency rather than
     * dust, so zero is a valid answer and a revert is a real one.
     * @param id The versioned currency id.
     * @return cU The purse. // USDC 6 dp
     */
    function cU(bytes32 id) external view returns (uint256 cU);

    /**
     * @notice O_R, the oracle rate one currency's own source publishes, WAD (NGN per USD).
     * @dev MANIPULATION SURFACE: this is the price every mint and every exit reads. It is a live
     * read of the entry's bound `OracleGate`, which holds the last accepted rate when stale.
     * Never use this view alone as a settlement price.
     * @param id The versioned currency id.
     * @return oR Oracle rate. // WAD
     */
    function oR(bytes32 id) external view returns (uint256 oR);
    /**
     * @notice P_R for one currency, WAD: the supply ratio S_F/S_R.
     * @dev Moved off the core with `rho`, `dMark` and `rr`: a derived ratio a reader can compute
     * from the entry, so it cost the core a dispatch and a decoder and bought nothing.
     * @param id The versioned currency id.
     * @return rate S_F/S_R, WAD.
     */
    function pR(bytes32 id) external view returns (uint256 rate);

    /**
     * @notice rho for one currency, WAD: the vpAMM's own ratio Y_F/X_R, from the live `slot0`.
     * @dev A live read, and one a swap can move inside a block: never a settlement price.
     * @param id The versioned currency id.
     * @return rate Y_F/X_R, WAD.
     */
    function rho(bytes32 id) external view returns (uint256 rate);

    /**
     * @notice D for one currency, WAD: `pR(id) + rho(id)`, the marks' valuation denominator.
     * @param id The versioned currency id.
     * @return d The denominator, WAD.
     */
    function dMark(bytes32 id) external view returns (uint256 d);

    /**
     * @notice The reserve ratio RR = S_U/S_R for one currency, WAD.
     * @dev `type(uint256).max` when nothing is circulating: escrow over no claims is unbounded, and
     * the one caller compares rather than divides.
     * @param id The versioned currency id.
     * @return ratio S_U/S_R, WAD.
     */
    function rr(bytes32 id) external view returns (uint256 ratio);

    /**
     * @notice True while the Guardian's singleton stop is in force.
     * @return paused True while `block.timestamp < pausedUntil`.
     */
    function isPausedGlobal() external view returns (bool paused);

    /**
     * @notice True while this VFE is stopped, at either scope.
     * @param id The versioned currency id.
     * @return paused True while the singleton or the VFE stop is in force.
     */
    function isPaused(bytes32 id) external view returns (bool paused);
}
