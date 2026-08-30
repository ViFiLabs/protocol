// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BalanceDelta, toBalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {ERC6909Claims} from "v4-core/src/ERC6909Claims.sol";
import {Extsload} from "v4-core/src/Extsload.sol";
import {Exttload} from "v4-core/src/Exttload.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {Lock} from "v4-core/src/libraries/Lock.sol";
import {NonzeroDeltaCount} from "v4-core/src/libraries/NonzeroDeltaCount.sol";
import {CurrencyReserves} from "v4-core/src/libraries/CurrencyReserves.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat, MoneyLibrary} from "src/utils/Money.sol";
import {CurrencyDelta} from "src/libraries/CurrencyDelta.sol";
import {TouchedCurrencies} from "src/libraries/TouchedCurrencies.sol";
import {ViFiCoreStorage} from "src/ViFiCoreStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {AYCRegistry} from "src/libraries/AYCRegistry.sol";
import {SSAMM} from "src/libraries/SSAMM.sol";
import {Airlock} from "src/libraries/Airlock.sol";
import {Governance} from "src/libraries/Governance.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {Lifecycle} from "src/libraries/Lifecycle.sol";

/*
__      __ _  ______  _    _____
\ \    / /(_)|  ____|(_)  / ____|
 \ \  / /  _ | |__    _  | |       ___   _ __    ___
  \ \/ /  | ||  __|  | | | |      / _ \ | '__|  / _ \
   \  /   | || |     | | | |____ | (_) || |    |  __/
    \/    |_||_|     |_|  \_____| \___/ |_|     \___|
*/

/// @notice Skeleton for the protocol core. Carries governance wiring and nothing else yet.
/// @dev State lives in `ViFiCoreStorage`, including the constructor that validates and binds it.
contract ViFiCore is ViFiCoreStorage, IViFiCore, ERC6909Claims, Extsload, Exttload {
    // The internal libraries operate on CoreStorage by reference with an
    // explicit receiver — never `using ... for *` (spec 5).
    using VARQ for DataTypes.CoreStorage;
    using SSAMM for DataTypes.CoreStorage;
    using AYCRegistry for DataTypes.CoreStorage;
    using Airlock for DataTypes.CoreStorage;
    using Governance for DataTypes.Roles;
    using Valuations for DataTypes.CoreStorage;
    using Lifecycle for DataTypes.CoreStorage;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Initializer ( for ViFiCore )              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _governance, address _usdc) ViFiCoreStorage(_governance, _usdc) {
        emit Deployed(_governance);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              vFiat ledger ( ERC-6909 overrides )           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Closed by design: vFiat moves only through its currency's proxy
    /// (spec 6.3, decision 2026-07-19). Enforced, not conventional.
    function transfer(address, uint256, uint256) public pure override returns (bool) {
        revert Errors.VFC__VFiatTransferClosed();
    }

    /// @notice The sole vFiat mover: the currency's ERC20Proxy is the born
    /// operator of its id, replacing the v4 operator/allowance authorization
    /// wholesale (spec 6.3). ERC-20 allowances live proxy-side; an
    /// unregistered id has a zero proxy and authorizes nobody. Deliberately no
    /// pause gate: a transfer moves no aggregate and threatens no invariant
    /// (spec 9.4), so I9's wF stays untouched here by construction.
    /// @dev The inline require is the interim form of the proxy-only gate:
    /// when the spec 2.3 modifier set lands (#39, with the proxy itself in
    /// #53), it hoists to an `onlyFiatProxy(id)` modifier. Non-blocking -
    /// the authorization rule is identical either way.
    /// @dev Body = the base's transferFrom minus its operator/allowance block:
    /// the pinned v4 ERC6909 exposes no `_transfer` internal to reuse (only
    /// `_mint`/`_burn`), and `super.transferFrom` would re-run the exact
    /// authorization the spec replaces. The delta against v4 is an
    /// authorization rule, not a new function (spec 5).
    /// @dev The core emits the ERC-6909 `Transfer`; the authorized proxy
    /// mirrors the ERC-20 `Transfer(sender, receiver, amount)` at its own
    /// address after the core move, landing with #53.
    function transferFrom(address sender, address receiver, uint256 id, uint256 amount) public override returns (bool) {
        require(msg.sender == _coreStorage().vfes[bytes32(id)].config.fiatProxy, Errors.VFC__NotFiatProxy());
        balanceOf[sender][id] -= amount;
        balanceOf[receiver][id] += amount;
        emit Transfer(msg.sender, sender, receiver, id, amount);
        return true;
    }

    /// @dev Every core mint maintains wTknF, the ERC-6909 table's I10 leaf.
    function _mint(address receiver, uint256 id, uint256 amount) internal override {
        DataTypes.VFE storage vfe = _coreStorage().vfes[bytes32(id)];
        vfe.wTknF = vfe.wTknF + Fiat.wrap(amount);
        super._mint(receiver, id, amount);
    }

    /// @dev Every core burn mirrors the total down; checked math rejects a burn
    /// past the recorded total before touching balances.
    function _burn(address sender, uint256 id, uint256 amount) internal override {
        DataTypes.VFE storage vfe = _coreStorage().vfes[bytes32(id)];
        vfe.wTknF = vfe.wTknF - Fiat.wrap(amount);
        super._burn(sender, id, amount);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*            The lock ( one checkpoint, two doors )          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The direct door (spec 5.1): zero-delta and identity-gated
    /// entries acquire the lock themselves - hence selfLock - and exit
    /// through the identical close-assert. Mutually exclusive with `unlock`
    /// by construction. Direct entries include registration, mark, vent, poke,
    /// and the remaining keeper and lifecycle surfaces as they land.
    modifier selfLock() {
        _unlock();
        _;
        _lock();
    }

    /// @notice The session-interior gate (spec 2.1): the spec-3 primitives and
    /// the settlement verbs run only inside an open session - they never open
    /// the lock, they require a door already did. First consumers are the
    /// clearing verbs (#27) and the primitives (#30+).
    modifier onlyWhenUnlocked() {
        _checkUnlocked();
        _;
    }

    /// @notice PROVISIONAL privileged gate, and the only one in the core today.
    /// @dev It is a placeholder for a governance surface that does not exist
    /// yet, not a design. Spec 2.4 and 7.1 put privileged actions behind named
    /// roles - Curator, Allocator, Guardian, Owner, already carried as
    /// `DataTypes.Roles` and read by nothing - composed with a timelock and a
    /// Guardian veto, expressed as three modifier classes. None of that is
    /// built, and the governance specification that fixes its shape is still
    /// moving on [docs#98](https://github.com/ViFiLabs/protocol_design_docs/pull/98).
    ///
    /// So every function wearing this modifier is gated on the single
    /// constructor-set `i_governance` address as an MVP stand-in. Genesis uses
    /// the named Curator ladder from `Governance`; #46 adds its pending row,
    /// delay, execution window, and Guardian veto together. **Each function
    /// still wearing this modifier is expected to be re-gated** to its proper
    /// role and timelock class once that surface lands.
    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    /// @inheritdoc IViFiCore
    function unlock(bytes calldata data) external returns (bytes memory result) {
        _unlock();
        result = IUnlockCallback(msg.sender).unlockCallback(data);
        _lock();
    }

    /// @inheritdoc IViFiCore
    /// @dev Atomic genesis uses the direct door so every ledger identity is
    /// asserted once, after the configuration, rate, vault leg, and seed exist.
    function registerCurrency(DataTypes.RegistrationParams calldata p)
        external
        selfLock
        returns (bytes32 currencyId, address fiatProxy)
    {
        DataTypes.CoreStorage storage s = _coreStorage();
        s.roles.requireAtLeastCurator(i_governance);
        uint256 rwaScale = s._validateRegistration(p, i_usdc);

        // Poll before the first write: the gate call runs inside the open
        // session, and `_seedPool` assigns `xR` and `yF` rather than
        // accumulating, so the row must not be reachable until it is complete.
        (bool accepted, uint256 rate) = _pokeGate(p.oracleGate);
        require(accepted && rate != 0, Errors.LIFECYCLE__NoOpeningRate());

        // `register` hands back the row it wrote, so the remaining stages reuse
        // one mapping lookup instead of rehashing the key at each of them.
        DataTypes.VFE storage vfe = s.register(p, rwaScale);
        vfe.oR = rate;
        vfe.oRTimestamp = uint64(block.timestamp);
        // The opening print is a rate acceptance like any other: an indexer
        // following `Poked` would otherwise never see a currency's first rate.
        emit Poked(p.ccy, rate);

        uint256 buffer = Math.mulDiv(p.uVifi, p.zeta, 1e18);
        s.floatToHub(p.ccy, p.uVifi);
        if (buffer != 0) s.hubToHeadroom(p.ccy, buffer);
        Lifecycle._seedPool(vfe, p.ccy, p.uVifi - buffer);
        Lifecycle._initializeLBook(vfe);

        _touch(p.ccy);
        emit CurrencyRegistered(p.ccy, p.fiatProxy);
        return (p.ccy, p.fiatProxy);
    }

    /// @inheritdoc IViFiCore
    /// @dev Keeper entry through the direct door. Its P3 row is all-zero, so
    /// it does not touch the currency: the standing identities do not read the
    /// two repricing fields. Gate read failures hold last rather than reverting.
    /// @dev The one place the effect follows the interaction, because the value
    /// written is what the interaction returns. Two things make the inversion
    /// safe. `selfLock` is the guard FRE-PI asks for: `_unlock` reverts on a
    /// lock already open, so the gate cannot reenter this door. And the write
    /// cannot disturb the close that follows it, because `check` and
    /// `checkGlobal` never read either repricing field.
    ///
    /// The gate is not shut out of the core entirely, and does not need to be.
    /// A direct door holds the lock OPEN across the call, so every
    /// `onlyWhenUnlocked` verb is reachable for its duration. The close is
    /// what bounds that: the session cannot end with an unsettled delta, and
    /// every currency the gate touched is checked beside this one, so the gate
    /// can do only what any caller could have done in a session of its own.
    function poke(bytes32 ccy) external selfLock {
        _requireVFiat(ccy);

        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        (bool accepted, uint256 newRate) = _pokeGate(vfe.config.oracleGate);
        if (!accepted) return;

        vfe.oR = newRate;
        vfe.oRTimestamp = uint64(block.timestamp);
        emit Poked(ccy, newRate);
    }

    /// @dev Shared raw gate call. `poke` holds last on false; genesis has no
    /// last value and will reject the same result. Takes the address rather
    /// than the VFE so genesis can poll before its registration row exists.
    function _pokeGate(address oracleGate) internal returns (bool accepted, uint256 newRate) {
        bytes4 selector = IOracleGate.poke.selector;
        bool success;
        uint256 acceptedWord;
        assembly ("memory-safe") {
            let ptr := mload(0x40)
            mstore(ptr, selector)
            success := call(gas(), oracleGate, 0, ptr, 4, 0, 0)
            if and(success, eq(returndatasize(), 96)) {
                returndatacopy(ptr, 0, 64)
                acceptedWord := mload(ptr)
                newRate := mload(add(ptr, 0x20))
            }
            if iszero(eq(returndatasize(), 96)) { success := 0 }
        }

        // Read only the consumed words. A gate reason is observability data and
        // intentionally has no Core-side range validation.
        accepted = success && acceptedWord == 1;
    }

    function _checkUnlocked() internal view {
        require(Lock.isUnlocked(), Errors.VFC__CoreLocked());
    }

    function _unlock() internal {
        require(!Lock.isUnlocked(), Errors.VFC__AlreadyUnlocked());
        Lock.unlock();
    }

    /// @dev The close: the one checkpoint (spec 5.1, decision 2026-07-19): settled-close
    /// first - the identities are settlement-dependent, so they are asserted
    /// only over a fully settled session - then the standing identities run
    /// for every touched currency, the global seam runs once even for an empty
    /// set, the set clears, and the lock relocks.
    function _lock() internal {
        require(NonzeroDeltaCount.read() == 0, Errors.VFC__CurrencyNotSettled());
        DataTypes.CoreStorage storage s = _coreStorage();
        uint256 n = TouchedCurrencies.count();
        for (uint256 i = 0; i < n; i++) {
            s.check(TouchedCurrencies.at(i));
        }
        s.checkGlobal();
        TouchedCurrencies.clear();
        Lock.lock();
    }

    function _touch(bytes32 ccy) internal {
        TouchedCurrencies.add(ccy);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*           Flash accounting ( the delta ledger )            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The one write path into the transient deltas (spec 2.1), and the
    /// sole maintainer of the counter `_lock`'s close-assert reads. The clearing
    /// verbs (#27) and the primitives (#30+) reach them only through here.
    /// @dev v4's shape over the spec 6.4 derivation. The counter tracks
    /// nonzero-ness, not magnitude: a key already open accumulates without
    /// counting again.
    function _accountDelta(bytes32 key, int128 delta, address target) internal {
        if (delta == 0) return;
        (int256 previous, int256 newValue) = CurrencyDelta.applyDelta(key, target, delta);
        if (newValue == 0) {
            NonzeroDeltaCount.decrement();
        } else if (previous == 0) {
            NonzeroDeltaCount.increment();
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Primitives ( spec 3.1 - 3.5 )             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiCore
    /// @dev The wrapper around the CM 5.1 ledger row: the VARQ library owns the
    /// math and mutates the VFE, this owns everything session-shaped around it -
    /// the decimal boundary, the delta pair, the touched-set registration, and
    /// the log. The pause and termination gates land with #39 and #55.
    function expansion(bytes32 ccy, uint256 amountIn) external onlyWhenUnlocked returns (BalanceDelta) {
        _requireVFiat(ccy);

        // The ledger is 18d and the input is native: it up-scales here, at the
        // primitive's write boundary, and never inside settle/take (spec 6.6).
        Fiat outF = _coreStorage().expansion(ccy, MoneyLibrary.toDollars(amountIn, USDC_SCALE));
        uint256 amountOut = Fiat.unwrap(outF);

        // Deltas stay native, because settle reconciles against a real balance.
        // The caller owes the USDC it has not paid yet and is owed the vFiat it
        // has not taken yet; both clear before the session closes.
        int128 usdcLeg = -SafeCast.toInt128(amountIn);
        int128 fiatLeg = SafeCast.toInt128(amountOut);
        _accountDelta(_tokenKey(Currency.wrap(i_usdc)), usdcLeg, msg.sender);
        _accountDelta(ccy, fiatLeg, msg.sender);

        _touch(ccy);

        // Fires at the primitive, not at settlement (spec 4): the state
        // transition books here, and the settlement legs surface through the
        // 6909 stream and the token's own logs.
        emit Expansion(ccy, msg.sender, amountIn, amountOut);

        return toBalanceDelta(usdcLeg, fiatLeg);
    }

    /// @inheritdoc IViFiCore
    /// @dev The wrapper around the CM 5.2 exit row: the VARQ library owns the
    /// maths and mutates the VFE, this owns everything session-shaped around
    /// it - the decimal boundary, the delta pair, the touched-set
    /// registration, and the log. The pause and termination gates land with
    /// #39 and #55.
    function contraction(bytes32 ccy, uint256 amountIn) external onlyWhenUnlocked returns (BalanceDelta) {
        _requireVFiat(ccy);

        Dollars outU = _coreStorage().contraction(ccy, Fiat.wrap(amountIn));

        // The ledger is 18d and the payout is native: it floors here, at the
        // primitive's write boundary, and never inside take (spec 6.6). The
        // sub-scale residue would otherwise leave escrow with no claimant, so
        // it returns to the hub bucket, which keeps I1 whole (G-29).
        (uint256 nativeOut, Dollars residue) = MoneyLibrary.toNative(outU, USDC_SCALE);
        if (Dollars.unwrap(residue) != 0) {
            DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
            vfe.eU = vfe.eU + residue;
            vfe.hU = vfe.hU + residue;
        }

        // Deltas stay native, because take reconciles against a real balance.
        // The mirror of expansion: the caller owes the vFiat it has not burned
        // yet and is owed the USDC it has not taken yet.
        int128 fiatLeg = -SafeCast.toInt128(amountIn);
        int128 usdcLeg = SafeCast.toInt128(nativeOut);
        _accountDelta(ccy, fiatLeg, msg.sender);
        _accountDelta(_tokenKey(Currency.wrap(i_usdc)), usdcLeg, msg.sender);

        _touch(ccy);

        // Fires at the primitive, not at settlement (spec 4).
        emit Contraction(ccy, msg.sender, amountIn, nativeOut);

        return toBalanceDelta(usdcLeg, fiatLeg);
    }

    /// @inheritdoc IViFiCore
    /// @dev The SSAMM library prices the curve; this owns everything
    /// session-shaped around it - the book gate, the delta pair, the modality
    /// bookkeeping, the touched-set registration, and the log. The pause and
    /// termination gates land with #39 and #55.
    function swap(bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn)
        external
        onlyWhenUnlocked
        returns (BalanceDelta)
    {
        _requireVFiat(ccy);

        uint256 amountOut = _coreStorage().swap(ccy, wrapper, synToRwa, amountIn);

        // Deltas cross asset classes: vFiat keys by currency id, rwaFiat by
        // token address. Negative is owed by the caller, positive owed to it.
        // The book key names an rwaFiat ERC-20, so its delta lives in the
        // external-token domain: mask to the address, then key it as any token.
        bytes32 rwaKey = _tokenKey(Currency.wrap(_toAddress(wrapper)));
        int128 inLeg = -SafeCast.toInt128(amountIn);
        int128 outLeg = SafeCast.toInt128(amountOut);
        _accountDelta(synToRwa ? ccy : rwaKey, inLeg, msg.sender);
        _accountDelta(synToRwa ? rwaKey : ccy, outLeg, msg.sender);

        _touch(ccy);

        emit Swap(ccy, wrapper, synToRwa, amountIn, amountOut);

        // amount0 is the external leg, amount1 the vFiat leg (OQ-17).
        return synToRwa ? toBalanceDelta(outLeg, inLeg) : toBalanceDelta(inLeg, outLeg);
    }

    /// @inheritdoc IViFiCore
    /// @dev The SSAMM library prices the commitment and owns the book effects;
    /// this owns everything session-shaped around it - the branch gate, the
    /// delta pair, the touched-set registration, and the log. Only the positive
    /// branch exists: the matured release is #44, and it reverts until then
    /// rather than silently accepting a sign it cannot serve. The pause and
    /// termination gates land with #39 and #55.
    function modifyLiquidity(bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who)
        external
        onlyWhenUnlocked
        returns (BalanceDelta)
    {
        _requireVFiat(ccy);
        // A negative delta is the matured release (#44). Zero is not that: it
        // is a join for nothing, which the library names for what it is.
        require(sharesDelta >= 0, Errors.SSAMM__NotImplemented());

        // Price, then book: the library does not chain into itself, so the
        // order is visible here rather than buried one call down.
        uint256 shares = uint256(sharesDelta);
        (uint256 synAmt, uint256 rwaAmt) = _coreStorage().join(ccy, wrapper, shares);
        _coreStorage().credit(ccy, wrapper, who, shares, synAmt, rwaAmt);

        // The credit genesis does not share. Here the fiat arrives already
        // tokenized, from the depositor's own balance, so this books `wF` and
        // the settling `burn` removes it again - `W_F` comes out unmoved and I9
        // pairs the leaves. At genesis the fiat is minted into the position
        // rather than pulled from a holder, so that mint carries the credit and
        // repeating it here would double-count.
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.wF = vfe.wF + Fiat.wrap(synAmt);

        // Both legs are owed BY the depositor, so both deltas are negative and
        // no take exists: the shares mint as book entries, not as a payout
        // (spec 3.4). The rwa leg keys by token address, the vFiat leg by
        // currency id, as the swap's do.
        bytes32 rwaKey = _tokenKey(Currency.wrap(_toAddress(wrapper)));
        int128 fiatLeg = -SafeCast.toInt128(synAmt);
        int128 rwaLeg = -SafeCast.toInt128(rwaAmt);
        _accountDelta(ccy, fiatLeg, msg.sender);
        _accountDelta(rwaKey, rwaLeg, msg.sender);

        _touch(ccy);

        emit LiquidityModified(ccy, wrapper, who, sharesDelta);

        // amount0 is the external leg, amount1 the vFiat leg (OQ-17).
        return toBalanceDelta(rwaLeg, fiatLeg);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             Settlement ( delta clearing, spec 2.1 )        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev These verbs book the holdings aggregate (wF) directly rather than
    /// through the spec-5 ledger libraries: the spec places the clearing verbs
    /// as core functions over the inherited flash-accounting machinery, as on
    /// PoolManager (spec 5), and the write-map names the verb set itself as
    /// the writer family for the holdings pair (spec 8, fn. 3). The pair
    /// splits by layer on purpose: wF books here, at settlement only; wTknF
    /// books in the 6909 overrides, which intercept every mint/burn - fusing
    /// wF in there would corrupt I9 the day non-settlement burns land (the
    /// SSAMM leaf moves, #41, keep the aggregate still while leaves trade).

    /// @inheritdoc IViFiCore
    function sync(Currency currency) external {
        _requireExternal(currency);
        uint256 balance = currency.balanceOfSelf();
        CurrencyReserves.syncCurrencyAndReserves(currency, balance);
    }

    /// @inheritdoc IViFiCore
    function settle() external onlyWhenUnlocked returns (uint256 paid) {
        Currency currency = CurrencyReserves.getSyncedCurrency();
        require(!currency.isAddressZero(), Errors.VFC__TokenNotSynced());
        uint256 reservesBefore = CurrencyReserves.getSyncedReserves();
        paid = currency.balanceOfSelf() - reservesBefore;
        CurrencyReserves.resetCurrency();
        _accountDelta(_tokenKey(currency), SafeCast.toInt128(paid), msg.sender);
    }

    /// @inheritdoc IViFiCore
    function take(Currency currency, address to, uint256 amount) external onlyWhenUnlocked {
        _requireExternal(currency);
        unchecked {
            // negation safe: amount is non-negative and toInt128 bounds it
            _accountDelta(_tokenKey(currency), -SafeCast.toInt128(amount), msg.sender);
        }
        currency.transfer(to, amount);
    }

    /// @inheritdoc IViFiCore
    /// @dev Books wF down (wTknF mirrors in `_burn`) and touches the currency:
    /// the touched set builds per write, because a session can span currencies
    /// no entry point can enumerate upfront (#27 ruling).
    function burn(bytes32 ccy, address from, uint256 amount) external onlyWhenUnlocked {
        _requireVFiat(ccy);
        _accountDelta(ccy, SafeCast.toInt128(amount), msg.sender);
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.wF = vfe.wF - Fiat.wrap(amount);
        _touch(ccy);
        _burnFrom(from, uint256(ccy), amount);
    }

    /// @inheritdoc IViFiCore
    /// @dev Books wF up (wTknF mirrors in `_mint`) and touches the currency,
    /// as `burn`.
    function mint(bytes32 ccy, address to, uint256 amount) external onlyWhenUnlocked {
        _requireVFiat(ccy);
        unchecked {
            // negation safe: amount is non-negative and toInt128 bounds it
            _accountDelta(ccy, -SafeCast.toInt128(amount), msg.sender);
        }
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.wF = vfe.wF + Fiat.wrap(amount);
        _touch(ccy);
        _mint(to, uint256(ccy), amount);
    }

    /// @dev The external-token delta key: the address left-padded, high 96
    /// bits zero - disjoint from every versioned vFiat id (spec 6.4). #75
    /// types this boundary.
    function _tokenKey(Currency currency) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(Currency.unwrap(currency))));
    }

    /// @dev The inverse: a delta or book key masked back to its address
    /// payload. `DeltaResolver` carries the same pair router-side; the two
    /// belong in one shared home once #97 and #99 stop touching that file.
    function _toAddress(bytes32 key) internal pure returns (address) {
        return address(uint160(uint256(key)));
    }

    /// @dev Registration is the asset-class sentinel, not key shape: a currency
    /// id whose high 96 bits happen to be zero is address-shaped and a shape
    /// test would misfile it. An unregistered id has no VFE, so booking wF
    /// against one would write a ledger that does not exist.
    function _requireVFiat(bytes32 ccy) internal view {
        require(_coreStorage().vfes[ccy].config.fiatProxy != address(0), Errors.VFC__NotVFiat());
    }

    /// @dev The external side of the same wall: spec 2.1 strips the native
    /// paths, and a registered vFiat id clears by burn/mint, never by transfer.
    /// `settle` needs no such guard - its currency can only have arrived
    /// through `sync`, which already refused both.
    function _requireExternal(Currency currency) internal view {
        require(!currency.isAddressZero(), Errors.VFC__NotExternalToken());
        require(_coreStorage().vfes[_tokenKey(currency)].config.fiatProxy == address(0), Errors.VFC__NotExternalToken());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*        Capital and keeper operations ( spec 3.7 )          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiCore
    /// @dev The first direct-door entry (spec 5.1): it takes the lock itself
    /// and leaves through the same close-assert every session does, which is
    /// what puts I1-I5 over a ladder that writes `S_U`, `E_U`, and both pool
    /// legs across every VFE at once. No gate: the keeper class is
    /// permissionless, and the pause and termination gates land with #39/#54.
    ///
    /// The whole registry is touched rather than only what moved. A mark that
    /// books is protocol-wide by construction - the spread is over every VFE -
    /// and a mark that books nothing costs a few transient words to prove it
    /// left the identities standing. The alternative, threading a touched set
    /// out of the library, would make the assertion depend on the library
    /// having reported honestly, which is the one thing a checkpoint may not
    /// assume.
    function mark(address adapter) external selfLock {
        DataTypes.CoreStorage storage s = _coreStorage();

        // The custody read is the core's own balance; the adapter half of
        // `value(AUM)` is summed inside, through the AYCRead boundary. Native
        // 6d crosses to the ledger's 18d inside the library, at its writes.
        int256 y = s.mark(adapter, Currency.wrap(i_usdc).balanceOfSelf(), USDC_SCALE);

        uint256 len = s.currencyIds.length;
        for (uint256 i = 0; i < len; i++) {
            _touch(s.currencyIds[i]);
        }

        emit Marked(adapter, y);
    }

    /// @inheritdoc IViFiCore
    /// @dev The P5 row touches one VFE only. `selfLock` moves the invariant
    /// check to lock close, after the row is complete.
    function vent(bytes32 ccy) external selfLock {
        _requireVFiat(ccy);
        uint256 e = _coreStorage().vent(ccy);
        _touch(ccy);
        emit Vented(ccy, e);
    }

    /// @inheritdoc IViFiCore
    function reallocate(DataTypes.Reallocation[] calldata moves) external selfLock {
        DataTypes.CoreStorage storage s = _coreStorage();
        uint256 len = moves.length;
        require(len != 0, Errors.VFC__EmptyReallocation());

        for (uint256 i = 0; i < len; i++) {
            DataTypes.Reallocation calldata move = moves[i];
            _requireActiveVFiat(move.ccy);
            _requireNotPaused(move.ccy);

            uint256 executed = s.reallocateGated(move, i_governance);

            _touch(move.ccy);
            emit Reallocated(move.ccy, move.passage, executed);
        }
    }

    function _requireActiveVFiat(bytes32 ccy) internal view {
        _requireVFiat(ccy);
        require(_coreStorage().vfes[ccy].status == DataTypes.Status.Active, Errors.VFC__CurrencyNotActive(ccy));
    }

    /// @dev Empty until #120 lands the pause storage. The per-move call site is
    /// live now so no passage can bypass the gate later.
    function _requireNotPaused(bytes32) internal view {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiCore
    function nav() external view returns (Dollars) {
        return _coreStorage().nav();
    }

    /// @inheritdoc IViFiCore
    /// @dev PROVISIONAL in two independent ways, and a reviewer should weigh
    /// them separately. **The gate** is `onlyGovernance`, whose own NatSpec
    /// records that it stands in for the Curator-plus-timelock-plus-veto shape
    /// spec 2.4 calls for; this function is expected to be re-gated when the
    /// governance specification lands on
    /// [docs#98](https://github.com/ViFiLabs/protocol_design_docs/pull/98).
    /// **The registry** it appends to is a separate open decision on #81, which
    /// weighs the stored array against a caller-supplied list and against a
    /// running aggregate needing no registry at all. This exists so the core
    /// reaches its adapters and the join is testable, not because either shape
    /// is settled.
    function listAdapter(address adapter, DataTypes.AdmissionParams calldata params) external onlyGovernance {
        _coreStorage().list(adapter, params);

        emit AdapterListed(adapter, params);
    }

    /// @inheritdoc IViFiCore
    /// @dev The term I7 will sum against `USDC.balanceOf(core)` (spec 3.8).
    /// Reads every admitted adapter through the `AYCRead` boundary, so one
    /// reverting or gas-heavy adapter contributes nothing instead of reverting
    /// the sum, and reports how many did not answer rather than hiding them.
    /// What I7 should do with a non-zero `unreadable` is #81's ruling; this
    /// surfaces the fact and takes no position.
    function aycCustodyValuation() external view returns (uint256 total, uint256 unreadable) {
        return _coreStorage().custodyValuation();
    }

    /// @dev The `onlyGovernance` check, split out per AGENTS 6 so the modifier
    /// costs one jump rather than an inlined body at every site. Provisional
    /// with the modifier; see its NatSpec.
    function _onlyGovernance() internal view {
        require(msg.sender == i_governance, Errors.VFC__NotGovernance());
    }

    function governance() external view returns (address) {
        return i_governance;
    }

    /// @inheritdoc IViFiCore
    function usdc() external view returns (address) {
        return i_usdc;
    }
}
