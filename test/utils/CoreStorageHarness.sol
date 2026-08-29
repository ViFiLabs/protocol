// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Test-only door to the namespaced state: seeds every struct family
/// with offset-keyed sentinels so the suite can prove each published offset
/// against a raw `vm.load` at the expected slot.
contract CoreStorageHarness is ViFiCore {
    uint256 internal constant C = 0xCAFE00; // full-slot sentinel base (singleton + VFE)
    uint256 internal constant B = 0xBEEF00; // full-slot sentinel base (book + guarantor)
    uint256 internal constant A = 0xD00D00; // full-slot sentinel base (ayc)

    // USDC is a non-zero placeholder: this harness never books an external leg.
    constructor() ViFiCore(address(1), address(2)) {}

    function root() external pure returns (bytes32) {
        return CORE_STORAGE_ROOT;
    }

    function seedSingleton() external {
        DataTypes.CoreStorage storage s = _coreStorage();
        s.aU = Dollars.wrap(C + 0);
        s.tU = Dollars.wrap(C + 1);
        s.roles.owner = address(uint160(C + 4));
        s.roles.curator = address(uint160(C + 5));
        s.roles.allocator = address(uint160(C + 6));
        s.roles.guardian = address(uint160(C + 7));
    }

    function seedCurrencyId(bytes32 ccy) external {
        _coreStorage().currencyIds.push(ccy);
    }

    function seedVfe(bytes32 ccy) external {
        DataTypes.VFE storage v = _coreStorage().vfes[ccy];
        v.sU = Dollars.wrap(C + 0);
        v.sR = C + 1;
        v.sF = Fiat.wrap(C + 2);
        v.xR = C + 3;
        v.yF = Fiat.wrap(C + 4);
        v.wF = Fiat.wrap(C + 5);
        v.wTknF = Fiat.wrap(C + 6);
        v.zF = Fiat.wrap(C + 7);
        v.zR = C + 8;
        v.eU = Dollars.wrap(C + 9);
        v.qU = Dollars.wrap(C + 10);
        v.bU = Dollars.wrap(C + 11);
        v.hU = Dollars.wrap(C + 12);
        v.sL = C + 13;
        v.oR = C + 14;
        v.oRTimestamp = 0xE1;
        v.config.issuer = address(uint160(C + 17));
        v.config.iR = C + 18;
        v.config.oracleGate = address(uint160(C + 19));
        v.config.gateConfig.b = C + 20;
        v.config.gateConfig.m = C + 21;
        v.config.gateConfig.tauO = 0xAA;
        v.config.gateConfig.tauStale = 0xBB;
        v.config.fiatProxy = address(uint160(C + 23));
        v.config.gamma = C + 24;
        v.config.alphaShare = C + 25;
        v.status = DataTypes.Status.Terminated;
        v.lockedRate = C + 27;
        v.thetaBreachedAt = 0xE2;

        v.xSynF = Fiat.wrap(C + 29);
        v.params.rrMax = C + 30;
        v.params.fundingN = C + 31;
        v.params.deployEpochCap = C + 32;
        v.allocatorDefendedAmountInWindow = uint192(C + 33);
        v.allocatorDefendWindowStart = 0xE3;
    }

    function seedFiatProxy(bytes32 ccy, address proxy) external {
        _coreStorage().vfes[ccy].config.fiatProxy = proxy;
    }

    function seedBook(bytes32 ccy, bytes32 wrapper, address holder) external {
        DataTypes.WrapperBook storage w = _coreStorage().vfes[ccy].books[wrapper];
        w.xSynF = Fiat.wrap(B + 0);
        w.yRwaF = Fiat.wrap(B + 1);
        w.guarantor.sG = B + 2;
        w.guarantor.aB = B + 3;
        w.guarantor.gI[holder] = B + 4;
        w.guarantor.dI[holder] = B + 5;
        w.guarantor.pending[holder].push(DataTypes.PendingRelease({shares: B + 6, releasableAt: 0xCC}));
        w.cfg.aSS = B + 7;
        w.cfg.fSS = B + 8;
        w.cfg.tau = 0xDD;
        w.cfg.rwaScale = B + 9;
        w.pendingShares = B + 10;
    }

    function seedAdapter(address adapter) external {
        _coreStorage().adapters.push(adapter);
    }

    function seedAyc(address adapter) external {
        DataTypes.AYCPosition storage p = _coreStorage().ayc[adapter];
        p.balance = Dollars.wrap(A + 0);
        p.exposureCap = A + 1;
        p.haircut = A + 2;
        p.trustBand = A + 3;
        p.staleness = 0xEE;
        p.harvestCadence = 0xFF;
        p.lastMarkAt = 0xAA;
    }

    function seedSupplyTree(bytes32 ccy, uint256 wF, uint256 wTknF, uint256 xSynF, uint256 yF, uint256 zF) external {
        DataTypes.VFE storage v = _coreStorage().vfes[ccy];
        v.wF = Fiat.wrap(wF);
        v.wTknF = Fiat.wrap(wTknF);
        v.xSynF = Fiat.wrap(xSynF);
        v.yF = Fiat.wrap(yF);
        v.zF = Fiat.wrap(zF);
    }

    function mint6909(address to, bytes32 ccy, uint256 amount) external {
        _mint(to, uint256(ccy), amount);
    }
}
