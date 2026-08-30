// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";
import {VARQ} from "src/libraries/VARQ.sol";

/// @notice Test-only door to the expansion primitive and the VFE rows it
/// writes. Seeding constructs direct library vectors; production genesis is
/// covered through `registerCurrency`. The ledger call is the library member
/// itself, so this suite measures CM 5.1 rather than the settlement wrapper.
contract ExpansionHarness is ViFiCore {
    using VARQ for DataTypes.CoreStorage;

    // USDC is a non-zero placeholder: this harness never books an external leg.
    constructor() ViFiCore(address(1), address(2)) {}

    /// @dev The reference VFE: supplies, pool reserves, the stored oracle rate,
    /// and a buffer expressed as `sU = sR + cU`. The escrow opens at zero and
    /// takes only what an expansion puts in, so I1 reads as a pure delta.
    function seedExpansionState(
        bytes32 ccy,
        uint256 sR,
        uint256 sF,
        uint256 xR,
        uint256 yF,
        uint256 oR,
        uint256 cU,
        uint256 gammaBps,
        uint256 alphaBps
    ) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sR = sR;
        vfe.sF = Fiat.wrap(sF);
        vfe.xR = xR;
        vfe.yF = Fiat.wrap(yF);
        vfe.oR = oR;
        vfe.oRTimestamp = uint64(block.timestamp);
        vfe.config.gateConfig.tauStale = 7 days;
        vfe.sU = Dollars.wrap(sR + cU);
        vfe.config.gamma = gammaBps;
        vfe.config.alphaShare = alphaBps;
        // the seeded pool fiat is a location of the seeded supply (I2)
        vfe.wF = Fiat.wrap(sF - yF);
    }

    /// @dev Explicit timing hook for the staleness-degradation suite.
    function seedOracleTiming(bytes32 ccy, uint64 acceptedAt, uint64 staleAfter) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.oRTimestamp = acceptedAt;
        vfe.config.gateConfig.tauStale = staleAfter;
    }

    /// @dev Adds the registration fields needed to drive the real poke door.
    function seedPokeRegistration(bytes32 ccy, address proxy, address gate) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.config.fiatProxy = proxy;
        vfe.config.oracleGate = gate;
    }

    /// @dev Drives the library member directly, in 18d, with no session: the
    /// delta legs and their settlement are the core entry's job (#31 drives
    /// that path), and this suite is about the ledger row.
    function expand(bytes32 ccy, uint256 grossIn18) external returns (uint256 outF) {
        return Fiat.unwrap(_coreStorage().expansion(ccy, Dollars.wrap(grossIn18)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        VFE row reads                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function suOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].sU);
    }

    function srOf(bytes32 ccy) external view returns (uint256) {
        return _coreStorage().vfes[ccy].sR;
    }

    function sfOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].sF);
    }

    function xrOf(bytes32 ccy) external view returns (uint256) {
        return _coreStorage().vfes[ccy].xR;
    }

    function yfOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].yF);
    }

    function wFOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].wF);
    }

    function zfOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].zF);
    }

    function euOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].eU);
    }

    function quOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].qU);
    }

    function buOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].bU);
    }

    function huOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].hU);
    }
}
