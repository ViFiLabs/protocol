// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/*
__      ___  __ _ _  __
\ \    / (_)/ _(_) |/ /
 \ \  / / _| |_ _| ' / ___  ___ _ __   ___ _ __
  \ \/ / | |  _| |  < / _ \/ _ \ '_ \ / _ \ '__|
   \  /  | | | | | . \  __/  __/ |_) |  __/ |
    \/   |_|_| |_|_|\_\___|\___| .__/ \___|_|
                               | |
                               |_|
*/

/// @notice The one contract that opens PoolManager locks for ViFi's non-swap work: genesis,
/// depth, realization and termination. Each entry opens one lock and makes one call inside it,
/// so MetaVifi and the hooks never unlock (D104). Swaps are opened by the swapper's own router.
/// @dev IT HOLDS NO FUNDS AND NO STATE. The core settles its own PoolManager deltas inside the
/// lock this contract opens, so nothing passes through here but calldata and return values. The
/// Issuer's seed and the Guarantor deposits move their legs straight from the owner to the core,
/// never through this contract's own balance.
/// @dev THE ISSUER CONSENTS BY SIGNATURE, A GUARANTOR BY ITS OWN CALL (issue #235). The Issuer's
/// USDC stake and seed are one Permit2 batch signature transfer whose witness is the whole
/// `CurrencyParams` it funds and the genesis rate, so naming an address as the Issuer moves nothing
/// it did not sign for. The one allowance this contract spends is a Guarantor's, and only from that
/// Guarantor's own `addLiquidity`, so a standing approval to this contract can never be spent for
/// anyone else.
/// @dev THE GUARANTOR DOORS NAME THEIR CALLER AS THE OWNER (D115). `addLiquidity`,
/// `requestRemoveLiquidity`, `removeLiquidity` and `claimBook` are ungated here and pass
/// `msg.sender` as the owner to the core, which admits only this contract, so an account can move
/// only its own shares.
/// @dev THE CORE ADMITS IT BY ADDRESS, NOT BY A ROLE (D112, amended 2026-09-28).
/// `MetaVifi.setKeeper` binds this contract once, and the core's ten keeper doors and the
/// factory's `createCurrency` admit that address alone, so no Admin lever can block them or open
/// them to anyone else. This contract holds no role. `VifiGovernance.bindKeeper` maps its own
/// gated entries to the roles the core used before: `createCurrency` the Curator's,
/// `addDepth`/`removeDepth` the Allocator's.
contract VifiKeeper is IUnlockCallback {
    using SafeERC20 for IERC20;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Which call `unlockCallback` makes inside the lock. Append-only: an ordinal is
    /// never reused or reordered (AGENTS.md section 12).
    enum Op {
        CreateCurrency,
        AddDepth,
        RemoveDepth,
        RealizeForLoss,
        DeclareTermination,
        EnforceTermination,
        MarkYield,
        AddLiquidity,
        RequestRemoveLiquidity,
        RemoveLiquidity,
        ClaimBook,
        SweepssAMM
    }

    /// @notice The Issuer's signed consent to fund one currency's genesis (issue #235, issue #336): a
    /// Permit2 `PermitBatchWitnessTransferFrom` of USDC then rwaFiat, whose witness is the whole
    /// `CurrencyParams` and the genesis rate.
    /// @dev Both amounts are caps. The USDC stake pulls exactly `GenesisMath.issuerUsdc` and the
    /// seed exactly `ViFiFactory.seedAmounts`, and neither may exceed its cap. `signature` is the
    /// Issuer's ECDSA signature, or whatever its EIP-1271 `isValidSignature` accepts (empty for a
    /// Safe that approved the digest on-chain).
    struct IssuerPermit {
        uint256 usdcAmount;
        uint256 rwaAmount;
        uint256 nonce;
        uint256 deadline;
        bytes signature;
    }

    /// @notice `unlockCallback` was called by something other than the PoolManager.
    error NotPoolManager();
    /// @notice `VifiGovernance` does not admit `caller` at `selector` right now.
    error NotAuthorized(address caller, bytes4 selector);
    /// @notice `declareTermination` was called by an address that is not a Curator.
    error NotCurator(address caller);
    /// @notice A genesis lowered `navL()` by more than the rounding allows: the float paid for
    /// value the new currency does not hold.
    error GenesisDilutesVault(uint256 navBefore, uint256 navAfter);
    /// @notice The core's USDC rose by less than the Issuer's stake, so the float's netted debit
    /// is not backed (a fee-on-transfer USDC, say). `navL()` cannot see this, it reads no balance.
    error IssuerStakeShort(uint256 expected, uint256 received);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Constant Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The EIP-712 type of the Issuer's witness: every field of `ViFiFactory.CurrencyParams`,
    /// in order, so a wallet shows the Issuer each parameter it consents to.
    string internal constant CURRENCY_PARAMS_TYPE =
        "CurrencyParams(string currencyName,address rwaFiat,address rateSource,address issuer,uint256 provision,uint256 premium,uint256 buffer,uint256 gamma,uint256 thetaMin,uint256 alphaBps,uint256 ssammA,uint256 ssammFee,address ssammHook,address varqHook,uint24 vpammFee,int24 vpammTickSpacing)";
    bytes32 internal constant CURRENCY_PARAMS_TYPEHASH = keccak256(bytes(CURRENCY_PARAMS_TYPE));
    /// @dev The witness: the params, and the `O_R` the genesis is built at. The rate is not a
    /// param, because the Curator's batch sets it on the gate, so the Issuer signs it here.
    string internal constant SEED_CONSENT_TYPE = "SeedConsent(CurrencyParams params,uint256 genesisRate)";
    bytes32 internal constant SEED_CONSENT_TYPEHASH =
        keccak256(abi.encodePacked(SEED_CONSENT_TYPE, CURRENCY_PARAMS_TYPE));
    /// @dev How far `navL()` may fall across a genesis, USDC 6 dp: the one floor `navL()` takes.
    /// The fixture of `Airlock.t.sol` falls by exactly one unit, and a fuzz over the Curator's inputs
    /// never fell by more.
    uint256 internal constant GENESIS_NAV_TOLERANCE = 1;
    /// @dev Permit2's witness type string: the witness's type, then its nested types in EIP-712
    /// alphabetical order.
    string internal constant SEED_WITNESS_TYPESTRING =
        "SeedConsent witness)CurrencyParams(string currencyName,address rwaFiat,address rateSource,address issuer,uint256 provision,uint256 premium,uint256 buffer,uint256 gamma,uint256 thetaMin,uint256 alphaBps,uint256 ssammA,uint256 ssammFee,address ssammHook,address varqHook,uint24 vpammFee,int24 vpammTickSpacing)SeedConsent(CurrencyParams params,uint256 genesisRate)TokenPermissions(address token,uint256 amount)";

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    IPoolManager public immutable poolManager;
    MetaVifi public immutable metaVifi;
    ViFiFactory public immutable factory;
    /// @notice Uniswap's canonical Permit2, through which the Issuer's stake and seed are pulled.
    ISignatureTransfer public immutable permit2;
    /// @notice The core's USDC, the Issuer's genesis stake.
    address public immutable usdc;
    address internal immutable i_governance;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Modifiers Definition                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    constructor(
        address _governance,
        IPoolManager _poolManager,
        MetaVifi _metaVifi,
        ViFiFactory _factory,
        ISignatureTransfer _permit2
    ) {
        i_governance = _governance;
        poolManager = _poolManager;
        metaVifi = _metaVifi;
        factory = _factory;
        permit2 = _permit2;
        usdc = address(_metaVifi.usdc());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Canon's admission: registers a currency through the factory and seeds its ssAMM
    /// inside one lock, so the core can mint its vpAMM position directly and `S_G > 0` from birth
    /// (D116, `core-maths.md:534`). Curator-gated.
    /// @dev THE ISSUER CONSENTS BY SIGNATURE, NEVER BY ALLOWANCE (#235). `permit` is the Issuer's
    /// Permit2 `PermitBatchWitnessTransferFrom` of USDC and `p.rwaFiat` to this contract, whose
    /// witness is the EIP-712 hash of `p` itself and the genesis rate: it funds this currency, with these
    /// parameters, at this rate, once, before its deadline. A Curator who names an address that
    /// did not sign, changes any field after it did, or registers the gate at another rate, is
    /// refused by Permit2. Permit2 checks an Issuer with code through EIP-1271, so a Safe
    /// Issuer signs the same typed data as an EOA.
    /// @dev THE ISSUER PAYS `U_issuer = iota * Delta^gen_U` IN USDC (vificore section 7.1, issue #336).
    /// The float pays only the rest, so `registerCurrency` leaves the core short by `U_issuer` until
    /// the pull below, in the same lock. The lock reverts `IssuerStakeShort` if the core's USDC rose
    /// by less than that, and `GenesisDilutesVault` if `navL()` fell across the genesis.
    /// @dev The rwaFiat amount is `ViFiFactory.seedAmounts`, which reads the hook's frozen decimal
    /// scale, so it is known only once `createCurrency` has initialized the pool: both pulls run
    /// inside the lock, after registration, straight from `p.issuer` to the core, and must not
    /// exceed their caps. USDC is pulled first, so it is on the core before the rwaFiat token's
    /// `transferFrom` runs. The `W_F` leg is the one `registerCurrency` minted and kept on the core.
    /// Both go in through the ordinary `MetaVifi.addLiquidity`, with the Issuer as owner, so the
    /// genesis shares are ordinary shares and subject to `tau` like any other.
    /// @dev A SCHEDULED ADMISSION MUST OUTLIVE ITS DELAY: through `VifiGovernance.execute`, the
    /// permit's deadline has to fall after the Curator's execution delay.
    function createCurrency(ViFiFactory.CurrencyParams calldata p, IssuerPermit calldata permit)
        external
        onlyGovernance
        returns (bytes32 id)
    {
        id = abi.decode(_run(Op.CreateCurrency, abi.encode(p, permit)), (bytes32));
    }

    /// @notice Canon's P7 (`MetaVifi.addDepth`) inside one lock. Allocator-gated.
    function addDepth(bytes32 id, uint256 usdcFromHub)
        external
        onlyGovernance
        returns (uint256 rPooled, uint256 fPooled)
    {
        (rPooled, fPooled) = abi.decode(_run(Op.AddDepth, abi.encode(id, usdcFromHub)), (uint256, uint256));
    }

    /// @notice Canon's P8 (`MetaVifi.removeDepth`) inside one lock. Allocator-gated.
    function removeDepth(bytes32 id, uint256 rOut)
        external
        onlyGovernance
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        (rExercised, usdcToHub) = abi.decode(_run(Op.RemoveDepth, abi.encode(id, rOut)), (uint256, uint256));
    }

    /// @notice Canon's stage 3a (`MetaVifi.realizeForLoss`) inside a fresh lock. Permissionless.
    /// @dev The core admits it only from this contract, for `markYield`'s reason (D114).
    function realizeForLoss() external returns (uint256 realized, uint256 unmet) {
        (realized, unmet) = abi.decode(_run(Op.RealizeForLoss, ""), (uint256, uint256));
    }

    /// @notice `MetaVifi.markYield` inside a fresh lock. Permissionless.
    /// @dev An escalating mark runs the raise (#180), which unwinds depth and prices the collateral
    /// door off live reserves, so the core admits it only from this contract and this entry opens
    /// a fresh lock for it: nothing can move the vpAMM ahead of the reads in the same lock (D114).
    function markYield() external returns (uint256 y) {
        y = abi.decode(_run(Op.MarkYield, ""), (uint256));
    }

    /// @notice The governance door (D113): the Curator closes a currency the Guardian has
    /// co-signed. The core requires this contract and the co-sign; this entry requires the Curator
    /// and names them, so the chain still shows which two roles acted (D74).
    /// @dev `isCurator` RATHER THAN `canCall`, the core's old reason: canon does not put
    /// termination in the timelocked set, so the Curator's execution delay does not apply.
    function declareTermination(bytes32 id) external returns (uint256 vaultTake) {
        if (!IVifiGovernance(i_governance).isCurator(msg.sender)) revert NotCurator(msg.sender);
        emit IMetaVifi.TerminationDeclared(id, msg.sender);
        vaultTake = abi.decode(_run(Op.DeclareTermination, abi.encode(id)), (uint256));
    }

    /// @notice The rule door (D114), permissionless. It opens a FRESH lock for the one call, and
    /// `PoolManager.unlock` refuses to open inside another lock, so nothing can swap the vpAMM
    /// ahead of the theta read in the same lock (#189).
    function enforceTermination(bytes32 id) external returns (MetaVifi.ThetaOutcome outcome, uint256 vaultTake) {
        (outcome, vaultTake) = abi.decode(_run(Op.EnforceTermination, abi.encode(id)), (MetaVifi.ThetaOutcome, uint256));
    }

    /// @notice A Guarantor deposit into `id`'s ssAMM for shares owned by the caller (D115). Pulls
    /// both legs from the caller onto the core, then makes the deposit inside one lock. The caller
    /// approves this contract for `ftAmount` FT and `fiatAmount` rwaFiat beforehand. Permissionless.
    /// @dev THE LEGS GO STRAIGHT TO THE CORE, before the lock opens, so this contract never holds
    /// them. The core approves the hook for exactly these amounts and the hook takes both in full.
    /// @return shares The shares minted to the caller.
    function addLiquidity(bytes32 id, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        external
        returns (uint256 shares)
    {
        MetaVifi.Currency memory c = metaVifi.currency(id);
        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(metaVifi), ftAmount);
        IERC20(c.rwaFiat).safeTransferFrom(msg.sender, address(metaVifi), fiatAmount);
        shares =
            abi.decode(_run(Op.AddLiquidity, abi.encode(id, msg.sender, ftAmount, fiatAmount, minShares)), (uint256));
    }

    /// @notice Canon's Guarantor cooldown for the caller's own shares (`core-maths.md:514`): their
    /// rent settles, `shares` leave `S_G` and `tau` starts. Permissionless.
    /// @return unlockAt When `removeLiquidity` can pay the caller's pending shares.
    function requestRemoveLiquidity(bytes32 id, uint256 shares) external returns (uint256 unlockAt) {
        unlockAt = abi.decode(_run(Op.RequestRemoveLiquidity, abi.encode(id, msg.sender, shares)), (uint256));
    }

    /// @notice Canon's release (`core-maths.md:515`): pays the caller the pro-rata slice of both
    /// ssAMM reserves their pending shares own, after `tau`. The hook pays the caller directly.
    /// Permissionless: exit is a right, never a permission (`:538`).
    /// @return ftOut The FT paid, WAD.
    /// @return fiatOut The rwaFiat paid.
    function removeLiquidity(bytes32 id, uint256 minFt, uint256 minFiat)
        external
        returns (uint256 ftOut, uint256 fiatOut)
    {
        (ftOut, fiatOut) = abi.decode(
            _run(Op.RemoveLiquidity, abi.encode(id, msg.sender, minFt, minFiat)), (uint256, uint256)
        );
    }

    /// @notice The caller's in-kind claim on a TERMINATED currency's G-book: all their shares,
    /// active and pending, paid pro-rata in both legs with no `tau` (D117). Permissionless.
    /// @return ftOut The FT paid, WAD.
    /// @return fiatOut The rwaFiat paid.
    function claimBook(bytes32 id) external returns (uint256 ftOut, uint256 fiatOut) {
        (ftOut, fiatOut) = abi.decode(_run(Op.ClaimBook, abi.encode(id, msg.sender)), (uint256, uint256));
    }

    /// @notice Sweeps a currency's ssAMM of the value no Guarantor share owns: the FT into the
    /// core's parked book, the rwaFiat to the Issuer (#81). Permissionless.
    /// @return ftToZF The FT credited to `Z_F`, WAD.
    /// @return fiatToIssuer The rwaFiat paid to the Issuer.
    function sweepssAMM(bytes32 id) external returns (uint256 ftToZF, uint256 fiatToIssuer) {
        (ftToZF, fiatToIssuer) = abi.decode(_run(Op.SweepssAMM, abi.encode(id)), (uint256, uint256));
    }

    /// @notice The PoolManager's callback: makes the one call the entry asked for, inside the lock.
    /// @dev Only the PoolManager may call it, and it calls back only the address that called
    /// `unlock`, so the payload is always one this contract encoded.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (Op op, bytes memory args) = abi.decode(data, (Op, bytes));
        if (op == Op.CreateCurrency) {
            (ViFiFactory.CurrencyParams memory p, IssuerPermit memory permit) =
                abi.decode(args, (ViFiFactory.CurrencyParams, IssuerPermit));
            return abi.encode(_createCurrency(p, permit));
        }
        if (op == Op.AddLiquidity) {
            (bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares) =
                abi.decode(args, (bytes32, address, uint256, uint256, uint256));
            return abi.encode(metaVifi.addLiquidity(id, owner, ftAmount, fiatAmount, minShares));
        }
        if (op == Op.RequestRemoveLiquidity) {
            (bytes32 id, address owner, uint256 shares) = abi.decode(args, (bytes32, address, uint256));
            return abi.encode(metaVifi.requestRemoveLiquidity(id, owner, shares));
        }
        if (op == Op.RemoveLiquidity) {
            (bytes32 id, address owner, uint256 minFt, uint256 minFiat) =
                abi.decode(args, (bytes32, address, uint256, uint256));
            (uint256 ftOut, uint256 fiatOut) = metaVifi.removeLiquidity(id, owner, minFt, minFiat);
            return abi.encode(ftOut, fiatOut);
        }
        if (op == Op.ClaimBook) {
            (bytes32 id, address owner) = abi.decode(args, (bytes32, address));
            (uint256 ftOut, uint256 fiatOut) = metaVifi.claimBook(id, owner);
            return abi.encode(ftOut, fiatOut);
        }
        if (op == Op.SweepssAMM) {
            (uint256 ftToZF, uint256 fiatToIssuer) = metaVifi.sweepssAMM(abi.decode(args, (bytes32)));
            return abi.encode(ftToZF, fiatToIssuer);
        }
        if (op == Op.AddDepth) {
            (bytes32 id, uint256 usdcFromHub) = abi.decode(args, (bytes32, uint256));
            (uint256 rPooled, uint256 fPooled) = metaVifi.addDepth(id, usdcFromHub);
            return abi.encode(rPooled, fPooled);
        }
        if (op == Op.RemoveDepth) {
            (bytes32 id, uint256 rOut) = abi.decode(args, (bytes32, uint256));
            (uint256 rExercised, uint256 usdcToHub) = metaVifi.removeDepth(id, rOut);
            return abi.encode(rExercised, usdcToHub);
        }
        if (op == Op.RealizeForLoss) {
            (uint256 realized, uint256 unmet) = metaVifi.realizeForLoss();
            return abi.encode(realized, unmet);
        }
        if (op == Op.MarkYield) return abi.encode(metaVifi.markYield());
        if (op == Op.DeclareTermination) return abi.encode(metaVifi.declareTermination(abi.decode(args, (bytes32))));
        (MetaVifi.ThetaOutcome outcome, uint256 vaultTake) = metaVifi.enforceTermination(abi.decode(args, (bytes32)));
        return abi.encode(outcome, vaultTake);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Internal functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Registration, then the Issuer's stake and genesis seed, in the one lock `createCurrency`
    /// opened (D116). `minShares` is 1: the Issuer is the book's first depositor, so the deposit
    /// mints `D` less the hook's `SSAMM_MINIMUM_LIQUIDITY` and no one can have priced ahead of it.
    function _createCurrency(ViFiFactory.CurrencyParams memory p, IssuerPermit memory permit)
        internal
        returns (bytes32 id)
    {
        uint256 navBefore = metaVifi.navL();
        id = factory.createCurrency(p);
        (uint256 wF, uint256 rwaAmount) = factory.seedAmounts(id);
        _pullIssuer(p, permit, id, rwaAmount);
        metaVifi.addLiquidity(id, p.issuer, wF, rwaAmount, 1);
        uint256 navAfter = metaVifi.navL();
        if (navAfter + GENESIS_NAV_TOLERANCE < navBefore) revert GenesisDilutesVault(navBefore, navAfter);
    }

    /// @dev Pulls the Issuer's USDC stake, then its rwaFiat seed, onto the core in one Permit2 batch.
    /// `registerCurrency` already netted the stake out of the float's debit, so the core's USDC must
    /// rise by at least the stake: `navL()` reads no balance and would not notice a short pull.
    function _pullIssuer(ViFiFactory.CurrencyParams memory p, IssuerPermit memory permit, bytes32 id, uint256 rwaAmount)
        internal
    {
        uint256 stake = GenesisMath.issuerUsdc(p.provision);
        uint256 usdcBefore = IERC20(usdc).balanceOf(address(metaVifi));
        ISignatureTransfer.TokenPermissions[] memory permitted = new ISignatureTransfer.TokenPermissions[](2);
        permitted[0] = ISignatureTransfer.TokenPermissions({token: usdc, amount: permit.usdcAmount});
        permitted[1] = ISignatureTransfer.TokenPermissions({token: p.rwaFiat, amount: permit.rwaAmount});
        ISignatureTransfer.SignatureTransferDetails[] memory details =
            new ISignatureTransfer.SignatureTransferDetails[](2);
        details[0] = ISignatureTransfer.SignatureTransferDetails({to: address(metaVifi), requestedAmount: stake});
        details[1] = ISignatureTransfer.SignatureTransferDetails({to: address(metaVifi), requestedAmount: rwaAmount});
        permit2.permitWitnessTransferFrom(
            ISignatureTransfer.PermitBatchTransferFrom({
                permitted: permitted, nonce: permit.nonce, deadline: permit.deadline
            }),
            details,
            p.issuer,
            _seedConsentHash(p, id),
            SEED_WITNESS_TYPESTRING,
            permit.signature
        );
        uint256 received = IERC20(usdc).balanceOf(address(metaVifi)) - usdcBefore;
        if (received < stake) revert IssuerStakeShort(stake, received);
    }

    /// @dev The EIP-712 struct hash of the Issuer's witness for `p`. The rate is the gate's for
    /// `id`, which `factory.createCurrency` read in this same call to build the genesis.
    function _seedConsentHash(ViFiFactory.CurrencyParams memory p, bytes32 id) internal view returns (bytes32) {
        return keccak256(abi.encode(SEED_CONSENT_TYPEHASH, _currencyParamsHash(p), IRateSource(p.rateSource).rate(id)));
    }

    /// @dev The EIP-712 struct hash of `p`. Encoded in two halves because sixteen fields and the
    /// type hash exceed the stack; every field is one static word, so the concatenation is the
    /// same bytes as one `abi.encode`.
    function _currencyParamsHash(ViFiFactory.CurrencyParams memory p) internal pure returns (bytes32) {
        bytes memory head = abi.encode(
            CURRENCY_PARAMS_TYPEHASH,
            keccak256(bytes(p.currencyName)),
            p.rwaFiat,
            p.rateSource,
            p.issuer,
            p.provision,
            p.premium,
            p.buffer,
            p.gamma
        );
        bytes memory tail = abi.encode(
            p.thetaMin, p.alphaBps, p.ssammA, p.ssammFee, p.ssammHook, p.varqHook, p.vpammFee, p.vpammTickSpacing
        );
        return keccak256(bytes.concat(head, tail));
    }

    function _run(Op op, bytes memory args) internal returns (bytes memory) {
        return poolManager.unlock(abi.encode(op, args));
    }

    /// @dev `MetaVifi._onlyGovernance`'s gate: one `canCall`, `immediate` required, so a scheduled
    /// call through `VifiGovernance.execute` passes too.
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotAuthorized(msg.sender, msg.sig);
    }
}
