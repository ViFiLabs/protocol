// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ssAMMHook, SSAMM_MIN_COMMITMENT_LOCK} from "src/hooks/ssAMMHook.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {vpAMMHook} from "src/hooks/vpAMMHook.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";

/// @notice Currency construction: deploys a currency's two
/// legs, opens and prices both of its pools, then hands the whole thing to `MetaVifi`,
/// which keeps custody. Nothing here ever holds a token.
/// @dev v4-core's `Currency` is aliased to `V4Currency` because `MetaVifi.Currency` — the
/// registry entry this file builds — is also named in it, the same aliasing `MetaVifi.sol`
/// uses for the same collision.
contract ViFiFactory {
    /// @notice Genesis' three degrees of freedom (`Delta^gen_U`, `I_R`, `zeta`) plus the
    /// per-currency wiring. `iota = 0.1` is canon's and lives in `GenesisMath`.
    struct CurrencyParams {
        string code; // "NGN" -- the fiat code, and the whole of both legs' identity
        address rwaFiat; // the ssAMM's counter leg
        address rateSource; // supplies O_R
        address issuer; // funds the genesis rwaFiat leg and owns the genesis Guarantor shares (D116)
        uint256 provision; // Delta^gen_U, USDC 6 dp, drawn from MetaVifi's float
        uint256 premium; // I_R, WAD, strictly > 0
        uint256 buffer; // zeta, WAD fraction in [0, 1)
        uint256 gamma; // the fee rate, WAD fraction in [0, 1]
        uint256 thetaMin; // this currency's own exit-depth floor, WAD; bounded by [termination]
        uint256 alphaBps; // alpha, the vault's share of the fee, bps; beta = 1 - alpha
        uint256 ssammA; // A^ss
        uint256 ssammFee; // f^ss
        address ssammHook; // the caller-mined ssAMMHook this currency's ssAMM binds to
        address varqHook; // the caller-mined VARQHook this currency's VARQ pool binds to (D107)
        uint24 vpammFee;
        int24 vpammTickSpacing;
    }

    /// @notice `VifiGovernance` does not admit `caller` at `selector`. Canon puts admission with
    /// the Curator; this is its refusal.
    /// @dev THE SHAPE IS `MetaVifi.NotAuthorized`'s AND THE TWO ARE DELIBERATELY SEPARATE ERRORS.
    /// They are thrown by different contracts about different role mappings, and a caller that
    /// caught one selector for both would be unable to tell a factory misconfiguration from a
    /// core one -- the factory's table is bound by `bindFactory`, the core's by `bindMetaVifi`,
    /// and either can be wired without the other.
    error NotAuthorized(address caller, bytes4 selector);
    error ZeroRwaLeg();
    /// @notice The ssAMM hook's commitment lock `tau` is under canon's one-day floor
    /// (`core-maths.md:514`), so its Guarantors would not be committed at all (D117).
    error CommitmentLockTooShort(uint256 commitmentLock);
    error HookPermissionsMismatch(address hook, uint160 flags, uint160 expected);
    error AmplificationOutOfRange(uint256 a);
    error ssAMMFeeUnsupported(uint256 fee);
    error vpAMMFeeUnsupported(uint24 fee);
    error FeeRateOutOfRange(uint256 gamma);

    /// @notice The `maxGamma_` constructor argument is zero or past the compiled `MAX_GAMMA`.
    /// @notice ZERO IS REFUSED THOUGH `gamma = 0` IS NOT, and the two are different statements.
    /// A currency registered at `gamma = 0` charges no fee, which is legal and is what most of
    /// this suite does. A FACTORY at `maxGamma = 0` can never admit a fee-bearing currency at
    /// all -- and zero is what a missing or misspelled `[fees].max_gamma` key parses to, so the
    /// deployment would silently be one that can never charge.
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

    // A^ss must satisfy `0 < A < MAX_SSAMM_A`, which is the predicate Curve's own
    // stableswap-ng pool enforces on `ramp_A` -- probed against a pool deployed from the
    // rented factory on the pinned fork rather than taken from documentation: pranked as
    // the factory admin, `ramp_A` refuses 0, accepts 1, accepts 999_999 and refuses
    // 1_000_000. It is the first bound this parameter has ever met. Curve's FACTORY checks
    // nothing at all (probed the same way, `deploy_plain_pool` accepted A = 0 and
    // A = 2^256/1e18 alike and stored both verbatim), so while the ssAMM was a Curve pool
    // an absurd A^ss was simply registered. `ssAMMMath` is asset- and policy-blind by
    // design and is not the place to fix that; here, where the operator's value enters, is.
    // The ceiling also keeps `ssAMMMath.d` clear of its own overflow: `Ann*s = 4*A*(x+y)`
    // panics anonymously once it passes 2^256 -- measured, `d` survives A = 1e46 at
    // 1e12-token reserves and panics at 1e47. Under this bound the same term needs
    // `x + y > 2.9e70` WAD, i.e. 2.9e52 whole tokens in the pair, which is orders beyond
    // anything a genesis drawn from the float can mint.
    uint256 internal constant MAX_SSAMM_A = 1_000_000;

    // Canon's gamma_max is 5% (G-48, ratified 2026-07-04), and this is that POLICY bound.
    //
    // IT SUBSUMES AN ARITHMETIC ONE AND BOTH RATIONALES HAVE TO SURVIVE HERE, because a later
    // reader who relaxes this back toward WAD needs to see what else they are holding. The
    // ARITHMETIC bound was 1e18: canon's `gamma` is a fraction of the entry, so WAD is
    // `gamma = 1`, the whole input taken as fee. That end is merely useless rather than broken
    // (nothing mints, the buckets take everything), while one wei PAST it makes
    // `Delta_U = Delta^in_U(1-gamma)` negative and `MetaVifi._mint`'s `usdcIn - fee` underflows
    // into an anonymous arithmetic panic on EVERY expansion -- a currency bricked at
    // registration, by a parameter nothing else would ever check.
    //
    // 5e16 is two orders of magnitude inside that wall, so the underflow is unreachable while
    // this stands. Anyone raising it is re-entering the region where the arithmetic bound is the
    // only thing left, and must put the 1e18 clause back before passing it.
    uint256 internal constant MAX_GAMMA = 5e16;

    // `alpha + beta = 1` (`core-maths.md:107`), and `alpha` is quoted in bps, so this is
    // `alpha = 1`: the whole fee to the vault. `MetaVifi` stores `alphaBps` and takes `beta`
    // as `BPS - alphaBps`, which is exactly why the ceiling has to hold here -- past it the
    // complement is a negative share, and the subtraction underflows on every fee split.
    uint256 internal constant MAX_ALPHA_BPS = 10_000;

    // The ssAMM pool key's two inert fields. The hook custodies both reserves and prices
    // against them, so the pool carries no tick liquidity for a spacing to quantise, and
    // v4's own LP fee is never charged -- `beforeSwap` returns a full `BeforeSwapDelta`, so
    // `amountToSwap` is zero and v4 never reaches its own swap. Constants rather than
    // registered parameters: neither is a degree of freedom a currency should carry.
    uint24 internal constant SSAMM_POOL_FEE = 0;
    int24 internal constant SSAMM_TICK_SPACING = 1;

    // The five permission bits a `BaseCustomCurve` hook must encode in its own address, read
    // straight off `BaseCustomCurve.getHookPermissions` (`BaseCustomCurve.sol:293-310`):
    // beforeInitialize (bind the pool), beforeAddLiquidity and beforeRemoveLiquidity (refuse a
    // v4 tick position on both sides), beforeSwap and beforeSwapReturnDelta (price the trade on
    // the custom curve instead). `ssAMMHook` does not override that function, so this IS its
    // permission set.
    //
    // EXACT equality, not a subset. v4 dispatches purely on these bits, so a spare bit makes it
    // call a callback `BaseHook` answers with `HookNotImplemented` -- a pool that initializes
    // and then reverts on the operation the spare bit named. `BaseHook`'s own constructor holds
    // the hook to the same exact equality (`Hooks.validateHookPermissions`, reached from
    // `BaseHook.sol:74-76`); this is that check restated at the boundary where the address stops
    // being one we deployed and starts being one the caller handed us.
    uint160 internal constant SSAMM_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    // The four bits `VARQHook.getHookPermissions` declares: beforeInitialize (bind the pool),
    // beforeAddLiquidity (refuse tick liquidity), beforeSwap and beforeSwapReturnDelta (run
    // expansion or contraction and return the trade). Exact equality, for the reason given on
    // `SSAMM_HOOK_FLAGS` above.
    uint160 internal constant VARQ_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    // The four bits `vpAMMHook.getHookPermissions` declares (D108): beforeInitialize admits this
    // factory alone, beforeAddLiquidity and beforeSwap admit the core alone, and beforeDonate
    // refuses everyone. Exact equality, for the reason given on `SSAMM_HOOK_FLAGS` above.
    uint160 internal constant VPAMM_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );

    // The VARQ pool key's inert fields. Canon's gamma is charged inside expansion and
    // contraction, so the pool fee is zero, and the pool holds no tick liquidity to quantise.
    uint24 internal constant VARQ_POOL_FEE = 0;
    int24 internal constant VARQ_TICK_SPACING = 1;

    /// @notice The core this factory registers into. Public so a deploy script can mine a
    /// `VARQHook`, whose constructor names the core, from the factory address alone.
    MetaVifi public immutable meta;
    IPoolManager internal immutable poolManager;

    /// @notice `VifiGovernance`, read off the core rather than taken as an argument of its own.
    /// @dev SAME CONSTRUCTION, AND SAME REASON, AS `poolManager` DIRECTLY ABOVE. A factory
    /// pointed at a governance layer the core does not answer to would gate canon's admission
    /// against a role table nothing else in the protocol reads -- an admission the core would
    /// then honour through `onlyFactory` regardless. Reading it off `meta_` makes the two
    /// impossible to disagree, and costs the constructor one call it was already making.
    address internal immutable i_governance;

    /// @notice The fee-rate ceiling this deployment admits at registration, WAD, at or under the
    /// compiled `MAX_GAMMA`. Config may tighten canon's 5% and never loosen it (D77).
    /// @dev IT IS A CONSTRUCTOR IMMUTABLE AND NOT A SETTER. Retuning it means a new factory,
    /// which is cheap -- the factory holds no custody and no state a redeploy would strand -- and
    /// a setter would be the governed parameter surface this milestone deliberately did not open.
    uint256 internal immutable i_maxGamma;

    /// @notice The vpAMM door (D108) every currency's vpAMM names as its hook. One door serves
    /// every currency, since it holds no per-pool state. `MetaVifi.registerCurrency` reads it here
    /// and refuses a vpAMM key naming any other hook.
    address public immutable vpammHook;

    /// @dev The PoolManager is read off `MetaVifi` rather than passed in again, so the
    /// factory cannot be pointed at one the core does not use — a pool opened on a
    /// different PoolManager would be invisible to navL().
    /// @dev THE CONSTRUCTOR TAKES NO ssAMM OR VARQ HOOK, because EACH SERVES ONE POOL. `BaseCustomAccounting`
    /// stores ONE `PoolKey` and binds it one-shot (`BaseCustomAccounting.sol:105`, `:318-326`),
    /// so a hook serves exactly one pool and a factory-wide immutable could only ever open one
    /// currency. The hook is per-currency input instead (`CurrencyParams.ssammHook`), mined
    /// off-chain because a hook's permissions live in its address bits and no contract
    /// can mine at runtime. What a factory-wide immutable would have provided — the assurance
    /// that the address really is a hook of the right shape — is `_checkHookPermissions`.
    /// @dev THE vpAMM DOOR IS THE ONE HOOK IT DOES TAKE, because that hook is a singleton: it holds
    /// no per-pool state, so one address serves every currency. Its bits and the core it admits
    /// are checked once here.
    /// The door is mined with the core's address, so the core is deployed first and this third.
    constructor(MetaVifi meta_, uint256 maxGamma_, address vpammHook_) {
        if (maxGamma_ == 0 || maxGamma_ > MAX_GAMMA) revert FeeCeilingOutOfRange(maxGamma_);
        _checkHookPermissions(vpammHook_, VPAMM_HOOK_FLAGS);
        address doorCore = vpAMMHook(vpammHook_).metaVifi();
        if (doorCore != address(meta_)) revert vpAMMHookCoreMismatch(vpammHook_, doorCore, address(meta_));
        meta = meta_;
        poolManager = meta_.poolManager();
        i_governance = meta_.governance();
        i_maxGamma = maxGamma_;
        vpammHook = vpammHook_;
    }

    /// @notice Constructs one currency per CM section 5.8 Definition 10 and registers it.
    /// @dev Curator-gated: canon's admission, mapped by `VifiGovernance.bindFactory`. Construction
    /// draws real USDC out of the float and makes an address of the caller's choosing the genesis
    /// Guarantor, so it is a configuration act, not a public one. It is deliberately NOT once-only: the
    /// registry holds many currencies, and re-use of an id is refused by
    /// `MetaVifi.registerCurrency` instead.
    /// @dev BOTH LEGS' ERC-20 METADATA IS DERIVED FROM `p.code` AND NONE OF IT IS CONFIGURED.
    /// For `code = "NGN"` the fiat leg is `FT-NGN` / `NGNV` and the reserve leg is `RT-NGN` /
    /// `rNGNV`, so the pair a holder sees names its currency and its leg and nothing else.
    /// A free-form name and symbol per leg is what this replaces, and the reason is that the
    /// two legs are one instrument split in half: `MetaVifi` pairs them through thirty-odd
    /// `ftIsCurrency0` ternaries and canon's claims are stated over the pair, so metadata that
    /// could disagree between them — `ViFi NGN` against `vNGN Reserve`, or a second currency
    /// registered at a symbol that reads like the first's — is a way for a deployment to be
    /// wrong that no on-chain check can catch. One input cannot disagree with itself.
    /// @dev THE REGISTRY ID IS `keccak256(bytes(p.code))`, the same one string. It was the
    /// FT's symbol, which made the id an artefact of one leg's metadata rather than of the
    /// currency; keying it on the code says what the id has always meant. Nothing else
    /// changes: the id is still an opaque `bytes32` to every caller, still unique per
    /// currency, and still refused on re-use by `MetaVifi.registerCurrency` - so two
    /// currencies over the same fiat (a retired NGN and its successor) need two codes, as
    /// they always needed two symbols.
    /// @dev The order below is load-bearing. The three fee/amplification parameters are
    /// checked before anything is read or deployed, and `GenesisMath.construct` runs next —
    /// so a premium canon refuses (`ZeroPremium`, `Infeasible`) reverts before a token or
    /// either pool has been created.
    /// @dev `f^ss` is refused unless it is zero. It is registration-fixed at zero, and the
    /// measurement below is why: an `f^ss` fee is structurally compatible with the exit — it
    /// never reaches `ExitMath` (`ExitMath.sol:46`), and `ssAMMMath` is untouched since
    /// `BaseCustomCurve` applies a curve fee on top rather than inside it — but it would
    /// accrue to the hook's own reserves, i.e. `S_G`, so it could only ever pay the
    /// Guarantor and can never express canon's `alpha` share (`core-maths.md:107`). It also
    /// cannot be applied through the rented base at all: `BaseCustomCurve._beforeSwap`
    /// computes `swapFeeAmount` (`BaseCustomCurve.sol:106`) and uses it ONLY in the
    /// `HookSwap` event (`:129-144`) — never in `settle`, `take`, or the returned delta —
    /// so a nonzero `ssammFee` would register a currency whose declared fee is silently
    /// never taken. Refused at the door instead.
    /// @dev `p.vpammFee` is refused unless it is zero, for a sharper reason than `f^ss`: a
    /// fee inside the vpAMM pool invalidates canon's Definition 7 root outright.
    /// `ExitMath.optimalR` (`ExitMath.sol:46`) solves the exit quadratic against a
    /// FEE-FREE constant product — no fee term appears anywhere in its discriminant — so a
    /// fee-bearing pool makes the exercise leg come up short of what the root predicted.
    /// Measured at 30 bps (`test/FeeParity.t.sol`,
    /// `test_parity_venueFeeBreaksTheExitQuadratic`): `ExerciseShortfall(available
    /// 666311282503255743027200, required 666411489669750130889467)`, a ~100.21 fiat-unit
    /// gap where the fee-free path costs 1 raw unit (`test_parity_baselineChargesNothing`).
    /// Canon says why in as many words (`core-maths.md:371`, Remark 4): "the swap and the
    /// quadratic are fee-free physics", and places `gamma` instead as a terminal skim on
    /// the USDC leg (`:348`) — the shape `gamma`/`alphaBps` implement here.
    /// @dev `p.gamma` AND `p.alphaBps` ARE THE FEE CANON ACTUALLY SPECIFIES, which is why they
    /// are bounded here rather than refused: one rate `gamma` and one share `alpha`, split
    /// between two CLAIMANTS with `alpha + beta = 1` (`core-maths.md:107`). The two rejections
    /// above are their opposite — venue rates the protocol cannot express `alpha`/`beta`
    /// through — so the three checks stand together deliberately: this is the door where the
    /// only workable fee is admitted and the two unworkable ones are turned away.
    /// @dev BOTH BOUNDS GUARD AN UNDERFLOW RATHER THAN A POLICY. Past `MAX_GAMMA` the net entry
    /// `Delta_U = Delta^in_U(1-gamma)` is negative and `MetaVifi._mint` panics on every
    /// expansion; past `MAX_ALPHA_BPS` the derived `beta = BPS - alphaBps` is negative and
    /// `_splitFee` panics on every fee-bearing one. Either produces a currency that registers
    /// cleanly and then cannot be entered at all, which is exactly the class of misconfiguration
    /// this requirements step exists to catch before a token or a pool is created.
    /// @dev `alphaBps` IS DELIBERATELY NOT CONSTRAINED FURTHER, and in particular `alpha = 0`
    /// (all rent) and `alpha = 1` (all vault income) are both legal. Canon fixes no value —
    /// it is the tunable dial between the two claimants — and `alpha = 1` is the value canon's
    /// own domain guard collapses to whenever `S_G = 0` (`:546`), so it cannot be an error.
    /// @dev `p.ssammHook` is checked here, in the requirements step, and not left to
    /// `_openssAMM` — the hook is free caller input, and the whole
    /// safety of taking it from the caller rests on this one line. See
    /// `_checkHookPermissions`.
    /// @dev IT ADMITS ONLY `KEEPER_ROLE` (D112), because genesis mints the core's vpAMM position
    /// directly on the PoolManager and so must run inside a lock (D104, D109).
    /// `VifiKeeper.createCurrency` opens that lock and carries the Curator gate this door used to.
    function createCurrency(CurrencyParams calldata p) external returns (bytes32 id) {
        _onlyGovernance();
        if (p.ssammA == 0 || p.ssammA >= MAX_SSAMM_A) revert AmplificationOutOfRange(p.ssammA);
        if (p.ssammFee != 0) revert ssAMMFeeUnsupported(p.ssammFee);
        if (p.vpammFee != 0) revert vpAMMFeeUnsupported(p.vpammFee);
        if (p.gamma > i_maxGamma) revert FeeRateOutOfRange(p.gamma);
        if (p.alphaBps > MAX_ALPHA_BPS) revert AlphaShareOutOfRange(p.alphaBps);
        _checkHookPermissions(p.ssammHook, SSAMM_HOOK_FLAGS);
        _checkHookPermissions(p.varqHook, VARQ_HOOK_FLAGS);
        _checkVARQHookCore(p.varqHook);
        uint256 tau = ssAMMHook(p.ssammHook).commitmentLock();
        // The floor is this build's constant, never read off the hook: a hook reporting its own
        // floor could report any floor.
        if (tau < SSAMM_MIN_COMMITMENT_LOCK) revert CommitmentLockTooShort(tau);

        uint256 oR = IRateSource(p.rateSource).rate();
        GenesisMath.Genesis memory g = GenesisMath.construct(p.provision * USDC_TO_WAD, oR, p.premium, p.buffer);

        // The registration is assembled in the memory struct it is handed, never in separate
        // `ft` / `rt` / key locals: the optimizer-off, `viaIR`-off build `forge coverage` compiles
        // with runs the `new FT`/`new RT` constructor-argument encoder as inline assembly, and it
        // is one slot too deep with both tokens, the pool keys and `p` live at once. Writing each
        // value into `c` as it is produced releases the stack slot. The fields left unset -- the
        // six ledgers, `terminated` and `lockedD` -- default to zero/false, which is
        // what a literal would have written: `MetaVifi` is their only writer (it mints the
        // position, draws the whole provision out of the float and fills them from what the
        // settlement took), and a newborn currency is not a terminated one.
        //
        // Minting is gated to MetaVifi, not to this factory: the core is what mints F_0 and
        // X_R, and the factory is finished with both tokens the moment they exist.
        MetaVifi.Currency memory c;
        c.ft = new FT(string.concat("FT-", p.code), string.concat(p.code, "V"), address(meta));
        c.rt = new RT(string.concat("RT-", p.code), string.concat("r", p.code, "V"), address(meta));

        c.ssammKey = _openssAMM(p, address(c.ft));
        (c.vpammKey, c.ftIsCurrency0) = _openvpAMM(p, address(c.ft), address(c.rt));
        c.varqKey = _openVARQ(p.varqHook, address(c.ft), oR);

        c.rateSource = IRateSource(p.rateSource);
        c.rwaFiat = p.rwaFiat;
        c.issuer = p.issuer;
        c.provision = p.provision;
        c.premium = p.premium;
        c.buffer = p.buffer;
        c.gamma = p.gamma;
        c.alphaBps = p.alphaBps;
        c.genesisOr = oR;

        id = keccak256(bytes(p.code));
        VARQHook(p.varqHook).bind(id);
        // THE HOOK LEARNS ITS CORE AND ITS ID HERE, BEFORE ANY SHARE CAN MOVE. It holds canon's
        // per-holder rent debt `d_i` and checkpoints it whenever a balance changes, which it can
        // only do against the core's accumulator -- so a hook that is deployed but unbound refuses
        // a share change outright rather than skipping a checkpoint it cannot take. Binding here
        // rather than through a constructor argument keeps the hook's mined CREATE2 address a
        // function of `A^ss` alone.
        ssAMMHook(address(p.ssammHook)).bindCurrency(address(meta), id);

        _register(id, c, g, p.thetaMin);
    }

    /// @dev Sends the registration to the core. Split out so `createCurrency`'s frame is not
    /// holding the tokens, the three pool keys and the genesis while the call's arguments are
    /// ABI-encoded: in the optimizer-off, `viaIR`-off build `forge coverage` compiles with, that
    /// encoder is inline assembly and needs stack headroom `createCurrency` does not have.
    function _register(bytes32 id, MetaVifi.Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin) private {
        meta.registerCurrency(id, c, g, thetaMin);
    }

    /// @notice The genesis seed of the currency's STABLE leg (D116): the Issuer's `W_F` and the
    /// rwaFiat that pairs it 1:1 by value, in the rwaFiat's own decimals. `VifiKeeper.createCurrency`
    /// reads it inside the lock that registered the currency and deposits both into the ssAMM for
    /// the Issuer's genesis Guarantor shares, so `S_G > 0` from birth (`core-maths.md:532`).
    /// @dev `W_F` is reconstructed from the registered params and the `O_R` the registry recorded at
    /// genesis, not from the live one: it is the number `registerCurrency` minted and kept, and a
    /// live re-derivation would ask for a different one once the oracle moved.
    /// @dev THE SCALE IS READ BACK FROM THE HOOK rather than re-derived from a live `decimals()`.
    /// The hook froze `10 ** (18 - decimals)` for both legs at `initialize` and scales its own
    /// reserves by it forever after; a second derivation here would be a second number, agreeing
    /// with the first only by the token's continued good behaviour, and seeding against a different
    /// one funds a book whose two legs disagree with the price the pool was opened at.
    /// `_ssammParityPriceX96` reads the same row for the same reason. It is nonzero for any id in
    /// the registry, since `registerCurrency` refuses a key whose hook is not bound to it.
    /// @dev `ZeroRwaLeg` refuses a `W_F` that floors to zero rwaFiat once scaled. `GenesisMath`
    /// guards only `Y_F` and is asset-blind, so this is one step further down a chain it cannot
    /// see; without it the seed would reach `ssAMMHook.NoLiquidityToAdd`, which names the symptom
    /// in the layer that knows nothing about rwaFiat's decimals.
    /// @param id The registered currency.
    /// @return wF The Issuer's genesis fiat, WAD, held by the core until the seed.
    /// @return rwaAmount The rwaFiat that pairs it, in the token's own decimals.
    function seedAmounts(bytes32 id) external view returns (uint256 wF, uint256 rwaAmount) {
        MetaVifi.Currency memory c = meta.currency(id);
        wF = GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).wF;
        bool ftIsCurrency0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
        (uint256 scale0, uint256 scale1) = ssAMMHook(address(c.ssammKey.hooks)).wadScales();
        rwaAmount = wF / (ftIsCurrency0 ? scale1 : scale0);
        if (rwaAmount == 0) revert ZeroRwaLeg();
    }

    /// @dev The FT/rwaFiat ssAMM leg as a Uniswap v4 pool priced by `ssammHook`, rather than
    /// as a Curve stableswap-ng pool. One venue for both of a currency's
    /// pools is what lets a single router chain a swap across them; a Curve pool is a
    /// separate venue with its own LP token and no path into a v4 route.
    /// @dev Coin order is discovered from the two addresses, never assumed: v4 requires
    /// currency0 < currency1, FT is CREATEd at a nonce-dependent address two lines before
    /// this call, and every amount the hook is later handed is `(amount0, amount1)` in THAT
    /// order. Curve was told `[ft, rwaFiat]` and could be; v4 cannot.
    /// @dev There is no separate hook-configuration call any more. `initialize` IS the
    /// configuration: the hook binds this key and freezes both legs' decimal scales from
    /// inside its own `beforeInitialize` (`ssAMMHook._beforeInitialize`), which is also where
    /// a leg wider than 18 decimals is refused BY NAME (`UnsupportedDecimals`). A hook already
    /// bound to some other pool refuses here too, with `BaseCustomAccounting.AlreadyInitialized`
    /// bubbling out through v4's `HookCallFailed` wrapper — the one thing a permissionless
    /// `PoolManager.initialize` can do to a mined-but-unbound hook is take it first, which
    /// costs the caller one mined address and never opens a currency on a hook someone else
    /// controls.
    /// @dev The price is therefore computed BEFORE the call that would freeze the scale it
    /// needs, which is why `_ssammParityPriceX96` reads `wadScale(currency)` — a pure function
    /// of the leg's `decimals()` — rather than the frozen `wadScales()` pair. Reading the pair
    /// here would read `(0, 0)` and divide by zero.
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

    /// @dev The RT/FT vpAMM leg as a full-range Uniswap v4 pool behind the vpAMM door, opened at
    /// the PARALLEL price. Definition 10 seeds `Y_F = I_R * X_R`, so `rho = Y_F/X_R = I_R`
    /// and the pool must be initialised at `I_R` — not at `O_R`, which would make `D` read
    /// `2*O_R` instead of `FMR`.
    function _openvpAMM(CurrencyParams calldata p, address ft, address rt)
        internal
        returns (PoolKey memory key, bool ftIsCurrency0)
    {
        // v4 requires currency0 < currency1 by address. Both tokens were CREATEd two lines
        // above this call, so which one sorts first is a property of this factory's nonce:
        // discovered here, never assumed. Every price read afterwards branches on it, and
        // getting it backwards yields a pool that works perfectly while quoting the
        // reciprocal.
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

    /// @dev The VARQ pool (D107): USDC against the FT, fee 0, no liquidity, priced by `varqHook`,
    /// which runs expansion or contraction on every swap. Coin order is discovered from the two
    /// addresses, as on the other two pools. `initialize` runs the hook's `beforeInitialize`,
    /// which binds this key and refuses a second one.
    /// @dev THE OPENING PRICE IS COSMETIC. The pool holds no liquidity and the hook prices every
    /// swap, so the price is never read. It is value parity at the genesis `O_R` (one USDC for
    /// `O_R` FT, in raw units `O_R / 1e6` FT per USDC unit) so an explorer shows a sane quote, and
    /// it sits well inside v4's sqrt price bounds for any `O_R` a feed can print.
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

    /// @dev A WAD rate as a v4 sqrt price. v4 encodes price as amount1/amount0 in RAW token
    /// units; FT and RT are both 18 dp, so the raw ratio IS the real one and no decimal
    /// correction is needed. Which way up it goes is the whole content of `ftIsCurrency0`:
    /// with FT as currency0 the pool quotes RT per FT (USD per NGN, 1/rate), otherwise FT
    /// per RT (rate). The arithmetic under it is `_sqrtRatioX96`, shared with
    /// `_ssammParityPriceX96` below; what stays here is the question, which is the ternary.
    function _sqrtPriceX96(uint256 rate, bool ftIsCurrency0) internal pure returns (uint160) {
        return ftIsCurrency0 ? _sqrtRatioX96(1e18, rate) : _sqrtRatioX96(rate, 1e18);
    }

    /// @dev A ratio as a v4 sqrt price, and the only arithmetic the two named price questions
    /// above and below have in common: `sqrt(x * 2^192) = sqrt(x) * 2^96`; `mulDiv` carries the
    /// 512-bit intermediate, and `Math.sqrt` of a uint256 is below 2^128, so the uint160 cast
    /// cannot truncate.
    /// @dev IT TAKES THE RATIO ALREADY THE RIGHT WAY UP, and that is what keeps
    /// `_ssammParityPriceX96`'s "this is why `_sqrtPriceX96` is not reused" true rather than
    /// stale. The two callers answer DIFFERENT questions -- FT against RT at a rate, versus FT
    /// against a fiat leg whose decimals do not match -- and each keeps its own `ftIsCurrency0`
    /// ternary, its own operands and its own name. Only the three tokens underneath are shared.
    function _sqrtRatioX96(uint256 num, uint256 den) internal pure returns (uint160) {
        return uint160(Math.sqrt(Math.mulDiv(num, Q192, den)));
    }

    /// @dev The ssAMM's opening price: value parity between the two legs, and emphatically
    /// NOT `1 << 96`. v4 encodes price as amount1/amount0 in RAW token units, and the ssAMM's
    /// legs do not share a decimal domain the way the vpAMM's two 18-dp legs do — so one
    /// whole FT being worth one whole fiat unit is a raw ratio of `1e6/1e18 = 1e-12`, or its
    /// reciprocal the other way up. `1 << 96` would open the pool asserting that one WEI of
    /// FT is worth one whole unit of fiat, off by the entire decimal gap. This is why
    /// `_sqrtPriceX96` above is not reused: it answers a different question (FT against RT at
    /// a rate) and needs no decimal correction precisely because that pair has no gap. The two
    /// share `_sqrtRatioX96` and nothing else -- the arithmetic under both questions, never a
    /// question standing in for the other.
    /// @dev The fiat leg's scale is TAKEN OFF THE HOOK, not re-derived from a live `decimals()`
    /// here and not assumed to be 6. The hook scales its own reserves by the same
    /// `10 ** (18 - decimals)` it hands back, and a pool whose opening price and whose curve
    /// disagreed about the gap would be wrong in the one place nothing reads again until a
    /// swap. One derivation, read by both, is what makes that agreement a fact rather than an
    /// assertion about a token's continued good behaviour.
    /// @dev It is `wadScale(currency)` and NOT the frozen `wadScales()` pair, and the
    /// difference is an ordering fact, not a preference. This price is an ARGUMENT to
    /// `poolManager.initialize`, and that call is what runs the hook's `beforeInitialize` and
    /// freezes the pair — so the pair is still `(0, 0)` when this runs and reading it would
    /// divide by zero. `wadScale` is a pure function of the leg's `decimals()`, independent of
    /// the binding, so it answers the same number before the pool exists that `wadScales()`
    /// will report after. `seedAmounts` reads the frozen pair instead because it runs later,
    /// and by then the frozen number is the stronger one to read.
    /// @dev Only the FIAT leg is read. `FT_UNIT` is the FT's own whole unit and the FT is this
    /// factory's own 18-dp token, so its scale is 1 by construction; the hook reads it anyway,
    /// inside `beforeInitialize`, one call later.
    /// @dev `FT_UNIT / scale` is exact and cannot divide by zero: the scale is
    /// `10 ** (18 - dec)` for some `dec <= 18` — the hook refuses a wider leg by name from
    /// inside this very call, which is why an unpriceable fiat leg fails as
    /// `UnsupportedDecimals` rather than as a panic — so it divides 1e18 exactly and is at
    /// least 1.
    /// @dev The largest result reachable HERE is a 0-dp fiat leg as currency1,
    /// `sqrt(1e18 * 2^192) ~ 2.5e37` — far below the 2^160 `_sqrtRatioX96` bounds generally,
    /// and both extremes sit well inside TickMath's `MIN_SQRT_PRICE`/`MAX_SQRT_PRICE`, so v4
    /// accepts the price it is handed.
    function _ssammParityPriceX96(address hook, V4Currency fiatLeg, bool ftIsCurrency0)
        internal
        view
        returns (uint160)
    {
        uint256 fiatUnit = FT_UNIT / ssAMMHook(hook).wadScale(fiatLeg);
        return ftIsCurrency0 ? _sqrtRatioX96(fiatUnit, FT_UNIT) : _sqrtRatioX96(FT_UNIT, fiatUnit);
    }

    /// @dev The check that makes a caller-supplied hook safe to open a currency on, and the
    /// replacement for the trust the factory-wide immutable used to carry. A v4 hook declares
    /// nothing to the PoolManager: its permissions ARE the bottom 14 bits of its address,
    /// which is why one has to be deployed at a mined CREATE2 salt. So this reads the
    /// address, exactly as v4 will, and refuses anything but the set named for that hook.
    /// @dev Zero is refused by the same line and needs no guard of its own: `address(0)` masks
    /// to no flags at all, and it is the misconfiguration that most needs naming — a `PoolKey`
    /// with no hook is not an error to v4 but a perfectly valid VANILLA pool, so without this
    /// the factory would open, price and register an ssAMM with no curve behind it and no
    /// `shares` row to hold `S_G`.
    /// @dev What this does NOT prove is that the address is an `ssAMMHook` rather than some
    /// other contract mined to the same bits. Nothing at this boundary can: the caller is the
    /// Curator (`createCurrency` admits only `KEEPER_ROLE`, and `VifiKeeper.createCurrency` is
    /// Curator-gated), so a hostile hook here is a hostile Curator.
    /// What answers that is governance, not this check: a non-zero Curator delay puts the
    /// admission in the schedule, where the Guardian can cancel it. At a zero delay nothing
    /// does. The bits are what a MISTAKE gets wrong, and the mistake is what this refuses.
    /// `MetaVifi.registerCurrency` then makes the hook certify the key it is bound to, which is
    /// the second half of the same question.
    /// @dev Canon's admission gate, the twin of `MetaVifi._onlyGovernance` -- read that docblock
    /// for why `immediate` alone is the whole check and why there is no `consumeScheduledOp`
    /// handshake. It is duplicated rather than shared because the two contracts are gated
    /// independently: they are separate `AccessManager` targets with separate selector tables,
    /// and a shared helper would suggest one mapping where there are two.
    /// @dev IT IS A BODY STATEMENT, NOT A LEADING MODIFIER, WHICH KEEPS `createCurrency`'s ORDER.
    /// The refusals below it are about the parameters; this one is about the caller, and canon
    /// puts the caller first. Written inline at the top of the body so the ordering is visible in
    /// the function rather than in a modifier list.
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotAuthorized(msg.sender, msg.sig);
    }

    function _checkHookPermissions(address hook, uint160 expected) internal pure {
        uint160 flags = uint160(hook) & Hooks.ALL_HOOK_MASK;
        if (flags != expected) revert HookPermissionsMismatch(hook, flags, expected);
    }
}
