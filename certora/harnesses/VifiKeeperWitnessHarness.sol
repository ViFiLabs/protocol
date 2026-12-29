// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";

// The keeper with the Issuer's seed witness readable: the struct hash createCurrency hands Permit2, which checks the
// Issuer's signature over it.
contract VifiKeeperWitnessHarness is VifiKeeper {
    constructor(
        address _governance,
        IPoolManager _poolManager,
        MetaVifi _metaVifi,
        ViFiFactory _factory,
        ISignatureTransfer _permit2
    ) VifiKeeper(_governance, _poolManager, _metaVifi, _factory, _permit2) {}

    // The witness for p, with the rate read from p's rate source for id, as createCurrency computes it.
    function seedConsentHashExt(ViFiFactory.CurrencyParams memory p, bytes32 id) external view returns (bytes32) {
        return _seedConsentHash(p, id);
    }

    // The witness for p at a given rate, encoded here as _seedConsentHash encodes it, for a rule that names the rate
    // the keeper read in its own call.
    function seedConsentHashAtRateExt(ViFiFactory.CurrencyParams memory p, uint256 rate)
        external
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(SEED_CONSENT_TYPEHASH, _currencyParamsHash(p), rate));
    }

    // The hash under which the witness takes a currency name.
    function currencyNameHashExt(string memory name) external pure returns (bytes32) {
        return keccak256(bytes(name));
    }
}
