// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {Airlock} from "src/libraries/Airlock.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Test-only door to the airlock: the signed mark and the P5-P8 edges.
/// @dev Seeding stands in for genesis and the deploy passage, the production
/// writers of a VFE's opening state; the calls are the library members
/// themselves.
contract AirlockHarness is ViFiCore {
    using Airlock for DataTypes.CoreStorage;

    constructor(address _governance, address _usdc) ViFiCore(_governance, _usdc) {}

    /// @dev The reading a previous mark left behind. `list` opens a position at
    /// zero, and a ladder test needs to start from a position already marked.
    function seedBooked(address adapter, uint256 balance) external {
        _coreStorage().ayc[adapter].balance = Dollars.wrap(balance);
    }

    /// @dev A VFE with depth in both layers, so a pull can be watched draining
    /// the parked books before it reaches the pool.
    function seedVfe(
        bytes32 ccy,
        uint256 sR,
        uint256 sF,
        uint256 xR,
        uint256 yF,
        uint256 zR,
        uint256 zF,
        uint256 wF,
        uint256 cU
    ) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sR = sR;
        vfe.sF = Fiat.wrap(sF);
        vfe.xR = xR;
        vfe.yF = Fiat.wrap(yF);
        vfe.zR = zR;
        vfe.zF = Fiat.wrap(zF);
        vfe.wF = Fiat.wrap(wF);
        // I9's only leaf today is the tokenized one, so the aggregate and the
        // 6909 table's total are the same number. Seeding one without the other
        // would be a state the mint/burn overrides cannot produce, and the
        // close would - correctly - refuse it.
        vfe.wTknF = Fiat.wrap(wF);
        vfe.sU = Dollars.wrap(sR + cU);
        vfe.eU = Dollars.wrap(sR + cU);
    }

    /// @dev The USD buckets the impairment ladder walks. `E_U` grows with them
    /// so I1 holds on entry, exactly as `seedVfe` keeps I2 and I3 whole.
    function seedBuckets(bytes32 ccy, uint256 hU, uint256 qU, uint256 bU) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.hU = Dollars.wrap(hU);
        vfe.qU = Dollars.wrap(qU);
        vfe.bU = Dollars.wrap(bU);
        vfe.eU = vfe.eU + Dollars.wrap(hU + qU + bU);
    }

    /// @dev The lifetime registry `mark` spreads over; `registerCurrency` (#36)
    /// is its production writer.
    function register(bytes32 ccy) external {
        _coreStorage().currencyIds.push(ccy);
    }

    function seedFloat(uint256 aU) external {
        _coreStorage().aU = Dollars.wrap(aU);
    }

    /// @dev Stands in for `registerCurrency` / `setCurrencyParams`, which are
    /// the production writers owned by #36/#39.
    function seedParams(bytes32 ccy, uint256 rrMax) external {
        _coreStorage().vfes[ccy].params.rrMax = rrMax;
    }

    function seedDeployCap(bytes32 ccy, uint256 deployEpochCap) external {
        _coreStorage().vfes[ccy].params.deployEpochCap = deployEpochCap;
    }

    function seedOracle(bytes32 ccy, uint256 oR, uint64 acceptedAt, uint64 tauStale) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.oR = oR;
        vfe.oRTimestamp = acceptedAt;
        vfe.config.gateConfig.tauStale = tauStale;
    }

    /// @dev Stands in for the role writers owned by #39.
    function seedRoles(address allocator, address curator) external {
        _coreStorage().roles.allocator = allocator;
        _coreStorage().roles.curator = curator;
    }

    function seedStatus(bytes32 ccy, DataTypes.Status status) external {
        _coreStorage().vfes[ccy].status = status;
    }

    /// @dev Raw proxy seam for Airlock unit vectors that construct a mid-life
    /// VFE directly instead of entering through production genesis.
    function seedProxy(bytes32 ccy, address proxy) external {
        _coreStorage().vfes[ccy].config.fiatProxy = proxy;
    }

    /// @dev Negative-control hook for touched-set tests. Production writers
    /// cannot create this mismatch; the test uses it only to detect whether an
    /// unrelated currency was included in a direct door's checkpoint.
    function seedEscrowAggregate(bytes32 ccy, uint256 eU) external {
        _coreStorage().vfes[ccy].eU = Dollars.wrap(eU);
    }

    function move(DataTypes.Passage passage, bytes32 ccy, uint256 amount) external returns (uint256) {
        return _coreStorage().reallocate(passage, ccy, amount);
    }

    function pull(bytes32 ccy, uint256 r) external returns (uint256) {
        return _coreStorage().depthToHub(ccy, r);
    }

    /// @dev What the gauge says a pull could raise, without pulling. Lets a
    /// suite separate "the capacity was quoted" from "the pull executed".
    function raisableOf(bytes32 ccy) external view returns (uint256) {
        return Airlock._raisable(_coreStorage().vfes[ccy]);
    }

    function doVent(bytes32 ccy) external returns (uint256) {
        return _coreStorage().vent(ccy);
    }

    /// @dev The library member itself, with custody supplied rather than read
    /// off a token, so a suite can hold `value(AUM)` still while it moves an
    /// adapter - and vice versa.
    function doMark(address adapter, uint256 custodyNative) external returns (int256) {
        return _coreStorage().mark(adapter, custodyNative, 1e12);
    }

    /// @dev The direct door reached from inside an open session, which spec 5.1
    /// forbids: `selfLock` and `unlock` are mutually exclusive by construction,
    /// and there is no production caller that could try this.
    function markWhileUnlocked(address adapter) external {
        _unlock();
        this.mark(adapter);
    }

    function ventWhileUnlocked(bytes32 ccy) external {
        _unlock();
        this.vent(ccy);
    }

    function bookedOf(address adapter) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().ayc[adapter].balance);
    }

    /// @dev The close-assert's I1-I5, callable on a resting state: a fuzz can
    /// prove a seed legal before acting on it, and prove the rest state legal
    /// after a mark that succeeded.
    function checkVfe(bytes32 ccy) external view {
        Valuations.check(_coreStorage(), ccy);
    }

    function floatOf() external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().aU);
    }

    function defendState(bytes32 ccy) external view returns (uint192 spent, uint64 windowStart) {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        return (vfe.allocatorDefendedAmountInWindow, vfe.allocatorDefendWindowStart);
    }

    /// @dev The `Delta C_U` the gate prices a move at, not the amount.
    function headroomAddedBy(bytes32 ccy, DataTypes.Passage p, uint256 amount) external view returns (uint256) {
        return Airlock.headroomAdded(_coreStorage().vfes[ccy], p, amount);
    }

    function defendWindowLength() external pure returns (uint64) {
        return Airlock.ALLOCATOR_DEFEND_WINDOW_LENGTH;
    }

    /// @dev The two buckets `row` leaves out; together they cover the ladder.
    function bucketsOf(bytes32 ccy) external view returns (uint256 qU, uint256 bU) {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        return (Dollars.unwrap(vfe.qU), Dollars.unwrap(vfe.bU));
    }

    /// @dev The row's terms, flat: `VFE` nests a mapping so it cannot cross an
    /// external boundary.
    function row(bytes32 ccy)
        external
        view
        returns (
            uint256 sU,
            uint256 sR,
            uint256 sF,
            uint256 xR,
            uint256 yF,
            uint256 zR,
            uint256 zF,
            uint256 hU,
            uint256 eU
        )
    {
        DataTypes.VFE storage v = _coreStorage().vfes[ccy];
        return (
            Dollars.unwrap(v.sU),
            v.sR,
            Fiat.unwrap(v.sF),
            v.xR,
            Fiat.unwrap(v.yF),
            v.zR,
            Fiat.unwrap(v.zF),
            Dollars.unwrap(v.hU),
            Dollars.unwrap(v.eU)
        );
    }
}
