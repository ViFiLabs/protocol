// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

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
///   through `poolManager.currencyDelta` and
///   meaningful only inside a lock. The core exposes no transient surface a
///   lens could read through.
/// @dev DEFERRED FROM THIS PASS, NOT DROPPED, AND WHY:
/// - `navL`, `navLP`: they reach the core's internal marks (`_marks`, `_lambda`,
///   `_realizationShare`). Re-deriving them here would be a second implementation of protocol
///   maths that can drift from the core's own, so they stay on the core's ABI until a lens can
///   call them without restating the formula.
/// - `rr`, `pR`, `rho`, `dMark`: derived ratios the core already publishes. A later lens pass
///   can add them; `rho` needs a PoolManager `slot0` read this lens does not make today.
/// - `maxDraw`: the core's live custody bound for vault collection. It can be less than
///   the booked `aU` that the lens publishes as `float()`.
interface IViFiLens {
    /**
     * @notice Read unreserved payable float, in raw USDC units.
     * @dev    Deducts live custody loss and nominal reservations. Zero while their backing
     *         is short. A donation changes custody slack without changing the float ledger.
     * @return assets Raw USDC available to non-vault consumers.
     */
    function unreservedFloat() external view returns (uint256 assets);

    /**
     * @notice DEPRECATED: use floatBufferFloor instead.
     * @return assets Minimum deployment buffer, in raw USDC units.
     */
    function bufferFloor() external view returns (uint256 assets);

    /**
     * @notice Read the minimum float held back from deployment, in raw USDC units.
     * @dev    One percent of booked NAV. Live pool trades can change this value.
     *         This is a deployment limit, not a settlement price or a redemption limit.
     * @return assets Minimum deployment buffer, in raw USDC units.
     */
    function floatBufferFloor() external view returns (uint256 assets);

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
     * The live custody ceiling can be lower after an unbooked loss.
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
     * @dev ZERO FOR A TERMINATED CURRENCY, NOT `S_U - S_R`. The touch collapsed the purse to the
     * float with the rest of the Vault's share and cancelled the parked R, so what the closed
     * escrow holds is the user claim over a dust `S_R`: the identity would report the senior
     * claim as a purse no door can spend. Read the escrow off `books(id)` instead.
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
     * @dev REVERTS `MetaVifi.CurrencyTerminated` FOR A CLOSED CURRENCY. The touch cancels every
     * parked R, so `S_R` is zero or the wei the pool's rounding stranded: the ratio would be a
     * division by zero or a number about dust. A closed currency settles at `dMark(id)`, the lock.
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
     * @dev FOR A CLOSED CURRENCY IT IS `lockedD`, the `D` the touch froze and every `claimFiat`
     * divides by -- the live sum no longer exists once the parked R is cancelled (`pR(id)`).
     * @param id The versioned currency id.
     * @return d The denominator, WAD.
     */
    function dMark(bytes32 id) external view returns (uint256 d);

    /**
     * @notice The reserve ratio RR = S_U/S_R for one currency, WAD.
     * @dev `type(uint256).max` when nothing is circulating: escrow over no claims is unbounded, and
     * the one caller compares rather than divides. A closed currency reads it too, because the
     * touch cancels its redemption supply to under one raw unit.
     * @param id The versioned currency id.
     * @return ratio S_U/S_R, WAD.
     */
    function rr(bytes32 id) external view returns (uint256 ratio);

    /**
     * @notice Canon's funding rate `lambda` for one registered currency (Definition 6,
     * `core-maths.md:236`), WAD: the factor issuance scales its R leg by, `lambda = FR`.
     * @dev BELOW WAD IS A DEVALUATION AND ABOVE IT A STRENGTHENING, and the two are not
     * symmetric. `lambda < 1` throttles R so fiat-per-R climbs back toward the oracle and
     * the buyer's above-par slice `Delta_U(1-lambda)` fills `C_U` — free, always available.
     * `lambda > 1` mints extra R and SPENDS `C_U` to do it, which is why canon caps that
     * side with I2 (`:231`) and not this one.
     * @dev IT REPORTS THE PAUSE BUT NOT THE SPLIT, AND A CALLER SIZING A LARGE TRADE MUST
     * KNOW THE DIFFERENCE. I2 is two mechanisms: the s4 pause is a property of `lambda`
     * itself and is inside this number, so a strengthening against an empty purse reads
     * exactly `1`. The split is a property of a `Delta_U`, not of a rate — there is no
     * `Delta_U` here to split — so a trade larger than `C_U/(lambda-1)` settles at a
     * BLENDED rate strictly between this quote and `1`, the frozen `lambda` on
     * `Delta^cap_U` and par on the rest (`_fundedR`). Nothing can be over-issued by
     * misreading it: the budget is enforced on the issuance path, not requested from the
     * caller. It is a quote that flatters a big trade, never one that endangers the purse.
     * @dev IT IS THE PRE-TRADE RATE, and reading it after a mint gives a different number:
     * every expansion moves `P_R` toward `O_R` (Proposition 2, `:239`), so `lambda` walks
     * back toward WAD as the rule does its job. A caller sizing a trade off this must treat
     * it as a spot quote, not a rate the trade will settle at.
     * @dev MOVED OFF THE CORE FOR EIP-170, like `pR` and `rho`. The core keeps the same arithmetic
     * internally as `MetaVifi._lambda`, which is what issuance actually mints at; this quote reads
     * the same inputs and the same file-level `EPSILON`, and `test/Lambda.t.sol` holds the two
     * together by checking every quote against the R a mint really issues.
     * @dev REVERTS `MetaVifi.CurrencyTerminated` FOR A CLOSED CURRENCY: no issuance can reach it,
     * and the `P_R` this divides is gone with the parked R (`pR(id)`).
     * @param id The versioned currency id.
     * @return rate `lambda`, WAD.
     */
    function lambda(bytes32 id) external view returns (uint256 rate);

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
