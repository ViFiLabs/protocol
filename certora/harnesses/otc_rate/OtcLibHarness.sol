// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";

// OtcLib's four fills on a scene of their own, so the desk's books and its bound on nav() are checked over the real
// bodies. The fills read the core's float and currency registry from MetaVifi's storage slots 0 and 5
// (OtcLib.FLOAT_SLOT, CURRENCY_IDS_SLOT), so this contract's first six state variables are MetaVifi's first six, in
// MetaVifi's order, and the desk's own maps follow. The storage is left free; each fill forwards its arguments with
// the scene's pool manager.
// The copy the slice's new rules compile: the slice's harness as it stands in harnesses/, with views of the reads
// OtcLib._read takes an exit value from and of the two door prices, so the slice's other rows keep their harness.
// This copy adds one view, the mint price the forward door weighs, for the door rules that bound a fill by it; the
// band's copy in harnesses/otc_band/ stays as its rows compiled it.
// This copy, harnesses/otc_rate/, is harnesses/otc_mint/'s with one more view, the live street price OtcLib._observe
// reads, for the rules that bound a forward fill's FT per net dollar by it; otc_mint/ stays as its rows compiled it.
contract OtcLibHarness {
    uint256 internal aU; // slot 0, the float, as MetaVifi.aU
    uint256 internal tU; // slot 1, as MetaVifi.tU
    uint256 internal aResU; // slot 2, as MetaVifi.aResU
    address internal vault; // slot 3, as MetaVifi.vault
    mapping(bytes32 => DataTypes.Currency) internal currencies; // slot 4, as MetaVifi.currencies
    bytes32[] internal currencyIds; // slot 5, the registry, as MetaVifi.currencyIds
    mapping(bytes32 => DataTypes.OtcState) internal otcOf;
    mapping(bytes32 => uint256) internal rentPerShare;
    IPoolManager internal poolManager;

    // OtcLib's namespaced struct, declared as the library declares it, read at the library's own slot.
    struct OtcStorageView {
        mapping(bytes32 => uint256) snapshotOf;
        mapping(bytes32 => DataTypes.OtcNet) netOf;
    }

    // OtcLib's fills are external, so each runs by delegatecall on this contract's storage.
    function tryForward(bytes32 ccy, uint256 usdIn) external returns (uint256 filled, uint256 ftOut) {
        return OtcLib.tryForward(otcOf, rentPerShare, currencies, poolManager, ccy, usdIn);
    }

    function tryForwardExactOut(bytes32 ccy, uint256 ftOut) external returns (uint256 filled, uint256 otcFt) {
        return OtcLib.tryForwardExactOut(otcOf, rentPerShare, currencies, poolManager, ccy, ftOut);
    }

    function tryReverse(bytes32 ccy, uint256 fiatIn) external returns (uint256 filled, uint256 usdcOut) {
        return OtcLib.tryReverse(otcOf, rentPerShare, currencies, poolManager, ccy, fiatIn);
    }

    function tryReverseExactOut(bytes32 ccy, uint256 usdcOut) external returns (uint256 filled, uint256 otcUsdc) {
        return OtcLib.tryReverseExactOut(otcOf, rentPerShare, currencies, poolManager, ccy, usdcOut);
    }

    // Reads of the books and fields a fill reads or moves, with no arithmetic.
    function zFOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].zF;
    }

    function xROf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].xR;
    }

    function hUOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].hU;
    }

    function qUOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].qU;
    }

    function bUOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].bU;
    }

    function sUOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].sU;
    }

    function gammaOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].gamma;
    }

    function alphaBpsOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].alphaBps;
    }

    function rentPerShareOf(bytes32 ccy) external view returns (uint256) {
        return rentPerShare[ccy];
    }

    // The fixed code's OtcState has no premium limit; kept at zero so the specs that still name it build until their
    // rules are retired.
    function premiumLimitOf(bytes32) external pure returns (uint256) {
        return 0;
    }

    function fiatTokenOf(bytes32 ccy) external view returns (address) {
        return address(currencies[ccy].ft);
    }

    function redemptionTokenOf(bytes32 ccy) external view returns (address) {
        return address(currencies[ccy].rt);
    }

    function rateSourceOf(bytes32 ccy) external view returns (address) {
        return address(currencies[ccy].rateSource);
    }

    function ssammHookOf(bytes32 ccy) external view returns (address) {
        return address(currencies[ccy].ssammKey.hooks);
    }

    function terminatedOf(bytes32 ccy) external view returns (bool) {
        return currencies[ccy].terminated;
    }

    // The core's float and registry as the fills read them, at slots 0 and 5.
    function floatOf() external view returns (uint256) {
        return aU;
    }

    function registryLength() external view returns (uint256) {
        return currencyIds.length;
    }

    function registryAt(uint256 i) external view returns (bytes32) {
        return currencyIds[i];
    }

    function poolManagerOf() external view returns (address) {
        return address(poolManager);
    }

    // The desk's running totals per currency and the observer's block price, from the library's namespaced struct.
    function netFiatOf(bytes32 ccy) external view returns (int256) {
        return _otcStore().netOf[ccy].fiat;
    }

    function netUsdcOf(bytes32 ccy) external view returns (int256) {
        return _otcStore().netOf[ccy].usdc;
    }

    function sBlockOf(bytes32 ccy) external view returns (uint256) {
        return OtcLib.snapshotOf(ccy).sBlock;
    }

    // The reads OtcLib._read takes a currency's exit value from, through the real CoreLib.
    function pooledFOf(bytes32 ccy) external view returns (uint256 pooledF) {
        (, pooledF) = CoreLib.reserves(poolManager, currencies[ccy]);
    }

    function curveXROf(bytes32 ccy) external view returns (uint256 xR) {
        (xR,) = CoreLib.curveReserves(poolManager, currencies[ccy]);
    }

    function curveYFOf(bytes32 ccy) external view returns (uint256 yF) {
        (, yF) = CoreLib.curveReserves(poolManager, currencies[ccy]);
    }

    function pRateOf(bytes32 ccy) external view returns (uint256) {
        return CoreLib.pR(currencies[ccy]);
    }

    function ftSupplyOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].ft.totalSupply();
    }

    function rtSupplyOf(bytes32 ccy) external view returns (uint256) {
        return currencies[ccy].rt.totalSupply();
    }

    // The Allocator's two door prices the fills hand OtcLib._quote; zero is a door that is off.
    function pFwdOf(bytes32 ccy) external view returns (uint256) {
        return otcOf[ccy].pFwd;
    }

    function pRevOf(bytes32 ccy) external view returns (uint256) {
        return otcOf[ccy].pRev;
    }

    // A door's clearing price, the last lines of OtcLib._quote over the reads it takes them from (the live street
    // price, the block's, the mint price), for a fill that cleared: the block's word is this block's once the
    // observer ran. Forward: the lowest of the block, live and mint prices; reverse: the higher of block and live.
    function forwardPriceOf(bytes32 ccy) public view returns (uint256 p) {
        DataTypes.Currency storage c = currencies[ccy];
        uint256 rho = CoreLib.rho(poolManager, c);
        uint256 sLive = CoreLib.pR(c) + rho;
        uint256 sBlock = OtcLib.snapshotOf(ccy).sBlock;
        uint256 rate = c.rateSource.rate(ccy);
        uint256 mintPrice = rate + Math.mulDiv(CoreLib.lambda(c, rate), rho, 1e18);
        p = sBlock < sLive ? sBlock : sLive;
        if (mintPrice < p) p = mintPrice;
    }

    // The mint price OtcLib._quote weighs a forward fill against: the rate plus the funding rate times the vpAMM
    // price, the expansion's fiat per dollar, read as _quote reads it.
    function mintPriceOf(bytes32 ccy) external view returns (uint256) {
        DataTypes.Currency storage c = currencies[ccy];
        uint256 rate = c.rateSource.rate(ccy);
        return rate + Math.mulDiv(CoreLib.lambda(c, rate), CoreLib.rho(poolManager, c), 1e18);
    }

    // The live street price OtcLib._observe reads, the protocol rate plus the vpAMM price, fiat per dollar, WAD: the
    // exit mark a contraction takes FT back at.
    function liveStreetPriceOf(bytes32 ccy) external view returns (uint256) {
        DataTypes.Currency storage c = currencies[ccy];
        return CoreLib.pR(c) + CoreLib.rho(poolManager, c);
    }

    function reversePriceOf(bytes32 ccy) external view returns (uint256) {
        DataTypes.Currency storage c = currencies[ccy];
        uint256 sLive = CoreLib.pR(c) + CoreLib.rho(poolManager, c);
        uint256 sBlock = OtcLib.snapshotOf(ccy).sBlock;
        return sBlock > sLive ? sBlock : sLive;
    }

    // The forward fill's held level, OtcLib._fillForward's held line with _floorZF's body, which OtcLib keeps
    // private: the floor of the genesis parked fiat and one raw USDC unit's worth of fiat at the fill's price.
    function forwardHeldOf(bytes32 ccy) external view returns (uint256) {
        DataTypes.Currency storage c = currencies[ccy];
        GenesisMath.Genesis memory g =
            GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer);
        return Math.mulDiv(otcOf[ccy].floorZF, g.zF, 1e18) + forwardPriceOf(ccy) / 1e6;
    }

    function _otcStore() private pure returns (OtcStorageView storage $) {
        bytes32 location = OtcLib.OTC_STORAGE_LOCATION;
        assembly {
            $.slot := location
        }
    }
}
