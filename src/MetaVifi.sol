// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/src/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/src/libraries/FixedPoint128.sol";
import {SqrtPriceMath} from "v4-core/src/libraries/SqrtPriceMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {IPositionManager} from "v4-periphery/src/interfaces/IPositionManager.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {FT} from "./FT.sol";
import {RT} from "./RT.sol";
import {GenesisMath} from "./GenesisMath.sol";
import {ExitMath} from "./ExitMath.sol";
import {BaseAYCAdapter} from "./BaseAYCAdapter.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";
import {IMetaVifi} from "./interfaces/IMetaVifi.sol";

/// @notice The two things the core needs from an ssAMM hook: the pool it is BOUND to, and the
/// Guarantor share supply `S_G` standing behind it. One hook serves one pool, bound one-shot
/// from its own `beforeInitialize`, so `poolKey` answers "is this key the pool this hook
/// prices" for every field of the key at once. Declared inline rather than by importing
/// `SSAMMHook`, which pulls in the whole v4 hook stack.
/// @dev `totalShares` IS CANON'S `S_G`, and it is read for exactly one reason: `beta`'s domain
/// guard. Canon defines the rent's reward-per-share accounting "only for `S_G > 0`: with no
/// active shares the PFP is empty and `beta` folds to `alpha`" (`core-maths.md:546`), so a
/// currency whose ssAMM has not been seeded must book the WHOLE fee to `Q_U` — see `_splitFee`.
/// It is `public` on `SSAMMHook` (`SSAMMHook.sol:120`), so this needs no new hook surface.
interface ISsammHook {
    function poolKey() external view returns (PoolKey memory);
    function totalShares() external view returns (uint256);
}

/// @notice The one thing the core needs from the bound router: the forward vpAMM swap
/// `expansion` (task 2) delegates its swap leg to, synchronously (DESIGN-custody.md D5,
/// D27a). Declared inline rather than importing `ViFiRouter`, which already imports this
/// file.
interface IRouterSwap {
    function swapRForF(bytes32 id, uint256 rIn) external returns (uint256 fOut);
}

/// @notice The one thing the core needs from the bound router for the opposite leg: the
/// reverse vpAMM swap `contraction` (task 3) delegates its swap leg to, synchronously — the
/// mirror of `IRouterSwap` for the exit side. Declared inline for the same reason.
interface IRouterSwapExactOut {
    function swapFForRExactOut(bytes32 id, uint256 rOut, uint256 maxFIn) external returns (uint256 fIn);
}

// USDC's 6-dp escrow domain against the 18-dp domain both token legs and every canon quantity
// live in. This file holds the number because it is the file the domain belongs to -- every
// floor and every widening in the contract below is taken against it.
//
// FILE-LEVEL RATHER THAN A CONTRACT CONSTANT, and that is the whole reason it moved here:
// `ViFiFactory` sizes genesis in the same two domains and carried its own identical
// declaration, which is two homes for one number. A contract's `internal constant` cannot be
// read as `MetaVifi.USDC_TO_WAD` from outside it (solc 9582), so the one shared declaration has
// to sit at file level, where a named import can reach it. NatSpec is not valid on a file-level
// variable (solc 6546), which is why this block is `//` rather than `///`.
uint256 constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp

/// @notice The irreducible ViFi surface: minting two legs against an oracle rate, the
/// float that backs them, and custody of both LP positions. Everything else the POC needs
/// is rented (DESIGN.md D4-D8). Minting is `expansion`'s VARQ leg (`_mint`); burning is
/// `contraction`'s VARQ redeem leg (`_burn`).
contract MetaVifi is IMetaVifi {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @notice One currency's full registry entry (DESIGN-createCurrency.md D14).
    /// @dev provision/premium/buffer are registration parameters (Delta^gen_U, I_R, zeta),
    /// and `genesisOr` is the fourth: the `O_R` the construction was actually built at.
    /// Genesis is a moment, not a formula evaluated whenever someone asks — `createCurrency`
    /// mints the Issuer `W_F` at the rate it read, and nothing afterwards can change how
    /// many tokens they hold. Recomputing `W_F` from a LIVE rate in `seedCurrency` therefore
    /// pulls the wrong number in both directions: a risen rate makes the seed unpayable, a
    /// fallen one seeds short and strands the difference on the Issuer with no second call
    /// able to place it. Storing the rate rather than `W_F` keeps the WHOLE genesis
    /// reconstructible from one entry instead of pinning one leg of it.
    /// @dev This is not the exception to D13 it would have been: D22 already reversed D13
    /// when the share ledger arrived, so recording genesis inputs is what the design now
    /// says, not a departure from it.
    /// @dev `ssammKey` is a v4 `PoolKey`, not a pool ADDRESS: the ssAMM is a Uniswap v4
    /// pool priced by the ssAMM hook (D19), which has no per-pool contract and no LP token.
    /// The G-book claim that used to be an LP balance is the hook's `shares` row (D22).
    /// @dev The whole key rather than its `PoolId`, mirroring `vpammKey`. A `PoolId` is a
    /// hash, so an entry holding only the id can neither be checked at registration nor be
    /// used to call the hook, which takes the key — and the hook's ledger is where `S_G`
    /// lives. The id is derived where it is wanted.
    /// @dev Named `Currency` per the plan's interface, which collides with v4-core's own
    /// `Currency` (a wrapped-address type this file already used for pool leg addresses) —
    /// that import is aliased to `V4Currency` throughout so this struct keeps its required
    /// name.
    /// @dev `gamma` and `alphaBps` are registration parameters like the three above them, and
    /// canon's fee is exactly two numbers: ONE rate `gamma` and ONE share `alpha`, with
    /// `alpha + beta = 1` (`core-maths.md:107`). `beta` is DERIVED rather than stored for that
    /// reason — a second field could disagree with the first, and the identity canon states is
    /// the thing that must not be storable in a broken state. `_splitFee` takes the complement.
    /// @dev THEY ARE NOT VENUE FEES AND THE DISTINCTION IS THE WHOLE OF M5. `alpha`/`beta` names
    /// two CLAIMANTS of one protocol-level fee — the vault and the Guarantor (Proposition 9,
    /// `:671`) — not a rate each pool charges. The factory refuses both downstream AMM fees
    /// outright (`SsammFeeUnsupported`, `VpammFeeUnsupported`), measured reasons in its own
    /// docblocks.
    /// @dev The last SEVEN fields are the CORE's to write, not registration parameters the
    /// factory supplies: `registerCurrency` overwrites whatever arrives in them. `tokenId`
    /// names the v4 `PositionManager` ERC-721 the vpAMM position was minted as (D21); `sU`
    /// is `S_U`, the dollars escrowed against this currency's live redemption claims; `zF`
    /// and `zR` are canon's parked books `(Z_F, Z_R)` — the fiat and redemption tokens the
    /// protocol holds outside the pool (`core-maths.md:87`); `hU` is canon's HUB, below.
    /// @dev `hU` IS PER-VFE, NOT A SINGLETON, and the placement is canon's rather than a
    /// convenience. `NAV_LP = Q_U + C_U + H_U + V_P + V_F(Z_F) + V_R(Z_R)`
    /// (`core-maths.md:661`) puts `H_U` inside each VFE's own `NAV_LP`, hence inside its
    /// `E_U` — the float `aU` is the one bucket that sits outside every VFE. A singleton
    /// hub would make canon's `H_U -> C_U` deploy (P6) and `H_U <-> XYZ` depth passages
    /// (P7/P8) unable to say WHICH currency's headroom or pool they were funding.
    /// @dev It is USDC 6 dp, the same domain as `sU` and `aU`, and NOT the WAD the parked
    /// books carry: the hub holds dollars, not fiat or redemption tokens, so it is marked
    /// at par and enters `navL()` without passing through `D`.
    /// @dev THERE IS NO `cU` FIELD BESIDE IT AND THAT IS DELIBERATE. Canon's fourth USD
    /// bucket `C_U` is the derived over-collateralization `S_U - S_R` (`core-maths.md:72`),
    /// not a ledger — the four-term escrow is `E_U = S_U + Q_U + B_U + H_U` and `C_U` is
    /// outside it. It is read through `cU(id)`, and the reasoning is in `_headroom`.
    /// @dev `qU` AND `bU` ARE STORED WHERE `C_U` IS DERIVED, AND THAT ASYMMETRY IS THE CORRECT
    /// ONE RATHER THAN AN INCONSISTENCY. `C_U` has an identity to fall out of: it is `S_U - S_R`
    /// by definition (`:149`), two supplies this contract already keeps, so a stored copy would
    /// be a fifth ledger with four places to drift from the subtraction. Fee income has no such
    /// identity — nothing in `S_U`, `S_R`, `S_F` or the parked books determines how much
    /// `gamma` has been collected or how it was split — so `Q_U` and `B_U` can only be BOOKED.
    /// They are three of the four escrow terms' worth of state (`E_U = S_U + Q_U + B_U + H_U`,
    /// `:147`) precisely because canon lists them there and lists `C_U` after the bar in
    /// Theorem 1 (`:596`).
    /// @dev AND THEY DO NOT BELONG TO THE SAME CLAIMANT, WHICH IS WHY `navL()` TAKES ONE AND NOT
    /// THE OTHER. `Q_U` is "the vault's alpha-share of swap fees — the LPs' income" (`:89`) and
    /// sits inside `NAV_LP` (`:661`); `B_U` is "the beta-share as rent owed to wrapper-side LPs"
    /// (`:89`), Proposition 9's separate claimant `pi_U` (`:671`), and `:686` is blunt that
    /// "`B_U` accrues only to `S_G`". Adjacency in this struct is the only thing they share.
    /// Both are USDC 6 dp, the domain `sU`, `hU` and `aU` live in.
    /// @dev `tokenId` is the ONLY handle the core keeps on its position. The position's v4
    /// key is `(vpammKey.toId(), positionManager, fullRange, bytes32(tokenId))` — owned by
    /// the periphery inside the PoolManager, and by this contract at the ERC-721 — so an
    /// entry that lost it could neither mark the position nor ever unwind it.
    /// @dev They are ledgers RATHER THAN BALANCE READS on purpose. `navL()` marks both
    /// parked books straight off `zF` and `zR` (see `_marks`), the same way it marks
    /// positions out of the PoolManager's own accounting: `ft.balanceOf(address(this))`
    /// would let anyone inflate the vault's reported assets by sending the core tokens it
    /// never minted.
    /// @dev The cost of that choice is that WHATEVER MOVES EITHER PARKED BOOK MUST MOVE ITS
    /// LEDGER, or every mark taken off it goes stale. FIVE things move them today —
    /// `registerCurrency`, `expansion`, the two depth passages `addDepth`/`removeDepth`
    /// (canon's P7/P8), which route through the parked books precisely because canon's
    /// routing discipline (`core-maths.md:377`) admits no other door to the pool, and
    /// `terminate`, which is P8's unbounded sibling and routes the same way — and a sixth
    /// must add its own line here.
    /// @dev `terminated` AND `lockedD` ARE APPENDED, never inserted, per AGENTS.md section 2 —
    /// and `registerCurrency` zeroes both for `qU`/`bU`'s reason: a newborn currency arriving
    /// with a rate already locked, or already closed, is a factory literal the core must not
    /// trust. `terminate` is the ONLY writer of either.
    /// @dev `lockedD` IS `D`, NOT THE ORACLE PRINT, AND THAT IS AN INTERPRETATION OF TERSE
    /// PROSE AGAINST AN EXPLICIT EQUATION rather than a quotation. Canon's §10 prose says only
    /// that "the vFiat rate is **locked** ... the last accepted rate" (`core-maths.md:848`),
    /// which reads like `O_R`; but the quantity the lock has to serve is Definition 4's user
    /// claim `V_F(W_F) = W_F/D` with `D = P_R + rho` (`:170`), and Theorem 2's Step 2 settles
    /// exactly that claim "at the **locked** rate against escrowed USD" (`:862`). `O_R` would
    /// not do: it is the oracle's view of the street rate and appears in no valuation function.
    /// @dev IT IS NOT SNAPSHOTTED BECAUSE `terminate` MAKES `D` UNREADABLE — MEASURED, IT DOES
    /// NOT. Both legs are rate-preserving: `modifyLiquidity` never touches `slot0`, so `rho`
    /// comes out bit-identical off an emptied pool, and the exercise burns `r` R against exactly
    /// `r P_R` F, so `(S_F - r P_R)/(S_R - r) = P_R` (Proposition 5). `dMark(id)` therefore reads
    /// the SAME number the instant after termination as before it, and
    /// `Termination.t.sol:test_terminate_locksARateThatSurvivesTheCallUnchanged` pins that.
    /// @dev IT IS SNAPSHOTTED FOR WHAT COMES AFTER. `pR(id)` divides by `rt.totalSupply()` and
    /// `V_F` divides by `D`; the payout rows drain both supplies toward zero as holders collect,
    /// so the last claim would have no rate left to settle at. And canon wants the stronger
    /// property anyway — "the locked `V_F(W_F)` protects users even under total wrapper failure"
    /// (`:848`) — which only a fixed rate gives: every holder is paid at the rate that stood at
    /// termination, whatever the collections before theirs did to the live one.
    /// @dev NOTHING IN THIS POC READS IT YET, and that is deliberate rather than dead weight.
    /// The functions that divide by it are the payout paths, which canon puts strictly after
    /// stages 4 and 5 (`:429`) — building them at this door would let a claimant collect ahead
    /// of a stage that is still owed the money. The rate has to be captured at termination
    /// regardless, because nothing later can reconstruct it once the supplies drain.
    struct Currency {
        FT ft;
        RT rt;
        IRateSource rateSource;
        PoolKey vpammKey;
        bool ftIsCurrency0;
        PoolKey ssammKey;
        address rwaFiat;
        address issuer;
        uint256 provision;
        uint256 premium;
        uint256 buffer;
        uint256 gamma; // the fee rate, WAD
        uint256 alphaBps; // alpha, the vault's share of it, bps; beta = 1 - alpha is derived
        uint256 genesisOr;
        uint256 tokenId; // the PositionManager ERC-721 the vpAMM position is held as
        uint256 sU; // S_U, escrowed dollars behind this currency's claims, USDC 6 dp
        uint256 zF; // Z_F, the parked fiat book, WAD
        uint256 zR; // Z_R, the parked redemption book, WAD
        uint256 hU; // H_U, hub USD — allocated to this VFE, not yet deployed, USDC 6 dp
        uint256 qU; // Q_U, the alpha-share of fees — the vault LPs' income, USDC 6 dp
        uint256 bU; // B_U, the beta-share as rent owed to the Guarantor, USDC 6 dp
        bool terminated; // Theorem 2 has run on this entry; the venue is closed
        uint256 lockedD; // the terminal rate-lock, canon's `D = P_R + rho` at that moment, WAD
    }

    error DrawExceedsMax(uint256 requested, uint256 max);
    error NotDeployer();
    error FloatStrategyAlreadySet();
    error ZeroFloatStrategy();
    error NotFloatStrategy();
    error NotFactory();
    error FactoryAlreadySet();
    error ZeroFactory();
    error NotRouter();
    error RouterAlreadySet();
    error ZeroRouter();
    error AdapterAlreadySet();
    error ZeroAdapter();
    error NoAdapter();
    error FrictionExceedsFloat(uint256 friction, uint256 float);
    /// @notice DEPRECATED: it meant "an impairment of any size", which is exactly the posture
    /// canon's waterfall replaces -- `markYield` absorbs through stage 1 and stage 2 now, and
    /// refuses with `ForcedRealizationRequired` below. Nothing throws it. Annotated rather than
    /// deleted per AGENTS.md section 12: it is a selector an integrator may already hold.
    error YieldImpairment(uint256 marked, uint256 live);
    /// @notice Canon's stage 3 (`core-maths.md:429`), reached: the Vault claim
    /// `A_U -> H_U -> Q_U -> C_U` is exhausted at `vaultClaim` and the `residual` loss can only
    /// be met by FORCED REALIZATION of vault POSITION equity -- pool legs and parked books, which
    /// are coverage-identity terms and decrementable only by realizing them.
    /// @notice THE DOOR IS `realizeForLoss()`, AND `terminate(id)` ONLY PAST IT. Canon splits
    /// stage 3: 3a apportions the residual across every VFE's liquid realizable capacity, and
    /// only a VFE that "must dip past its liquid capacity into the `Delta^max_R` reserve ... is
    /// no longer a functioning venue and terminates" (`:429`). So the sequence a keeper runs on
    /// this refusal is `realizeForLoss()`, then `markYield()` again -- which now books stages 1
    /// and 2 against a residual 3a has already shrunk -- and `terminate(id)` only for a VFE 3a
    /// left capped, which `realizeForLoss`'s `unrealized` names in aggregate and
    /// `realizationShare(id)` against `liquidCapacity(id)` names individually.
    /// @notice THE MARK STILL REFUSES RATHER THAN RUNNING 3a ITSELF, which is canon's own
    /// division of labour: stage 3 is "keeper/Allocator mechanics" (`:429`) while this is a
    /// permissionless mark that must stay gas-bounded, and 3a enumerates the registry with a
    /// Newton solve and a pool call per VFE.
    error ForcedRealizationRequired(uint256 residual, uint256 vaultClaim);
    error UnknownCurrency(bytes32 id);
    error CurrencyExists(bytes32 id);
    error KeyMismatch(bytes32 id);
    error NoLiquidityMinted(bytes32 id);
    error RLocationInvariantViolated(uint256 supply, uint256 located);
    error ExerciseShortfall(uint256 available, uint256 required);
    error PullExceedsHub(uint256 requested, uint256 available);
    error RemovalExceedsResidual(uint256 requested, uint256 residual);
    error ParkedFiatShortfall(uint256 required, uint256 available);
    error RrMaxBelowPar(uint256 rrMax);
    error HeadroomWithinCap(uint256 rr, uint256 rrMax);
    error HeadroomNegative(uint256 sU, uint256 sR);
    error ReferenceRateZero();
    /// @notice `terminate`'s first refusal: canon's stages 1 and 2 are NOT exhausted, so the
    /// collateral-driven door (`core-maths.md:429`) is shut. It is the exact complement of
    /// `ForcedRealizationRequired` above and carries the same two numbers, so a caller can see
    /// which side of the boundary the protocol is on from either error.
    error ForcedRealizationNotRequired(uint256 residual, uint256 vaultClaim);
    /// @notice `terminate`'s second refusal: stage 3a's pro-rata split asks this VFE for `share`
    /// and its liquid capacity `z* + r*` covers it, so it can raise what it is asked for through
    /// P8 without dipping into the `Delta^max_R` reserve — still "a functioning venue"
    /// (`core-maths.md:429`), and `realizeForLoss` is the instrument, not termination.
    /// @notice `share` IS THE APPORTIONED DEMAND AND NOT THE WHOLE UNMET RESIDUAL, which is the
    /// M7 form it replaced. `realizationShare(id)` publishes the same number in a `view`, and
    /// `capacity` is `liquidCapacity(id)`; a caller reading `(0, 0)` is being told this entry has
    /// no capacity AND is being asked for nothing, because the registry covers the loss elsewhere.
    error LiquidCapacityCovers(uint256 capacity, uint256 share);
    /// @notice `realizeForLoss`'s second refusal: the residual is past the whole Vault claim,
    /// but canon's effective gauge `z* + r*` (`core-maths.md:774`) sums to ZERO over the live
    /// registry, so there is no liquid position equity for a pro-rata split to apportion. It is
    /// not the same statement as `LiquidCapacityCovers`, which says one VFE can still cover its
    /// own share; this says the whole of stage 3a is spent, and what is left of `unmet` belongs
    /// to the doors past it -- `terminate` per VFE, then canon's stages 4 and 5.
    error NoLiquidCapacity(uint256 unmet);
    /// @notice `terminate` is a one-way edge: it is the only writer of `Currency.terminated` and
    /// there is no un-terminate. A second pass would re-snapshot `lockedD` against a `D` the
    /// first pass fixed, re-emit, and sweep whatever headroom had accrued since -- none of which
    /// canon has a row for.
    error AlreadyTerminated(bytes32 id);
    /// @notice Every OPERATING door onto a terminated VFE, refused by name from the one place
    /// that throws it, the `notTerminated` modifier below. Canon closes the
    /// venue outright -- a VFE past the collateral-driven stage "is no longer a functioning
    /// venue and terminates" (`core-maths.md:429`) -- and Theorem 2 holds what is left "static
    /// awaiting collection" (`:848`), so there is no row left for an issuance, an exit, a hub
    /// move or a depth change to book against.
    /// @notice IT IS A SECOND ERROR RATHER THAN `AlreadyTerminated` ABOVE, AND THE TWO SAY
    /// DIFFERENT THINGS. `AlreadyTerminated` is idempotency on the terminal edge itself: the
    /// caller asked to close a venue that is already closed. This one is the operating surface
    /// answering that the venue it was pointed at is gone. Collapsing them would make
    /// `terminate`'s own refusal indistinguishable from `expansion`'s.
    error CurrencyTerminated(bytes32 id);

    IERC20 public immutable usdc;

    uint256 internal constant Q96 = 1 << 96;

    /// @notice The denominator `alphaBps` is quoted against — `alpha = 1` is `10_000` bps, and
    /// canon's `alpha + beta = 1` (`core-maths.md:107`) is `betaBps = BPS - alphaBps`.
    /// @dev THE FEE SHARE IS IN BPS WHILE THE FEE RATE `gamma` IS IN WAD, on purpose rather than
    /// by accident. `gamma` is a rate multiplying a dollar amount, so it joins every other rate
    /// in this contract (`lambda`, `O_R`, `zeta`, `rrMax`) in WAD; `alpha` is a proportion of a
    /// number this contract has already computed, and bps is the domain a share is actually
    /// quoted in. `ViFiFactory` refuses `alphaBps > BPS` by name at registration, which is what
    /// makes the complement below a subtraction that cannot underflow.
    uint256 internal constant BPS = 10_000;

    /// @notice Canon's `epsilon` from I2 (`core-maths.md:231`), WAD and relative to `S_R`:
    /// the fraction of the redemption supply below which `C_U` reads as spent rather than as
    /// a purse worth quoting a subsidy against.
    /// @dev IT IS A ROUNDING TOLERANCE, NOT A TRIGGER, and canon says so in as many words
    /// (`:236`, "`epsilon` is a rounding *tolerance*, not a trigger"). `1e-9` of `S_R` is
    /// `0.001` USDC at a million R outstanding — three orders above the sub-unit residue
    /// `_headroom` biases up by on every 6dp/18dp exit, and far below any purse a currency
    /// would call funded.
    /// @dev NOTHING'S SOLVENCY RESTS ON THE VALUE. `_fundedR` bounds the spend at `C_U`
    /// itself, so `epsilon = 0` would still leave `C_U >= 0` — the constant only decides at
    /// what dust `lambda(id)` stops REPORTING a subsidy it could only pay a rounding error
    /// of. `Lambda.t.sol` fences it from both sides anyway, and measured rather than
    /// assumed: `test_lambda_risesAboveParWhenTheOracleFallsBelowTheProtocolRate` reads
    /// `lambda = 2` against a genesis purse that is EXACTLY `S_R` in matched units, so any
    /// `epsilon >= 1` fails there, and `test_lambda_pauseIsAToleranceAndNotATrigger`
    /// straddles this constant's own order of magnitude.
    uint256 internal constant EPSILON = 1e9; // 1e-9, WAD

    /// @notice v4's `PoolManager`. PUBLIC, and it is the only one of these four bindings that
    /// is -- `ViFiFactory`'s constructor reads the core's PoolManager off this getter rather
    /// than taking one of its own, so that the factory cannot be pointed at a PoolManager the
    /// core does not use. Narrowing it breaks that construction.
    IPoolManager public immutable poolManager;

    /// @notice v4's `PositionManager` (D21). Every vpAMM position is minted through it and
    /// held by this contract as the ERC-721 it hands back, so this is the periphery the
    /// core's custody now runs through rather than a contract it merely knows about.
    /// @dev INTERNAL, unlike `poolManager` above, and the asymmetry is measured rather than
    /// an oversight: nothing in `src/` or `test/` ever read this through its getter.
    IPositionManager internal immutable positionManager;

    address internal immutable deployer;

    /// @notice Canon's `RR^max` (`core-maths.md:419`), WAD: the reserve ratio `RR = S_U/S_R`
    /// above which `convertExcessHeadroom` (P5) harvests the excess back to the hub.
    /// @dev IT IS A PROFIT-HARVEST THRESHOLD, NOT A SAFETY PARAMETER, and canon says so in
    /// those words (`core-maths.md:650`, user-approved 2026-07-04): it is "the level above
    /// which marginal inflow (P4 yield, the P1 `(1-lambda)` slice) overflows to `H_U` — the
    /// point where the protocol stops padding the repricing budget and starts realizing the
    /// devaluation as market-maker profit", with "no adequacy constraint on the other side"
    /// because a drained buffer lands in s4's graceful posture rather than in insolvency. A
    /// cap that a fresh genesis already sits above is therefore a policy choice and not a
    /// misconfiguration — at `zeta` the genesis ratio is `1/(1-zeta)` by Definition 10.
    /// @dev A CONSTRUCTOR IMMUTABLE RATHER THAN A GOVERNED SETTER, and that is the scope
    /// boundary rather than a claim about canon. Canon calls the convert leg "keeper —
    /// mechanical, a cap not a judgment" (`core-maths.md:419`), which makes `RR^max` the
    /// judgment: a Curator parameter inside deploy-time bounds (Definition 6). RBAC is
    /// deliberately out of this milestone, so the parameter is frozen at construction — a
    /// setter would be inventing the governance role the milestone declined to build.
    /// @dev FLOORED AT WAD BY THE CONSTRUCTOR. Canon's I2 makes `RR = 1` a floor and not a
    /// band ("the pause cannot re-arm below `RR = 1`", `core-maths.md:236`), so a cap under
    /// par would have P5 harvest the convergence purse past empty and into the escrow
    /// standing behind live claims.
    uint256 public immutable rrMax;

    /// @notice The float: undeployed USD, and the ceiling `maxDraw()` reports and
    /// `drawFloat` enforces.
    /// @dev `aU + Sum (sU + hU + qU + bU) == usdc.balanceOf(address(this))` always, over
    /// `currencies[id]`. putFloat/drawFloat move the balance and `aU` together; registerCurrency
    /// moves `aU` into that entry's `sU` AND its `hU` while the USDC itself stays put;
    /// pushToHub/pullFromHub move `aU` and one entry's `hU` against each other and touch no
    /// balance at all; expansion moves the balance by the GROSS `Delta^in_U` and books it across
    /// `sU`, `qU` and `bU`, which sum to exactly that; contraction moves the balance by the NET
    /// `Delta^out_U = Delta_U(1-gamma)` while debiting `sU` by the whole `Delta_U` and crediting
    /// `qU` + `bU` with the difference, so the left-hand side falls by the net too. That identity
    /// is canon's singleton bound
    /// `M_U = A_U + Sum E_U(i) <= value(USDC)` (`core-maths.md:154`), and it holds as an
    /// equality rather than the canon inequality because nothing left in this contract can move
    /// the USDC balance without booking one of the terms on the left.
    /// @dev THE `qU`/`bU` TERMS ARRIVED WITH `gamma` AND THE SUM IS THE FULL FOUR-TERM ESCROW
    /// NOW. It was `aU + Sum (sU + hU)` while the protocol charged nothing, which was the same
    /// number only because `Q_U = B_U = 0`; canon's escrow has always been four-term,
    /// `E_U = S_U + Q_U + B_U + H_U` (`:147`). A fee-bearing entry pulls the whole
    /// `Delta^in_U` while crediting `sU` with only `Delta_U = Delta^in_U(1-gamma)`, so a sum
    /// that stopped at `sU + hU` would under-report `M_U` by exactly the fee — a bucket dropped
    /// from the left-hand side, which is the one way this bound must never be satisfied.
    /// @dev THE `hU` TERM IS NEW AND THE IDENTITY WOULD FAIL WITHOUT IT. Before the airlock
    /// split `registerCurrency` drew only `(1-zeta)*Delta^gen_U` and left the buffer in
    /// `aU`; it now draws the WHOLE provision, so the dollars canon calls `H_U` are missing
    /// from `aU` and present in no other term unless `hU` is summed here.
    /// @dev The raw balance is still not a valid stand-in for the float on its own — `aU`
    /// is the undeployed remainder, not the total custodied — so a test that observes the
    /// two equal without a registered currency has shown the sum, not the float.
    /// @dev `C_U` IS NOT A FURTHER TERM IN THIS SUM and adding one would double-count. The
    /// escrow identity is `E_U = S_U + Q_U + B_U + H_U` (`core-maths.md:147`); the purse
    /// lives INSIDE `S_U` as `S_U - S_R`, which is why the airlock's two headroom passages
    /// move `sU` against `hU` and leave this sum alone.
    uint256 public aU; // the float, USDC 6 dp

    /// @notice The Yearn float strategy (Task 9), the only address allowed to call
    /// putFloat/drawFloat. Zero until setFloatStrategy binds it.
    address internal floatStrategy;

    /// @notice The registry (DESIGN-createCurrency.md D14): one MetaVifi custodies many
    /// currencies. Empty until ViFiFactory.registerCurrency writes one.
    mapping(bytes32 => Currency) internal currencies;

    /// @notice Every registered currency id, in registration order. What navL() (Task 6)
    /// enumerates.
    bytes32[] public currencyIds;

    /// @notice ViFiFactory, the only address allowed to call registerCurrency (Task 4).
    /// Zero until setFactory binds it.
    address public factory;

    /// @notice The router, the only address allowed to call `expansion` and `contraction`.
    /// Zero until setRouter binds it, and while it is zero nothing can mint or exit.
    address public router;

    /// @notice The AYC venue the core's dollars are held in when they are not idle. Zero
    /// until setAdapter binds it, and while it is zero the core simply holds USDC — every
    /// path below degrades to exactly its pre-AYC behavior.
    /// @dev THE BUCKETS DO NOT MOVE WHEN DOLLARS ARE DEPLOYED. `aU` stays the allocatable
    /// float ledger and each entry's `sU` stays its escrow; what changes is only WHERE the
    /// assets backing them sit. Canon `core-maths.md:89`: "buckets are accounting, not
    /// earmarked assets: the asset side is a pooled mix of USDC and approved yielding
    /// collateral (AYC), and each bucket's backing is a pro-rata claim on that pool."
    BaseAYCAdapter public adapter;

    /// @notice What the AYC position was worth at the last recognition, USDC 6 dp. The
    /// difference between this and `aycValue()` is the unrecognized gain.
    /// @dev MOVED BY EVERY DEPOSIT AND WITHDRAWAL, not only by `markYield`. A deposit raises
    /// `aycValue()` by roughly what it sent, and if this did not follow it the next mark
    /// would recognize the principal as income and credit the float with money that was
    /// already the float's. The two writers below adjust it by what the venue ACTUALLY
    /// realized and consumed, which are the same numbers they book friction from.
    /// @dev KEYED BY VENUE, not a single number, even though exactly one venue is bound
    /// today. With one aggregate watermark a gain in one venue would net against an
    /// impairment in another, `markYield` would never enter its `y < 0` branch, and the
    /// seniority waterfall that branch refuses to approximate would be bypassed by
    /// arithmetic. Keying it now means admitting a second venue is a registry change rather
    /// than a correctness fix — `univifi`'s `AycLib` keeps `booked[adapter]` for the same
    /// reason, and reaches the same `ImpairmentLadderTODO` refusal this contract does.
    mapping(address => uint256) public aycMarked;

    modifier onlyFloatStrategy() {
        if (msg.sender != floatStrategy) revert NotFloatStrategy();
        _;
    }

    /// @notice Gates registerCurrency (Task 4) to the bound ViFiFactory, the same way
    /// onlyFloatStrategy gates the float pair to the bound strategy.
    modifier onlyFactory() {
        if (msg.sender != factory) revert NotFactory();
        _;
    }

    /// @notice Gates `expansion` and `contraction` to the bound router. It runs BEFORE the
    /// body, which is what makes an unbound core answer `NotRouter` rather than whatever the
    /// body would have reached first — measured: without it an unbound core reverts
    /// `UnknownCurrency`, a true statement about the wrong question.
    modifier onlyRouter() {
        if (msg.sender != router) revert NotRouter();
        _;
    }

    /// @notice Gates every OPERATING door onto a VFE that Theorem 2 has closed: `expansion` and
    /// `contraction`, `pushToHub`/`pullFromHub`, `addDepth`/`removeDepth`, and the airlock's
    /// `deployHubToHeadroom`/`convertExcessHeadroom`. Canon closes the venue and not merely the
    /// position -- a VFE past the collateral-driven stage "is no longer a functioning venue and
    /// terminates" (`core-maths.md:429`) -- and Theorem 2 holds what is left "static awaiting
    /// collection" (`:848`), so there is no row left for any of the eight to book.
    /// @notice IT IS `notTerminated` AND NOT `onlyTerminated`-SHAPED BECAUSE IT GATES A DIFFERENT
    /// THING. Every `only*` above tests `msg.sender`; this tests the SUBJECT the call names. One
    /// prefix per kind of guard is what lets a reader tell from the signature alone whether a
    /// refusal will be about who called or about what they pointed at -- `expansion` carries both
    /// and answers `NotRouter` first, which is the caller gate correctly outranking the subject.
    /// @notice WITHOUT THIS GATE, `pushToHub` SUCCEEDS. Not a wrong revert -- a SILENT SUCCESS:
    /// the float pays 1 USDC into a closed venue's `H_U`, a book that has no door left to pay it
    /// back out of, and the caller is told nothing. MEASURED, by deleting the modifier and
    /// re-running the eight refusal tests. That single line is the strongest reason the gate runs
    /// at all, and it is why the gate rather than each body's own arithmetic is the right shape.
    /// @notice THE OTHER SEVEN ANSWER TRUTHFULLY, ABOUT THE WRONG QUESTION, which is the second
    /// reason. Same measurement: `expansion` reverts "ERC20: transfer amount exceeds allowance"
    /// and `contraction` `ERC20InsufficientAllowance`, both about a token leg; `pullFromHub`,
    /// `addDepth` and `deployHubToHeadroom` answer `PullExceedsHub(_, 0)`; `removeDepth` answers
    /// `ParkedFiatShortfall`; `convertExcessHeadroom` answers `HeadroomWithinCap`. Every one is a
    /// downstream consequence of the partition having already emptied `H_U`, `Q_U` and `C_U`, so
    /// a caller reads "this hub is empty" where the truth is "this venue is closed forever".
    /// @notice WHICH IS WHY IT RUNS BEFORE THE BODY, at FRE-PI's F step and exactly as
    /// `onlyRouter` above: closure is answered before any door considers its own arguments.
    /// @notice AN UNKNOWN ID FALLS THROUGH IT DELIBERATELY. An unregistered entry reads
    /// `terminated == false`, so the body's own `_currency(id)` still answers `UnknownCurrency`
    /// and this gate never claims a currency that does not exist has been closed.
    /// @dev The deployer gate, as a modifier rather than ten hand-written copies of
    /// `if (msg.sender != deployer) revert NotDeployer();`. It is the most-used gate in this
    /// file and was the only one of the four not written as one, which is the whole of the
    /// finding.
    /// @dev The body is delegated out of the modifier for the reason `_notTerminated` states
    /// below and measures: AGENTS.md section 6 prescribes it "to shrink bytecode", and an
    /// inlined modifier body is emitted once per door it hangs on. Ten doors is more than the
    /// eight that bought 160 bytes there.
    /// @dev ON THE SIX DOORS THAT ALSO TAKE `notTerminated`, THIS MODIFIER COMES SECOND, and
    /// the order is load-bearing rather than stylistic: modifiers run left to right, and the
    /// ten sites this replaces all wrote the deployer check as the first statement of the
    /// BODY -- which runs after every modifier. Listing `onlyDeployer` first would make a
    /// terminated currency report `NotDeployer` to a non-deployer where it reports
    /// `CurrencyTerminated` today.
    /// @dev IT IS `deployer`, AN IMMUTABLE, AND NOT AN OWNER ROLE. Nothing transfers it and
    /// nothing renounces it; every door it gates is either a one-shot binding or an operation
    /// the deploying address drives, which is why this file carries no `Ownable` and no
    /// two-step handover to go with it.
    modifier onlyDeployer() {
        _onlyDeployer();
        _;
    }

    /// @dev The gate's body, delegated out of the modifier -- see the modifier's docblock, and
    /// `_notTerminated` below for the measurement the delegation rests on.
    function _onlyDeployer() internal view {
        if (msg.sender != deployer) revert NotDeployer();
    }

    /// @notice IT GATES THE DOORS AND NOT THE ROWS. `_mint`, `_mintLegs`, `_deployToHeadroom` and
    /// `_burn` carry no check of their own -- `terminate` composes two of them internally and
    /// must not be refused by its own rule -- so a NEW external caller of any internal row has to
    /// take this modifier with it.
    modifier notTerminated(bytes32 id) {
        _notTerminated(id);
        _;
    }

    /// @dev The gate's body, delegated out of the modifier rather than inlined into it, which is
    /// the ONE place this file departs from its three `only*` neighbours. AGENTS.md section 6
    /// prescribes exactly this "to shrink bytecode", and here the rule bites where it does not on
    /// them: they compare `msg.sender` against one immutable and are applied to one or two
    /// functions each, while this takes a parameter, does a mapping lookup and hangs on EIGHT
    /// doors -- so an inlined body is emitted eight times. MEASURED at `optimizer_runs = 200`
    /// with `via_ir`: inlined 25,751 bytes, delegated 25,591, so the departure buys 160 bytes.
    /// `MetaVifi` is past EIP-170 either way (see the size note on the contract), which is
    /// precisely why bytes given back for no behavioural cost are worth taking.
    function _notTerminated(bytes32 id) internal view {
        if (currencies[id].terminated) revert CurrencyTerminated(id);
    }

    constructor(address usdc_, address poolManager_, address positionManager_, uint256 rrMax_) {
        if (rrMax_ < 1e18) revert RrMaxBelowPar(rrMax_);
        usdc = IERC20(usdc_);
        poolManager = IPoolManager(poolManager_);
        positionManager = IPositionManager(positionManager_);
        deployer = msg.sender;
        rrMax = rrMax_;
    }

    /// @notice One-time binding of the float strategy. The core is constructed before
    /// the strategy exists (the strategy's constructor takes the core), so this can't be
    /// a constructor argument. Callable only by the deploying address, and only once —
    /// the float custodies real USDC, so nothing may re-point it afterward.
    function setFloatStrategy(address strategy) external onlyDeployer {
        if (floatStrategy != address(0)) revert FloatStrategyAlreadySet();
        if (strategy == address(0)) revert ZeroFloatStrategy();
        floatStrategy = strategy;
    }

    /// @notice One-time binding of the currency factory. Mirrors setFloatStrategy exactly:
    /// callable only by the deploying address, and only once — registerCurrency (Task 4)
    /// moves real USDC out of the float, so nothing may re-point it afterward.
    function setFactory(address factory_) external onlyDeployer {
        if (factory != address(0)) revert FactoryAlreadySet();
        if (factory_ == address(0)) revert ZeroFactory();
        factory = factory_;
    }

    /// @notice One-time binding of the router. Mirrors setFactory and setFloatStrategy
    /// exactly: callable only by the deploying address, and only once — the router is the
    /// only address that may mint claims against escrow, so nothing may re-point it.
    function setRouter(address router_) external onlyDeployer {
        if (router != address(0)) revert RouterAlreadySet();
        if (router_ == address(0)) revert ZeroRouter();
        router = router_;
    }

    /// @notice One-time binding of the AYC venue. Mirrors setFactory and setRouter exactly:
    /// callable only by the deploying address, and only once — the venue custodies real
    /// dollars the core must be able to pay back out, so nothing may re-point it and strand
    /// them at the old one.
    function setAdapter(address adapter_) external onlyDeployer {
        if (address(adapter) != address(0)) revert AdapterAlreadySet();
        if (adapter_ == address(0)) revert ZeroAdapter();
        adapter = BaseAYCAdapter(adapter_);
    }

    /// @notice Canon's P1 entry (`core-maths.md:294-303`): takes `gamma` off the gross input,
    /// mints VARQ's two legs out of the remainder via `_mint`, and immediately swaps ALL of the
    /// minted R forward through the vpAMM for additional F, paying `to` everything the operation
    /// produced. Gated on the bound router.
    /// @dev `usdcIn` IS CANON'S `Delta^in_U`, THE GROSS. What mints is `Delta_U =
    /// Delta^in_U(1-gamma)` and what the caller pays is the whole `Delta^in_U`; the difference
    /// splits `alpha`/`beta` into `Q_U` and `B_U` (`:303`). All of that lives in `_mint`, which
    /// is why nothing about the fee is visible in the body below — see its docblock for why the
    /// charge sits there and not in `_mintLegs`, which P7's `addDepth` shares.
    /// @dev THE FEE DOES NOT REACH THE SWAP, AND THAT IS WHAT MAKES IT WORKABLE AT ALL. `gamma`
    /// is taken on the USDC before either leg is minted, so the vpAMM still trades against a
    /// fee-free constant product — canon's "the swap and the quadratic are fee-free physics"
    /// (`:371`, Remark 4). A fee charged inside the pool instead breaks the exit outright, which
    /// is measured rather than argued and is why `ViFiFactory` refuses `vpammFee` by name.
    /// @dev THE SWAP LEG MINTS NOTHING. `Delta^swap_F` comes out of `Y_F`, which is
    /// already counted in `S_F` — crediting `zF` with it books a real transfer INTO
    /// custody's holdings, not new supply. Canon's own supply line for this operation is
    /// `S_F' = S_F + Delta_F`, the mint leg alone; conflating the two would inflate `S_F`
    /// and silently break `P_R = S_F / S_R` for every later operation.
    /// @dev BOTH PARKED BOOKS END EXACTLY WHERE THEY STARTED. `_mint` credits
    /// `zR += Delta_R` and `zF += Delta_F`; the forward swap moves all of `Delta_R` into
    /// the pool (`zR -= Delta_R`) and returns `Delta^swap_F` out of `Y_F` into custody
    /// (`zF += Delta^swap_F`); paying the user `Delta^out_F = Delta_F + Delta^swap_F`
    /// debits `zF` by exactly that. A completed expansion is parked-book-neutral — the
    /// parked layer is a transit lounge for expansion, not a destination.
    /// @dev THE TWO EFFECTS ABOVE COME FROM TWO DIFFERENT SOURCES, NOT BOTH FROM A
    /// READBACK OF THE SWAP. `zR` is debited by `mintedR` — the amount HANDED to the
    /// router, known before the call — while `zF` is credited by `swapF`,
    /// `swapRForF`'s actual RETURN value, which cannot be known before it. Booking `zR`
    /// off the input rather than a readback is safe specifically because `swapRForF`'s
    /// own `IncompleteFill` guard (`ViFiRouter.sol:108`) reverts unless the router
    /// consumed exactly `mintedR` — so by the time this line runs without having
    /// reverted, "handed to the router" and "actually moved" are already the same
    /// number BY THE ROUTER'S OWN CONSTRUCTION, not by anything re-checked here. `zF`
    /// has no equivalent upstream guard bounding the output leg, so it is read from
    /// `swapF` itself rather than a recomputed expectation.
    /// @dev THE R-LOCATION REASSERTION IS THIS CALL'S OWN FRE-PI P STEP, over real
    /// balances, not a courtesy — `expansion` is the first operation that moves R between its
    /// two locations (ledger ruling D1), and Proposition 9's partition-completeness
    /// (`:673`) rests on it holding.
    /// @dev NO `minFOut` / SLIPPAGE BOUND ON THE SWAP LEG — deliberate, not an
    /// oversight (ledger ruling D4). `expansion` swaps at whatever price the pool quotes;
    /// a route-level minimum is task 4b's `amountOutMinimum`, composed around this call
    /// rather than threaded through it.
    function expansion(bytes32 id, uint256 usdcIn, address to)
        external
        onlyRouter
        notTerminated(id)
        returns (uint256 ftOut)
    {
        (uint256 mintedF, uint256 mintedR, Currency storage c) = _mint(id, usdcIn);

        IERC20(address(c.rt)).forceApprove(router, mintedR);
        uint256 swapF = IRouterSwap(router).swapRForF(id, mintedR);

        c.zR -= mintedR; // Delta_R leaves the parked book for the pool
        c.zF += swapF; // Delta^swap_F arrives from Y_F
        ftOut = mintedF + swapF; // Delta^out_F = Delta_F + Delta^swap_F
        c.zF -= ftOut; // paid out below

        IERC20(address(c.ft)).safeTransfer(to, ftOut);

        // FRE-PI's P step: the mint and the forward swap are the first operation that moves R
        // between its two locations.
        _assertRLocation(c);
    }

    /// @notice Canon's P2 exit (`core-maths.md:294` Definition 7, `:345-351` the flow): buys
    /// back `Delta^opt_R` of R from the vpAMM with part of the committed fiat, exercises it
    /// against the rest at `P_R`, takes `gamma` off the redeemed dollars and pays `to` the
    /// remainder. Gated on the bound router.
    /// @dev THE FEE IS A TERMINAL SKIM AND THE PLACEMENT IS THE WHOLE POINT. Canon's P2 terms
    /// are `E_U' = E_U - Delta^out_U`, `Q_U' = Q_U + alpha*Delta_U*gamma`,
    /// `B_U' = B_U + beta*Delta_U*gamma` (`core-maths.md:351`) with
    /// `Delta^out_U = Delta_U(1-gamma)` (`:348`) -- so the base is `Delta_U`, the amount
    /// `ExitMath.optimalR` has ALREADY decided to redeem, and the charge lands on the USDC on
    /// its way out. Nothing upstream of the quadratic sees it: `exitF` reaches `optimalR`
    /// untouched, the vpAMM leg trades against a fee-free constant product, and the exercise
    /// leg burns `Delta^opt_R * P_R` of fiat exactly as it did at `gamma = 0`. Remark 4 states
    /// the rule as a design constraint rather than a convention -- "the fee is a terminal skim
    /// on the USDC leg; the swap and the quadratic are fee-free physics" (`:371`).
    /// @dev AND THE ASYMMETRY AGAINST P1 IS DELIBERATE, NOT AN OVERSIGHT TO TIDY. `_mint`
    /// charges on `Delta^in_U`, the GROSS USDC in, before either leg is minted (`:303`); this
    /// charges on `Delta_U`, the redeemed USD, AFTER the root has been solved. Moving this one
    /// earlier -- shrinking `exitF` before `optimalR`, or scaling `optR` down by `(1-gamma)` --
    /// re-prices the quadratic against fiat the user did not commit and reintroduces exactly
    /// the failure a vpAMM fee produces: `ExerciseShortfall`, measured at ~100.21 fiat units on
    /// a path whose fee-free cost is 1 raw unit (`test/FeeParity.t.sol`, and the reason
    /// `ViFiFactory` refuses `vpammFee` by name). `Fees.t.sol` pins the placement by mutation.
    /// @dev `_fund` IS SIZED ON THE GROSS `redeemed`, THE PAYMENT ON THE NET. The venue draw
    /// answers "how many dollars must be liquidated to idle USDC", and the skim is what the
    /// protocol keeps out of them, so the fee's own dollars land here as idle balance backing
    /// `c.qU`/`c.bU` rather than staying in sUSDS. Sizing the draw on `usdcOut` instead would
    /// also pay -- the transfer only needs the net -- and would leave the fee earning; the
    /// gross is chosen so that a bucket credited in this call is backed by dollars that are
    /// already here, which is the same posture `_mint` takes on the entry.
    /// @dev THE MIRROR OF `expansion`, not a fresh design -- where `expansion` mints fresh legs
    /// and swaps R forward, this call buys R backward and burns it. Two places the mirror is
    /// deliberately NOT exact are called out below.
    /// @dev SUBTLETY 1, canon's own correction against `vfe-maths` §4.2 (`:355`): burns
    /// EXACTLY `Delta^opt_R * P_R` of FT, never `exitF - refund`. The swap leg `fIn` is paid
    /// straight into the pool's `Y_F` -- it stays inside `S_F`, relocated rather than
    /// destroyed -- so burning any more than the exercised leg would double-count it and
    /// understate `S_F` for every mark taken afterward.
    /// @dev SUBTLETY 2: `Delta^ref_F` is the whole point of Definition 7 -- zero at the
    /// mathematical optimum, a raw unit or two in fixed point -- and it is TRANSFERRED back
    /// to `to` rather than left on this contract's balance, which is where it would
    /// otherwise sit forever: nothing else in this function ever spends it.
    /// @dev D2 (PRE-FLIGHT RULING): pays through `_fund` + `_bookFriction`, exactly
    /// `drawFloat`'s shape, because the dollars this call owes may currently be earning in
    /// sUSDS (M2c). A plain `usdc.safeTransfer` would revert on every contraction that lands
    /// while the float is deployed.
    /// @dev D1 (PRE-FLIGHT RULING): the same `S_R = X_R + Z_R` reassertion `expansion` makes,
    /// over real balances -- `contraction` is the second, opposite-direction operation that
    /// moves R between its two locations.
    /// @dev `Z_R`/`Z_F` ARE NEVER TOUCHED, unlike `expansion`'s parked-book round trip. The
    /// fiat this call moves never transits the parked ledgers: it arrives from the caller,
    /// splits into the pool payment and the burn, and any remainder returns to `to`
    /// directly -- there is no freshly minted leg staged in `zR`/`zF` for it to pass through.
    /// @dev THE APPROVAL IS NOT CAPPED AT `exitF`. It is `type(uint256).max`, reset to zero
    /// after the swap. `swapFForRExactOut`'s OWN `maxFIn` PARAMETER (passed as `exitF`) is
    /// the intended cost ceiling, enforced by ITS named `MaxFInExceeded` -- capping the
    /// approval at the same number is redundant on the path that stays under it and, on the
    /// path that does not, WRONG: `ViFiRouter._settle` would hit `ERC20InsufficientAllowance`
    /// while pulling the real (over-ceiling) cost, before the router's own check ever runs,
    /// so the caller would see a raw OZ error instead of the named protocol one. An unlimited
    /// approval is safe here specifically because a revert (either guard) unwinds the whole
    /// call, so nothing is ever actually overspent.
    /// @dev THE FLOOR ON `redeemed` KEEPS A SUB-UNIT OF DUST ON `C_U`, not the exact
    /// `Delta C_U = 0` canon's Proposition 4 states (`:357`). `S_R` falls by the full WAD
    /// `optR` (`c.rt.burn`) while `S_U`/`c.sU` falls by `optR` floored to 6dp -- up to one
    /// raw USDC unit less -- so `C_U = S_U - S_R` rises by that unit per exit. Favor-the-
    /// protocol, per this file's own rounding convention, and the same order of dust every
    /// 6dp/18dp boundary in this contract already carries (`_mint`'s `ftOut`, `ExitMath`'s
    /// own floor); left unswept rather than invented a sub-cent accounting entry to zero it.
    /// @dev THE SKIM DOES NOT DISTURB THAT DUST, AND `gamma` IS ABSENT FROM `Delta C_U` BY
    /// CANON'S OWN ROW. Proposition 4's row opens `(-Delta_U, -Delta_U, ...)` (`:357`) -- both
    /// `S_U` AND `S_R` fall by the GROSS `Delta_U`, and its proof reads the consequence off
    /// them, `Delta C_U = -Delta_U - (-Delta_U) = 0` (`:359`). That is why `c.sU` is debited
    /// by `redeemed` and never by `usdcOut`. Debiting the net instead would leave `gamma*Delta_U`
    /// of escrow standing behind supply that had already been burned -- `C_U` inflated by the
    /// whole fee on every exit, and the fee counted twice: once in `c.qU`/`c.bU` and again as
    /// headroom.
    /// @dev AND `navL()` COUNTS IT NOW, which it did not before `C_U` had a term. The unit is
    /// real backing the protocol keeps against a claim it burned in full, so a nav that
    /// dropped it was understating the vault by exactly the residue every exit leaves.
    /// `Route.t.sol`'s round trip asserts the two moves are the same move.
    function contraction(bytes32 id, uint256 exitF, address to)
        external
        onlyRouter
        notTerminated(id)
        returns (uint256 usdcOut)
    {
        Currency storage c = _currency(id);
        // P_R inlined rather than `pR(id)`, which would repeat the `_currency` lookup and
        // its `UnknownCurrency` check this line already paid for -- the same collapse
        // `a2dea78` made in `_mint`.
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        (uint256 xR, uint256 yF) = _reserves(c);

        uint256 optR = ExitMath.optimalR(exitF, xR, yF, rate); // Delta^opt_R
        uint256 redeemed = optR / USDC_TO_WAD; // Delta_U = Delta^opt_R; 1 R is par 1 USD, floored to 6dp
        uint256 fee = Math.mulDiv(redeemed, c.gamma, 1e18); // Delta_U * gamma, the terminal skim
        usdcOut = redeemed - fee; // Delta^out_U = Delta_U(1-gamma)
        // Hoisted here, before any interaction: every figure above is fully determined by
        // `optR`, which is already known, so there is no reason for these effects to wait
        // behind four interactions the way they did before (FRE-PI).
        c.sU -= redeemed; // S_U' = S_U - Delta_U, the supply leg, on the GROSS
        {
            (uint256 alphaShare, uint256 betaShare) = _splitFee(c, fee);
            c.qU += alphaShare; // Q_U' = Q_U + alpha*Delta_U*gamma
            c.bU += betaShare; // B_U' = B_U + beta*Delta_U*gamma
        }

        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(this), exitF);

        IERC20(address(c.ft)).forceApprove(router, type(uint256).max);
        uint256 fIn = IRouterSwapExactOut(router).swapFForRExactOut(id, optR, exitF);
        IERC20(address(c.ft)).forceApprove(router, 0);

        uint256 available = exitF - fIn; // Delta_F*; exitF >= fIn is the router's own MaxFInExceeded
        uint256 required = Math.mulDiv(optR, rate, 1e18); // Delta^opt_R * P_R, the exercise leg
        if (available < required) revert ExerciseShortfall(available, required);
        uint256 refund = available - required; // Delta^ref_F

        _burn(c, required, optR); // subtlety 1
        if (refund > 0) IERC20(address(c.ft)).safeTransfer(to, refund); // subtlety 2

        // THE DRAW IS SIZED ON THE NET, NOT THE GROSS, and the brief that specified this task
        // said otherwise. Only `usdcOut` leaves the contract; the skim stays as `Q_U`/`B_U`,
        // and canon `:89` makes buckets "accounting, not earmarked assets: the asset side is a
        // pooled mix of USDC and approved yielding collateral" -- so fee income needs no idle
        // dollars standing behind it. Drawing the gross would liquidate `Delta_U * gamma` out
        // of the venue on every exit, pay PSM3's rounding on it (`_bookFriction`, charged to
        // `aU`), and leave it sitting idle instead of earning.
        _bookFriction(_fund(usdcOut));
        usdc.safeTransfer(to, usdcOut);

        // FRE-PI's P step: the buy-back and the exercise are the second operation that moves R
        // between its two locations.
        _assertRLocation(c);
    }

    /// @notice Pulls USDC from the float strategy into the float.
    function putFloat(uint256 amount) external onlyFloatStrategy {
        aU += amount;
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @notice Returns USDC from the float to the float strategy, bounded by maxDraw().
    /// @dev No separate "committed" counter: when the core later deploys float into a
    /// position, registerCurrency decrements aU and the value reappears in that currency's
    /// marks -- the position and the `Z_F` it parks -- which is what keeps navL()
    /// conserved across a deployment, net of the `W_F` the Issuer really takes away.
    /// @dev THE BOUND IS `aU`, THE LEDGER, AND DELIBERATELY NOT THE IDLE USDC BALANCE. The
    /// bucket is what says how much is allocatable; where the assets backing it happen to
    /// sit is the venue's problem, and `_fund` below is what makes that true. A `maxDraw`
    /// that read the balance would refuse a perfectly legitimate draw for no reason except
    /// that the dollars were busy earning.
    /// @dev STRICT FRE-PI, AND THE `_bookFriction` LINE IS THE P STEP RATHER THAN AN EFFECT.
    /// `aU` falls by the draw BEFORE the venue is touched, so a reentrant path -- which would
    /// have to be the bound strategy itself, since the gate is on -- cannot see a float that
    /// still counts the dollars it is being paid. What follows the pull is an invariant
    /// restoration: the venue kept a raw unit or so of the position beyond what it paid out,
    /// and that shortfall is booked against the float or the whole draw is refused.
    /// @dev A DRAW OF THE WHOLE FLOAT IS REFUSED WHILE THE DOLLARS ARE DEPLOYED, by
    /// `FrictionExceedsFloat` rather than by an underflow, and that is the right answer
    /// rather than an inconvenience. `aU` is zero by then, so the friction has nowhere left
    /// to go but a currency's escrow -- canon's impairment waterfall, deliberately unbuilt
    /// (D32). The float can draw `maxDraw()` when nothing is deployed, and `maxDraw() - 1`
    /// when everything is.
    function drawFloat(uint256 amount) external onlyFloatStrategy {
        uint256 max = maxDraw();
        if (amount > max) revert DrawExceedsMax(amount, max);

        aU -= amount;
        _bookFriction(_fund(amount));

        usdc.safeTransfer(msg.sender, amount);
    }

    /// @notice Canon's float leg `A_U -> H_U` (`core-maths.md:417`): commits float to one
    /// currency's hub, where it is allocated to that VFE but not yet deployed.
    /// @dev THE ROW IS `(0, 0, 0, 0, +d | 0, +d)` AND IT IS `M_U`-NEUTRAL, not an FSM edge.
    /// `Delta H_U = +d` and `Delta E_U = +d` for this VFE, `Delta A_U = -d` for the
    /// singleton, and every other column is zero — no supply moves, no position moves, no
    /// dollar leaves this contract. The USDC balance is untouched on purpose: this is a
    /// RECLASSIFICATION, the same shape as `registerCurrency`'s `aU -> sU` line, and a
    /// version that transferred anything would be booking a location change as a payment.
    /// @dev `navL()` CANNOT MOVE ACROSS THIS CALL, and that is the property worth stating
    /// at the ABI rather than in a test alone. `navL()` sums `aU` plus, per currency,
    /// `hU + (position + parked)/1e12`; this subtracts `amount` from the first term and adds
    /// exactly `amount` to the second, both in the same 6-dp domain with no division
    /// between them. A hub in WAD, or a hub `navL()` did not read, would make committing
    /// float either destroy or invent vault equity — which is precisely the defect the
    /// buffer's old home in `aU` did not have and any careless split would introduce.
    /// @dev BOUNDED BY `maxDraw()`, THE SAME CEILING `drawFloat` CARRIES, and reverting with
    /// the same `DrawExceedsMax` rather than a near-duplicate error: the float is a single
    /// ledger and this is a third claim on it, alongside `drawFloat` and
    /// `registerCurrency`. No `_fund` call and no friction line, because no dollars leave —
    /// `_fund` exists to make the ASSETS follow a bucket out of the contract, and nothing
    /// here goes out.
    /// @dev DEPLOYER-GATED, NOT `onlyFloatStrategy`. Canon's actor for this row is the
    /// Allocator (`core-maths.md:605`), which this POC does not have (RBAC is out of scope
    /// for this milestone). Of the gates that exist, the deployer's is the one this belongs
    /// to: `deployIdle` already takes it as an OPERATION rather than a pointer (DESIGN.md's
    /// "Core state-setting convention", tier 1), so this is not once-only either.
    /// `onlyFloatStrategy` would be the wrong reading — that gate
    /// exists to make the Yearn vault the only thing that can move float IN AND OUT of the
    /// protocol, and this moves float neither in nor out.
    function pushToHub(bytes32 id, uint256 amount) external notTerminated(id) onlyDeployer {
        Currency storage c = _currency(id);
        uint256 max = maxDraw();
        if (amount > max) revert DrawExceedsMax(amount, max);

        aU -= amount;
        c.hU += amount;
    }

    /// @notice Canon's float leg in the other direction, `H_U -> A_U` (`core-maths.md:417`):
    /// returns undeployed hub capital to the float.
    /// @dev THE EXACT MIRROR OF `pushToHub`, row `(0, 0, 0, 0, -d | 0, -d)`, and it is the
    /// half that carries canon's ACCESS INVARIANT (`core-maths.md:423`): "vifiUSDC redeems
    /// from `A_U` only; value committed to a VFE returns to the float solely via
    /// `H_U -> A_U`". This function is that sole door. Its existence is what makes the
    /// bound in `pushToHub` a commitment rather than a one-way loss.
    /// @dev THE BOUND IS `c.hU` AND NOTHING ELSE. Only capital sitting in THIS currency's
    /// hub may return; a pull that read the singleton, or that fell back to another
    /// currency's hub, would let one VFE's committed capital be withdrawn against another's
    /// books. `PullExceedsHub` names both sides so the refusal is legible rather than an
    /// underflow panic.
    /// @dev `navL()` IS UNCHANGED HERE FOR THE SAME REASON IT IS IN `pushToHub`, with the
    /// signs reversed — which makes a push/pull round trip exactly `navL()`-neutral and
    /// `aU`-restoring, not merely approximately so: both legs are integer 6-dp moves with
    /// no rounding anywhere on the path.
    function pullFromHub(bytes32 id, uint256 amount) external notTerminated(id) onlyDeployer {
        Currency storage c = _currency(id);
        if (amount > c.hU) revert PullExceedsHub(amount, c.hU);

        c.hU -= amount;
        aU += amount;
    }

    /// @notice Canon's P7 (`core-maths.md:406`), the hub's deploy into AMM depth,
    /// `H_U -> XYZ` = *mint-to-parked* o *balanced push*: `usdcFromHub` dollars leave this
    /// currency's hub, mint a fresh VARQ pair into its parked books, and the largest
    /// balanced slice that mint affords enters the vpAMM at the live `rho`.
    /// @dev THE ROW IS `(+u, +u*lambda, 0, 0, -u | +u(1-lambda), 0)` (`core-maths.md:406`)
    /// AND IT IS `E_U`-NEUTRAL: `Delta S_U = +u` against `Delta H_U = -u`, so the identity
    /// `Delta E_U = Delta S_U + Delta Q_U + Delta B_U + Delta H_U` closes at zero. `A_U` is
    /// untouched — this passage spends committed capital, never float — and no dollar leaves
    /// the contract, so the singleton bound's `aU + Sum(sU + hU)` is invariant across it.
    /// @dev THE ROW'S `C_U` TERM IS WIRED AND IT IS LIVE. Canon's P7 carries
    /// `Delta C_U = +u(1-lambda)` (`:603`) — the above-par premium an issuance pays when the
    /// funding rule throttles it. Nothing here books it, and nothing here needs to:
    /// `C_U = S_U - S_R` (`core-maths.md:72`) is derived, so this call's `Delta S_U = +u`
    /// against `_mintLegs`' `Delta S_R = +u*lambda` IS that term, for any `lambda` the rule
    /// ever produces. `cU(id)` moves across a P7 by exactly `u(1-lambda)` — up in a
    /// devaluation, down in a strengthening — with no credit written anywhere.
    /// @dev IT IS THEREFORE A `C_U` SPENDER AS WELL AS A FILLER, and it is the larger one:
    /// canon's actor here is the Allocator, so P7 sizes are set by policy rather than by
    /// whatever a user brings. At `FR > 1` this path draws the subsidy down, and I2's budget
    /// bounds what it may spend — canon's split governs "all lambda-paying issuance — P1
    /// expansions and P7 deploys alike" (`:236`), and this row inherits it from the one
    /// shared `_mintLegs` rather than repeating it. `u` above `C_U/(lambda-1)` deploys in two
    /// legs and lands the purse on exactly zero, the same as a P1 of the same size.
    /// @dev IT IS NOT SUPPLY-NEUTRAL, AND A READING THAT SAYS SO HAS CONFUSED THE COMPOSITE
    /// WITH ITS SECOND LEG. Canon `:608` says P7's "parked-to-pool transfer leg moves no
    /// supply at all" — the PUSH leg, which is the balanced slice below. The MINT leg
    /// carries `Delta S_R = +u*lambda` explicitly in the Theorem 1 table (`:603`) and
    /// `Delta S_F = +u*O_R` in the P7 bullet (`:406`, `Z_F += u O_R`). What is assertable,
    /// and what the tests assert, is that the supply change across this whole call is the
    /// mint leg's AND NOTHING ELSE — which is the property that catches an extra mint or
    /// burn sneaking into a relocation.
    /// @dev CANON'S SLICE IS NOW LITERAL RATHER THAN REDUCED, which is a strengthening of
    /// this note and not a change to a line below it. `q = min(u*lambda, u*O_R/rho)` used to
    /// collapse to `min(u, u*O_R/rho)` because lambda was pinned; `_mintLegs` now hands this
    /// function `u*lambda` and `u*O_R` themselves, so the two arguments to the `min` ARE
    /// canon's, and its fiat-surplus test `O_R^2 >= rho*P_R` is read at the live `lambda = FR`
    /// it was written for. Neither is coded as a branch: `getLiquidityForAmounts` takes
    /// that `min` by construction (it is the smaller of the two legs' liquidities), so the
    /// fiat-surplus and fiat-bound cases are one line, exactly as canon claims ("one rule, no
    /// cases, no shortfall").
    /// @dev THE SLICE IS SIZED OFF THIS MINT'S OWN PROCEEDS, not off the whole parked books,
    /// and canon's `q` is written in `u` for that reason. Offering the standing `(Z_R, Z_F)`
    /// would let P7 sweep inventory that arrived by some other row into the pool — a second,
    /// unrowed relocation riding on this one.
    /// @dev `navL()` DOES NOT MOVE ACROSS THIS CALL WHILE `O_R = P_R`, AND THAT CONDITION IS
    /// LOAD-BEARING RATHER THAN INCIDENTAL. Writing the vault's whole mark as
    /// `S_R - V_F(W_F)` (canon's Proposition 1, quoted inside Proposition 8's own proof at
    /// `:669`), this call subtracts `u` from
    /// `hU`, adds `u` to `S_R`, and leaves `W_F` alone — so the only residue is
    /// `W_F*(1/D - 1/D')`, which is zero exactly when the mint leaves `P_R` where it found
    /// it, i.e. when `lambda*P_R = O_R`. At the live `lambda = FR = P_R/O_R` that reads
    /// `P_R^2 = O_R^2`, so the condition is still exactly `O_R = P_R` — the funding rule
    /// changed how the point is reached, not which point it is. It is where this POC sits
    /// while the oracle holds: genesis opens at `P_R = O_R` (`GenesisMath.f0 = X_R*O_R`),
    /// every leg that mints here mints fiat at `O_R` against R at `lambda`, which is
    /// `P_R`-preserving exactly at parity, and every leg that burns is `P_R`-neutral
    /// (Proposition 5). A rate move takes it off that point, and then P7 does move `navL`. Off that point P7 DOES move `navL`, in the direction canon intends —
    /// a mint above the protocol rate dilutes the circulating claim `V_F(W_F)` and the
    /// difference accrues to the vault — and calling that a defect would be calling canon's
    /// funding rule one.
    /// @dev DEPLOYER-GATED, for `pushToHub`'s reasons and no others: canon's actor is the
    /// Allocator (`:603`, the P7 row's actor column), this POC has no RBAC, and of the gates that exist the deployer's
    /// is the one an operation rather than a pointer takes (DESIGN.md tier 1).
    /// @dev BOUNDED BY `c.hU` AND REVERTING WITH `PullExceedsHub`, the same error
    /// `pullFromHub` carries, rather than a near-duplicate: this is a second claim on the one
    /// hub ledger, exactly as `pushToHub` is a third claim on the one float ledger and
    /// reuses `DrawExceedsMax` for it.
    function addDepth(bytes32 id, uint256 usdcFromHub)
        external
        notTerminated(id)
        onlyDeployer
        returns (uint256 rPooled, uint256 fPooled)
    {
        Currency storage c = _currency(id);
        if (usdcFromHub > c.hU) revert PullExceedsHub(usdcFromHub, c.hU);

        // === LEG 1: mint to parked. The hub pays; the escrow and both parked books grow.
        c.hU -= usdcFromHub;
        (uint256 mintedF, uint256 mintedR) = _mintLegs(c, usdcFromHub);

        // === LEG 2: the balanced push. Supply-neutral by construction -- it moves tokens
        // this contract already holds from the parked books into the position, and v4 prices
        // the slice off the pool's own `slot0`, so `rho` comes out bit-identical.
        (rPooled, fPooled) = _pushVpamm(c, mintedR, mintedF);
        c.zR -= rPooled;
        c.zF -= fPooled;

        // FRE-PI's P step, the same reassertion `expansion` and `contraction` make: the push
        // leg is the third operation that moves R between its two locations, and Proposition
        // 9's partition-completeness (`:673`) rests on `S_R = X_R + Z_R` holding after it.
        _assertRLocation(c);
    }

    /// @notice Canon's P8 (`core-maths.md:407`), the de-risk in the other direction,
    /// `XYZ -> H_U` = *balanced pull* o *exercise-from-parked*: converts `rOut` of this
    /// currency's redemption tokens back into hub dollars, draining the parked book first and
    /// reaching into the pool only for the shortfall.
    /// @dev THE ROW IS `(-r, -r, 0, 0, +r | 0, 0)` AND IT IS `E_U`- AND `C_U`-NEUTRAL.
    /// `Delta S_U = -r` against `Delta H_U = +r`; `Delta C_U = 0` because escrow and supply
    /// fall together; and `P_R` is untouched by Proposition 5's argument — the exercise burns
    /// `r` R against exactly `r*P_R` F, so `(S_F - r P_R)/(S_R - r) = P_R`. A de-risk that
    /// repriced the currency would be charging the remaining holders for the allocator's
    /// convenience.
    /// @dev THE PARKED LAYER DRAINS FIRST, and canon's reason is structural rather than a
    /// preference (`:377`): the parked books "sit one step from USD", so out-flows drain them
    /// by construction and the pool last. `Z_R` is spent before a single unit of `X_R` moves.
    /// @dev NO NAKED BURN EXISTS HERE. Canon's guard (`:407`): "`Z_R` leaves only by
    /// exercise-with-fiat (neutral) or termination cancellation — no naked burn ... a burn
    /// without exercise would reprice (`P_R = S_F/S_R` rises) and is a new instrument
    /// requiring its own ratification". So the fiat leg is not optional and its shortfall is
    /// a refusal (`ParkedFiatShortfall`), never a smaller burn.
    /// @dev `navL()` DOES NOT MOVE ACROSS THIS CALL, unconditionally — unlike P7, this leg
    /// needs no rate condition. Canon's E-8 guard (a) (`:409`): exercising `z` parked R
    /// "consumes marks `V_R(z) + V_F(z P_R) = z*rho/D + z*P_R/D = z` and yields `z` USD",
    /// which is why P8 "is a NAV-neutral reclassification at every step". The marks fall by
    /// exactly the dollars the hub gains, and the balanced pull that precedes the exercise
    /// moves the same value from the position mark to the parked mark at one `D`.
    /// @dev THE BOUND IS THE POINT: `Delta_R <= S^res_R` (Definition 8, `:379`; the removal
    /// bound is stated at `:385`), so the pool
    /// retains at least `Delta^max_R = x(W_F)` — the redemption depth the entire circulating
    /// supply would consume if it contracted at once. It reads on the POOL leg alone, not on
    /// `rOut`: parked R is not purchasable, so spending it cannot degrade what a departing
    /// holder can buy. `residualDepth(id)` computes it off `ExitMath.optimalR`, the same root
    /// `contraction` prices its exit with.
    /// @dev AND THE BOUND CANNOT BE THE BINDING ONE HERE — MEASURED AND PROVED, see
    /// `residualDepth`. The fiat the exercise needs runs out strictly earlier than the
    /// residual does, so `ParkedFiatShortfall` is what a caller reaching for too much
    /// actually hits unless the residual is checked FIRST, which is why it is. The order is
    /// deliberate: the residual is the senior claim (user redeemability), the parked fiat is
    /// a feasibility question, and a refusal should name the senior one.
    /// @dev IT EXERCISES WHAT THE PULL ACTUALLY DELIVERED, which is `rOut` or a wei under it,
    /// and RETURNS BOTH so the caller is never left to assume. v4 rounds a removal DOWN
    /// (`SqrtPriceMath.getAmount0Delta`'s `int128` overload, `:268`), so asking the pool for
    /// `Delta_R` can return `Delta_R - 1`; exercising the request rather than the delivery
    /// would underflow `zR` by that wei or, worse, book a burn the books did not fund.
    /// @dev THE DOLLAR LEG FLOORS TO 6 dp AND THE RESIDUE STAYS PROTOCOL-SIDE, exactly as
    /// `contraction`'s does: `S_R` falls by the full WAD `r` while `S_U` falls by `r` floored,
    /// so `C_U = S_U - S_R` rises by under one raw USDC unit per call. Favour-the-protocol,
    /// and the same order of dust every 6dp/18dp boundary in this contract already carries —
    /// booked rather than lost, since `navL()` reads `C_U` (`_headroom`).
    function removeDepth(bytes32 id, uint256 rOut)
        external
        notTerminated(id)
        onlyDeployer
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        return _removeDepth(id, rOut);
    }

    /// @dev P8's row with the gate and the closure check lifted off it, so that the ONE
    /// implementation of canon's de-risk serves both callers: the deployer-driven
    /// `removeDepth` above, and `realizeForLoss`, which sizes the same pull from the
    /// impairment residual instead of from a caller. Canon's stage 3a "introduces **no new
    /// primitive** -- it is a composition of P8, Theorem 2, and the write-down rows"
    /// (`core-maths.md:429`), and this split is what makes that literally true here rather
    /// than approximately: a second copy of the two legs is how the next correction to the
    /// exercise lands in one of them.
    /// @dev IT CARRIES NO `notTerminated` GATE AND ITS CALLERS ARE WHY, which is the rule the
    /// modifier's own docblock states -- "IT GATES THE DOORS AND NOT THE ROWS". `removeDepth`
    /// takes the gate. `realizeForLoss` cannot be refused by it (it is registry-wide, not
    /// addressed to one VFE) and does not need it: `liquidCapacity` returns zero for a
    /// terminated entry, so the driver's share for one is zero and the call is never made.
    function _removeDepth(bytes32 id, uint256 rOut) internal returns (uint256 rExercised, uint256 usdcToHub) {
        Currency storage c = _currency(id);
        // P_R, inlined for the reason `contraction` inlines it: `pR(id)` would repeat the
        // `_currency` lookup this line has already paid for. Read before anything moves; the
        // balanced pull below is supply-neutral, so it is the same number afterwards.
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());

        uint256 fromParked = Math.min(rOut, c.zR);
        rExercised = fromParked;

        // === LEG 1: the balanced pull, and only for what the parked book could not cover.
        uint256 fromPool = rOut - fromParked;
        if (fromPool > 0) {
            uint256 residual = residualDepth(id);
            if (fromPool > residual) revert RemovalExceedsResidual(fromPool, residual);

            (uint256 rPulled, uint256 fPulled) = _pullVpamm(c, fromPool);
            c.zR += rPulled;
            c.zF += fPulled;
            rExercised = fromParked + rPulled;
        }

        // === LEG 2: exercise from parked. Canon's row, and the only door `Z_R` leaves by.
        uint256 requiredF = Math.mulDiv(rExercised, rate, 1e18); // r * P_R
        // Cannot be hoisted into the requirements block: the pull above is what tops `Z_F` up
        // to `r*P_R`, so the question is only answerable on the post-pull state. A revert
        // unwinds the pull with it, so nothing is half-executed either way.
        if (requiredF > c.zF) revert ParkedFiatShortfall(requiredF, c.zF);

        usdcToHub = rExercised / USDC_TO_WAD;
        c.zR -= rExercised;
        c.zF -= requiredF;
        c.sU -= usdcToHub;
        c.hU += usdcToHub;
        _burn(c, requiredF, rExercised);

        // FRE-PI's P step, as in `addDepth`.
        _assertRLocation(c);
    }

    /// @notice Canon's P6 (`core-maths.md:420`), the airlock's deploy leg `H_U -> C_U`:
    /// moves `d` dollars out of this currency's hub and into its convergence purse, where
    /// they can pay for repricing.
    /// @dev THE ROW IS `(+d, 0, 0, 0, -d | +d, 0)` (`core-maths.md:602`) AND IT IS
    /// `E_U`-NEUTRAL. `Delta S_U = +d` against `Delta H_U = -d`, so the four-term escrow
    /// identity `E_U = S_U + Q_U + B_U + H_U` (`:147`) closes at zero. `Delta C_U = +d`
    /// follows from the identity rather than from a second write — see `cU` below — which is
    /// why there is no `c.cU` line here and why there could not be one that stayed honest.
    /// @dev THE `E_U`-NEUTRAL SUM IS `sU + hU`, NOT `sU + hU + cU`. `C_U` is not a fifth
    /// bucket: canon defines it as the derived over-collateralization `C_U = S_U - S_R`
    /// (`core-maths.md:72`, `:100`, `:149`) and deliberately leaves it OUT of the four-term
    /// escrow, which is why Theorem 1's table prints it after the bar rather than inside
    /// the identity being conserved (`:596`). A sum that added `cU` to `sU` would count the
    /// same dollars twice and move by `+d` across this call.
    /// @dev `navL()` CANNOT MOVE ACROSS THIS CALL, for `pushToHub`'s reason with the buckets
    /// swapped: `navL()` adds `hU` and `C_U` per currency, both at par and both outside the
    /// `USDC_TO_WAD` truncation the two marks share, so `-d` on the first and `+d` on the
    /// second cancel exactly with no rounding anywhere on the path.
    /// @dev DEPLOYER-GATED, unlike `convertExcessHeadroom` below, and canon draws that line
    /// itself. P6's actor column is **governance** (`:602`) because the deploy is "a *spend*
    /// of the capital owners' money in defense of a strengthening currency, gated
    /// accordingly" (`:420`); P5's is a keeper. This POC has no RBAC (milestone scope), so
    /// the spend takes the deployer gate `pushToHub` and `addDepth` take — an operation
    /// rather than a pointer, DESIGN.md tier 1.
    /// @dev BOUNDED BY `c.hU` AND REVERTING `PullExceedsHub`, the third claim on the one hub
    /// ledger after `pullFromHub` and `addDepth`, and reusing their error for the same reason
    /// they share it rather than a near-duplicate.
    function deployHubToHeadroom(bytes32 id, uint256 d) external notTerminated(id) onlyDeployer {
        Currency storage c = _currency(id);
        if (d > c.hU) revert PullExceedsHub(d, c.hU);

        _deployToHeadroom(c, d);
    }

    /// @notice Canon's P5 (`core-maths.md:419`), the airlock's convert leg `C_U -> H_U`:
    /// harvests the purse's excess over the reserve-ratio cap back to the hub, where it is
    /// withdrawable through `pullFromHub`. Reverts when the currency is inside its cap.
    /// @dev THE ROW IS `(-e, 0, 0, 0, +e | -e, 0)` (`core-maths.md:601`), the exact mirror of
    /// P6 and `E_U`-neutral on the same `sU + hU` sum.
    /// @dev THE THRESHOLD IS COMPUTABLE HERE FOR THE FIRST TIME. Canon harvests
    /// `e = C_U - (RR^max - 1) S_R` when `RR = S_U/S_R > RR^max`; both `C_U` and `RR` read on
    /// `S_R`, which this contract only started being able to name against `S_U` once the
    /// airlock separated the buckets. Substituting `C_U = S_U - S_R` collapses the harvest to
    /// `e = S_U - RR^max * S_R` — algebraically canon's expression, with no intermediate that
    /// can underflow when `RR < 1` and no second reading of `S_R`.
    /// @dev THE RETAINED LEG ROUNDS UP, so the purse is left at or ABOVE the cap and never a
    /// unit under it. Favour-the-protocol per this file's convention, and here that direction
    /// is the repricing capacity of a live currency rather than dust: a floor would harvest
    /// one unit too much on every call that does not divide exactly.
    /// @dev PERMISSIONLESS, AND THAT IS CANON'S OWN WORD FOR IT rather than a convenience.
    /// The P5 row's actor is a **keeper** and canon spells out why — "mechanical, a cap not a
    /// judgment" (`core-maths.md:419`): the judgment is `RR^max`, fixed at construction, and
    /// what is left is arithmetic anyone may run. AGENTS.md section 6 says permissionless
    /// keeper entry points carry no gate, and `markYield` already takes that shape here. The
    /// call is `navL()`-neutral and `E_U`-neutral, so there is nothing to grief: it moves
    /// dollars between two buckets of the same VFE, both marked at par, and can only fire
    /// above a cap it cannot itself move.
    /// @dev `S_R = 0` IS NOT A SPECIAL CASE AND IS NOT GUARDED. With no redemption tokens
    /// outstanding the cap retains `RR^max * 0 = 0` and the whole escrow is excess — canon's
    /// formula evaluated at the boundary, not an approximation of it. `rr(id)` reports that
    /// state as `type(uint256).max`, which is only ever an error payload here.
    function convertExcessHeadroom(bytes32 id) external notTerminated(id) returns (uint256 e) {
        Currency storage c = _currency(id);
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        uint256 retained = Math.mulDiv(rrMax, sR, 1e18, Math.Rounding.Ceil); // RR^max * S_R
        if (c.sU <= retained) revert HeadroomWithinCap(rr(id), rrMax);

        e = c.sU - retained; // (S_U - S_R) - (RR^max - 1) S_R
        c.sU -= e;
        c.hU += e;
    }

    /// @notice Moves idle USDC out of the core and into the AYC venue, where it earns.
    /// @dev Deployer-gated and repeatable — an OPERATION, not a pointer, so it takes the
    /// deployer gate without the once-only clause (DESIGN.md "Core state-setting
    /// convention", tier 1, the same shape as `seedVpamm`).
    /// @dev NOT bounded by `aU`. Canon `core-maths.md:89` makes the asset side a POOLED mix
    /// every bucket holds a pro-rata claim on, so the dollars standing behind `sU` are as
    /// deployable as the float's — bounding this at the float would leave every currency's
    /// escrow permanently idle for no accounting reason. The real bound is the idle balance,
    /// and USDC's own `transferFrom` is what enforces it: there is no second guard here
    /// restating a check the token already makes.
    /// @dev NO BUCKET IS RECLASSIFIED. `aU` is not credited, no `sU` is debited, and nothing
    /// is earmarked to the venue. The only ledger this touches is the friction below.
    /// @dev THE VENUE'S ROUNDING IS A REAL COST AND THE FLOAT PAYS IT. PSM3 floors twice on
    /// the way in — once converting USDC to sUSDS, once again when `valuationInUSDC` prices
    /// the position back — so the realizable value that lands is a raw USDC unit or two under
    /// what left. Measured on the pinned fork: exactly 1 unit on a 25,000e6 deposit into a
    /// fresh venue, and 0 on a later deposit whose two floors happened to cancel. Left
    /// unbooked those units are a genuine shortfall of backing against the buckets, and
    /// canon's singleton bound `M_U <= value(USDC) + value(AYC)` (`:154`) fails by exactly
    /// them the instant anything deploys. `A_U` absorbs it because `A_U` is the first stage
    /// of canon's own impairment waterfall (§5.5) and because putting the float to work is
    /// the float's decision; the alternative, splitting a one-unit residue pro-rata across
    /// every `sU`, costs a loop to book dust nobody can withdraw.
    /// @dev This is the FRE-PI P step, not an effect: the deposit happens, and then the
    /// ledger is corrected to whatever the venue actually realized. It cannot be computed
    /// first — `realized` is what PSM3 did, not what it was asked to do.
    function deployIdle(uint256 amount) external onlyDeployer {
        if (address(adapter) == address(0)) revert NoAdapter();

        uint256 before = aycValue();
        usdc.forceApprove(address(adapter), amount);
        adapter.deposit(amount);

        uint256 realized = aycValue() - before;
        aycMarked[address(adapter)] += realized;
        _bookFriction(realized < amount ? amount - realized : 0);
    }

    /// @notice Writes one currency into the registry and executes its genesis ledger:
    /// draws `X_R` from the float, mints `F_0` and `X_R`, puts `(X_R, Y_F)` into the vpAMM
    /// as a position this contract owns, sends `W_F` to the Issuer and parks `Z_F` here.
    /// @dev Gated on the bound `ViFiFactory` alone. Construction is the factory's (D16);
    /// custody, the float and the registry are this contract's, and this is the seam
    /// between them — which is why the money moves here and nowhere else.
    /// @dev `g` arrives already constructed rather than being recomputed: `GenesisMath`
    /// reverts before anything is deployed (DESIGN-createCurrency.md, the two refusals), so
    /// by the time this runs the construction is known feasible.
    /// @dev THE DRAW IS THE WHOLE PROVISION NOW, `g.xR + g.cU = Delta^gen_U`, and it lands
    /// in TWO buckets. `g.xR`, i.e. `(1-zeta)*Delta^gen_U`, funds the mint and reappears
    /// across this entry's marks: `V_R(X_R) + V_F(Y_F)` in the position and
    /// `V_F(Z_F) + V_R(Z_R)` in the parked books, which exhaust `X_R` less the `V_F(W_F)`
    /// handed to the Issuer — the whole of what `navL()` loses here. `g.cU`, the buffer
    /// `zeta*Delta^gen_U`, funds nothing and is booked straight to `c.hU`. The USDC itself
    /// does not move for either leg.
    /// @dev THE BUFFER USED TO STAY IN `aU` AND THAT WAS THE DEFECT THIS CLOSES. `maxDraw()`
    /// returns `aU`, so a buffer left in the float was indistinguishable from free float
    /// inside it and the float strategy could withdraw it — measured on the pinned fork at
    /// `zeta = 0.5`, provision 100,000, float 200,000 (`test/Airlock.t.sol`'s fixture, which
    /// carries the whole measurement): `maxDraw()` answered 150,000 when
    /// only 100,000 was ever free, and drawing it left a live currency with zero repricing
    /// capacity, violating canon's access invariant (`core-maths.md:423`) by exactly `C_U`.
    /// `maxDraw()` needed no change; the buffer needed to leave.
    /// @dev THE COMPOSITE IS COMPLETE AND THE GENESIS STATE IS NOW DEFINITION 10 EXACTLY.
    /// Canon (`core-maths.md:566`) says the buffer arrives "by the float-leg and P6 rows" — a
    /// composite of two rows, not one — and the milestone landed them one at a time. The
    /// float leg alone left `H_U = zeta*Delta^gen_U, C_U = 0`, a state canon does not
    /// describe; the `_deployToHeadroom` call below is the P6 row that closes it, so the
    /// published entry has `S_U = E_U = Delta^gen_U`, `H_U = 0` and
    /// `C_U = S_U - S_R = zeta*Delta^gen_U`, which is Definition 10 term for term.
    /// @dev `g.cU` HAS ITS CONSUMER, and that is the proof the bucket is real rather than a
    /// name. `GenesisMath` computed `zeta*Delta^gen_U` for four milestones and nothing read
    /// it. It is now the buffer's draw AND the value `cU(id)` reports afterwards, to the
    /// unit — which is only true because the two share one floor (`_headroom`).
    /// @dev THE `USDC_TO_WAD` FLOOR IS TAKEN ON EACH LEG SEPARATELY, not on the sum, so the
    /// two are booked at the same granularity every other 6-dp bucket in this contract uses.
    /// Both residues stay in `aU`, which is where the `g.xR` residue already went.
    function registerCurrency(bytes32 id, Currency memory c, GenesisMath.Genesis memory g) external onlyFactory {
        // Not `_currency(id)`: this is the inverse test, and re-registering would orphan the
        // first entry's two pools and push `id` into `currencyIds` a second time, which
        // navL() would then double-count.
        if (address(currencies[id].ft) != address(0)) revert CurrencyExists(id);
        // `ft`, `rt`, `vpammKey` and `ftIsCurrency0` arrive as four independent facts and
        // this function moves money against all four, so they are checked against each
        // other rather than trusted. A key naming some other pair would have `_mintVpamm`
        // size the position off THAT pool's slot0 and pay for it out of whatever the core
        // holds of those two currencies; an inverted
        // `ftIsCurrency0` swaps which leg amount is offered as amount0 and mints a position
        // of the wrong size against a correctly-named pool, silently. `onlyFactory` makes
        // both a factory bug rather than an attacker's move — but the core is the side
        // holding the money.
        (address lo, address hi) =
            address(c.ft) < address(c.rt) ? (address(c.ft), address(c.rt)) : (address(c.rt), address(c.ft));
        if (
            V4Currency.unwrap(c.vpammKey.currency0) != lo || V4Currency.unwrap(c.vpammKey.currency1) != hi
                || c.ftIsCurrency0 != (lo == address(c.ft))
        ) revert KeyMismatch(id);
        // The ssAMM key gets the same treatment, which the entry storing a bare `PoolId`
        // made impossible: a hash cannot be recomputed from the parts this contract holds,
        // so the id arrived trusted and unverified — the very gap the vpAMM key's check
        // closes, reappearing on the other book. With the whole key here it closes on both.
        // A key naming some other pair puts `S_G` and the G-book's reserves on a pool that
        // is not this currency's; a key that lost its hook names a REAL v4 pool rather than
        // an error, since `address(0)` in a `PoolKey` is a valid hookless vanilla one — and
        // that pool has no curve to price it and no `shares` row behind it.
        //
        // The hook is no longer read off the factory, because the factory no longer has one:
        // a `BaseCustomCurve` hook serves exactly ONE pool, so the factory takes a freshly
        // mined hook per currency instead (D30 reversed) and there is nothing factory-wide
        // left to compare against. The hook named by the key ANSWERS FOR ITSELF instead: it
        // binds its `PoolKey` one-shot inside its own `beforeInitialize` and hands the bound
        // key back, so `poolKey().toId() == ssammKey.toId()` says this hook really is the one
        // pricing this exact pool -- which is a STRONGER statement than the old read, not a
        // weaker one. The old check could only say "the key names the factory's hook"; an
        // unbound hook of the right address passed it. This one cannot be passed by a hook
        // that has not been initialised at all (its key is zero) nor by one bound elsewhere.
        //
        // `fee` and `tickSpacing` are the factory's constants and the core holds no copy, so
        // comparing them by equality could only assert agreement with a second copy invented
        // here. A `PoolId` is the hash of every field, so the one read above settles both
        // remaining fields -- and any field a future key gains.
        //
        // The zero clause is NOT subsumed and is the reason it is written separately: with no
        // hook, `poolKey()` is a call to an address with no code, which reverts with no data
        // at all. `address(0)` in a `PoolKey` is not an error to v4 but a valid, hookless
        // VANILLA pool, so this is a real misconfiguration to name rather than to panic on.
        address ssammHook = address(c.ssammKey.hooks);
        (lo, hi) = address(c.ft) < c.rwaFiat ? (address(c.ft), c.rwaFiat) : (c.rwaFiat, address(c.ft));
        if (
            ssammHook == address(0) || V4Currency.unwrap(c.ssammKey.currency0) != lo
                || V4Currency.unwrap(c.ssammKey.currency1) != hi
                || PoolId.unwrap(PoolIdLibrary.toId(ISsammHook(ssammHook).poolKey()))
                    != PoolId.unwrap(c.ssammKey.toId())
        ) revert KeyMismatch(id);
        // X_R is WAD; the float is USDC 6 dp. The floor can leave under one 6-dp unit of
        // X_R undrawn — both sides of that residue are core-held (the float keeps it, the
        // position is marked with the full X_R), and it is below the smallest amount the
        // float can represent, so there is nothing finer to debit.
        uint256 draw = g.xR / USDC_TO_WAD;
        // The buffer's own leg. `g.cU = zeta*Delta^gen_U` had NO consumer before this line:
        // `GenesisMath` computed it and `registerCurrency` ignored it, which is exactly how
        // the buffer ended up indistinguishable from free float inside `aU`.
        uint256 hub = g.cU / USDC_TO_WAD;
        // Checked as ONE claim on the float, not two, and the whole provision is now what
        // has to fit: a genesis that could fund the mint but not the buffer must be refused
        // outright rather than half-executed.
        uint256 committed = draw + hub;
        uint256 max = maxDraw();
        if (committed > max) revert DrawExceedsMax(committed, max);

        aU -= committed;

        c.ft.mint(address(this), g.f0);
        c.rt.mint(address(this), g.xR);
        (uint256 tokenId, uint128 liq, uint256 paid0, uint256 paid1) =
            _mintVpamm(c.vpammKey, c.ftIsCurrency0, g.yF, g.xR);
        // Defense in depth, and knowingly not reachable from here: a genesis that debited
        // the float, minted F_0 and X_R and deployed nothing must not be allowed to report
        // success. Today v4 refuses first — the key check above forces the pool to be the
        // one the factory initialised in this same transaction, so the position `_mintVpamm`
        // opens is always fresh and `Position.update` rejects a zero `liquidityDelta`
        // outright, whether the caller reaching it is this contract or the periphery. This
        // guard does not depend on that continuing to be true, and it is the reason
        // `_mintVpamm` returns the liquidity rather than only the tokenId.
        if (liq == 0) revert NoLiquidityMinted(id);

        // The entry is PUBLISHED HERE, after the unlock, complete with its three ledgers —
        // not before it and then patched. Two reasons.
        //
        // The registry is never visible in a half-built state, so nothing reached during the
        // mint can read an entry whose books do not yet exist, and nothing can credit one
        // and have the credit silently destroyed by a later overwrite. That destruction was
        // the shape of the old ordering: publish, mint, then `entry.zR = ...` with a plain
        // `=`. THE MIGRATION THIS ORDERING WAS WRITTEN FOR HAS NOW LANDED: `_mintVpamm` puts
        // `PositionManager` — an external periphery contract, with its own callbacks and its
        // own notion of who the locker is — inside exactly that window. It still reaches
        // nothing attacker-controlled here (the vpAMM is hookless, the position has no
        // subscriber, FT and RT are plain ERC20s with no transfer hook, and `expansion`/
        // `contraction` are router-gated), but it is no longer a call surface this contract
        // fully enumerates, which is precisely why the entry is published after it rather
        // than before.
        //
        // And the four ledger fields are written onto the memory struct, so ONE store
        // publishes the whole entry. The factory names `sU`/`zF`/`zR`/`hU` in its literal
        // because Solidity requires every field; these four lines overwrite all of them
        // unconditionally, which is what keeps them the core's to write.
        //
        // What this does NOT change is the `CurrencyExists` window: the check is at the top
        // and the publish is now after the unlock, so a re-entrant `registerCurrency` at the
        // same id would still push `id` into `currencyIds` twice and make nav double-count.
        // That needs the bound factory, which is itself deployer-gated and once-only, and
        // the old ordering was no safer under that assumption — it produced the same double
        // push. Closing it properly is a guard, not an ordering.
        //
        // `sU` is Theorem 1's P0 mint-leg row, `Delta S_U = +(1-zeta)*Delta^gen_U`
        // (`core-maths.md:596`) — exactly the mint leg's draw, and the buffer is not in it
        // YET: canon's P0 row is the mint leg alone, and the buffer arrives on the separate
        // float-leg row (`:605`) that `hU` books two lines down, then moves on by the P6 row
        // at the end of this function. `aU + sU + hU` is conserved across all three and the
        // USDC itself never moves.
        //
        // Both parked books are the difference between what this contract MINTED and what
        // left it, never a balance read. Canon's partition leaves no third place for either
        // token to be: R that is not in the pool is `Z_R` by definition of the R-location
        // invariant, and fiat that is neither pooled nor with the Issuer is `Z_F`. That
        // matters because the settlement does not take the whole offer — v4 sizes the
        // position by liquidity and charges what that liquidity costs, which is a few wei
        // under each leg — and `zR = 0` would leave those wei a third R location with no
        // term in `S_R = X_R + Z_R`. Canon's own `Z_R >= 0` has the term; Proposition 7(i)'s
        // `Z_R = 0` is the ideal construction's arithmetic, which does not model v4's
        // rounding. Measured at this fixture's genesis: 21,854 wei of R and 4 wei of F.
        //
        // Both subtractions are the right way round by construction — `g.f0 = g.yF + g.wF +
        // g.zF` and the pool is offered `g.yF`, `g.xR` — and an over-consuming settlement
        // would underflow here rather than book a wrong number.
        (uint256 ftPooled, uint256 rtPooled) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
        c.tokenId = tokenId;
        c.sU = draw;
        c.zR = g.xR - rtPooled;
        c.zF = g.f0 - ftPooled - g.wF;
        c.hU = hub;
        // Canon's P0 row is `Delta Q_U = Delta B_U = 0` (`core-maths.md:596`) -- genesis charges
        // no fee, and P0 is "the P1 row at `lambda = 1, gamma = 0`" (`:608`) in as many words.
        // Zeroed rather than trusted from the literal for the same reason the four above are:
        // a nonzero arrival would credit a newborn currency with fee income nobody paid, count
        // it into `navL()` and stand it inside the escrow the backing bound is asserted against.
        c.qU = 0;
        c.bU = 0;
        // Same rule, one milestone later: `terminate` is the only writer of either, so an
        // entry arriving already closed -- or with a rate locked at a `D` nothing computed --
        // would publish a currency that could never be terminated and whose senior claim
        // divided by a number the factory chose.
        c.terminated = false;
        c.lockedD = 0;
        currencies[id] = c;
        currencyIds.push(id);

        // THE SECOND ROW OF CANON'S GENESIS COMPOSITE, and the one that makes this function
        // Definition 10 rather than most of it. The three lines above are P0's mint leg
        // (`S_U = (1-zeta)Delta^gen_U`) and the float leg (`H_U = zeta*Delta^gen_U`); this is
        // the P6 deploy that moves the buffer on to where the definition says it sits, so the
        // published state is `S_U = E_U = Delta^gen_U`, `H_U = 0`, `C_U = zeta*Delta^gen_U`
        // (`core-maths.md:566`). It is the live passage's own effect, not a copy of it.
        _deployToHeadroom(currencies[id], hub);

        IERC20(address(c.ft)).safeTransfer(c.issuer, g.wF);
    }

    /// @notice Canon's stage 3a (`core-maths.md:429`), the mild half of forced realization:
    /// pulls depth out of EVERY live VFE, pro-rata to its liquid realizable capacity, until the
    /// impairment residual left past the whole Vault claim is covered -- then absorbs the
    /// proceeds through the `H_U` row. Returns what it realized and what it could not.
    /// @dev CANON'S SENTENCE, AND EVERY CLAUSE OF IT IS A LINE BELOW. "The residual therefore
    /// realizes vault position equity, **pro-rata across all VFEs' liquid realizable capacity**
    /// (the effective gauge `z* + r*`, USD-raised; P8 mechanics -- proceeds land in `H_U` and
    /// absorb via the existing `H_U` row)" (`:429`). The gauge is `liquidCapacity`; the
    /// apportionment is the two passes; P8 is `_removeDepth`; the `H_U` row is `_absorbStage`.
    /// @dev IT IS A SEPARATE DOOR FROM `markYield` AND NOT A BRANCH INSIDE IT. Canon calls stage
    /// 3 "keeper/Allocator mechanics" (`:429`) while `markYield` is a permissionless mark that
    /// must stay gas-bounded, and this function enumerates the registry and runs a Newton solve
    /// and a pool call per VFE. `terminate` -- stage 3b -- already set that precedent.
    /// @dev PERMISSIONLESS FOR `terminate`'s REASON, WHICH IS CANON'S: execution of this stage
    /// is "**mandatory and unvetoable** ... the stage exists to protect senior claimants, and
    /// seniority is not discretionary" (`:429`). It takes NO amount for the same reason
    /// `markYield` takes none -- the size is `M_U - value(AUM)` net of the Vault claim, which
    /// the contract computes, so a caller can neither over- nor under-size the realization.
    /// @dev IT STOPS AT THE RESIDUAL, AND OVER-REALIZING IS THE FAILURE MODE RATHER THAN
    /// UNDER-REALIZING. This is the stage that SPARES venues: every dollar raised past `need`
    /// converts a VFE's pool depth into hub dollars that the impairment did not ask for and
    /// nothing books, shrinking the depth users redeem against for no gain. Two lines hold it:
    /// every draw is clamped at `remaining`, and `remaining` starts at the residual and only
    /// falls. `_realizationNeed` deliberately does NOT pre-cap `need` at the registry's capacity
    /// -- see there for why that cap was removed.
    /// @dev THE DENOMINATOR IS TOTALLED IN ITS OWN PASS BEFORE ANYTHING MOVES, which is
    /// `liquidCapacityTotal` and `_absorbStage`'s rule for the same reason spelled out there: a
    /// split dividing by a running total apportions each VFE against the VFEs before it and
    /// makes the result depend on registration order.
    /// @dev AND PASS 0 MAY READ THE GAUGE LIVE ANYWAY, WHICH IS NOT A CONTRADICTION. The gauge
    /// is per-currency to its last term -- `pR`, `rho`, `residualDepth`, `Z_R`, `Z_F` all read
    /// one currency's tokens and one currency's pool -- so realizing out of VFE `j` cannot move
    /// VFE `i`'s number. Each VFE is visited once in pass 0, so the value read there is still
    /// the one the denominator pass counted. Pass 1 wants the opposite and gets it from the same
    /// line: by then a VFE may have already paid, and the sweep must see what is LEFT.
    /// @dev THE SWEEP IS `_absorbStage`'s SECOND PASS AND IT IS NOT A SECOND POLICY. Two things
    /// leave the proportional pass short: each share floors, and a VFE whose capacity is under
    /// its share cannot carry it. Canon apportions the residual across the VFEs that CAN raise
    /// it, so the shortfall moves to them in registration order rather than shrinking the stage.
    /// @dev A VFE CAPPED BY ITS OWN CAPACITY IS LEFT STANDING, AND THAT IS STAGE 3b's BUSINESS.
    /// Canon: a VFE that "must dip past its liquid capacity into the `Delta^max_R` reserve **is
    /// no longer a functioning venue and terminates**" (`:429`). This function will not take it
    /// there -- `Delta^max_R` is the depth the whole circulating supply would redeem against --
    /// so the cap holds and `terminate(id)` is the door. `realizationShare(id)` against
    /// `liquidCapacity(id)` is the predicate that names WHICH VFE, in a view, before this runs.
    /// @dev `unrealized` IS THAT ANSWER IN AGGREGATE: the post-claim residual net of what the
    /// whole live registry could raise. Zero means the impairment is fully absorbed once
    /// `markYield` books the Vault claim; non-zero is the number a terminating door has to make
    /// up, and it is the reason `Realized` carries three fields rather than one.
    /// @dev IT EMITS, AND IT IS THE ONLY WAY THIS STAGE IS VISIBLE OFF-CHAIN. `terminate` has
    /// `Terminated` and this is its sibling door: permissionless, mandatory, and moving real
    /// money across every VFE in the registry. `Realized` is declared in `IMetaVifi`, the one
    /// admitted event surface (`tooling/check_event_surface.py`). It is emitted LAST, past the
    /// write-down, so the numbers it carries are the settled ones.
    /// @dev THE PROCEEDS ABSORB THROUGH THE EXISTING `H_U` ROW AND NOT A NEW PATH, because canon
    /// names that row rather than describing one: `H_U` stage `(0,0,0,0,-y | 0,-y)` (`:429`).
    /// `_removeDepth` is `E_U`-neutral -- it moves `S_U` into `H_U` -- so realization ALONE
    /// moves `M_U` by nothing; the write-down is the `_absorbStage` line, and that is what makes
    /// `M_U` fall by exactly `realized`. The stage spreads `∝ E_U`, not `∝ where the dollars
    /// landed, which is canon's row and not a liberty with it.
    /// @dev AND THAT STAGE CANNOT COME UP SHORT HERE, SO THERE IS NO CHECK ON ITS RETURN. It
    /// takes `min(realized, Sum_i H_U)` and the loop above has just credited exactly `realized`
    /// into that same sum through `_removeDepth`'s `c.hU += usdcToHub`. Its one early return is
    /// `_liveEscrowTotal() == 0`, which cannot hold while `total > 0`: a VFE with capacity has
    /// `S_R > 0`, hence `S_U >= S_R` by `_headroom`, hence a non-empty `E_U`. AGENTS.md section
    /// 11 deletes a guard that cannot fire; `test_realizeForLoss_dropsMuByExactlyWhatItRealized`
    /// is what holds the claim instead.
    /// @dev THE FRE-PI BEND IS `removeDepth`'s AND `terminate`'s, KNOWINGLY. The requirements
    /// are `_realizationNeed`, which reverts before anything moves; past it the effects and the
    /// pool interactions interleave, because each pull is what funds its own exercise. The
    /// P step is per-VFE and lives in `_removeDepth`: the R-location invariant is asserted on
    /// every entry this touches, and a revert unwinds the whole registry's worth of them.
    /// @dev KNOWN MANIPULATION SURFACE, RECORDED RATHER THAN FIXED -- `terminate`'s, one door
    /// along. Every weight here is `liquidCapacity`, which reads `residualDepth` and `rho` off
    /// LIVE vpAMM reserves, and this POC's vpAMMs are created with no hook
    /// (`ViFiFactory._openVpamm`, `hooks: IHooks(address(0))`). Any FT holder can therefore swap
    /// straight through the PoolManager to move one currency's `X_R` in the same transaction
    /// that calls this, and both the numerator and the denominator move with it.
    /// @dev WHAT IS AND IS NOT SKEWABLE, BECAUSE THEY ARE NOT THE SAME EXPOSURE. The TOTAL is
    /// not: `realized` is bounded by `need`, which comes from `M_U - value(AUM)` and the Vault
    /// claim -- ledger quantities no pool trade touches. What is skewable is the SPLIT: shrinking
    /// one VFE's gauge moves its share of the realization onto the others, and inflating it pulls
    /// depth out of a venue the honest weights would have spared. The second direction is the
    /// one that costs: a VFE driven to its `Delta^max_R` floor here is a VFE `terminate` will
    /// then admit, so the reachable harm is an induced stage-3b door, not stolen value.
    /// @dev ITS PRECONDITION IS WHAT KEEPS IT FROM BEING A STANDALONE ATTACK, AND THE PRECONDITION
    /// IS NOT INDUCIBLE -- `terminate`'s argument, unchanged. `_realizationNeed` needs
    /// `residual > vaultClaim`: an unbooked impairment past the WHOLE protocol-wide Vault claim,
    /// driven by `aycValue()`, an ERC-4626 share price a donation only pushes UP and a withdrawal
    /// leaves flat. So this escalates an existing solvency event into the wrong VFEs bearing it;
    /// it cannot manufacture one. Closing it properly means RBAC on this entrypoint (deferred
    /// POC-wide, DESIGN.md tier 1) or a vpAMM hook -- a decision above this task, and the same
    /// decision `terminate` is waiting on.
    /// @dev ITS COST IS LINEAR IN THE REGISTRY AND THE CONSTANT IS A NEWTON SOLVE. `liquidCapacity`
    /// calls `residualDepth`, which runs `ExitMath.optimalR`; the denominator pass pays one per
    /// VFE, pass 0 pays a second, the sweep a third when it runs, and each `_removeDepth` a
    /// fourth. That is accepted rather than optimized away: the alternative is a gauge that
    /// differs from canon's. Measured in `test/Realization.t.sol`.
    function realizeForLoss() external returns (uint256 realized, uint256 unrealized) {
        (uint256 need, uint256 total, uint256 residual) = _realizationNeed();

        uint256 n = currencyIds.length;
        uint256 remaining = need;
        // Pass 0 asks each VFE for its pro-rata share, capped at its own capacity. Pass 1 sweeps
        // what the caps and the floors left behind, in registration order. `_absorbStage`'s
        // shape, and its docblock carries the argument for both passes.
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 i = 0; i < n && remaining > 0; i++) {
                bytes32 id = currencyIds[i];
                uint256 capacity = liquidCapacity(id);
                // The same `mulDiv` `realizationShare` publishes -- see that view for why the
                // driver evaluates it rather than calling it.
                uint256 want = pass == 0 ? Math.mulDiv(need, capacity, total) : remaining;
                if (want > capacity) want = capacity;
                if (want > remaining) want = remaining;
                if (want == 0) continue;

                // The gauge is floored 6-dp dollars of R at par, so `USDC_TO_WAD` is the whole
                // of the conversion back -- `liquidCapacity`'s own instruction to a caller
                // sizing a P8 off it. A terminated entry never reaches here: its capacity is
                // zero, so `want` is zero.
                (, uint256 raised) = _removeDepth(id, want * USDC_TO_WAD);
                remaining -= raised;
            }
        }

        realized = need - remaining;
        // Canon's `H_U` row, spread `∝ E_U` over the live registry. This is the write-down; the
        // pulls above only reclassified.
        _absorbStage(realized, VaultStage.HubUsd);
        // `remaining` IS `need - realized` by the line above, and is the cheaper of the two
        // spellings on a contract past EIP-170. It is what the passes could not place.
        unrealized = remaining;

        emit Realized(residual, realized, unrealized);
    }

    /// @notice Canon's Theorem 2 (`core-maths.md:856`) through the third of its three doors:
    /// closes `id` for good — locks the rate, unwinds the whole vpAMM position balanced,
    /// exercises the protocol's own parked fiat, and partitions the escrow into its three
    /// claims. Returns the dollars the Vault's share collapsed to the float.
    /// @dev IT IS `removeDepth`'s UNBOUNDED SIBLING AND REUSES ITS SHAPE. P8 pulls a slice
    /// bounded by `S^res_R` (Definition 8, `:379`) and exercises it; this pulls the WHOLE
    /// position and exercises everything the parked fiat can pay for. Termination IS the
    /// authorization to go past `Delta^max_R`: the reserve exists to keep a LIVE venue able to
    /// serve `W_F` through the pool, and canon's own boundary note is that "a currency whose
    /// circulating fiat falls to zero retains no `W_F`-service reserve" (`:406`) — a venue that
    /// has stopped quoting has stopped needing one either. The senior claim is not abandoned
    /// with it; it moves off the pool and onto the escrow at the locked rate (Step 2, `:862`).
    /// @dev PERMISSIONLESS, and canon is the reason rather than the milestone's RBAC gap.
    /// `:429`: execution of this stage is "**mandatory and unvetoable** (keeper/Allocator
    /// mechanics): the stage exists to protect senior claimants, and seniority is not
    /// discretionary". A deployer gate here would make the protection revocable by the one
    /// party whose junior claim it is spent on. What keeps it safe is the guard, not a role:
    /// nothing below can be reached while the VFE is still a functioning venue.
    /// @dev THE GUARD IS CANON'S PRO-RATA PREDICATE, AND THE SWAP OUT OF M7's FORM WAS A
    /// CORRECTION AND NOT A LOOSENING. Canon's trigger is a VFE that "must dip past its liquid
    /// capacity into the `Delta^max_R` reserve" (`:429`); what it is ASKED to raise is stage 3a's
    /// apportionment across EVERY live VFE's liquid capacity, and what it CAN raise is the gauge
    /// `z* + r*` (`:774`). Both are built now — `realizationShare(id)` and `liquidCapacity(id)` —
    /// so this reads them rather than re-deriving either, which is what keeps the driver, the
    /// view and this door on one formula.
    /// @dev M7's `Math.ceilDiv(residualDepth(id) + Z_R, USDC_TO_WAD)` WAS WRONG IN TWO DIRECTIONS
    /// AT ONCE, which is why "narrow but conservative" was not the whole story. It weighed one
    /// VFE against a REGISTRY-WIDE demand, and it OVER-STATED that VFE's capacity: `r*` is the
    /// parked-fiat budget and not Definition 8's bound, which `liquidCapacity`'s docblock proves
    /// strictly the smaller of the two for every `W_F > 0`. Measured on `Realization.t.sol`'s
    /// fixture, 50,085.97 against a true 48,917.37; after one maximal P8, 2,471.44 against ZERO —
    /// so past that P8 the old form named a capacity `removeDepth` answers `ParkedFiatShortfall`
    /// to, and refused the termination canon requires there.
    /// @dev IT IS ONE CONDITION FOR THE WHOLE REGISTRY IN R AND A MIXED ONE IN Z, AND THE
    /// DIFFERENCE IS THE FLOOR. Over the reals the apportionment is proportional to the very gauge
    /// it is compared against, so `share_i > capacity_i` iff `unmet > liquidCapacityTotal()` —
    /// registry-wide, no per-VFE race: below that boundary no VFE reaches this door and above it
    /// every VFE carrying capacity does. `Math.mulDiv` FLOORS, and a floor is worth up to one
    /// whole unit of `share_i`, which is a larger bite out of a small capacity than a large one.
    /// So a small entry can be pulled back ONTO its own cap while a large sibling is past its:
    /// caps `[100, 1]` against `unmet = 152` give shares `[150, 1]`, closing the first and
    /// refusing the second at `(1, 1)`. The behaviour is right — an entry whose floored demand
    /// does not exceed its capacity is not dipping past it — but the regime IS mixed in that
    /// margin, which is why `Termination.t.sol`'s `SHORTFALL` is sized clear of it rather than at
    /// it. Canon's weakest-first ordering "among VFEs at that depth" is `delta`'s and is not built
    /// here: this door closes one named VFE per call.
    /// @dev IT SWEEPS THE LIVE REGISTRY ONCE, through the `liquidCapacityTotal()` the share is
    /// apportioned against, so this door's cost is linear in the registry where M7's was constant.
    /// `liquidCapacity(id)` itself is computed twice — once for the comparison, once as a term of
    /// that sum — and `_realizationShare` takes the capacity as an argument precisely so it is not
    /// a third time.
    /// @dev THE ZERO-CAPACITY ENTRY IS THE ONE SHARE THE VIEW CANNOT PUBLISH, AND IT IS THE STATE
    /// STAGE 3a LEAVES BEHIND. `realizationShare` divides by `liquidCapacityTotal()` and answers
    /// `NoLiquidCapacity` at zero — which is precisely where `realizeForLoss` stops in the short
    /// regime, having drained every live gauge flat. Forwarding that revert would shut this door
    /// on every VFE stage 3a had just exhausted, with `markYield` refusing and nothing else left.
    /// So a POSITIVE `capacity` is the witness that the denominator is positive, and the 0/0 case
    /// reads that denominator directly: capacity elsewhere means the split asks this entry for
    /// nothing and it dips past nothing, none anywhere means every live VFE does.
    /// @dev ONLY THE POSITIVITY OF THAT FALLBACK IS LOAD-BEARING, AND THAT IS MEASURED RATHER
    /// THAN ARGUED: substituting the literal `1` for `residual - vaultClaim` leaves the suite at
    /// 439/0. It must. The arm is reached only while `capacity` is zero, so ANY positive value
    /// clears `share <= capacity`, and the value never reaches the payload of a revert that does
    /// not happen. The post-claim remainder is nonetheless the honest positive to write: it is the
    /// demand this entry cannot meet, it is the same number `NoLiquidCapacity` reports at this
    /// exact state, and a literal would read to the next person as a sentinel they have to decide
    /// the meaning of. No test is contrived for it — there is nothing observable to assert.
    /// @dev THE GAUGE FLOORS AND THIS DOOR NO LONGER CEILS, WHICH IS PART OF CONSUMING IT. M7
    /// rounded its own capacity UP so that a marginal termination was refused rather than
    /// authorized. `liquidCapacity` floors instead — it is a quantity stage 3a DEMANDS, and
    /// over-stating it asks a VFE for dollars P8 cannot deliver — and `realizationShare` floors
    /// the share off the same figures. Two rounding conventions inside one comparison is how the
    /// two sides drift, so the door takes the gauge's whole.
    /// @dev THE TWO HALVES REFUSE SEPARATELY, so a refusal says which one failed.
    /// `ForcedRealizationNotRequired` is the exact complement of `markYield`'s
    /// `ForcedRealizationRequired` — same `residual`, same `vaultClaim`, opposite side of the
    /// same boundary — and `LiquidCapacityCovers` is the "still a functioning venue" half.
    /// @dev THE DEMAND IS THE POST-CLAIM REMAINDER, NOT THE GROSS RESIDUAL, and canon's sentence
    /// order settles it: the ledger stages run first and "the residual therefore realizes vault
    /// position equity" (`:429`) is what is left for stage 3 to raise. `_realizationNeed` reads
    /// that sentence the same way, so the `need` behind the share and the `residual - vaultClaim`
    /// the zero-capacity arm falls back on are one number, formed on whichever arm runs.
    /// @dev `_impairmentResidual` RUNS EXACTLY ONCE PER CALL, ON EITHER ARM. It used to run twice
    /// — once for this door's own first half and again inside the share — each pass costing an
    /// external `aycValue()` and two registry sweeps. The first half now comes from
    /// `_realizationNeed` on the arm that reaches it, and the zero-capacity arm asks
    /// `_impairmentResidual` itself because it cannot reach the share at all.
    /// @dev KNOWN MANIPULATION SURFACE, RECORDED RATHER THAN FIXED, AND THE SWAP WIDENED IT.
    /// Both halves of the second guard read `residualDepth` and `rho` off LIVE vpAMM reserves —
    /// `liquidCapacity(id)` through its own body, `realizationShare(id)` through that and through
    /// `liquidCapacityTotal()` — and this POC's vpAMM is created with no hook
    /// (`ViFiFactory._openVpamm`, `hooks: IHooks(address(0))`). Any FT holder can therefore swap
    /// straight through the PoolManager to move `X_R` in the same transaction that calls this,
    /// and now on ANY live VFE rather than only this one: shrinking a sibling's capacity shrinks
    /// the denominator and lifts this entry's share. `terminate` is permissionless, irreversible,
    /// and destroys the position. It is the surface `realizeForLoss` records against its own
    /// door, reached here through the same two views.
    /// @dev ITS PRECONDITION IS WHAT KEEPS IT FROM BEING A STANDALONE ATTACK, AND THE
    /// PRECONDITION IS NOT INDUCIBLE. The FIRST half needs `residual > vaultClaim`, i.e. an
    /// unbooked impairment past the WHOLE protocol-wide Vault claim; `residual` is driven by
    /// `aycValue()`, an ERC-4626 share price, which a donation only pushes UP and a withdrawal
    /// leaves flat. So this escalates an existing solvency event into the wrong VFE being
    /// closed; it cannot manufacture one. Closing it properly means RBAC on this entrypoint
    /// (deferred POC-wide, DESIGN.md tier 1) or a vpAMM hook — a decision above this task.
    /// @dev THE VAULT TAKES `C_U`, AND THAT IS CANON RATHER THAN A LIBERTY WITH IT. `C_U` is a
    /// term of `NAV_LP` — `NAV_LP = Q_U + C_U + H_U + V_R(X_R) + V_F(Y_F) + V_F(Z_F) + V_R(Z_R)`
    /// (`core-maths.md:853`, restated at `:661`) — and `NAV_LP` is the Vault's junior claim in
    /// the same equation. `:848` then says where that claim goes at termination: "the Vault's
    /// share collapsing through the hub to the float". So the purse leaves with the rest of the
    /// vault's equity; leaving it behind would strand vault money inside a closed venue.
    /// @dev IT IS NOT IN TENSION WITH `C_U` BEING SPENT LAST WHILE A VFE IS LIVE. Canon's reason
    /// for that ordering is stated: "a collateral event degrades repricing capacity only as a
    /// final resort" (`:429`). A terminated VFE has no repricing left to degrade — the pool is
    /// gone and no issuance can reach it — so the thing the ordering protects no longer exists.
    /// `:429`'s "the senior `V_F(W_F)` and the spent `C_U` are never part of the absorbing
    /// quantity" scopes to what a terminating VFE CONTRIBUTES toward the protocol-wide residual,
    /// which is the pro-rata gauge a later milestone builds — not to what termination
    /// PARTITIONS.
    /// @dev THE PARTITION IS HEADROOM-AGNOSTIC AND THAT IS THE WHOLE OF WHAT IT NEEDS. Taking
    /// exactly `_headroom(c)` leaves `sU == S_R`, hence `C_U == 0` and never negative, for any
    /// purse the entry happens to be carrying — and conservation is insensitive to its value,
    /// since `E_U` before equals `vaultTake + B_U + S_R` after either way. An earlier draft
    /// asserted the purse was already zero here on the reading that canon's stage 2 had drained
    /// it; `markYield` REVERTS rather than running stage 3, and a revert unwinds every stage-2
    /// debit, so the purse is intact at this door and the assert only refused live currencies.
    /// @dev AND `sU` IS EMPHATICALLY NOT SET TO `V_F(W_F)`. It is the obvious move and it is
    /// wrong: after the unwind Proposition 1's coverage gives `S_R = W_F/P_R`, while
    /// `V_F(W_F) = W_F/D` with `D = P_R + rho > P_R` (`:170`) — strictly smaller. Writing it
    /// would put `S_U < S_R`, i.e. `C_U < 0`, which `:72` does not admit; `_headroom` reverts
    /// there and `navL()` calls `_headroom` on EVERY registered currency, so one terminated VFE
    /// would brick the vault's share price protocol-wide.
    /// @dev THE SURPLUS `S_R - V_F(W_F)` IS LEFT STANDING ON PURPOSE AND IS NOT A LEAK. It is
    /// exactly `V_R(Z_R)`, and canon says where it goes: the parked `Z_R` "is protocol-held and
    /// cancels in the final partition at its mark `V_R(Z_R)`" (`:862`). It releases as the user
    /// claims burn the R behind them, which is a later task's row; taking it now would pay the
    /// vault out of the escrow standing behind claims nobody has collected yet.
    /// @dev THE UNWIND IS `_pullVpamm`, NOT A SWAP AND NOT A ROUTE. Proportional removal
    /// preserves `k` and `rho` (Step 2, `:862`), which is precisely what makes "realize at
    /// mark" true; an unbalanced dump "would move `rho` and realize below mark". `_pullVpamm`
    /// is already that primitive and is used unchanged.
    /// @dev THE EXERCISE IS BOUNDED BY BOTH PARKED LEGS, AND WHICH ONE BINDS IS DECIDED BY
    /// `W_F`. After the pull `S_R = Z_R` and `Z_F = S_F - W_F` (`:148`), so a full exercise would
    /// need `Z_R * P_R = S_F` fiat against `Z_F = S_F - W_F` — short by exactly `W_F` whenever
    /// anything circulates. So while `W_F > 0` the FIAT leg binds: the exercisable R is `Z_F/P_R`,
    /// `requiredF` is `Z_F` to the wei, and the `W_F/P_R` of R left behind is the reserve against
    /// the senior claim.
    /// @dev THE RESERVE IS NOT STRUCTURAL, AND THE ARGUMENT THAT SAID IT WAS HAS BEEN WITHDRAWN.
    /// An earlier draft claimed `W_F > 0` at every reachable state because "nothing in this
    /// contract burns a holder's fiat". `contraction` does, at `_burn(c, required, optR)`, and
    /// canon says the fully-exited currency exists — "a currency whose circulating fiat falls to
    /// zero retains no `W_F`-service reserve, so P8 drains `X_R` flat" (`:406`). MEASURED
    /// (`Termination.t.sol:test_terminate_closesACurrencyWhoseCirculatingFiatIsAllButGone`): one
    /// ordinary full-`W_F` exit takes the circulating supply from `1.4e25` wei to `449,146`, and
    /// the reserve `Z_R - Z_F/P_R` with it, from `1.05e22` wei of R to `336`.
    /// @dev SO THE `min` IS WHAT KEEPS THE STAGE TOTAL. At 336 wei out of `4e22` what is left is
    /// not a reserve but the residue of three floors — `_pullVpamm`'s two legs and `P_R`'s own —
    /// and nothing here establishes its sign. Below zero, `Z_F/P_R` exceeds `Z_R` and the
    /// unbounded form underflows `c.zR -= rExercised` into an unnamed panic; canon calls this
    /// stage "mandatory and unvetoable" (`:429`), so it must execute rather than fail. The branch
    /// is not reached by any state reachable through the public surface today, which is reported
    /// rather than asserted away — AGENTS.md section 11 admits a guard when "a call can plausibly
    /// succeed while violating it", and a 336-wei margin is that.
    /// @dev NO NAKED BURN IN EITHER BRANCH: canon admits `Z_R` leaving only "by
    /// exercise-with-fiat (neutral) or termination cancellation" (`:407`), and burning R
    /// without its fiat leg would raise `P_R = S_F/S_R` and reprice the holders on the way out.
    /// `requiredF` is `rExercised * P_R` whichever leg bound it, so the pair stays commensurate
    /// and `requiredF <= Z_F` holds in both: the fiat branch by construction, the R branch
    /// because `Z_R <= Z_F/P_R` is exactly what selected it.
    /// @dev THE FRE-PI BEND IS `removeDepth`'s, KNOWINGLY. The exercise cannot be sized before
    /// the pull, because the pull is what tops `Z_F` up; the pull is an external call and the
    /// exercise's effects follow it. Same shape, same reason, and a revert unwinds both.
    function terminate(bytes32 id) external returns (uint256 vaultTake) {
        Currency storage c = _currency(id);
        if (c.terminated) revert AlreadyTerminated(id);

        // === REQUIREMENTS: canon's stage-3 door, both halves named separately.
        //
        // The share is READ, never re-derived. `_realizationShare` holds the one `mulDiv` the
        // public view publishes and `realizeForLoss`'s pass 0 holds the single deliberate copy of
        // it; a third here would leave the test that pins those two together holding nothing. The
        // zero-capacity arm is not a copy either -- `mulDiv(need, 0, total)` IS zero -- and it
        // exists because the OTHER factor, `total`, is zero too in exactly the state stage 3a
        // leaves behind, where the share cannot be published at all. See the docblock.
        uint256 capacity = liquidCapacity(id);
        uint256 share;
        if (capacity == 0) {
            // The first guard half, which the other arm gets from `_realizationNeed` instead. It
            // is stated here rather than before the branch so `_impairmentResidual` runs ONCE.
            (uint256 residual, uint256 vaultClaim) = _impairmentResidual();
            if (residual <= vaultClaim) revert ForcedRealizationNotRequired(residual, vaultClaim);
            share = liquidCapacityTotal() == 0 ? residual - vaultClaim : 0;
        } else {
            // A positive capacity is itself the witness that the denominator is positive, so this
            // cannot answer `NoLiquidCapacity`; it does answer the first half, by the same name.
            share = _realizationShare(capacity);
        }
        if (share <= capacity) revert LiquidCapacityCovers(capacity, share);

        // === THE SNAPSHOTS. Only `wF` is FORCED to be here -- it is `S_F - Y_F - Z_F` (`:148`)
        // and the unwind empties both subtrahends, so after it there is nothing left to
        // subtract. `rate` and `lockedD` are read here for `removeDepth`'s reason instead: both
        // legs below are rate-preserving, so these are the same numbers afterwards, and reading
        // them once is what stops two reads disagreeing about which state they priced.
        (uint256 xR, uint256 yF) = _reserves(c);
        uint256 wF = c.ft.totalSupply() - yF - c.zF; // `:148`, S_F = W_F + Y_F + Z_F
        // P_R, inlined for `removeDepth`'s reason and read here for its second one: the
        // balanced pull below is supply-neutral, so this is the same number afterwards.
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        c.lockedD = dMark(id);
        c.terminated = true;

        // === LEG 1: the balanced pull, unbounded. The whole position, at the live price.
        (uint256 rGot, uint256 fGot) = _pullVpamm(c, xR);
        c.zR += rGot;
        c.zF += fGot;

        // === LEG 2: exercise from parked, `removeDepth`'s row with the parked fiat as the
        // bound instead of a caller's request. `requiredF` is `Z_F` to the wei; the floor on
        // the R leg leaves the residue in `Z_F`, protocol-side.
        //
        // Bounded by the R book as well as by the fiat, because the binding leg flips as `W_F`
        // falls -- see the docblock. While anything circulates the first term is the smaller by
        // the whole senior reserve `W_F/P_R`; at a fully-exited currency the second is, by the
        // wei the pull's floor could not withdraw.
        uint256 exercisable = Math.mulDiv(c.zF, 1e18, rate); // Z_F / P_R
        uint256 rExercised = exercisable < c.zR ? exercisable : c.zR;
        uint256 requiredF = Math.mulDiv(rExercised, rate, 1e18); // == Z_F, modulo one wei
        uint256 usdcToHub = rExercised / USDC_TO_WAD;
        c.zR -= rExercised;
        c.zF -= requiredF;
        c.sU -= usdcToHub;
        c.hU += usdcToHub;
        _burn(c, requiredF, rExercised);

        // === THE PARTITION (`:848`): "the Vault's share collapsing through the hub to the
        // float, the rent and the user claim held static awaiting collection". `B_U` is not
        // named because it does not move -- that IS the rent held static -- and `sU` is left
        // holding exactly `S_R`, which is `_headroom`'s own definition of what is left.
        // The headroom is whatever the purse holds, plus or minus the raw unit the exercise's
        // two 6-dp floors can disagree by. Taking exactly it is what leaves `sU == S_R`.
        uint256 headroom = _headroom(c);
        vaultTake = c.qU + c.hU + headroom;
        c.qU = 0;
        c.hU = 0;
        c.sU -= headroom;
        aU += vaultTake;

        // FRE-PI's P step, `addDepth`'s and `removeDepth`'s: the pull and the burn are the
        // fourth and fifth operations that move R between its two locations, and Proposition
        // 9's partition-completeness (`:673`) rests on `S_R = X_R + Z_R` holding after them.
        _assertRLocation(c);

        emit Terminated(id, c.lockedD, wF, vaultTake);
    }

    /// @dev The VARQ mint leg's own math (ledger ruling D3): `usdcIn` dollars mint
    /// `Delta_R = usdcIn` redemption tokens and `Delta_F = usdcIn * O_R` fiat, credited to
    /// this currency's parked books rather than handed to any caller — `expansion` is
    /// production's only caller of THIS wrapper (the test harness's `exposed_mint` is the
    /// other, kept out of production deliberately, see `MetaVifiHarness`); `addDepth` funds
    /// the same leg from the hub through `_mintLegs` below, so there is still exactly one
    /// place the parked ledgers can drift from. Canon
    /// (`core-maths.md:87`): redemption tokens live in exactly two places, `X_R` and
    /// `Z_R`, both protocol-internal and never user-held, and "the parked books
    /// `(Z_R, Z_F)` are the only door to the pool — mint and exercise touch only the
    /// parked layer". A version that minted either leg to a caller-chosen address would
    /// put R in a third location the R-location invariant `S_R = X_R + Z_R` (`:150`) has
    /// no term for, and Proposition 9's partition-completeness (`:673`) rests on there not
    /// being one.
    /// @dev The dollars are booked to this currency's `sU` and emphatically NOT to `aU`.
    /// Three reasons, and the first two are correctness rather than taste. `aU` is what
    /// `maxDraw()` returns, so crediting the escrow there would let the float strategy
    /// withdraw the dollars standing behind R that had just been minted against them. And
    /// the parked books are about to be marked into nav: at equilibrium the pair this call
    /// creates marks at exactly par, `V_R(Delta) + V_F(Delta*O_R) = Delta*(rho + P_R)/D =
    /// Delta`, so a float that also grew by `usdcIn` would make nav rise by twice the
    /// dollars in — a mint inventing value out of a location change. Canon separates them
    /// for the same reason: `M_U = A_U + Sum E_U(i)` (`:153`), where `A_U` is the
    /// undeployed float and escrow behind live claims is not undeployed.
    /// @dev The oracle read precedes the effects because it sizes them; every call after
    /// it is either an effect or a transfer of this contract's own tokens.
    /// @dev RETURNS THE STORAGE ENTRY ALONGSIDE THE TWO AMOUNTS so `expansion` (unlike
    /// the test harness's `exposed_mint`, which has no further use for it) is not left to
    /// call `_currency(id)` a second time for the same lookup and the same `UnknownCurrency`
    /// check it already paid for here.
    /// @dev IT IS THE USER-FUNDED MINT SPECIFICALLY, and the value math has moved down into
    /// `_mintLegs` because it now has a second funder. Canon's P7 (`core-maths.md:406`) is
    /// "mint-to-parked o balanced push", and its mint leg is this one paid for out of `H_U`
    /// instead of out of a caller's wallet — same row shape, same parked-book credits, no
    /// `transferFrom` because the dollars are already custodied. Splitting the pull off the
    /// arithmetic is what keeps ONE place the parked ledgers can drift from, which is the
    /// whole reason this function was factored out of `expansion` to begin with.
    /// @dev AND IT IS WHERE P1'S FEE IS CHARGED, FOR THAT SAME REASON. Canon's P1 row carries
    /// `+alpha*Delta^in_U*gamma` and `+beta*Delta^in_U*gamma` (`core-maths.md:597`, terms at
    /// `:303`) while P7's row carries `0` in both fee columns (`:603`) — so the fee belongs to
    /// the user-funded entry, which is this function, and NOT to `_mintLegs`, which `addDepth`
    /// shares. Putting it a layer down would charge P7's allocator-driven deploys a fee canon
    /// gives them no row for.
    /// @dev THE FEE IS ON THE GROSS INPUT AND ONLY THE NET REACHES THE MINT. Canon's terms are
    /// `Delta_U = Delta^in_U(1-gamma)` with the buckets taking `alpha`/`beta` of
    /// `Delta^in_U*gamma` (`:303`), so `usdcIn` here is `Delta^in_U`: the whole of it is pulled
    /// off the caller and the whole of it is booked, but across three ledgers rather than one.
    /// Charging on the net instead would collect `gamma/(1+gamma)` of the entry and quietly
    /// under-price every trade.
    /// @dev PROPOSITION 3 HOLDS TO THE UNIT BY CONSTRUCTION, NOT BY ROUNDING LUCK. Canon proves
    /// `Delta E_U = Delta S_U + Delta Q_U + Delta B_U + Delta H_U` from
    /// `Delta_U + (alpha+beta)Delta^in_U*gamma = Delta^in_U` (`:311`); here `net` is
    /// `usdcIn - fee` exactly and `_splitFee` returns two numbers that sum to `fee` exactly, so
    /// the three credits below sum to `usdcIn` for every `gamma` and every `alphaBps` with no
    /// residue to sweep. The floor in `fee` therefore moves a sub-unit between `Q_U`/`B_U` and
    /// `S_U`, never out of the escrow.
    /// @dev THE SPLIT IS READ AND THE BUCKETS ARE CREDITED BEFORE `_mintLegs`, WHICH IS SAFE
    /// AND DELIBERATE: neither `qU` nor `bU` is an input to I2's budget, which `_fundedR` sizes
    /// off `_headroom(c)` — `c.sU` against the redemption supply — so the order cannot change
    /// what the mint is allowed to issue. What it must not do is credit `sU` with the gross,
    /// and that is why `net` is computed first.
    function _mint(bytes32 id, uint256 usdcIn) internal returns (uint256 ftOut, uint256 rtOut, Currency storage c) {
        c = _currency(id);
        uint256 fee = Math.mulDiv(usdcIn, c.gamma, 1e18); // Delta^in_U * gamma
        (uint256 alphaShare, uint256 betaShare) = _splitFee(c, fee);

        c.qU += alphaShare; // Q_U' = Q_U + alpha*Delta^in_U*gamma
        c.bU += betaShare; // B_U' = B_U + beta*Delta^in_U*gamma

        (ftOut, rtOut) = _mintLegs(c, usdcIn - fee); // Delta_U = Delta^in_U(1-gamma) mints
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn); // E_U' = E_U + Delta^in_U
    }

    /// @dev Canon's `alpha`/`beta` split of one collected fee (`core-maths.md:107`,
    /// `alpha + beta = 1`), USDC 6 dp: `alpha` to the vault's `Q_U`, the complement to the
    /// Guarantor's `B_U`.
    /// @dev `beta` IS THE SUBTRACTION AND NOT A SECOND `mulDiv`, which is what makes the two
    /// shares sum to `fee` EXACTLY. Two independent floors would leave a raw unit unbooked on
    /// most inputs, and that unit would fall out of the escrow identity Proposition 3 proves
    /// (`:311`) — a leak the size of dust is still a leak in an identity asserted to the unit.
    /// The direction of the residue is toward `B_U`, since `alpha`'s leg is the floored one.
    /// @dev `beta` FOLDS TO `alpha` AT `S_G == 0`, WHICH IS CANON'S OWN DOMAIN GUARD RATHER THAN
    /// A CONVENIENCE. The rent's accounting is `a_B' = a_B + beta*U*gamma/S_G`, "defined only
    /// for `S_G > 0`: with no active shares the PFP is empty and `beta` folds to `alpha`"
    /// (`:546`). Without this line a currency registered but not yet seeded — every currency
    /// between `createCurrency` and `seedCurrency`, and any that never gets seeded at all —
    /// would accrue rent to a book with no holder: `B_U` is claimed by `S_G` alone (`:686`), so
    /// those dollars would be claimable by nobody while still counting against the escrow.
    /// @dev IT READS THE HOOK NAMED BY THE ENTRY'S OWN `ssammKey`, and that address is not
    /// trusted input: `registerCurrency` refuses a key whose hook does not certify itself as
    /// the one pricing that exact pool, and refuses a zero hook by name, so by the time an
    /// entry exists this call reaches a bound `SSAMMHook` and nothing else.
    function _splitFee(Currency storage c, uint256 fee) internal view returns (uint256 alphaShare, uint256 betaShare) {
        uint256 shareBps = ISsammHook(address(c.ssammKey.hooks)).totalShares() == 0 ? BPS : c.alphaBps;
        alphaShare = Math.mulDiv(fee, shareBps, BPS);
        betaShare = fee - alphaShare; // beta = 1 - alpha, derived rather than stored
    }

    /// @dev The VARQ mint leg's arithmetic and effects, with no funding attached: `usdcIn`
    /// dollars of escrow mint `Delta_R = usdcIn*lambda` redemption tokens and
    /// `Delta_F = usdcIn*O_R` fiat into this currency's parked books. Two callers fund it
    /// two ways — `_mint` pulls the dollars off `msg.sender`, `addDepth` (P7) debits them
    /// from `c.hU` — and neither duplicates a line of the accounting.
    /// @dev `lambda` SCALES THE R LEG AND ONLY THE R LEG. Theorem 1's P1 row reads
    /// `+Delta_U | +Delta_U*lambda | ...` (`core-maths.md:597`) and P7's `+u | +u*lambda |
    /// ...` (`:603`): the funding rate sits on `Delta S_R` alone, and `Delta S_F` is
    /// `Delta_U*O_R` at every lambda.
    /// @dev SCALING BOTH LEGS IS THE WRONG TURN, AND WHAT IT BREAKS IS SUBTLER THAN IT LOOKS
    /// — measured by mutation, not argued. It does NOT reverse the convergence direction and
    /// it does NOT disturb `C_U`: `Delta S_U` and `Delta S_R` are untouched by it, so the
    /// purse still moves by `Delta_U(1-lambda)`, and `P_R` still drifts toward `O_R`. What it
    /// destroys is the repricing itself. The mint's OWN ratio `Delta S_F/Delta S_R` would
    /// stay `O_R` at every lambda, making the whole operation an unscaled mint of a smaller
    /// size — Proposition 2's drift (`:239`) degrades from the `lambda = FR` form
    /// `(O_R^2 - P_R^2)/(O_R*S_R)` to `lambda*(O_R - P_R)/S_R`, which is the PINNED drift
    /// merely throttled. Same sign, same zero, quadratically weaker. The only observable is
    /// the fiat leg's own size, which is why `Lambda.t.sol` pins both legs against separately
    /// derived numbers rather than against each other or against any ratio.
    /// @dev NO `C_U` CREDIT BELONGS IN HERE AND ADDING ONE WOULD DOUBLE-COUNT IT. Both rows
    /// carry `Delta C_U = +Delta_U(1-lambda)`, and `C_U = S_U - S_R` is derived rather than
    /// stored (`_headroom`), so `c.sU += usdcIn` against a redemption supply growing by
    /// `usdcIn*lambda` IS that term, by construction, at any lambda. The premium books
    /// itself; a bucket crediting it a second time is the bug this note exists to refuse.
    /// @dev THE ROUNDING IS FAVOR-THE-PROTOCOL BY DEFAULT. `mulDiv` floors, so the R leg
    /// comes out at or below the exact `usdcIn*lambda` and the residue lands in `C_U` — the
    /// same direction `_headroom`'s own `S_R` floor biases, and the safe one on both sides:
    /// under-minting R never over-claims escrow.
    /// @dev I2'S BUDGET SITS ON THIS ONE LINE, WHICH IS WHY BOTH CANON ROWS INHERIT IT. The
    /// R leg goes through `_fundedR` rather than straight through `mulDiv`, so `Delta S_R`
    /// can never exceed `Delta_U + C_U` and `C_U` can never go negative — from EITHER of the
    /// two call sites, which is exactly the pair canon says the split governs ("all
    /// lambda-paying issuance — P1 expansions and P7 deploys alike", `:236`). Guarding
    /// `expansion` alone would leave `addDepth` able to commit the bricked state, and P7 is
    /// allocator-driven, so its sizes are the larger ones.
    /// @dev THE BUDGET IS READ BEFORE ANY EFFECT BELOW IT, WHICH IS LOAD-BEARING, NOT
    /// INCIDENTAL. `_fundedR` sizes the leg off `_headroom(c)` — `c.sU` against
    /// `c.rt.totalSupply()` — and both of those are mutated four lines down. Moving the
    /// computation under the effects would size the cap off the purse the trade had already
    /// spent.
    /// @dev THE USDC PULL IS DELIBERATELY NOT IN HERE and the FRE-PI order is better for it,
    /// not worse: every effect below completes before `_mint`'s external `transferFrom`
    /// runs. The two `mint` calls in between are this contract's own tokens minted to
    /// itself — first-party ERC20s with no transfer hook — so they reach nothing.
    function _mintLegs(Currency storage c, uint256 usdcIn) internal returns (uint256 ftOut, uint256 rtOut) {
        uint256 rate = c.rateSource.rate(); // oR(id), off the entry's own source
        uint256 wad = usdcIn * USDC_TO_WAD;
        ftOut = Math.mulDiv(wad, rate, 1e18); // Delta_F = Delta_U * O_R, unscaled at every lambda
        rtOut = _fundedR(c, wad, _lambda(c, rate)); // Delta_R = Delta_U * lambda, inside I2's budget

        c.sU += usdcIn;
        c.zR += rtOut;
        c.zF += ftOut;

        c.ft.mint(address(this), ftOut);
        c.rt.mint(address(this), rtOut);
    }

    /// @dev The VARQ redeem leg's own effect, mirroring `_mint`: canon calls this leg "VARQ
    /// redeem" (`core-maths.md:347`), exactly as `_mint` implements canon's "VARQ mint"
    /// (`:299`). Burns exactly the exercised leg of both tokens off this currency's own
    /// ledgers -- `contraction`'s own math (`optR`, `required`) sizes the amounts, so this
    /// function is the effect alone, taking the storage entry directly rather than an `id`
    /// to look it up a second time.
    /// @dev HAS EXACTLY ONE CALLER, `contraction` -- unlike `_mint`, extracting this does not
    /// keep two production call sites in step with each other. It is factored out anyway,
    /// deliberately, for the symmetry with `_mint`.
    /// @dev `ftAmount` MUST BE THE EXERCISED LEG ALONE, `Delta^opt_R * P_R`, NEVER
    /// `exitF - refund`: canon's own correction of the `vfe-maths` §4.2 double-count
    /// (`core-maths.md:355`) -- the swap leg `fIn` is paid straight into the pool's `Y_F`
    /// and stays inside `S_F`, so burning any more than the exercised leg would double-count
    /// it and understate `S_F` for every mark taken afterward.
    function _burn(Currency storage c, uint256 ftAmount, uint256 rtAmount) internal {
        c.ft.burn(address(this), ftAmount); // only the exercised fiat leaves supply
        c.rt.burn(address(this), rtAmount); // VARQ redeem: the R bought back is exercised, not parked
    }

    /// @dev FRE-PI's P step for every operation that moves R, in one place: canon's R-location
    /// invariant `S_R = X_R + Z_R` (`core-maths.md:150`, and `:87` for why there is no third
    /// place -- "redemption tokens live in exactly two places, both protocol-internal"). The
    /// five mutating bodies that move R between those two -- `expansion`, `contraction`,
    /// `addDepth`, `_removeDepth`, `terminate` -- each call this at the END of the body, after
    /// every ledger write, which is what Proposition 9's partition-completeness (`:673`) rests
    /// on. Each call site keeps its own comment naming WHICH operation it is asserting after;
    /// this holds only the predicate they all share.
    /// @dev `totalSupply()` IS READ TWICE RATHER THAN HOISTED, exactly as the five copies read
    /// it: the second read is the revert's own argument. Hoisting would be a smaller body that
    /// reports a different number than the one the comparison actually failed on.
    function _assertRLocation(Currency storage c) internal view {
        uint256 pooled = c.rt.balanceOf(address(poolManager));
        if (c.rt.totalSupply() != pooled + c.zR) {
            revert RLocationInvariantViolated(c.rt.totalSupply(), pooled + c.zR);
        }
    }

    /// @dev Mints one full-range position through v4's `PositionManager` (D21) and returns
    /// the ERC-721 it came back as, the liquidity it holds, and what each leg ACTUALLY cost.
    /// `registerCurrency` sizes the parked books off those last two, so they are the point of
    /// this function as much as the position is.
    /// @dev THE PERIPHERY IS PAID EXACTLY, never over-funded and swept. `PositionManager`
    /// pays the pool out of its own balance whenever the settle action names it as payer
    /// (`payerIsUser = false`), which is what keeps Permit2 out of this path entirely --
    /// `PositionManager._pay` only reaches for Permit2 when the payer is somebody else. The
    /// alternative shape, hand it both whole legs and sweep the change back, would put FT
    /// and RT at a fourth address between the transfer and the sweep and would leave the
    /// core unable to say what settlement took without reading a balance. Both are the
    /// things this contract is built not to do.
    /// @dev Which means the cost has to be known BEFORE the call, and it is computed with
    /// v4's own `SqrtPriceMath` at the same rounding the pool charges at --
    /// `getAmount0Delta`/`getAmount1Delta` with `roundUp`, which is the branch `Pool.modifyLiquidity` takes for a positive
    /// `liquidityDelta` with the price inside the range, and full-range is exactly the
    /// condition that guarantees it is inside. This is rented arithmetic, not a local
    /// re-derivation of it: the pool and this function call the same library.
    /// @dev And it is SELF-CHECKING rather than trusted. The settle actions name explicit
    /// amounts, so if these numbers disagreed with what the pool charged in either
    /// direction the lock would close on a nonzero delta and v4 would revert
    /// `CurrencyNotSettled`. There is no quiet way for the parked books to be sized off a
    /// number settlement did not actually pay.
    /// @dev `amount0Max`/`amount1Max` are the COSTS computed just above, not the offer and not
    /// `type(uint128).max`. An earlier draft used the offer `(Y_F, X_R)` on the reasoning that
    /// the costs would be tautological; that reasoning was backwards. `SlippageCheck.validateMaxIn`
    /// tests the POOL's realised delta, not our arithmetic, so bounding at our computed cost is
    /// the STRONGER statement -- it refuses a pool that charges even one wei more than the
    /// figure we derived from its own `slot0` by its own `SqrtPriceMath`. The offer bound
    /// carried ~21,854 wei of slack and could not fire on any reachable state; this one fires
    /// on any disagreement at all, and there is no window for legitimate drift because both
    /// numbers come from one `slot0` read inside one transaction.
    /// @dev The deadline is `block.timestamp`. `checkDeadline` refuses a PAST deadline, so
    /// this is the tightest value that passes, and nothing looser would protect anything --
    /// there is no window between the price read and the mint for a deadline to bound.
    function _mintVpamm(PoolKey memory key, bool ftIsCurrency0, uint256 ftLeg, uint256 rtLeg)
        internal
        returns (uint256 tokenId, uint128 liq, uint256 paid0, uint256 paid1)
    {
        (, int24 lower, int24 upper, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = _priceFrame(key);

        (uint256 offer0, uint256 offer1) = ftIsCurrency0 ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
        liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
        paid0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, true);
        paid1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, true);

        // Read before the mint rather than `nextTokenId() - 1` after it: `MINT_POSITION` is
        // the first action in the batch, so the id it will take is the one standing now, and
        // reading it here does not depend on nothing else having minted in between.
        tokenId = positionManager.nextTokenId();

        IERC20(V4Currency.unwrap(key.currency0)).safeTransfer(address(positionManager), paid0);
        IERC20(V4Currency.unwrap(key.currency1)).safeTransfer(address(positionManager), paid1);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.MINT_POSITION), uint8(Actions.SETTLE), uint8(Actions.SETTLE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(
            key, lower, upper, liq, SafeCast.toUint128(paid0), SafeCast.toUint128(paid1), address(this), bytes("")
        );
        params[1] = abi.encode(key.currency0, paid0, false);
        params[2] = abi.encode(key.currency1, paid1, false);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);
    }

    /// @dev The balanced push of canon's P7: tops the EXISTING position up with the largest
    /// slice `(rIn, fIn)` affords at the live price, and returns what each leg actually cost.
    /// `addDepth` debits the parked books by those two numbers, so they are the point of this
    /// function as much as the liquidity is.
    /// @dev `INCREASE_LIQUIDITY`, NOT `MINT_POSITION` (verified against
    /// `v4-periphery/src/libraries/Actions.sol:10`, and against `PositionManager._increase`
    /// at `:289`, which gates on `onlyIfApproved(msgSender(), tokenId)` — satisfied because
    /// this contract OWNS the ERC-721 `registerCurrency` minted). `_mintVpamm` opens a
    /// currency's one position at genesis and cannot be reused: a second `MINT_POSITION`
    /// would open a SECOND position under a new `tokenId`, which every mark this contract
    /// takes — `_marks`, `_reserves`, `navLP` — would then be blind to, because each reads
    /// the pool under `bytes32(c.tokenId)` as the position's salt.
    /// @dev PRICE-PRESERVING BY CONSTRUCTION RATHER THAN BY ARITHMETIC. `modifyLiquidity`
    /// does not touch `slot0`, so `rho(id)` — which reads `sqrtPriceX96` — comes out
    /// bit-identical, and the slice is balanced at exactly the ratio the pool is standing at.
    /// This is canon's "the pool exchanges only balanced slices with [the parked layer], at
    /// the live `rho` (price-preserving)" (`core-maths.md:377`) rented rather than restated.
    /// @dev `getLiquidityForAmounts` IS CANON'S `min` (`:406`). It returns the smaller of the
    /// two legs' liquidities, so the leg in surplus simply does not bind and its remainder
    /// stays parked — fiat-surplus states leave the excess in `Z_F`, fiat-bound states leave
    /// it in `Z_R`, and neither is a branch here.
    /// @dev ZERO LIQUIDITY IS A NO-OP, NOT A REVERT, and that is canon's own empty-pool
    /// boundary (`:406`): "the balanced push is zero and the entire mint stays parked; P7
    /// does not revert and never opens a pool". `_mintVpamm`'s `NoLiquidityMinted` is the
    /// opposite rule for the opposite call — a genesis that deployed nothing is a failure,
    /// a top-up that could not afford a unit of liquidity is not.
    /// @dev The costs are computed the way `_mintVpamm` computes them and for the same
    /// reasons: v4's own `SqrtPriceMath` at the pool's own rounding (`roundUp`, the branch
    /// `Pool.modifyLiquidity` takes for a positive `liquidityDelta` in range), used as BOTH
    /// the settle amounts and the `amount0Max`/`amount1Max` slippage bounds. The pair is
    /// self-checking: settle exactly the wrong number in either direction and the lock closes
    /// on a nonzero delta, which v4 refuses with `CurrencyNotSettled`. That also means a
    /// FEE-BEARING vpAMM would revert here rather than mis-book the parked debit, and the
    /// fee is a REGISTRATION PARAMETER rather than a constant — `ViFiFactory:348` takes
    /// `p.vpammFee` straight into the `PoolKey`. Every currency this POC constructs passes
    /// zero, so `feesAccrued` is zero and the principal delta is the whole delta; a nonzero
    /// one is refused here rather than silently mis-debiting `Z_R`/`Z_F` by the fee.
    function _pushVpamm(Currency storage c, uint256 rIn, uint256 fIn) internal returns (uint256 rPaid, uint256 fPaid) {
        PoolKey memory key = c.vpammKey;
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = _priceFrame(key);

        (uint256 offer0, uint256 offer1) = c.ftIsCurrency0 ? (fIn, rIn) : (rIn, fIn);
        uint128 liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
        if (liq == 0) return (0, 0);

        uint256 paid0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, true);
        uint256 paid1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, true);

        IERC20(V4Currency.unwrap(key.currency0)).safeTransfer(address(positionManager), paid0);
        IERC20(V4Currency.unwrap(key.currency1)).safeTransfer(address(positionManager), paid1);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.INCREASE_LIQUIDITY), uint8(Actions.SETTLE), uint8(Actions.SETTLE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(c.tokenId, liq, SafeCast.toUint128(paid0), SafeCast.toUint128(paid1), bytes(""));
        params[1] = abi.encode(key.currency0, paid0, false);
        params[2] = abi.encode(key.currency1, paid1, false);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);

        (fPaid, rPaid) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
    }

    /// @dev The balanced pull of canon's P8, the exact mirror of `_pushVpamm`: takes the
    /// slice of the position worth `rWanted` redemption tokens back into this contract, and
    /// returns what BOTH legs actually delivered.
    /// @dev `DECREASE_LIQUIDITY` + two explicit `TAKE`s (`Actions.sol:11` and `:43`).
    /// `TAKE_PAIR` would have swept the whole credit whatever it turned out to be, which is
    /// precisely the readback this contract refuses to book off: naming the amounts makes the
    /// call self-checking the way `_pushVpamm`'s settles are — a credit larger than the two
    /// numbers below leaves a positive delta and v4 closes the lock with `CurrencyNotSettled`.
    /// The same numbers are passed as `amount0Min`/`amount1Min`, so the periphery's own
    /// `validateMinOut` refuses a pool that pays even one wei less.
    /// @dev THE LIQUIDITY IS DERIVED FROM THE R LEG ALONE, not from a pair of offers. P8's
    /// quantity is `Delta_R`; the fiat leg is whatever `rho` makes it, which is the definition
    /// of a balanced slice. `getLiquidityForAmount0`/`1` are the exact inverses of the
    /// `getAmountXDelta` used to price it back, so the round trip loses at most the one wei
    /// the floor discards.
    /// @dev IT DELIVERS AT MOST `rWanted`, NEVER MORE. v4 rounds a removal DOWN, so the
    /// caller must exercise what came back rather than what it asked for — favour-the-
    /// protocol, and the residue stays in the pool where it was already protocol-owned.
    function _pullVpamm(Currency storage c, uint256 rWanted) internal returns (uint256 rGot, uint256 fGot) {
        PoolKey memory key = c.vpammKey;
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = _priceFrame(key);

        // R is currency1 exactly when FT is currency0, so the leg that prices it is
        // `amount1` over `[sqrtLower, sqrtPrice]` and otherwise `amount0` over
        // `[sqrtPrice, sqrtUpper]` -- the two halves `getAmountsForLiquidity` reads back.
        uint128 liq = c.ftIsCurrency0
            ? LiquidityAmounts.getLiquidityForAmount1(sqrtLower, sqrtPriceX96, rWanted)
            : LiquidityAmounts.getLiquidityForAmount0(sqrtPriceX96, sqrtUpper, rWanted);
        if (liq == 0) return (0, 0);

        uint256 got0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, false);
        uint256 got1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, false);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.DECREASE_LIQUIDITY), uint8(Actions.TAKE), uint8(Actions.TAKE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(c.tokenId, liq, SafeCast.toUint128(got0), SafeCast.toUint128(got1), bytes(""));
        params[1] = abi.encode(key.currency0, address(this), got0);
        params[2] = abi.encode(key.currency1, address(this), got1);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);

        (fGot, rGot) = c.ftIsCurrency0 ? (got0, got1) : (got1, got0);
    }

    /// @dev The widest range the given tick spacing admits. Full-range is what makes the
    /// position a constant-product book over the whole price domain, so navLP() never has
    /// to reason about the position being out of range.
    /// @dev Takes the spacing rather than reading `vpammKey`, because each registry entry
    /// carries its own.
    function _fullRange(int24 spacing) internal pure returns (int24 lower, int24 upper) {
        lower = TickMath.minUsableTick(spacing);
        upper = TickMath.maxUsableTick(spacing);
    }

    /// @dev THE POSITION'S PRICE FRAME, in one place: the full-range ticks the position spans,
    /// both of their sqrt prices, the pool's id, and the price standing at `slot0` right now.
    /// Five bodies used to derive this for themselves -- `_mintVpamm`, `_pushVpamm`,
    /// `_pullVpamm`, `_reserves` and `_marks` -- in two shapes that disagreed only about
    /// whether the two tick sqrt prices were worth a local, which left `_reserves` and `_marks`
    /// re-deriving them inside a `getAmountsForLiquidity` argument list. There is one answer to
    /// "what frame is this position marked in", so a sixth caller cannot pick a different one.
    /// @dev HOISTING THE `slot0` READ ONE FRAME EARLIER CANNOT CHANGE A VALUE, and that is the
    /// one hazard worth naming rather than assuming. Three of the callers then MUTATE
    /// liquidity, but `modifyLiquidity` does not touch `slot0` -- stated in `_pushVpamm`'s own
    /// "PRICE-PRESERVING BY CONSTRUCTION" docblock and again on `lockedD` -- so the price this
    /// reads is the price those calls run at wherever the read sits. The other two are `view`.
    /// @dev Takes the key by value rather than the currency, because `_mintVpamm` runs at
    /// genesis with a key that is not in the registry yet.
    function _priceFrame(PoolKey memory key)
        internal
        view
        returns (PoolId pid, int24 lower, int24 upper, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96)
    {
        (lower, upper) = _fullRange(key.tickSpacing);
        sqrtLower = TickMath.getSqrtPriceAtTick(lower);
        sqrtUpper = TickMath.getSqrtPriceAtTick(upper);
        pid = key.toId();
        (sqrtPriceX96,,,) = poolManager.getSlot0(pid);
    }

    /// @dev THE POSITION'S OWN READ, in one place: what the vpAMM holds for a registered
    /// currency as `(X_R, Y_F)` in WAD, plus the pool handles and fee-growth checkpoints a
    /// caller needs to price the fees on top of it. `_reserves` and `_marks` each derived this
    /// for themselves and agreed line-for-line except that `_marks` kept the two fee-growth
    /// returns of `getPositionInfo` that `_reserves` discards -- so the read is shared and the
    /// discarding moved to the caller that does not want them.
    /// @dev ALWAYS OFF LIQUIDITY, NEVER OFF A TOKEN BALANCE: full-range `LiquidityAmounts` at
    /// the live price against the position's own liquidity. A balance is a donation away from
    /// wrong; the position is not.
    /// @dev The two fee-growth returns are the position's last-settled CHECKPOINT, not fees --
    /// `_feesOwed` is what turns them into an amount, and its docblock carries why a mark that
    /// priced `liquidity` alone would under-report a fee-bearing pool by everything it had
    /// earned. They are returned rather than consumed here because `_reserves`' three callers
    /// want principal only.
    /// @dev EIGHT RETURNS IS THE COST OF ONE READ. `_priceFrame` hands back six, three of which
    /// (the two tick sqrt prices and the live price) are consumed here and not re-exported, and
    /// what leaves is the five values a caller cannot re-derive without repeating the two
    /// external reads, plus the oriented pair. `_reserves` below is the two-value door onto it.
    function _positionAmounts(Currency storage c)
        internal
        view
        returns (uint256 xR, uint256 yF, PoolId pid, int24 lower, int24 upper, uint128 liq, uint256 f0, uint256 f1)
    {
        uint160 sqrtLower;
        uint160 sqrtUpper;
        uint160 sqrtPriceX96;
        (pid, lower, upper, sqrtLower, sqrtUpper, sqrtPriceX96) = _priceFrame(c.vpammKey);
        (liq, f0, f1) = poolManager.getPositionInfo(pid, address(positionManager), lower, upper, bytes32(c.tokenId));
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(sqrtPriceX96, sqrtLower, sqrtUpper, liq);
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
    }

    /// @dev The vpAMM's own reserves for a registered currency, WAD -- `(X_R, Y_F)`, the
    /// raw amounts `contraction`'s quadratic needs, not the ratio `rho(id)` reports. Principal
    /// only: the fee-growth checkpoints `_positionAmounts` returns are dropped here, which is
    /// the whole of the difference between this and what `_marks` asks the same read for, and
    /// the reason three callers do not carry an eight-value tuple to ignore six of it.
    function _reserves(Currency storage c) internal view returns (uint256 xR, uint256 yF) {
        (xR, yF,,,,,,) = _positionAmounts(c);
    }

    /// @dev Canon's P6 effect, factored out because it has TWO callers rather than for
    /// symmetry: `deployHubToHeadroom` is the standalone governance row, and
    /// `registerCurrency` composes the same row onto the float leg to reach canon's genesis
    /// state (Definition 10, `core-maths.md:566`, "the buffer arrives by the float-leg and
    /// P6 rows"). One place the two buckets can move against each other means the composite
    /// genesis and the live passage cannot drift.
    /// @dev THE BOUND LIVES IN THE CALLERS, not here. `deployHubToHeadroom` checks `d` against
    /// `c.hU` and names the refusal; `registerCurrency` deploys exactly the hub it credited
    /// two lines earlier, so a check there could not fire.
    function _deployToHeadroom(Currency storage c, uint256 d) internal {
        c.hU -= d;
        c.sU += d;
    }

    /// @dev Books what a venue round trip kept, against the float. `A_U` is the first stage
    /// of canon's own impairment waterfall (§5.5, `core-maths.md:425`), and putting the
    /// dollars to work is the float's decision, so the float is what carries the cost of it.
    /// @dev IT REFUSES RATHER THAN REACHING PAST `A_U`. Once the float is exhausted the only
    /// bucket left to absorb a shortfall is a currency's escrow, and moving a loss onto
    /// `S_U` is the seniority waterfall this POC does not build -- the same posture the
    /// yield mark takes on an impairment. A revert here is a refusal to mis-book, not a
    /// missing feature.
    function _bookFriction(uint256 friction) internal {
        if (friction == 0) return;
        if (friction > aU) revert FrictionExceedsFloat(friction, aU);
        aU -= friction;
    }

    /// @dev Tops the idle USDC balance up to `amount` out of the AYC venue, so a path that
    /// must pay exact dollars can pay them wherever the assets happen to be sitting. No-ops
    /// when no venue is bound and when the balance already covers the payment, which is what
    /// leaves every pre-AYC path behaving exactly as it did.
    /// @dev THIS IS THE ONE BALANCE READ, AND IT MARKS NOTHING. Every ledger in this
    /// contract — `aU`, `sU`, `zF`, `zR` — is a written number precisely so that a donation
    /// cannot inflate what the vault reports it holds. Reading the core's own USDC balance
    /// to answer "is there enough here to pay this, or must I withdraw" is the opposite
    /// question: a donation makes it pull LESS from the venue and changes no book, and a
    /// balance that lied downward would only cost an unnecessary round trip. The line is
    /// marking versus routing, and this is routing.
    /// @dev Pulls only the SHORTFALL, not the whole payment. Withdrawing `amount` when the
    /// core already holds most of it would burn AYC the protocol did not have to touch and
    /// pay the venue's rounding on all of it rather than on the part that had to move.
    /// @dev Returns what the venue kept: PSM3 floors on the way out too, so the position
    /// gives up marginally more than the core receives, and the caller books that against
    /// the float. Measured on the pinned fork: 1 raw USDC unit on a 4,000e6 pull. Left
    /// unbooked it is a real shortfall of backing against the buckets, and canon's singleton
    /// bound `M_U <= value(USDC) + value(AYC)` (`:154`) fails by exactly it.
    /// @dev The `before - aycValue()` subtraction cannot underflow: a withdrawal strictly
    /// reduces the sUSDS the venue holds, and the valuation is monotone in that balance.
    function _fund(uint256 amount) internal returns (uint256 friction) {
        if (address(adapter) == address(0)) return 0;
        uint256 idle = usdc.balanceOf(address(this));
        if (idle >= amount) return 0;

        uint256 need = amount - idle;
        uint256 before = aycValue();
        adapter.withdrawExact(need, address(this));
        uint256 consumed = before - aycValue();
        aycMarked[address(adapter)] -= consumed;
        friction = consumed > need ? consumed - need : 0;
    }

    /// @notice How much of the float may leave right now.
    /// @dev `aU` ALONE, never the idle USDC balance — see `drawFloat`. The float is a
    /// ledger of what is allocatable, and `_fund` is what makes the assets follow it.
    /// @dev THIS FUNCTION DID NOT CHANGE WHEN THE AIRLOCK LANDED AND DID NOT NEED TO. It
    /// over-reported by exactly the genesis buffer for four milestones, not because `aU`
    /// was the wrong thing to return, but because committed capital was sitting in `aU`.
    /// `registerCurrency` now moves that buffer into the currency's `hU`, and canon's
    /// access invariant (`core-maths.md:423`) — value committed to a VFE returns to the
    /// float solely via `H_U -> A_U` — makes `pullFromHub` the only way back. The ceiling
    /// became correct by the bucket leaving, which is the argument for fixing a ledger
    /// rather than a getter.
    function maxDraw() public view returns (uint256) {
        return aU;
    }

    /// @dev Canon's escrow for ONE currency, `E_U = S_U + Q_U + B_U + H_U` (`core-maths.md:147`
    /// -- the identity itself; `:608` is only the proof paragraph that uses it). A named read
    /// rather than a repeated sum because three call sites want it and they must not be able to
    /// disagree: the yield mark's cross-VFE denominator, that mark's per-currency weight, and
    /// `M_U` in the impairment branch below. The two-term `c.sU + c.hU` this replaces was
    /// correct only while `gamma = 0` and was wrong from the moment fees accrued (`00e1ef7`);
    /// having one definition is what stops the next term arriving in some of the places it
    /// belongs.
    function _escrow(Currency storage c) internal view returns (uint256) {
        return c.sU + c.hU + c.qU + c.bU;
    }

    /// @dev `Sum_i E_U(i)` over the registry, and `liveOnly` chooses WHICH registry: every
    /// entry, or the live ones alone. Canon's singleton bound
    /// `M_U = A_U + Sum_i E_U(i) <= value(USDC + AYC)` (`core-maths.md:154`) wants the first;
    /// every `∝ E_U` split, in both directions of the mark, wants the second.
    /// @dev THE PARAMETER IS THE DISTINCTION, AND IT IS THE MOST LOAD-BEARING ONE IN THIS FILE.
    /// These were two functions differing by a single `continue`, and the argument for keeping
    /// them apart was that the difference matters too much to hide. It does matter that much --
    /// which is why it is now spelled at each call site by name (`{liveOnly: true}`) instead of
    /// being carried by a prefix on a function name, and why both questions are stated here
    /// where a reader meets them together rather than forty lines apart.
    /// @dev THE TWO QUESTIONS. `M_U` (`:154`) asks whether custody holds the USDC behind every
    /// BOOKED claim, and a terminated VFE's claims are still booked and still owed -- so the
    /// bound must keep counting it, and with `liveOnly = false` it does. The `∝ E_U` split asks
    /// a different question: which VFEs is a mark's `y` apportioned ACROSS. Canon answers it at
    /// `:848` -- past termination the rent and the user claim are "held static awaiting
    /// collection" -- so a terminated entry is not a share of the vault's equity in either
    /// direction. Answering either question with the other's sum breaks it: an impairment would
    /// apportion against escrow it cannot debit, or the bound would stop covering the claims it
    /// exists to cover. ONE SUM WITH TWO SCOPES IS NOT ONE ANSWER TO BOTH -- the flag is what
    /// keeps them apart, and a caller that picks the wrong one is as wrong as it ever was.
    /// @dev STATIC MEANS BOTH DIRECTIONS, AND THE POSITIVE ONE IS NOT AN OVERSIGHT. Canon's P4
    /// lands recognized yield "in the VFE *as headroom*: `E_U' = E_U + y`, `S_U' = S_U + y`,
    /// hence `C_U' = C_U + y`" (`:427`) -- a credit to the CONVERGENCE PURSE, which is what pays
    /// for repricing (Definition 6's subsidy, `:236`). A closed venue has no repricing left to
    /// fund and its Vault share has already collapsed through the hub to the float (`:848`), so
    /// the credit would land on a purse no door can reach: `convertExcessHeadroom` refuses,
    /// `pullFromHub` refuses, and the `C_U` stage below could not spend it back out either. Its
    /// escrow sits in exactly the position `A_U` already sits in -- custody backing a claim,
    /// with no purse of its own to refill -- and canon gives `A_U` no P4 row for the same reason.
    /// @dev AND IT IS NOT A LOCAL JUDGEMENT CALL: `univifi` reached the identical rule
    /// independently and audited it -- "pooled allocation reads the LIVE eligibility set only --
    /// terminated books' escrow and pots are static (Thm 2 Step 3)" (`univifi/AUDIT.md:159`,
    /// LIFECYCLE #79). Canon plus prior art, both directions, one sum.
    /// @dev UNBOUNDED ENUMERATION, exactly `navL()`'s: the registry has no cap, so this grows
    /// with every currency registered. Recorded there rather than restated here.
    function _escrowTotal(bool liveOnly) internal view returns (uint256 total) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            Currency storage c = currencies[currencyIds[i]];
            if (liveOnly && c.terminated) continue;
            total += _escrow(c);
        }
    }

    /// @dev What the three per-VFE stages of the Vault claim can absorb across the whole
    /// registry, USDC 6 dp -- `Sum_i (H_U + Q_U + C_U)`, the escrow half of canon's
    /// `A_U -> H_U -> Q_U -> C_U` (`core-maths.md:429`). `terminate` adds `aU` to it to get the
    /// whole claim, which is also the number `markYield` reports as `vaultClaim` when it
    /// refuses.
    /// @dev `B_U` IS NOT IN IT AND THAT IS THE SENIORITY, NOT AN OMISSION. Beta is canon's
    /// stage 4 and sits strictly past stage 3's forced realization -- "only past ALL realized
    /// vault equity the residual reaches Beta" (`:429`) -- so a claim that included the rent
    /// would let the door open one stage too late and the vault absorb one stage too little.
    /// @dev IT IS THE CAPACITY, MEASURED, RATHER THAN WHAT A DRAIN WOULD TAKE. `_absorbStage`
    /// spends each bucket to the unit before the next is touched, so the two agree exactly;
    /// this reads the buckets because `terminate` must not run the stages to find out.
    /// @dev IT ENUMERATES EVERY ENTRY, TERMINATED ONES INCLUDED, AND STILL AGREES WITH THE STAGES
    /// TO THE UNIT -- which is what the sentence above requires of it. A terminated entry
    /// contributes zero to all three terms by construction: `terminate` zeroes `H_U` and `Q_U` and
    /// leaves `S_U == S_R`, so `_headroom(c)` is zero here and cannot revert either. That is the
    /// same precondition `_absorbStage`'s debit loop rests on and it is written out in full there;
    /// a skip in this loop would add a branch that changes no number.
    /// @dev UNBOUNDED ENUMERATION, exactly `_escrowTotal`'s and `navL()`'s. Recorded there.
    function _vaultClaimTotal() internal view returns (uint256 total) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            Currency storage c = currencies[currencyIds[i]];
            total += c.hU + c.qU + _headroom(c);
        }
    }

    /// @dev The two sides of canon's stage-3 door (`core-maths.md:429`), read together because
    /// they are only meaningful against each other: `residual` is the unbooked impairment
    /// `M_U - value(AUM)` measured at canon's own bound (`:154`), and `vaultClaim` is everything
    /// stages 1 and 2 can still absorb, `A_U + Sum_i (H_U + Q_U + C_U)`. Stage 3 opens exactly
    /// where the first exceeds the second.
    /// @dev IT IS ONE DEFINITION BECAUSE TWO DOORS ASK THE SAME QUESTION. `terminate` (stage 3b)
    /// and `_realizationNeed` (stage 3a) both refuse with `ForcedRealizationNotRequired` on the
    /// same boundary and carry the same two numbers in the payload; written twice, one of them
    /// would eventually measure a different `M_U` from the other and the two doors would disagree
    /// about which side of the ladder the protocol is on.
    /// @dev `markYield` DOES NOT CALL IT, AND THAT IS NOT A DRIFT. The mark already holds the
    /// venue's live valuation in hand -- it is what decided the branch -- so it forms `backing`
    /// from that rather than paying `aycValue()` a second time, and it needs the residual before
    /// it has spent anything. The quantity is the same; the read is not free there.
    /// @dev `residual` CLAMPS AT ZERO RATHER THAN UNDERFLOWING, because the bound is an
    /// inequality and the slack side of it is the ordinary state: `value(AUM) >= M_U` is what
    /// holds whenever there is unrecognized gain, and both callers want "nothing to realize"
    /// there rather than a revert.
    function _impairmentResidual() internal view returns (uint256 residual, uint256 vaultClaim) {
        uint256 backing = usdc.balanceOf(address(this)) + aycValue();
        uint256 booked = aU + _escrowTotal({liveOnly: false});
        residual = booked > backing ? booked - backing : 0;
        vaultClaim = aU + _vaultClaimTotal();
    }

    /// @dev THE APPORTIONMENT ITSELF, WRITTEN ONCE, so that `realizationShare(id)` and
    /// `terminate`'s guard cannot drift: the view is this function over `liquidCapacity(id)`, and
    /// the guard is this function over a capacity it has ALREADY read, which is the whole reason
    /// the capacity is a parameter rather than an `id`. A guard that called the public view would
    /// pay `liquidCapacity(id)` a second time for a number it is holding -- MEASURED at 18,852
    /// gas on a three-entry registry, and 10 BYTES more than this shape besides.
    /// @dev `realizeForLoss`'s PASS 0 STILL DOES NOT CALL IT, for the reason under the view: this
    /// re-enters `_realizationNeed` per call, and the driver must not sweep the registry once per
    /// VFE. That single deliberate duplication is what
    /// `test_realizationShare_isWhatTheDriverDemandsToTheUnit` holds equal.
    function _realizationShare(uint256 capacity) internal view returns (uint256) {
        (uint256 need, uint256 total,) = _realizationNeed();
        return Math.mulDiv(need, capacity, total);
    }

    /// @dev The two numbers canon's stage-3a apportionment is written in terms of (`:429`),
    /// read once from one place so the driver and the per-VFE view cannot price different
    /// states: `need` is the impairment residual left past the WHOLE Vault claim -- what stage
    /// 3a is asked for -- and `total` is the effective gauge summed over the live registry, the
    /// denominator it is apportioned by. `residual` is the GROSS impairment the two were
    /// derived from, returned rather than recomputed because `Realized` reports it and a second
    /// `_impairmentResidual()` would sweep the registry twice more to say the same thing.
    /// @dev `need` IS THE POST-CLAIM REMAINDER AND NOT THE GROSS RESIDUAL, which is `terminate`'s
    /// reading of the same sentence and settled there: the ledger stages run first and "the
    /// residual therefore realizes vault position equity" is what is left for stage 3 to raise.
    /// `markYield` REVERTS at stage 3 rather than running it, so the stage-2 debits are unwound
    /// by the time this is asked -- the claim is intact and must be subtracted, not assumed
    /// spent. That is also why `M_U <= value(AUM)` is restored by this function FOLLOWED BY a
    /// `markYield`, and not by this function alone.
    /// @dev IT REVERTS RATHER THAN RETURNING ZERO, AND THE TWO NAMES ARE THE TWO ENDS OF THE
    /// STAGE. `ForcedRealizationNotRequired` is `terminate`'s first half verbatim and
    /// `markYield`'s `ForcedRealizationRequired` inverted -- stages 1 and 2 still cover the loss,
    /// so stage 3 is shut. `NoLiquidCapacity` is the far end: every live VFE is at its
    /// `Delta^max_R` floor and there is nothing left for a pro-rata split to reach.
    /// @dev IT SHARES `terminate`'s FIRST GUARD HALF THROUGH `_impairmentResidual`, AND
    /// `terminate` REACHES THE REST OF IT ONLY THROUGH `realizationShare`. The two doors agree on
    /// the boundary and on the split; where they part is `NoLiquidCapacity`, which is this
    /// function's far end and must never be `terminate`'s answer -- a registry with no capacity
    /// left is where every VFE must close, not where the door shuts. `terminate` avoids it by
    /// reaching `_realizationShare` only when the entry's own capacity witnesses a non-zero
    /// denominator, and reading `liquidCapacityTotal()` directly when it does not.
    /// @dev `need` IS NOT CAPPED AT `total`, AND AN EARLIER DRAFT CAPPED IT -- REMOVED, BECAUSE
    /// THE CAP WAS BOTH REDUNDANT AND WRONG FOR THE VIEW. Redundant for the driver: past `total`
    /// every pass-0 share exceeds the capacity it is then clamped to, so the registry drains flat
    /// and `realized` lands on `total` either way (MEASURED -- the substitution left the whole
    /// suite green). Wrong for `realizationShare`, which is the part that matters: with `need`
    /// capped, a registry that CANNOT cover the residual publishes `share_i == liquidCapacity(i)`
    /// for every VFE, so the predicate canon's stage 3b turns on -- a VFE that "must dip past its
    /// liquid capacity into the `Delta^max_R` reserve" (`:429`) -- is false everywhere in exactly
    /// the state where it must be true for all of them. Uncapped, the share exceeds the capacity
    /// and the predicate fires. `realizeForLoss` stops at the residual through the per-VFE cap
    /// and `remaining`, which is where the stop belongs.
    function _realizationNeed() internal view returns (uint256 need, uint256 total, uint256 residual) {
        uint256 vaultClaim;
        (residual, vaultClaim) = _impairmentResidual();
        if (residual <= vaultClaim) revert ForcedRealizationNotRequired(residual, vaultClaim);

        need = residual - vaultClaim;
        total = liquidCapacityTotal();
        if (total == 0) revert NoLiquidCapacity(need);
    }

    /// @dev The per-VFE stages of canon's Vault claim (`core-maths.md:429`), in canon's order.
    /// The name is canon's own: `:429` reads "the `H_U` stage ... the `Q_U` stage ... the `C_U`
    /// stage", so the enum says what the spec says rather than inventing a second vocabulary.
    /// `A_U` is not one of them because it is the singleton float and takes no spread -- canon
    /// calls it "a float write-down outside `E_U`" and gives it no row. `B_U` is not one of them
    /// because Beta is canon's stage 4, which sits strictly past stage 3's forced realization --
    /// "only past ALL realized vault equity the residual reaches Beta" -- so taking it here would
    /// invert the Vault -> Beta -> Fiat seniority the section exists to enforce.
    /// @dev IT EXISTS SO THE `∝ E_U` SPLIT IS WRITTEN ONCE. The three stages differ only in which
    /// field they debit, and three copies of the split is how the next correction to it lands in
    /// two of them -- the drift `_escrow` closed for the mark's denominator at `00e1ef7`.
    /// Solidity has no storage pointer to a value type, so the field is selected by this enum
    /// rather than handed to the loop.
    enum VaultStage {
        HubUsd, // H_U -- canon's row `(0,0,0,0,-y | 0,-y)`
        AlphaFees, // Q_U -- canon's row `(0,0,-y,0,0 | 0,-y)`
        Purse // C_U -- canon's row `(-y,0,0,0,0 | -y,-y)`, an `S_U` decrement, since C_U derives
    }

    /// @dev One stage of the Vault claim, spread across every VFE `∝ E_U` (`:429`), returning
    /// what it actually took. The caller drains stages in canon's order and stops at the first
    /// that cannot cover what is left, so a stage is either drained to the unit or is the last
    /// one touched -- which is the whole content of "`C_U` last".
    /// @dev `E_U` IS READ LIVE RATHER THAN FROZEN ACROSS THE WATERFALL, because canon books
    /// `Delta E_U = -y` on every stage: a stage that drained shrank the escrows it drained from,
    /// and the proportions the next stage must use are the ones that hold when it runs. The
    /// denominator is still totalled in its own pass BEFORE this stage books anything -- a split
    /// dividing by a running total would apportion each VFE against the VFEs before it and make
    /// the result depend on registration order, the same trap the positive branch's `eTotal` pass
    /// avoids.
    /// @dev THE SECOND PASS IS NOT A SECOND POLICY, IT IS THE SAME ONE FINISHED. Two things leave
    /// a proportional pass short of what the stage can pay: each share floors, and a VFE whose
    /// bucket holds less than its share cannot carry it. Canon's ORDER is only meaningful if a
    /// stage is exhausted before the next is touched, so the sweep finishes the stage in
    /// registration order out of whatever capacity is left. It moves at most `n - 1` units of
    /// flooring dust plus whatever a capped VFE could not carry, and it does not run at all when
    /// every VFE can pay its share -- which is the case the spread is asserted on.
    /// @dev A TERMINATED VFE IS NOT IN THE `∝ E_U` WEIGHT, AND `M_U` STILL COUNTS IT -- two uses
    /// of the same Sigma that must diverge. The reason is canon's STATICITY: `:848` holds a
    /// terminated entry's rent and user claim "static awaiting collection" and Step 3 (`:864`)
    /// puts that escrow below the whole junior stack, so it is not a share of vault equity for a
    /// mark to apportion across in either direction. The rule, and the prior art that reached it
    /// independently, are recorded once at `_liveEscrowTotal`; the backing bound is the other
    /// question and gets the other sum, also recorded there.
    /// @dev THE HARM IT IS *NOT* PREVENTING, WRITTEN DOWN SO IT IS NOT RE-ASSERTED. An earlier
    /// rationale for this said a stage-2 debit against a terminated entry would take Beta and
    /// Fiat money. It cannot, on two independent counts: `VaultStage` has no Beta rung at all
    /// (see the enum), and the Purse stage's `have` is `_headroom(c)` = `S_U - S_R`, which cannot
    /// reach `S_R` -- the user claim's backing -- however large the computed share. The enum and
    /// that cap are what hold the Vault -> Beta -> Fiat ordering; this weight is about staticity.
    /// @dev THE DEBIT LOOP DOES NOT SKIP, AND THE PRECONDITION FOR THAT IS NAMED HERE RATHER THAN
    /// LEFT TO BE REDISCOVERED. A terminated entry's three stage buckets are provably empty:
    /// `terminate` zeroes `H_U` and `Q_U` and leaves `S_U == S_R`; `S_R` is frozen because the
    /// three `_burn` call sites are `contraction` and `removeDepth`, both behind `notTerminated`,
    /// and `terminate`'s own exercise, which is NOT gated but is one-shot -- a second pass
    /// reverts `AlreadyTerminated` before reaching it; and nothing refills the three, since the
    /// eight doors are gated and `markYield`'s gain branch steps over the entry. So `have == 0`,
    /// the cap takes `want` to zero, and a `continue` here would be a no-op branch rather than a
    /// guard -- which AGENTS.md section 11 says to delete rather than keep.
    /// @dev THAT PROOF IS OVER THE PRODUCTION SURFACE, WHICH IS THE SCOPE IT NEEDS AND NOT MORE.
    /// `MetaVifiHarness.exposed_mint` reaches `_mint` on any id, terminated included, because the
    /// gate is on `expansion` rather than on the row -- deliberately, see `notTerminated`. A test
    /// build can therefore refill a closed entry's `S_U` where a deployed core cannot, so read
    /// the paragraph above as "no production path", not as an absolute.
    /// @dev WHAT WOULD MAKE THE SKIP NECESSARY AGAIN, WHICH IS THE POINT OF NAMING THE
    /// PRECONDITION. Any future path that CREDITS a terminated `H_U`, `Q_U` or headroom. Canon's
    /// stages 4 and 5 reach a terminated book on purpose -- "only past ALL realized vault equity
    /// the residual reaches Beta" (`:429`) -- and a settlement row that moved value back into one
    /// of these three would leave this loop weighting an entry the denominator has already
    /// excluded: `need * E_U / eTotal` against a total the entry is not part of, which is a share
    /// nothing proportions. The skip comes back with that row, not before it.
    function _absorbStage(uint256 need, VaultStage stage) internal returns (uint256 taken) {
        uint256 n = currencyIds.length;
        if (need == 0 || n == 0) return 0;
        uint256 eTotal = _escrowTotal({liveOnly: true});
        if (eTotal == 0) return 0;

        uint256 remaining = need;
        // Pass 1 pays each VFE's proportional share, capped at what that VFE actually holds.
        // Pass 2 sweeps whatever the caps left behind, in registration order. Two passes rather
        // than one because a VFE that cannot cover its share must not silently shrink the
        // stage -- the shortfall belongs to the VFEs that can still pay it, at this stage,
        // before the order moves on.
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 i = 0; i < n && remaining > 0; i++) {
                Currency storage c = currencies[currencyIds[i]];
                uint256 have = stage == VaultStage.HubUsd ? c.hU : stage == VaultStage.AlphaFees ? c.qU : _headroom(c);
                uint256 want = pass == 0 ? Math.mulDiv(need, _escrow(c), eTotal) : remaining;
                if (want > have) want = have;
                if (want > remaining) want = remaining;
                if (stage == VaultStage.HubUsd) c.hU -= want;
                else if (stage == VaultStage.AlphaFees) c.qU -= want;
                else c.sU -= want; // C_U is derived, so the purse falls with the supply
                remaining -= want;
            }
        }
        return need - remaining;
    }

    /// @notice Recognizes what the AYC position has earned since the last mark, crediting it
    /// to each currency's convergence purse. Permissionless: it moves value in one direction
    /// only, toward the vault.
    /// @dev CANON'S P4 ROW, WHICH THIS NOW IMPLEMENTS RATHER THAN APPROXIMATES.
    /// `core-maths.md:427`: recognized yield "lands in the VFE *as headroom*:
    /// `E_U' = E_U + y`, `S_U' = S_U + y`, hence `C_U' = C_U + y`", row
    /// `(+y, 0, 0, 0, 0 | +y, +y)` (`:600`). The credit is a single `c.sU += share` per
    /// currency: `Delta H_U = 0` as the row demands, and `Delta C_U = +y` follows from
    /// `C_U = S_U - S_R` with `S_R` untouched. There is no `c.cU` line because there is no
    /// `cU` ledger — see `cU` below.
    /// @dev IT USED TO CREDIT `aU` AND THAT WAS A KNOWN DIVERGENCE, recorded as such rather
    /// than as an identification. While `registerCurrency` drew only `(1-zeta)*provision` the
    /// buffer stayed behind in the float and the float genuinely WAS this protocol's
    /// convergence purse (D32); the airlock split ended that, and until `C_U` was expressible
    /// the yield had nowhere canon-shaped to go — `hU` was not it either, since P4 carries
    /// `Delta H_U = 0`. That is what closes here.
    /// @dev AND THE CHANGE IS NOT COSMETIC: `aU` is what `maxDraw()` returns, so crediting
    /// the float made the yield stream immediately withdrawable by the float strategy.
    /// Canon routes it the long way on purpose — "the stream first refills the convergence
    /// purse (§4) before overflow reaches vault liquidity via P5" (`:427`) — so the door out
    /// of the purse is `convertExcessHeadroom`, above, and it opens only past `RR^max`.
    /// `navL()` is unchanged by the move: it counted `aU` at par and counts `C_U` at par.
    /// @dev THE CROSS-VFE SPLIT IS CANON'S `∝ E_U` (`core-maths.md:427`, map D-G), computed
    /// on the four-term escrow this POC actually keeps, `E_U = S_U + H_U` (`Q_U = B_U = 0`,
    /// no fees). It is a real split rather than a stub because the singleton it replaced no
    /// longer exists: every currency has its own purse now, so a credit has to say which.
    /// @dev THE ROUNDING RESIDUE STAYS UNRECOGNIZED RATHER THAN BEING SWEPT ANYWHERE. Each
    /// share floors, so the shares can sum to a few raw units under the gain; the watermark
    /// advances by what was actually BOOKED, not by the live valuation, so the remainder
    /// stays in canon's own slack term — "the slack is yield earned but not yet booked"
    /// (`:158`) — and is picked up by a later mark. Advancing the watermark to `live` would
    /// destroy it; sweeping it to `aU` would re-open the divergence this closes.
    /// @dev IT IS THE ONE MUTATING PATH THAT DOES NOT REFUSE A TERMINATED VFE, because it is
    /// not addressed to one: it takes no `id` and marks the whole AYC position, so a refusal
    /// would let a single closed venue stop every live VFE from being marked at all. It is made
    /// terminated-AWARE instead: both branches apportion over `_liveEscrowTotal`, which is the
    /// same "held static awaiting collection" (`:848`) the eight refusals enforce, expressed as a
    /// weight rather than as a revert. Only the GAIN branch also steps over the entry in its loop,
    /// and the asymmetry is deliberate rather than an omission -- a credit is a write that would
    /// otherwise land, while the impairment stages debit buckets a terminated entry has already
    /// emptied. `_absorbStage` records the precondition that makes its own loop safe without one.
    /// @dev AND THE GAIN LOOP'S `continue` IS NOT A STATICITY NICETY, IT IS AN OVER-RECOGNITION
    /// GUARD, MEASURED. Drop it and the shares are computed against a denominator the terminated
    /// entry is NOT part of, so they sum to more than the gain: on the two-currency fixture in
    /// `test_markYield_givesATerminatedVfeNoShareOfTheGain` a 500,000,000 gain recognizes
    /// 550,344,827 -- 50,344,827 of yield booked into escrow that the venue never earned, and
    /// `aycMarked` advanced by all of it. That is a broken watermark, not merely a claim that
    /// moved when canon says it should not.
    /// @dev WITH NO CURRENCY REGISTERED IT RECOGNIZES NOTHING AND SAYS SO by returning zero.
    /// There is no VFE to hold headroom, and the gain is not lost: the watermark does not
    /// move, so it is still unrecognized slack when the first currency arrives. Booking it to
    /// the float instead would be the divergence again, on the one path where it is invisible.
    /// @dev THE SIGNED MARK, STAGES 1 AND 2 — AND THE WATERFALL IS PARTIAL ON PURPOSE RATHER
    /// THAN BY OVERSIGHT. Canon's `y < 0` path (`core-maths.md:429`) is five stages: slack,
    /// then the Vault claim in the order `A_U -> H_U -> Q_U -> C_U`, then forced realization
    /// of vault POSITION equity, then Beta, then Fiat. The first two are implemented below.
    /// Past them this reverts `ForcedRealizationRequired`, which is a POINTER and no longer a
    /// dead end: stage 3a is `realizeForLoss()` and stage 3b is `terminate(id)`, both separate
    /// doors because canon calls the stage "keeper/Allocator mechanics" while this mark is
    /// permissionless and must stay gas-bounded. The error's own docblock carries the order a
    /// keeper runs them in. Stages 4 and 5 are still unbuilt.
    /// @dev STAGE 4 CANNOT BE BUILT BEFORE STAGE 3, AND THE REASON IS SENIORITY RATHER THAN
    /// EFFORT. Canon: "only past ALL REALIZED VAULT EQUITY the residual reaches Beta" (`:429`),
    /// and realized vault equity IS stage 3's output. Taking `B_U` while vault positions stand
    /// unrealized would invert the three-tier seniority — Vault (junior) -> Beta -> Fiat — that
    /// the section exists to enforce, so `B_U` is deliberately NOT a stage below. Stage 5 is
    /// explicitly "a payment rule, not a bucket decrement" and settles at termination too.
    /// @dev STAGE 1, VERBATIM (`:429`): the loss "nets against the *unrecognized* gain
    /// `value(AUM) - M_U` with **no bucket entry at all** — nothing booked was destroyed, so
    /// nothing books." So a loss inside the slack moves NOTHING: not `A_U`, not any `S_U`,
    /// not a purse, and `navL()` cannot shift across it because nothing it reads is written.
    /// @dev IT IS WRITTEN AS CANON'S BOUND, NOT AS A SUBTRACTION, AND THAT IS THE SAME
    /// QUESTION. `M_U = A_U + Sum_i E_U(i) <= value(USDC + AYC)` (`:154`) on the four-term
    /// escrow (`:147`) is the pairing `test/Ayc.t.sol`'s `_assertBackingCoversBuckets` asserts
    /// after every path that moves money; evaluating it at the ALREADY-FALLEN valuation asks
    /// "did the loss fit inside the slack" without ever forming a difference that could
    /// underflow, and it hands stage 2 its residual for free — `M_U - value(AUM)` is exactly
    /// canon's "portion that would push `value(AUM)` below `M_U`".
    /// @dev THE WATERMARK DOES NOT ADVANCE ON STAGE 1, WHICH IS WHAT KEEPS A RECOVERY FROM
    /// BEING INCOME. Nothing was booked out, so nothing may be booked back in: `aycMarked`
    /// stays at the pre-loss figure, the venue climbing back to it recognizes zero, and only
    /// value above it is a gain again. Marking down to `live` would manufacture that recovery
    /// as yield.
    /// @dev STAGE 2 IS THE VAULT CLAIM, AND ITS ORDER IS THE POINT OF IT. Canon spends the
    /// residual — "the portion that would push `value(AUM)` below `M_U`" — in the order
    /// `A_U -> H_U -> Q_U -> C_U` with `C_U` LAST, for a reason it states outright: "a
    /// collateral event degrades repricing capacity only as a final resort" (`:429`). `C_U` is
    /// what pays for repricing (Definition 6's subsidy, `:236`), so spending it early would
    /// buy a dollar of loss absorption with the protocol's ability to converge, while the
    /// float, the undeployed hub and uncollected fee income were all still sitting there. Each
    /// stage is therefore drained to the unit before the next is touched, which is what
    /// `_absorbStage` returns and this function checks.
    /// @dev `A_U` IS THE FIRST STAGE AND IT IS A SINGLETON, no per-VFE spread: canon calls it "a
    /// float write-down outside `E_U`" and gives it no row, because the float is not inside any
    /// VFE's escrow. `_bookFriction` has been a one-stage special case of exactly this since M3
    /// — venue round-trip friction charged to the float — and is now the general rule's first
    /// stage written out. The other three spread `∝ E_U` on the four-term escrow; see
    /// `_absorbStage`.
    /// @dev THE RESIDUAL IS COMPUTED ONCE, AGAINST CANON'S BOUND, AND THE STAGES THEN SPEND IT.
    /// That works because every booked stage carries `Delta E_U = -y` (`:429`), so absorbing
    /// `residual` lowers `M_U` by exactly `residual` and lands `value(AUM)` back ON the bound:
    /// stage 1's strict inequality becomes the equality the bound is written to allow. The
    /// backing invariant is "maintained through BOTH directions of the mark" — canon's words —
    /// and this is the direction that has to work for it to be true.
    /// @dev THE REFUSAL IS MEASURED RATHER THAN PRE-CHECKED, WHICH BENDS FRE-PI KNOWINGLY. A
    /// capacity check hoisted above the effects would have to enumerate the registry a second
    /// time and could disagree with what the stages actually take; running them and reading
    /// what is left cannot. The writes unwind with the revert, so the state consequence is
    /// identical and the payload is exact: `vaultClaim` is what the Vault claim could really
    /// absorb, not an estimate of it.
    /// @dev AND THE WATERMARK DOES FALL ON STAGE 2, BY EXACTLY WHAT WAS BOOKED OUT — the
    /// opposite of stage 1 and for the same reason. Value that was written off the buckets must
    /// be bookable back onto them when it returns, or a venue that fell and recovered would
    /// have destroyed real vault equity permanently. `aycMarked = marked - residual` makes a
    /// recovery to the pre-loss valuation recognize exactly the residual and not one unit more,
    /// which is what `y = live - marked` then hands the purses. It cannot underflow: every
    /// dollar in `M_U` is either idle USDC or watermarked at the venue, so `M_U - idle <=
    /// marked` and hence `residual = M_U - idle - live <= marked - live`.
    /// @dev AND STAGE 1 HAS NO CAPACITY AT ALL WHILE THE BOOKS ARE TIGHT, WHICH IS WHY IT IS
    /// NOT THE WHOLE ANSWER. The pre-AYC identity above `aU` (`:280`) generalises with a venue
    /// bound to `M_U == idle USDC + aycMarked[venue]`, and every path here preserves it —
    /// genesis, `putFloat`/`drawFloat`, `deployIdle` and `_fund` (which book their friction),
    /// the fee skims, and this mark, which advances the watermark by what it BOOKED. Subtract
    /// it and `slack == aycValue() - aycMarked[venue]`, which is negative exactly when this
    /// branch is entered. So the only backing stage 1 can spend is backing the marked venue
    /// does not account for: a bare USDC donation today (`_fund` says why a donation books
    /// nothing), and in the general shape a SECOND venue's unrecognized gain.
    /// @dev THAT IS NOT IN TENSION WITH THE PER-VENUE KEYING OF `aycMarked`, it is the other
    /// half of it. Keying the watermark per venue is what makes this branch FIRE instead of
    /// letting one venue's gain silently cancel another's loss in the arithmetic; stage 1 is
    /// where the cancellation is then done deliberately, against `value(AUM)`, under canon's
    /// own rule and with the residual visible.
    /// @dev WHICH VENUE IS BOUND DECIDES WHETHER THIS BRANCH IS REACHABLE AT ALL, and it is not
    /// a testing detail. `SusdsAdapter` prices through PSM3's `previewSwapExactIn`, a Sky ORACLE
    /// RATE that does not fall; `ERC4626Adapter` prices through `vault.previewRedeem`, a SHARE
    /// PRICE `totalAssets/totalSupply` that falls whenever a market the vault supplies takes bad
    /// debt. A lending venue losing value is the ordinary failure mode this whole waterfall
    /// exists for, so `test/Impairment.t.sol` binds the ERC-4626 venue and pins the identity
    /// across every path that moves money, plus the absorption at and either side of the
    /// boundary.
    function markYield() external returns (uint256 y) {
        address venue = address(adapter);
        uint256 marked = aycMarked[venue];
        uint256 live = aycValue();
        if (live < marked) {
            uint256 backing = usdc.balanceOf(address(this)) + live;
            uint256 booked = aU + _escrowTotal({liveOnly: false});
            // STAGE 1. Canon's singleton bound at the fallen valuation: while the backing still
            // covers every booked dollar the loss sat entirely in the slack, so nothing books
            // and the watermark stays where it is.
            if (backing >= booked) return 0;

            // STAGE 2, the Vault claim, on canon's residual `M_U - value(AUM)` -- "the portion
            // that would push value(AUM) below M_U". `A_U` first and alone until the float is
            // gone, then the three escrow stages in canon's order, `C_U` last.
            uint256 residual = booked - backing;
            uint256 need = residual;
            uint256 fromFloat = need < aU ? need : aU;
            aU -= fromFloat;
            need -= fromFloat;
            need -= _absorbStage(need, VaultStage.HubUsd);
            need -= _absorbStage(need, VaultStage.AlphaFees);
            need -= _absorbStage(need, VaultStage.Purse);
            // STAGE 3, which is a separate door. Past the Vault claim the loss can only be met
            // by realizing vault POSITION equity: `realizeForLoss()` first, then this mark
            // again, then `terminate(id)` for whatever 3a left capped.
            if (need > 0) revert ForcedRealizationRequired(residual, residual - need);

            aycMarked[venue] = marked - residual;
            return 0;
        }

        uint256 gain = live - marked;
        uint256 n = currencyIds.length;
        // E_U totalled first, in its own pass: a split that divided by a running total would
        // apportion each currency against the currencies before it rather than against all
        // of them, and the shares would depend on registration order.
        uint256 eTotal = _escrowTotal({liveOnly: true});
        if (eTotal == 0) return 0;

        for (uint256 i = 0; i < n; i++) {
            Currency storage c = currencies[currencyIds[i]];
            if (c.terminated) continue; // held static awaiting collection (`:848`)
            uint256 share = Math.mulDiv(gain, _escrow(c), eTotal);
            c.sU += share;
            y += share;
        }
        aycMarked[venue] = marked + y; // not `live`: the floored remainder stays slack
    }

    /// @notice What the core's AYC position is realizably worth, USDC 6 dp — zero when no
    /// venue is bound.
    /// @dev The asset-side companion to the buckets: canon's singleton bound is
    /// `M_U = A_U + Sum E_U(i) <= value(USDC) + value(AYC)` (`core-maths.md:154`), and this
    /// is the second term of the right-hand side. It is the venue's own realizable preview
    /// of the WHOLE held position, rounded down, not a cost basis — an over-report here is a
    /// share price that pays departing holders with money that is not there.
    /// @dev Zero rather than a revert when unbound, because that is the true answer: a core
    /// with no venue holds no AYC, and the bound above is then M2b's `M_U <= value(USDC)`
    /// with the second term absent rather than a question that cannot be asked.
    function aycValue() public view returns (uint256) {
        if (address(adapter) == address(0)) return 0;
        return adapter.valuationInUSDC();
    }

    /// @notice The booked value of the core's vpAMM position for a registered currency,
    /// USDC 6 dp.
    /// @dev Ledger-based, per canon: it reads the position's liquidity out of the
    /// PoolManager — under the PERIPHERY's key now (owner `positionManager`, salt
    /// `bytes32(tokenId)`), because that is where a position minted through v4's
    /// `PositionManager` lives — and values the two legs at the live price off the entry's own
    /// `vpammKey`/`ftIsCurrency0` and its own `D` (`dMark(id)`). It never reads a token
    /// balance, so a stray transfer into this contract cannot inflate it, and it is not
    /// booked at cost, so it is a real reconciliation rather than a restatement of what
    /// `registerCurrency` drew from the float.
    /// @dev The POSITION alone. It is one of the three terms `navL()` sums per currency,
    /// not the whole of a currency's contribution -- the parked books `Z_F` and `Z_R` are
    /// the other two, and `_marks(id)` is where all three are taken off one read of `D`.
    /// @dev The legs are marked with core-maths section 3 Definition 4, NOT valued at par
    /// and added: `registerCurrency` mints `Y_F` FT and `X_R` RT as the two legs of the
    /// same position, so pricing each at par double-counts and reads exactly 2x.
    /// Definition 4 is the unique linear family that is additive, exhausts exactly `S_R`,
    /// and prices R against F at the pool ratio; Corollary 1 gives the pool's mark as
    /// `V_R(X_R) + V_F(Y_F)`, which by Lemma 1 is two equal-valued legs.
    /// @dev NOT monotonically rounded down: `dMark(id)` floors the DENOMINATOR of both
    /// marks, which biases them up rather than down. The bias is bounded by magnitude —
    /// each mulDiv floors by under 1 wei of WAD — and the final floor to 6 dp discards
    /// twelve decimal digits, many orders coarser than that bias, so it cannot reach the
    /// last digit returned.
    /// @dev No early return for "no pool yet" or "nothing deployed": `registerCurrency`
    /// writes the entry, initialises nothing (the factory has already opened the pool)
    /// and mints the position in the same transaction, refusing a zero-liquidity mint by
    /// name (`NoLiquidityMinted`) -- so a registered id always names an initialised pool
    /// holding a live position, and an unregistered one reverts `UnknownCurrency` out of
    /// `_currency`, which is the right answer to a question about a currency that does
    /// not exist.
    function navLP(bytes32 id) public view returns (uint256) {
        (uint256 position,) = _marks(id);
        return position / USDC_TO_WAD;
    }

    /// @dev The two WAD marks one registered currency contributes to `navL()`: what its
    /// vpAMM position is worth, and what its parked books are worth.
    /// @dev `D` IS READ ONCE, HERE, and all four marks divide by that one read. Definition
    /// 4 is a linear family over a single denominator; two `dMark(id)` calls would agree
    /// today only because nothing moves between them, which is not a guarantee this
    /// contract states anywhere. Same reasoning puts `rho(id)` in a local: `V_R` is one
    /// function, not two that happen to look alike. That is also why the parked marks live
    /// in here rather than in `navL()`'s loop body -- computing them out there would take a
    /// second `D`.
    /// @dev The parked marks are taken off the entry's LEDGERS, `c.zF` and `c.zR`, never
    /// off `ft.balanceOf(address(this))`. A balance-fed mark is one donation away from
    /// inflating what the Yearn vault reports as its assets, which is the whole reason the
    /// position above is priced out of the PoolManager's accounting too. The cost is that
    /// WHATEVER MOVES EITHER PARKED BOOK MUST MOVE ITS LEDGER, or the mark here goes stale
    /// -- `registerCurrency`, `expansion`, the two depth passages `addDepth`/`removeDepth` and
    /// `terminate` are the five that do today, and the `Currency` struct carries the same
    /// warning at the declaration.
    /// @dev `Z_R` is marked at `rho/D`, NOT at par. A parked redemption token cannot be
    /// exercised on its own -- it needs commensurate fiat at `P_R`, and the pair realizes
    /// par exactly: `V_R(z) + V_F(z*P_R) = z*rho/D + z*P_R/D = z`. Booking `Z_R` at par
    /// would charge the whole dollar to the R leg and then count the fiat leg a second time
    /// through `Z_F`, so a bare mint would raise `navL()` by about twice the dollars it took.
    /// @notice Fees the vpAMM position has earned but not yet collected, in the key's own
    /// currency order.
    /// @dev THESE WERE INVISIBLE UNTIL NOW, AND AT `vpammFee = 0` THAT COST NOTHING. `_marks`
    /// discarded both fee-growth returns of `getPositionInfo` and priced `liquidity` alone,
    /// which is PRINCIPAL only. With a fee-bearing pool that would under-mark the vault by
    /// every uncollected fee it had earned — real value the position holds and `navL()` reported
    /// as zero — so a `vpammFee` could not be turned on without this.
    /// @dev The arithmetic is v4's own: the pool's CURRENT `feeGrowthInside` less the
    /// checkpoint the position last settled at, times liquidity, descaled by `Q128`. Both
    /// subtractions are `unchecked` deliberately — fee growth is a wrapping accumulator by
    /// design, and v4 relies on the wrap cancelling (`Pool.sol`'s own `unchecked` blocks do the
    /// same). A checked subtraction here would revert on a pool that had simply wrapped.
    /// @dev Reading rather than collecting: this is a `view`, so it cannot settle the fees into
    /// the position. `navL()` therefore counts value the pool still custodies. That is the same
    /// posture the principal legs take — they are marked in place too, not withdrawn.
    function _feesOwed(PoolId pid, int24 lower, int24 upper, uint128 liq, uint256 fg0Last, uint256 fg1Last)
        internal
        view
        returns (uint256 owed0, uint256 owed1)
    {
        if (liq == 0) return (0, 0);
        (uint256 fg0, uint256 fg1) = poolManager.getFeeGrowthInside(pid, lower, upper);
        unchecked {
            owed0 = FullMath.mulDiv(fg0 - fg0Last, liq, FixedPoint128.Q128);
            owed1 = FullMath.mulDiv(fg1 - fg1Last, liq, FixedPoint128.Q128);
        }
    }

    function _marks(bytes32 id) internal view returns (uint256 position, uint256 parked) {
        Currency storage c = _currency(id);
        (uint256 xR, uint256 yF, PoolId pid, int24 lower, int24 upper, uint128 liq, uint256 f0, uint256 f1) =
            _positionAmounts(c);
        (uint256 owed0, uint256 owed1) = _feesOwed(pid, lower, upper, liq, f0, f1);
        // The fees are oriented and then added, where this used to add and then orient the sum
        // in one ternary. Identical by construction rather than by luck: the orientation is a
        // permutation of the pair and addition is componentwise, so it distributes over it.
        // `_positionAmounts` hands the principal back already oriented, which is why only the
        // fee leg is left to swizzle here.
        (uint256 ftOwed, uint256 rtOwed) = c.ftIsCurrency0 ? (owed0, owed1) : (owed1, owed0);
        (uint256 ftAmt, uint256 rtAmt) = (yF + ftOwed, xR + rtOwed);
        uint256 r = rho(id);
        uint256 d = dMark(id);
        position = Math.mulDiv(rtAmt, r, d) + Math.mulDiv(ftAmt, 1e18, d);
        parked = Math.mulDiv(c.zR, r, d) + Math.mulDiv(c.zF, 1e18, d);
    }

    /// @dev Canon's `C_U = S_U - S_R` (`core-maths.md:72`, `:100`, `:149`) for one entry,
    /// USDC 6 dp. `S_R` is the redemption supply, which the R-location invariant
    /// `S_R = X_R + Z_R` (`:150`) makes exactly `rt.totalSupply()` — asserted after every
    /// operation that moves R, so this reads a number the contract already guards rather
    /// than a balance a donation could move (RT mints and burns are core-only, `RT.sol:19`).
    /// @dev IT IS DERIVED, NOT STORED, AND THAT IS CANON RATHER THAN A SHORTCUT. `C_U` is not
    /// one of the four escrow terms — the identity is `E_U = S_U + Q_U + B_U + H_U` (`:147`)
    /// and Theorem 1 prints `Delta C_U` AFTER the bar for exactly that reason (`:596`). Every
    /// row of that table is consistent with the identity by construction, so a stored bucket
    /// would be a fifth ledger with four places to drift from `S_U - S_R`: P1's and P7's
    /// `+Delta_U(1-lambda)` fall out of it for free at any `lambda`, and P2's and P8's
    /// sub-unit dust books itself instead of needing a sweep.
    /// @dev THE FLOOR IS ON `S_R`, WHICH BIASES `C_U` UP by under one raw USDC unit. `S_U` is
    /// already 6 dp and exact; the WAD supply is not, so the residue every 6dp/18dp exit
    /// leaves behind (`contraction`, `removeDepth`) surfaces here as the over-collateral it
    /// physically is, instead of vanishing out of `navL()` the way it did before this term
    /// existed. Flooring `S_R` rather than ceiling it is what keeps genesis EXACT:
    /// `registerCurrency` books `S_U = draw + hub` against `S_R = g.xR` with
    /// `draw = g.xR / 1e12`, so the two floors are the same floor and `C_U` comes out at
    /// `g.cU / 1e12` to the unit.
    /// @dev A NEGATIVE `C_U` IS INSOLVENCY, NOT DUST, so it is named rather than left to a
    /// panic. `RR >= 1` is canon's floor (`:236`) and no row in this contract can cross it:
    /// exits move `S_R` by at least what they move `S_U`, P5 stops at the cap, and a mint
    /// moves the two together up to a subsidy `_fundedR` caps at `C_U` itself. If this ever
    /// fires, a claim outran its escrow.
    /// @dev THIS REVERT WAS ONCE REACHABLE FROM A COMMITTED STATE, AND THAT IS WHY I2 IS A
    /// CORRECTNESS FIX RATHER THAN A REFINEMENT. Nothing on the issuance path asserts
    /// headroom — this function is reached only from `navL()` and `cU(id)`, both views — so
    /// while the funding rule was unbudgeted, an expansion one raw unit past
    /// `C_U/(lambda-1)` COMMITTED, left `S_R > S_U`, and bricked both views permanently,
    /// `navL()` included, which is the number `MetaVifiFloatStrategy._harvestAndReport`
    /// returns. The budget is enforced where the R is minted for exactly that reason: there
    /// is no un-minting it afterwards.
    function _headroom(Currency storage c) internal view returns (uint256) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (c.sU < sR) revert HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }

    /// @dev Canon's funding rule (Definition 6, `core-maths.md:236`) at its active instance
    /// `lambda = FR^n` with the curve parameter `n = 1` — the standard rule `lambda = FR`,
    /// `FR = P_R/O_R` (Definition 5, `:224`), WAD. `P_R` is the supply ratio `S_F/S_R`, the
    /// same one `pR(id)` publishes, so `lambda(id) == mulDiv(pR(id), 1e18, oR(id))` exactly.
    /// @dev `rate` IS PASSED IN RATHER THAN RE-READ. `_mintLegs`, the only caller that
    /// mutates anything, has already paid for the oracle read that sizes its fiat leg; a
    /// second read would let a rate that moved between the two price the legs off different
    /// oracles, which is precisely the drift `FR` exists to measure.
    /// @dev `n` IS FIXED AT 1 AND NOT CURATOR-SET, AND THAT IS THE GAP. Canon makes the
    /// calculation a designated policy surface, configurable per currency within deploy-time
    /// caps (`:236`); this POC has no RBAC (DESIGN.md tier 1), so the standard rule is
    /// hardcoded here and the configurability is what a production core owes on top.
    /// @dev I1 (`:229`) IS SATISFIED IDENTICALLY RATHER THAN CLAMPED. The invariant is
    /// `(lambda - 1)(FR - 1) >= 0` with `lambda = 1` exactly at `FR = 1`; at `lambda = FR`
    /// both factors are the same number, so the product is a square and the equality case is
    /// the same point. Canon asks the core to clamp an arbitrary rule back into I1; with the
    /// rule hardcoded there is no rule to clamp, and the clamp would be dead code.
    /// @dev I2's PAUSE (`:231`), CANON'S s4, IS THE ONE CLAMP THIS FUNCTION DOES CARRY:
    /// `lambda = 1` whenever `FR > 1` AND `C_U <= epsilon*S_R`. It is ONE-SIDED, and reading
    /// it as a band is the error canon calls out by name (`:236`: "the pause cannot re-arm
    /// below `RR = 1` (a floor, not a band)"). `C_U = S_U - S_R`, so the condition is exactly
    /// `RR <= 1 + epsilon` — monotone in `RR`, hence armed all the way DOWN through par,
    /// where the superseded `|RR - 1| < epsilon` form would have released the subsidy again
    /// at the moment the reserve fell furthest short. The floor is doubly held here: below
    /// `RR = 1` there is no state at all, because `_headroom` refuses it.
    /// @dev THE PAUSE IS NOT WHAT KEEPS `C_U` NON-NEGATIVE — `_fundedR` is. Canon states two
    /// mechanisms and this one is the cheaper, coarser half: it stops QUOTING a subsidy the
    /// purse could only fund a rounding error of, so `lambda(id)` reads `1` in s4 instead of
    /// reporting a rate no issuance would actually settle at. Every remaining size question
    /// — a funded purse and a trade larger than it can buy — is the split's, below.
    /// @dev `O_R == 0` IS NAMED, AND IT IS AN EXTERNAL DEPENDENCY MISBEHAVING RATHER THAN AN
    /// IMPOSSIBLE STATE. `c.rateSource` is the attested feed (`core-maths.md:224`); nothing
    /// in this contract constrains what it returns, and a zero read would otherwise divide
    /// by zero here and mint a zero fiat leg in `_mintLegs` on the way past.
    /// @dev `S_R == 0` IS NOT GUARDED, AND THE GUARD THAT USED TO BE HERE WAS DELETED RATHER
    /// THAN TESTED (AGENTS.md section 11). Registration mints `g.xR` in the same call that
    /// writes the entry, so no caller can observe a registered currency with no redemption
    /// supply; and no exit can drain it, since `contraction` is bounded by the pool's own
    /// exit math and `removeDepth` by the residual depth `S^res_R`, which reserves
    /// `Delta^max_R = x(W_F)` against the circulating fiat. `pR(id)` divides by the same
    /// supply on the same reachable domain and carries no guard either — one that fires here
    /// and not there would be claiming a threat model its sibling view declines.
    function _lambda(Currency storage c, uint256 rate) internal view returns (uint256) {
        if (rate == 0) revert ReferenceRateZero();
        uint256 sR = c.rt.totalSupply();
        uint256 protocolRate = Math.mulDiv(c.ft.totalSupply(), 1e18, sR); // P_R = S_F/S_R
        uint256 fr = Math.mulDiv(protocolRate, 1e18, rate); // FR = P_R/O_R, and lambda = FR at n = 1
        // s4: a strengthening with no purse behind it is not quoted a subsidy. One-sided in
        // `RR`, so it cannot release below par -- canon's floor, not the superseded band.
        if (fr > 1e18 && _headroom(c) * USDC_TO_WAD <= Math.mulDiv(sR, EPSILON, 1e18)) return 1e18;
        return fr;
    }

    /// @dev I2's SPLIT (`core-maths.md:231`), the half that actually bounds the spend:
    /// `Delta_U > C_U/(lambda-1)` executes in two legs — `Delta^cap_U = C_U/(lambda-1)` at
    /// the frozen `lambda`, the remainder at `lambda = 1`. Returns `Delta S_R` for a
    /// `Delta_U` of `wad` (18 dp), which is the only thing either leg changes.
    /// @dev IT IS WRITTEN AS A CEILING ON THE SUBSIDY RATHER THAN AS TWO LEGS, AND THE TWO
    /// ARE THE SAME NUMBER. Canon's split gives
    /// `Delta_R = Delta^cap_U*lambda + (Delta_U - Delta^cap_U) = Delta_U + Delta^cap_U(lambda-1)`
    /// and `Delta^cap_U(lambda-1)` is `C_U` identically, so the whole rule is
    /// `Delta_R = Delta_U + min(Delta_U(lambda-1), C_U)`: par, plus as much subsidy as the
    /// purse holds. The one-expression form is not merely tidier, it is EXACT where the
    /// literal one is not — computing `Delta^cap_U` first floors a division and then
    /// multiplies the floor back up, under-spending the budget by under a raw USDC unit,
    /// which `_headroom`'s own floor on `S_R` then rounds UP into a whole raw unit left
    /// sitting on the purse. Canon says "exactly zero" (`:236`) and means it.
    /// @dev THE PURSE LANDS ON EXACTLY ZERO, INCLUDING THE 6dp/18dp FLOOR, and that is
    /// arithmetic rather than luck. The capped branch mints `wad + C_U*1e12` of R against
    /// `S_U` rising by `usdcIn`, so `S_R` in 6 dp rises by exactly `usdcIn + C_U` — the
    /// budget is a whole number of raw USDC units by construction, so `_headroom`'s floor
    /// has nothing left to truncate and `C_U - C_U = 0` to the unit.
    /// @dev `lambda <= 1` RETURNS EARLY AND SPENDS NOTHING. A devaluation FILLS the purse
    /// (I1, `:229`), so there is no budget to test against; the branch exists to keep
    /// `issued - wad` off the negative side rather than as a policy choice.
    /// @dev IT READS THE PRE-TRADE PURSE, WHICH IS WHAT CANON SIZES `Delta^cap_U` OFF. Both
    /// callers arrange it: `_mintLegs` computes this before any of its own effects, and
    /// `addDepth`'s preceding `c.hU -= usdcFromHub` moves a bucket `_headroom` does not read.
    function _fundedR(Currency storage c, uint256 wad, uint256 lam) internal view returns (uint256) {
        uint256 issued = Math.mulDiv(wad, lam, 1e18); // Delta_U*lambda, the unbudgeted rule
        if (lam <= 1e18) return issued;
        uint256 budget = _headroom(c) * USDC_TO_WAD; // C_U in WAD: the most R above par it can buy
        return issued - wad > budget ? wad + budget : issued;
    }

    /// @notice navL = the L-book, and only the L-book: the float, plus every registered
    /// currency's vpAMM position and both of its parked books, USDC 6 dp.
    /// @dev Canon's `NAV_LP = Q_U + C_U + H_U + V_R(X_R) + V_F(Y_F) + V_F(Z_F) + V_R(Z_R)`
    /// (`core-maths.md:661`), and every term of it is now here: `Q_U` is `c.qU`, `C_U` is
    /// `_headroom(c)` and `H_U` is `c.hU`, all three added at par; `V_R(X_R) + V_F(Y_F)` is
    /// `navLP(id)`; the two parked terms complete it. The note this replaced said "`Q_U = 0`
    /// (no fees) is the only term still missing", which was true only while `gamma` was
    /// absent from the protocol entirely.
    /// @dev `B_U` IS NOT IN THIS SUM, AND ADDING IT WOULD CREDIT VAULT LPs WITH THE
    /// GUARANTOR'S RENT. It is the one place the two fee buckets must part company. Canon puts
    /// `Q_U` inside `NAV_LP` (`:661`) as "the vault's alpha-share of swap fees — the LPs'
    /// income" (`:89`), and puts `B_U` OUTSIDE it: Proposition 8's escrow balance is
    /// `E_U = NAV_LP + B_U + NAV_U` (`:667`), which only closes because `B_U` is a term
    /// beside `NAV_LP` rather than inside it, and Proposition 9 (`:671`) makes it a separate
    /// claimant `pi_U` — "fixed USD rent, paid in USDC" — with `:686` blunt that "`B_U`
    /// accrues only to `S_G`". A `navL()` that summed both would report the vault's share
    /// price as including money owed to somebody else, and `MetaVifiFloatStrategy` would mint
    /// and burn L against it.
    /// @dev IT IS EXCLUDED THE SAME WAY `V_F(W_F)` AND THE G-BOOK ARE, not on a different
    /// principle: this function is the L-book alone, and every claim that is not the vault's
    /// stays out of it whether it sits in a bucket here or on another contract's ledger.
    /// @dev THE `C_U` TERM ARRIVED WITHOUT MOVING THIS NUMBER, which is the property the
    /// whole airlock rests on. Genesis used to leave the buffer in `c.hU`; it now composes
    /// the float leg with P6, so the same dollars leave `hU` and appear in `S_U - S_R`
    /// instead — first term down by `zeta*Delta^gen_U`, second up by the same, both at par
    /// and both outside the truncation the marks share. The two airlock passages
    /// (`deployHubToHeadroom`, `convertExcessHeadroom`) move value between exactly these two
    /// terms, so they are `navL()`-neutral for the same reason.
    /// @dev IT ALSO RECOVERED VALUE THAT WAS SILENTLY DROPPED. Every 6dp/18dp exit leaves
    /// `S_R` falling by more than `S_U` (`contraction`, `removeDepth` both floor the dollar
    /// leg), so `C_U` rises by up to a raw unit per call. Before this term that
    /// over-collateral was real backing no bucket counted, and `navL()` fell by it.
    /// @dev THE `H_U` TERM REPLACED A NOTE THAT IS NOW FALSE. This block used to read
    /// "`H_U = 0` (no hub); `C_U = zeta*Delta^gen_U` is the buffer `registerCurrency`
    /// deliberately leaves behind in `aU`, so it is already counted as float" (D26a).
    /// `registerCurrency` no longer leaves it there: the buffer is drawn out of `aU` into
    /// `c.hU`, so the SAME dollars that were counted in the first term are now counted in
    /// this one. That is what makes the split `navL()`-neutral — the dollars changed ledger,
    /// not location — and it is why this term had to land in the same change as the draw.
    /// A split that moved the buffer without adding this term would have destroyed exactly
    /// `zeta*Delta^gen_U` of reported vault equity per currency.
    /// @dev `c.hU` IS ADDED WITHOUT A FLOOR AND OUTSIDE THE `/USDC_TO_WAD`. It is already
    /// USDC 6 dp — the domain `aU` and `sU` live in — so passing it through the WAD
    /// truncation the two marks share would divide it by 1e12 and floor a 50,000-dollar hub
    /// (`5e10`) to zero.
    /// @dev WHAT IS EXCLUDED, both by decision rather than by omission. `V_F(W_F)` is
    /// canon's `NAV_U` (`:664`): circulating currency is a LIABILITY to whoever holds it,
    /// not equity of the vault's LPs, and a navL that counted it would mark the vault at
    /// the value of money it owes away. The whole G-book is out for the same shape of
    /// reason -- `S_G` is a row in the ssAMM hook's own ledger and belongs to Guarantors
    /// (D26), so summing both books into one number credits LP shares with somebody else's
    /// value.
    /// @dev WHY `V_R(Z_R)` IS IN IT rather than dropped as dust. Proposition 9's
    /// exhaustiveness rests on `S_R = X_R + Z_R` with `X_R` inside `V_P` and `Z_R` DIRECTLY
    /// in `NAV_LP` (`:673`), and Proposition 8's identity fails by exactly `V_R(Z_R)`
    /// without it (`:667`). Operationally: a balanced push moves protocol-owned R out of
    /// the parked book and into the pool at the live `rho`, so booking `V_R(X_R)` while
    /// dropping `V_R(Z_R)` would mint value out of a LOCATION CHANGE -- and hand an
    /// allocator a lever that moves the vault's share price by shuffling inventory the
    /// protocol already owned. At genesis the term is only the wei v4's settlement declined
    /// (21,854 at the fixture's construction) and floors away; after a bare mint it is the
    /// whole R leg of the mint, and a bare mint raising navL by exactly the dollars it took
    /// in is the property that pins it.
    /// @dev ONE FLOOR PER CURRENCY, over that currency's whole contribution rather than one
    /// floor per mark. The marks are summed in WAD and truncated once, so this is NOT
    /// bit-identical to `A_U + Sum navLP(id) + Sum floor(parked)` -- it is up to one 6-dp
    /// unit per currency larger, because that decomposition discards each term's remainder
    /// separately. Fewer floors is the more faithful number and the direction is still down.
    /// @dev UNBOUNDED ENUMERATION. The registry has no cap, so this loop's cost grows with
    /// every currency registered and there is a count past which `navL()` cannot be called at
    /// all. That is `Valuations.nav`'s own growth problem, protocol#37's to rule on, and out
    /// of scope for the POC -- recorded here because the float strategy calls this on every
    /// Yearn report, which makes the ceiling a liveness bound and not merely a view's.
    function navL() public view returns (uint256) {
        uint256 total = aU;
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = currencyIds[i];
            (uint256 position, uint256 parked) = _marks(id);
            Currency storage c = currencies[id];
            // `c.qU` and NOT `c.bU`: the alpha-share is the LPs' income, the beta-share is the
            // Guarantor's rent and belongs to Proposition 9's separate claimant. See above.
            total += c.qU + c.hU + _headroom(c) + (position + parked) / USDC_TO_WAD;
        }
        return total;
    }

    /// @notice Canon's Definition 8 (`core-maths.md:379`): the residual
    /// `S^res_R = X_R - Delta^max_R`, the pool depth `removeDepth` (P8) may take, WAD.
    /// @dev `Delta^max_R = x(W_F)` is "the redemption depth consumed if the ENTIRE
    /// circulating supply contracts" — `ExitMath.optimalR` at the full circulating fiat,
    /// which is the same root `contraction` prices one holder's exit with. Rented, not
    /// re-derived: canon is explicit that `vfe-maths`'s `R_th` names the wrong quantity, is
    /// linear/no-slippage, AND states its constraint backwards (`:387`).
    /// @dev IT READS ON `X_R`, THE POOL RESERVE, NOT ON `S_R`, and canon calls that
    /// re-basing "the seniority protection" itself (`:409`): parked R is not purchasable —
    /// a departing holder can buy R only from the pool — so a bound on `S_R` would inflate by
    /// exactly `Z_R` and let removals drain below the service reserve.
    /// @dev `W_F` IS DERIVED FROM THE LEDGERS, never from `ft.balanceOf` of a holder:
    /// `S_F - Y_F - Z_F` is what is neither pooled nor parked, hence circulating. `Y_F` comes
    /// off the position's liquidity (`_reserves`) and rounds DOWN, so this over-states `W_F`
    /// by that residue, which over-states `Delta^max_R` and UNDER-states the removable
    /// residual — favour-the-protocol, the direction a reserve must round.
    /// @dev THIS BOUND CANNOT BE THE BINDING CONSTRAINT ON `removeDepth`, AND THE PROOF IS
    /// CANON'S OWN LEMMA 3. Write the fiat the exercise needs against the fiat the parked
    /// book plus the pulled slice can supply: `Z_R + Delta_R` R costs `(Z_R + Delta_R) P_R`
    /// fiat and is funded by `Z_F + rho*Delta_R`, so the exercise is affordable only while
    /// `Delta_R <= (Z_F - Z_R P_R)/(P_R - rho)`. Substituting the fiat partition
    /// `S_F = Y_F + Z_F + W_F` into `P_R = S_F/(X_R + Z_R)` gives
    /// `(P_R - rho) X_R = Z_F + W_F - P_R Z_R`, and the two ceilings then differ by exactly
    /// `[(P_R - rho) x(W_F) - W_F] / (P_R - rho)` — independent of `Z_R`. Lemma 3 (`:389`)
    /// proves `x(W_F) < W_F/D = W_F/(P_R + rho) <= W_F/(P_R - rho)`, so that difference is
    /// strictly NEGATIVE for every `W_F > 0`: the parked fiat runs out first, always, and the
    /// two ceilings coincide only at `W_F = 0` — canon's own "a currency whose circulating
    /// fiat falls to zero retains no `W_F`-service reserve, so P8 drains `X_R` flat"
    /// (`:406`). Measured at `test/Depth.t.sol`'s genesis: fiat ceiling 38,947 R against a
    /// residual of 40,115 R. The bound is therefore checked FIRST in `removeDepth` and is
    /// belt-and-braces against the day the exercise can source fiat from anywhere but `Z_F`
    /// (canon's §5.5 forced realization is exactly that day) — not dead weight, but not the
    /// wall an over-large removal hits first either.
    /// @dev THAT PROOF IS IN R AND THIS CONTRACT COMPARES INTEGERS, WHICH IS NOT THE SAME CLAIM
    /// AND HAS BITTEN US THREE TIMES. Lemma 3's margin is
    /// `W_F/(P_R - rho) - x(W_F) >= W_F * 2 rho / (P_R^2 - rho^2)`, LINEAR in `W_F` — so it
    /// vanishes as the circulating supply does, while the error on the ceiling it is being
    /// compared against does not. That identity holds only for a `rho` equal to `Y_F/X_R`
    /// exactly, and this contract's `rho` is `sqrtP^2` through two `mulDiv` floors, of a price
    /// whose relation to a position's MARKED `Y_F/X_R` is itself only asymptotic in the range
    /// width. The gap between the two enters the fiat ceiling amplified by
    /// `d/d(rho) = X_R/(P_R - rho)`. MEASURED on `Realization.t.sol`'s drained fixture: the
    /// amplification is 3.26e19, and `rho` sits 57.26 WAD-units off the position's `Y_F/X_R` —
    /// +56.71 of that from the range truncation and only -0.55 from this function's own floors —
    /// so the fiat ceiling carries 1,868 wei of error against a real margin of 52.66 wei. Even
    /// the run that passes reads a 1,921-wei gap that is 97% representation error, and the
    /// ordering duly reverses between `forge test` and `forge test --isolate`, which differ only
    /// by 43 wei of `Y_F`. Below roughly `W_F = 4.8e8` wei the two are not distinguishable.
    /// @dev IT IS HARMLESS, AND THE REASON IS THE 6-dp FLOOR RATHER THAN THE ORDERING. By the
    /// time the ceilings can trade places they differ by ~1e4 wei, and `liquidCapacity` floors
    /// its answer to `USDC_TO_WAD` — 1e12 — so both arms produce the same gauge to the unit.
    /// `liquidCapacity`'s `min` is what makes that true rather than merely likely, and
    /// `Realization.t.sol:test_liquidCapacity_takesTheFiatBudgetArmDownToRhosResolution` pins
    /// the equality rather than an ordering it cannot honestly assert.
    function residualDepth(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        (uint256 xR, uint256 yF) = _reserves(c);
        uint256 sF = c.ft.totalSupply();
        uint256 wF = sF - yF - c.zF; // what is neither pooled nor parked
        uint256 deltaMaxR = ExitMath.optimalR(wF, xR, yF, Math.mulDiv(sF, 1e18, c.rt.totalSupply()));
        return xR > deltaMaxR ? xR - deltaMaxR : 0;
    }

    /// @notice Canon's EFFECTIVE gauge `liquid^eff` (`core-maths.md:774`) for one registered
    /// currency, USD 6 dp: `z* + r*`, the dollars a single `removeDepth` (P8) can actually
    /// raise out of this VFE's positions. It is the weight canon's stage 3a apportions an
    /// impairment residual by -- "pro-rata across all VFEs' liquid realizable capacity (the
    /// effective gauge `z* + r*`, USD-raised)" (`:429`).
    /// @dev IT MEASURES THE CAPACITY *INCLUDING* WHAT THE PULL ITSELF SUPPLIES, and the
    /// distinction is the whole reason the number is not simply `Z_R + S^res_R`. Canon fixes a
    /// deterministic routing order -- "parked first, pool second" (`:774`) -- and `removeDepth`
    /// implements exactly it: first exercise `z* = min(Z_R, Z_F/P_R)` parked R against parked
    /// fiat, then pull a balanced slice from the pool, whose OWN fiat leg `rho` per R co-funds
    /// the exercise of the R it comes with. So `r*` is a post-pull quantity by construction, and
    /// a gauge that measured the pre-pull state instead would read `z*` alone and understate a
    /// live VFE by the whole pool leg.
    /// @dev IT IS THE LARGEST `rOut` A `removeDepth(id, rOut)` ACCEPTS -- ON EVERY STATE WHERE
    /// `Z_F >= Z_R P_R`, WHICH IS EVERY LIVE STATE THIS CONTRACT REACHES (see the `min` note
    /// below), AND NOT UNCONDITIONALLY. Canon routes `z*` of parked R; `removeDepth` splits its
    /// request at `Z_R`, and the two agree only while `z* == Z_R`. Where they do not -- a
    /// fiat-bound parked book -- a request of `z* + r*` under `z* < Z_R` never reaches the pull
    /// the gauge priced, so `requiredF` is measured against the un-topped-up `Z_F` and the call
    /// reverts `ParkedFiatShortfall`. With `P_R > rho` that costs nothing, because the same
    /// `Z_F` budget forces `r*` to zero and the gauge collapses to `z*`, which P8 does accept;
    /// it is only canon's `P_R <= rho` regime, where `r*` is `S^res_R` regardless of the budget,
    /// that could quote a request P8 refuses. That regime is not reachable here (see below).
    /// @dev THE TWO BRANCHES ARE CANON'S, VERBATIM (`:774`), and the sign of `P_R - rho` selects
    /// between them:
    ///     `P_R > rho`:  `r* = min(S^res_R, (Z_F - z* P_R)/(P_R - rho))`
    ///     `P_R <= rho`: `r* = S^res_R`
    /// The first is the fiat budget: `Z_R + Delta_R` R costs `(Z_R + Delta_R) P_R` of fiat and is
    /// funded by `Z_F + rho*Delta_R`, so the exercise is affordable only while
    /// `Delta_R <= (Z_F - z* P_R)/(P_R - rho)` -- `residualDepth`'s own docblock derives it and
    /// `Depth.t.sol`'s `_parkedFiatCeiling` measures it. In the second "the pool slice brings
    /// MORE fiat than the exercise needs ... that regime is more liquid, not less" (`:774`), the
    /// budget cannot bind and only Definition 8's removal bound is left.
    /// @dev `r*` IS NOT `residualDepth(id)`, AND THE PLAN FOR THIS MILESTONE SAID IT WAS. Canon
    /// writes `r*` as the `min` above; `S^res_R` is only its senior arm. `residualDepth`'s
    /// docblock proves from Lemma 3 (`:389`) that the fiat arm is STRICTLY the smaller for every
    /// `W_F > 0` IN R -- the two coincide only at canon's fully-exited currency (`:406`) -- so
    /// the `min` resolves to the budget on every state this contract can reach with MATERIAL
    /// fiat in circulation. Below roughly `W_F = 4.8e8` wei it resolves to neither reliably:
    /// `residualDepth`'s second docblock measures why, and the answer is that it stops mattering
    /// there because both arms floor to the same 6-dp gauge. Measured on `Realization.t.sol`'s
    /// fixture: `S^res_R` is 40,115.97 R against
    /// an `r*` of 38,947.37 R, and after one maximal P8 the gauge is ZERO while `residualDepth`
    /// still reports 2,471.44 R. Sizing stage 3a off `S^res_R` would demand dollars from a VFE
    /// that cannot raise a cent and `removeDepth` would answer `ParkedFiatShortfall`. THIS is the
    /// term M7's `terminate` guard overstates -- not `z*`, which equals `c.zR` on every live
    /// state this contract can reach.
    /// @dev `H_U` AND `Q_U` ARE DELIBERATELY NOT IN IT, though canon's Tier-2 sourcing form adds
    /// them (`liquid^eff_c = z* + r* + H_U + Q_U`, `:774`). Stage 3 is reached only once stage 2
    /// has spent `A_U -> H_U -> Q_U -> C_U` to the unit (`:429`, and `_vaultClaimTotal` is what
    /// `terminate` and `markYield` measure that with), so those two buckets are empty by the time
    /// this number is asked for. Including them would double-count the claim the ladder has
    /// already absorbed.
    /// @dev THE `min` ON `z*` AND THE `terminated` EARLY RETURN MASK EACH OTHER, AND BOTH STAY --
    /// MEASURED BY MUTATION RATHER THAN ARGUED. `Z_R` is the arm that binds on every LIVE state:
    /// `Z_F - Z_R P_R` is invariant under `_mint`, `expansion` and `contraction` (a constant
    /// 37,000 R of surplus parked fiat on `Realization.t.sol`'s fixture across all three), shrinks
    /// only under a pool-reaching `removeDepth`, and reaches zero exactly at the removal this
    /// gauge sizes -- which is where `ParkedFiatShortfall` already stands. The state where the
    /// other arm binds is a TERMINATED entry: `terminate` exercises `Z_F` to the wei and leaves
    /// `Z_R = W_F/P_R` standing as the senior reserve, so `Z_F/P_R` is zero against a `Z_R` of
    /// 10,500 R. So each of the two alone is inert -- dropping either leaves the suite at 424
    /// green -- and dropping BOTH underflows `Z_F - z* P_R` on that entry into an unnamed panic,
    /// which two tests catch. AGENTS.md section 11 admits a guard when "a call can plausibly
    /// succeed while violating it"; here the call cannot even fail cleanly without the pair.
    /// @dev A TERMINATED VFE CONTRIBUTES ZERO, and the pattern is `_liveEscrowTotal`'s -- its
    /// docblock carries the argument, canon's `:848` "held static awaiting collection" plus
    /// `univifi/AUDIT.md:159`. Theorem 2 has already realized that entry's position equity, so
    /// there is none left for stage 3a to reach. It is a statement about a functioning venue and
    /// not an identity that happens to vanish, which is why it is written rather than inferred --
    /// and stage 4 will need the opposite set, per `_escrowTotal`'s own split.
    /// @dev IT FLOORS TO 6 dp AND `terminate`'s OWN CAPACITY CEILS, WHICH IS NOT AN INCONSISTENCY.
    /// The two answer opposite questions. This one is a quantity stage 3a will DEMAND, so
    /// over-stating it asks a VFE for dollars P8 cannot deliver; `removeDepth` floors the same
    /// boundary (`usdcToHub = rExercised / USDC_TO_WAD`), so the floor is what makes the gauge
    /// agree with what actually lands in `H_U`. `terminate`'s figure is a REFUSAL threshold, where
    /// over-stating shuts a marginal door rather than opening one. Both round away from acting.
    /// @dev R IS RAISED AT PAR AND THAT IS WHY THE UNIT CONVERSION IS A DIVISION AND NOT A MARK.
    /// Definition 3 (`:67`): "exercising `Delta_R` tokens pays exactly `Delta_U = Delta_R`
    /// dollars". The gauge "quotes USD raised -- every exercised R yields par" (`:774`), so both
    /// legs are WAD R and `USDC_TO_WAD` is the whole of the conversion. A caller sizing a P8 off
    /// this must multiply back by `USDC_TO_WAD`, never re-derive the WAD figure: the floored
    /// product is the request this view has actually proved feasible.
    function liquidCapacity(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        if (c.terminated) return 0;

        // `pR(id)` and NOT the inlined `Math.mulDiv(S_F, 1e18, S_R)` the mutating passages use.
        // They inline it to skip a repeated `_currency` lookup; this function cannot make that
        // saving, because the two lines below pay the same lookup through `residualDepth(id)` and
        // `rho(id)` anyway. Calling the getter is 216 bytes cheaper on a contract that is over
        // EIP-170, which outweighs a lookup the function does not avoid either way.
        uint256 rate = pR(id);
        uint256 zStar = Math.min(c.zR, Math.mulDiv(c.zF, 1e18, rate)); // min(Z_R, Z_F/P_R)
        uint256 sRes = residualDepth(id); // S^res_R, Definition 8 (`:379`)
        uint256 poolRate = rho(id);

        uint256 rStar;
        if (rate > poolRate) {
            // `Z_F - z* P_R` cannot underflow: both arms of the `min` above satisfy
            // `z* <= Z_F/P_R`, and flooring `z* P_R` back only moves it further under `Z_F`.
            uint256 budget = c.zF - Math.mulDiv(zStar, rate, 1e18);
            rStar = Math.min(sRes, Math.mulDiv(budget, 1e18, rate - poolRate));
        } else {
            rStar = sRes;
        }
        return (zStar + rStar) / USDC_TO_WAD;
    }

    /// @notice The same gauge summed over the LIVE registry, USD 6 dp -- the denominator of
    /// canon's stage-3a apportionment (`core-maths.md:429`).
    /// @dev IT SUMS THE FLOORED PER-VFE FIGURES RATHER THAN FLOORING THE SUM, so
    /// `liquidCapacityTotal() == Sum_i liquidCapacity(i)` over the live set EXACTLY. A pro-rata
    /// split needs that identity: with the sum floored instead, the shares could total one unit
    /// more than the denominator they were drawn against and the last VFE would be asked for a
    /// dollar the gauge never promised.
    /// @dev THE LIVE SET IS `liquidCapacity`'s OWN EARLY RETURN, not a second `terminated` read
    /// here. One place decides what a closed venue contributes, which is what stops this sum and
    /// the per-VFE view disagreeing about a registry they both enumerate.
    /// @dev UNBOUNDED ENUMERATION, exactly `navL()`'s and `_liveEscrowTotal`'s. Recorded there.
    function liquidCapacityTotal() public view returns (uint256 total) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            total += liquidCapacity(currencyIds[i]);
        }
    }

    /// @notice The dollars canon's stage 3a would demand of ONE VFE at the live state, USD 6 dp:
    /// its share of the realization need, apportioned `∝` its liquid realizable capacity
    /// (`core-maths.md:429`). This is the number `realizeForLoss` asks that VFE for.
    /// @dev IT IS UNCAPPED, AND THE CAP IS EXACTLY WHAT A CALLER WANTS TO LEARN FROM IT. Canon's
    /// collateral-driven termination fires for the VFE that "must dip past its liquid capacity
    /// into the `Delta^max_R` reserve" (`:429`) -- which is the comparison `share >
    /// liquidCapacity(id)`, and returning the capped figure would make it unfireable. The driver
    /// applies the cap itself, one line after evaluating this.
    /// @dev THAT IS ALSO WHY `_realizationNeed` DOES NOT CAP `need` AT THE REGISTRY'S CAPACITY.
    /// It would cap this share a second time and from further away: with `need = min(unmet,
    /// total)`, a registry short of the residual publishes `share_i == liquidCapacity(i)`
    /// exactly, for EVERY VFE -- so the predicate reads "covered" for all of them in the one
    /// state where every one of them must close. Uncapped, `share_i > liquidCapacity(i)` and it
    /// reads what it should.
    /// @dev IT IS THE SAME EXPRESSION `realizeForLoss`'s PASS 0 EVALUATES, AND THE DRIVER DOES
    /// NOT CALL IT -- for a complexity reason rather than a stylistic one. `_realizationNeed`
    /// enumerates the registry three times (`_escrowTotal`, `_vaultClaimTotal`,
    /// `liquidCapacityTotal`, the last one Newton-solving per VFE), so calling this once per VFE
    /// inside the driver's loop would make a permissionless MUTATING path quadratic in the
    /// registry. The driver calls `_realizationNeed` once and writes the `mulDiv` out;
    /// `test_realizationShare_isWhatTheDriverDemandsToTheUnit` is what holds the two together.
    /// @dev IT REVERTS WHEN THE DOOR IS SHUT, by `_realizationNeed`'s two names, so a `view`
    /// caller learns WHY there is no share rather than reading a zero it has to interpret.
    /// @dev IT IS NOT A CAPACITY AND MUST NOT BE READ AS ONE. `liquidCapacity(id)` is what this
    /// VFE can raise; this is what it is being ASKED for, which depends on every other VFE in
    /// the registry and on an impairment outside all of them. The two are compared, never
    /// substituted.
    function realizationShare(bytes32 id) public view returns (uint256) {
        return _realizationShare(liquidCapacity(id));
    }

    /// @notice Canon's convergence purse `C_U = S_U - S_R` (`core-maths.md:72`) for one
    /// registered currency, USDC 6 dp: the over-collateralization that pays for repricing.
    /// @dev THERE IS NO `cU` FIELD AND THERE DELIBERATELY IS NOT ONE. Canon makes `C_U` a
    /// derived identity rather than a bucket — it is absent from the four-term escrow
    /// `E_U = S_U + Q_U + B_U + H_U` (`:147`) and printed after the bar in Theorem 1 (`:596`)
    /// — and every consequence of that is load-bearing here rather than tidy: see `_headroom`.
    /// The plan for this milestone asked for a `Currency.cU` field; canon wins, and the
    /// divergence is recorded in the ledger rather than in the struct.
    /// @dev WHAT `GenesisMath.g.cU` MEANS, given the above. It is the genesis TARGET
    /// `zeta*Delta^gen_U`, and `registerCurrency` reaches it by composing the float leg with
    /// P6 exactly as Definition 10 says (`:566`) — so `cU(id) == g.cU / 1e12` after a
    /// genesis, and the field that had no consumer for four milestones now has two.
    function cU(bytes32 id) public view returns (uint256) {
        return _headroom(_currency(id));
    }

    /// @notice Canon's funding rate `lambda` for one registered currency (Definition 6,
    /// `core-maths.md:236`), WAD: the factor issuance scales its R leg by, `lambda = FR`.
    /// @dev BELOW WAD IS A DEVALUATION AND ABOVE IT A STRENGTHENING, and the two are not
    /// symmetric. `lambda < 1` throttles R so fiat-per-R climbs back toward the oracle and
    /// the buyer's above-par slice `Delta_U(1-lambda)` fills `C_U` — free, always available.
    /// `lambda > 1` mints extra R and SPENDS `C_U` to do it, which is why canon caps that
    /// side with I2 (`:231`) and not this one.
    /// @dev IT REPORTS THE PAUSE BUT NOT THE SPLIT, AND A CALLER SIZING A LARGE TRADE MUST
    /// KNOW THE DIFFERENCE. I2 is two mechanisms: the s4 pause is a property of `lambda`
    /// itself and is inside this number, so a strengthening against an empty purse reads
    /// exactly `1`. The split is a property of a `Delta_U`, not of a rate — there is no
    /// `Delta_U` here to split — so a trade larger than `C_U/(lambda-1)` settles at a
    /// BLENDED rate strictly between this quote and `1`, the frozen `lambda` on
    /// `Delta^cap_U` and par on the rest (`_fundedR`). Nothing can be over-issued by
    /// misreading it: the budget is enforced on the issuance path, not requested from the
    /// caller. It is a quote that flatters a big trade, never one that endangers the purse.
    /// @dev IT IS THE PRE-TRADE RATE, and reading it after a mint gives a different number:
    /// every expansion moves `P_R` toward `O_R` (Proposition 2, `:239`), so `lambda` walks
    /// back toward WAD as the rule does its job. A caller sizing a trade off this must treat
    /// it as a spot quote, not a rate the trade will settle at.
    function lambda(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        return _lambda(c, c.rateSource.rate());
    }

    /// @notice Canon's reserve ratio `RR = S_U/S_R` (Definition 5, `core-maths.md:218`), WAD.
    /// @dev THE QUANTITY THAT WAS UNCOMPUTABLE BEFORE THE AIRLOCK. `S_U` and `S_R` were both
    /// present, but with the buffer sitting inside `aU` the escrow this divides was not the
    /// escrow canon names, so the ratio would have read `1` at every state and P5 could never
    /// have fired. It is what `convertExcessHeadroom` tests against `rrMax`.
    /// @dev `S_R = 0` RETURNS `type(uint256).max` RATHER THAN REVERTING. The ratio is
    /// genuinely unbounded there — any escrow at all over no claims at all — and the caller
    /// that cares (`convertExcessHeadroom`) never divides: it compares `S_U` against
    /// `RR^max * S_R`, which is well defined at zero. This is a reporting view; a revert
    /// would make a legitimate state unreadable.
    function rr(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(c.sU, 1e18, sR);
    }

    /// @dev Reverts UnknownCurrency for an id registerCurrency (Task 4) has never written.
    /// ft is the sentinel: registration always deploys a fresh FT, so an entry's ft is zero
    /// if and only if nothing has been registered at that id.
    function _currency(bytes32 id) internal view returns (Currency storage c) {
        c = currencies[id];
        if (address(c.ft) == address(0)) revert UnknownCurrency(id);
    }

    /// @notice The full registry entry for `id`.
    function currency(bytes32 id) external view returns (Currency memory) {
        return _currency(id);
    }

    /// @notice P_R for a registered currency: the supply ratio S_F/S_R, WAD.
    /// @dev NOT rho(id) — see rho(id)'s @dev for why the two diverge.
    function pR(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    /// @notice rho for a registered currency: the vpAMM's own ratio Y_F/X_R, WAD.
    /// @dev NOT canon's P_R, which is the supply ratio S_F/S_R — that one is pR(id). The
    /// two coincide exactly while every token minted sits in the pool (Z_R = 0, so
    /// S_R = X_R and S_F = Y_F) and diverge once anything is parked outside it or the
    /// pool is traded against — a caller wiring one to the wrong one of the two gets a
    /// plausible number, no revert.
    /// @dev sqrtPriceX96^2 is up to 2^320, so the squaring goes through mulDiv rather than
    /// a plain multiply; the two Q96 divisions leave price * 1e18.
    function rho(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96); // amount1 per amount0, WAD
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @notice D for a registered currency: pR(id) + rho(id), WAD -- core-maths section 3
    /// Definition 4's `S_F/S_R + Y_F/X_R`, the denominator both marks divide by.
    /// @dev The two terms are computed separately and NOT collapsed to `2 * rho(id)`: P_R
    /// is a supply ratio over the whole currency, rho(id) is the pool's own ratio, and
    /// they coincide only while every token minted sits in the pool. A swap, or anything
    /// parked outside the pool, moves one without moving the other.
    function dMark(bytes32 id) public view returns (uint256) {
        return pR(id) + rho(id);
    }

    /// @notice O_R for a registered currency, sourced from its own bound rate source.
    function oR(bytes32 id) public view returns (uint256) {
        return _currency(id).rateSource.rate();
    }
}
