// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {Lock} from "v4-core/src/libraries/Lock.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {NonzeroDeltaCount} from "v4-core/src/libraries/NonzeroDeltaCount.sol";
import {CurrencyDelta} from "src/libraries/CurrencyDelta.sol";
import {TouchedCurrencies} from "src/libraries/TouchedCurrencies.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {SSAMM} from "src/libraries/SSAMM.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";
import {MockToken} from "test/utils/TokenMocks.sol";
import {IViFiLens} from "src/interfaces/IViFiLens.sol";

/// @notice Test-only door to the lock machinery: exposes _touch, the core's
/// delta accounting, the raw transient counter (kept for the lock suite's
/// counter-only scenarios), a demo direct-door entry, and the session views.
contract LockHarness is ViFiCore {
    using SSAMM for DataTypes.CoreStorage;

    /// @dev Binds the suite's USDC mock so the core books expansion's
    /// external leg against the same address the router settles.
    constructor(address usdc) ViFiCore(address(this), usdc) {}

    function touch(bytes32 ccy) external {
        _touch(ccy);
    }

    /// @dev The core's delta write path, session-gated as the clearing verbs
    /// (#27) are. The bump/settle pair below drives the counter directly
    /// and knows nothing about slots.
    function accountDelta(bytes32 key, int128 delta, address target) external onlyWhenUnlocked {
        _accountDelta(key, delta, target);
    }

    /// @dev Supplies the pre-existing Vault float that issue #36 consumes, then
    /// calls the production registration door as this harness's governance.
    /// The caller supplies a live wrapper and an OracleGate with its opening
    /// print already configured. Mid-life suites can overwrite the resulting
    /// VFE row after this real admission step.
    function registerTestCurrency(bytes32 ccy, address wrapper, address oracleGate, uint256 iR, uint256 uVifi)
        external
        returns (address fiatProxy)
    {
        fiatProxy = address(new MockToken("vFiat", "VF", 18));
        DataTypes.RegistrationParams memory p = DataTypes.RegistrationParams({
            ccy: ccy,
            wrapper: bytes32(uint256(uint160(wrapper))),
            issuer: msg.sender,
            fiatProxy: fiatProxy,
            oracleGate: oracleGate,
            gateConfig: DataTypes.OracleGateConfig({b: 0.05e18, m: 0.1e18, tauO: 30 minutes, tauStale: 1 days}),
            iR: iR,
            zeta: 0,
            uVifi: uVifi,
            uUser: 0,
            gamma: 0,
            alphaShare: 0,
            aSS: 1_000,
            fSS: 0,
            tau: 7 days,
            params: DataTypes.CurrencyParams({rrMax: 2e18, fundingN: 1, deployEpochCap: 25e18})
        });

        _coreStorage().aU = _coreStorage().aU + Dollars.wrap(uVifi);
        this.registerCurrency(p);
    }

    /// @dev Overrides registration's gate and live oracle state for Poke's
    /// adversarial post-genesis vectors.
    function seedOracle(bytes32 ccy, address gate, uint256 rate, uint64 acceptedAt, uint64 staleAfter) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.config.oracleGate = gate;
        vfe.oR = rate;
        vfe.oRTimestamp = acceptedAt;
        vfe.config.gateConfig.tauStale = staleAfter;
    }

    function seedOracleGate(bytes32 ccy, address gate) external {
        _coreStorage().vfes[ccy].config.oracleGate = gate;
    }

    function oracleState(bytes32 ccy) external view returns (uint256 rate, uint64 acceptedAt, uint64 staleAfter) {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        return (vfe.oR, vfe.oRTimestamp, vfe.config.gateConfig.tauStale);
    }

    /// @dev Seeds a holder balance for router settlement fixtures. The
    /// matching checkpoint state is supplied by the test primitive before the
    /// session closes; this hook is not a production registration path.
    function seedClaim(bytes32 ccy, address holder, uint256 amount) external {
        _coreStorage().vfes[ccy].wF = _coreStorage().vfes[ccy].wF + Fiat.wrap(amount);
        _mint(holder, uint256(ccy), amount);
    }

    /// @dev Seeds a holder balance for router settlement fixtures. The
    /// matching checkpoint state is supplied by the test primitive before the
    /// session closes; this hook is not a production registration path.
    /// @dev Seeds circulating fiat whole: the holder's claim, its 6909 leaf,
    /// and the supply backing it, so I2 and I9 both hold on entry. `seedClaim`
    /// below books only the holdings side, for suites that repair supply
    /// separately through `seedClearingCheckpoint`.
    function seedHolder(bytes32 ccy, address holder, uint256 amount) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sF = vfe.sF + Fiat.wrap(amount);
        vfe.wF = vfe.wF + Fiat.wrap(amount);
        _mint(holder, uint256(ccy), amount);
    }

    /// @dev Exits inside a session and closes without clearing either leg:
    /// the close-assert is the only thing between a booked delta and a
    /// half-settled session.
    function contractOnly(bytes32 ccy, uint256 exitF) external {
        _unlock();
        this.contraction(ccy, exitF);
        _lock();
    }

    function huOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(_coreStorage().vfes[ccy].hU);
    }

    /// @dev Lists a wrapper book. The synthetic leg is not issued here, it
    /// MOVES: circulating fiat that was tokenized becomes book-entry, so `wF`
    /// and `sF` are untouched and only the two leaves trade places
    /// (`W_F = W^tkn_F + sum_w X^syn_F(w)`). Seed a holder first with at least
    /// `xSynF`, since that is the fiat the book takes. The rwa leg is external
    /// property and sits outside `S_F` entirely.
    function seedBook(bytes32 ccy, bytes32 wrapper, uint256 xSynF, uint256 yRwaF, uint256 aSS, uint256 fSS) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        DataTypes.WrapperBook storage book = vfe.books[wrapper];
        book.xSynF = Fiat.wrap(xSynF);
        book.yRwaF = Fiat.wrap(yRwaF);
        book.cfg.aSS = aSS;
        book.cfg.fSS = fSS;

        vfe.xSynF = vfe.xSynF + Fiat.wrap(xSynF);
        vfe.wTknF = vfe.wTknF - Fiat.wrap(xSynF);
    }

    /// @dev Genesis, through the real path: `registerCurrency` (#36/#50) will
    /// mint the vFiat leg fee-free and pull the rwa leg from the Issuer, then
    /// call exactly this. The harness supplies the two legs directly, so the
    /// suite exercises `SSAMM.seed` itself rather than a hand-written opening
    /// state. The vFiat is minted into the position, so `wF` and `sF` are
    /// credited here, as that mint will do, and never by the deposit.
    /// @return shares The opening commitment the seeding minted.
    function seedGenesis(bytes32 ccy, bytes32 wrapper, uint256 synAmt, uint256 rwaAmt, address issuer)
        external
        returns (uint256 shares)
    {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sF = vfe.sF + Fiat.wrap(synAmt);
        vfe.wF = vfe.wF + Fiat.wrap(synAmt);

        // Price, then book - the same two steps `registerCurrency` will run.
        shares = _coreStorage().seed(ccy, wrapper, synAmt, rwaAmt);
        _coreStorage().credit(ccy, wrapper, issuer, shares, synAmt, rwaAmt);
    }

    /// @dev Seeds the rent accumulator so a join's debt carry is observable
    /// before the rent stream (#47) can move it.
    function seedRentAccumulator(bytes32 ccy, bytes32 wrapper, uint256 aB) external {
        _coreStorage().vfes[ccy].books[wrapper].guarantor.aB = aB;
    }

    function sharesOf(bytes32 ccy, bytes32 wrapper, address holder) external view returns (uint256) {
        return _coreStorage().vfes[ccy].books[wrapper].guarantor.gI[holder];
    }

    function rentDebtOf(bytes32 ccy, bytes32 wrapper, address holder) external view returns (uint256) {
        return _coreStorage().vfes[ccy].books[wrapper].guarantor.dI[holder];
    }

    function totalSharesOf(bytes32 ccy, bytes32 wrapper) external view returns (uint256) {
        DataTypes.WrapperBook storage book = _coreStorage().vfes[ccy].books[wrapper];
        return book.guarantor.sG + book.pendingShares;
    }

    function bookLegsOf(bytes32 ccy, bytes32 wrapper) external view returns (uint256 xSyn, uint256 yRwa) {
        DataTypes.WrapperBook storage book = _coreStorage().vfes[ccy].books[wrapper];
        return (Fiat.unwrap(book.xSynF), Fiat.unwrap(book.yRwaF));
    }

    /// @dev Joins inside a session and closes without clearing either leg: the
    /// close-assert is the only thing between a booked delta and a
    /// half-settled session.
    function joinOnly(bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who) external {
        _unlock();
        this.modifyLiquidity(ccy, wrapper, sharesDelta, who);
        _lock();
    }

    /// @dev Lists a book's config with zero reserves, as `createBook` does
    /// (spec 7.1.1). The reserves arrive with the genesis seeding.
    function seedBookConfig(bytes32 ccy, bytes32 wrapper, uint256 aSS, uint256 fSS) external {
        DataTypes.WrapperBook storage book = _coreStorage().vfes[ccy].books[wrapper];
        book.cfg.aSS = aSS;
        book.cfg.fSS = fSS;
    }

    /// @dev Retunes a listed book's fee without re-running the leaf move, so a
    /// suite can price the same book with and without a fee.
    function seedBookFee(bytes32 ccy, bytes32 wrapper, uint256 fSS) external {
        _coreStorage().vfes[ccy].books[wrapper].cfg.fSS = fSS;
    }

    /// @dev Seeds a VFE deep enough to satisfy I1 to I5 on entry: supplies at
    /// par with a buffer, the pool mirroring `sR` for I3, and all fiat in the
    /// pool so the circulating leaves open empty.
    function seedVfe(bytes32 ccy, uint256 sR, uint256 yF, uint256 cU) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sR = sR;
        vfe.xR = sR;
        vfe.sU = Dollars.wrap(sR + cU);
        vfe.eU = Dollars.wrap(sR + cU);
        vfe.sF = Fiat.wrap(yF);
        vfe.yF = Fiat.wrap(yF);
    }

    function xSynFOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].xSynF);
    }

    function bookXSynFOf(bytes32 ccy, bytes32 wrapper) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].books[wrapper].xSynF);
    }

    function bookYRwaFOf(bytes32 ccy, bytes32 wrapper) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].books[wrapper].yRwaF);
    }

    function sfOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].sF);
    }

    /// @dev Swaps inside a session and closes without clearing either leg: the
    /// close-assert is the only thing between a booked delta and a
    /// half-settled session.
    function swapOnly(bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn) external {
        _unlock();
        this.swap(ccy, wrapper, synToRwa, amountIn);
        _lock();
    }

    /// @dev Restores I1-I5 for clearing tests that intentionally exercise one
    /// settlement verb without the lifecycle half that normally moves supply,
    /// reserves, and escrow together. Inputs describe the post-session state.
    function seedClearingCheckpoint(bytes32 ccy, uint256 sR, uint256 sF, uint256 yF) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sU = Dollars.wrap(sR);
        vfe.sR = sR;
        vfe.sF = Fiat.wrap(sF);
        vfe.xR = sR;
        vfe.yF = Fiat.wrap(yF);
        vfe.eU = Dollars.wrap(sR);
    }

    /// @dev Seeds a VFE either primitive can run against inside a real
    /// session: the oracle print, the fee split, the pool, and supplies that
    /// satisfy I1-I5 on entry. `sF` is passed separately from `yF` so a suite
    /// can open with fiat already circulating; pass them equal and all fiat
    /// starts in the pool, leaving `wF` at zero and paired with the empty 6909
    /// leaf (I9) until a take books both. `xR` mirrors `sR` for I3, and `cU` is
    /// the buffer above par.
    function seedVfe(
        bytes32 ccy,
        uint256 sR,
        uint256 sF,
        uint256 yF,
        uint256 oR,
        uint256 cU,
        uint256 gammaBps,
        uint256 alphaBps
    ) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sR = sR;
        vfe.xR = sR;
        vfe.sU = Dollars.wrap(sR + cU);
        vfe.eU = Dollars.wrap(sR + cU);
        vfe.sF = Fiat.wrap(sF);
        vfe.yF = Fiat.wrap(yF);
        vfe.oR = oR;
        vfe.config.gamma = gammaBps;
        vfe.config.alphaShare = alphaBps;
    }

    /// @dev Holdings reads for the clearing suite: wF is the aggregate the
    /// vFiat verbs book, wTknF the leaf the 6909 overrides mirror (I9 pair).
    function wFOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].wF);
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

    function wTknFOf(bytes32 ccy) external view returns (uint256) {
        return Fiat.unwrap(_coreStorage().vfes[ccy].wTknF);
    }

    function bumpDelta() external {
        NonzeroDeltaCount.increment();
    }

    function settleDelta() external {
        NonzeroDeltaCount.decrement();
    }

    function deltaCount() external view returns (uint256) {
        return NonzeroDeltaCount.read();
    }

    function isUnlocked() external view returns (bool) {
        return Lock.isUnlocked();
    }

    /// @dev Expands inside a session and closes without clearing either leg:
    /// the close-assert is the only thing standing between a booked delta and
    /// a half-settled session.
    function expandOnly(bytes32 ccy, uint256 amountIn) external {
        _unlock();
        this.expansion(ccy, amountIn);
        _lock();
    }

    function touchedCount() external view returns (uint256) {
        return TouchedCurrencies.count();
    }

    function touchedAt(uint256 i) external view returns (bytes32) {
        return TouchedCurrencies.at(i);
    }

    /// @dev Demo direct-door entry standing in for the future keeper/vault/
    /// lifecycle surface; optionally leaves an unsettled delta to prove the
    /// door exits through the identical close-assert.
    function directEntry(bytes32 ccy, bool leaveUnsettled) external selfLock {
        _touch(ccy);
        if (leaveUnsettled) NonzeroDeltaCount.increment();
    }

    /// @dev Demo session-interior entry standing in for the future primitives
    /// and settlement verbs; touches so success is observable.
    function interiorEntry(bytes32 ccy) external onlyWhenUnlocked {
        _touch(ccy);
    }

    /// @dev A selfLock session calling an interior entry: both doors open
    /// sessions the interior gate accepts.
    function directEntryCallingInterior() external selfLock {
        this.interiorEntry("A");
    }

    /// @dev Direct entry that tries to open the plan door mid-session.
    function directEntryNestingUnlock() external selfLock {
        this.unlock("");
    }
}

/// @notice Programmable real-actor router (AGENTS 13): executes an encoded op
/// list against the harness inside unlockCallback. Ops: 0 touch A, 1 touch B,
/// 2 bump, 3 settle, 4 nested unlock, 5 direct entry, 6 record touchedCount.
contract PlanRouter {
    LockHarness internal immutable i_core;
    uint256 public recordedTouched;

    constructor(LockHarness core) {
        i_core = core;
    }

    function run(bytes memory ops) external returns (bytes memory) {
        return i_core.unlock(ops);
    }

    function unlockCallback(bytes calldata ops) external returns (bytes memory) {
        for (uint256 i = 0; i < ops.length; i++) {
            uint8 op = uint8(ops[i]);
            if (op == 0) i_core.touch("A");
            else if (op == 1) i_core.touch("B");
            else if (op == 2) i_core.bumpDelta();
            else if (op == 3) i_core.settleDelta();
            else if (op == 4) i_core.unlock("");
            else if (op == 5) i_core.directEntry("A", false);
            else if (op == 6) recordedTouched = i_core.touchedCount();
            else if (op == 7) i_core.interiorEntry("C");
        }
        return abi.encode("done");
    }
}

/// @notice Real-actor router for the delta round trip: writes deltas through
/// the core's accounting, reads them back through the exttload window, then
/// settles so the close-assert passes.
/// @dev A contract rather than the test body because a delta lives in the
/// core's transient store for exactly one transaction, and `--isolate` makes
/// every top-level call its own: a write and a read issued separately would
/// read zero. Write and read must share one callback or the test measures
/// nothing.
/// @dev The two reads are the consumer-agreement evidence, neither from the
/// account that wrote the slot: `viaLibrary` re-derives it through the shared
/// library as ViFiRouter will (#31), `viaSpecExpression` through spec 3.8.1's
/// lens expression inline, as ViFiLens will (#38). They agree trivially while
/// the library body IS that expression, and diverge the day it is reimplemented
/// in assembly and mismasked - which is what they are here to catch.
/// @dev Keys are a list so one session can hold several: two ids open at once
/// show they do not alias, one key written twice shows the counter tracks
/// nonzero-ness and not magnitude.
contract DeltaRouter {
    LockHarness internal immutable i_core;

    /// @dev Recorded per key, in storage so the session's reads outlive it.
    int256[] public viaLibrary;
    int256[] public viaSpecExpression;
    /// @dev Sampled while the session is open; after close it is zero by design.
    uint256 public deltaCountMidSession;

    constructor(LockHarness core) {
        i_core = core;
    }

    function roundTrip(bytes32[] memory keys, int128[] memory deltas) external {
        i_core.unlock(abi.encode(keys, deltas, true));
    }

    /// @dev The same session without the settle leg: the deltas stay open, so
    /// the close-assert must reject it.
    function roundTripUnsettled(bytes32[] memory keys, int128[] memory deltas) external {
        i_core.unlock(abi.encode(keys, deltas, false));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (bytes32[] memory keys, int128[] memory deltas, bool settle) = abi.decode(data, (bytes32[], int128[], bool));
        // cleared per session so a second one never reads the first's values
        delete viaLibrary;
        delete viaSpecExpression;

        for (uint256 i = 0; i < keys.length; i++) {
            i_core.accountDelta(keys[i], deltas[i], address(this));
        }
        for (uint256 i = 0; i < keys.length; i++) {
            viaLibrary.push(int256(uint256(i_core.exttload(CurrencyDelta._computeSlot(address(this), keys[i])))));
            viaSpecExpression.push(int256(uint256(i_core.exttload(keccak256(abi.encode(address(this), keys[i]))))));
        }
        deltaCountMidSession = i_core.deltaCount();

        if (settle) {
            for (uint256 i = 0; i < keys.length; i++) {
                i_core.accountDelta(keys[i], -deltas[i], address(this));
            }
        }
        return "";
    }
}

/// @notice Real-actor router for the clearing verbs (#27): every scenario is
/// one session that opens deltas through the harness door (standing in for
/// the #30+ primitives) and clears them with the real verb for the key's
/// asset class - the SETTLE_ALL/TAKE_ALL dispatch shape, harness-side.
/// @dev A contract, not the test body, for the same reason as DeltaRouter:
/// under `--isolate` a delta lives exactly one transaction, so opening and
/// clearing must share one callback.
contract ClearingRouter {
    LockHarness internal immutable i_core;

    /// @dev Scenario tags for the callback dispatch.
    uint8 internal constant SETTLE_IN = 1;
    uint8 internal constant SETTLE_NO_SYNC = 2;
    uint8 internal constant TAKE_OUT = 3;
    uint8 internal constant MINT_CLAIM = 4;
    uint8 internal constant BURN_CLAIM = 5;
    uint8 internal constant MIXED = 6;
    uint8 internal constant EXPANSION = 7;
    uint8 internal constant CONTRACTION = 8;
    uint8 internal constant STABLE_SWAP = 9;
    uint8 internal constant JOIN = 10;

    /// @dev Recorded in storage so assertions outlive the session.
    uint256 public recordedPaid;
    /// @dev The primitive's returned position, kept for post-session asserts.
    int128 public recordedAmount0;
    int128 public recordedAmount1;
    /// @dev Touched-set size sampled after a vFiat verb, before the close
    /// clears it: the per-write touch is only observable mid-session.
    uint256 public recordedTouched;

    constructor(LockHarness core) {
        i_core = core;
    }

    /// @dev Opens a debt of `debt` on the token's key, pays `pay` in through
    /// sync -> transfer -> settle. pay == debt settles; pay != debt must die
    /// at the close-assert.
    function settleIn(MockToken token, uint256 debt, uint256 pay) external {
        i_core.unlock(abi.encode(SETTLE_IN, abi.encode(token, debt, pay)));
    }

    /// @dev The same inbound leg with the sync skipped: settle has no snapshot
    /// to diff against and must revert rather than credit.
    function settleNoSync(MockToken token, uint256 pay) external {
        i_core.unlock(abi.encode(SETTLE_NO_SYNC, abi.encode(token, pay)));
    }

    /// @dev Opens a credit and takes it out to `to`.
    function takeOut(MockToken token, address to, uint256 amount) external {
        i_core.unlock(abi.encode(TAKE_OUT, abi.encode(token, to, amount)));
    }

    /// @dev Opens a vFiat credit and realizes it as a 6909 claim to `to`.
    function mintClaim(bytes32 ccy, address to, uint256 amount) external {
        i_core.unlock(abi.encode(MINT_CLAIM, abi.encode(ccy, to, amount)));
    }

    /// @dev Opens a vFiat debt and discharges it by burning `from`'s claim
    /// (needs `from`'s 6909 allowance or operator approval of this router,
    /// unless `from` is the router itself).
    function burnClaim(bytes32 ccy, address from, uint256 amount) external {
        i_core.unlock(abi.encode(BURN_CLAIM, abi.encode(ccy, from, amount)));
    }

    /// @dev The mixed plan: one session owing an external token and owed
    /// vFiat (the expansion shape). Each key clears with its own verb.
    function mixedPlan(MockToken token, uint256 tokenAmt, bytes32 ccy, uint256 fiatAmt, address to) external {
        i_core.unlock(abi.encode(MIXED, abi.encode(token, tokenAmt, ccy, fiatAmt, to)));
    }

    /// @dev The real expansion plan: the primitive books both legs, then each
    /// clears with its own verb. This is what the router's EXPAND action drives.
    function expansionPlan(MockToken usdc, bytes32 ccy, uint256 amountIn, address to) external {
        i_core.unlock(abi.encode(EXPANSION, abi.encode(usdc, ccy, amountIn, to)));
    }

    /// @dev The real contraction plan: the primitive books both legs, then the
    /// vFiat debt burns and the USDC credit is taken. This is what the router's
    /// CONTRACT action drives.
    function contractionPlan(MockToken usdc, bytes32 ccy, uint256 exitF, address from, address to) external {
        i_core.unlock(abi.encode(CONTRACTION, abi.encode(usdc, ccy, exitF, from, to)));
    }

    /// @dev The real stable-swap plan, synthetic to rwaFiat: the primitive
    /// books both legs, the vFiat debt burns, and the rwaFiat credit is taken.
    function stableSwapPlan(MockToken rwa, bytes32 ccy, uint256 amountIn, address from, address to) external {
        i_core.unlock(abi.encode(STABLE_SWAP, abi.encode(rwa, ccy, amountIn, from, to)));
    }

    /// @dev The real Guarantor-join plan: the primitive books both legs, the
    /// vFiat debt burns and the rwaFiat debt settles by transfer. What the
    /// router's MODIFY_LIQUIDITY positive branch drives.
    function joinPlan(MockToken rwa, bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who, address from)
        external
    {
        i_core.unlock(abi.encode(JOIN, abi.encode(rwa, ccy, wrapper, sharesDelta, who, from)));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (uint8 kind, bytes memory p) = abi.decode(data, (uint8, bytes));
        if (kind == SETTLE_IN) {
            (MockToken token, uint256 debt, uint256 pay) = abi.decode(p, (MockToken, uint256, uint256));
            i_core.accountDelta(_key(token), -_i128(debt), address(this));
            i_core.sync(Currency.wrap(address(token)));
            token.transfer(address(i_core), pay);
            recordedPaid = i_core.settle();
        } else if (kind == SETTLE_NO_SYNC) {
            (MockToken token, uint256 pay) = abi.decode(p, (MockToken, uint256));
            i_core.accountDelta(_key(token), -_i128(pay), address(this));
            token.transfer(address(i_core), pay);
            recordedPaid = i_core.settle();
        } else if (kind == TAKE_OUT) {
            (MockToken token, address to, uint256 amount) = abi.decode(p, (MockToken, address, uint256));
            i_core.accountDelta(_key(token), _i128(amount), address(this));
            i_core.take(Currency.wrap(address(token)), to, amount);
        } else if (kind == MINT_CLAIM) {
            (bytes32 ccy, address to, uint256 amount) = abi.decode(p, (bytes32, address, uint256));
            i_core.accountDelta(ccy, _i128(amount), address(this));
            i_core.mint(ccy, to, amount);
            recordedTouched = i_core.touchedCount();
        } else if (kind == BURN_CLAIM) {
            (bytes32 ccy, address from, uint256 amount) = abi.decode(p, (bytes32, address, uint256));
            i_core.accountDelta(ccy, -_i128(amount), address(this));
            i_core.burn(ccy, from, amount);
            recordedTouched = i_core.touchedCount();
        } else if (kind == MIXED) {
            (MockToken token, uint256 tokenAmt, bytes32 ccy, uint256 fiatAmt, address to) =
                abi.decode(p, (MockToken, uint256, bytes32, uint256, address));
            i_core.accountDelta(_key(token), -_i128(tokenAmt), address(this));
            i_core.accountDelta(ccy, _i128(fiatAmt), address(this));
            i_core.sync(Currency.wrap(address(token)));
            token.transfer(address(i_core), tokenAmt);
            recordedPaid = i_core.settle();
            i_core.mint(ccy, to, fiatAmt);
        } else if (kind == EXPANSION) {
            (MockToken token, bytes32 ccy, uint256 amountIn, address to) =
                abi.decode(p, (MockToken, bytes32, uint256, address));
            BalanceDelta delta = i_core.expansion(ccy, amountIn);
            recordedAmount0 = delta.amount0();
            recordedAmount1 = delta.amount1();
            recordedTouched = i_core.touchedCount();

            i_core.sync(Currency.wrap(address(token)));
            token.transfer(address(i_core), amountIn);
            recordedPaid = i_core.settle();
            i_core.mint(ccy, to, uint256(uint128(delta.amount1())));
        } else if (kind == CONTRACTION) {
            (MockToken token, bytes32 ccy, uint256 exitF, address from, address to) =
                abi.decode(p, (MockToken, bytes32, uint256, address, address));
            BalanceDelta delta = i_core.contraction(ccy, exitF);
            recordedAmount0 = delta.amount0();
            recordedAmount1 = delta.amount1();
            recordedTouched = i_core.touchedCount();

            i_core.burn(ccy, from, exitF);
            i_core.take(Currency.wrap(address(token)), to, uint256(uint128(delta.amount0())));
        } else if (kind == STABLE_SWAP) {
            (MockToken rwa, bytes32 ccy, uint256 amountIn, address from, address to) =
                abi.decode(p, (MockToken, bytes32, uint256, address, address));
            bytes32 wrapper = bytes32(uint256(uint160(address(rwa))));

            BalanceDelta delta = i_core.swap(ccy, wrapper, true, amountIn);
            recordedAmount0 = delta.amount0();
            recordedAmount1 = delta.amount1();
            recordedTouched = i_core.touchedCount();

            i_core.burn(ccy, from, amountIn);
            i_core.take(Currency.wrap(address(rwa)), to, uint256(uint128(delta.amount0())));
        } else if (kind == JOIN) {
            (MockToken rwa, bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who, address from) =
                abi.decode(p, (MockToken, bytes32, bytes32, int256, address, address));

            BalanceDelta delta = i_core.modifyLiquidity(ccy, wrapper, sharesDelta, who);
            recordedAmount0 = delta.amount0();
            recordedAmount1 = delta.amount1();
            recordedTouched = i_core.touchedCount();

            // Both legs are owed by the caller: the vFiat clears by burning the
            // payer's claim, the rwaFiat by paying the token in.
            i_core.burn(ccy, from, uint256(uint128(-delta.amount1())));
            i_core.sync(Currency.wrap(address(rwa)));
            rwa.transfer(address(i_core), uint256(uint128(-delta.amount0())));
            recordedPaid = i_core.settle();
        }
        return "";
    }

    /// @dev The external-token key: the address, high 96 bits zero (spec 6.4).
    function _key(MockToken token) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(address(token))));
    }

    function _i128(uint256 x) internal pure returns (int128) {
        return int128(uint128(x));
    }
}

/// @notice Adversarial mock for take's reentrancy claim (one mock per trust
/// boundary, AGENTS 13): its transfer re-enters the core mid-call - as an
/// observer recording a live delta, or as a thief attempting a second take.
/// Lives here rather than TokenMocks.sol because it needs the core's surface,
/// and TokenMocks must stay import-free of this file (MockToken flows the
/// other way).
contract ReentrantToken is MockToken {
    LockHarness internal immutable i_core;

    /// @dev Whose delta the observer mode reads mid-transfer.
    address public observed;
    /// @dev Thief mode: re-enter take for a second, unbacked payout.
    bool public attack;
    /// @dev One re-entry only, or the thief recurses itself out of gas.
    bool internal entered;
    int256 public observedDelta;

    constructor(LockHarness core) MockToken("ReentrantToken", "REENT", 18) {
        i_core = core;
    }

    function setObserved(address who) external {
        observed = who;
    }

    function setAttack(bool on) external {
        attack = on;
    }

    function transfer(address to, uint256 amount) external override returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        if (attack && !entered) {
            entered = true;
            // books a debit on THIS contract's account; nothing backs it, so
            // the close-assert must unwind the whole session
            i_core.take(Currency.wrap(address(this)), to, amount);
        } else if (observed != address(0)) {
            bytes32 key = bytes32(uint256(uint160(address(this))));
            observedDelta = int256(uint256(i_core.exttload(keccak256(abi.encode(observed, key)))));
        }
        return true;
    }
}

/// @notice Adversarial router: the untrusted half of the plan door (AGENTS
/// 13). `unlock` is permissionless, so anyone may deploy a callback and open a
/// session - the core's defense is never an allowlist, it is that every
/// extraction books an IOU against the caller and no session closes over an
/// open one. Each mode below is one attack the core must survive.
/// @dev The modes split by which defense they probe: RE_ENTER_UNLOCK and
/// RE_ENTER_DIRECT_DOOR hit the mutually-exclusive doors, TAKE_ and
/// MINT_WITHOUT_CREDIT hit the settled-close, DOUBLE_SETTLE hits the
/// consume-on-settle sync snapshot.
contract MaliciousRouter {
    LockHarness internal immutable i_core;

    uint8 internal constant RE_ENTER_UNLOCK = 1;
    uint8 internal constant RE_ENTER_DIRECT_DOOR = 2;
    uint8 internal constant TAKE_WITHOUT_CREDIT = 3;
    uint8 internal constant MINT_WITHOUT_CREDIT = 4;
    uint8 internal constant DOUBLE_SETTLE = 5;

    /// @dev Second-settle credit, recorded to show it never arrives.
    uint256 public secondPaid;

    constructor(LockHarness core) {
        i_core = core;
    }

    /// @dev Re-enter the plan door from inside its own callback.
    function attackNestedUnlock() external {
        i_core.unlock(abi.encode(RE_ENTER_UNLOCK, bytes("")));
    }

    /// @dev Open the direct door while holding the plan door.
    function attackDirectDoorMidSession() external {
        i_core.unlock(abi.encode(RE_ENTER_DIRECT_DOOR, bytes("")));
    }

    /// @dev Take real tokens with no credit behind them.
    function attackTakeWithoutCredit(MockToken token, address to, uint256 amount) external {
        i_core.unlock(abi.encode(TAKE_WITHOUT_CREDIT, abi.encode(token, to, amount)));
    }

    /// @dev Print vFiat with no credit behind it.
    function attackMintWithoutCredit(bytes32 ccy, address to, uint256 amount) external {
        i_core.unlock(abi.encode(MINT_WITHOUT_CREDIT, abi.encode(ccy, to, amount)));
    }

    /// @dev Pay once, settle twice, hoping for a second credit to take out.
    function attackDoubleSettle(MockToken token, uint256 amount) external {
        i_core.unlock(abi.encode(DOUBLE_SETTLE, abi.encode(token, amount)));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (uint8 mode, bytes memory p) = abi.decode(data, (uint8, bytes));
        if (mode == RE_ENTER_UNLOCK) {
            i_core.unlock("");
        } else if (mode == RE_ENTER_DIRECT_DOOR) {
            i_core.directEntry("A", false);
        } else if (mode == TAKE_WITHOUT_CREDIT) {
            (MockToken token, address to, uint256 amount) = abi.decode(p, (MockToken, address, uint256));
            i_core.take(Currency.wrap(address(token)), to, amount);
        } else if (mode == MINT_WITHOUT_CREDIT) {
            (bytes32 ccy, address to, uint256 amount) = abi.decode(p, (bytes32, address, uint256));
            i_core.mint(ccy, to, amount);
        } else if (mode == DOUBLE_SETTLE) {
            (MockToken token, uint256 amount) = abi.decode(p, (MockToken, uint256));
            bytes32 key = bytes32(uint256(uint160(address(token))));
            i_core.accountDelta(key, -int128(uint128(amount)), address(this));
            i_core.sync(Currency.wrap(address(token)));
            token.transfer(address(i_core), amount);
            i_core.settle();
            // the snapshot was consumed by the first settle; a replay must not
            // manufacture a second credit off one payment
            secondPaid = i_core.settle();
        }
        return "";
    }
}

/// @notice Adversarial callback that always reverts (one mock per trust
/// boundary, AGENTS 13).
contract RevertingRouter {
    LockHarness internal immutable i_core;

    error RouterBoom();

    constructor(LockHarness core) {
        i_core = core;
    }

    function run() external {
        i_core.unlock("");
    }

    function unlockCallback(bytes calldata) external pure returns (bytes memory) {
        revert RouterBoom();
    }
}

/// @notice Drives one session and reads its own delta back through the lens
/// mid-lock: the exttload path of issue #38, exercised where deltas exist.
contract LensDeltaProbe {
    LockHarness internal immutable i_core;
    IViFiLens internal immutable i_lens;

    int256 public midLock;

    constructor(LockHarness core_, IViFiLens lens_) {
        i_core = core_;
        i_lens = lens_;
    }

    function probe(bytes32 key, int128 delta) external {
        i_core.unlock(abi.encode(key, delta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (bytes32 key, int128 delta) = abi.decode(data, (bytes32, int128));
        i_core.accountDelta(key, delta, address(this));
        midLock = i_lens.currencyDelta(address(this), key);
        i_core.accountDelta(key, -delta, address(this));
        return "";
    }
}
