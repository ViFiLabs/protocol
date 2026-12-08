// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IssAMMEscrow} from "src/interfaces/IssAMMEscrow.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Errors} from "src/utils/Errors.sol";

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

/// @notice The one contract that opens PoolManager locks for ViFi's non-swap work: genesis, depth,
/// realization and termination. Each entry opens one lock for its work, so MetaVifi and the hooks never
/// unlock. Swaps are opened by the swapper's own router.
/// @dev Holds no funds and no state. The core settles its own PoolManager deltas inside the lock, and the
/// Issuer's seed and Guarantor deposits move straight from the owner to the core.
/// @dev The Issuer consents by a Permit2 signature over the currency's parameters and genesis rate, so naming
/// an address as Issuer moves nothing it did not sign for. The only allowance this contract spends is a
/// Guarantor's, from that Guarantor's own addLiquidity call.
/// @dev The Guarantor entries carry no role gate, only the Guardian pause, and pass msg.sender to the core as
/// the owner, so an account can move only its own shares.
/// @dev The core admits this contract by the address MetaVifi.setKeeper binds once, not by a role, and the
/// factory's createCurrency admits that address alone. VifiGovernance.bindKeeper gives createCurrency and
/// writeDown to the Curator and addDepth and removeDepth to the Allocator.
contract VifiKeeper is IUnlockCallback {
    using SafeERC20 for IERC20;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Which call unlockCallback makes inside the lock. Append-only: an ordinal is never reused or
    /// reordered.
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
        SweepssAMM,
        WriteDown,
        ClaimEscrow
    }

    /// @notice The Issuer's signed consent to fund one currency's genesis: a Permit2 batch witness transfer of
    /// USDC then rwaFiat, whose witness is the whole CurrencyParams and the genesis rate.
    /// @dev Both amounts are caps. The pull takes exactly the USDC stake and the seed the factory computes,
    /// and neither may exceed its cap. signature is the Issuer's ECDSA signature, or whatever its EIP-1271
    /// isValidSignature accepts (empty for a Safe that approved the digest on-chain).
    struct IssuerPermit {
        uint256 usdcAmount;
        uint256 rwaAmount;
        uint256 nonce;
        uint256 deadline;
        bytes signature;
    }

    /// @notice unlockCallback was called by something other than the PoolManager.
    error NotPoolManager();
    /// @notice VifiGovernance does not admit caller at selector right now.
    error NotAuthorized(address caller, bytes4 selector);
    /// @notice declareTermination was called by an address that is not a Curator.
    error NotCurator(address caller);
    /// @notice A genesis lowered navL by more than the rounding allows.
    error GenesisDilutesVault(uint256 navBefore, uint256 navAfter);
    /// @notice The core's USDC rose by less than the Issuer's stake.
    error IssuerStakeShort(uint256 expected, uint256 received);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Constant Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The EIP-712 type of the Issuer's witness: every field of ViFiFactory.CurrencyParams, in order, so a
    /// wallet shows the Issuer each parameter it consents to.
    string internal constant CURRENCY_PARAMS_TYPE =
        "CurrencyParams(string currencyName,address rwaFiat,address rateSource,address issuer,uint256 provision,uint256 premium,uint256 buffer,uint256 gamma,uint256 thetaMin,uint256 alphaBps,uint256 ssammA,uint256 ssammFee,address ssammHook,address varqHook,uint24 vpammFee,int24 vpammTickSpacing)";
    bytes32 internal constant CURRENCY_PARAMS_TYPEHASH = keccak256(bytes(CURRENCY_PARAMS_TYPE));
    /// @dev The witness: the params and the oracle rate the genesis is built at. The rate is not a param,
    /// because the Curator's batch sets it on the gate, so the Issuer signs it here.
    string internal constant SEED_CONSENT_TYPE = "SeedConsent(CurrencyParams params,uint256 genesisRate)";
    bytes32 internal constant SEED_CONSENT_TYPEHASH =
        keccak256(abi.encodePacked(SEED_CONSENT_TYPE, CURRENCY_PARAMS_TYPE));
    /// @dev The most navL may fall across a genesis, USDC 6 dp: the rounding of navL itself.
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

    /// @dev Refuses a Guarantor door while the protocol or id is paused. Runs before the door's first statement.
    modifier whenNotPaused(bytes32 id) {
        _whenNotPaused(id);
        _;
    }

    constructor(
        address _governance,
        IPoolManager _poolManager,
        MetaVifi _metaVifi,
        ViFiFactory _factory,
        ISignatureTransfer _permit2
    ) {
        require(_governance != address(0), Errors.Keeper__ZeroGovernance());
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

    /// @notice Registers a currency through the factory and seeds its ssAMM with the Issuer's funds, inside one
    /// lock. Curator only.
    /// @dev The Issuer consents by signature, never by allowance: permit funds this currency, with these
    /// parameters, at this genesis rate, once, before its deadline. Permit2 refuses an Issuer that did not
    /// sign, a changed field or another rate, and checks an Issuer with code through EIP-1271.
    /// @dev The Issuer also pays a USDC stake of 10% of the provision. Reverts with IssuerStakeShort if the
    /// core's USDC rose by less, and GenesisDilutesVault if navL fell across the genesis.
    /// @dev The seed enters as ordinary Guarantor shares owned by the Issuer, under the same cooldown as any
    /// other. A scheduled admission's permit deadline must fall after the Curator's execution delay.
    function createCurrency(ViFiFactory.CurrencyParams calldata p, IssuerPermit calldata permit)
        external
        onlyGovernance
        returns (bytes32 id)
    {
        id = abi.decode(_run(Op.CreateCurrency, abi.encode(p, permit)), (bytes32));
    }

    /// @notice Runs MetaVifi.addDepth inside one lock. Allocator only.
    /// @dev The Allocator supplies an inclusive band around the intended live vpAMM sqrt price, in Q64.96.
    /// The current price is checked in this transaction before the lock opens.
    function addDepth(bytes32 id, uint256 usdcFromHub, uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96)
        external
        onlyGovernance
        returns (uint256 rPooled, uint256 fPooled)
    {
        DataTypes.Currency memory c = metaVifi.currency(id);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(poolManager, PoolIdLibrary.toId(c.vpammKey));
        require(
            sqrtPriceX96 >= minSqrtPriceX96 && sqrtPriceX96 <= maxSqrtPriceX96,
            Errors.Keeper__PoolPriceOutOfBand(sqrtPriceX96, minSqrtPriceX96, maxSqrtPriceX96)
        );
        (rPooled, fPooled) = abi.decode(_run(Op.AddDepth, abi.encode(id, usdcFromHub)), (uint256, uint256));
    }

    /// @notice Runs MetaVifi.removeDepth inside one lock. Allocator only.
    function removeDepth(bytes32 id, uint256 rOut)
        external
        onlyGovernance
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        (rExercised, usdcToHub) = abi.decode(_run(Op.RemoveDepth, abi.encode(id, rOut)), (uint256, uint256));
    }

    /// @notice Runs MetaVifi.realizeForLoss inside a fresh lock. Permissionless.
    /// @dev The core admits it only from this contract, for the same reason as markYield.
    function realizeForLoss() external returns (uint256 realized, uint256 unmet) {
        (realized, unmet) = abi.decode(_run(Op.RealizeForLoss, ""), (uint256, uint256));
    }

    /// @notice Runs MetaVifi.markYield inside a fresh lock. Permissionless.
    /// @dev A mark can unwind depth and read live pool reserves, so the core admits it only from this
    /// contract, in a fresh lock: nothing can move the vpAMM ahead of its reads in the same lock.
    function markYield() external returns (uint256 y) {
        y = abi.decode(_run(Op.MarkYield, ""), (uint256));
    }

    /// @notice Runs MetaVifi.writeDown inside a fresh lock. Curator only, so it waits the Curator delay and the
    /// Guardian can cancel it.
    /// @dev A write-down past the vault's claim escalates into the raise, which unwinds depth, so it runs in a
    /// lock as markYield does.
    function writeDown(address venue, uint256 w, bytes32 evidence) external onlyGovernance {
        _run(Op.WriteDown, abi.encode(venue, w, evidence));
    }

    /// @notice The Curator terminates a currency the Guardian has co-signed. The core requires this contract
    /// and the co-sign; this entry requires a Curator and emits its address, so the chain shows both roles.
    /// @dev Checks isCurator rather than canCall: termination is not a timelocked action, so the
    /// Curator's execution delay does not apply.
    function declareTermination(bytes32 id) external returns (uint256 vaultTake) {
        if (!IVifiGovernance(i_governance).isCurator(msg.sender)) revert NotCurator(msg.sender);
        emit ITerminator.TerminationDeclared(id, msg.sender);
        vaultTake = abi.decode(_run(Op.DeclareTermination, abi.encode(id)), (uint256));
    }

    /// @notice Runs the termination rule for id. Permissionless. It opens a fresh lock for the one
    /// call, and PoolManager.unlock refuses to open inside another lock, so nothing can swap the
    /// vpAMM ahead of the rate a close locks in the same lock.
    function enforceTermination(bytes32 id) external returns (DataTypes.ThetaOutcome outcome, uint256 vaultTake) {
        (outcome, vaultTake) =
            abi.decode(_run(Op.EnforceTermination, abi.encode(id)), (DataTypes.ThetaOutcome, uint256));
    }

    /// @notice A Guarantor deposit into id's ssAMM for shares owned by the caller. Pulls both legs from the
    /// caller onto the core, then makes the deposit inside one lock. The caller approves this contract for
    /// ftAmount FT and fiatAmount rwaFiat beforehand. Permissionless.
    /// @dev The legs go straight to the core before the lock opens, so this contract never holds them.
    /// @dev Reverts ssAMM__ProtocolPaused or ssAMM__CurrencyPaused while the protocol or id is paused, before any
    /// leg moves. The genesis deposit of createCurrency does not come through here, so a pause does not stop it.
    /// @return shares The shares minted to the caller.
    function addLiquidity(bytes32 id, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        external
        whenNotPaused(id)
        returns (uint256 shares)
    {
        DataTypes.Currency memory c = metaVifi.currency(id);
        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(metaVifi), ftAmount);
        IERC20(c.rwaFiat).safeTransferFrom(msg.sender, address(metaVifi), fiatAmount);
        shares =
            abi.decode(_run(Op.AddLiquidity, abi.encode(id, msg.sender, ftAmount, fiatAmount, minShares)), (uint256));
    }

    /// @notice Starts the caller's exit: settles their rent and moves shares to pending, which starts the
    /// cooldown. Permissionless.
    /// @dev Reverts while the protocol or id is paused, as addLiquidity does.
    /// @return unlockAt When removeLiquidity can pay the caller's pending shares.
    function requestRemoveLiquidity(bytes32 id, uint256 shares) external whenNotPaused(id) returns (uint256 unlockAt) {
        unlockAt = abi.decode(_run(Op.RequestRemoveLiquidity, abi.encode(id, msg.sender, shares)), (uint256));
    }

    /// @notice Pays the caller their pro-rata share of both ssAMM reserves for their pending shares, once the
    /// cooldown has run. The hook pays the caller directly. Permissionless.
    /// @dev Reverts while the protocol or id is paused. A request made before the pause keeps its unlock time:
    /// the pause does not move it, and the caller is paid once the pause has ended and the cooldown has run. A leg
    /// whose token refuses the transfer is held for the caller, and claimEscrow pays it later.
    /// @return ftOut The FT paid now, WAD; zero if it was held back.
    /// @return fiatOut The rwaFiat paid now; zero if it was held back.
    function removeLiquidity(bytes32 id, uint256 minFt, uint256 minFiat)
        external
        whenNotPaused(id)
        returns (uint256 ftOut, uint256 fiatOut)
    {
        (ftOut, fiatOut) = abi.decode(
            _run(Op.RemoveLiquidity, abi.encode(id, msg.sender, minFt, minFiat)), (uint256, uint256)
        );
    }

    /// @notice Pays the caller their pro-rata share of a terminated currency's ssAMM reserves, for all their
    /// shares, active and pending, with no cooldown. Permissionless.
    /// @dev Reverts while the protocol or id is paused. The pause itself does not change the claim. A leg whose
    /// token refuses the transfer is held for the caller, and claimEscrow pays it later.
    /// @return ftOut The FT paid now, WAD; zero if it was held back.
    /// @return fiatOut The rwaFiat paid now; zero if it was held back.
    function claimBook(bytes32 id) external whenNotPaused(id) returns (uint256 ftOut, uint256 fiatOut) {
        (ftOut, fiatOut) = abi.decode(_run(Op.ClaimBook, abi.encode(id, msg.sender)), (uint256, uint256));
    }

    /// @notice Pays the caller the leg an exit could not pay, because its token refused the transfer: a frozen
    /// or blocklisted rwaFiat, for instance. The exit settled the caller's shares and paid the other leg; this
    /// pays the leg it held back. Permissionless.
    /// @dev Reverts while the protocol or id is paused, and reverts ssAMM__NothingEscrowed when nothing is held for
    /// the caller. A transfer the token still refuses reverts this call and leaves the escrow as it was, so the
    /// caller can try again once the token allows it. The hook forwards all the gas it is given to the token.
    /// @return ftOut The FT paid, WAD.
    /// @return fiatOut The rwaFiat paid.
    function claimEscrow(bytes32 id) external whenNotPaused(id) returns (uint256 ftOut, uint256 fiatOut) {
        (ftOut, fiatOut) = abi.decode(_run(Op.ClaimEscrow, abi.encode(id, msg.sender)), (uint256, uint256));
    }

    /// @notice Sweeps a currency's ssAMM of the value no Guarantor share owns: the FT into the core's parked
    /// FT book, the rwaFiat to the Issuer. Permissionless.
    /// @dev Reverts while the protocol or id is paused.
    /// @return ftToZF The FT credited to the parked FT book, WAD.
    /// @return fiatToIssuer The rwaFiat paid to the Issuer.
    function sweepssAMM(bytes32 id) external whenNotPaused(id) returns (uint256 ftToZF, uint256 fiatToIssuer) {
        (ftToZF, fiatToIssuer) = abi.decode(_run(Op.SweepssAMM, abi.encode(id)), (uint256, uint256));
    }

    /// @notice The PoolManager's callback: makes the one call the entry asked for, inside the lock.
    /// @dev Only the PoolManager may call it, and it calls back only the address that called unlock, so the
    /// payload is always one this contract encoded.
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
        if (op == Op.WriteDown) {
            (address venue, uint256 w, bytes32 evidence) = abi.decode(args, (address, uint256, bytes32));
            metaVifi.writeDown(venue, w, evidence);
            return "";
        }
        if (op == Op.ClaimEscrow) {
            (bytes32 id, address owner) = abi.decode(args, (bytes32, address));
            (uint256 ftOut, uint256 fiatOut) = _claimEscrow(id, owner);
            return abi.encode(ftOut, fiatOut);
        }
        if (op == Op.DeclareTermination) return abi.encode(metaVifi.declareTermination(abi.decode(args, (bytes32))));
        (DataTypes.ThetaOutcome outcome, uint256 vaultTake) = metaVifi.enforceTermination(abi.decode(args, (bytes32)));
        return abi.encode(outcome, vaultTake);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Internal functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Registration, then the Issuer's stake and genesis seed, in the one lock createCurrency opened.
    /// minShares is 1 because the Issuer is the book's first depositor in this lock, so no one can deposit
    /// ahead of it.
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

    /// @dev Asks id's hook to pay owner the legs an exit held back, and names them by token. The hook pays the
    /// owner directly and admits only this contract.
    function _claimEscrow(bytes32 id, address owner) internal returns (uint256 ftOut, uint256 fiatOut) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        (uint256 out0, uint256 out1) = IssAMMEscrow(address(c.ssammKey.hooks)).claimEscrow(owner);
        (ftOut, fiatOut) = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? (out0, out1) : (out1, out0);
    }

    /// @dev Pulls the Issuer's USDC stake, then its rwaFiat seed, in one Permit2 batch. USDC goes first so it
    /// is on the core before the untrusted token's transferFrom runs. The core has already counted the stake
    /// against the float and navL reads no balance, so the balance check is what catches a short pull.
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

    /// @dev The EIP-712 struct hash of the Issuer's witness for p. The rate is the gate's rate for id, which
    /// factory.createCurrency read in this same call to build the genesis.
    function _seedConsentHash(ViFiFactory.CurrencyParams memory p, bytes32 id) internal view returns (bytes32) {
        return keccak256(abi.encode(SEED_CONSENT_TYPEHASH, _currencyParamsHash(p), IRateSource(p.rateSource).rate(id)));
    }

    /// @dev The EIP-712 struct hash of p. Encoded in two halves because sixteen fields and the type hash
    /// exceed the stack; every field is one static word, so the concatenation equals one abi.encode.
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

    /// @dev Reads the core's two pause deadlines, the protocol's first, as the core does. Exclusive at the
    /// deadline: the pause deadline is the first live second. The errors are the ones the ssAMM hook uses for a
    /// refused swap, so a caller sees one set of pause errors.
    function _whenNotPaused(bytes32 id) internal view {
        uint256 until = metaVifi.pausedUntil();
        if (block.timestamp < until) revert Errors.ssAMM__ProtocolPaused(until);
        until = metaVifi.pausedUntilOf(id);
        if (block.timestamp < until) revert Errors.ssAMM__CurrencyPaused(id, until);
    }

    /// @dev The same gate as the core's: one canCall with immediate required, which a scheduled call
    /// through VifiGovernance.execute also passes.
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotAuthorized(msg.sender, msg.sig);
    }
}
