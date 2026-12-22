// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {MintLib} from "src/lib/MintLib.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @dev A settable reference rate, the same for every currency
contract StubRateSource {
    uint256 internal current;

    function set(uint256 rate_) external {
        current = rate_;
    }

    function rate(bytes32) external view returns (uint256) {
        return current;
    }
}

/// @dev A settable ssAMM hook share count, which is all `MintLib.mint` reads off the hook
contract StubShareCount {
    uint256 public totalShares;

    function set(uint256 totalShares_) external {
        totalShares = totalShares_;
    }
}

/// @dev Exposes `MintLib`'s internal mint of a single currency, which a test cannot call directly. The harness is
/// the minter of the currency's tokens, so the tokens' supplies are the ones the mint itself creates plus whatever
/// `seed` gave the currency. It holds no USDC: `MintLib` moves none.
contract MintLibHarness {
    bytes32 public constant ID = keccak256("TKN");

    mapping(bytes32 => DataTypes.Currency) internal currencies;
    mapping(bytes32 => uint256) public rentPerShare;

    StubRateSource public immutable rateSource;
    StubShareCount public immutable shareCount;

    constructor() {
        rateSource = new StubRateSource();
        shareCount = new StubShareCount();
        DataTypes.Currency storage c = currencies[ID];
        c.ft = new FT("FT-TKN", "TKNV", address(this));
        c.rt = new RT("RT-TKN", "rTKNV", address(this));
        c.rateSource = IRateSource(address(rateSource));
        c.ssammKey.hooks = IHooks(address(shareCount));
    }

    /// @notice Sets the currency's fee, split and escrow, and mints its opening token supplies to the harness
    function seed(
        uint256 gamma,
        uint256 alphaBps,
        uint256 sU,
        uint256 ftSupply,
        uint256 rtSupply,
        uint256 rate,
        uint256 shares
    ) external {
        DataTypes.Currency storage c = currencies[ID];
        c.gamma = gamma;
        c.alphaBps = alphaBps;
        c.sU = sU;
        rateSource.set(rate);
        shareCount.set(shares);
        c.ft.mint(address(this), ftSupply);
        c.rt.mint(address(this), rtSupply);
    }

    function setRate(uint256 rate) external {
        rateSource.set(rate);
    }

    function mint(uint256 usdcIn) external returns (uint256 ftOut, uint256 rtOut) {
        (ftOut, rtOut,) = MintLib.mint(currencies, rentPerShare, ID, usdcIn);
    }

    function mintLegs(uint256 usdcIn) external returns (uint256 ftOut, uint256 rtOut) {
        return MintLib.mintLegs(currencies[ID], ID, usdcIn);
    }

    function currency() external view returns (DataTypes.Currency memory) {
        return currencies[ID];
    }
}
