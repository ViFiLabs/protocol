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
/// - `vFiatBalanceOf`: the vFiat is a real ERC-20 (`src/FT.sol`), so
///   `IERC20.balanceOf` is the read and needs no lens.
/// - `currencyDelta`: the only deltas on `main` are v4's own, readable
///   through `poolManager.currencyDelta` (`src/ViFiRouter.sol:339`) and
///   meaningful only inside a lock. The core exposes no transient surface a
///   lens could read through.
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
     * @notice S_U, the escrowed dollars behind one currency's claims.
     * @dev Live booked value, USDC 6 dp. Canon's `S_U`
     * (`core-maths.md:72`); the escrow identity's first term.
     * @param id The versioned currency id.
     * @return sU Escrowed dollars. // USDC 6 dp
     */
    function sU(bytes32 id) external view returns (uint256 sU);

    /**
     * @notice H_U, one currency's dollars allocated but not yet deployed.
     * @dev Live booked value, USDC 6 dp. Moves through the airlock's
     * headroom passages (`deployHubToHeadroom`, `pullFromHub`).
     * @param id The versioned currency id.
     * @return hU Hub dollars. // USDC 6 dp
     */
    function hU(bytes32 id) external view returns (uint256 hU);

    /**
     * @notice Q_U, one currency's alpha-share of fees: the vault LPs' income.
     * @dev Live booked value, USDC 6 dp. Inert while `gamma` is zero.
     * @param id The versioned currency id.
     * @return qU Vault income. // USDC 6 dp
     */
    function qU(bytes32 id) external view returns (uint256 qU);

    /**
     * @notice B_U, one currency's beta-share of fees: the rent owed to the
     * Guarantor (Proposition 9, `core-maths.md:671`).
     * @dev Live booked value, USDC 6 dp. A claimant's figure, not the
     * vault's: outside the Vault claim ladder by design.
     * @param id The versioned currency id.
     * @return bU Guarantor rent owed. // USDC 6 dp
     */
    function bU(bytes32 id) external view returns (uint256 bU);

    /**
     * @notice E_U, the four-term escrow sum for one currency:
     * `S_U + Q_U + B_U + H_U` (`core-maths.md:147`).
     * @dev Live booked value, USDC 6 dp. The denominator the booked-claims
     * bound `M_U` is measured against. The sum of the four getters above.
     * @param id The versioned currency id.
     * @return eU Escrowed dollars plus every fee bucket. // USDC 6 dp
     */
    function eU(bytes32 id) external view returns (uint256 eU);

    /**
     * @notice Z_F, one currency's parked fiat book.
     * @dev Live booked value, WAD. Marked through `_marks` at
     * `V_F(Z_F)`, never through a token balance: a donation moves neither.
     * @param id The versioned currency id.
     * @return zF Parked fiat. // WAD
     */
    function zF(bytes32 id) external view returns (uint256 zF);

    /**
     * @notice Z_R, one currency's parked redemption book.
     * @dev Live booked value, WAD. Marked at `rho/D`, never at par: the
     * pair realizes par exactly across both legs, so a par mark would
     * double-count the fiat leg (`MetaVifi._marks`).
     * @param id The versioned currency id.
     * @return zR Parked redemption. // WAD
     */
    function zR(bytes32 id) external view returns (uint256 zR);
}
