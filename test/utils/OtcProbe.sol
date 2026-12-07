// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";

/// @notice A PoolManager stand-in that answers every extsload with one configured word, so a core built on it
/// reads one fixed vpAMM price. It sits at an address other than the canonical PoolManager's
contract Slot0Stub {
    bytes32 internal word;

    function setSqrtPrice(uint160 sqrtPriceX96) external {
        word = bytes32(uint256(sqrtPriceX96));
    }

    function extsload(bytes32) external view returns (bytes32) {
        return word;
    }
}

/// @notice A PoolManager stand-in that answers the extsload of one pool's slot 0 with the configured price and every
/// other extsload with zero, so the pool holds no position: the core reads a price and zero liquidity
contract PricePoolStub {
    bytes32 internal word;
    bytes32 internal priceSlot;

    function setSqrtPrice(uint160 sqrtPriceX96) external {
        word = bytes32(uint256(sqrtPriceX96));
    }

    function setPriceSlot(bytes32 slot) external {
        priceSlot = slot;
    }

    function extsload(bytes32 slot) external view returns (bytes32) {
        return slot == priceSlot ? word : bytes32(0);
    }
}

/// @notice A rate source stand-in with a fixed rate that is fresh and has no print pending
contract FreshRateStub {
    uint256 public immutable RATE;

    constructor(uint256 rate_) {
        RATE = rate_;
    }

    function rate(bytes32) external view returns (uint256) {
        return RATE;
    }

    function isStale(bytes32) external pure returns (bool) {
        return false;
    }

    function isPending(bytes32) external pure returns (bool) {
        return false;
    }
}

/// @notice A token stand-in that reports a fixed supply and nothing else
contract SupplyStub {
    uint256 public totalSupply;

    constructor(uint256 supply) {
        totalSupply = supply;
    }
}

/// @notice A core with one hand-seeded currency, for the setter's reads of the core's own pool manager
/// @dev Test-only. It writes the registry entry that registration would write; it adds no production logic
contract MetaVifiOtcProbe is MetaVifi {
    constructor(address usdc_, address poolManager_, address governance_, TerminationParams memory t_)
        MetaVifi(
            usdc_,
            poolManager_,
            1.5e18,
            governance_,
            7 days,
            1 days,
            2_500,
            t_,
            DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
        )
    {}

    function seedCurrency(bytes32 id, address ft, address rt, bool ftIsCurrency0, uint256 gamma) external {
        DataTypes.Currency storage c = currencies[id];
        c.ft = FT(ft);
        c.rt = RT(rt);
        c.ftIsCurrency0 = ftIsCurrency0;
        c.gamma = gamma;
    }

    /// @dev Seeds the rate source and the genesis inputs the setter's bounds read: the rate source, the provision,
    /// the opening premium, the genesis rate and the buffer
    function seedGenesis(
        bytes32 id,
        address rateSource,
        uint256 provision,
        uint256 premium,
        uint256 genesisOr,
        uint256 buffer
    ) external {
        DataTypes.Currency storage c = currencies[id];
        c.rateSource = IRateSource(rateSource);
        c.provision = provision;
        c.premium = premium;
        c.genesisOr = genesisOr;
        c.buffer = buffer;
    }
}
