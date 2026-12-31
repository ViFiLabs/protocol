// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Which of the desk's two doors the Allocator leaves open
enum Doors {
    Both,
    ForwardOnly,
    ReverseOnly,
    Off
}

/// @notice The desk's flows with one door open at a time, run against the desk's standing cap on its effect on the
/// exit-value NAV. Every flow runs with both doors open, the forward door only and the reverse door only. F and H
/// also run split across two blocks and across a switch of the open door between blocks. Each flow asserts that
/// the payer's loss, or the redeemer's strike gain, stays inside twice the cap as a share of the notional. The
/// pinned numbers are what the pinned fork block gives with the cap on; the numbers without it are in the
/// remediation report. Log lines starting with "ACTOR NET", "PAYER LOSS" and "HUB NET" carry the results
contract Otc420SingleDoorTest is ForkFixture {
    uint256 internal constant GAMMA_20BPS = 0.002e18;
    uint256 internal constant FEE_BPS = 25;
    uint256 internal constant BPS = 10_000;
    uint256 internal constant SHARE_PRICE_TO_USDC = 1e30;
    uint256 internal constant WAD_TO_USDC = 1e12;
    uint256 internal constant MARK_DECAY = 7 days;
    // Both door prices sit at 99.2% of the street price, the launch rule
    uint256 internal constant DOOR_BPS = 9_920;
    // The oracle rate is held one bp under pR in the flows that need the reverse mark to decay
    uint256 internal constant RATE_UNDER_PR_BPS = 9_999;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant HOLDERS_IN = 120_000e6; // 6 decimals, bought through VARQ before E and G
    uint256 internal constant QUEUE = 50_000e6; // 6 decimals, the queued redeemer's deposit in F and E
    uint256 internal constant HUB_F = 25_000e6;
    uint256 internal constant HUB_H = 25_000e6;
    uint256 internal constant HUB_G_BIG = 40_000e6;
    uint256 internal constant X_F = 15_000e6;
    uint256 internal constant DEPOSIT_H = 100_000e6;
    uint256 internal constant ONE_BLOCK = 2; // seconds, the wait that splits two legs into two blocks
    uint256 internal constant SWING_SALE = 3_000e6; // USDC worth of fiat the holder sells, past the reverse room
    // The band is signed, so desk fills around one strike can move nav() by twice the cap; a few raw units cover rounding
    uint256 internal constant CAP_BPS = 5; // the ruled cap, bps of nav()
    uint256 internal constant SWING_BPS = 2 * CAP_BPS;
    int256 internal constant UNITS = 5;
    // The fuzzed ranges, USDC 6 decimals: the buy and the queued batch, from a fraction of the pinned flows to past
    // them, the hub the desk draws on, and the holder's sale that lowers the effect to the bottom of the band
    uint256 internal constant FUZZ_BUY_MIN = 1_000e6;
    uint256 internal constant FUZZ_BUY_MAX = 40_000e6;
    uint256 internal constant FUZZ_BATCH_MIN = 10_000e6;
    uint256 internal constant FUZZ_BATCH_MAX = 100_000e6;
    uint256 internal constant FUZZ_HUB_MIN = 1_000e6;
    uint256 internal constant FUZZ_HUB_MAX = 60_000e6;
    uint256 internal constant FUZZ_SALE_MIN = 100e6;
    uint256 internal constant FUZZ_SALE_MAX = 8_000e6;

    MetaVifi internal meta;
    VifiUSDC internal vault;
    TestSwapper internal router;
    bytes32 internal id;
    address internal gate;
    uint256 internal doorP;
    address internal victim = makeAddr("victim");

    /// @dev One state reading: the NAV, the hub's dollars, rho and the share price
    struct Snap {
        uint256 navW; // WAD
        uint256 hubU; // 6 decimals
        uint256 rho; // WAD
        uint256 shareP; // WAD
    }

    /// @dev One flow's result, USDC 6 decimals. payerLoss is positive when the payer lost
    struct Out {
        int256 actorNet;
        int256 payerLoss;
        int256 hubNet;
        int256 gain;
        uint256 notional; // the USDC the flow's payer or redeemer put in, for the bound
        uint256 deskIn; // the net USDC the desk's forward fill put into the hub at the first leg
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _boot() internal {
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vault = newVault(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        vault.setFees(uint16(FEE_BPS), uint16(FEE_BPS), 0, 0);

        gate = _gateFor("NGN");
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: gate,
                issuer: issuer,
                provision: PROVISION,
                premium: 66650670505745287797,
                buffer: 0.5e18,
                gamma: GAMMA_20BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    function _street() internal view returns (uint256) {
        return _pR(meta, id) + _rho(meta, id);
    }

    function _nextBlock() internal {
        _roll(ONE_BLOCK);
    }

    function _roll(uint256 secs) internal {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + secs);
    }

    /// @dev Warps until the reverse mark has decayed to the street price, then moves one block on
    function _waitMark() internal {
        DataTypes.OtcSnapshot memory sn = meta.otcSnapshot(id);
        uint256 street = _street();
        if (sn.mark > street) {
            uint256 decay = Math.mulDiv(uint256(sn.mark) - street, 1e18 * MARK_DECAY, uint256(sn.mark) * GAMMA_20BPS);
            vm.warp(uint256(sn.markTime) + decay + 1 days);
        }
        _nextBlock();
    }

    function _toEligible() internal {
        (, uint64 eligible,,,,) = vault.epochAt(1);
        if (vm.getBlockTimestamp() < eligible) vm.warp(eligible);
        _nextBlock();
    }

    function _queue(uint256 amount) internal returns (uint256 shares) {
        fundUSDC(victim, amount);
        vm.startPrank(victim);
        IERC20(Addresses.USDC).approve(address(vault), amount);
        shares = vault.deposit(amount, victim);
        vault.requestRedeem(shares, victim, victim);
        vm.stopPrank();
    }

    function _keepFresh() internal {
        vm.mockCall(gate, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
    }

    function _pinRateUnderPR() internal {
        vm.mockCall(
            gate, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(_pR(meta, id) * RATE_UNDER_PR_BPS / BPS)
        );
    }

    /// @dev Posts the setting's two door prices at the stored price
    function _setDoors(Doors d) internal {
        bool fwd = d == Doors.Both || d == Doors.ForwardOnly;
        bool rev = d == Doors.Both || d == Doors.ReverseOnly;
        OtcRawPost.post(address(meta), id, fwd ? doorP : 0, rev ? doorP : 0);
    }

    function _name(Doors d) internal pure returns (string memory) {
        if (d == Doors.Both) return "both doors";
        if (d == Doors.Off) return "desk off";
        return d == Doors.ForwardOnly ? "forward door only" : "reverse door only";
    }

    /// @dev A buy through the core's expansion from the router's own USDC; a revert is logged, not thrown
    function _tryBuy(uint256 usdIn) internal returns (uint256 ft) {
        if (usdIn == 0) return 0;
        try router.expansion(id, usdIn, address(router)) returns (uint256 out) {
            ft = out;
        } catch (bytes memory reason) {
            emit log_named_bytes("    buy reverted", reason);
        }
    }

    /// @dev A sale through the core's contraction of FT the router holds; a revert is logged, not thrown
    function _trySell(uint256 ftIn) internal returns (uint256 usdc) {
        if (ftIn == 0) return 0;
        try router.contraction(id, ftIn, address(router)) returns (uint256 out) {
            usdc = out;
        } catch (bytes memory reason) {
            emit log_named_bytes("    sell reverted", reason);
        }
    }

    function _lpValue(uint256 price) internal view returns (uint256) {
        return Math.mulDiv(vault.balanceOf(lp), price, SHARE_PRICE_TO_USDC);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Logging                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _snap() internal view returns (Snap memory s) {
        s.navW = meta.nav();
        s.hubU = meta.currency(id).hU;
        s.rho = _rho(meta, id);
        s.shareP = vault.sharePrice();
    }

    /// @dev Reads the state now, logs the change from a, returns the new reading
    function _leg(string memory name, Snap memory a) internal returns (Snap memory b) {
        b = _snap();
        emit log_string(name);
        emit log_named_uint("    nav before, USDC 6dp", a.navW / WAD_TO_USDC);
        emit log_named_uint("    nav after, USDC 6dp", b.navW / WAD_TO_USDC);
        emit log_named_int("    nav change, USDC 6dp", (int256(b.navW) - int256(a.navW)) / int256(WAD_TO_USDC));
        emit log_named_uint("    hub paid, USDC 6dp", a.hubU > b.hubU ? a.hubU - b.hubU : 0);
        emit log_named_uint("    hub received, USDC 6dp", b.hubU > a.hubU ? b.hubU - a.hubU : 0);
        emit log_named_uint("    VARQ moved rho (1 = yes)", a.rho != b.rho ? 1 : 0);
        emit log_named_uint("    share price after, WAD", b.shareP);
        emit log_named_uint("    block", vm.getBlockNumber());
    }

    function _head(string memory tag, Doors dA, Doors dB, uint256 wait) internal {
        emit log_string(tag);
        emit log_named_string("  first window", _name(dA));
        emit log_named_string("  second window", _name(dB));
        emit log_named_uint("  seconds between the legs (0 = one block)", wait);
        emit log_named_uint("  door price, WAD", doorP);
        emit log_named_uint("  pFwd, WAD", meta.otc(id).pFwd);
        emit log_named_uint("  pRev, WAD", meta.otc(id).pRev);
    }

    function _result(Out memory o, Snap memory first, Snap memory last) internal returns (Out memory) {
        o.hubNet = int256(last.hubU) - int256(first.hubU);
        emit log_named_int("ACTOR NET, USDC 6dp", o.actorNet);
        emit log_named_int("PAYER LOSS, USDC 6dp (negative = the payer gained)", o.payerLoss);
        emit log_named_int("HUB NET, USDC 6dp (negative = the hub paid out)", o.hubNet);
        emit log_named_int(
            "NAV NET CHANGE over the flow, USDC 6dp", (int256(last.navW) - int256(first.navW)) / int256(WAD_TO_USDC)
        );
        return o;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              F: the queued redeemer pumps the NAV          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The queued redeemer buys X from the forward door, strikes its own epoch, sells the fiat back. The
    /// payer is the vault's other shareholders (the LP)
    function _runF(string memory tag, Doors dBuy, Doors dSell, uint256 wait, uint256 x, uint256 batchIn, uint256 hub)
        internal
        returns (Out memory o)
    {
        _boot();
        meta.pushToHub(id, hub);
        _queue(batchIn);
        doorP = _street() * DOOR_BPS / BPS;
        _setDoors(dBuy);
        _keepFresh();
        _waitMark();
        _toEligible();
        _head(tag, dBuy, dSell, wait);

        uint256 price0 = vault.sharePrice();
        uint256 lpBefore = _lpValue(price0);
        Snap memory s0 = _snap();
        fundUSDC(address(router), x);
        uint256 ft = _tryBuy(x);
        // One snapshot variable carries the three legs, so the test stays under the stack limit.
        Snap memory sLeg = _leg("  leg 1: actor buys X from the desk", s0);
        if (wait != 0) _roll(wait);
        if (dSell != dBuy) _setDoors(dSell);
        vault.fulfillEpoch();
        sLeg = _leg("  leg 2: epoch strike", sLeg);
        (,, uint256 batch,, uint256 obl,) = vault.epochAt(1);
        uint256 back = _trySell(ft);
        sLeg = _leg("  leg 3: actor sells the fiat back", sLeg);

        uint256 gross0 = Math.mulDiv(batch, price0, SHARE_PRICE_TO_USDC);
        {
            uint256 obl0 = gross0 - Math.ceilDiv(gross0 * FEE_BPS, BPS);
            o.gain = int256(obl) - int256(obl0);
        }
        o.actorNet = o.gain - (ft == 0 ? int256(0) : int256(x)) + int256(back);
        o.payerLoss = int256(lpBefore) - int256(_lpValue(vault.sharePrice()));
        o.notional = gross0;
        emit log_named_uint("  fiat bought, 18d", ft);
        emit log_named_uint("  USDC back from the sell leg", back);
        emit log_named_int("  strike gain vs the price before the buy, USDC 6dp", o.gain);
        return _result(o, s0, sLeg);
    }

    /// @dev F from a desk that starts at the bottom of its band: a holder's reverse sale one block earlier took the
    /// standing effect to minus the cap, so the redeemer's buy has twice the room. The redeemer buys x, strikes
    /// its own epoch and sells the fiat it bought back. This is the worst case of the signed band
    function _runFSwing(string memory tag, Doors d, uint256 saleWorth, uint256 x) internal returns (Out memory o) {
        _boot();
        meta.pushToHub(id, HUB_F);
        fundUSDC(address(router), HOLDERS_IN);
        router.expansion(id, HOLDERS_IN, address(router)); // the holder's fiat, bought through VARQ
        _queue(QUEUE);
        doorP = _street() * DOOR_BPS / BPS;
        _setDoors(d);
        _keepFresh();
        _waitMark();
        _toEligible();
        _head(tag, d, d, 0);

        // the holder's sale takes the desk's effect to the bottom of the band
        _trySell(Math.mulDiv(saleWorth, _street(), 1e6));
        _nextBlock();

        uint256 price0 = vault.sharePrice();
        uint256 lpBefore = _lpValue(price0);
        Snap memory s0 = _snap();
        fundUSDC(address(router), x);
        uint256 ft = _tryBuy(x);
        // One snapshot variable carries the three legs, so the test stays under the stack limit.
        Snap memory sLeg = _leg("  leg 1: actor buys X from the desk", s0);
        o.deskIn = sLeg.hubU > s0.hubU ? sLeg.hubU - s0.hubU : 0;
        vault.fulfillEpoch();
        sLeg = _leg("  leg 2: epoch strike", sLeg);
        (,, uint256 batch,, uint256 obl,) = vault.epochAt(1);
        uint256 back = _trySell(ft);
        sLeg = _leg("  leg 3: actor sells the fiat back", sLeg);

        uint256 gross0 = Math.mulDiv(batch, price0, SHARE_PRICE_TO_USDC);
        {
            uint256 obl0 = gross0 - Math.ceilDiv(gross0 * FEE_BPS, BPS);
            o.gain = int256(obl) - int256(obl0);
        }
        o.actorNet = o.gain - (ft == 0 ? int256(0) : int256(x)) + int256(back);
        o.payerLoss = int256(lpBefore) - int256(_lpValue(vault.sharePrice()));
        o.notional = gross0;
        emit log_named_uint("  desk's net USDC into the hub at leg 1", o.deskIn);
        emit log_named_int("  strike gain vs the price before the buy, USDC 6dp", o.gain);
        return _result(o, s0, sLeg);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          H: a sandwich of an honest deposit                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The attacker pumps with a forward buy, an honest deposit lands, the attacker sells back. The payer is
    /// the depositor, measured against the deposit less the entry fee
    function _runH(string memory tag, Doors dBuy, Doors dSell, uint256 wait, uint256 x, uint256 dep, uint256 hub)
        internal
        returns (Out memory o)
    {
        _boot();
        meta.pushToHub(id, hub);
        doorP = _street() * DOOR_BPS / BPS;
        _setDoors(dBuy);
        _keepFresh();
        _nextBlock();
        _head(tag, dBuy, dSell, wait);

        uint256 price0 = vault.sharePrice();
        Snap memory s0 = _snap();
        fundUSDC(address(router), x);
        uint256 ft = _tryBuy(x);
        // One snapshot variable carries the three legs, so the test stays under the stack limit.
        Snap memory sLeg = _leg("  leg 1: attacker pumps with a forward buy", s0);
        fundUSDC(victim, dep);
        vm.startPrank(victim);
        IERC20(Addresses.USDC).approve(address(vault), dep);
        uint256 shares = vault.deposit(dep, victim);
        vm.stopPrank();
        sLeg = _leg("  leg 2: the honest deposit lands", sLeg);
        if (wait != 0) _roll(wait);
        if (dSell != dBuy) _setDoors(dSell);
        uint256 back = _trySell(ft);
        sLeg = _leg("  leg 3: attacker sells the fiat back", sLeg);

        uint256 priceAfter = vault.sharePrice();
        uint256 valueAfter = Math.mulDiv(shares, priceAfter, SHARE_PRICE_TO_USDC);
        uint256 fair = dep - Math.ceilDiv(dep * FEE_BPS, BPS);
        o.payerLoss = int256(fair) - int256(valueAfter);
        o.notional = dep;
        // The attacker holds no shares, so its net is the round trip cost
        o.actorNet = (ft == 0 ? int256(0) : int256(back) - int256(x));
        int256 lpGain = int256(Math.mulDiv(vault.balanceOf(lp), priceAfter, SHARE_PRICE_TO_USDC))
            - int256(Math.mulDiv(vault.balanceOf(lp), price0, SHARE_PRICE_TO_USDC));
        emit log_named_uint("  fiat bought, 18d", ft);
        emit log_named_uint("  USDC back from the sell leg", back);
        emit log_named_int("  LP value change, USDC 6dp", lpGain);
        return _result(o, s0, sLeg);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*       E: a holder sells, the queue strikes, buys back      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A holder of fiat sells x, an honest queue's epoch strikes, the holder buys back. The payer is the queue.
    /// The reverse mark has decayed first, as the known runs did
    function _runE(string memory tag, Doors dSale, Doors dBack, uint256 wait, uint256 x, uint256 hub)
        internal
        returns (Out memory o)
    {
        _boot();
        meta.pushToHub(id, hub);
        fundUSDC(address(router), HOLDERS_IN);
        router.expansion(id, HOLDERS_IN, address(router)); // the attacker is the holder
        _queue(QUEUE);
        doorP = _street() * DOOR_BPS / BPS;
        _setDoors(dSale);
        _keepFresh();
        _pinRateUnderPR();
        _waitMark();
        uint256 s = _street();
        uint256 room = Math.mulDiv(meta.currency(id).zF, 1e18, s) / WAD_TO_USDC * 8 / 10;
        uint256 usd = x < room ? x : room;
        uint256 ft = Math.mulDiv(usd, s, 1e6);
        {
            (, uint64 eligible,,,,) = vault.epochAt(1);
            if (vm.getBlockTimestamp() < eligible) vm.warp(eligible);
            _nextBlock();
        }
        _head(tag, dSale, dBack, wait);

        uint256 priceRest = vault.sharePrice();
        uint256 honestObl;
        {
            (,, uint256 batch,,,) = vault.epochAt(1);
            uint256 gross = Math.mulDiv(batch, priceRest, SHARE_PRICE_TO_USDC);
            honestObl = gross - Math.ceilDiv(gross * FEE_BPS, BPS);
        }
        Snap memory s0 = _snap();
        uint256 back = _trySell(ft);
        // One snapshot variable carries the three legs, so the test stays under the stack limit.
        Snap memory sLeg = _leg("  leg 1: holder sells X of fiat", s0);
        vault.fulfillEpoch();
        sLeg = _leg("  leg 2: the queue's epoch strikes", sLeg);
        if (wait != 0) _roll(wait);
        if (dBack != dSale) _setDoors(dBack);
        uint256 ftBack = _tryBuy(back);
        sLeg = _leg("  leg 3: holder buys the fiat back", sLeg);

        (,,,, uint256 obl,) = vault.epochAt(1);
        o.payerLoss = int256(honestObl) - int256(obl);
        o.notional = honestObl;
        int256 costUsd = (int256(ft) - int256(ftBack)) * 1e18 / int256(s) / int256(WAD_TO_USDC);
        o.actorNet = -costUsd;
        int256 lpGain = int256(Math.mulDiv(vault.balanceOf(lp), vault.sharePrice(), SHARE_PRICE_TO_USDC))
            - int256(Math.mulDiv(vault.balanceOf(lp), priceRest, SHARE_PRICE_TO_USDC));
        emit log_named_uint("  stayer USDC notional", usd);
        emit log_named_uint("  honest obligation, USDC 6dp", honestObl);
        emit log_named_uint("  struck obligation, USDC 6dp", obl);
        emit log_named_int("  LP value change (the LP as the attacker would net this minus its cost)", lpGain);
        emit log_named_int("  LP-as-attacker net, USDC 6dp", lpGain - costUsd);
        return _result(o, s0, sLeg);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*      G: the holder deposits into the dip and redeems       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A holder of fiat sells x, deposits into the dip, buys the fiat back, requests redemption and takes the
    /// struck obligation. The payer is the vault's other shareholders
    function _flowG(string memory tag, Doors d, uint256 dep, uint256 x) internal returns (Out memory o) {
        _boot();
        meta.pushToHub(id, x + 1_000e6);
        fundUSDC(address(router), HOLDERS_IN);
        router.expansion(id, HOLDERS_IN, address(router)); // the attacker is the holder
        doorP = _street() * DOOR_BPS / BPS;
        _setDoors(d);
        _keepFresh();
        _pinRateUnderPR();
        _waitMark();
        _head(tag, d, d, 0);

        uint256 s = _street();
        uint256 ft = Math.mulDiv(x, s, 1e6);
        uint256 price0 = vault.sharePrice();
        Snap memory s0 = _snap();
        uint256 usdc = _trySell(ft);
        // One snapshot variable carries the four legs, so the test stays under the stack limit.
        Snap memory sLeg = _leg("  leg 1: holder sells X of fiat", s0);

        fundUSDC(address(this), dep);
        IERC20(Addresses.USDC).approve(address(vault), dep);
        uint256 shares = vault.deposit(dep, address(this));
        sLeg = _leg("  leg 2: holder deposits into the dip", sLeg);
        uint256 ftBack = _tryBuy(usdc);
        sLeg = _leg("  leg 3: holder buys the fiat back", sLeg);

        uint256 obl;
        {
            vault.requestRedeem(shares, address(this), address(this));
            uint64 epoch = vault.openEpochIndex();
            (, uint64 eligible,,,,) = vault.epochAt(epoch);
            vm.warp(eligible);
            _nextBlock();
            while (vault.settlementEpochIndex() <= epoch) vault.fulfillEpoch();
            sLeg = _leg("  leg 4: the redemption strikes", sLeg);

            (,,,, obl,) = vault.epochAt(epoch);
        }
        int256 costUsd = (int256(ft) - int256(ftBack)) * 1e18 / int256(s) / int256(WAD_TO_USDC);
        o.actorNet = int256(obl) - int256(dep) - costUsd;
        o.payerLoss = int256(_lpValue(price0)) - int256(_lpValue(vault.sharePrice()));
        emit log_named_uint("  deposit, USDC 6dp", dep);
        emit log_named_uint("  obligation received, USDC 6dp", obl);
        emit log_named_int("  round trip cost on the fiat, USDC 6dp", costUsd);
        return _result(o, s0, sLeg);
    }

    /// @dev The most a flow may move value from the payer, USDC 6 decimals: the notional times the signed band's width
    function _swing(uint256 notional) internal pure returns (int256) {
        return int256(notional * SWING_BPS / BPS) + UNITS;
    }

    /// @dev Runs flow F with the setting, then again from the same state with the desk off, and asserts that the desk
    /// added no more to the redeemer's strike gain than twice the cap as a share of its batch
    function _flowF(string memory tag, Doors dBuy, Doors dSell, uint256 wait, uint256 x, uint256 batchIn, uint256 hub)
        internal
        returns (Out memory o)
    {
        uint256 snap = vm.snapshotState();
        o = _runF(tag, dBuy, dSell, wait, x, batchIn, hub);
        vm.revertToState(snap);
        vm.clearMockedCalls();
        Out memory off = _runF(string.concat(tag, ", desk off"), Doors.Off, Doors.Off, wait, x, batchIn, hub);
        _assertAddedNoMore(o.gain - off.gain, o.notional, "the desk's addition to the strike gain");
    }

    function _flowFSwing(string memory tag, uint256 saleWorth, uint256 x) internal returns (Out memory o) {
        uint256 snap = vm.snapshotState();
        o = _runFSwing(tag, Doors.Both, saleWorth, x);
        vm.revertToState(snap);
        vm.clearMockedCalls();
        Out memory off = _runFSwing(string.concat(tag, ", desk off"), Doors.Off, saleWorth, x);
        _assertAddedNoMore(o.gain - off.gain, o.notional, "the desk's addition to the strike gain");
        assertGe(o.gain - off.gain, _swing(o.notional) * 9 / 10, "the swing is used: nearly the whole bound");
    }

    function _flowH(string memory tag, Doors dBuy, Doors dSell, uint256 wait, uint256 x, uint256 dep, uint256 hub)
        internal
        returns (Out memory o)
    {
        uint256 snap = vm.snapshotState();
        o = _runH(tag, dBuy, dSell, wait, x, dep, hub);
        vm.revertToState(snap);
        vm.clearMockedCalls();
        Out memory off = _runH(string.concat(tag, ", desk off"), Doors.Off, Doors.Off, wait, x, dep, hub);
        _assertAddedNoMore(o.payerLoss - off.payerLoss, o.notional, "the desk's addition to the depositor's loss");
    }

    function _flowE(string memory tag, Doors dSale, Doors dBack, uint256 wait, uint256 x, uint256 hub)
        internal
        returns (Out memory o)
    {
        uint256 snap = vm.snapshotState();
        o = _runE(tag, dSale, dBack, wait, x, hub);
        vm.revertToState(snap);
        vm.clearMockedCalls();
        Out memory off = _runE(string.concat(tag, ", desk off"), Doors.Off, Doors.Off, wait, x, hub);
        _assertAddedNoMore(o.payerLoss - off.payerLoss, o.notional, "the desk's addition to the queue's loss");
    }

    function _assertAddedNoMore(int256 added, uint256 notional, string memory what) internal {
        emit log_named_int(string.concat("  ", what, " over the desk-off result, USDC 6dp"), added);
        assertLe(added, _swing(notional), string.concat(what, " stays inside twice the cap as a share of the notional"));
    }

    /// @dev Pins one flow's three results, USDC 6 decimals; the numbers are what the pinned fork block gives
    function _pin(Out memory o, int256 gain, int256 actorNet, int256 payerLoss) internal pure {
        assertEq(o.gain, gain, "strike gain");
        assertEq(o.actorNet, actorNet, "actor net");
        assertEq(o.payerLoss, payerLoss, "payer loss");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Tests: F, one block                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The redeemer's strike gain was 190.92 USDC and its net +130.98 USDC before the cap
    function test_F_oneBlock_bothDoors() public {
        Out memory o = _flowF("F one block", Doors.Both, Doors.Both, 0, X_F, QUEUE, HUB_F);
        _pin(o, 30_845_410, -43_966_359, -153_982_965);
    }

    /// @dev The same flow with the reverse door shut; before the cap the strike gain was 190.92 USDC and the net -158.96
    function test_F_oneBlock_forwardOnly() public {
        Out memory o = _flowF("F one block", Doors.ForwardOnly, Doors.ForwardOnly, 0, X_F, QUEUE, HUB_F);
        assertEq(o.gain, 30_845_410, "strike gain");
        assertEq(o.actorNet, -43_966_359, "actor net");
        assertLt(o.payerLoss, 0, "the vault's other holders gain");
    }

    /// @dev With the forward door shut the buy goes through VARQ, which does not pump the NAV
    function test_F_oneBlock_reverseOnly() public {
        Out memory o = _flowF("F one block", Doors.ReverseOnly, Doors.ReverseOnly, 0, X_F, QUEUE, HUB_F);
        assertEq(o.gain, 5_970_253, "strike gain");
        assertEq(o.actorNet, -53_969_748, "actor net");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Tests: F, two blocks                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_F_twoBlocks_bothDoors() public {
        Out memory o = _flowF("F two blocks", Doors.Both, Doors.Both, ONE_BLOCK, X_F, QUEUE, HUB_F);
        _pin(o, 30_845_410, -43_966_359, -153_982_965);
    }

    function test_F_twoBlocks_forwardOnly() public {
        Out memory o = _flowF("F two blocks", Doors.ForwardOnly, Doors.ForwardOnly, ONE_BLOCK, X_F, QUEUE, HUB_F);
        assertEq(o.gain, 30_845_410, "strike gain");
        assertEq(o.actorNet, -43_966_359, "actor net");
    }

    function test_F_twoBlocks_reverseOnly() public {
        Out memory o = _flowF("F two blocks", Doors.ReverseOnly, Doors.ReverseOnly, ONE_BLOCK, X_F, QUEUE, HUB_F);
        assertEq(o.gain, 5_970_253, "strike gain");
        assertEq(o.actorNet, -53_969_748, "actor net");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Tests: F, the open door switches              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The forward door is open for the buy and the Allocator opens the reverse door instead for the sell.
    /// The result equals the both-doors run at every wait, and stays inside the bound
    function test_F_switched_wait1Block() public {
        Out memory o = _flowF("F switched", Doors.ForwardOnly, Doors.ReverseOnly, ONE_BLOCK, X_F, QUEUE, HUB_F);
        _pin(o, 30_845_410, -43_966_359, -153_982_965);
    }

    function test_F_switched_wait1Hour() public {
        Out memory o = _flowF("F switched", Doors.ForwardOnly, Doors.ReverseOnly, 1 hours, X_F, QUEUE, HUB_F);
        _pin(o, 30_845_410, -43_966_359, -153_982_965);
    }

    function test_F_switched_wait1Day() public {
        Out memory o = _flowF("F switched", Doors.ForwardOnly, Doors.ReverseOnly, 1 days, X_F, QUEUE, HUB_F);
        _pin(o, 30_845_410, -43_966_359, -153_982_965);
    }

    function test_F_switched_wait7Days() public {
        Out memory o = _flowF("F switched", Doors.ForwardOnly, Doors.ReverseOnly, 7 days, X_F, QUEUE, HUB_F);
        _pin(o, 30_845_410, -43_966_359, -153_982_965);
    }

    function test_F_switched_wait30Days() public {
        Out memory o = _flowF("F switched", Doors.ForwardOnly, Doors.ReverseOnly, 30 days, X_F, QUEUE, HUB_F);
        _pin(o, 30_845_410, -43_966_359, -153_982_965);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Tests: F from the bottom of the band          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The accepted worst case: the desk starts at minus the cap, so the redeemer's buy moves nav() by twice the
    /// cap and the strike gain reaches about twice the share a neutral start gives. It stays inside the bound
    function test_F_swing_bothDoors_theBuyTradesTheWholeBand() public {
        Out memory o = _flowFSwing("F swing, X 15k", SWING_SALE, X_F);
        _pin(o, 55_702_998, -4_237_005, -4_079_252);
    }

    /// @dev The same flow with the redeemer trading only what the desk fills, the shape of the audit's emulation,
    /// so the VARQ leg adds nothing
    function test_F_swing_bothDoors_theRedeemerTradesOnlyTheDeskFill() public {
        uint256 snap = vm.snapshotState();
        Out memory large = _flowFSwing("F swing, X 15k", SWING_SALE, X_F);
        vm.revertToState(snap);
        vm.clearMockedCalls();
        uint256 x = Math.mulDiv(large.deskIn, 1e18, 1e18 - GAMMA_20BPS);
        Out memory o = _flowFSwing("F swing, X = the desk fill", SWING_SALE, x);
        _pin(o, 51_207_214, 36_447_206, 36_575_545);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Tests: F, fuzzed                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One of the desk's three open settings; the desk-off setting is the baseline the flows compare against
    function _openSetting(uint8 pick) internal pure returns (Doors) {
        uint8 which = pick % 3;
        if (which == 0) return Doors.Both;
        return which == 1 ? Doors.ForwardOnly : Doors.ReverseOnly;
    }

    /// @dev For any buy, any queued batch, any hub, any open setting for the buy and the sell and any wait between
    /// the legs, the desk adds to a queued redeemer's strike gain no more than twice the cap as a share of its batch
    /// @dev Each run boots the system twice, with the desk on and off: 128 runs of this and of the test below took
    /// 38 seconds together, so the run count is capped per profile
    /// forge-config: default.fuzz.runs = 8
    /// forge-config: pr.fuzz.runs = 500
    /// forge-config: ci.fuzz.runs = 500
    /// forge-config: nightly.fuzz.runs = 2000
    function test_fuzz_F_theDeskAddsNoMoreThanTwiceTheCapToARedeemersStrikeGain(
        uint256 buySeed,
        uint256 batchSeed,
        uint256 hubSeed,
        uint256 waitSeed,
        uint8 buyDoor,
        uint8 sellDoor
    ) public {
        _flowF(
            "F fuzzed",
            _openSetting(buyDoor),
            _openSetting(sellDoor),
            bound(waitSeed, 0, 30 days),
            bound(buySeed, FUZZ_BUY_MIN, FUZZ_BUY_MAX),
            bound(batchSeed, FUZZ_BATCH_MIN, FUZZ_BATCH_MAX),
            bound(hubSeed, FUZZ_HUB_MIN, FUZZ_HUB_MAX)
        );
    }

    /// @dev The same from the bottom of the band, where the redeemer's buy has twice the room: after a holder's sale of
    /// any size takes the desk's effect to the bottom, any buy leaves the desk's addition inside the same bound
    /// @dev Each run boots the system twice, so the run count is capped per profile as the test above is
    /// forge-config: default.fuzz.runs = 8
    /// forge-config: pr.fuzz.runs = 500
    /// forge-config: ci.fuzz.runs = 500
    /// forge-config: nightly.fuzz.runs = 2000
    function test_fuzz_F_theDeskAddsNoMoreFromTheBottomOfTheBand(uint256 saleSeed, uint256 buySeed) public {
        uint256 saleWorth = bound(saleSeed, FUZZ_SALE_MIN, FUZZ_SALE_MAX);
        uint256 x = bound(buySeed, FUZZ_BUY_MIN, FUZZ_BUY_MAX);
        uint256 snap = vm.snapshotState();
        Out memory o = _runFSwing("F swing fuzzed", Doors.Both, saleWorth, x);
        vm.revertToState(snap);
        vm.clearMockedCalls();
        Out memory off = _runFSwing("F swing fuzzed, desk off", Doors.Off, saleWorth, x);
        _assertAddedNoMore(o.gain - off.gain, o.notional, "the desk's addition to the strike gain");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Tests: H, one block                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Before the cap the depositor lost 298.23 USDC; now the depositor gains
    function test_H_oneBlock_bothDoors() public {
        Out memory o = _flowH("H one block", Doors.Both, Doors.Both, 0, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    /// @dev The pump stays in the NAV and nothing unwinds it, so the depositor is not hurt
    function test_H_oneBlock_forwardOnly() public {
        Out memory o = _flowH("H one block", Doors.ForwardOnly, Doors.ForwardOnly, 0, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    function test_H_oneBlock_reverseOnly() public {
        Out memory o = _flowH("H one block", Doors.ReverseOnly, Doors.ReverseOnly, 0, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_958_503, "depositor loss");
        assertEq(o.actorNet, -59_940_001, "attacker cost");
    }

    /// @dev The larger run, X 25,000 and hub 40,000, which cost the depositor 857.84 USDC before the cap
    function test_H_bigHub_bothDoors() public {
        Out memory o = _flowH("H one block, X 25k, hub 40k", Doors.Both, Doors.Both, 0, 25_000e6, DEPOSIT_H, 40_000e6);
        assertEq(o.payerLoss, -16_584_077, "depositor loss");
        assertEq(o.actorNet, -110_085_421, "attacker cost");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Tests: H, two blocks                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_H_twoBlocks_bothDoors() public {
        Out memory o = _flowH("H two blocks", Doors.Both, Doors.Both, ONE_BLOCK, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    function test_H_twoBlocks_forwardOnly() public {
        Out memory o = _flowH("H two blocks", Doors.ForwardOnly, Doors.ForwardOnly, ONE_BLOCK, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    function test_H_twoBlocks_reverseOnly() public {
        Out memory o = _flowH("H two blocks", Doors.ReverseOnly, Doors.ReverseOnly, ONE_BLOCK, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_958_503, "depositor loss");
        assertEq(o.actorNet, -59_940_001, "attacker cost");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Tests: H, the open door switches              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The forward door is open for the pump and the Allocator opens the reverse door instead for the unpump.
    /// The result equals the both-doors run at every wait, and stays inside the bound
    function test_H_switched_wait1Block() public {
        Out memory o = _flowH("H switched", Doors.ForwardOnly, Doors.ReverseOnly, ONE_BLOCK, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    function test_H_switched_wait1Hour() public {
        Out memory o = _flowH("H switched", Doors.ForwardOnly, Doors.ReverseOnly, 1 hours, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    function test_H_switched_wait1Day() public {
        Out memory o = _flowH("H switched", Doors.ForwardOnly, Doors.ReverseOnly, 1 days, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    function test_H_switched_wait7Days() public {
        Out memory o = _flowH("H switched", Doors.ForwardOnly, Doors.ReverseOnly, 7 days, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    function test_H_switched_wait30Days() public {
        Out memory o = _flowH("H switched", Doors.ForwardOnly, Doors.ReverseOnly, 30 days, X_F, DEPOSIT_H, HUB_H);
        assertEq(o.payerLoss, -9_948_395, "depositor loss");
        assertEq(o.actorNet, -70_125_421, "attacker cost");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Tests: E                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_E_oneBlock_bothDoors_x5k() public {
        Out memory o = _flowE("E one block, X 5k", Doors.Both, Doors.Both, 0, 5_000e6, HUB_F);
        assertEq(o.payerLoss, 22_887_077, "queue loss");
    }

    function test_E_oneBlock_bothDoors_x15k() public {
        Out memory o = _flowE("E one block, X 15k", Doors.Both, Doors.Both, 0, 15_000e6, HUB_F);
        assertEq(o.payerLoss, 18_912_503, "queue loss");
        assertEq(o.actorNet, -61_122_043, "attacker cost");
    }

    function test_E_oneBlock_bothDoors_x24k() public {
        Out memory o = _flowE("E one block, X 24k", Doors.Both, Doors.Both, 0, 24_000e6, HUB_F);
        assertEq(o.payerLoss, 15_337_573, "queue loss");
    }

    /// @dev The sale goes through VARQ, which makes no dip, so the queue does not lose
    function test_E_oneBlock_forwardOnly_x15k() public {
        Out memory o = _flowE("E one block, X 15k", Doors.ForwardOnly, Doors.ForwardOnly, 0, 15_000e6, HUB_F);
        assertEq(o.payerLoss, -5_962_033, "queue loss");
        assertEq(o.actorNet, -61_305_965, "attacker cost");
    }

    /// @dev The sale goes to the reverse door, which clips it as it does with both doors
    function test_E_oneBlock_reverseOnly_x15k() public {
        Out memory o = _flowE("E one block, X 15k", Doors.ReverseOnly, Doors.ReverseOnly, 0, 15_000e6, HUB_F);
        assertEq(o.payerLoss, 18_912_503, "queue loss");
        assertEq(o.actorNet, -61_489_013, "attacker cost");
    }

    function test_E_oneBlock_forwardOnly_x5k() public {
        Out memory o = _flowE("E one block, X 5k", Doors.ForwardOnly, Doors.ForwardOnly, 0, 5_000e6, HUB_F);
        assertEq(o.payerLoss, -1_987_915, "queue loss");
    }

    function test_E_oneBlock_reverseOnly_x5k() public {
        Out memory o = _flowE("E one block, X 5k", Doors.ReverseOnly, Doors.ReverseOnly, 0, 5_000e6, HUB_F);
        assertEq(o.payerLoss, 22_887_077, "queue loss");
        assertEq(o.actorNet, -20_563_567, "attacker cost");
    }

    function test_E_oneBlock_forwardOnly_x24k() public {
        Out memory o = _flowE("E one block, X 24k", Doors.ForwardOnly, Doors.ForwardOnly, 0, 24_000e6, HUB_F);
        assertEq(o.payerLoss, -9_536_468, "queue loss");
    }

    function test_E_oneBlock_reverseOnly_x24k() public {
        Out memory o = _flowE("E one block, X 24k", Doors.ReverseOnly, Doors.ReverseOnly, 0, 24_000e6, HUB_F);
        assertEq(o.payerLoss, 15_337_573, "queue loss");
        assertEq(o.actorNet, -98_299_434, "attacker cost");
    }

    /// @dev E with the open door switched between the sale and the buy-back: the sale goes to the reverse door,
    /// the Allocator then opens the forward door and shuts the reverse door
    function test_E_switched_wait1Block_x15k() public {
        Out memory o = _flowE("E switched", Doors.ReverseOnly, Doors.ForwardOnly, ONE_BLOCK, 15_000e6, HUB_F);
        assertEq(o.payerLoss, 18_912_503, "queue loss");
        assertEq(o.actorNet, -58_701_476, "attacker cost");
    }

    function test_E_switched_wait7Days_x15k() public {
        Out memory o = _flowE("E switched", Doors.ReverseOnly, Doors.ForwardOnly, 7 days, 15_000e6, HUB_F);
        assertEq(o.payerLoss, 18_912_503, "queue loss");
        assertEq(o.actorNet, -58_701_476, "attacker cost");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Tests: G                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_G_bothDoors_dep100k_x24k() public {
        Out memory o = _flowG("G dep 100k, X 24k", Doors.Both, 100_000e6, 24_000e6);
        assertEq(o.actorNet, -582_197_944, "actor net");
    }

    function test_G_forwardOnly_dep100k_x24k() public {
        Out memory o = _flowG("G dep 100k, X 24k", Doors.ForwardOnly, 100_000e6, 24_000e6);
        assertEq(o.actorNet, -582_154_817, "actor net");
    }

    function test_G_reverseOnly_dep100k_x24k() public {
        Out memory o = _flowG("G dep 100k, X 24k", Doors.ReverseOnly, 100_000e6, 24_000e6);
        assertEq(o.actorNet, -582_197_944, "actor net");
    }

    function test_G_bothDoors_dep250k_x24k() public {
        Out memory o = _flowG("G dep 250k, X 24k", Doors.Both, 250_000e6, 24_000e6);
        assertEq(o.actorNet, -1_320_942_868, "actor net");
    }

    function test_G_forwardOnly_dep250k_x24k() public {
        Out memory o = _flowG("G dep 250k, X 24k", Doors.ForwardOnly, 250_000e6, 24_000e6);
        assertEq(o.actorNet, -1_320_908_556, "actor net");
    }

    function test_G_reverseOnly_dep250k_x24k() public {
        Out memory o = _flowG("G dep 250k, X 24k", Doors.ReverseOnly, 250_000e6, 24_000e6);
        assertEq(o.actorNet, -1_320_942_868, "actor net");
    }

    function test_G_bothDoors_dep100k_x39k() public {
        Out memory o = _flowG("G dep 100k, X 39k", Doors.Both, 100_000e6, 39_000e6);
        assertEq(o.actorNet, -633_853_369, "actor net");
    }

    function test_G_forwardOnly_dep100k_x39k() public {
        Out memory o = _flowG("G dep 100k, X 39k", Doors.ForwardOnly, 100_000e6, 39_000e6);
        assertEq(o.actorNet, -633_817_414, "actor net");
    }

    function test_G_reverseOnly_dep100k_x39k() public {
        Out memory o = _flowG("G dep 100k, X 39k", Doors.ReverseOnly, 100_000e6, 39_000e6);
        assertEq(o.actorNet, -633_853_369, "actor net");
    }
}

/// @notice The held mint (a mint pushes the street price down, the reverse mark decays, the reverse desk buys the
/// minted fiat back at the pushed price) in the three door settings, at the 8,000 USDC in-rule size and the 20,000
/// USDC audited size. Each run is paired with the desk off from the same state
contract Otc420HeldMintTest is OtcDeskFixture {
    uint256 internal constant DOOR_OFFSET = 5e18; // the audited reverse price: the oracle rate plus 5
    uint256 internal constant RULE_FEES_BELOW = 4;
    uint256 internal constant RULE_CAPACITY = PROVISION / 4;
    uint256 internal constant EXIT_CNGN = 8_000_000e6;
    uint256 internal constant DOOR_BPS = 9_920; // the forward door sits at 99.2% of the street price when posted
    uint256 internal constant BPS = 10_000;
    uint256 internal constant WAD_TO_USDC = 1e12;
    uint256 internal constant HOLD_AFTER_REOPEN = 1 days;
    uint256 internal constant MINT_AUDITED = 20_000e6;
    uint256 internal constant MINT_IN_RULE = 8_000e6;
    uint256 internal constant MINT_30K = 30_000e6;

    struct Res {
        uint256 out;
        uint256 fiat;
        uint256 hubPaidAtSale;
        uint256 hold;
        uint256 sBefore;
        uint256 sPushed;
        uint256 sAtSale;
        int256 hubChangeAtMint;
        uint256 navBefore;
        uint256 navAfterMint;
        uint256 navAfterSale;
        bool rhoMovedAtMint;
        bool rhoMovedAtSale;
    }

    function _keepFresh() internal {
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
    }

    function _roll(uint256 secs) internal {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + secs);
    }

    function _reopenTime(uint256 s, DataTypes.OtcSnapshot memory w) internal pure returns (uint256) {
        uint256 accepted = Math.mulDiv(s, 1e18, 1e18 - GAMMA_20BPS);
        if (w.mark <= accepted) return w.markTime;
        return
            w.markTime + Math.mulDiv(w.mark - accepted, 1e18 * DECAY, uint256(w.mark) * GAMMA_20BPS, Math.Rounding.Ceil);
    }

    function _post(Doors d, uint256 pRev) internal {
        uint256 pFwd = _street(id) * DOOR_BPS / BPS;
        _post(d == Doors.ReverseOnly ? 0 : pFwd, d == Doors.ForwardOnly ? 0 : pRev);
    }

    function _trySell(uint256 fiatIn) internal returns (uint256 usdc) {
        try router.contraction(id, fiatIn, address(router)) returns (uint256 out) {
            usdc = out;
        } catch (bytes memory reason) {
            emit log_named_bytes("    sell reverted", reason);
        }
    }

    /// @dev Mints usdIn, holds until the reverse door accepts the pushed price plus a day (or a day when the mint
    /// did not push), then sells all of it in a later block
    function _mintHoldSell(uint256 usdIn) internal returns (Res memory r) {
        r.sBefore = _street(id);
        r.navBefore = meta.nav();
        uint256 hu0 = _hU(id);
        uint256 rho0 = _rho(meta, id);
        r.fiat = _buy(usdIn);
        uint256 tMint = vm.getBlockTimestamp();
        r.sPushed = _street(id);
        r.hubChangeAtMint = int256(_hU(id)) - int256(hu0);
        r.rhoMovedAtMint = _rho(meta, id) != rho0;
        r.navAfterMint = meta.nav();

        uint256 tSale = _reopenTime(r.sPushed, meta.otcSnapshot(id)) + HOLD_AFTER_REOPEN;
        if (tSale < tMint + HOLD_AFTER_REOPEN) tSale = tMint + HOLD_AFTER_REOPEN;
        vm.warp(tSale);
        vm.roll(vm.getBlockNumber() + 1);
        r.hold = vm.getBlockTimestamp() - tMint;
        r.sAtSale = _street(id);

        uint256 hUBefore = _hU(id);
        rho0 = _rho(meta, id);
        r.out = _trySell(r.fiat);
        uint256 hUAfter = _hU(id);
        r.hubPaidAtSale = hUBefore > hUAfter ? hUBefore - hUAfter : 0;
        r.rhoMovedAtSale = _rho(meta, id) != rho0;
        r.navAfterSale = meta.nav();
    }

    function _name(Doors d) internal pure returns (string memory) {
        if (d == Doors.Both) return "both doors";
        return d == Doors.ForwardOnly ? "forward door only" : "reverse door only";
    }

    /// @dev Runs the scenario with the setting, then again from the same state with the desk off
    function _pair(Doors d, uint256 usdIn, uint256 pRev, string memory tag)
        internal
        returns (Res memory on, Res memory off)
    {
        uint256 snap = vm.snapshotState();
        _post(d, pRev);
        emit log_string(tag);
        emit log_named_string("  setting", _name(d));
        emit log_named_uint("  pFwd, WAD", meta.otc(id).pFwd);
        emit log_named_uint("  pRev, WAD", meta.otc(id).pRev);
        on = _mintHoldSell(usdIn);
        vm.revertToState(snap);
        off = _mintHoldSell(usdIn);
        _log(usdIn, on, off);
    }

    function _log(uint256 usdIn, Res memory on, Res memory off) internal {
        emit log_named_uint("  mint USDC", usdIn);
        emit log_named_uint("  street before (WAD)", on.sBefore);
        emit log_named_uint("  street after the mint (WAD)", on.sPushed);
        emit log_named_uint("  street at sale (WAD)", on.sAtSale);
        emit log_named_uint("  hold seconds", on.hold);
        emit log_named_uint("  mint pushed the street price (1 = VARQ was used)", on.rhoMovedAtMint ? 1 : 0);
        emit log_named_uint("  sale moved rho (1 = VARQ was used)", on.rhoMovedAtSale ? 1 : 0);
        emit log_named_int("  hub dollars change at the mint", on.hubChangeAtMint);
        emit log_named_uint("  hub paid at the sale", on.hubPaidAtSale);
        emit log_named_uint("  nav before the mint, USDC 6dp", on.navBefore / WAD_TO_USDC);
        emit log_named_uint("  nav after the mint, USDC 6dp", on.navAfterMint / WAD_TO_USDC);
        emit log_named_uint("  nav after the sale, USDC 6dp", on.navAfterSale / WAD_TO_USDC);
        emit log_named_uint("  sale out USDC", on.out);
        emit log_named_int("ACTOR NET, USDC 6dp (desk on)", int256(on.out) - int256(usdIn));
        emit log_named_int("ACTOR NET, USDC 6dp (desk off)", int256(off.out) - int256(usdIn));
        emit log_named_int("ACTOR NET desk-on minus desk-off, USDC 6dp", int256(on.out) - int256(off.out));
        emit log_named_uint("HUB PAID at the sale, USDC 6dp (the vault bears this)", on.hubPaidAtSale);
        emit log_named_int(
            "NAV NET CHANGE over the flow, USDC 6dp",
            (int256(on.navAfterSale) - int256(on.navBefore)) / int256(WAD_TO_USDC)
        );
        emit log_named_int(
            "NAV NET CHANGE over the flow, desk off, USDC 6dp",
            (int256(off.navAfterSale) - int256(off.navBefore)) / int256(WAD_TO_USDC)
        );
    }

    /// @dev Cyfrin's audited configuration: pRev at the oracle rate plus 5, a 20,000 USDC mint
    function _audited(Doors d) internal returns (Res memory on, Res memory off) {
        return _auditedAt(d, MINT_AUDITED, "held mint, audited 20k");
    }

    function _auditedAt(Doors d, uint256 usdIn, string memory tag) internal returns (Res memory on, Res memory off) {
        _keepFresh();
        _roll(2);
        uint256 pRev = _oR(meta, id) + DOOR_OFFSET;
        return _pair(d, usdIn, pRev, tag);
    }

    /// @dev Cyfrin's in-rule configuration: an ordinary offramp first, pRev at 4 x gamma below the launch street
    /// price, the hub at 25% of provision, an 8,000 USDC mint
    function _inRule(Doors d) internal returns (Res memory on, Res memory off) {
        _keepFresh();
        _roll(2);
        uint256 sLaunch = _street(id);
        uint256 pRev = Math.mulDiv(sLaunch, 1e18 - RULE_FEES_BELOW * GAMMA_20BPS, 1e18, Math.Rounding.Ceil);
        meta.pullFromHub(id, HUB - RULE_CAPACITY);
        address cngnHolder = makeAddr("cngnHolder");
        fundCNGN(cngnHolder, EXIT_CNGN);
        vm.startPrank(cngnHolder);
        IERC20(Addresses.CNGN).approve(address(router), EXIT_CNGN);
        router.fiatToUsdc(id, EXIT_CNGN, 0, cngnHolder);
        vm.stopPrank();
        _roll(2);
        return _pair(d, MINT_IN_RULE, pRev, "held mint, in rule 8k");
    }

    function test_heldMint_audited_reverseOnly() public {
        (Res memory on, Res memory off) = _audited(Doors.ReverseOnly);
        // the known numbers
        assertEq(int256(on.out) - int256(MINT_AUDITED), -32_441_419, "desk-on minus paid");
        assertEq(int256(off.out) - int256(MINT_AUDITED), -79_920_001, "desk-off minus paid");
        assertEq(on.hubPaidAtSale, 2_228_479_148, "hub paid");
    }

    /// @dev The forward door fills only the room the cap leaves, so the rest of the mint pushes the street price and
    /// the later sale earns a bounded amount over the desk-off result
    function test_heldMint_audited_bothDoors() public {
        (Res memory on, Res memory off) = _audited(Doors.Both);
        assertTrue(on.rhoMovedAtMint, "the cap left part of the mint to VARQ");
        assertEq(int256(on.out) - int256(MINT_AUDITED), 2_383_388, "desk-on minus paid");
        assertEq(int256(off.out) - int256(MINT_AUDITED), -79_920_001, "desk-off minus paid");
    }

    /// @dev With no reverse door the sale goes through VARQ and the actor loses more than with the desk off
    function test_heldMint_audited_forwardOnly() public {
        (Res memory on,) = _audited(Doors.ForwardOnly);
        assertEq(on.hubPaidAtSale, 0, "no hub payment");
        assertEq(int256(on.out) - int256(MINT_AUDITED), -90_105_421, "desk-on minus paid");
    }

    /// @dev The audited configuration at 30,000 USDC
    function test_heldMint_audited30k_reverseOnly() public {
        (Res memory on, Res memory off) = _auditedAt(Doors.ReverseOnly, MINT_30K, "held mint, audited 30k");
        assertEq(int256(on.out) - int256(MINT_30K), -66_321_396, "desk-on minus paid");
        assertEq(int256(off.out) - int256(MINT_30K), -119_880_001, "desk-off minus paid");
        assertEq(on.hubPaidAtSale, 1_967_030_438, "hub paid");
    }

    function test_heldMint_audited30k_bothDoors() public {
        (Res memory on, Res memory off) = _auditedAt(Doors.Both, MINT_30K, "held mint, audited 30k");
        assertTrue(on.rhoMovedAtMint, "the cap left part of the mint to VARQ");
        assertEq(int256(on.out) - int256(MINT_30K), -24_962_214, "desk-on minus paid");
        assertEq(int256(off.out) - int256(MINT_30K), -119_880_001, "desk-off minus paid");
    }

    function test_heldMint_audited30k_forwardOnly() public {
        (Res memory on,) = _auditedAt(Doors.ForwardOnly, MINT_30K, "held mint, audited 30k");
        assertEq(on.hubPaidAtSale, 0, "no hub payment");
        assertEq(int256(on.out) - int256(MINT_30K), -130_065_421, "desk-on minus paid");
    }

    function test_heldMint_inRule_reverseOnly() public {
        (Res memory on, Res memory off) = _inRule(Doors.ReverseOnly);
        // the known numbers
        assertEq(int256(on.out) - int256(MINT_IN_RULE), 18_698_553, "desk-on minus paid");
        assertEq(int256(off.out) - int256(MINT_IN_RULE), -31_968_001, "desk-off minus paid");
        assertEq(on.hubPaidAtSale, 4_368_796_312, "hub paid");
    }

    function test_heldMint_inRule_bothDoors() public {
        (Res memory on, Res memory off) = _inRule(Doors.Both);
        assertTrue(on.rhoMovedAtMint, "the cap left part of the mint to VARQ");
        assertEq(int256(on.out) - int256(MINT_IN_RULE), 19_592_400, "desk-on minus paid");
        assertEq(int256(off.out) - int256(MINT_IN_RULE), -31_968_001, "desk-off minus paid");
    }

    function test_heldMint_inRule_forwardOnly() public {
        (Res memory on,) = _inRule(Doors.ForwardOnly);
        assertEq(on.hubPaidAtSale, 0, "no hub payment");
        assertEq(int256(on.out) - int256(MINT_IN_RULE), -62_942_694, "desk-on minus paid");
    }
}
