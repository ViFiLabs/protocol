// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/// @notice Builds a currency: deploys its two token legs, opens and prices its pools, then hands it to MetaVifi,
/// which keeps custody. Nothing here ever holds a token
interface IViFiFactory {
    /// @notice Builds one currency and registers it in the core
    /// @dev Only the core's bound keeper may call, because genesis mints the core's vpAMM position inside a
    /// PoolManager lock; VifiKeeper.createCurrency opens that lock and carries the Curator gate. Not once-only:
    /// MetaVifi.registerCurrency refuses a reused id. Both legs' token names and symbols come from currencyName:
    /// for "NGN" the fiat leg is FT-NGN / NGNV and the reserve leg RT-NGN / rNGNV. The registry id is the hash of
    /// currencyName, so a successor currency over the same fiat needs a new name. Every parameter and hook is
    /// checked, and the genesis computed, before any token or pool is created. ssammFee and vpammFee must be
    /// zero. The protocol's fee is gamma, split with alphaBps, which may be anywhere from 0 to 10_000. ssammHook
    /// must be a proxy that ssammBeacon deployed. Anyone may have one deployed with any parameters, so they are
    /// checked here: its amplification must equal ssammA, the value the Issuer signs, and its commitment lock
    /// must lie between one day and 90 days, both inclusive. varqHook must be a proxy that varqBeacon deployed;
    /// a VARQ hook has no parameters. rwaFiat is not checked against USDC on purpose: USDC is never a
    /// currency's rwaFiat
    /// @param p The currency's parameters
    /// @return id The registered currency id, the hash of p.currencyName
    function createCurrency(ViFiFactory.CurrencyParams calldata p) external returns (bytes32 id);

    /// @notice Returns the OracleGate pinned for every currency admitted by this factory
    /// @return The OracleGate address
    function oracleGate() external view returns (address);

    /// @notice Returns the genesis seed of the currency's ssAMM: the Issuer's genesis fiat and the rwaFiat that
    /// pairs it 1:1 by value
    /// @dev VifiKeeper.createCurrency reads it inside the lock that registered the currency and deposits both
    /// into the ssAMM as the Issuer's genesis Guarantor shares. Computed from the registered params and the
    /// oracle rate recorded at genesis, not the live rate, so it matches what registerCurrency minted. The
    /// rwaFiat leg rounds up, so the Issuer never pairs the fiat with less rwaFiat than its value
    /// @param id The registered currency
    /// @return wF The Issuer's genesis fiat, WAD, held by the core until the seed
    /// @return rwaAmount The rwaFiat that pairs it, in the token's own decimals
    function seedAmounts(bytes32 id) external view returns (uint256 wF, uint256 rwaAmount);

    /// @notice Returns the core this factory registers into
    /// @return The core
    function meta() external view returns (MetaVifi);

    /// @notice Returns the vpAMM hook every currency's vpAMM names
    /// @dev One hook serves every currency, since it holds no per-pool state. MetaVifi.registerCurrency reads it
    /// here and refuses a vpAMM key naming any other. It is a proxy of the vpAMM HookBeacon, so its code can
    /// change while its address and its reserves stay
    /// @return The vpAMM hook address
    function vpammHook() external view returns (address);

    /// @notice Returns the HookBeacon whose proxies are the only ssAMM hooks this factory admits
    /// @return The beacon address
    function ssammBeacon() external view returns (address);

    /// @notice Returns the HookBeacon whose proxies are the only VARQ hooks this factory admits
    /// @return The beacon address
    function varqBeacon() external view returns (address);
}
