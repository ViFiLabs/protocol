// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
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
/// Issuer's seed and the Guarantor deposits move their legs straight from the owner to the core
/// through Permit2, never through this contract's own balance.
/// @dev IT SPENDS NO ALLOWANCE, ONLY SIGNATURES (#235). Every pull is a Permit2 signature transfer
/// the owner signed for this one movement: the Issuer's names the whole `CurrencyParams` it seeds,
/// and a Guarantor's is redeemed only from the Guarantor's own call. No standing approval to this
/// contract can be spent, so naming an address as the Issuer moves nothing it did not sign for.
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

    /// @notice The Issuer's signed consent to seed one currency (#235): a Permit2
    /// `PermitWitnessTransferFrom` whose witness is the whole `CurrencyParams`.
    /// @dev `amount` is a cap: the seed pulls exactly `ViFiFactory.seedAmounts`, which must not
    /// exceed it. `signature` is the Issuer's ECDSA signature, or whatever its EIP-1271
    /// `isValidSignature` accepts (empty for a Safe that approved the digest on-chain).
    struct IssuerPermit {
        uint256 amount;
        uint256 nonce;
        uint256 deadline;
        bytes signature;
    }

    /// @notice A Guarantor's signed permit for one deposit: a Permit2 `PermitBatchTransferFrom` of
    /// exactly the FT and rwaFiat legs, redeemable only from the signer's own `addLiquidity`.
    struct DepositPermit {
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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Constant Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The EIP-712 type of the Issuer's witness: every field of `ViFiFactory.CurrencyParams`,
    /// in order, so a wallet shows the Issuer each parameter it consents to.
    string internal constant CURRENCY_PARAMS_TYPE =
        "CurrencyParams(string currencyName,address rwaFiat,address rateSource,address issuer,uint256 provision,uint256 premium,uint256 buffer,uint256 gamma,uint256 thetaMin,uint256 alphaBps,uint256 ssammA,uint256 ssammFee,address ssammHook,address varqHook,uint24 vpammFee,int24 vpammTickSpacing)";
    bytes32 internal constant CURRENCY_PARAMS_TYPEHASH = keccak256(bytes(CURRENCY_PARAMS_TYPE));
    /// @dev Permit2's witness type string: the witness's type, then its nested types in EIP-712
    /// alphabetical order.
    string internal constant SEED_WITNESS_TYPESTRING =
        "CurrencyParams witness)CurrencyParams(string currencyName,address rwaFiat,address rateSource,address issuer,uint256 provision,uint256 premium,uint256 buffer,uint256 gamma,uint256 thetaMin,uint256 alphaBps,uint256 ssammA,uint256 ssammFee,address ssammHook,address varqHook,uint24 vpammFee,int24 vpammTickSpacing)TokenPermissions(address token,uint256 amount)";

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    IPoolManager public immutable poolManager;
    MetaVifi public immutable metaVifi;
    ViFiFactory public immutable factory;
    /// @notice Uniswap's canonical Permit2, through which every pull is made.
    ISignatureTransfer public immutable permit2;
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
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Canon's admission: registers a currency through the factory and seeds its ssAMM
    /// inside one lock, so the core can mint its vpAMM position directly and `S_G > 0` from birth
    /// (D116, `core-maths.md:534`). Curator-gated.
    /// @dev THE ISSUER CONSENTS BY SIGNATURE, NEVER BY ALLOWANCE (#235). `permit` is the Issuer's
    /// Permit2 `PermitWitnessTransferFrom` of `p.rwaFiat` to this contract, whose witness is the
    /// EIP-712 hash of `p` itself: it seeds this currency, with these parameters, once, before its
    /// deadline. A Curator who names an address that did not sign, or changes any field after it
    /// did, is refused by Permit2. Permit2 checks an Issuer with code through EIP-1271, so a Safe
    /// Issuer signs the same typed data as an EOA.
    /// @dev The amount is `ViFiFactory.seedAmounts`, which reads the hook's frozen decimal scale, so
    /// it is known only once `createCurrency` has initialized the pool: the pull runs inside the
    /// lock, after registration, straight from `p.issuer` to the core, and must not exceed
    /// `permit.amount`. The `W_F` leg is the one `registerCurrency` minted and kept on the core.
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
    /// both legs from the caller onto the core through Permit2, then makes the deposit inside one
    /// lock. Permissionless.
    /// @dev THE CALLER SIGNS, IT DOES NOT APPROVE THIS CONTRACT. `permit` is a Permit2
    /// `PermitBatchTransferFrom` of exactly `ftAmount` FT and `fiatAmount` rwaFiat to this
    /// contract, and the caller is its owner: a permit submitted by anyone but its signer asks
    /// Permit2 to pull from the submitter and is refused. The caller approves Permit2, once per
    /// token, beforehand.
    /// @dev A CALLER WITH CODE MUST ANSWER EIP-1271. Permit2 checks any address with code through
    /// `isValidSignature`, never `ecrecover`, and that includes an EIP-7702 EOA, whose delegate must
    /// implement it or its own good signature is refused. A contract Guarantor signs its own
    /// deposit by recording the permit's digest in transient storage before this call and
    /// answering `isValidSignature` for that digest alone. One that answers for any digest lets
    /// anyone redeem an old permit of its own against it.
    /// @dev THE LEGS GO STRAIGHT TO THE CORE, before the lock opens, so this contract never holds
    /// them. The core approves the hook for exactly these amounts and the hook takes both in full.
    /// @return shares The shares minted to the caller.
    function addLiquidity(
        bytes32 id,
        uint256 ftAmount,
        uint256 fiatAmount,
        uint256 minShares,
        DepositPermit calldata permit
    ) external returns (uint256 shares) {
        MetaVifi.Currency memory c = metaVifi.currency(id);
        ISignatureTransfer.TokenPermissions[] memory permitted = new ISignatureTransfer.TokenPermissions[](2);
        permitted[0] = ISignatureTransfer.TokenPermissions({token: address(c.ft), amount: ftAmount});
        permitted[1] = ISignatureTransfer.TokenPermissions({token: c.rwaFiat, amount: fiatAmount});
        ISignatureTransfer.SignatureTransferDetails[] memory details =
            new ISignatureTransfer.SignatureTransferDetails[](2);
        details[0] = ISignatureTransfer.SignatureTransferDetails({to: address(metaVifi), requestedAmount: ftAmount});
        details[1] = ISignatureTransfer.SignatureTransferDetails({to: address(metaVifi), requestedAmount: fiatAmount});
        permit2.permitTransferFrom(
            ISignatureTransfer.PermitBatchTransferFrom({
                permitted: permitted, nonce: permit.nonce, deadline: permit.deadline
            }),
            details,
            msg.sender,
            permit.signature
        );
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

    /// @dev Registration, then the genesis seed, in the one lock `createCurrency` opened (D116).
    /// `minShares` is 1: the Issuer is the book's first depositor, so the deposit mints `D` less the
    /// hook's `SSAMM_MINIMUM_LIQUIDITY` and no one can have priced ahead of it.
    function _createCurrency(ViFiFactory.CurrencyParams memory p, IssuerPermit memory permit)
        internal
        returns (bytes32 id)
    {
        id = factory.createCurrency(p);
        (uint256 wF, uint256 rwaAmount) = factory.seedAmounts(id);
        permit2.permitWitnessTransferFrom(
            ISignatureTransfer.PermitTransferFrom({
                permitted: ISignatureTransfer.TokenPermissions({token: p.rwaFiat, amount: permit.amount}),
                nonce: permit.nonce,
                deadline: permit.deadline
            }),
            ISignatureTransfer.SignatureTransferDetails({to: address(metaVifi), requestedAmount: rwaAmount}),
            p.issuer,
            _currencyParamsHash(p),
            SEED_WITNESS_TYPESTRING,
            permit.signature
        );
        metaVifi.addLiquidity(id, p.issuer, wF, rwaAmount, 1);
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
