// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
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
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {VpammSwapLib} from "src/lib/VpammSwapLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {TerminationLib} from "src/lib/TerminationLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";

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
    function bindCurrency(address core, bytes32 id) external;
    function settleRent(address holder) external returns (uint256 owed);
    function reserves() external view returns (uint256 r0, uint256 r1);
    function wadScales() external view returns (uint256 s0, uint256 s1);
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
/// is rented. Minting is `expansion`'s VARQ leg (`_mint`); burning is
/// `contraction`'s VARQ redeem leg (`CoreLib.burn`).
contract MetaVifi is IMetaVifi {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @notice One currency's full registry entry.
    /// @dev provision/premium/buffer are registration parameters (Delta^gen_U, I_R, zeta),
    /// and `genesisOr` is the fourth: the `O_R` the construction was actually built at.
    /// Genesis is a moment, not a formula evaluated whenever someone asks — `createCurrency`
    /// mints the Issuer `W_F` at the rate it read, and nothing afterwards can change how
    /// many tokens they hold. Recomputing `W_F` from a LIVE rate in `seedCurrencyStableLeg` therefore
    /// pulls the wrong number in both directions: a risen rate makes the seed unpayable, a
    /// fallen one seeds short and strands the difference on the Issuer with no second call
    /// able to place it. Storing the rate rather than `W_F` keeps the WHOLE genesis
    /// reconstructible from one entry instead of pinning one leg of it.
    /// @dev RECORDING THE GENESIS INPUTS IS NOT BOOKING DEFINITION 10'S LEDGER. `W_F`, `Z_F`
    /// and `C_U` are still derived on demand rather than stored; the four fields above are the
    /// registration parameters they are derived FROM.
    /// @dev `ssammKey` is a v4 `PoolKey`, not a pool ADDRESS: the ssAMM is a Uniswap v4
    /// pool priced by the ssAMM hook, which has no per-pool contract and no LP token.
    /// The G-book claim is the hook's `shares` row rather than an LP balance.
    /// @dev The whole key rather than its `PoolId`, mirroring `vpammKey`. A `PoolId` is a
    /// hash, so an entry holding only the id can neither be checked at registration nor be
    /// used to call the hook, which takes the key — and the hook's ledger is where `S_G`
    /// lives. The id is derived where it is wanted.
    /// @dev The domain name `Currency` collides with v4-core's own `Currency` (a wrapped-address
    /// type this file already used for pool leg addresses), so that import is aliased to
    /// `V4Currency` throughout and this struct keeps the domain name.
    /// @dev `gamma` and `alphaBps` are registration parameters like the three above them, and
    /// canon's fee is exactly two numbers: ONE rate `gamma` and ONE share `alpha`, with
    /// `alpha + beta = 1` (`core-maths.md:107`). `beta` is DERIVED rather than stored for that
    /// reason — a second field could disagree with the first, and the identity canon states is
    /// the thing that must not be storable in a broken state. `_splitFee` takes the complement.
    /// @dev THEY ARE NOT VENUE FEES, AND THE DISTINCTION IS THE WHOLE POINT. `alpha`/`beta` names
    /// two CLAIMANTS of one protocol-level fee — the vault and the Guarantor (Proposition 9,
    /// `:671`) — not a rate each pool charges. The factory refuses both downstream AMM fees
    /// outright (`SsammFeeUnsupported`, `VpammFeeUnsupported`), measured reasons in its own
    /// docblocks.
    /// @dev The last SEVEN fields are the CORE's to write, not registration parameters the
    /// factory supplies: `registerCurrency` overwrites whatever arrives in them. `tokenId`
    /// names the v4 `PositionManager` ERC-721 the vpAMM position was minted as; `sU`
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
    /// outside it. It is read through the lens's `cU(id)`, and the reasoning is in `_headroom`.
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
    /// @notice The governance gate's refusal: `VifiGovernance` does not admit `caller` at
    /// `selector`, either because the caller holds no role mapped to that door or because the
    /// role it holds carries an execution delay it has not yet waited out.
    /// @notice IT CARRIES THE SELECTOR AS WELL AS THE CALLER, unlike the `NotDeployer` it
    /// replaces. One gate now stands in front of ten doors that used to share one immutable key,
    /// so "you are not authorized" without naming WHICH door cannot distinguish a wrong signer
    /// from a selector the role table never mapped -- the two misconfigurations a fresh
    /// deployment is most likely to have.
    /// @notice A DELAYED ROLE IS REFUSED BY THIS SAME ERROR RATHER THAN A SECOND ONE.
    /// `AccessManager.canCall` reports `immediate = false` both for "you may not" and for "you
    /// may, but only through `schedule` then `execute`", and the core deliberately does not
    /// distinguish them: it holds no queue of its own, so the instruction in both cases is the
    /// same -- go to `VifiGovernance`. The delay itself is readable there via `hasRole`.
    error NotAuthorized(address caller, bytes4 selector);
    /// @notice The Guardian has stopped the whole singleton until `until`.
    /// @notice IT IS NOT I2's PAUSE AND THE TWO SHARE NOTHING BUT A WORD. Canon's s4, at
    /// `MetaVifi:2768`, is a FUNDING-RULE clamp: when the convergence purse is spent, `lambda`
    /// stops crediting new issuance and the state canon calls PAUSE arms itself out of
    /// arithmetic, with no role, no duration and no operator. This one is a role-held emergency
    /// stop with a deadline. A reader who conflates them will look for a Guardian behind an s4
    /// transition and find nobody.
    error ProtocolPaused(uint256 until);

    /// @notice The Guardian has stopped this one VFE until `until`. The singleton and the rest
    /// of the registry are unaffected -- the scope no rented primitive could express, which is
    /// why the flag is local rather than `AccessManager.setTargetClosed` (D71).
    error CurrencyPaused(bytes32 id, uint256 until);

    /// @notice `pause` asked for longer than the configured `pause_max`.
    /// @notice IT REFUSES RATHER THAN CLAMPING. A clamp would tell a Guardian it had stopped the
    /// protocol for the month it asked for while stopping it for three days, and the Guardian
    /// would find out when the protocol restarted by itself in the middle of an incident.
    error PauseDurationExceedsMax(uint256 duration, uint256 max);

    /// @notice `pause` was called with `isGlobal` true AND a currency named.
    /// @notice THE ARGUMENT IS REFUSED RATHER THAN IGNORED because ignoring it fails in the
    /// most expensive direction available to this function: an operator who believed they were
    /// stopping one venue would have stopped every one of them.
    error PauseScopeMismatch(bytes32 id);

    /// @notice The `pauseMax_` constructor argument is zero or past the compiled ceiling.
    /// @notice ZERO IS WHAT A MISSING OR MISSPELLED `pause_max` KEY PARSES TO, and nothing
    /// downstream refuses it: the core would deploy with a Guardian whose only legal call is
    /// `pause(..., 0)` -- a protocol with no emergency stop that reads from the outside as
    /// though it had one.
    error PauseMaxOutOfRange(uint256 pauseMax);

    /// @notice The Allocator's P6 spend would take it past canon's defend cap for this window.
    /// @notice A CURATOR NEVER MEETS THIS ERROR. Canon's gate is "Allocator within the
    /// per-defend-window cap, Curator above it" (`vificore:153-155`), and
    /// `onlyAllocatorWithinCapOrCurator` asks the Curator question first: a caller `isCurator`
    /// admits passes uncapped and is not charged, whether or not it also holds the Allocator role.
    /// Every other admitted caller is the Allocator and is charged, so this error is the
    /// Allocator's alone.
    /// @notice THE CAP IS STATE-RELATIVE, WHICH IS WHY IT COULD NOT BE RENTED. `AccessManager`
    /// answers who may call a selector; it cannot evaluate a quarter of `E_U`, a number that
    /// moves with every issuance and every exit. That read is the whole reason this clamp stayed
    /// in the core when the role store left it.
    error DefendCapExceeded(uint256 requested, uint256 spent, uint256 cap);

    /// @notice The `defendCapBps_` constructor argument is zero or past the compiled ceiling.
    /// @notice ZERO IS REFUSED AND IT IS NOT A DEGENERATE-BUT-HARMLESS SETTING. At zero the cap
    /// is zero, every Allocator defend reverts, and canon's continuous defence stops entirely --
    /// on a deployment that reads as fully wired. It is also exactly what a missing or misspelled
    /// key parses to, so the most likely way to reach it is a typo rather than a decision.
    error DefendCapBpsOutOfRange(uint256 defendCapBps);

    /// @notice The `defendWindow_` constructor argument is below the compiled floor.
    /// @notice IT IS A FLOOR AND NOT A CEILING, which is the opposite of every other window here
    /// and follows from what the number does. A SHORTER window resets the accumulator more often,
    /// so it admits more total spend: shortening LOOSENS the cap. D77 lets config tighten and
    /// never loosen, so the compiled bound is the minimum. Zero is caught by the same clause --
    /// it would reset the accumulator on every call and the cap would never bind at all, which is
    /// exactly what a missing key would produce.
    error DefendWindowTooShort(uint256 defendWindow);

    /// @notice The `governance_` constructor argument carries no code.
    /// @notice IT IS CHECKED BECAUSE NOTHING ELSE EVER WILL BE. `i_governance` is immutable and
    /// every gated door routes through it, so an EOA or a typo'd address here produces a core
    /// whose entire privileged surface reverts forever with no way to repoint it -- `setAuthority`
    /// is deliberately absent (D70). A zero-address check alone would not catch it; the failure
    /// mode that matters is an address that looks plausible and holds no `canCall`.
    error GovernanceHasNoCode(address governance);
    error FeeExceedsFloat(uint256 requested, uint256 float);
    error VaultAlreadySet();
    error NotPoolManager();
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);
    error VpammHookAlreadySet();
    error ZeroVpammHook();
    error ZeroVault();
    error NotVault();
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
    /// @notice The raise's first refusal: canon's stages 1 and 2 are NOT exhausted, so stage 3 --
    /// forced realization of vault POSITION equity (`core-maths.md:429`) -- is shut, and so is the
    /// collateral door behind it. It carries both sides of the boundary, so a caller can see how far
    /// the loss is from reaching the stage.
    /// @notice ITS OPPOSITE NUMBER USED TO BE AN ERROR AND IS NOW A RETURN VALUE (#180).
    /// `markYield` threw `ForcedRealizationRequired` past the Vault claim, which unwound the very
    /// absorption it had just done; it reports the shortfall and escalates into the raise instead,
    /// so the only refusal left on that boundary is this one, from the raise's own door.
    error ForcedRealizationNotRequired(uint256 residual, uint256 vaultClaim);
    /// @notice `realizeForLoss`'s second refusal: the residual is past the whole Vault claim,
    /// but canon's effective gauge `z* + r*` (`core-maths.md:774`) sums to ZERO over the live
    /// registry, so there is no liquid position equity for a pro-rata split to apportion. It is
    /// not the same statement as the skip inside `_forceTermination`, which says one VFE can still
    /// cover its own share; this says the whole of stage 3a is spent, and what is left of `unmet`
    /// belongs to the doors past it -- the collateral door the raise fires itself, then canon's
    /// stages 4 and 5.
    error NoLiquidCapacity(uint256 unmet);
    /// @notice `declareTermination` was called on a currency no Guardian has co-signed. Canon's
    /// governance door is two-party (`vificore:159`), and the co-sign is the half that is missing
    /// rather than the caller.
    /// @notice IT IS A DISTINCT ERROR FROM `NotAuthorized` SO THE TWO HALVES ARE TELLABLE APART. A
    /// Curator meeting this one knows the door is un-armed and that the Guardian has to act; a
    /// caller meeting `NotAuthorized` knows the door is armed and they are the wrong principal.
    error NotCosigned(bytes32 id);
    /// @notice A claim door was pointed at a currency Theorem 2 has not run on. The senior claim
    /// settles at a rate the TOUCH locked, so there is nothing to settle against while the venue is
    /// still quoting: a live currency's exit is `contraction`, at the live price.
    error NotTerminated(bytes32 id);
    /// @notice The dollars a claim asks for are past what is left of this currency's escrow.
    /// @notice IT IS THE SENIOR CLAIM'S OWN BOUND AND NOT A SOLVENCY CHECK. `S_U` after the touch is
    /// what stands behind the circulating fiat, so a claim that outran it would be paying one holder
    /// out of another's backing. Reachable only by rounding or by a state that has already broken
    /// the partition, which is why it names both numbers.
    error ClaimExceedsEscrow(uint256 requested, uint256 available);
    /// @notice A currency was registered with a theta floor outside `[theta_min_floor,
    /// theta_min_ceiling]`. The floor is PER-VFE, because theta is not scale-invariant and growth
    /// dynamics are a property of one currency (`core-maths.md:540`).
    /// @notice IT NAMES THE BOUNDS AS WELL AS THE VALUE, because both are operator settings now and
    /// a caller reading only the rejected number cannot tell which end it missed, nor whether the
    /// bounds themselves are what was misconfigured.
    error ThetaMinOutOfRange(uint256 thetaMin, uint256 floor, uint256 ceiling);
    /// @notice `[termination]`'s theta bounds are not a range: the floor is zero, or the ceiling is
    /// under the floor. Zero is what a missing or misspelled key parses to, and it would admit a
    /// theta floor of zero -- a promise nothing can break, on a door that then never opens.
    error ThetaMinBoundsOutOfRange(uint256 floor, uint256 ceiling);
    /// @notice The configured `grace_window` is outside `[grace_window_floor, grace_window_ceiling]`.
    /// PROVISIONAL, like the theta floor (`overview:534`).
    error GraceWindowOutOfRange(uint256 graceWindow);
    /// @notice `[termination]`'s grace bounds are not a range, for `ThetaMinBoundsOutOfRange`'s
    /// reason and with the same zero-key hazard behind it.
    error GraceWindowBoundsOutOfRange(uint256 floor, uint256 ceiling);
    /// @notice Every OPERATING door onto a terminated VFE, refused by name from the one place
    /// that throws it, the `notTerminated` modifier below. Canon closes the
    /// venue outright -- a VFE past the collateral-driven stage "is no longer a functioning
    /// venue and terminates" (`core-maths.md:429`) -- and Theorem 2 holds what is left "static
    /// awaiting collection" (`:848`), so there is no row left for an issuance, an exit, a hub
    /// move or a depth change to book against.
    /// @notice IT NOW ALSO ANSWERS THE TERMINAL EDGE ITSELF, which is what retired the separate
    /// `AlreadyTerminated`. Termination is one-way -- `_runTermination` is the only writer of
    /// `Currency.terminated` and a second pass would re-snapshot `lockedD` against a `D` the first
    /// pass fixed -- and the doors state that through `notTerminated(id)`, the same modifier the
    /// operating surface carries. The collateral door does not answer at all: it SKIPS a closed
    /// entry, because it runs inside a registry-wide sweep.
    error CurrencyTerminated(bytes32 id);
    /// @notice A mark-reading door was called while the PoolManager's lock was open. The marks
    /// behind the theta door are read off a live pool price, so a swap inside a lock can lift
    /// theta for the length of that transaction and clear a standing breach record a moment
    /// before it unwinds. A cure has to outlive the call that saw it.
    error ReadUnderLock();
    /// @notice `setOtcPremiumLimit` was passed zero. Canon's one hard limit on the parameter: a
    /// zero premium would route on `O_R` alone, handing the market the oracle rate.
    error OtcPremiumNotPositive();
    /// @notice The premium limit does not fit the packed `OtcState` slot.
    error OtcPremiumTooLarge(uint256 premiumLimit);
    /// @notice `setOtcFloors` was passed a retention share above the compiled ceiling.
    error OtcFloorTooHigh(uint256 floor, uint256 max);
    /// @notice The post-operation floor invariant: an OTC fill that would have taken `Z_F` or the
    /// R book below its floor must not route. The pre-check is what normally keeps this from
    /// firing; it is asserted again at the end because canon pins the no-breach as an invariant
    /// rather than a precondition.
    error OtcFloorsViolated(bytes32 ccy);
    /// @notice A fill minted or burned fiat, or moved a different amount of it than the row says.
    error OtcFiatLocationInvariantViolated(bytes32 ccy);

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

    /// @notice v4's `PositionManager`. Every vpAMM position is minted through it and
    /// held by this contract as the ERC-721 it hands back, so this is the periphery the
    /// core's custody now runs through rather than a contract it merely knows about.
    /// @dev INTERNAL, unlike `poolManager` above, and the asymmetry is measured rather than
    /// an oversight: nothing in `src/` or `test/` ever read this through its getter.
    IPositionManager internal immutable positionManager;

    /// @notice `VifiGovernance`, canon's role store, and the authority behind every gated door
    /// on this contract. It replaces the single `deployer` immutable the POC ran on.
    /// @dev IT IS AN IMMUTABLE POINTER AND THERE IS NO `setAuthority` (D70). This contract is
    /// deliberately NOT `AccessManaged`: that base carries a repointing setter, which is an
    /// upgrade-shaped power over a protocol whose every other pointer is write-once. What
    /// rotates here is the HOLDER of a role, inside `VifiGovernance`; what never moves is which
    /// contract answers the question.
    /// @dev IT IS READ CROSS-CONTRACT ON EVERY GATED CALL, WHICH IS AFFORDABLE ONLY BECAUSE OF
    /// WHERE THOSE CALLS SIT. Every door behind this gate is a rare governance operation. The
    /// pause flag deliberately does NOT live here for the same reason inverted -- it is read on
    /// `expansion` and `contraction`, and an external read there was measured at +1,211 gas
    /// (+3.1%) per user operation, which is why `pausedUntil` is local storage (D71).
    address internal immutable i_governance;

    /// @notice The configured ceiling on a single `pause` call's duration, seconds, inside the
    /// compiled `MAX_PAUSE_DURATION`. Canon's G-49 range is `[0, 7d]`; this is the operator's
    /// tightening of the upper end (D77).
    uint256 internal immutable i_pauseMax;

    /// @notice The window canon's Allocator defend cap is measured over, seconds, at or above
    /// the compiled `MIN_DEFEND_WINDOW`.
    uint256 internal immutable i_defendWindow;

    /// @notice The live Allocator defend cap as a share of `E_U`, bps, at or under the compiled
    /// `ALLOCATOR_DEFEND_CAP_BPS`.
    uint256 internal immutable i_defendCapBps;

    /// @notice The range a currency's own `theta_min` must sit inside, WAD, from `[termination]`.
    /// @dev THE FLOOR IS PER-VFE AND SO THE VALUE CANNOT LIVE HERE. Canon's scaling remark is
    /// explicit that theta is not scale-invariant: genesis sits at `theta = 1` by construction, one
    /// reference-scale expansion already takes it to about 0.16, and the floor "must be chosen
    /// against growth dynamics -- small, single-digit-percent scale -- never against the genesis
    /// reading of 1". Growth dynamics are a property of one currency, so one registry-wide immutable
    /// would be the wrong shape however it was tuned.
    /// @dev AND THE BOUNDS THEMSELVES ARE CONFIG, WHICH REVERSES D77's PATTERN HERE DELIBERATELY
    /// (user ruling). A ceiling compiled into the contract sits a long way from the setting it
    /// bounds, and the one this replaced was not doing its stated job: at 0.5 a deployment could set
    /// a promise every currency breaches after a single expansion, which is the standing eviction
    /// notice its own comment said the ceiling prevented. The reasoning now lives beside the numbers
    /// in `config.toml`, and what the contract still enforces is that the two are ordered and that
    /// every currency's floor lands between them.
    uint256 internal immutable i_thetaMinFloor;
    uint256 internal immutable i_thetaMinCeiling;

    /// @notice How long a theta breach may stand before `enforceTermination` opens, seconds, net of
    /// paused time. PROVISIONAL (`overview:534`), and PROTOCOL-LEVEL rather than per-VFE: a cure
    /// period is a fairness policy about how long anyone's broken promise may stand, not a property
    /// of one currency's growth curve.
    uint256 internal immutable i_graceWindow;

    /// @notice The range it must sit inside, seconds, from `[termination]` -- same treatment as the
    /// theta bounds, and for the same reason. A window under a day is not a cure period, and one
    /// past a month leaves a venue quoting a promise it has already failed for a month; both of
    /// those are operator statements, so they sit beside the setting rather than inside the code.
    uint256 internal immutable i_graceWindowFloor;
    uint256 internal immutable i_graceWindowCeiling;

    /// @notice The compiled ceiling the configured `pause_max` must sit inside, canon's G-49.
    /// @dev SEVEN DAYS IS A BOUND ON HOW LONG A COMPROMISED GUARDIAN CAN HOLD THE PROTOCOL SHUT,
    /// which is the whole reason it is compiled rather than configured. The Guardian is the one
    /// role with no execution delay -- it must act instantly to be an emergency stop at all --
    /// so the duration bound is the only thing standing between "emergency stop" and
    /// "indefinite freeze", and an operator must not be able to widen it without a recompile.
    uint256 internal constant MAX_PAUSE_DURATION = 7 days;

    /// @notice The compiled CEILING on canon's Allocator defend cap, bps (`architecture-map.md:244`,
    /// `overview:522`): a quarter of the escrow per window is the most the Allocator may ever
    /// spend on its own authority. `[governance.caps].defend_cap_bps` sets the live value at or
    /// under it (D77) -- the `max_gamma` shape, and for the same reason.
    /// @dev THE CEILING STAYS COMPILED WHILE THE VALUE IS CONFIG, AND THE ASYMMETRY IS THE POINT.
    /// It bounds a RUNTIME actor against a DEPLOY-TIME mistake, and those are two different
    /// parties: the Allocator does not choose this number, the deployer does. With no compiled
    /// ceiling a mistyped `defend_cap_bps` -- 25_000 for 2_500, a fat finger on one key -- would
    /// hand the Allocator 100% of `E_U` per window and then clamp at nothing, which is a power
    /// canon never granted, created by someone who is not its holder and discovered by nobody
    /// until it was used. G-48 ratified the cap table as policy, so the ceiling is not the
    /// operator's to move; the tightening inside it is.
    /// @dev AN EARLIER REVISION OF THIS FILE ARGUED THE OPPOSITE AND WAS WRONG. It said an
    /// operator wanting a smaller budget should lengthen the window instead. That does shrink the
    /// spend RATE, but it also changes the tempo -- how often the Allocator may act at all -- so
    /// it cannot express "same cadence, smaller ticket". The two knobs are not substitutes.
    /// @dev IT IS THE ALLOCATOR'S CAP AND NOT ALL GOVERNANCE DEFEND SPEND, which is a live
    /// disagreement inside canon rather than a settled reading. `architecture-map.md:244` and
    /// `overview:522` make 25% bind every governance defend; `vificore:644`/`:1840` make it the
    /// Allocator's budget alone. The later ruling (#98 batch, 2026-08-24) is Allocator-only and
    /// is what is built. 0xumarkhatab's A2 objection on docs#111 (2026-09-01) argues that this
    /// breaks D-J and "needs to be decided rather than assumed" -- it is a review comment and not
    /// a ruling, so it is flagged here rather than implemented, and it remains open.
    uint256 internal constant ALLOCATOR_DEFEND_CAP_BPS = 2_500;

    /// @notice The compiled FLOOR under the configured defend window. See `DefendWindowTooShort`
    /// for why this bound is a floor where every other window's is a ceiling.
    /// @dev ONE DAY IS CANON'S OWN VALUE, which makes the floor exactly D77's rule rather than a
    /// number chosen to look round: config may set the window at canon's length or longer (which
    /// tightens the cap) and never shorter (which would loosen it).
    uint256 internal constant MIN_DEFEND_WINDOW = 1 days;

    /// @notice The PoolManager's transient lock flag, taken from v4's own `Lock` library: v4
    /// exposes no view for it. Pinned with the dependency, and read through `exttload`, which the
    /// PoolManager carries on its public ABI.
    bytes32 internal constant V4_LOCK_SLOT = 0xc090fc4683624cfc3884e9d8de5eca132f2d0ec062aff75d43c0465d5ceeab23;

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
    /// judgment: a Curator parameter inside deploy-time bounds (Definition 6). The governance
    /// layer gates doors but adds no parameter setter, so the parameter is still frozen at
    /// construction; a Curator-gated setter for it is not built.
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

    /// @notice Canon's manager purse `T_U` (Definition 14, `core-maths.md:729`), USDC 6 dp: what
    /// the four vifiUSDC fee rows have accrued and governance has not yet spent.
    /// @dev IT IS THE ROMAN BUCKET, NOT THE GREEK CLAIMANT. Canon's layer discipline is "greek
    /// names claimants, roman names buckets", with `psi_U = T_U` the way `pi_U = Sum B_U`. `psi_U`
    /// is the name of the CLAIM over this bucket and appears in the partition
    /// `nu_U + pi_U + phi_U + psi_U = M_U`; it is never a slot, which is why this is `tU`.
    /// @dev IT IS SINGLETON-LEVEL AND NOT PER-VFE. The fees are charged on the vault's whole NAV
    /// and its whole flow, not on any one currency's book, so there is no VFE to key it by. It
    /// also lives on THIS contract rather than on `vifiUSDC`: the share ledger custodies nothing,
    /// and its only contact with the purse is the `accrueManagerFee` crossing.
    /// @dev IT ENTERS THE SOLVENCY AGGREGATE AND THAT IS THE PART THAT REACHES OTHER CODE. With
    /// the purse live canon's bound is `M_U = A_U + T_U + Sum_i E_U(i)`, which collapses to
    /// Proposition 9's three-term form only while this is zero. `WaterfallLib` therefore adds it
    /// to `booked` at both sites: leaving it out would under-count what the protocol owes the
    /// moment a fee is switched on, and the signed mark would call an impairment slack that is
    /// not.
    /// @dev NOTHING ABSORBS AGAINST IT. Canon's impairment order is Vault -> Beta -> Fiat
    /// (`:429`) and names no purse stage, so an accrued fee is senior to the Vault claim it was
    /// charged to. The consequence is real and worth stating: while the purse holds a balance,
    /// a loss falls on the remaining holders rather than being shared with it.
    uint256 public tU;

    /// @notice Canon's `A^res_U`, USDC 6 dp: the slice of the float already committed to
    /// fulfilled-but-uncollected redemptions, and therefore spoken for.
    /// @dev IT RESERVES WITHOUT RELOCATING, which is the whole reason it is a scalar here rather
    /// than an escrow somewhere. Canon's Definition 14 partition is closed and a core-side escrow
    /// of funded-but-unclaimed cash would be a new asset location with no claimant -- the shares
    /// owed it burned at fulfilment. So the dollars stay fungible in `A_U`, where later deposits
    /// keep replenishing them, and this number is a CONSTRAINT ON WHO MAY MOVE THEM rather than a
    /// bucket they were moved into.
    /// @dev THE BOUND IS ASYMMETRIC AND THAT ASYMMETRY IS THE MECHANISM. Every NON-VAULT consumer
    /// bounds on `A_U - A^res_U`: the airlock's float leg, a genesis provision, booked friction.
    /// `drawFloat` alone bounds on the whole of `A_U` and decrements both, because it is the
    /// collection this reservation exists to guarantee. Implementing one uniform bound would
    /// compile, pass most tests, and silently defeat the reservation -- the airlock is where that
    /// would hide, since it is the passage whose own gate is a net-inflow DIRECTION condition
    /// that knows nothing about the queue.
    /// @dev IT IS WHAT MAKES `claimableRedeemRequest` EXECUTABLE. Without it, a redeemer whose
    /// claim `vifiUSDC` has already published can find `drawFloat` reverting because an allocator
    /// moved the float first. Canon's delay rule licenses paying late; it does not license
    /// publishing a claim the protocol cannot honour.
    uint256 public aResU;

    /// @notice `navL() / 100`: canon's hardcoded buffer-floor minimum of 1% of vault NAV (OQ-4).
    /// @dev A DIVISOR RATHER THAN BASIS POINTS because it is a compiled constant and not a
    /// parameter. Canon fixes this number; the Curator's settable floor sits above it.
    uint256 internal constant BUFFER_FLOOR_DIVISOR = 100;

    /// @notice `VpammHook`, the one hook this core will believe about vpAMM movement. Zero
    /// until setVpammHook binds it, and `marksClean` answers false for every currency while it
    /// is -- an unbound core has no door, which is the honest reading and not a failure.
    address public vpammHook;

    /// @notice Per currency, the block a USER-ROUTED leg last moved its vpAMM. Zero if never.
    /// @dev IT EXISTS BECAUSE THE DOOR DOES NOT STOP EVERYTHING, and assuming it did was a
    /// mistake. `VpammHook` refuses a raw outsider swap, but `ViFiRouter.usdcToFiat` and
    /// `fiatToUsdc` are permissionless and reach `expansion` and `contraction`, which swap the
    /// vpAMM as this contract -- so the hook, which sees `sender == i_core` either way, cannot
    /// tell a user's move from the protocol's. This contract can, because it knows which
    /// entrypoint ran. Ruled 2026-09-22: a clean mark is behind the door AND unmoved by a
    /// user-routed leg this block.
    /// @dev WHAT RECORDS AND WHAT DOES NOT IS ONE LINE: MOVEMENT WHOSE SIZE AND TIMING A USER
    /// CHOOSES. That is `expansion` and `contraction`, and nothing else. `removeDepth` is
    /// Allocator-gated. `realizeForLoss`, `terminate` and `markYield` are callable by anyone,
    /// but the protocol sets whether and how far they move anything, and what they move a mark
    /// TO is the honest corrected value -- Definition 12 requires a price struck after exactly
    /// those corrections, so a gate that tripped on them would defeat the correction it sits
    /// beside. `convertExcessHeadroom` touches no pool.
    /// @dev A BLOCK NUMBER, NOT A TRANSIENT FLAG. Canon's gate is per block, and a transient
    /// flag would clear between the transactions of a bundle that expands in one and deposits
    /// in the next.
    mapping(bytes32 => uint256) internal userMovedAt;

    /// @notice `vifiUSDC`, the only address allowed to call putFloat/drawFloat and
    /// accrueManagerFee. Zero until setVault binds it.
    /// @dev IT IS THE ACCESS INVARIANT AS A SINGLE SLOT. Canon requires that the share ledger
    /// reach `A_U` and nothing else (`core-maths.md` section 5.4); one write-once address on the
    /// three value-moving crossings is what makes that enforceable rather than a convention. The
    /// slot is deliberately NOT rotatable: the float custodies real USDC, so nothing may
    /// re-point it once bound.
    address internal vault;

    /// @notice The registry: one MetaVifi custodies many
    /// currencies. Empty until ViFiFactory.registerCurrency writes one.
    mapping(bytes32 => Currency) internal currencies;

    /// @notice Every registered currency id, in registration order. What navL() enumerates.
    bytes32[] public currencyIds;

    /// @notice ViFiFactory, the only address allowed to call registerCurrency.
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

    /// @notice The Guardian's singleton stop: the protocol is live again at this timestamp.
    /// Zero, or any past timestamp, means live.
    /// @dev IT IS A DEADLINE AND NOT A FLAG, which is what removes the keeper. Expiry is
    /// computed at READ time, so a Guardian that goes dark after pausing cannot leave the
    /// protocol stopped: the deadline passes and every gate opens by itself. A boolean would
    /// have needed someone to come back and clear it, and "someone" is the role most likely to
    /// be unavailable during the incident that set it.
    /// @dev IT IS LOCAL STORAGE AND IT IS THE ONE THING M11 DID NOT RENT (D71). `AccessManager`
    /// can express a stop -- `setTargetClosed` -- but only per CONTRACT, so it cannot say "this
    /// VFE and no other", and it never expires. Renting it would also put an external call on
    /// `expansion` and `contraction`, measured at +1,211 gas and +3.1% per user operation. The
    /// role checks sit on rare governance calls and can afford a cross-contract read; this
    /// sits on every issuance and every exit and cannot.
    /// @dev APPENDED AFTER EVERY EXISTING DECLARATION, per AGENTS.md section 2: storage here is
    /// append-only, so a new variable goes at the end rather than beside the immutables it
    /// reads with.
    uint256 public pausedUntil;

    /// @notice The Guardian's per-VFE stop: this currency is live again at this timestamp.
    /// @notice THESE FOUR ARE MAPPINGS AND NOT `Currency` FIELDS, AND THAT IS A MEASUREMENT
    /// RATHER THAN A PREFERENCE. `expansion` delegates its swap leg SYNCHRONOUSLY to the bound
    /// router (`IRouterSwap.swapRForF`), and `ViFiRouter` opens that call with
    /// `MetaVifi.Currency memory c = currency(id)` -- a full struct copy, reached from INSIDE
    /// `expansion`'s own execution rather than by its caller. `contraction` does the same through
    /// `swapFForRExactOut`. So every field appended to `Currency` is paid for by a cold SLOAD
    /// plus its ABI encode and decode on EVERY issuance and EVERY exit, whether or not the swap
    /// path reads it.
    /// @notice MEASURED, AND IT IS NOT SMALL. Carrying these four as struct fields cost 6,744 gas
    /// on `expansion` and 6,678 on `contraction` -- about 2,200 per field, bisected one commit at
    /// a time against a ~271,000 baseline. As mappings that cost is zero, because no swap path
    /// reads any of them: the pause is read by `whenNotPaused`, the co-sign by `terminate`, and
    /// the two defend ledgers by `deployHubToHeadroom`.
    /// @notice SO THE RULE FOR ANYONE ADDING PER-VFE STATE: if a swap path does not read it, it
    /// does not belong in `Currency`. That struct is not a namespace for everything keyed by
    /// currency -- it is a payload the router copies twice per user operation.
    mapping(bytes32 => uint256) public pausedUntilOf;

    /// @notice The Guardian's co-sign for the governance termination door, as a timestamp. Zero
    /// means none recorded. It never expires (D76) and nothing clears it -- see `cosignTermination`.
    mapping(bytes32 => uint256) public cosignedAtOf;

    /// @notice P6 spent by the Allocator inside the current defend window, USDC 6 dp.
    mapping(bytes32 => uint256) public defendSpentOf;

    /// @notice When that window opened. The accumulator resets on the first spend past it.
    /// @dev Internal: the accumulator keeps it and no external reader does, so the auto-getter's
    /// dispatch and decoder are bytes nothing spends.
    mapping(bytes32 => uint256) internal defendWindowStartOf;

    /// @notice One currency's OTC routing state: the Allocator's premium limit and the Curator's
    /// two parked-book floors (canon `otc.md` section 5).
    /// @dev A mapping and not `Currency` fields, by the rule the block above states: no swap path
    /// reads it. The three fields pack into one slot.
    mapping(bytes32 => IMetaVifi.OtcState) internal otcOf;

    /// @notice Canon's rent accumulator `a_B` for one currency (`core-maths.md:545`): beta-share
    /// fees per unit of `S_G`, scaled by 1e18. The per-holder halves of that formula -- the debt
    /// `d_i` and the shares `g_i` -- live in `SSAMMHook`, which is where a share balance changes.
    /// @dev IT IS A MAPPING AND NOT A `Currency` FIELD (D82), like every other per-VFE addition.
    /// @dev WHY THE INDEX IS HERE AND THE DEBTS ARE NOT. Each write lands where that contract is
    /// already writing: this one moves on the fee path, which is the core's, and `d_i` moves when a
    /// share balance moves, which is the hook's. Putting the debts here instead would mean the hook
    /// calling the core on every mint and burn, the writes landing in this contract's storage, and
    /// this contract carrying a hook-to-id reverse mapping it does not have.
    mapping(bytes32 => uint256) internal rentPerShare;

    /// @notice This VFE's own theta floor, WAD, taken from its currency file at registration.
    /// @dev IT IS A MAPPING AND NOT A `Currency` FIELD (D82). `MetaVifi.currency(id)` returns the
    /// struct by value and `ViFiRouter` copies it on both swap legs, so a field costs every swap
    /// about 2,200 gas whether or not the swap reads it -- and no swap path reads theta. The rule
    /// that follows is the one D82 states: if a swap path does not read it, it does not belong in
    /// that struct.
    /// @dev ZERO IS NOT REACHABLE FOR A REGISTERED CURRENCY. `registerCurrency` refuses a floor
    /// outside `[i_thetaMinFloor, i_thetaMinCeiling]`, and the floor is positive, so a zero here
    /// means an id nothing was ever registered at -- which `_currency` answers first.
    mapping(bytes32 => uint256) public thetaMinOf;

    /// @notice When this VFE's theta was first MEASURED below the floor, as a timestamp. Zero means
    /// no breach is on record. Written and cleared by `enforceTermination`, which measures on its
    /// way in, and never by a read.
    mapping(bytes32 => uint256) public thetaBreachedAtOf;

    /// @notice Paused seconds already settled against the current theta breach, which the grace
    /// window is measured net of.
    /// @dev WHAT IT IS FOR. A theta breach starts a fixed cure window -- `i_graceWindow`, 7 days as
    /// configured -- in which the Issuer may fix the breach before `enforceTermination` opens. A
    /// Guardian pause suspends the currency, so for its duration nobody may act on it at all.
    /// Without this counter a three-day pause inside an open breach would burn three of the
    /// Issuer's seven days: they would be charged for time in which fixing was not permitted.
    /// @dev WHAT IT DOES. It accumulates those paused seconds and the grace test subtracts them,
    /// so the comparison is `block.timestamp - breachedAt - pausedForOf[id] < i_graceWindow`
    /// rather than the elapsed time alone. A seven-day window with three days of pause inside it
    /// still leaves the Issuer seven usable days. It is zeroed both when a breach clears and when
    /// a new one opens, because it is scoped to one breach and not to the currency's lifetime.
    /// @dev WHY IT EXISTS RATHER THAN THE CLOCK SIMPLY STOPPING. Canon's rule is that a pause
    /// "delays but never consumes the cure period", and a settled counter states that directly:
    /// the breach timestamp stays the honest record of when the promise broke, and the paused
    /// time is subtracted at the comparison instead of being written back into it. Only finished
    /// windows land here; one still open is held in `pauseStartedAtOf` until it settles.
    /// @dev INTERNAL, UNLIKE THE BREACH ITSELF, and the asymmetry is what each number is for. The
    /// checkpoint is the protocol's public statement that a promise is broken and when; these two
    /// are the bookkeeping behind one comparison, and a getter apiece is EIP-170 headroom spent on
    /// state a caller cannot act on. What they decide is observable where it matters -- the door
    /// opens or answers `GraceWindowOpen`.
    mapping(bytes32 => uint256) internal pausedForOf;

    /// @notice The start of a per-VFE pause window not yet settled into `pausedForOf`. Zero when
    /// there is nothing outstanding to settle.
    /// @dev WHAT IT IS FOR. `pausedForOf` can only be credited once a pause window has an end, so
    /// something has to hold the start while the pause is still running. This is that slot, and
    /// the pair is a stopwatch: this one is the running hand, `pausedForOf` the accumulated total.
    /// @dev WHAT IT DOES. It is written when a pause begins and read when one ends, at which point
    /// the elapsed seconds move into `pausedForOf` and this returns to zero. Zero therefore means
    /// "not currently paused" rather than "never paused", which is why the grace test reads the
    /// total and not this.
    mapping(bytes32 => uint256) internal pauseStartedAtOf;

    modifier onlyVault() {
        if (msg.sender != vault) revert NotVault();
        _;
    }

    /// @notice Gates registerCurrency to the bound ViFiFactory, the same way
    /// onlyVault gates the float pair to the bound vault.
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
    /// @dev The governance gate, as a modifier rather than ten hand-written copies of the
    /// `canCall` round trip. It is the most-used gate in this file.
    /// @dev THE WHOLE GATE IS ONE QUESTION AND THE ANSWER LIVES ELSEWHERE, which is what
    /// replacing `deployer` bought. This contract stores no role, no delay and no queue: it asks
    /// `VifiGovernance` whether this caller may run this selector right now, and does what it is
    /// told. Adding a role, retuning a timelock or vetoing a scheduled call are all operations on
    /// the other contract, none of which touch a byte of this one.
    /// @dev `msg.sig` IS THE DOOR'S OWN IDENTITY AND IS WHY ONE MODIFIER SERVES ALL TEN. A
    /// modifier reads the selector of the function it is hanging on, so the gate does not need a
    /// per-door argument and cannot be given the wrong one -- a hand-passed selector would be a
    /// silent authority bug the first time a door was copied.
    /// @dev IT REQUIRES `immediate` AND DOES NO `consumeScheduledOp` HANDSHAKE (D70). Verified in
    /// `AccessManager.sol:147-150`: when the caller is the manager itself, mid-`execute`,
    /// `canCall` returns `immediate = true` after checking the execution identifier it set. So
    /// one `require(immediate)` honours BOTH the instant path and canon's scheduled admission
    /// delay, and the scheduled path needs nothing here at all. The alternative -- inheriting
    /// `AccessManaged` -- was rejected because it carries `setAuthority`.
    /// @dev The body is delegated out of the modifier for the reason `_notTerminated` states
    /// below and measures: AGENTS.md section 6 prescribes it "to shrink bytecode", and an
    /// inlined modifier body is emitted once per door it hangs on. Ten doors is more than the
    /// eight that bought 160 bytes there.
    /// @dev ON THE DOORS THAT ALSO TAKE `notTerminated`, THIS MODIFIER COMES AFTER IT, and
    /// the order is load-bearing rather than stylistic: modifiers run left to right, and the
    /// ten sites this replaces all wrote the deployer check as the first statement of the
    /// BODY -- which runs after every modifier. Listing `onlyGovernance` first would make a
    /// terminated currency report `NotAuthorized` to an unappointed caller where it reports
    /// `CurrencyTerminated` today.
    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    /// @dev The gate's body, delegated out of the modifier -- see the modifier's docblock, and
    /// `_notTerminated` below for the measurement the delegation rests on.
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotAuthorized(msg.sender, msg.sig);
    }

    /// @notice Canon's defend gate, `onlyAllocatorWithinCapOrCurator` (`vificore:153-155`): "Gates
    /// the HubToHeadroom passage of reallocate: Allocator within the per-defend-window cap,
    /// Curator above it." It hangs on `deployHubToHeadroom` alone.
    /// @dev IT IS A GATE OF ITS OWN BECAUSE TWO ROLES PASS ON DIFFERENT TERMS, which no row in
    /// `VifiGovernance`'s table can express: `AccessManager` maps one selector to one role id, and
    /// the Allocator's term is a cap on a number that moves with every issuance and exit.
    /// @dev THE CURATOR IS ASKED FIRST, AND PASSES UNCAPPED WITHOUT TOUCHING THE ACCUMULATOR.
    /// Canon `vificore:644`: "A Curator escalation above the cap does not consume this budget; the
    /// accumulator counts Allocator spend only". A principal the Owner has appointed to BOTH roles
    /// therefore takes this branch too, and is never charged on a direct call.
    /// @dev EVERY OTHER CALLER MUST PASS THE ALLOCATOR'S ROLE GATE, AND IS CHARGED. The selector
    /// stays mapped to `ALLOCATOR_ROLE`, so `_onlyGovernance` answers here exactly as on the other
    /// five Allocator doors -- the same `canCall` and the same `NotAuthorized` for anyone it does not
    /// admit -- and a caller it admits pays `_chargeAllocatorDefendBudget`, which refuses past the cap.
    /// @dev THE ESCALATION IS NEVER TIMELOCKED, AND THAT IS CANON'S. `isCurator` is membership, not
    /// `canCall`, so it ignores execution delay: a Curator whose admissions wait a delay still
    /// escalates here at once. Canon's timelocked set is "registration, admission, cap step"
    /// (`vificore:1754`), and a defend is not in it.
    /// @dev A SCHEDULED CALL ALWAYS TAKES THE ALLOCATOR BRANCH. Through `AccessManager.execute`,
    /// `msg.sender` here is `VifiGovernance`, which is not a Curator, and `canCall` admits it because
    /// it is mid-`execute`. So a delayed Allocator's defend is capped and charged exactly like a
    /// direct one. A Curator cannot put this selector in the schedule at all: it holds no
    /// `ALLOCATOR_ROLE`, so `schedule` refuses it.
    /// @dev IT RUNS AFTER `notTerminated` AND `whenNotPaused`, for `onlyGovernance`'s reason: a
    /// closed or stopped venue answers about its state before the caller's role, and a pause blocks
    /// both branches.
    modifier onlyAllocatorWithinCapOrCurator(bytes32 id, uint256 amount) {
        _onlyAllocatorWithinCapOrCurator(id, amount);
        _;
    }

    /// @dev The gate's body, delegated out of the modifier in AGENTS.md section 6's shape. Not
    /// `view`: the Allocator branch debits the accumulator, the gate's own effect, before the door's.
    /// @dev THE ALLOCATOR BRANCH RESOLVES THE ENTRY WITH `_currency`, WHICH KEEPS `UnknownCurrency`
    /// EXACT. The budget reads `E_U` off the entry, so an unregistered id handed to it raw would
    /// read a zero cap and refuse with `DefendCapExceeded` -- true, and about the wrong question.
    function _onlyAllocatorWithinCapOrCurator(bytes32 id, uint256 amount) internal {
        if (IVifiGovernance(i_governance).isCurator(msg.sender)) return;
        _onlyGovernance();
        _chargeAllocatorDefendBudget(id, _currency(id), amount);
    }

    /// @notice Canon's `onlyCuratorWithGuardianCosign` (`vificore:159`, `:1552`), the two-party gate
    /// on the governance door: a Guardian co-sign already on record, spent by the Curator.
    /// @dev THE CO-SIGN IS CHECKED FIRST AND IT IS ONE SLOAD, so a caller holding no role at all is
    /// refused without the cross-contract read. It also makes the refusals distinguishable: an
    /// un-armed door answers `NotCosigned`, a wrong caller answers `NotAuthorized` with the door's
    /// own selector, which is the error every other gate on this contract uses.
    /// @dev `isCurator` RATHER THAN `canCall`, deliberately, and for the defend gate's reason:
    /// canon does not put termination in its timelocked set -- "registration, admission, cap step"
    /// (`vificore:1754`) -- so reading `canCall` would make this door schedulable behind the
    /// Curator's execution delay and unreachable without one. Membership ignores that delay.
    /// @dev THE CO-SIGN IS NOT CONSUMED HERE, and cannot be: nothing clears `cosignedAtOf`. See
    /// `cosignTermination` for the caveat that follows -- a co-sign is standing consent until the
    /// currency terminates, which this door is what finally spends.
    modifier onlyCuratorWithGuardianCosign(bytes32 id) {
        _onlyCuratorWithGuardianCosign(id);
        _;
    }

    /// @dev The gate's body, delegated out of the modifier in AGENTS.md section 6's shape.
    function _onlyCuratorWithGuardianCosign(bytes32 id) internal view {
        if (cosignedAtOf[id] == 0) revert NotCosigned(id);
        if (!IVifiGovernance(i_governance).isCurator(msg.sender)) revert NotAuthorized(msg.sender, msg.sig);
    }

    /// @notice IT GATES THE DOORS AND NOT THE ROWS. `_mint`, `_mintLegs`, `_deployToHeadroom` and
    /// `CoreLib.burn` carry no check of their own -- `terminate` composes two of them internally and
    /// must not be refused by its own rule -- so a NEW external caller of any internal row has to
    /// take this modifier with it.
    modifier notTerminated(bytes32 id) {
        _notTerminated(id);
        _;
    }

    /// @notice The inverse gate, on the doors that exist only AFTER Theorem 2 has run: the claims.
    /// @notice IT IS NOT `notTerminated` SPELLED BACKWARDS, AND THE ASYMMETRY IS CANON'S. A live
    /// currency refuses a claim because the thing a claim settles against -- `lockedD`, written once
    /// by the touch -- does not exist yet; a live holder's exit is `contraction`, at the live price
    /// and through the pool. So this gate is not "the venue is closed, refuse", it is "the venue is
    /// closed, and that is the precondition".
    /// @notice IT CARRIES NO PAUSE GATE, deliberately. Canon holds the rent and fiat claims "static
    /// awaiting collection" (`core-maths.md:848`) with no deadline and no re-pricing, and the
    /// Guardian's stop is a stop on the protocol's own DISCRETIONARY movement of custodied dollars
    /// -- not a power to withhold a settled claim from the holder it already belongs to.
    /// @dev THE BODY IS INLINE, UNLIKE ITS NEIGHBOURS, AND THE RULE IS THE SAME ONE. AGENTS.md
    /// section 6 delegates a modifier's body so it is emitted once rather than per door; this hangs
    /// on ONE door, so delegating it would add a function and save nothing. `_currency` first, so an
    /// unknown id answers `UnknownCurrency` rather than being reported as a live currency it is not.
    modifier whenTerminated(bytes32 id) {
        if (!_currency(id).terminated) revert NotTerminated(id);
        _;
    }

    /// @notice Refuses every DISCRETIONARY door onto a VFE the Guardian has stopped, at either
    /// scope: the singleton deadline and this entry's own. Applied to issuance and exit, to the
    /// whole Allocator surface, and to admission.
    /// @notice IT IS A SUBJECT GATE, LIKE `notTerminated`, AND SITS BESIDE IT. Both test the
    /// thing the call names rather than who called; both therefore run before the role gate
    /// (`onlyGovernance`, or `onlyAllocatorWithinCapOrCurator` on the defend door) on the doors
    /// that carry all three, so a stopped venue answers about its state rather than about the
    /// caller's role. Nothing is leaked by that ordering -- `isPaused` is a public view, so an
    /// unappointed caller learns nothing it could not already read.
    /// @notice TERMINATION OUTRANKS IT, and the order says why: closure is permanent and a
    /// pause is not, so a caller at a closed venue must hear `CurrencyTerminated` rather than
    /// be told to come back in three days.
    /// @notice WHAT IT DOES NOT GATE IS THE LOAD-BEARING PART. `markYield`, `realizeForLoss`,
    /// `convertExcessHeadroom` and `terminate` all stay callable while paused, because a stop
    /// that also froze them would pause the WIND-DOWN rather than the venue: the mark is the
    /// protocol's view of its own impairment, stage 3a raises what the stages past it are owed,
    /// P5 is an `E_U`-neutral keeper cap, and canon calls the collateral door "mandatory and
    /// unvetoable" (`core-maths.md:429`). A Guardian must not be able to stop a wind-down by
    /// stopping the venue it is winding down.
    /// @notice USER TOKEN TRANSFERS ARE UNTOUCHED. A pause stops the PROTOCOL's discretionary
    /// movement of custodied dollars; canon never gave the Guardian power over a holder's own
    /// FT or RT balance, and `SplitLeg` carries no gate for it to reach through.
    modifier whenNotPaused(bytes32 id) {
        _whenNotPaused(id);
        _;
    }

    /// @notice The singleton-scope-only twin, for the doors that name no currency: the float
    /// pair, `deployIdle`, and admission.
    /// @dev IT IS A SECOND MODIFIER RATHER THAN `whenNotPaused(bytes32(0))`, and the reason is
    /// one cold SLOAD. The paired form reads `currencies[id].pausedUntil`, which at the zero id
    /// is a slot that is always empty and always cold -- 2,100 gas to learn nothing, on every
    /// `putFloat`, `drawFloat` and `deployIdle`. Splitting the gate buys that back at the cost
    /// of a few bytes, which is the trade this contract has margin for and gas budget against.
    /// @dev Refuses a door whose reads are priced off a live pool while the PoolManager's lock is
    /// open. It hangs on the theta door alone today; the other mark readers are #178's ruling.
    modifier notMidLock() {
        _notMidLock();
        _;
    }

    function _notMidLock() internal view {
        if (poolManager.exttload(V4_LOCK_SLOT) != bytes32(0)) revert ReadUnderLock();
    }

    modifier whenNotPausedGlobally() {
        _whenNotPausedGlobally();
        _;
    }

    /// @dev Both deadlines, singleton first. Delegated out of the modifier for `_notTerminated`'s
    /// measured reason -- this one hangs on nine doors.
    function _whenNotPaused(bytes32 id) internal view {
        _whenNotPausedGlobally();
        uint256 until = pausedUntilOf[id];
        if (block.timestamp < until) revert CurrencyPaused(id, until);
    }

    /// @dev EXCLUSIVE AT THE DEADLINE: `pausedUntil` is the first instant the protocol is live,
    /// not the last instant it is stopped. That is what makes `pause(..., 0)` an early release
    /// rather than a one-block pause -- it writes `block.timestamp`, which this reads as live.
    function _whenNotPausedGlobally() internal view {
        uint256 until = pausedUntil;
        if (block.timestamp < until) revert ProtocolPaused(until);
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

    constructor(
        address usdc_,
        address poolManager_,
        address positionManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        uint256 thetaMinFloor_,
        uint256 thetaMinCeiling_,
        uint256 graceWindow_,
        uint256 graceWindowFloor_,
        uint256 graceWindowCeiling_
    ) {
        if (rrMax_ < 1e18) revert RrMaxBelowPar(rrMax_);
        if (governance_.code.length == 0) revert GovernanceHasNoCode(governance_);
        if (pauseMax_ == 0 || pauseMax_ > MAX_PAUSE_DURATION) revert PauseMaxOutOfRange(pauseMax_);
        if (defendWindow_ < MIN_DEFEND_WINDOW) revert DefendWindowTooShort(defendWindow_);
        if (defendCapBps_ == 0 || defendCapBps_ > ALLOCATOR_DEFEND_CAP_BPS) {
            revert DefendCapBpsOutOfRange(defendCapBps_);
        }
        // The bounds are config now, so what is checked here is that they are a RANGE -- ordered,
        // and positive at the floor. A zero floor is what a missing or misspelled key parses to, and
        // it would admit a theta floor of zero: a promise nothing can break, on a door that then
        // never opens.
        if (thetaMinFloor_ == 0 || thetaMinCeiling_ < thetaMinFloor_) {
            revert ThetaMinBoundsOutOfRange(thetaMinFloor_, thetaMinCeiling_);
        }
        if (graceWindowFloor_ == 0 || graceWindowCeiling_ < graceWindowFloor_) {
            revert GraceWindowBoundsOutOfRange(graceWindowFloor_, graceWindowCeiling_);
        }
        if (graceWindow_ < graceWindowFloor_ || graceWindow_ > graceWindowCeiling_) {
            revert GraceWindowOutOfRange(graceWindow_);
        }
        usdc = IERC20(usdc_);
        poolManager = IPoolManager(poolManager_);
        positionManager = IPositionManager(positionManager_);
        i_governance = governance_;
        i_pauseMax = pauseMax_;
        i_defendWindow = defendWindow_;
        i_defendCapBps = defendCapBps_;
        i_thetaMinFloor = thetaMinFloor_;
        i_thetaMinCeiling = thetaMinCeiling_;
        i_graceWindow = graceWindow_;
        i_graceWindowFloor = graceWindowFloor_;
        i_graceWindowCeiling = graceWindowCeiling_;
        rrMax = rrMax_;
    }

    /// @dev Settles the per-VFE pause window that has finished into `pausedForOf`, so the grace
    /// window can be measured net of it. Called where a window ENDS or is replaced -- never on a
    /// read -- so each window is counted exactly once and `pauseStartedAtOf` is the outstanding one.
    /// @dev IT CLIPS TO `pausedUntilOf` RATHER THAN TO NOW, because a pause tolls the cure period
    /// for as long as it ran and not for the time since: settling after the deadline must not credit
    /// the issuer with hours nobody was stopped.
    function _settlePause(bytes32 id) internal {
        uint256 startedAt = pauseStartedAtOf[id];
        if (startedAt == 0) return;

        uint256 until = pausedUntilOf[id];
        uint256 end = block.timestamp < until ? block.timestamp : until;
        if (end > startedAt) pausedForOf[id] += end - startedAt;
        pauseStartedAtOf[id] = 0;
    }

    /// @notice Canon's emergency stop, the Guardian's alone: writes a deadline at one of two
    /// scopes, after which the protocol is live again with nobody having to lift it.
    /// @dev ONE FUNCTION, BOTH DIRECTIONS, AND NO `unpause`. Canon's range is `[0, 7d]`, and
    /// the zero end IS early release: `pause(..., 0)` writes `block.timestamp`, which every
    /// reader treats as live because the comparison is strict. Adding an `unpause` would be a
    /// surface canon never printed, doing what the stated range already does.
    /// @dev THE DURATION IS REFUSED PAST THE CAP RATHER THAN CLAMPED -- see
    /// `PauseDurationExceedsMax`.
    /// @dev AN UNREGISTERED ID IS REFUSED, and that guard is not decoration: without it the
    /// write would land in a zero entry that `navL()` never walks, so the Guardian would be
    /// told it had stopped a venue and nothing would have stopped.
    /// @dev IT IS GUARDIAN-GATED THROUGH THE SAME `onlyGovernance` AS EVERY OTHER DOOR, mapped
    /// to `GUARDIAN_ROLE` in `VifiGovernance.bindMetaVifi`. Canon gives the Guardian no
    /// execution delay, which is the point: a stop that had to be scheduled would arrive after
    /// the emergency.
    /// @param isGlobal True to stop the whole singleton, false to stop one VFE.
    /// @param ccy      The VFE to stop. MUST be zero when `isGlobal` -- see `PauseScopeMismatch`.
    /// @param duration Seconds from now, in `[0, pause_max]`. Zero releases immediately.
    function pause(bool isGlobal, bytes32 ccy, uint256 duration) external onlyGovernance {
        if (duration > i_pauseMax) revert PauseDurationExceedsMax(duration, i_pauseMax);

        uint256 until = block.timestamp + duration;
        if (isGlobal) {
            if (ccy != bytes32(0)) revert PauseScopeMismatch(ccy);
            pausedUntil = until;
        } else {
            // `_currency` for the existence check alone -- the write lands in the mapping beside
            // the registry rather than in the entry, for the reason `pausedUntilOf` states.
            _currency(ccy);
            // THE PREVIOUS WINDOW IS SETTLED BEFORE THIS ONE REPLACES IT, so a Guardian that
            // re-pauses, extends or releases early tolls exactly the time it actually stopped. The
            // new window then starts here, and `duration == 0` -- canon's early release -- starts
            // nothing, because `until` is now and there is no time left in it to toll.
            _settlePause(ccy);
            pausedUntilOf[ccy] = until;
            pauseStartedAtOf[ccy] = duration == 0 ? 0 : block.timestamp;
        }

        emit IMetaVifi.PauseSet(isGlobal, ccy, until);
    }

    /// @notice Records the Guardian's co-sign on `id`, which is the second half of canon's
    /// `onlyCuratorWithGuardianCosign` (`vificore:159`) and opens the governance arm of
    /// `terminate` to the Curator.
    /// @dev IT IS TWO CALLS ON TWO EXISTING SURFACES, NOT A SIXTH ROLE (D74). Canon's role set is
    /// five and contains no "terminator"; the co-sign is a GATE, not a principal. Modelling it as
    /// one 2-of-2 Safe would invent a principal canon does not name and, worse, would hide WHICH
    /// two roles acted -- the whole point of requiring two is that they are different roles with
    /// different mandates, which a single multisig address erases from the trace.
    /// @dev IT DOES NOT EXPIRE (D76), and that is a ruling rather than an oversight. The hazard it
    /// accepts is real and is recorded rather than mitigated: a co-sign written today can be spent
    /// a year later by a Curator key compromised in between, with no second Guardian act in
    /// between. The alternative -- a validity window -- was not chosen here, and the question is
    /// filed as an open one on docs#111.
    /// @dev IT IS A TIMESTAMP AND NOT A BOOLEAN, which costs nothing and buys the trace. The
    /// non-expiry above is exactly why: a reader of a terminated VFE can see how old the
    /// authorisation was, which is the number that makes the hazard visible after the fact.
    /// @dev A CO-SIGN CANNOT BE WITHDRAWN, and that is a recorded caveat rather than a mechanism
    /// (user ruling). Nothing clears `cosignedAtOf[id]` once written; with D76's non-expiry, a
    /// co-sign is a STANDING CONSENT until the currency terminates. Consequences, all accepted:
    /// - It OUTLIVES THE SITUATION that prompted it. The Curator may terminate at any later
    ///   point with no fresh Guardian agreement.
    /// - It PASSES TO WHOEVER HOLDS THE ROLES LATER. A newly appointed or compromised Curator can
    ///   spend it, and a newly appointed Guardian cannot retract its predecessor's consent.
    /// - A co-sign on the WRONG CURRENCY ID cannot be undone.
    /// - A repeat call only refreshes the timestamp; it never clears the record.
    /// The rejected alternative is a Guardian-callable function that clears the record. It is
    /// filed as an open question on docs#111, beside expiry.
    /// @dev THE PAUSE IS NOT A WAY BACK, AND CANON NEVER MADE IT ONE. An earlier revision said a
    /// Guardian that changed its mind could pause instead; that was false. Canon's governance door
    /// carries no `whenNotPaused` (`vificore:1552`), and canon pause-gates only the theta rule door
    /// `foreclose` (`vificore:1546`), which this core does not have. MEASURED: a co-signed Curator
    /// terminates through a per-VFE or a global pause (`Termination.t.sol`'s `_terminable()`). The
    /// only brake is the Owner revoking the Curator, and the next Curator inherits the co-sign.
    /// @param id The VFE whose governance termination door this opens.
    function cosignTermination(bytes32 id) external onlyGovernance {
        _currency(id); // existence, and nothing else -- the record is not a registry field
        cosignedAtOf[id] = block.timestamp;
        emit IMetaVifi.TerminationCosigned(id, block.timestamp);
    }

    /// @notice `VifiGovernance`, this core's authority. Public so `ViFiFactory` can read it off
    /// the core it is built against rather than taking one of its own -- the same construction,
    /// and for the same reason, as `poolManager` above: a factory pointed at a governance layer
    /// the core does not answer to would gate admissions against the wrong role table.
    function governance() external view returns (address) {
        return i_governance;
    }

    /// @notice One-time binding of vifiUSDC, the only address that may move float in or out.
    /// MetaVifi is constructed before vifiUSDC exists (vifiUSDC's constructor takes MetaVifi), so
    /// this cannot be a constructor argument. Admin-gated, and callable only once: the float
    /// custodies real USDC, so nothing may re-point it afterward, the Admin included.
    function setVault(address vault_) external onlyGovernance {
        if (vault != address(0)) revert VaultAlreadySet();
        if (vault_ == address(0)) revert ZeroVault();
        vault = vault_;
    }

    /// @notice One-time binding of the currency factory. Mirrors setVault exactly:
    /// Admin-gated, and callable only once — registerCurrency
    /// moves real USDC out of the float, so nothing may re-point it afterward.
    function setFactory(address factory_) external onlyGovernance {
        if (factory != address(0)) revert FactoryAlreadySet();
        if (factory_ == address(0)) revert ZeroFactory();
        factory = factory_;
    }

    /// @notice One-time binding of the vpAMM door. Mirrors setFactory, setRouter and setVault:
    /// Admin-gated, and callable only once.
    /// @dev IT TURNS A TRUST ASSUMPTION INTO A CHECK, which is the whole reason it exists.
    /// `marksClean` reaches the hook named in a currency's own `vpammKey`, and that address is
    /// written by the factory. Without this binding the core would be CALLING an address it
    /// only ever stored, and a wrong or hostile one could answer "clean" forever -- the gate
    /// would look implemented while reporting whatever it was pointed at. With it the core
    /// compares the registry entry against the one hook it was told about and refuses anything
    /// else, so a currency opened against a different hook reads as unprotected rather than as
    /// protected by something unknown.
    /// @dev IT IS A SINGLETON BINDING BECAUSE THE HOOK IS A SINGLETON. One `VpammHook` serves
    /// every vpAMM -- unlike `SSAMMHook`, which the base makes one-per-pool -- so there is one
    /// address to bind rather than one per currency, and a per-currency binding would only
    /// duplicate what `vpammKey` already carries.
    function setVpammHook(address vpammHook_) external onlyGovernance {
        if (vpammHook != address(0)) revert VpammHookAlreadySet();
        if (vpammHook_ == address(0)) revert ZeroVpammHook();
        vpammHook = vpammHook_;
    }

    /// @notice One-time binding of the router. Mirrors setFactory and setVault
    /// exactly: Admin-gated, and callable only once — the router is the
    /// only address that may mint claims against escrow, so nothing may re-point it.
    function setRouter(address router_) external onlyGovernance {
        if (router != address(0)) revert RouterAlreadySet();
        if (router_ == address(0)) revert ZeroRouter();
        router = router_;
    }

    /// @notice One-time binding of the AYC venue. Once-only like setFactory and setRouter, but
    /// Curator-gated rather than Admin-gated: canon lists an adapter as a Curator admission
    /// (`listAdapter`, `vificore:1595`). Callable only once — the venue custodies real
    /// dollars the core must be able to pay back out, so nothing may re-point it and strand
    /// them at the old one.
    function setAdapter(address adapter_) external onlyGovernance {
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
    /// two locations, and Proposition 9's partition-completeness
    /// (`:673`) rests on it holding.
    /// @dev NO `minFOut` / SLIPPAGE BOUND ON THE SWAP LEG — deliberate, not an
    /// oversight. `expansion` swaps at whatever price the pool quotes; the route-level minimum
    /// is `ViFiRouter.usdcToFiat`'s `minFiatOut`, composed around this call rather than
    /// threaded through it.
    function expansion(bytes32 id, uint256 usdcIn, address to)
        external
        onlyRouter
        notTerminated(id)
        whenNotPaused(id)
        returns (uint256 ftOut)
    {
        // === THE OTC BRANCH (canon `otc.md` section 5, call 2026-09-23): when the Allocator's FMR
        // is strictly above `P_R` and the floors admit, the vault serves the same intent out of the
        // parked book instead of minting, which leaves the pool and its marks untouched. The
        // branch is internal; the user never chooses the door, and a false return is the normal
        // path's.
        {
            (bool routed, uint256 otcOut) = OtcLib.tryForward(otcOf, rentPerShare, currencies, id, usdc, usdcIn, to);
            if (routed) return otcOut;
        }

        (uint256 mintedF, uint256 mintedR, Currency storage c) = _mint(id, usdcIn);

        // NO APPROVAL, BECAUSE THE CORE SETTLES OUT OF ITS OWN BALANCE. The router needed one;
        // holding the lock itself means the payer is `address(this)` and the allowance goes.
        // Giving R, taking F: R is the input leg, so `zeroForOne` names R's own side of the
        // pair -- true when RT is currency0, i.e. exactly when FT is not.
        // forge-lint: disable-next-line(unsafe-typecast) , mintedR is an 18-dp token amount, orders of magnitude under type(int256).max
        (, uint256 swapF) = VpammSwapLib.swapExactly(poolManager, c.vpammKey, !c.ftIsCurrency0, -int256(mintedR));
        // A USER CHOSE THIS MOVE, through the permissionless router, so it dirties this
        // currency's marks for the rest of the block. See `userMovedAt`.
        userMovedAt[id] = block.number;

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
    /// @dev IT PAYS THROUGH `_fund` + `_bookFriction`, exactly
    /// `drawFloat`'s shape, because the dollars this call owes may currently be earning in
    /// sUSDS. A plain `usdc.safeTransfer` would revert on every contraction that lands
    /// while the float is deployed.
    /// @dev THE R-LOCATION REASSERTION: the same `S_R = X_R + Z_R` check `expansion` makes,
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
        whenNotPaused(id)
        returns (uint256 usdcOut)
    {
        // === THE OTC BRANCH, mirrored: a fiat seller is served out of the parked book when the
        // FMR is strictly BELOW `P_R`, and the normal buy-back runs otherwise. The USD leg stays
        // here because the payout may need the venue.
        {
            (bool routed, uint256 otcOut,) = OtcLib.tryReverse(otcOf, rentPerShare, currencies, id, exitF);
            if (routed) {
                _bookFriction(_makeDeliverable(otcOut));
                usdc.safeTransfer(to, otcOut);
                return otcOut;
            }
        }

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
            (uint256 alphaShare, uint256 betaShare, uint256 shareSupply) = _splitFee(c, fee);
            c.qU += alphaShare; // Q_U' = Q_U + alpha*Delta_U*gamma
            c.bU += betaShare; // B_U' = B_U + beta*Delta_U*gamma
            _accrueRent(id, betaShare, shareSupply); // and the same dollars, per unit of S_G
        }

        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(this), exitF);

        // Giving F, taking R, exact output: F is the input leg, so `zeroForOne` is
        // `ftIsCurrency0`. `maxFIn` was the router's own check and is `exitF` below instead.
        // forge-lint: disable-next-line(unsafe-typecast) , optR is an 18-dp token amount, orders of magnitude under type(int256).max
        (uint256 fIn,) = VpammSwapLib.swapExactly(poolManager, c.vpammKey, c.ftIsCurrency0, int256(optR));
        // The exit leg is user-chosen too, on the same argument as `expansion`'s.
        userMovedAt[id] = block.number;
        if (fIn > exitF) revert MaxFInExceeded(fIn, exitF);

        uint256 available = exitF - fIn; // Delta_F*; exitF >= fIn is the router's own MaxFInExceeded
        uint256 required = Math.mulDiv(optR, rate, 1e18); // Delta^opt_R * P_R, the exercise leg
        if (available < required) revert ExerciseShortfall(available, required);
        uint256 refund = available - required; // Delta^ref_F

        _burn(c, required, optR); // subtlety 1
        if (refund > 0) IERC20(address(c.ft)).safeTransfer(to, refund); // subtlety 2

        // THE DRAW IS SIZED ON THE NET, NOT THE GROSS, and sizing it on the gross is the
        // obvious wrong turn. Only `usdcOut` leaves the contract; the skim stays as `Q_U`/`B_U`,
        // and canon `:89` makes buckets "accounting, not earmarked assets: the asset side is a
        // pooled mix of USDC and approved yielding collateral" -- so fee income needs no idle
        // dollars standing behind it. Drawing the gross would liquidate `Delta_U * gamma` out
        // of the venue on every exit, pay PSM3's rounding on it (`_bookFriction`, charged to
        // `aU`), and leave it sitting idle instead of earning.
        _bookFriction(_makeDeliverable(usdcOut));
        usdc.safeTransfer(to, usdcOut);

        // FRE-PI's P step: the buy-back and the exercise are the second operation that moves R
        // between its two locations.
        _assertRLocation(c);
    }

    /// @notice Pulls USDC from the float strategy into the float.
    function putFloat(uint256 amount) external onlyVault whenNotPausedGlobally {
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
    /// to go but a currency's escrow -- canon's impairment waterfall, which this path
    /// deliberately does not reach into. The float can draw `maxDraw()` when nothing is
    /// deployed, and `maxDraw() - 1` when everything is.
    function drawFloat(uint256 amount) external onlyVault whenNotPausedGlobally {
        uint256 max = maxDraw();
        if (amount > max) revert DrawExceedsMax(amount, max);

        aU -= amount;
        // THE ONE CONSUMER THAT MAY REACH INTO THE RESERVE, because the reserve is for it. The
        // release is `min` rather than a bare subtraction: a draw is bounded by `maxDraw()` and
        // not by `A^res_U`, so the vault may legitimately collect more than it reserved when the
        // float is long, and an unguarded `-=` would underflow on exactly that ordinary case.
        uint256 release = amount < aResU ? amount : aResU;
        if (release != 0) aResU -= release;
        _bookFriction(_makeDeliverable(amount));

        usdc.safeTransfer(msg.sender, amount);
    }

    /// @notice Books a vifiUSDC fee accrual as canon's `A_U -> T_U` reclassification
    /// (Definition 14 / Proposition 12, `core-maths.md:729`).
    /// @dev IT IS A MOVE AND NOT A MINT, which is the whole shape of the fee design. No share is
    /// issued to anyone: `M_U` is unchanged across this call, the float falls by exactly what the
    /// purse gains, and the holders pay through the price rather than through dilution. The
    /// entry-fee row reaches the same end state in two steps -- `putFloat` takes the gross into
    /// `A_U`, then this reclassifies the fee out of it -- because `putFloat` is the only way in.
    /// @dev IT IS GATED LIKE THE FLOAT PAIR because it is one: a vault-to-core crossing that
    /// moves a singleton bucket. And while every fee is zero `vifiUSDC` never calls it, which is
    /// what makes the dormant configuration provably inert rather than merely unused.
    /// @dev IT REFUSES RATHER THAN CLAMPING WHEN THE FLOAT IS THIN. A fee is a claim on dollars
    /// that are supposed to be there; silently booking less would make `T_U` disagree with what
    /// was actually charged and leave the difference in no bucket at all. The caller is the one
    /// holding the arithmetic that produced the figure, so the refusal belongs to it.
    function accrueManagerFee(uint256 amount) external onlyVault {
        // BOUNDED ON THE UNRESERVED FLOAT EVEN THOUGH THIS IS `onlyVault`. The gate says who may
        // call; it does not say the call is the collection. A fee accrual is the manager's claim
        // and must not be paid out of dollars already committed to a redeemer whose shares have
        // burned, so it queues behind them like every other non-collection consumer.
        uint256 free = unreservedFloat();
        if (amount > free) revert FeeExceedsFloat(amount, free);
        aU -= amount;
        tU += amount;
    }

    /// @notice Reserve up to `ceiling` of the unreserved float against `vifiUSDC`'s fulfilled
    /// obligations, and report what was actually held back.
    /// @dev CEILING-SHAPED, NOT AN AMOUNT, and the shape is the in-house P8 ruling rather than a
    /// local choice: "the request is a ceiling: execution partial-fills ... returns and emits the
    /// executed amount, and reverts only when nothing is removable; insufficiency is the recall
    /// planner's event, never this passage's". A short float is the ordinary case here -- it is
    /// what the delay rule exists for -- so answering with less is the correct behaviour and not
    /// a failure.
    /// @dev IT IS WHY `vifiUSDC` NEVER READS `A_U`. The vault passes what it still owes and takes
    /// back what it got; the float never crosses the boundary as a number. That keeps the
    /// crossing table at the five calls it already had and leaves the core the only thing that
    /// knows how much float there is.
    function reserveFloat(uint256 ceiling) external onlyVault returns (uint256 reserved) {
        uint256 free = unreservedFloat();
        reserved = ceiling < free ? ceiling : free;
        if (reserved != 0) aResU += reserved;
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
    /// @dev ALLOCATOR-GATED, NOT `onlyVault`. Canon's actor for this row is the
    /// Allocator (`core-maths.md:605`), and `VifiGovernance.bindMetaVifi` maps this door to that
    /// role. It is an OPERATION rather than a pointer, as `deployIdle` is, so it is not once-only.
    /// `onlyVault` would be the wrong reading — that gate
    /// exists to make `vifiUSDC` the only thing that can move float IN AND OUT of the
    /// protocol, and this moves float neither in nor out.
    /// @dev THE BODY IS `AirlockLib.pushToHub`, DELEGATECALLED, and the float comes back as a
    /// return value because Solidity takes a storage pointer only to a reference type -- `aU` is
    /// a bare `uint256`, so this line is what writes it. Dropping the assignment compiles.
    function pushToHub(bytes32 id, uint256 amount) external notTerminated(id) whenNotPaused(id) onlyGovernance {
        aU = AirlockLib.pushToHub(_currency(id), aU, deployableFloat(), amount);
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
    /// @dev THE BODY IS `AirlockLib.pullFromHub`, DELEGATECALLED, with the `aU` write-back
    /// `pushToHub` describes -- the same hazard with the sign reversed.
    function pullFromHub(bytes32 id, uint256 amount) external notTerminated(id) whenNotPaused(id) onlyGovernance {
        aU = AirlockLib.pullFromHub(_currency(id), aU, amount);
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
    /// @dev ALLOCATOR-GATED, for `pushToHub`'s reasons and no others: canon's actor is the
    /// Allocator (`:603`, the P7 row's actor column), and this is an operation rather than a
    /// pointer, so it is repeatable.
    /// @dev BOUNDED BY `c.hU` AND REVERTING WITH `PullExceedsHub`, the same error
    /// `pullFromHub` carries, rather than a near-duplicate: this is a second claim on the one
    /// hub ledger, exactly as `pushToHub` is a third claim on the one float ledger and
    /// reuses `DrawExceedsMax` for it.
    function addDepth(bytes32 id, uint256 usdcFromHub)
        external
        notTerminated(id)
        whenNotPaused(id)
        onlyGovernance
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
        (rPooled, fPooled) = AirlockLib.pushVpamm(poolManager, positionManager, c, mintedR, mintedF);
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
    /// @dev THE BODY IS `AirlockLib.removeDepth`, DELEGATECALLED, and `realizeForLoss` reaches
    /// the same door -- which is what keeps canon's stage 3a a composition of P8 rather than a
    /// second copy of it. `addDepth` above did NOT move, and the asymmetry is canon's: P7's mint
    /// leg is "funding-**active**, paying `lambda` like any expansion" (`core-maths.md:406`) and
    /// I2's split "governs **all** `lambda`-paying issuance -- P1 expansions and P7 deploys
    /// alike" (`:236`), so moving it would put the two halves of that one sentence in two files.
    /// P8 pays no `lambda` at all -- it is "`P_R`-neutral and `C_U`-neutral throughout" (`:407`).
    function removeDepth(bytes32 id, uint256 rOut)
        external
        notTerminated(id)
        whenNotPaused(id)
        onlyGovernance
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        return AirlockLib.removeDepth(currencies, poolManager, positionManager, id, rOut);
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
    /// @dev GATED, unlike `convertExcessHeadroom` below, and canon draws that line itself. P6's
    /// actor column is **governance** (`:602`) because the deploy is "a *spend* of the capital
    /// owners' money in defense of a strengthening currency, gated accordingly" (`:420`); P5's is
    /// a keeper. The gate is canon's own `onlyAllocatorWithinCapOrCurator`: the Allocator within
    /// the defend cap, the Curator above it. The selector stays mapped to the Allocator in
    /// `VifiGovernance.bindMetaVifi`; the Curator's pass lives in the modifier.
    /// @dev BOUNDED BY `c.hU` AND REVERTING `PullExceedsHub`, the third claim on the one hub
    /// ledger after `pullFromHub` and `addDepth`, and reusing their error for the same reason
    /// they share it rather than a near-duplicate.
    /// @dev THE BODY IS `AirlockLib.deployHubToHeadroom`, DELEGATECALLED. No `aU` here: P6 moves
    /// two buckets of the same VFE and never touches the float.
    function deployHubToHeadroom(bytes32 id, uint256 d)
        external
        notTerminated(id)
        whenNotPaused(id)
        onlyAllocatorWithinCapOrCurator(id, d)
    {
        AirlockLib.deployHubToHeadroom(_currency(id), d);
    }

    /// @dev The ALLOCATOR's rolling budget: `defend_cap_bps` of `E_U` per window, accumulated
    /// per VFE. It both checks and accrues -- it debits the budget and reverts when the balance
    /// will not cover the draw.
    /// @dev WHO REACHES THIS FUNCTION IS DECIDED BY ITS ONE CALLER, `onlyAllocatorWithinCapOrCurator`,
    /// which is why it is named for the Allocator. A caller `isCurator` admits never gets here --
    /// Curator-only or also appointed an Allocator. Every caller that does get here has passed the
    /// Allocator's role gate, and that includes every scheduled call, which arrives from
    /// `VifiGovernance` mid-`execute`. So this is not "a check that stops the Curator deploying too
    /// much", and reading the body alone would give no hint of that.
    /// @dev THE CURATOR'S ESCALATION MUST NOT CONSUME THIS ACCUMULATOR. Canon `vificore:644`: "A
    /// Curator escalation above the cap does not consume this budget; the accumulator counts
    /// Allocator spend only". A defend too large for the routine budget escalates to the Curator
    /// precisely BECAUSE it exceeds it; charging it here would disarm the Allocator for the rest of
    /// the window.
    /// @dev THE CONTESTED PART IS THE SCOPE OF THE CAP, NOT THIS ACCOUNTING. Whether 25% binds
    /// all governance defend spend or the Allocator's alone is a live disagreement inside canon
    /// -- see `ALLOCATOR_DEFEND_CAP_BPS`, which carries the two sides and 0xumarkhatab's open A2
    /// objection on docs#111. This function implements the latest ruling; if A2 prevails, the
    /// change is the modifier's Curator branch and not in here.
    /// @dev THE WINDOW ROLLS RATHER THAN THE BUDGET BEING A LIFETIME ONE, because canon's
    /// Allocator defends continuously. A lifetime cap would leave a currency permanently
    /// undefendable by the role whose job is defending it.
    /// @dev THE CAP IS READ AT SPEND TIME AND NOT SNAPSHOTTED AT THE WINDOW'S START. `E_U` moves
    /// with issuance and exit, and the quantity canon bounds is a share of the escrow that
    /// actually stands behind the claims NOW -- a cap frozen at a richer moment would authorise a
    /// spend the shrunken book can no longer carry.
    /// @dev `E_U` IS THE FOUR-TERM ESCROW `S_U + Q_U + B_U + H_U` (`core-maths.md:147`) and not
    /// `S_U` alone. `C_U` is deliberately absent: canon defines it as the derived
    /// over-collateralization `S_U - S_R` and leaves it OUT of the identity, so adding it would
    /// count the same dollars twice and inflate the budget by the purse.
    function _chargeAllocatorDefendBudget(bytes32 id, Currency storage c, uint256 d) internal {
        uint256 spent = defendSpentOf[id];
        if (block.timestamp >= defendWindowStartOf[id] + i_defendWindow) {
            defendWindowStartOf[id] = block.timestamp;
            spent = 0;
        }

        uint256 cap = ((c.sU + c.qU + c.bU + c.hU) * i_defendCapBps) / BPS;
        if (spent + d > cap) revert DefendCapExceeded(d, spent, cap);
        defendSpentOf[id] = spent + d;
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
    /// @dev THE BODY IS `AirlockLib.convertExcessHeadroom`, DELEGATECALLED. `rrMax` is passed in
    /// because a delegatecalled library cannot read this contract's immutables, and the refusal's
    /// `rr` term is computed off the entry the door already resolved rather than through the
    /// public getter -- the same number, since `rr(id)`'s only other work is the `_currency`
    /// lookup this door has already paid for.
    function convertExcessHeadroom(bytes32 id) external notTerminated(id) returns (uint256 e) {
        return AirlockLib.convertExcessHeadroom(_currency(id), rrMax);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    OTC routing ( P9/P10 )                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Sets the Allocator's OTC premium limit for one currency: the premium over `O_R`
    /// that the effective FMR is derived from, and the rate a routed fill executes at.
    /// @dev The whole surface is in `OtcLib`; the core keeps the gate and a forwarder.
    function setOtcPremiumLimit(bytes32 ccy, uint256 premiumLimit) external notTerminated(ccy) onlyGovernance {
        OtcLib.setLimit(otcOf, currencies, ccy, premiumLimit);
    }

    /// @notice Sets the Curator's parked-book floors for one currency, as fractions of the
    /// corridor's genesis book.
    /// @dev The Curator's column, not the Allocator's: the premium limit is a market view, the
    /// floors are risk parameters (owner follow-up, 2026-09-23).
    function setOtcFloors(bytes32 ccy, uint256 floorZF, uint256 floorZR) external notTerminated(ccy) onlyGovernance {
        OtcLib.setFloors(otcOf, currencies, ccy, floorZF, floorZR);
    }

    /// @notice One currency's OTC routing state.
    /// @dev The core exposes no quote view: the lens reads this and derives the fillable size from
    /// the books.
    function otc(bytes32 ccy) public view returns (IMetaVifi.OtcState memory) {
        return otcOf[ccy];
    }

    /// @notice Moves idle USDC out of the core and into the AYC venue, where it earns.
    /// @dev Allocator-gated and repeatable — an OPERATION, not a pointer, so it carries no
    /// once-only clause, the same shape as `pushToHub` and `addDepth`.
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
    function deployIdle(uint256 amount) external whenNotPausedGlobally onlyGovernance {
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
    /// @dev Gated on the bound `ViFiFactory` alone. Construction is the factory's;
    /// custody, the float and the registry are this contract's, and this is the seam
    /// between them — which is why the money moves here and nowhere else.
    /// @dev `g` arrives already constructed rather than being recomputed: `GenesisMath`
    /// reverts before anything is deployed (its own `ZeroPremium` / `Infeasible` refusals), so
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
    /// composite of two rows, not one. The float leg alone leaves `H_U = zeta*Delta^gen_U, C_U = 0`, a state canon does not
    /// describe; the `_deployToHeadroom` call below is the P6 row that closes it, so the
    /// published entry has `S_U = E_U = Delta^gen_U`, `H_U = 0` and
    /// `C_U = S_U - S_R = zeta*Delta^gen_U`, which is Definition 10 term for term.
    /// @dev `g.cU` HAS ITS CONSUMER, and that is the proof the bucket is real rather than a
    /// name. `GenesisMath` has always computed `zeta*Delta^gen_U`, and nothing used to read
    /// it. It is now the buffer's draw AND the value `cU(id)` reports afterwards, to the
    /// unit — which is only true because the two share one floor (`_headroom`).
    /// @dev THE `USDC_TO_WAD` FLOOR IS TAKEN ON EACH LEG SEPARATELY, not on the sum, so the
    /// two are booked at the same granularity every other 6-dp bucket in this contract uses.
    /// Both residues stay in `aU`, which is where the `g.xR` residue already went.
    function registerCurrency(bytes32 id, Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin)
        external
        onlyFactory
        whenNotPausedGlobally
    {
        // Not `_currency(id)`: this is the inverse test, and re-registering would orphan the
        // first entry's two pools and push `id` into `currencyIds` a second time, which
        // navL() would then double-count.
        if (address(currencies[id].ft) != address(0)) revert CurrencyExists(id);
        // THE THETA FLOOR ARRIVES AS AN ARGUMENT RATHER THAN A `Currency` FIELD (D82): the struct is
        // copied on every swap leg and no swap reads theta, so it lands in its own mapping. It is
        // checked HERE because this is where it becomes the protocol's, and a currency admitted with
        // a floor outside the configured range is one whose rule door is either dead or standing
        // open from birth.
        if (thetaMin < i_thetaMinFloor || thetaMin > i_thetaMinCeiling) {
            revert ThetaMinOutOfRange(thetaMin, i_thetaMinFloor, i_thetaMinCeiling);
        }
        thetaMinOf[id] = thetaMin;
        // `ft`, `rt`, `vpammKey` and `ftIsCurrency0` arrive as four independent facts and
        // this function moves money against all four, so they are checked against each
        // other rather than trusted. A key naming some other pair would have `AirlockLib.mintVpamm`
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
        // mined hook per currency instead, and there is nothing factory-wide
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
        // AND THE CEILING IS NOW CUSTODY-BOUNDED, WHICH REFUSES A GENESIS THE FLOAT LEDGER ALONE
        // WOULD HAVE ADMITTED. `maxDraw()` subtracts the unbooked residual `M_U - value(AUM)`, so
        // while the protocol is carrying a loss it has not written down, an admission that would
        // draw against the float is refused by name. That is deliberate and it is not this door's
        // own policy: opening a venue on dollars custody cannot cover would book a fresh claim
        // senior to nothing, and the same clamp is what stops the vault withdrawing them. It clears
        // itself the moment `markYield` or a raise books the loss.
        //
        // AND IT ALSO QUEUES BEHIND CASH ALREADY COMMITTED TO FULFILLED REDEMPTIONS, which is
        // `deployableFloat()`'s bound. The two are independent upper bounds -- custody on one side,
        // the reservation on the other -- so a genesis takes the lower of them and honours both.
        // Composed on rebase onto main; see the vault stack's cross-stack assessment for the
        // question of deriving one ceiling from the other instead.
        uint256 custody = maxDraw();
        uint256 queued = deployableFloat();
        uint256 max = custody < queued ? custody : queued;
        if (committed > max) revert DrawExceedsMax(committed, max);

        aU -= committed;

        c.ft.mint(address(this), g.f0);
        c.rt.mint(address(this), g.xR);
        (uint256 tokenId, uint128 liq, uint256 paid0, uint256 paid1) =
            AirlockLib.mintVpamm(poolManager, positionManager, c.vpammKey, c.ftIsCurrency0, g.yF, g.xR);
        // Defense in depth, and knowingly not reachable from here: a genesis that debited
        // the float, minted F_0 and X_R and deployed nothing must not be allowed to report
        // success. Today v4 refuses first — the key check above forces the pool to be the
        // one the factory initialised in this same transaction, so the position `AirlockLib.mintVpamm`
        // opens is always fresh and `Position.update` rejects a zero `liquidityDelta`
        // outright, whether the caller reaching it is this contract or the periphery. This
        // guard does not depend on that continuing to be true, and it is the reason
        // `AirlockLib.mintVpamm` returns the liquidity rather than only the tokenId.
        if (liq == 0) revert NoLiquidityMinted(id);

        // The entry is PUBLISHED HERE, after the unlock, complete with its three ledgers —
        // not before it and then patched. Two reasons.
        //
        // The registry is never visible in a half-built state, so nothing reached during the
        // mint can read an entry whose books do not yet exist, and nothing can credit one
        // and have the credit silently destroyed by a later overwrite. That destruction was
        // the shape of the old ordering: publish, mint, then `entry.zR = ...` with a plain
        // `=`. THE MIGRATION THIS ORDERING WAS WRITTEN FOR HAS NOW LANDED: `AirlockLib.mintVpamm` puts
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
        // That needs the bound factory, which the Admin binds once and whose one door is
        // Curator-gated, and the old ordering was no safer under that assumption — it
        // produced the same double push. Closing it properly is a guard, not an ordering.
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
        // The same rule for the termination fields: `terminate` is the only writer of either, so an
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
    /// apportionment is the two passes; P8 is `AirlockLib.removeDepth`; the `H_U` row is `WaterfallLib.absorbStage`.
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
    /// `liquidCapacityTotal` and `WaterfallLib.absorbStage`'s rule for the same reason spelled out there: a
    /// split dividing by a running total apportions each VFE against the VFEs before it and
    /// makes the result depend on registration order.
    /// @dev AND PASS 0 MAY READ THE GAUGE LIVE ANYWAY, WHICH IS NOT A CONTRADICTION. The gauge
    /// is per-currency to its last term -- `pR`, `rho`, `residualDepth`, `Z_R`, `Z_F` all read
    /// one currency's tokens and one currency's pool -- so realizing out of VFE `j` cannot move
    /// VFE `i`'s number. Each VFE is visited once in pass 0, so the value read there is still
    /// the one the denominator pass counted. Pass 1 wants the opposite and gets it from the same
    /// line: by then a VFE may have already paid, and the sweep must see what is LEFT.
    /// @dev THE SWEEP IS `WaterfallLib.absorbStage`'s SECOND PASS AND IT IS NOT A SECOND POLICY. Two things
    /// leave the proportional pass short: each share floors, and a VFE whose capacity is under
    /// its share cannot carry it. Canon apportions the residual across the VFEs that CAN raise
    /// it, so the shortfall moves to them in registration order rather than shrinking the stage.
    /// @dev A VFE CAPPED BY ITS OWN CAPACITY IS LEFT STANDING, AND THAT IS STAGE 3b's BUSINESS.
    /// Canon: a VFE that "must dip past its liquid capacity into the `Delta^max_R` reserve **is
    /// no longer a functioning venue and terminates**" (`:429`). This function will not take it
    /// there -- `Delta^max_R` is the depth the whole circulating supply would redeem against --
    /// so the cap holds and `terminate(id)` is the door. `realizationShare(id)` against
    /// `liquidCapacity(id)` is the predicate that names WHICH VFE, in a view, before this runs.
    /// @dev `unmet` IS THAT ANSWER IN AGGREGATE: the post-claim residual net of what the whole live
    /// registry could raise. Zero means the impairment is fully absorbed once `markYield` books the
    /// Vault claim; non-zero is the number a terminating door has to make up.
    /// @dev IT IS NOT THE LOSS LEFT UNBOOKED, AND THE NAME IT USED TO CARRY SAID OTHERWISE. It was
    /// `unrealized`, which reads as "the part of the impairment still standing" -- it is not. This
    /// call books only what it RAISED; the Vault claim's own absorption is `markYield`'s, and the
    /// collateral door does not mark. MEASURED on the audited state: a gap of 99,935.37 before the
    /// call, `unmet` of 2 raw units after it, and 51,018.00 of the gap still unbooked -- the whole
    /// Vault claim, untouched. The unbooked gap after this call is `residual - realized`, both of
    /// which `Realized` carries, so the number was always reportable and only the name was wrong.
    /// Making the CLAIM absorb inside the raise is #180, and is not this rename.
    /// @dev IT EMITS, AND IT IS THE ONLY WAY THIS STAGE IS VISIBLE OFF-CHAIN. `terminate` has
    /// `Terminated` and this is its sibling door: permissionless, mandatory, and moving real
    /// money across every VFE in the registry. `Realized` is declared in `IMetaVifi`, the one
    /// admitted event surface (`tooling/check_event_surface.py`). It is emitted LAST, past the
    /// write-down, so the numbers it carries are the settled ones.
    /// @dev THE PROCEEDS ABSORB THROUGH THE EXISTING `H_U` ROW AND NOT A NEW PATH, because canon
    /// names that row rather than describing one: `H_U` stage `(0,0,0,0,-y | 0,-y)` (`:429`).
    /// `AirlockLib.removeDepth` is `E_U`-neutral -- it moves `S_U` into `H_U` -- so realization ALONE
    /// moves `M_U` by nothing; the write-down is the `WaterfallLib.absorbStage` line, and that is what makes
    /// `M_U` fall by exactly `realized`. The stage spreads `∝ E_U`, not `∝ where the dollars
    /// landed, which is canon's row and not a liberty with it.
    /// @dev AND THAT STAGE CANNOT COME UP SHORT HERE, SO THERE IS NO CHECK ON ITS RETURN. It
    /// takes `min(realized, Sum_i H_U)` and the loop above has just credited exactly `realized`
    /// into that same sum through `AirlockLib.removeDepth`'s `c.hU += usdcToHub`. Its one early return is
    /// `WaterfallLib._escrowTotal({liveOnly: true}) == 0`, which cannot hold while `total > 0`: a VFE
    /// with capacity has `S_R > 0`, hence `S_U >= S_R` by `_headroom`, hence a non-empty `E_U`. AGENTS.md section
    /// 11 deletes a guard that cannot fire; `test_realizeForLoss_dropsMuByExactlyWhatItRealized`
    /// is what holds the claim instead.
    /// @dev THE FRE-PI BEND IS `removeDepth`'s AND `terminate`'s, KNOWINGLY. The requirements
    /// are `_realizationNeed`, which reverts before anything moves; past it the effects and the
    /// pool interactions interleave, because each pull is what funds its own exercise. The
    /// P step is per-VFE and lives in `AirlockLib.removeDepth`: the R-location invariant is asserted on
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
    /// it cannot manufacture one. Closing it properly means a role gate on this entrypoint, which
    /// `VifiGovernance` could hold but `bindMetaVifi` does not map, or a vpAMM hook -- a decision
    /// above this contract, and the same decision `terminate` is waiting on.
    /// @dev ITS COST IS LINEAR IN THE REGISTRY AND THE CONSTANT IS A NEWTON SOLVE. `liquidCapacity`
    /// calls `residualDepth`, which runs `ExitMath.optimalR`; the denominator pass pays one per
    /// VFE, pass 0 pays a second, the sweep a third when it runs, and each `AirlockLib.removeDepth` a
    /// fourth. That is accepted rather than optimized away: the alternative is a gauge that
    /// differs from canon's. Measured in `test/Realization.t.sol`.
    function realizeForLoss() external returns (uint256 realized, uint256 unmet) {
        return _raise();
    }

    /// @dev Canon's stage 3, shared by its two callers: the permissionless door above, and the mark
    /// that escalates into it when the ledger cannot carry the loss (#180). One body, so the sweep,
    /// the write-down and the closes cannot drift between the two entries.
    /// @dev IT IS INTERNAL AND THE ESCALATION SEAM IS HERE, IN `MetaVifi`, NOT IN `WaterfallLib`.
    /// The mark is a library function, delegatecalled; having it reach back into this contract's
    /// raise would be a library re-entering its caller's surface, which inverts the dependency and
    /// is the shape an audit files a finding about. So the library REPORTS and the contract that
    /// owns both the ledger and the position path decides what to do about it.
    function _raise() internal returns (uint256 realized, uint256 unmet) {
        // === THE DEMAND, WITHOUT `_realizationNeed`'s SECOND REVERT. A flat registry -- every live
        // gauge already drained -- is a state this function must still RUN in, because the door it
        // fires below is now the only way to close a VFE (D93). Forwarding `NoLiquidCapacity` here
        // would leave an impairment that deepens after stage 3a has exhausted every gauge with no
        // door at all: the raise would refuse, the declared door needs a co-sign and a mark that
        // refuses too, and the collateral door has no external entry to call instead. The old
        // external door could always be called in that state, so forwarding it would be a
        // regression the split introduced rather than a rule it inherited.
        //
        // THE FIRST REFUSAL STAYS, because nothing being due is not the same statement as nothing
        // being raisable: `ForcedRealizationNotRequired` says the Vault claim still covers the
        // residual, and in that state there is nothing for the doors below to do either.
        // `realizationShare` keeps `NoLiquidCapacity`, where a `view` caller asking for a share
        // that cannot be published must hear so rather than read a zero.
        (uint256 residual, uint256 vaultClaim) = _impairmentResidual();
        if (residual <= vaultClaim) revert ForcedRealizationNotRequired(residual, vaultClaim);
        uint256 need = residual - vaultClaim;
        uint256 total = liquidCapacityTotal();

        uint256 n = currencyIds.length;
        uint256 remaining = need;
        // Pass 0 asks each VFE for its pro-rata share, capped at its own capacity. Pass 1 sweeps
        // what the caps and the floors left behind, in registration order. `WaterfallLib.absorbStage`'s
        // shape, and its docblock carries the argument for both passes.
        // `total == 0` SKIPS THE PASSES RATHER THAN REFUSING THEM. There is nothing to apportion
        // and the pass-0 `mulDiv` would divide by zero; the closes below are the whole of what this
        // call can still do.
        for (uint256 pass = 0; pass < 2 && total != 0; pass++) {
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
                (, uint256 raised) =
                    AirlockLib.removeDepth(currencies, poolManager, positionManager, id, want * USDC_TO_WAD);
                remaining -= raised;
            }
        }

        realized = need - remaining;
        // Canon's `H_U` row, spread `∝ E_U` over the live registry. This is the write-down; the
        // pulls above only reclassified.
        WaterfallLib.absorbStage(currencies, currencyIds, realized, VaultStage.HubUsd);
        // `remaining` IS `need - realized` by the line above, and is the cheaper of the two
        // spellings on a contract past EIP-170. It is what the passes could not place.
        unmet = remaining;

        emit Realized(residual, realized, unmet);

        // === AND THE STAGE FINISHES ITS OWN JOB (D93). Canon gives the collateral door no entry
        // point: it IS "the forced-realization stage of `mark`'s negative branch" (`vificore:1546`),
        // so what the raise could not cover closes here rather than waiting for an operator to
        // notice and call a permissionless external per currency.
        //
        // AFTER THE WRITE-DOWN, NOT DURING THE PASSES. Closing mid-sweep would unwind a position the
        // loop still means to pull from, and would move `liquidCapacityTotal()` under the
        // apportionment the later entries are being sized by.
        //
        // EACH ENTRY IS ASKED SEPARATELY AND EVERY ANSWER IS A SKIP. `_forceTermination` reverts for
        // no reason at all, which is what makes a registry-wide loop safe to put a door inside.
        for (uint256 i = 0; i < n; i++) {
            _forceTermination(currencyIds[i]);
        }
    }

    /// @notice Canon's governance door (D90): the Curator closing a currency against a Guardian
    /// co-sign already on record. It asserts a fact outside the books -- the corridor has ended --
    /// and nothing in the ledgers has to agree with it. Returns the dollars the Vault's share
    /// collapsed to the float.
    /// @dev IT IS TWO CALLS ON TWO EXISTING SURFACES, NOT A SIXTH ROLE (D74). Canon's role set is
    /// five and contains no "terminator"; the co-sign is a GATE, not a principal. Both halves and
    /// their refusals live in `onlyCuratorWithGuardianCosign`.
    /// @dev IT IS THE ONE DOOR THAT MARKS. `markYield` refuses exactly where the COLLATERAL door
    /// opens, so the mark can only sit on a door that does not turn on an impairment -- see
    /// `_runTermination` for the measurement. Here a refusal is the right answer: a protocol that
    /// cannot book its own losses must not lock a rate and pay claims against it, and the
    /// Curator's recourse is `realizeForLoss` first.
    /// @dev IT CARRIES NO `whenNotPaused`, for canon's reason: canon pause-gates only the theta
    /// rule door (`vificore:1546`), and prints this door's own signature without it
    /// (`vificore:1552`).
    /// @param id The VFE to close.
    /// @return vaultTake The dollars the Vault's share collapsed to the float, USDC 6 dp.
    function declareTermination(bytes32 id)
        external
        notTerminated(id)
        onlyCuratorWithGuardianCosign(id)
        returns (uint256 vaultTake)
    {
        return _runTermination(id);
    }

    /// @notice Canon's SENIOR claim (D91, D94): burns `fiatAmount` of a terminated currency's vFiat
    /// and pays the holder out of that currency's escrow at the rate the touch locked. Returns the
    /// dollars paid, USDC 6 dp.
    /// @dev THE BODY IS `TerminationLib.claimFiat`, DELEGATECALLED, and the burn rule and its whole
    /// derivation are there with it -- why the claim cancels R as well as fiat, why at the frozen
    /// `P_R` rather than at `lockedD`, and what each of those does to `navL`. This is the door.
    /// @dev THE RATE IS `pR`'s QUANTITY, THE LIVE SUPPLY RATIO `S_F/S_R`: no swap can move it, and
    /// the burn provably holds it constant, so a claim is priced in the same frame whatever order it
    /// arrives in. The other spelling of the same number, `lockedD - rho(id)`, is equal at the touch
    /// and needs a live `slot0` read -- the surface #178 exists for -- so this path does not take it.
    /// The library reads that ratio off the entry it already holds rather than calling `pR(id)` back
    /// through this contract, which is the same arithmetic without a second lookup on a core that is
    /// 800 bytes from EIP-170.
    /// @dev IT IS A DIRECT CALL AND NOT A LOCK-PLAN OPERATION (D94). Canon makes the claim "the one
    /// lock-plan operation live on a terminated currency" (`vificore:1562`); this stack has no flash
    /// accounting at all -- no `unlock`, no callback, no transient storage -- so there is nothing
    /// for that shape to attach to. Recorded as a divergence rather than an omission.
    /// @param id The terminated VFE to claim against.
    /// @param fiatAmount The vFiat to burn, WAD.
    /// @return usdcOut The dollars paid, USDC 6 dp, floored with the residue protocol-side.
    function claimFiat(bytes32 id, uint256 fiatAmount) external whenTerminated(id) returns (uint256 usdcOut) {
        usdcOut = TerminationLib.claimFiat(currencies, id, fiatAmount);
        // The dollars may be at the venue rather than idle, so the payout is funded the way
        // `drawFloat` funds its own: top up out of the AYC position and book the round-trip friction
        // against the float, which is canon's first stage and the only bucket outside `E_U`.
        _bookFriction(_makeDeliverable(usdcOut));
        usdc.safeTransfer(msg.sender, usdcOut);
    }

    /// @notice Canon's RENT claim (D91, D95, D96): pays `holder` the beta-share fees their G-book
    /// position has earned, out of this currency's `B_U`. Returns the dollars paid, USDC 6 dp.
    /// @dev PERMISSIONLESS AND IT PAYS THE HOLDER, NOT THE CALLER, so a keeper can collect on a
    /// Guarantor's behalf without being able to redirect a cent of it.
    /// @dev PAUSE-GATED AND WITH NO LIFECYCLE GATE (D96), which is the opposite pairing to
    /// `claimFiat` and deliberate in both halves. It is pause-gated because it is a USDC outflow and
    /// the Guardian's stop is exactly a stop on the protocol moving custodied dollars. It carries no
    /// `whenTerminated` and no `notTerminated` because canon makes rent status-invariant: live rent
    /// while the venue quotes, residual rent after it closes.
    /// @dev THE BODY IS `TerminationLib.claimRent`, DELEGATECALLED, and the per-holder arithmetic is
    /// `SSAMMHook.settleRent`'s -- the seam is documented at `rentPerShare` above and at the hook's
    /// own `rentDebtOf`.
    /// @param id The currency whose G-book the rent accrued in.
    /// @param holder The Guarantor to pay.
    /// @return usdcOut The dollars paid, USDC 6 dp.
    function claimRent(bytes32 id, address holder) external whenNotPaused(id) returns (uint256 usdcOut) {
        usdcOut = TerminationLib.claimRent(currencies, id, holder);
        _bookFriction(_makeDeliverable(usdcOut));
        usdc.safeTransfer(holder, usdcOut);
    }

    /// @notice Canon's rule door (D90, canon's `foreclose`): closes a currency whose convertibility
    /// promise has been measurably broken for its whole cure window. Permissionless -- a rule coming
    /// due needs no identity, canon's keeper principle -- and pause-gated, which is canon's own
    /// hardening on this door alone (`vificore:1546`).
    /// @dev IT IS ONE FUNCTION AND IT USED TO BE TWO, AND THE JOIN IS #180's CORRECTION APPLIED
    /// AGAIN. The measurement lived in a separate `checkpointTheta` for one reason: the clock has to
    /// start at a MEASURED breach (R4, 2026-07-28), and a door that measured and then REVERTED would
    /// unwind the checkpoint it had just taken. That is the same mistake `markYield` made -- a
    /// refusal where a report belonged. This door reports instead, so the measuring call commits and
    /// R4 is satisfied by one function rather than two. The eighth function was also a fourth
    /// category in a taxonomy set at three: not a door, not the process, not a claim.
    /// @dev THE THREE ARMS, NONE OF WHICH REVERTS. Theta at or above the floor clears any standing
    /// checkpoint -- canon's backfill cancelling a pending foreclosure -- and returns `Sound`. A
    /// breach with nothing on record starts the clock and returns `Checkpointed`. A breach whose
    /// record has aged past the grace window, net of paused time, closes the venue. In between it
    /// returns `Curing`, which is the issuer's window and not a refusal of the caller.
    /// @dev IDEMPOTENT ON EVERY ARM, which is what makes it safe to poll. A second call inside the
    /// window re-reads theta and changes nothing; a second call after the close is refused by
    /// `notTerminated`, like every other door.
    /// @dev THE OUTCOME IS A RETURN VALUE AND NOT AN EVENT, and the trade is deliberate. An event
    /// costs a declaration in the admitted surface plus emit sites, against a margin the claims
    /// still have to fit inside; the terminal arm already emits `Terminated`, and the other three
    /// are readable from `thetaBreachedAtOf(id)`, a public getter, at any block. So what is missing
    /// is a log of the MOMENT rather than the fact -- the same gap #186 tracks for the shortfall,
    /// and it belongs there rather than being solved twice in two different shapes.
    /// @dev IT REFUSES A CALL TAKEN INSIDE A v4 LOCK, which is the one hole the door had: theta's
    /// denominator reads `Y_F` off the vpAMM's live price, so a swap inside a lock lifts theta for
    /// the length of that transaction, and a momentary read cleared a standing record a moment
    /// before it unwound. Outside a lock a holder who really moved fiat into the pool keeps it
    /// there, which IS the improvement theta measures, so the cure arm keeps its canon shape (R4)
    /// and only the flash read is refused.
    /// @dev IT MARKS FIRST ON THE TERMINAL ARM, through `_runTermination` (D98).
    /// @param id The VFE whose promise came due.
    /// @return outcome Which arm ran: `Sound`, `Checkpointed`, `Curing` or `Closed`.
    /// @return vaultTake The dollars the Vault's share collapsed to the float on `Closed`, else zero.
    function enforceTermination(bytes32 id)
        external
        notTerminated(id)
        whenNotPaused(id)
        notMidLock
        returns (ThetaOutcome outcome, uint256 vaultTake)
    {
        uint256 breachedAt = thetaBreachedAtOf[id];

        // ARM 1: the promise holds. A standing record is cleared outright, toll included -- a cure
        // ends the window rather than pausing it, so the next breach starts a fresh one.
        if (theta(id) >= thetaMinOf[id]) {
            if (breachedAt != 0) {
                thetaBreachedAtOf[id] = 0;
                pausedForOf[id] = 0;
                pauseStartedAtOf[id] = 0;
            }
            return (ThetaOutcome.Sound, 0);
        }

        // ARM 2: broken, and nobody has said so yet. The clock starts HERE, at a measurement this
        // call commits. A pause already running is re-based to now, so the part of it that overlaps
        // this window tolls while the time before the breach does not.
        if (breachedAt == 0) {
            thetaBreachedAtOf[id] = block.timestamp;
            pausedForOf[id] = 0;
            pauseStartedAtOf[id] = block.timestamp < pausedUntilOf[id] ? block.timestamp : 0;
            return (ThetaOutcome.Checkpointed, 0);
        }

        // ARM 3: broken, on record, and still inside the cure period. The settle runs first so a
        // pause window that ended since the last one is counted before the comparison -- and it can
        // only be a FINISHED window, since `whenNotPaused` refuses this call while one is running.
        _settlePause(id);
        if (block.timestamp - breachedAt - pausedForOf[id] < i_graceWindow) return (ThetaOutcome.Curing, 0);

        return (ThetaOutcome.Closed, _runTermination(id));
    }

    /// @notice Canon's collateral door, which has no entry point of its own (D93): the
    /// forced-realization stage of the mark's negative branch closes a VFE the raise could not
    /// cover. Fired from `realizeForLoss`, once per entry, after the sweep.
    /// @dev IT SKIPS, IT NEVER REVERTS, and that is the whole reason it is shaped as conditions
    /// rather than guards. It runs inside a registry-wide sweep: a door that reverted because ONE
    /// entry was not due would unwind the raise for every other. So each half of the old external
    /// guard becomes a `return`.
    /// @dev IT READS `_impairmentResidual` DIRECTLY AND NEVER `_realizationNeed`, which is the
    /// same arithmetic with two reverts in it (`ForcedRealizationNotRequired`, `NoLiquidCapacity`).
    /// Both fire in states this is called from -- the sweep moves the very inequality they test --
    /// so calling `_realizationShare` here, as an earlier draft of the plan did, would revert the
    /// whole raise at exactly the boundary the door exists for.
    /// @dev BOTH ARMS OF CANON'S PREDICATE SURVIVE THE MOVE. A VFE closes when its pro-rata share
    /// of the post-claim residual exceeds its own liquid capacity -- "must dip past its liquid
    /// capacity into the `Delta^max_R` reserve" (`:429`) -- and, separately, when the whole live
    /// registry is drained flat, where no share can be published at all and the old door's
    /// zero-capacity arm answered instead.
    /// @dev IT DOES NOT MARK. The raise it fires from has already written down what it realized
    /// through `absorbStage(..., HubUsd)`, and a mark here would refuse for the reason
    /// `declareTermination`'s docblock gives. What the raise does NOT book is the rest of the
    /// impairment; see `maxDraw`, which is what stops the float leaving with it.
    /// @param id The VFE the raise has just been unable to cover.
    /// @dev THE COLLATERAL ARM IS PERMISSIONLESS, and canon is the reason rather than a missing
    /// gate. `:429`: execution of this stage is "**mandatory and unvetoable** (keeper/Allocator
    /// mechanics): the stage exists to protect senior claimants, and seniority is not
    /// discretionary". A role gate on this arm would make the protection revocable by that
    /// role's holder. The governance arm the body checks first is a second door beside this
    /// one, not a gate in front of it. What keeps this arm safe is the guard, not a role:
    /// nothing below can be reached while the VFE is still a functioning venue.
    /// @dev THE GUARD IS CANON'S PRO-RATA PREDICATE, AND NOTHING WEAKER. Canon's trigger is a
    /// VFE that "must dip past its liquid
    /// capacity into the `Delta^max_R` reserve" (`:429`); what it is ASKED to raise is stage 3a's
    /// apportionment across EVERY live VFE's liquid capacity, and what it CAN raise is the gauge
    /// `z* + r*` (`:774`). Both are built now — `realizationShare(id)` and `liquidCapacity(id)` —
    /// so this reads them rather than re-deriving either, which is what keeps the driver, the
    /// view and this door on one formula.
    /// @dev THE SUPERSEDED GUARD, `Math.ceilDiv(residualDepth(id) + Z_R, USDC_TO_WAD)`, WAS WRONG
    /// IN TWO DIRECTIONS AT ONCE, which is why replacing it corrected the bound rather than
    /// loosening it. It weighed one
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
    /// apportioned against, so this door's cost is linear in the registry rather than constant.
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
    /// @dev THE GAUGE FLOORS AND THIS DOOR DOES NOT CEIL, WHICH IS PART OF CONSUMING IT. The
    /// superseded guard rounded its own capacity UP so that a marginal termination was refused
    /// rather than authorized. `liquidCapacity` floors instead — it is a quantity stage 3a DEMANDS, and
    /// over-stating it asks a VFE for dollars P8 cannot deliver — and `realizationShare` floors
    /// the share off the same figures. Two rounding conventions inside one comparison is how the
    /// two sides drift, so the door takes the gauge's whole.
    /// @dev THE TWO HALVES ANSWER SEPARATELY, AND NEITHER ANSWERS WITH A REVERT ANY MORE. The
    /// first is the raise's own refusal, `ForcedRealizationNotRequired`, the exact complement of
    /// `markYield`'s reported shortfall -- same `residual`, same `vaultClaim`, opposite side of the
    /// same boundary. The second, "still a functioning venue", is now a skip: it had
    /// one thrower, the retired external door, and an internal door inside a registry sweep cannot
    /// carry an error without unwinding the raise for every other entry. What it said is readable
    /// in `realizationShare(id)` against `liquidCapacity(id)`, which is where the tests now assert
    /// the boundary.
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
    /// closed; it cannot manufacture one. Closing it properly means a role gate on this
    /// entrypoint, which `VifiGovernance` could hold but `bindMetaVifi` does not map, or a vpAMM
    /// hook — a decision above this contract.
    function _forceTermination(bytes32 id) internal {
        if (currencies[id].terminated) return;

        (uint256 residual, uint256 vaultClaim) = _impairmentResidual();
        if (residual <= vaultClaim) return;

        uint256 capacity = liquidCapacity(id);
        uint256 total = liquidCapacityTotal();
        // Drained flat: the denominator is gone, so canon's predicate is true everywhere at once.
        if (total != 0 && Math.mulDiv(residual - vaultClaim, capacity, total) <= capacity) return;

        _runTermination(id);
    }

    /// @notice Canon's Theorem 2 touch, behind the one entry every door funnels through (D92).
    /// @dev THE DOORS DECIDE, THIS EXECUTES, AND THE SPLIT IS WHAT KEEPS THE WRITE-BACK SINGULAR.
    /// `TerminationLib.terminate` returns the new float rather than writing it -- Solidity takes a
    /// storage pointer only to a reference type, so `aU`, a bare `uint256`, cannot be passed as
    /// one -- and the library's own header names the failure mode: "a dropped return compiles,
    /// type-checks, and silently strands the whole vault take." Three doors calling the library
    /// directly would be three copies of that assignment, each able to lose the Vault's entire
    /// share without reverting. Here it is written exactly once, and
    /// `test_runTermination_writesBackTheVaultTake` fails the moment it is dropped.
    /// @dev IT ALSO BUYS BYTES, which matters against 2,799 of margin: the library call takes six
    /// arguments and returns two, and that call site is emitted once rather than per door.
    /// @dev IT DOES NOT MARK, AND THE REASON IS THE COLLATERAL DOOR (D98 as corrected). Canon puts
    /// a final mark ahead of the rate lock (`core-maths.md:859`), but `markYield` REFUSES with
    /// a shortfall whenever the residual outruns the Vault claim, and escalates into the raise
    /// rather than refusing (#180). That is what lets the mark sit ahead of the lock at EVERY door,
    /// including the collateral one: before it, a mark here reverted exactly when that door was
    /// open -- measured at the time, 14 passed and 39 failed in `test/Termination.t.sol`, every
    /// failure that refusal -- because the door's precondition and the mark's refusal were the same
    /// inequality read from the same `WaterfallLib.impairmentResidual`.
    /// @dev `dMark(id)` IS READ HERE because `pR` and `rho` are this contract's ABI, not the
    /// library's.
    /// @param id The VFE the calling door decided to close.
    /// @return vaultTake The dollars the Vault's share collapsed to the float, USDC 6 dp.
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
    /// which is the pro-rata gauge `realizeForLoss` applies — not to what termination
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
    /// @dev THE UNWIND IS `AirlockLib.pullVpamm`, NOT A SWAP AND NOT A ROUTE. Proportional removal
    /// preserves `k` and `rho` (Step 2, `:862`), which is precisely what makes "realize at
    /// mark" true; an unbalanced dump "would move `rho` and realize below mark". `AirlockLib.pullVpamm`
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
    /// not a reserve but the residue of three floors — `AirlockLib.pullVpamm`'s two legs and `P_R`'s own —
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
    function _runTermination(bytes32 id) internal returns (uint256 vaultTake) {
        // === CANON'S FINAL MARK, AHEAD OF THE LOCK (`core-maths.md:859`), AT EVERY DOOR (D98 as
        // amended by #180). It is the LIBRARY call and not `markYield`: the ledger absorbs what it
        // can and reports the rest, and the report is dropped here on purpose. Stage 3 is either
        // already running -- the collateral door fires from inside the raise -- or it is the
        // caller's next move; escalating from here would re-enter the raise that is closing this
        // very entry.
        //
        // THE DROPPED REPORT LEAVES NO LOG, WHICH IS #186. The FACT survives: `maxDraw() < aU` is
        // exactly `residual > 0`, and `M_U - value(AUM)` reads off public getters at any block. What
        // is missing is a record of the MOMENT a door closed over a known shortfall, and the field
        // does not belong on `Terminated` -- that event is per-currency while the number is
        // registry-wide, so one sweep would emit the same fact once per closed entry.
        //
        // AND THE MARK IS PER ENTRY, WHICH IS QUADRATIC IN THE REGISTRY (#185): a sweep closing `n`
        // currencies runs `n` marks, each enumerating every VFE through a Newton solve and a pool
        // read. Not reachable at this registry's size, and hoisting it changes what this function
        // guarantees on its own, so it is scoped there rather than folded in here.
        (, aU,) = WaterfallLib.markYield(currencies, currencyIds, aycMarked, aU, tU, usdc, adapter);
        Currency storage c = _currency(id);
        (vaultTake, aU) = TerminationLib.terminate(
            poolManager, positionManager, c, id, aU, CoreLib.pR(c) + CoreLib.rho(poolManager, c)
        );
    }

    /// @dev The VARQ mint leg's own math: `usdcIn` dollars mint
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
        (uint256 alphaShare, uint256 betaShare, uint256 shareSupply) = _splitFee(c, fee);

        c.qU += alphaShare; // Q_U' = Q_U + alpha*Delta^in_U*gamma
        c.bU += betaShare; // B_U' = B_U + beta*Delta^in_U*gamma
        _accrueRent(id, betaShare, shareSupply); // and the same dollars, per unit of S_G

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
    /// between `createCurrency` and `seedCurrencyStableLeg`, and any that never gets seeded at all —
    /// would accrue rent to a book with no holder: `B_U` is claimed by `S_G` alone (`:686`), so
    /// those dollars would be claimable by nobody while still counting against the escrow.
    /// @dev IT READS THE HOOK NAMED BY THE ENTRY'S OWN `ssammKey`, and that address is not
    /// trusted input: `registerCurrency` refuses a key whose hook does not certify itself as
    /// the one pricing that exact pool, and refuses a zero hook by name, so by the time an
    /// entry exists this call reaches a bound `SSAMMHook` and nothing else.
    function _splitFee(Currency storage c, uint256 fee)
        internal
        view
        returns (uint256 alphaShare, uint256 betaShare, uint256 shareSupply)
    {
        return CoreLib.splitFee(c, fee);
    }

    /// @dev Canon's rent accrual (`core-maths.md:545`): the beta-share this fee just booked to `B_U`
    /// becomes rent per unit of `S_G`, so a Guarantor's claim is `g_i * a_B - d_i` whatever order
    /// they joined in.
    /// @dev IT COSTS ONE SSTORE AND NO NEW EXTERNAL CALL, because `_splitFee` already reads
    /// `totalShares()` on this path to decide whether beta folds into alpha, and hands the figure
    /// over rather than making this read it again.
    /// @dev `shareSupply` CANNOT BE ZERO WHERE THIS RUNS, and the implication is `_splitFee`'s: at
    /// zero shares the whole fee is alpha, so `betaShare` is zero and the caller does not get here.
    /// @dev THE LAZY SHAPE IS CHEAPER AND WRONG, AND IT IS THE ONE A LATER READER WILL REACH FOR.
    /// It is tempting to drop this write, leave `bU` to accrue alone, and catch the accumulator up
    /// at CLAIM time from `bU` and a checkpoint -- which costs nothing on the fee path at all. It
    /// misattributes: rent that accrued before a share change would be split across the share set
    /// AFTER it, so a Guarantor who minted late collects from one who was there, and one who burnt
    /// early pays for it. The accumulator exists precisely because `S_G` moves between accruals.
    /// @dev IT ACCUMULATES IN **WAD DOLLARS** PER SHARE, AND THE SCALE IS NOT DECORATION. `betaShare`
    /// is USDC 6 dp -- single-digit millions of raw units for an ordinary fee -- while `S_G` is a
    /// WAD-scale share count, around 2.8e25 in the suite's genesis book. MEASURED: at `1e18` the
    /// quotient `betaShare * 1e18 / shareSupply` floored to ZERO for a 24-dollar fee, so the
    /// accumulator never moved and every claim paid nothing. Widening the numerator to WAD dollars
    /// first buys the twelve digits that makes the ratio representable.
    /// @dev THE DENOMINATOR INCLUDES THE DEAD ROW, AND THAT IS A KNOWN, BOUNDED LEAK. `totalShares`
    /// carries the 1000 wei-shares `SSAMMHook._mint` locks at `address(0)` on the first deposit (its
    /// `MINIMUM_LIQUIDITY`), and nobody can ever claim that row — `claimRent(id, address(0))` cannot
    /// pay it, since USDC itself refuses a transfer to the zero address — so its slice of every
    /// accrual stays in `B_U` rather than reaching a Guarantor. The slice is `betaShare * 1000 /
    /// S_G` raw units, which reaches even ONE raw unit only where a single fee exceeds a thousandth
    /// of the share supply: at the suite's genesis book (`S_G` ~2.8e25) that is a fee of ~2.8e22
    /// USDC, and the leak on a real fee there is 3.6e-23 of it. IT IS A SMALL BOOK THAT WOULD MAKE
    /// IT BITE, not a large one — a book of 2000 wei-shares would strand half the rent — and the
    /// reason that state does not arise is that the first deposit is the Issuer's genesis seeding
    /// through `createCurrency`, sized by governance, not a dust pool anyone can open. THE FIX, if a
    /// deployment ever seeds small enough to care: subtract `MINIMUM_LIQUIDITY` from `shareSupply`
    /// here once the book is seeded, which costs one subtraction on this path and nothing anywhere
    /// else, because the dead row is the only holder the accumulator is not accruing FOR.
    function _accrueRent(bytes32 id, uint256 betaShare, uint256 shareSupply) internal {
        CoreLib.accrueRent(rentPerShare, id, betaShare, shareSupply);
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
        uint256 deltaU = usdcIn * USDC_TO_WAD;
        ftOut = Math.mulDiv(deltaU, rate, 1e18); // Delta_F = Delta_U * O_R, unscaled at every lambda
        rtOut = _fundedR(c, deltaU, _lambda(c, rate)); // Delta_R = Delta_U * lambda, inside I2's budget

        c.sU += usdcIn;
        c.zR += rtOut;
        c.zF += ftOut;

        c.ft.mint(address(this), ftOut);
        c.rt.mint(address(this), rtOut);
    }

    /// @dev Canon's VARQ redeem leg (`core-maths.md:347`). Body in `CoreLib.burn`, shared with
    /// `AirlockLib`'s P8 exercise; the reasoning about which ledgers it may and may not touch is
    /// there with it.
    function _burn(Currency storage c, uint256 ftAmount, uint256 rtAmount) internal {
        CoreLib.burn(c, ftAmount, rtAmount);
    }

    /// @dev FRE-PI's P step for every operation that moves R: canon's R-location invariant
    /// `S_R = X_R + Z_R` (`core-maths.md:150`). Body in `CoreLib.assertRLocation`, shared with
    /// `AirlockLib`'s two depth passages -- five mutating bodies across two files, one predicate.
    function _assertRLocation(Currency storage c) internal view {
        CoreLib.assertRLocation(poolManager, c);
    }

    /// @dev THE POSITION'S PRICE FRAME. Body in `CoreLib.priceFrame`, which is the ONE source all
    /// five of its consumers now read -- `_positionAmounts` and `_marks` here, and the genesis
    /// mint, the balanced push and the balanced pull in `AirlockLib`. There is one answer to "what
    /// frame is this position marked in", and one place it is written.
    function _priceFrame(PoolKey memory key)
        internal
        view
        returns (PoolId pid, int24 lower, int24 upper, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96)
    {
        return CoreLib.priceFrame(poolManager, key);
    }

    /// @dev THE POSITION'S OWN READ. Body in `CoreLib.positionAmounts`, shared with `AirlockLib`;
    /// the account of the eight returns, and of why the read is always off LIQUIDITY and never off
    /// a token balance, is there with it.
    function _positionAmounts(Currency storage c)
        internal
        view
        returns (uint256 xR, uint256 yF, PoolId pid, int24 lower, int24 upper, uint128 liq, uint256 f0, uint256 f1)
    {
        return CoreLib.positionAmounts(poolManager, positionManager, c);
    }

    /// @dev The vpAMM's own reserves `(X_R, Y_F)` for a registered currency, WAD, principal only.
    /// Body in `CoreLib.reserves`. It stays reachable from here rather than being delegatecalled
    /// because `contraction` reads it on the hot path -- moving it measured at +3,288 gas per exit.
    function _reserves(Currency storage c) internal view returns (uint256 xR, uint256 yF) {
        return CoreLib.reserves(poolManager, positionManager, c);
    }

    /// @dev Canon's P6 effect. Body in `CoreLib.deployToHeadroom`, shared with
    /// `AirlockLib.deployHubToHeadroom`; THE BOUND LIVES IN THE CALLERS, as it always did.
    function _deployToHeadroom(Currency storage c, uint256 d) internal {
        CoreLib.deployToHeadroom(c, d);
    }

    /// @dev Books what a venue round trip kept, against the float. `A_U` is the first stage
    /// of canon's own impairment waterfall (§5.5, `core-maths.md:425`), and putting the
    /// dollars to work is the float's decision, so the float is what carries the cost of it.
    /// @dev IT REFUSES RATHER THAN REACHING PAST `A_U`. Once the float is exhausted the only
    /// bucket left to absorb a shortfall is a currency's escrow, and moving a loss onto
    /// `S_U` is the seniority waterfall this POC does not build -- the same posture the
    /// yield mark takes on an impairment. A revert here is a refusal to mis-book, not a
    /// missing feature.
    /// @dev CHARGED TO THE UNRESERVED FLOAT. Friction is a cost of moving dollars, not a claim
    /// anyone holds, so it cannot come out of a slice already committed to a redeemer. Note the
    /// ordering this creates inside `drawFloat`: the reservation is released FIRST, so a draw
    /// that empties its own reservation leaves the friction to fall on free float -- and a draw
    /// with no free float behind it is refused by name rather than quietly eating the queue's.
    function _bookFriction(uint256 friction) internal {
        if (friction == 0) return;
        uint256 free = unreservedFloat();
        if (friction > free) revert FrictionExceedsFloat(friction, free);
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
    /// @dev RENAMED FROM `_fund`, because `vifiUSDC` has an unrelated `_fund` of its own -- the
    /// delay rule's top-up, which commits float to a short epoch. This one is the venue unwind:
    /// it makes `A_U` DELIVERABLE by pulling dollars back out of the AYC adapter, which is
    /// canon's own framing ("AYC liquidation's role at assembly is making `A_U` deliverable").
    /// Two functions with one name across the boundary is a footgun for whoever edits next.
    function _makeDeliverable(uint256 amount) internal returns (uint256 friction) {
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
    /// over-reported by exactly the genesis buffer before that, not because `aU`
    /// was the wrong thing to return, but because committed capital was sitting in `aU`.
    /// `registerCurrency` now moves that buffer into the currency's `hU`, and canon's
    /// access invariant (`core-maths.md:423`) — value committed to a VFE returns to the
    /// float solely via `H_U -> A_U` — makes `pullFromHub` the only way back. The ceiling
    /// became correct by the bucket leaving, which is the argument for fixing a ledger
    /// rather than a getter.
    /// @dev AND IT IS NOW BOUNDED BY CUSTODY, WHICH IS THE HALF `aU` ALONE COULD NOT SAY. The float
    /// is a ledger; whether the dollars behind it are still there is not a ledger question. Canon's
    /// singleton bound is `M_U <= value(AUM)` (`core-maths.md:154`), and when it is violated the
    /// shortfall belongs to the junior claim FIRST -- `A_U` is stage 1 of the Vault claim
    /// (`:429`), ahead of every escrow bucket. So the ceiling is the float less the unbooked
    /// residual: exactly what `markYield`'s stage 2 would take off `aU` if it ran in this block.
    /// @dev IT IS A READ-TIME CLAMP AND NOT A WRITE, which is what makes it safe to apply before
    /// the mark rather than instead of it. `markYield` still writes the float down permanently;
    /// this only refuses to hand out dollars the mark has not caught up with yet. A venue that
    /// recovers lifts the ceiling again by itself, where a write would have destroyed the float.
    /// @dev THE RACE IT CLOSES IS TERMINATION'S, AND IT IS MEASURED (D98). The touch ends
    /// `aU += vaultTake` while the impairment that opened the collateral door is still unbooked --
    /// the raise writes down only what it RAISED, and `markYield` refuses past the Vault claim. In
    /// the audited state the float came out of the close at 51,570.63 against custody of 11,064.63,
    /// so an LP withdrawing first took every dollar and left the senior escrow standing behind
    /// nothing. Same state, same two calls, opposite seniority outcome, decided by transaction
    /// order. With this bound the ceiling is 552.63 whichever lands first.
    /// @dev IT SWEEPS THE REGISTRY, so `drawFloat` and `registerCurrency` now pay a linear read
    /// where they paid an SLOAD. Both are rare and both are the paths that must not over-hand the
    /// float; the swap paths do not call it.
    /// @dev WHAT IT IS NOT IS A SOLVENCY CHECK ON THE WHOLE PROTOCOL. It bounds the FLOAT against
    /// the shortfall, not the escrow: past `aU` the same residual is the escrow's to absorb through
    /// the stages, and this getter has nothing to say about that.
    function maxDraw() public view returns (uint256) {
        uint256 float = aU;
        (uint256 residual,) = _impairmentResidual();
        return residual >= float ? 0 : float - residual;
    }

    /// @notice What a NON-VAULT consumer may take out of the float: `A_U - A^res_U`, USDC 6 dp.
    /// @dev THIS IS THE ONE `maxDraw()` IS NOT. `maxDraw()` is `vifiUSDC`'s ceiling and is the
    /// whole float on purpose, because the reserved slice is reserved FOR it. Everything else --
    /// booked friction, a manager fee accrual, a fresh reservation -- bounds here instead.
    /// @dev IT IS ALSO DEFINITION 16's FLOAT TERM. Canon measures the recall need as
    /// `D_E = max(0, Ohat_E - A_U)`; with a reservation live that `A_U` is this number, or the
    /// planner counts dollars that are already owed to a burned share as available to source
    /// against.
    function unreservedFloat() public view returns (uint256) {
        return aU - aResU;
    }

    /// @notice The buffer floor, USDC 6 dp: the slice of the float no DEPLOYMENT may take.
    /// @dev CANON MAKES THE FLOOR A FUNCTION AND THIS IS ONLY ITS HARDCODED MINIMUM.
    /// `mechanism-mechanics/vault.md` sizes the real floor as `z_q * (net-outflow distribution
    /// over tau_ayc)`, a demand-side quantile the Curator computes OFF-CHAIN, and is explicit
    /// about the split: "the sizing math is a Curator-side (off-chain) computation; the chain
    /// enforces only the hardcoded minimum and the decrease limit". The minimum is 1% of vault
    /// NAV (`vault.md:109`, `governance.md:142`, OQ-4).
    /// @dev THE SETTABLE CURATOR FLOOR AND ITS 25%-PER-EPOCH DECREASE LIMIT ARE NOT HERE. Both
    /// are Curator-gated and this POC has no RBAC, so a setter would be an unowned lever rather
    /// than a control. What ships is the half that needs no role: the guarantee that no
    /// deployment can take the float below the hardcoded minimum whatever the Curator later
    /// sets. When the role arrives the shape is `max(curatorFloor, navL() / 100)`, which keeps
    /// this guarantee underneath it rather than replacing it.
    /// @dev IT READS `navL()`, SO IT INHERITS TWO KNOWN BOUNDS AND THAT IS STATED RATHER THAN
    /// HIDDEN. `navL()` reaches every registered currency's vpAMM mark, so (a) it carries the
    /// #178 spot-price surface -- an outsider who moves a pool moves this floor, in the
    /// direction that lets slightly more deploy or blocks a deploy outright, which #205's door
    /// closes along with every other `navL()` reader; and (b) it panics for a fully-claimed
    /// currency (#187), which now bounds the liveness of the genesis and airlock paths too. The
    /// floor is a backstop and not a solvency check, so neither is a reason to hold it back, but
    /// both are reasons it reads `navL()` rather than a cached figure.
    function bufferFloor() public view returns (uint256) {
        return navL() / BUFFER_FLOOR_DIVISOR;
    }

    /// @notice What a DEPLOYMENT may take out of the float: `A_U - A^res_U - floor`, USDC 6 dp.
    /// @dev CANON'S OWN SENTENCE, IMPLEMENTED LITERALLY: "The floor is one comparison at deploy
    /// time (`A_U - floor` is the deployable float)" (`vault.md`, Layer 2). The reservation is
    /// subtracted as well because the two guard different things and both bind: `A^res_U` is
    /// cash already owed to a burned share, the floor is cash not yet owed to anyone and
    /// deliberately kept that way.
    /// @dev IT SATURATES RATHER THAN REVERTING. A float already under its floor is the ordinary
    /// consequence of redemptions being paid -- `drawFloat` bounds on `maxDraw()` and is
    /// SUPPOSED to be able to empty the float -- so "nothing may deploy right now" is the
    /// correct answer and not an error. Reverting here would turn a routine drawdown into a
    /// bricked genesis path.
    /// @dev THE FLOOR IS NOT ON `maxDraw()` AND THAT DIRECTION IS THE WHOLE POINT. The floor
    /// exists to keep the redemption promise deliverable; applying it to the redemption path
    /// itself would use the guarantee to block what it guarantees. Fees, friction and
    /// reservations bound on `unreservedFloat()` for the same reason -- none of them is a
    /// deployment, and bricking a swap's friction booking on a low float would be a liveness
    /// bug bought for nothing.
    /// @notice v4's settlement callback: runs the one vpAMM swap this core queued.
    /// @dev THE CORE MAKES ITS OWN SWAP CALLS AGAIN, AND THAT IS WHAT MAKES `VpammHook` CHEAP. A
    /// hook is handed the address that called `poolManager.swap`, so with the router swapping,
    /// the hook either trusted the router's own gate or the core had to assert authorization out
    /// of band. Swapping here makes that address the core, so the door's whole test is
    /// `sender == metaVifi`. The core also unlocks, which this callback exists for, but the door
    /// rests on the call rather than the lock.
    /// @dev THE `msg.sender` CHECK IS THE ONLY GUARD THIS NEEDS. v4 calls `unlockCallback` only
    /// on the address that itself called `unlock`, so the decoded params only ever arrive with
    /// values this contract chose.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        return VpammSwapLib.settleSwap(poolManager, data);
    }

    /// @notice Canon Remark 8a's observation gate, per currency: may this currency's marks be
    /// read as clean in this block?
    /// @dev TWO HALVES, BOTH REQUIRED (ruled 2026-09-22). The pool is behind the bound door,
    /// which removes raw outsider swaps entirely; AND no user-routed leg moved it this block,
    /// which the door cannot see, because `expansion` and `contraction` reach the pool as this
    /// contract's own swap. An earlier build answered the first half alone, on the premise that
    /// with the door up no unprivileged move could land. That premise was false -- a user's
    /// `usdcToFiat` moves the pool through the door -- and a door-only gate let a deposit be
    /// bracketed by an expansion and a contraction in one transaction.
    /// @dev THE DOOR IS A LAYER BENEATH THIS GATE, NOT A SUBSTITUTE FOR IT, which canon had
    /// already ruled (Remark 8a). What the door buys is that the second half needs no state on
    /// the hook: every vpAMM swap now runs through this contract, so the record can live here.
    /// @dev THE ENTRY IS CHECKED AGAINST THE BOUND HOOK, NOT TRUSTED. `vpammKey.hooks` is
    /// written by the factory; equality against `vpammHook` is what turns that into a check.
    function marksClean(bytes32 id) external view returns (bool) {
        address bound = vpammHook;
        if (bound == address(0)) return false;
        if (address(_currency(id).vpammKey.hooks) != bound) return false;
        return userMovedAt[id] != block.number;
    }

    /// @notice The same gate over every registered currency: is EVERY mark `nav()` sums clean,
    /// in the per-currency sense -- behind the vpAMM door and unmoved by a user-routed leg this
    /// block?
    /// @dev THE VAULT'S READ, AND THE REASON IT EXISTS ALONGSIDE THE PER-CURRENCY ONE. `vifiUSDC`
    /// holds no currency ids and enumerates nothing -- it prices against `nav()`, a single sum
    /// over every registered currency -- so a per-currency gate is not something it can call.
    /// A deposit is exposed to every term of that sum, so the question it needs answered is
    /// whether any one of them could be moved by an outsider, which is this conjunction.
    /// @dev TERMINATED CURRENCIES ARE SKIPPED, because they no longer contribute a live mark: a
    /// terminated entry's price is locked at `lockedD` and `navL` reads that, not `slot0`. A
    /// currency that has left the sum cannot dirty it.
    /// @dev EMPTY IS CLEAN. With no currency registered, `nav()` is the float alone and the float
    /// has no pool to move. Answering false there would degrade every deposit into a fresh
    /// deployment's first epoch for no reason.
    /// @dev IT LOOPS THE REGISTRY, like `liquidCapacityTotal`, and inherits that function's
    /// bound: gas scales with registered currencies, which Curator registration bounds.
    function marksClean() external view returns (bool) {
        address bound = vpammHook;
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = currencyIds[i];
            Currency storage c = currencies[id];
            if (c.terminated) continue;
            if (bound == address(0) || address(c.vpammKey.hooks) != bound) return false;
            // The half the door cannot see, on the same terms as `marksClean(id)`.
            if (userMovedAt[id] == block.number) return false;
        }
        return true;
    }

    function deployableFloat() public view returns (uint256) {
        uint256 free = unreservedFloat();
        uint256 floor_ = bufferFloor();
        return free > floor_ ? free - floor_ : 0;
    }

    /// @dev The two sides of canon's stage-3 door (`core-maths.md:429`), read together because
    /// they are only meaningful against each other -- `WaterfallLib.impairmentResidual` holds the
    /// body and the derivation of both.
    /// @dev WHAT THE TWO NUMBERS ARE. `residual` is the unbooked LOSS: how far the protocol's
    /// booked claims have drifted above what custody can actually cover since the last mark.
    /// `vaultClaim` is what the Vault can put in front of that loss before stage 3 is reached
    /// at all. Neither is a verdict on its own -- a residual is a trigger only relative to the
    /// claim standing against it, which is why one call returns both.
    /// @dev THE TERMS, NAMED. `booked` is canon's `M_U = A_U + Sum_i E_U(i)` (`:154`) over the
    /// WHOLE registry, terminated entries included, because a closed VFE's claims are still
    /// owed. The LIVE value it is measured against is the core's own idle USDC balance plus
    /// `aycValue()` -- and that second term is a realizable MARK, not a USDC balance: the AYC
    /// position is held in the venue's own asset and priced back through the venue that would
    /// pay it. `residual` is `booked - live` floored at zero, so it is exactly the amount by
    /// which canon's singleton bound `M_U <= value(USDC + AYC)` (`:154`) is violated, and zero
    /// whenever it holds. `vaultClaim` is `A_U + Sum_i (H_U + Q_U + C_U)`: the float singleton
    /// plus the three per-VFE buckets of canon's `A_U -> H_U -> Q_U -> C_U` ladder (`:429`).
    /// `B_U` is deliberately outside it -- Beta is stage 4, strictly past forced realization --
    /// which `WaterfallLib._vaultClaimTotal` argues at the body.
    /// @dev IT STAYS A NAMED READ BECAUSE TWO DOORS ASK THE SAME QUESTION. `terminate` (stage 3b)
    /// and `_realizationNeed` (stage 3a) both refuse with `ForcedRealizationNotRequired` on the
    /// same boundary and carry the same two numbers in the payload; reaching the library twice
    /// with two argument lists would eventually let one door measure a different `M_U` from the
    /// other and the two would disagree about which side of the ladder the protocol is on.
    /// @dev `markYield` DOES NOT CALL IT, AND THAT IS NOT A DRIFT -- the reason is recorded with
    /// the body, in the library.
    function _impairmentResidual() internal view returns (uint256 residual, uint256 vaultClaim) {
        return WaterfallLib.impairmentResidual(currencies, currencyIds, aU, tU, usdc, adapter);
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
    /// THE CLAIM IS INTACT WHEN THE RAISE IS THE ENTRY AND SPENT WHEN THE MARK IS (#180). Called
    /// directly, nothing has absorbed yet and the claim must be subtracted. Reached by escalation,
    /// the mark has already drained the ledger stages, so `vaultClaim` reads near zero and the
    /// demand IS the residual -- the same arithmetic answering a state the mark just changed.
    /// @dev IT REVERTS RATHER THAN RETURNING ZERO, AND THE TWO NAMES ARE THE TWO ENDS OF THE
    /// STAGE. `ForcedRealizationNotRequired` is the collateral door's first half verbatim, and the
    /// inverse of the mark's shortfall -- stages 1 and 2 still cover the loss, so stage 3 is shut. `NoLiquidCapacity` is the far end: every live VFE is at its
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
    /// @notice Which arm of `enforceTermination` ran, returned rather than logged -- see that
    /// function for why. `Sound` is theta at or above the floor, with any standing record cleared;
    /// `Checkpointed` started the clock; `Curing` is a breach still inside its window; `Closed` ran
    /// the touch.
    /// @dev IT IS AN OUTCOME AND NOT A STATUS. A caller reading `Curing` learns what THIS call did,
    /// not what the venue is: the venue's state is `thetaBreachedAtOf(id)` and `theta(id)`, both
    /// public and both readable without sending anything.
    enum ThetaOutcome {
        Sound,
        Checkpointed,
        Curing,
        Closed
    }

    enum VaultStage {
        HubUsd, // H_U -- canon's row `(0,0,0,0,-y | 0,-y)`
        AlphaFees, // Q_U -- canon's row `(0,0,-y,0,0 | 0,-y)`
        Purse // C_U -- canon's row `(-y,0,0,0,0 | -y,-y)`, an `S_U` decrement, since C_U derives
    }

    /// @notice Recognizes what the AYC position has earned since the last mark, crediting it
    /// to each currency's convergence purse. Permissionless: it moves value in one direction
    /// only, toward the vault.
    /// @dev THE BODY IS `WaterfallLib.markYield`, DELEGATECALLED. Canon's P4 credit, the signed
    /// mark, and the two loss stages this POC implements all moved there for EIP-170 headroom,
    /// and the whole derivation moved with them rather than being restated here.
    /// @dev THE `aU` WRITE-BACK IS THE POINT OF THIS SHAPE AND ITS ONLY HAZARD. Solidity takes a
    /// storage pointer only to a reference type, so the float -- a bare `uint256` -- cannot be
    /// passed as one: the library returns the new figure and this line is what writes it. Dropping
    /// the second return would compile and type-check while silently stopping stage 2's float
    /// write-down, which is why `Impairment.t.sol` asserts the decrement rather than only the
    /// residual.
    /// @dev IT MAY NOW UNWIND POSITION DEPTH, SO A KEEPER CANNOT ASSUME A CHEAP CALL (#180). When
    /// the ledger stages cannot carry the loss this escalates into the raise, which enumerates the
    /// registry with a Newton solve and a pool call per VFE, and can close currencies. It creates no
    /// new authority -- `realizeForLoss` is permissionless and already unwinds, so anyone could do
    /// exactly this in one more transaction -- and canon calls the stage "mandatory and unvetoable
    /// (keeper/Allocator mechanics)" (`core-maths.md:429`). What changed is the COST of a call that
    /// used to touch ledgers only, and the state it can leave behind.
    /// @dev A NON-ZERO REMAINDER PAST STAGE 3 IS A SOLVENCY STATEMENT, NOT A TRANSIENT. When the
    /// raise cannot cover the shortfall either, what is left is past the whole Vault claim and past
    /// every gauge the registry can raise: canon hands it to stage 4 (Beta, `B_U`) and then stage 5
    /// (the fiat write-down), neither of which this build has (#184). So it is reported -- through
    /// `Realized`'s `unmet` and the gap `M_U - value(AUM)` that stays open -- and calling this again
    /// will not move it. The float is already refused by `maxDraw`'s custody bound while it stands.
    function markYield() external returns (uint256 y) {
        uint256 shortfall;
        (y, aU, shortfall) = WaterfallLib.markYield(currencies, currencyIds, aycMarked, aU, tU, usdc, adapter);
        // === AND STAGE 3 RUNS HERE, IN THE SAME TRANSACTION (#180). The library has taken what the
        // ledger could take and told us what it could not; the raise is the handler, and it is one
        // internal call away. What used to happen instead was a revert, which threw the absorption
        // away and left the impairment unbooked until a keeper found `realizeForLoss` and then came
        // back to mark again.
        if (shortfall != 0) _raise();
    }

    /// @notice Canon's rent accumulator `a_B` for `id`, which `SSAMMHook` reads before it moves a
    /// share balance. Zero for a currency that has never accrued beta-share fees.
    /// @dev THE ONLY THING THE HOOK ASKS THIS CONTRACT FOR, and a `view`: the writes it drives are
    /// all in the hook's own storage, so the liquidity path pays one staticcall and no cross-contract
    /// write.
    function rentIndex(bytes32 id) external view returns (uint256) {
        return rentPerShare[id];
    }

    /// @notice Canon's theta for one currency, WAD: the rwa depth an exiting holder can actually
    /// reach, over the claim that may come at it. Below `theta_min` the convertibility promise is
    /// broken, and the first `enforceTermination` call to see that starts the cure window.
    /// @dev THE BODY IS `TerminationLib.theta`, DELEGATECALLED, and the whole derivation -- which
    /// leg is the numerator, why `W_F` and not the supply, and why a currency with nothing
    /// circulating answers with the maximum -- is there with it. It moved for EIP-170 headroom, the
    /// lever this milestone's plan names for exactly this: measured at 291 bytes of `MetaVifi`,
    /// against a margin the claim paths still have to fit inside.
    function theta(bytes32 id) public view returns (uint256) {
        return TerminationLib.theta(currencies, poolManager, positionManager, id);
    }

    /// @notice What the core's AYC position is realizably worth, USDC 6 dp -- zero when no venue
    /// is bound.
    /// @dev Body in `CoreLib.aycValue`, shared with `WaterfallLib`, which cannot read the `adapter`
    /// slot for itself and takes the venue as an argument. The asset-side reasoning -- that this is
    /// the second term of canon's singleton bound (`core-maths.md:154`), a realizable preview
    /// rounded DOWN and never a cost basis, and why unbound is zero rather than a revert -- is
    /// there with the body.
    function aycValue() public view returns (uint256) {
        return CoreLib.aycValue(adapter);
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
    /// contract states anywhere. Same reasoning puts `rho(id)` in `_rho`: `V_R` is one
    /// function, not two that happen to look alike. The locals carry canon's own symbols,
    /// `_rho` taking the leading underscore because `rho` is a function on this contract. That is also why the parked marks live
    /// in here rather than in `navL()`'s loop body -- computing them out there would take a
    /// second `D`.
    /// @dev The parked marks are taken off the entry's LEDGERS, `c.zF` and `c.zR`, never
    /// off `ft.balanceOf(address(this))`. A balance-fed mark is one donation away from
    /// inflating what `vifiUSDC` reports as its assets, which is the whole reason the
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
    /// @dev `PoolManager.donate` IS PERMISSIONLESS AND CANNOT INFLATE THIS NUMBER, which is
    /// worth writing down because the `unchecked` above invites the opposite reading. The
    /// bound, and then why the arithmetic holds; all four pinned in `test/PositionFees.t.sol`.
    ///
    /// THE BOUND. This function IS v4's own credit, not an estimate of it: the expression is
    /// `Position.update`'s operand for operand — same `feeGrowthInside - feeGrowthInsideLast`,
    /// same `uint128` liquidity, same `Q128`, same `unchecked`
    /// (`lib/v4-core/src/libraries/Position.sol:92-97`). So whatever it reports is what the
    /// pool would pay on a zero-delta `modifyLiquidity`, i.e. claimable by construction, and a
    /// donation moves it only by moving v4's credit. `donate` raises global growth by
    /// `D * Q128 / L` (`Pool.sol:474`), so a position holding `liq` of the pool's `L` reads
    /// back `owed = D * liq / L <= D`: a ceiling in tokens the donor actually transferred in.
    ///   1. The multiply cannot overflow BY TYPE. `FullMath.mulDiv` reverts past `2^256` via
    ///      `require(denominator > prod1)` (`FullMath.sol:31`), and here `prod1` is
    ///      `floor(a*b / 2^256)` with `a` a `uint256` and `b` a `uint128` — so `a*b < 2^384`
    ///      and `prod1 < 2^128`, which is the denominator. That require cannot fire.
    ///   2. The subtraction cannot wrap INTO a large number. Both boundary ticks are the
    ///      full-range extremes, which the price can never leave, so their `feeGrowthOutside`
    ///      is frozen at the mint and `feeGrowthInside` only rises.
    ///   3. Its OWN wrap is intended, which is why the `unchecked` must stay. v4 says so at
    ///      `Position.sol:91` — "overflow in the subtraction of fee growth is expected" — and
    ///      a checked subtraction would revert `navL()` on a rolled-over pool that v4 would
    ///      pay out of. Driven over a real `2^256` boundary in
    ///      `test_feesOwed_recoversTheTrueDeltaAcrossAnAccumulatorWrap`.
    /// No bound is added on `owed0`/`owed1` for that reason: a guard on a state no call can
    /// reach is dead code that reads as a live threat model (AGENTS.md section 11).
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
        // === A FULLY-CLAIMED ENTRY CONTRIBUTES ZERO, RATHER THAN TAKING THE REGISTRY DOWN (#187).
        // The senior claim burns R against fiat until both reach zero together, which is the NORMAL
        // terminal state of a collected VFE rather than an edge case. `pR` is `S_F/S_R` and OZ's
        // `mulDiv` panics on a zero denominator, so without this line one emptied currency panics
        // `navL()` for the whole registry -- and `navL()` is what the vifiUSDC strategy reports as
        // its share price.
        //
        // THE ANSWER IS ZERO BY CONSTRUCTION AND NOT BY LUCK. With no R in existence the pool holds
        // none and the parked book is empty, so every numerator below is already zero; what is
        // undefined is only the rate they would have been divided by.
        //
        // THE CHOICE #187 ASKS FOR, RECORDED: the callers stop asking rather than `pR` inventing an
        // answer, and `CoreLib.rr`'s `type(uint256).max` sentinel does NOT transfer here. `rr` gets
        // away with it because its one consumer never divides by it -- `convertExcessHeadroom`
        // compares `S_U` against `RR^max * S_R`, well defined at zero. Every consumer of `pR` does
        // arithmetic with it, and the first settles it: `dMark` is `pR + rho`, so the sentinel
        // OVERFLOWS. It would not avoid the revert, it would turn panic `0x12` into panic `0x11` and
        // move the failure a frame further from its cause. A rate of zero is no better in the other
        // direction: `dMark` would read `rho`, quietly stop equalling the lock, and `liquidCapacity`
        // would return zero where it should have shouted. So the honest answer -- "this currency has
        // no supply to have a ratio of" -- stays, `pR` and `dMark` keep reverting there, and what a
        // settled currency was worth is its own `lockedD`.
        //
        // DO NOT SAVE THESE BYTES. This branch is 121 B and it is the best-value 121 B in the claim
        // path: without it one fully-claimed currency panics `navL()` for the entire registry, and
        // `navL()` is the sum `nav()` projects and vifiUSDC prices every share against -- for every
        // currency at once, permanently. Nor is the
        // neighbouring `dMark(id)` call worth inlining to reuse the supply this line reads: MEASURED
        // at +125 B under viaIR, because the optimizer shares the getter better than a copy.
        //
        // AND THE MEASUREMENT DOES NOT RETIRE IT, WHICH IS THE PART TO READ BEFORE TOUCHING THIS.
        // Driving a currency to full collection -- unseeded book, holder and issuer both claiming
        // everything they hold -- bottoms out at 219 wei of fiat and 2 of R left as protocol-held
        // dust, so `pR` still has a denominator and this branch is not entered. That shows the panic
        // is unreachable DOWN THAT PATH; it is not a proof that `S_R` cannot reach zero, and what
        // saves it is arithmetic residue rather than a designed floor. AGENTS.md section 11 admits a
        // guard where a call can plausibly succeed while violating it, and the burden here sits with
        // the blast radius: removing this needs a PROOF that `S_R` cannot reach zero, not the
        // absence of a measurement showing that it can.
        if (c.rt.totalSupply() == 0) return (0, 0);
        uint256 _rho = CoreLib.rho(poolManager, c);
        uint256 D = CoreLib.pR(c) + _rho;
        position = Math.mulDiv(rtAmt, _rho, D) + Math.mulDiv(ftAmt, 1e18, D);
        parked = Math.mulDiv(c.zR, _rho, D) + Math.mulDiv(c.zF, 1e18, D);
    }

    /// @dev `C_U = S_U - S_R` for one entry. The body and the whole argument for it -- why a
    /// negative `C_U` is insolvency rather than dust, why flooring `S_R` keeps genesis exact, and
    /// the committed state this revert was once reachable from -- are `CoreLib.headroom`, shared
    /// with `WaterfallLib` rather than copied into it.
    function _headroom(Currency storage c) internal view returns (uint256) {
        return CoreLib.headroom(c);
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
    /// caps (`:236`); no governed setter for `n` exists yet (`funding_n`, #82, in
    /// `[governance.todo]`), so the standard rule is hardcoded here and the configurability is
    /// what a production core owes on top.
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
    /// the frozen `lambda`, the remainder at `lambda = 1`. Returns `Delta S_R` for `deltaU`,
    /// canon's `Delta_U` in 18 dp, which is the only thing either leg changes.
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
    /// arithmetic rather than luck. The capped branch mints `deltaU + C_U*1e12` of R against
    /// `S_U` rising by `usdcIn`, so `S_R` in 6 dp rises by exactly `usdcIn + C_U` — the
    /// budget is a whole number of raw USDC units by construction, so `_headroom`'s floor
    /// has nothing left to truncate and `C_U - C_U = 0` to the unit.
    /// @dev `lambda <= 1` RETURNS EARLY AND SPENDS NOTHING. A devaluation FILLS the purse
    /// (I1, `:229`), so there is no budget to test against; the branch exists to keep
    /// `issued - deltaU` off the negative side rather than as a policy choice.
    /// @dev IT READS THE PRE-TRADE PURSE, WHICH IS WHAT CANON SIZES `Delta^cap_U` OFF. Both
    /// callers arrange it: `_mintLegs` computes this before any of its own effects, and
    /// `addDepth`'s preceding `c.hU -= usdcFromHub` moves a bucket `_headroom` does not read.
    function _fundedR(Currency storage c, uint256 deltaU, uint256 lam) internal view returns (uint256) {
        uint256 issued = Math.mulDiv(deltaU, lam, 1e18); // Delta_U*lambda, the unbudgeted rule
        if (lam <= 1e18) return issued;
        uint256 budget = _headroom(c) * USDC_TO_WAD; // C_U in WAD: the most R above par it can buy
        return issued - deltaU > budget ? deltaU + budget : issued;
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
    /// price as including money owed to somebody else, and `vifiUSDC` would mint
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
    /// deliberately leaves behind in `aU`, so it is already counted as float".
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
    /// reason -- `S_G` is a row in the ssAMM hook's own ledger and belongs to Guarantors,
    /// so summing both books into one number credits LP shares with somebody else's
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
    /// @dev THE SUM IS TAKEN IN WAD AND FLOORED ONCE, BY `navL()`, where this used to floor each
    /// currency's contribution as it went. The old note here argued for exactly that -- "fewer
    /// floors is the more faithful number and the direction is still down" -- and it is now true
    /// rather than aspirational, because the WAD sum is the thing that exists and both public
    /// views are projections of it. The four USD buckets are 6 dp and widen by `USDC_TO_WAD`
    /// EXACTLY, so nothing is given up by summing here instead of in the narrow domain, while
    /// `_marks` already returns WAD and is added untouched.
    /// @dev UNBOUNDED ENUMERATION. The registry has no cap, so this loop's cost grows with
    /// every currency registered and there is a count past which the NAV views cannot be called
    /// at all. That is `Valuations.nav`'s own growth problem, and out
    /// of scope for the POC -- recorded here because the float strategy calls this on every
    /// share-price read, which makes the ceiling a liveness bound and not merely a view's.
    function _navWad() internal view returns (uint256) {
        uint256 total = aU * USDC_TO_WAD;
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = currencyIds[i];
            (uint256 position, uint256 parked) = _marks(id);
            Currency storage c = currencies[id];
            // `c.qU` and NOT `c.bU`: the alpha-share is the LPs' income, the beta-share is the
            // Guarantor's rent and belongs to Proposition 9's separate claimant. See above.
            total += (c.qU + c.hU + _headroom(c)) * USDC_TO_WAD + position + parked;
        }
        return total;
    }

    /// @dev ONE FLOOR OVER THE WHOLE SUM, where this used to floor each currency's marks
    /// separately. The old docblock argued for exactly this -- "Fewer floors is the more faithful
    /// number and the direction is still down" -- and deriving from `_navWad()` is what finally
    /// makes it true, because the WAD sum is now the thing that exists and this is its
    /// projection. The two differ by at most one 6-dp unit per registered currency, always in
    /// this direction, and `vifiUSDC` prices against the WAD form, so the
    /// published share price moves by that much once at the cutover and never again.
    function navL() public view returns (uint256) {
        return _navWad() / USDC_TO_WAD;
    }

    /// @notice Canon's vault NAV `N = A_U + Sum_i NAV_LP(i)` (Definition 11, `core-maths.md:700`),
    /// 18 dp WAD. The quantity `vifiUSDC` prices every deposit and strikes every epoch settlement
    /// against.
    /// @dev IT IS `navL()`'s SUM, NOT A SECOND ONE. Definition 11's `N` and the L-book this
    /// contract has always summed are the same quantity, term for term:
    /// `NAV_LP = Q_U + C_U + H_U + V_R(X_R) + V_F(Y_F) + V_F(Z_F) + V_R(Z_R)` (`:661`) against
    /// `c.qU`, `_headroom(c)`, `c.hU`, and the two halves `_marks` returns. `B_U` is outside it by
    /// Proposition 9, which is the `c.qU`-not-`c.bU` line in `_navWad`. So this view adds a
    /// DOMAIN, not an enumeration, and the two answers can never disagree about composition.
    /// @dev WAD IS THE PRIMARY FORM AND THE 6-dp ONE IS DERIVED, which is fixed upstream rather
    /// than chosen here: "Named views do not scale ... `nav()` returns 18d WAD. There is no
    /// outgoing delta and therefore no sub-scale residue to keep protocol-side, and the residue's
    /// direction would not be well-defined in any case: flooring `N` understates it, which on the
    /// deposit path mints more shares and so rounds toward the depositor, against the policy"
    /// (vificore section 6.6). `vifiUSDC` prices `shares = d * s / N`, so a pre-floored `N` mints
    /// MORE shares for the same dollars: the floor would round against the holders it exists to
    /// protect. Returning exact WAD transports no rounding at all and lets each use site round in
    /// its own direction.
    /// @dev NO ADAPTER CALL, AND NO AYC SUMMAND. Adapter value is already booked into these
    /// buckets at haircut by the signed mark (`:429`), so a heavy or reverting adapter cannot
    /// stall this read; the unrecognized slack `value(AUM) - M_U` stays outside `N` by design.
    function nav() external view returns (uint256) {
        return _navWad();
    }

    /// @notice Canon's removal bound `S^res_R` for one registered currency, WAD: what a P8 may take
    /// out of the pool while leaving `Delta^max_R = x(W_F)` behind.
    /// @dev Body in `CoreLib.residualDepth`, shared with `AirlockLib`, whose `removeDepth` enforces
    /// the same bound it publishes. One source is what makes the refusal boundary and this number
    /// the same number by construction rather than by agreement.
    function residualDepth(bytes32 id) public view returns (uint256) {
        return CoreLib.residualDepth(currencies, poolManager, positionManager, id);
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
    /// @dev `r*` IS NOT `residualDepth(id)`, EASY AS CANON IS TO READ THAT WAY. Canon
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
    /// term the superseded `terminate` guard overstated -- not `z*`, which equals `c.zR` on every live
    /// state this contract can reach.
    /// @dev `H_U` AND `Q_U` ARE DELIBERATELY NOT IN IT, though canon's Tier-2 sourcing form adds
    /// them (`liquid^eff_c = z* + r* + H_U + Q_U`, `:774`). Stage 3 is reached only once stage 2
    /// has spent `A_U -> H_U -> Q_U -> C_U` to the unit (`:429`, and `WaterfallLib._vaultClaimTotal` is what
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
    /// @dev A TERMINATED VFE CONTRIBUTES ZERO, and the pattern is `WaterfallLib._escrowTotal`'s -- its
    /// docblock carries the argument, canon's `:848` "held static awaiting collection" plus
    /// `univifi/AUDIT.md:159`. Theorem 2 has already realized that entry's position equity, so
    /// there is none left for stage 3a to reach. It is a statement about a functioning venue and
    /// not an identity that happens to vanish, which is why it is written rather than inferred --
    /// and stage 4 will need the opposite set, per `WaterfallLib._escrowTotal`'s own split.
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
        uint256 rate = CoreLib.pR(c);
        uint256 zStar = Math.min(c.zR, Math.mulDiv(c.zF, 1e18, rate)); // min(Z_R, Z_F/P_R)
        uint256 sRes = residualDepth(id); // S^res_R, Definition 8 (`:379`)
        uint256 poolRate = CoreLib.rho(poolManager, c);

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
    /// @dev UNBOUNDED ENUMERATION, exactly `navL()`'s and `WaterfallLib._escrowTotal`'s. Recorded there.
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
    /// enumerates the registry three times (`WaterfallLib._escrowTotal`, `WaterfallLib._vaultClaimTotal`,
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

    /// @notice The reserve ratio `RR = S_U/S_R` for a registered currency, WAD.
    /// @dev Body in `CoreLib.rr`, shared with `AirlockLib`, which reads it for
    /// `convertExcessHeadroom`'s refusal payload off an entry this door has already resolved.

    /// @dev Reverts `UnknownCurrency` for an id `registerCurrency` has never written.
    /// The body, and the reasoning behind the `ft` sentinel, are `CoreLib.currency`: `MetaVifi` and
    /// its delegatecalled libraries share one source rather than a copy each. This forwarder keeps
    /// the nineteen call sites, and every docblock that names `_currency`, reading unchanged.
    function _currency(bytes32 id) internal view returns (Currency storage c) {
        return CoreLib.currency(currencies, id);
    }

    /// @notice The full registry entry for `id`.
    function currency(bytes32 id) external view returns (Currency memory) {
        return _currency(id);
    }

    /// @notice Whether the Guardian has stopped the whole singleton right now.
    /// @dev COMPUTED, NOT STORED. There is no boolean anywhere -- the answer is the deadline
    /// against the clock, which is what lets a pause lift itself.

    /// @notice Whether `id` is stopped right now, at EITHER scope.
    /// @dev IT ORs THE TWO DEADLINES, so a global pause reads through every VFE and a caller
    /// never has to check both. The reverse is not true: `isPaused()` reports only the
    /// singleton, because a single stopped venue is not a stopped protocol.
    /// @dev IT DOES NOT REVERT FOR AN UNKNOWN ID, deliberately, and reads `false`. This is a
    /// view a front end calls before deciding whether to offer a button; making it throw where
    /// `currency(id)` already throws would give the caller a second way to ask the same
    /// question and one more failure to handle. `pause` itself DOES refuse an unknown id,
    /// which is where that guard belongs -- at the write.

    /// @notice The configured ceiling on one `pause` call's duration, seconds.
    function pauseMax() external view returns (uint256) {
        return i_pauseMax;
    }

    /// @notice The live Allocator defend cap as a share of `E_U`, bps. At or under canon's 25%.
    function defendCapBps() external view returns (uint256) {
        return i_defendCapBps;
    }

    /// @notice The window that cap is measured over, seconds.
    function defendWindow() external view returns (uint256) {
        return i_defendWindow;
    }

    /// @notice P_R for a registered currency: the supply ratio S_F/S_R, WAD.
    /// @dev NOT rho(id) — see rho(id)'s @dev for why the two diverge.

    /// @notice rho for a registered currency: the vpAMM's own ratio Y_F/X_R, WAD.
    /// @dev NOT canon's P_R, which is the supply ratio S_F/S_R — that one is pR(id). The
    /// two coincide exactly while every token minted sits in the pool (Z_R = 0, so
    /// S_R = X_R and S_F = Y_F) and diverge once anything is parked outside it or the
    /// pool is traded against — a caller wiring one to the wrong one of the two gets a
    /// plausible number, no revert.
    /// @dev sqrtPriceX96^2 is up to 2^320, so the squaring goes through mulDiv rather than
    /// a plain multiply; the two Q96 divisions leave price * 1e18.

    /// @notice D for a registered currency: pR(id) + rho(id), WAD -- core-maths section 3
    /// Definition 4's `S_F/S_R + Y_F/X_R`, the denominator both marks divide by.
    /// @dev The two terms are computed separately and NOT collapsed to `2 * rho(id)`: P_R
    /// is a supply ratio over the whole currency, rho(id) is the pool's own ratio, and
    /// they coincide only while every token minted sits in the pool. A swap, or anything
    /// parked outside the pool, moves one without moving the other.
}
