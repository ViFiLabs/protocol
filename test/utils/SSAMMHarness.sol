// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {SSAMM} from "src/libraries/SSAMM.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Fiat} from "src/utils/Money.sol";

/// @notice Test-only door to the SSAMM members that read or write a book.
/// @dev Seeding stands in for genesis (#50) and listing (#36), the only
/// production writers of a book's opening state; the calls below are the
/// library members themselves, so the suite measures their arithmetic rather
/// than the session wrapper `ViFiCore` puts around them.
contract SSAMMHarness is ViFiCore {
    using SSAMM for DataTypes.CoreStorage;

    // USDC is a non-zero placeholder: this harness never books an external leg.
    constructor() ViFiCore(address(1), address(2)) {}

    /// @dev A book at an arbitrary point in its life: reserves and standing
    /// commitment set independently, which genesis cannot do but which is what
    /// lets the price be fuzzed across the whole domain rather than the slice
    /// one opening reaches.
    function seedBook(bytes32 ccy, bytes32 wrapper, uint256 xSyn, uint256 yRwa, uint256 sG, uint256 aSS) external {
        DataTypes.WrapperBook storage book = _coreStorage().vfes[ccy].books[wrapper];
        book.xSynF = Fiat.wrap(xSyn);
        book.yRwaF = Fiat.wrap(yRwa);
        book.guarantor.sG = sG;
        book.cfg.aSS = aSS;
    }

    function seedCooling(bytes32 ccy, bytes32 wrapper, uint256 pendingShares) external {
        _coreStorage().vfes[ccy].books[wrapper].pendingShares = pendingShares;
    }

    function join(bytes32 ccy, bytes32 wrapper, uint256 shares) external view returns (uint256, uint256) {
        return _coreStorage().join(ccy, wrapper, shares);
    }

    function seedPrice(bytes32 ccy, bytes32 wrapper, uint256 synAmt, uint256 rwaAmt) external view returns (uint256) {
        return _coreStorage().seed(ccy, wrapper, synAmt, rwaAmt);
    }
}
