// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {MAX_ALPHA_BPS} from "src/interfaces/core/IRent.sol";
import {ssAMMHook, SSAMM_MIN_COMMITMENT_LOCK, SSAMM_MAX_COMMITMENT_LOCK} from "src/hooks/ssAMMHook.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {vpAMMHook} from "src/hooks/vpAMMHook.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {Errors} from "src/utils/Errors.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ViFiFactoryStorage} from "src/ViFiFactoryStorage.sol";

/// @notice Builds a currency: deploys its two token legs, opens and prices its pools, then hands it to
/// MetaVifi, which keeps custody. Nothing here ever holds a token.
/// @dev v4-core's Currency is aliased to V4Currency because DataTypes.Currency, the registry entry this
/// file builds, shares the name.
contract ViFiFactory is ViFiFactoryStorage {
    /// @notice The three genesis inputs (provision, premium, buffer) plus the per-currency wiring. The
    /// Issuer's share of the provision is fixed in GenesisMath.
    struct CurrencyParams {
        string currencyName; // e.g. "NGN": names both legs and keys the registry id
        address rwaFiat; // the ssAMM's counter leg
        address rateSource; // supplies the oracle rate
        address issuer; // funds the genesis USDC stake and rwaFiat leg, owns the genesis Guarantor shares
        uint256 provision; // genesis provision, USDC 6 dp: 90% from MetaVifi's float, 10% from the Issuer
        uint256 premium; // the vpAMM's opening price, fiat per redemption token, WAD; nonzero
        uint256 buffer; // genesis buffer share, a WAD fraction below 1
        uint256 gamma; // the fee rate, a WAD fraction, at most the factory's ceiling
        uint256 thetaMin; // the initial theta floor, a WAD fraction of the genesis D, within the core's bounds
        uint256 alphaBps; // the vault's share of the fee, bps; the Guarantors get the rest
        uint256 ssammA; // ssAMM amplification
        uint256 ssammFee; // ssAMM fee; must be zero
        address ssammHook; // the caller-mined ssAMMHook this currency's ssAMM binds to
        address varqHook; // the caller-mined VARQHook this currency's VARQ pool binds to
        uint24 vpammFee; // must be zero
        int24 vpammTickSpacing;
    }

    /// @notice createCurrency was called by an address other than the core's bound keeper.
    error NotKeeper();
    /// @notice The ssAMM hook's commitment lock is under the one-day minimum.
    error CommitmentLockTooShort(uint256 commitmentLock);
    error HookPermissionsMismatch(address hook, uint160 flags, uint160 expected);
    error AmplificationOutOfRange(uint256 a);
    error ssAMMFeeUnsupported(uint256 fee);
    error vpAMMFeeUnsupported(uint24 fee);
    error FeeRateOutOfRange(uint256 gamma);

    /// @notice The maxGamma_ constructor argument is zero or above MAX_GAMMA.
    /// @dev A currency may charge no fee, but a factory with a zero ceiling could never admit one that does,
    /// and zero is what a missing config key parses to.
    error FeeCeilingOutOfRange(uint256 maxGamma);
    error AlphaShareOutOfRange(uint256 alphaBps);
    /// @notice The vpAMM door was built for a different core, so it would refuse this core's
    /// genesis depth and every vpAMM swap.
    error vpAMMHookCoreMismatch(address hook, address hookCore, address core);
    /// @notice The VARQ hook was built for a core other than this factory's.
    error VARQHookCoreMismatch(address hook, address hookCore, address core);
    /// @notice The VARQ hook was built for a USDC other than the core's.
    error VARQHookUsdcMismatch(address hook, address hookUsdc, address usdc);

    uint256 internal constant Q192 = 1 << 192;
    uint256 internal constant FT_UNIT = 1e18; // one whole FT; FT is 18 dp

    // The ssAMM amplification must be above zero and below this, the bound Curve's stableswap-ng
    // pool enforces on ramp_A. It is checked where the operator's value enters, and keeps
    // ssAMMMath.d in range.
    uint256 internal constant MAX_SSAMM_A = 1_000_000;

    // The fee-rate ceiling, 5%. It must never exceed WAD: a fee above the whole input underflows
    // in MintLib.mint, and every expansion of that currency would revert.
    uint256 internal constant MAX_GAMMA = 5e16;

    // The ssAMM pool key's two inert fields: the hook custodies both reserves and beforeSwap
    // returns a full BeforeSwapDelta, so v4 never charges its own fee or uses the tick spacing.
    uint24 internal constant SSAMM_POOL_FEE = 0;
    int24 internal constant SSAMM_TICK_SPACING = 1;

    // The five permission bits a BaseCustomCurve hook must encode in its own address, read off
    // BaseCustomCurve.getHookPermissions. Exact equality, not a subset: v4 dispatches on these
    // bits, so a spare bit calls a callback BaseHook answers with HookNotImplemented.
    uint160 internal constant SSAMM_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    // The four bits VARQHook.getHookPermissions declares: beforeInitialize (bind the pool),
    // beforeAddLiquidity (refuse tick liquidity), beforeSwap and beforeSwapReturnDelta (run
    // expansion or contraction and return the trade). Exact equality, as for SSAMM_HOOK_FLAGS.
    uint160 internal constant VARQ_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    // The four bits vpAMMHook.getHookPermissions declares: beforeInitialize admits this
    // factory alone, beforeAddLiquidity and beforeSwap admit the core alone, and beforeDonate
    // refuses everyone. Exact equality, as for SSAMM_HOOK_FLAGS.
    uint160 internal constant VPAMM_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );

    // The data contract `attestHook` reads the ssAMM hook's creation code from holds one STOP byte, then the
    // code, so nothing can ever run it. Its own initcode is a header of 10 bytes (PUSH2 size, DUP1, PUSH1
    // header length, PUSH0, CODECOPY, PUSH0, RETURN) followed by that runtime.
    uint8 internal constant DATA_INITCODE_HEADER_LENGTH = 10;
    uint256 internal constant DATA_STOP_LENGTH = 1;

    // The VARQ pool key's inert fields. Gamma is charged inside expansion and contraction, so
    // the pool fee is zero, and the pool holds no tick liquidity to quantise.
    uint24 internal constant VARQ_POOL_FEE = 0;
    int24 internal constant VARQ_TICK_SPACING = 1;

    /// @notice The core this factory registers into. Public so a deploy script can mine a VARQHook, whose
    /// constructor names the core, from the factory address alone.
    MetaVifi public immutable meta;
    IPoolManager internal immutable poolManager;

    /// @notice The fee-rate ceiling this deployment admits at registration, WAD, at most MAX_GAMMA.
    /// @dev Fixed at construction. Retuning it means a new factory, which holds no custody or state to strand.
    uint256 internal immutable i_maxGamma;

    /// @notice The vpAMM hook every currency's vpAMM names. One hook serves every currency, since it holds
    /// no per-pool state. MetaVifi.registerCurrency reads it here and refuses a vpAMM key naming any other.
    address public immutable vpammHook;

    address internal immutable i_oracleGate;

    /// @dev The ssAMM hook's creation code sits in a data contract rather than in this contract's runtime,
    /// which it would not fit. `attestHook` reads it back.
    address internal immutable i_ssammCodeStore;

    /// @dev The hash of the VARQ hook's initcode for this core. Its constructor arguments are the same for
    /// every currency, so the hash is taken once.
    bytes32 internal immutable i_varqInitcodeHash;

    /// @dev The PoolManager is read off MetaVifi rather than passed in, so the factory cannot open a pool
    /// on a PoolManager the core does not use, where navL could not see it.
    /// @dev Each ssAMM and VARQ hook binds one pool, so each currency supplies its own, mined off-chain;
    /// _checkHookPermissions checks their shape at registration. The vpAMM hook serves every currency, so
    /// it is taken and checked once here. It is mined against the core's address, so the core deploys
    /// first, the hook second and this factory third.
    constructor(MetaVifi meta_, uint256 maxGamma_, address vpammHook_, address _oracleGate) {
        require(_oracleGate.code.length != 0, Errors.Factory__OracleGateRequired());
        if (maxGamma_ == 0 || maxGamma_ > MAX_GAMMA) revert FeeCeilingOutOfRange(maxGamma_);
        _checkHookPermissions(vpammHook_, VPAMM_HOOK_FLAGS);
        address doorCore = vpAMMHook(vpammHook_).metaVifi();
        if (doorCore != address(meta_)) revert vpAMMHookCoreMismatch(vpammHook_, doorCore, address(meta_));
        meta = meta_;
        poolManager = meta_.poolManager();
        i_maxGamma = maxGamma_;
        vpammHook = vpammHook_;
        i_oracleGate = _oracleGate;
        i_varqInitcodeHash = keccak256(
            abi.encodePacked(
                type(VARQHook).creationCode,
                abi.encode(address(meta_.poolManager()), address(meta_), address(meta_.usdc()))
            )
        );
        i_ssammCodeStore = _storeCode(type(ssAMMHook).creationCode);
    }

    /// @notice Records that `hook` is the first-party ssAMM or VARQ hook code this factory builds against.
    /// @dev Anyone may call. A CREATE2 address commits to the creation code and the constructor arguments, so
    /// recomputing it from this build's own code shows that the hook is first-party code. The hook's getters
    /// are never taken as proof of its code. A VARQ hook is built with this factory's pool manager, core and
    /// USDC. An ssAMM hook is built with the pool manager, its amplification and its commitment lock, which
    /// are read off the hook: a hook that misreports either lands at another address and is refused.
    /// createCurrency admits an ssAMM or VARQ hook only after this call.
    /// @param hook The hook to record.
    /// @param deployer The address that sent the CREATE2 create: the CREATE2 proxy in a broadcast.
    /// @param salt The CREATE2 salt.
    function attestHook(address hook, address deployer, bytes32 salt) external {
        require(hook.code.length != 0, Errors.Factory__HookNotFirstParty(hook));
        uint160 flags = uint160(hook) & Hooks.ALL_HOOK_MASK;
        bytes32 initcodeHash;
        if (flags == SSAMM_HOOK_FLAGS) {
            initcodeHash = _ssammInitcodeHash(ssAMMHook(hook).amplification(), ssAMMHook(hook).commitmentLock());
        } else if (flags == VARQ_HOOK_FLAGS) {
            initcodeHash = i_varqInitcodeHash;
        } else {
            revert Errors.Factory__HookNotFirstParty(hook);
        }
        require(Create2.computeAddress(salt, initcodeHash, deployer) == hook, Errors.Factory__HookNotFirstParty(hook));
        isFirstPartyHook[hook] = true;
    }

    /// @notice Builds one currency and registers it in the core.
    /// @dev Only the core's bound keeper may call, because genesis mints the core's vpAMM position inside a
    /// PoolManager lock; VifiKeeper.createCurrency opens that lock and carries the Curator gate. Not
    /// once-only: MetaVifi.registerCurrency refuses a reused id.
    /// @dev Both legs' token names and symbols come from currencyName: for "NGN" the fiat leg is FT-NGN /
    /// NGNV and the reserve leg RT-NGN / rNGNV. The registry id is the hash of currencyName, so a successor
    /// currency over the same fiat needs a new name.
    /// @dev Every parameter and hook is checked, and the genesis computed, before any token or pool is
    /// created. ssammFee and vpammFee must be zero: the ssAMM hook never collects a curve fee, and the
    /// exit maths assumes a fee-free vpAMM. The protocol's fee is gamma, split with alphaBps; their bounds
    /// keep the fee arithmetic from underflowing. alphaBps may be anywhere from 0 to 10_000.
    /// @dev The ssAMM hook's amplification must equal ssammA, the value the Issuer signs, because the curve
    /// runs on the hook's own.
    /// @dev The hook's commitment lock must lie between one day and 90 days, both inclusive.
    /// @dev Both hooks must have been recorded by attestHook, so a hook that only reports the right address
    /// bits and getters is refused.
    /// @dev rwaFiat is not checked against USDC on purpose: USDC is never a currency's rwaFiat.
    function createCurrency(CurrencyParams calldata p) external returns (bytes32 id) {
        if (msg.sender != meta.keeper()) revert NotKeeper();
        require(p.rateSource == i_oracleGate, Errors.Factory__OracleGateRequired());
        if (p.ssammA == 0 || p.ssammA >= MAX_SSAMM_A) revert AmplificationOutOfRange(p.ssammA);
        if (p.ssammFee != 0) revert ssAMMFeeUnsupported(p.ssammFee);
        if (p.vpammFee != 0) revert vpAMMFeeUnsupported(p.vpammFee);
        if (p.gamma > i_maxGamma) revert FeeRateOutOfRange(p.gamma);
        if (p.alphaBps > MAX_ALPHA_BPS) revert AlphaShareOutOfRange(p.alphaBps);
        _checkHookPermissions(p.ssammHook, SSAMM_HOOK_FLAGS);
        _checkHookPermissions(p.varqHook, VARQ_HOOK_FLAGS);
        _checkVARQHookCore(p.varqHook);
        uint256 tau = ssAMMHook(p.ssammHook).commitmentLock();
        // The bounds are this build's constants, never read off the hook: a hook reporting its own
        // bounds could report any bounds.
        if (tau < SSAMM_MIN_COMMITMENT_LOCK) revert CommitmentLockTooShort(tau);
        require(tau <= SSAMM_MAX_COMMITMENT_LOCK, Errors.Factory__CommitmentLockTooLong(tau));
        _checkHookAmplification(p.ssammHook, p.ssammA);
        require(isFirstPartyHook[p.ssammHook], Errors.Factory__HookNotFirstParty(p.ssammHook));
        require(isFirstPartyHook[p.varqHook], Errors.Factory__HookNotFirstParty(p.varqHook));

        id = keccak256(bytes(p.currencyName));
        // registerCurrency and bindProofRequest are separate Curator calls, so a fresh nonzero rate
        // proves only the first; a currency goes live only once its proof request is bound as well.
        uint256 oR = IRateSource(i_oracleGate).rate(id);
        require(oR != 0 && !IRateSource(i_oracleGate).isStale(id), Errors.Factory__OracleGateRequired());
        require(IOracleGate(i_oracleGate).isBound(id), Errors.Factory__ProofRequestUnbound());
        GenesisMath.Genesis memory g = GenesisMath.construct(p.provision * USDC_TO_WAD, oR, p.premium, p.buffer);

        // The registration is built in the memory struct it is handed, never in separate locals:
        // the optimizer-off build forge coverage compiles is one stack slot too deep otherwise.
        // Minting is gated to MetaVifi, not this factory: the core mints the genesis supply.
        DataTypes.Currency memory c;
        c.ft = new FT(string.concat("FT-", p.currencyName), string.concat(p.currencyName, "V"), address(meta));
        c.rt = new RT(string.concat("RT-", p.currencyName), string.concat("r", p.currencyName, "V"), address(meta));

        c.ssammKey = _openssAMM(p, address(c.ft));
        (c.vpammKey, c.ftIsCurrency0) = _openvpAMM(p, address(c.ft), address(c.rt));
        c.varqKey = _openVARQ(p.varqHook, address(c.ft), oR);

        c.rateSource = IRateSource(i_oracleGate);
        c.rwaFiat = p.rwaFiat;
        c.issuer = p.issuer;
        c.provision = p.provision;
        c.premium = p.premium;
        c.buffer = p.buffer;
        c.gamma = p.gamma;
        c.alphaBps = p.alphaBps;
        c.genesisOr = oR;

        VARQHook(p.varqHook).bind(id);
        // The hook learns its core and its id here, before any share can move: it checkpoints rent
        // debt against the core's accumulator, and an unbound hook refuses a share change. Binding
        // here keeps the mined CREATE2 address a function of its amplification alone.
        ssAMMHook(address(p.ssammHook)).bindCurrency(address(meta), id);

        _register(id, c, g, p.thetaMin);
    }

    /// @dev Sends the registration to the core. Split out so createCurrency's frame is not holding the
    /// tokens, the pool keys and the genesis while the arguments are ABI-encoded: the optimizer-off build
    /// forge coverage compiles runs out of stack otherwise.
    function _register(bytes32 id, DataTypes.Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin)
        private
    {
        meta.registerCurrency(id, c, g, thetaMin);
    }

    /// @notice The OracleGate pinned for every currency admitted by this factory.
    function oracleGate() public view returns (address) {
        return i_oracleGate;
    }

    /// @notice The genesis seed of the currency's ssAMM: the Issuer's genesis fiat and the rwaFiat that pairs
    /// it 1:1 by value. VifiKeeper.createCurrency reads it inside the lock that registered the currency and
    /// deposits both into the ssAMM as the Issuer's genesis Guarantor shares.
    /// @dev Computed from the registered params and the oracle rate recorded at genesis, not the live rate, so
    /// it matches what registerCurrency minted. The rwaFiat scale is the one the hook froze at initialize and
    /// scales its reserves by, not a fresh decimals() read. The rwaFiat leg rounds up, so the Issuer never
    /// pairs the fiat with less rwaFiat than its value.
    /// @param id The registered currency.
    /// @return wF The Issuer's genesis fiat, WAD, held by the core until the seed.
    /// @return rwaAmount The rwaFiat that pairs it, in the token's own decimals.
    function seedAmounts(bytes32 id) external view returns (uint256 wF, uint256 rwaAmount) {
        DataTypes.Currency memory c = meta.currency(id);
        wF = GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).wF;
        bool ftIsCurrency0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
        (uint256 scale0, uint256 scale1) = ssAMMHook(address(c.ssammKey.hooks)).wadScales();
        rwaAmount = Math.ceilDiv(wF, ftIsCurrency0 ? scale1 : scale0);
    }

    /// @dev Opens the FT/rwaFiat ssAMM as a Uniswap v4 pool priced by the ssAMM hook, so one router can
    /// chain a swap across a currency's pools.
    /// @dev Coin order is discovered from the two addresses, never assumed: v4 requires currency0 below
    /// currency1, the FT's address depends on the deploy nonce, and the hook takes every amount in that order.
    /// @dev initialize is the configuration: the hook binds this key and freezes both legs' decimal scales in
    /// its beforeInitialize. A hook already bound to another pool refuses, so a currency never opens on a hook
    /// someone else bound. The price is computed before initialize freezes the scales, which is why it reads
    /// wadScale rather than the frozen pair.
    function _openssAMM(CurrencyParams calldata p, address ft) internal returns (PoolKey memory key) {
        (V4Currency c0, V4Currency c1) = p.rwaFiat < ft
            ? (V4Currency.wrap(p.rwaFiat), V4Currency.wrap(ft))
            : (V4Currency.wrap(ft), V4Currency.wrap(p.rwaFiat));
        key = PoolKey({
            currency0: c0,
            currency1: c1,
            fee: SSAMM_POOL_FEE,
            tickSpacing: SSAMM_TICK_SPACING,
            hooks: IHooks(p.ssammHook)
        });
        bool ftIsCurrency0 = V4Currency.unwrap(c0) == ft;
        poolManager.initialize(key, _ssammParityPriceX96(p.ssammHook, ftIsCurrency0 ? c1 : c0, ftIsCurrency0));
    }

    /// @dev Opens the RT/FT vpAMM as a v4 pool behind the vpAMM hook, at the premium: the price genesis seeds
    /// its reserves at. Opening at the oracle rate would misvalue the core's marks.
    function _openvpAMM(CurrencyParams calldata p, address ft, address rt)
        internal
        returns (PoolKey memory key, bool ftIsCurrency0)
    {
        // v4 requires currency0 < currency1 by address, so which token sorts first is discovered
        // here, never assumed. Every price read branches on it; backwards quotes the reciprocal.
        (V4Currency c0, V4Currency c1) =
            rt < ft ? (V4Currency.wrap(rt), V4Currency.wrap(ft)) : (V4Currency.wrap(ft), V4Currency.wrap(rt));
        ftIsCurrency0 = V4Currency.unwrap(c0) == ft;
        key = PoolKey({
            currency0: c0, currency1: c1, fee: p.vpammFee, tickSpacing: p.vpammTickSpacing, hooks: IHooks(vpammHook)
        });
        poolManager.initialize(key, _sqrtPriceX96(p.premium, ftIsCurrency0));
    }

    /// @dev The VARQ hook names its core and USDC in its constructor, so a hook mined for another
    /// deployment has the right bits and still the wrong books. This mirrors the door's check in the
    /// constructor: the hook must name this factory's core and the core's USDC.
    function _checkVARQHookCore(address varqHook) internal view {
        address hookCore = address(VARQHook(varqHook).metaVifi());
        if (hookCore != address(meta)) revert VARQHookCoreMismatch(varqHook, hookCore, address(meta));
        address hookUsdc = address(VARQHook(varqHook).usdc());
        address coreUsdc = address(meta.usdc());
        if (hookUsdc != coreUsdc) revert VARQHookUsdcMismatch(varqHook, hookUsdc, coreUsdc);
    }

    /// @dev Opens the VARQ pool: USDC against the FT, no fee, no liquidity, priced by the VARQ hook, which runs
    /// expansion or contraction on every swap. Coin order is discovered from the two addresses, as on the
    /// other pools. initialize runs the hook's beforeInitialize, which binds this key and refuses a second.
    /// @dev The opening price is cosmetic: the hook prices every swap, so it is never read. It is value parity
    /// at the genesis oracle rate so an explorer shows a sane quote.
    function _openVARQ(address varqHook, address ft, uint256 oR) internal returns (PoolKey memory key) {
        address usdc = address(meta.usdc());
        bool usdcIsCurrency0 = usdc < ft;
        (V4Currency c0, V4Currency c1) = usdcIsCurrency0
            ? (V4Currency.wrap(usdc), V4Currency.wrap(ft))
            : (V4Currency.wrap(ft), V4Currency.wrap(usdc));
        key = PoolKey({
            currency0: c0, currency1: c1, fee: VARQ_POOL_FEE, tickSpacing: VARQ_TICK_SPACING, hooks: IHooks(varqHook)
        });
        poolManager.initialize(key, usdcIsCurrency0 ? _sqrtRatioX96(oR, 1e6) : _sqrtRatioX96(1e6, oR));
    }

    /// @dev A WAD rate as a v4 sqrt price. v4 prices amount1 per amount0 in raw units; FT and RT are both
    /// 18 dp, so no decimal correction is needed. With FT as currency0 the pool quotes RT per FT, the
    /// inverse of the rate; otherwise FT per RT, the rate itself.
    function _sqrtPriceX96(uint256 rate, bool ftIsCurrency0) internal pure returns (uint160) {
        return ftIsCurrency0 ? _sqrtRatioX96(1e18, rate) : _sqrtRatioX96(rate, 1e18);
    }

    /// @dev The ratio num over den as a v4 sqrt price. mulDiv carries the 512-bit intermediate, and the
    /// square root of a uint256 is below 2**128, so the uint160 cast cannot truncate. Each caller passes the
    /// ratio already the right way up for its own token order.
    function _sqrtRatioX96(uint256 num, uint256 den) internal pure returns (uint160) {
        // forge-lint: disable-next-line(unsafe-typecast) , Math.sqrt of a uint256 is below 2**128, so the uint160 cast cannot truncate (see the @dev above)
        return uint160(Math.sqrt(Math.mulDiv(num, Q192, den)));
    }

    /// @dev The ssAMM's opening price: one whole FT for one whole fiat unit. v4 prices in raw units and the
    /// legs' decimals differ, so the price corrects for the gap; 1 << 96 would be off by the whole gap.
    /// @dev The fiat leg's scale comes from the hook, the same scale it applies to its reserves, so the
    /// opening price and the curve agree. It reads wadScale, not the frozen wadScales pair: this price is an
    /// argument to initialize, which is what freezes the pair, so the pair still reads zero here.
    /// @dev wadScale refuses a fiat leg wider than 18 decimals by name, so the scale divides FT_UNIT exactly
    /// and is at least 1, and the result stays inside v4's price bounds.
    function _ssammParityPriceX96(address hook, V4Currency fiatLeg, bool ftIsCurrency0)
        internal
        view
        returns (uint160)
    {
        uint256 fiatUnit = FT_UNIT / ssAMMHook(hook).wadScale(fiatLeg);
        return ftIsCurrency0 ? _sqrtRatioX96(fiatUnit, FT_UNIT) : _sqrtRatioX96(FT_UNIT, fiatUnit);
    }

    /// @dev Checks a caller-supplied hook's permission bits, the low bits of its address, exactly as v4 reads
    /// them, and refuses anything but the expected set. This also refuses address(0), which v4 would accept
    /// as a plain pool with no hook.
    /// @dev It catches a mistake, not a hostile hook: any contract mined to the same bits passes. attestHook is
    /// what refuses a hook that is not first-party code. MetaVifi.registerCurrency then makes the hook confirm
    /// the key it is bound to.
    function _checkHookPermissions(address hook, uint160 expected) internal pure {
        uint160 flags = uint160(hook) & Hooks.ALL_HOOK_MASK;
        if (flags != expected) revert HookPermissionsMismatch(hook, flags, expected);
    }

    /// @dev The curve runs on the hook's own amplification, so the value the factory range-checks and the
    /// Issuer signs has to be that one. It reads the hook's own getter and catches an operator's mistake;
    /// attestHook is what ties the getter to first-party code.
    function _checkHookAmplification(address hook, uint256 signed) internal view {
        uint256 hookA = ssAMMHook(hook).amplification();
        if (hookA != signed) revert Errors.Factory__AmplificationMismatch(signed, hookA);
    }

    /// @dev The hash of the ssAMM hook's initcode for amplification `a` and commitment lock `tau`: the creation
    /// code in the data contract, then the three constructor arguments.
    function _ssammInitcodeHash(uint256 a, uint256 tau) private view returns (bytes32) {
        address store = i_ssammCodeStore;
        uint256 skip = DATA_STOP_LENGTH;
        uint256 size = store.code.length - skip;
        bytes memory creation = new bytes(size);
        assembly ("memory-safe") {
            extcodecopy(store, add(creation, 0x20), skip, size)
        }
        return keccak256(abi.encodePacked(creation, abi.encode(address(poolManager), a, tau)));
    }

    /// @dev Stores `code` behind a STOP byte as the runtime of a new contract and returns its address.
    function _storeCode(bytes memory code) private returns (address store) {
        // The hook's creation code is far below 64 KiB, so the length fits the uint16 the header pushes.
        // forge-lint: disable-next-line(unsafe-typecast) , the length is a compile-time constant of the hook's build
        bytes memory initcode = abi.encodePacked(
            hex"61",
            uint16(code.length + DATA_STOP_LENGTH),
            hex"8060",
            DATA_INITCODE_HEADER_LENGTH,
            hex"5f395ff3",
            hex"00",
            code
        );
        assembly ("memory-safe") {
            store := create(0, add(initcode, 0x20), mload(initcode))
        }
    }
}
