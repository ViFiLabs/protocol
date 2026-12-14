// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";

/// @notice A vpAMM hook stand-in that answers the price pair of every pool with one configured pair, so a core
/// reads one fixed vpAMM price, and holds no live reserves
contract PriceHookStub {
    uint256 internal reserve0;
    uint256 internal reserve1;

    function setReserves(uint256 reserve0_, uint256 reserve1_) external {
        reserve0 = reserve0_;
        reserve1 = reserve1_;
    }

    function priceReserves(bytes32) external view returns (uint256, uint256) {
        return (reserve0, reserve1);
    }

    /// @dev The live reserves are empty, so the core sees a pool with no depth to size an exit against
    function reserves(bytes32) external pure returns (uint256, uint256) {
        return (0, 0);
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

/// @notice A core with one hand-seeded currency, for the setter's reads of the currency's vpAMM hook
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

    function seedCurrency(bytes32 id, address ft, address rt, bool ftIsCurrency0, uint256 gamma, address vpammHook)
        external
    {
        DataTypes.Currency storage c = currencies[id];
        c.vpammKey.hooks = IHooks(vpammHook);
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
