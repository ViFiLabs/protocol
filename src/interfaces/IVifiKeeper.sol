// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The one contract that opens PoolManager locks for ViFi's non-swap work: genesis, depth, realization
/// and termination. Each entry opens one lock for its work, so MetaVifi and the hooks never unlock. Swaps are
/// opened by the swapper's own router
/// @dev Holds no funds and no state. The core settles its own PoolManager deltas inside the lock, and the
/// Issuer's seed and Guarantor deposits move straight from the owner to the core. The Issuer consents by a
/// Permit2 signature over the currency's parameters and genesis rate, so naming an address as Issuer moves
/// nothing it did not sign for. The only allowance this contract spends is a Guarantor's, from that Guarantor's
/// own addLiquidity call. The Guarantor entries carry no role gate, only the Guardian pause, and pass msg.sender
/// to the core as the owner, so an account can move only its own shares. The core admits this contract by the
/// address MetaVifi.setKeeper binds once, not by a role, and the factory's createCurrency admits that address
/// alone. VifiGovernance.bindKeeper gives createCurrency and writeDown to the Curator and addDepth and
/// removeDepth to the Allocator
interface IVifiKeeper is IUnlockCallback {
    /// @notice Registers a currency through the factory and seeds its ssAMM with the Issuer's funds, inside one
    /// lock
    /// @dev Curator only. The Issuer consents by signature, never by allowance: permit funds this currency, with
    /// these parameters, at this genesis rate, once, before its deadline. Permit2 refuses an Issuer that did not
    /// sign, a changed field or another rate, and checks an Issuer with code through EIP-1271. The Issuer also
    /// pays a USDC stake of 10% of the provision. Reverts with Keeper__IssuerStakeShort if the core's USDC rose
    /// by less, and Keeper__GenesisDilutesVault if navL fell across the genesis. The seed enters as ordinary
    /// Guarantor shares owned by the Issuer, under the same cooldown as any other. A scheduled admission's
    /// permit deadline must fall after the Curator's execution delay
    /// @param p The currency's parameters
    /// @param permit The Issuer's signed consent to fund the genesis
    /// @return id The registered currency id
    function createCurrency(ViFiFactory.CurrencyParams calldata p, VifiKeeper.IssuerPermit calldata permit)
        external
        returns (bytes32 id);

    /// @notice Runs MetaVifi.addDepth inside one lock
    /// @dev Allocator only. The Allocator supplies an inclusive band around the intended live vpAMM sqrt price.
    /// The current price is read from the vpAMM's reserves in this transaction before the lock opens, and a swap
    /// can move it, so the band is the bound on it
    /// @param id The currency
    /// @param usdcFromHub The hub dollars to spend, in USDC 6 dp
    /// @param minSqrtPriceX96 The lowest vpAMM sqrt price the call accepts, in Q64.96
    /// @param maxSqrtPriceX96 The highest vpAMM sqrt price the call accepts, in Q64.96
    /// @return rPooled The redemption tokens added to the pool, WAD
    /// @return fPooled The fiat tokens added to the pool, WAD
    function addDepth(bytes32 id, uint256 usdcFromHub, uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96)
        external
        returns (uint256 rPooled, uint256 fPooled);

    /// @notice Runs MetaVifi.removeDepth inside one lock
    /// @dev Allocator only. The pool can deliver one wei less than asked, so act on the returned amounts, not on
    /// rOut
    /// @param id The currency
    /// @param rOut The redemption tokens to exercise, WAD
    /// @return rExercised The redemption tokens exercised, WAD
    /// @return usdcToHub The dollars added to the hub, in USDC 6 dp
    function removeDepth(bytes32 id, uint256 rOut) external returns (uint256 rExercised, uint256 usdcToHub);

    /// @notice Runs MetaVifi.realizeForLoss inside a fresh lock
    /// @dev Permissionless. The core admits it only through this contract
    /// @return realized The amount raised and written down, in USDC 6 dp
    /// @return unmet The part of the loss not placed, in USDC 6 dp
    function realizeForLoss() external returns (uint256 realized, uint256 unmet);

    /// @notice Runs MetaVifi.markYield inside a fresh lock
    /// @dev Permissionless. A mark can unwind depth and read live pool reserves, so the core admits it only
    /// through this contract, in a fresh lock: nothing can move the vpAMM ahead of its reads in the same lock
    /// @return y The gain recognized, in USDC 6 dp
    function markYield() external returns (uint256 y);

    /// @notice Runs MetaVifi.writeDown inside a fresh lock
    /// @dev Curator only, so it waits the Curator delay and the Guardian can cancel it. w is the Curator's
    /// judgment, which the core cannot check
    /// @param venue The venue's adapter
    /// @param w The venue's value, in USDC 6 dp, from zero to its watermark
    /// @param evidence A hash of the off-chain basis for w, emitted and not checked
    function writeDown(address venue, uint256 w, bytes32 evidence) external;

    /// @notice Terminates a currency the Guardian has co-signed, on the Curator's behalf
    /// @dev Curator only. The core requires this contract and the co-sign; this entry requires a Curator and
    /// emits its address, so the chain shows both roles. Termination is not a timelocked action, so the Curator's
    /// execution delay does not apply. Reverts with Keeper__NotCurator for any other caller
    /// @param id The currency to terminate
    /// @return vaultTake The amount the Vault's share was paid to the float, in USDC 6 dp
    function declareTermination(bytes32 id) external returns (uint256 vaultTake);

    /// @notice Terminates a paused currency the Guardian has co-signed, at a lock rate the Curator chooses
    /// @dev Curator only. The Curator chooses the rate every holder is paid at, inside the band the core checks:
    /// no lower than the protocol rate and no higher than the average rate an exit of all the circulating fiat
    /// would pay through the vpAMM. lockedD is fiat per redemption token, WAD, the scale of the spot lock the other
    /// doors use. The core reverts unless the protocol or id is paused and the co-sign is still valid, and at any
    /// rate while a loss past the vault's claim stands or a venue that holds value does not answer. It emits the
    /// Curator's address and the rate, so the chain shows who set it. Termination is not a timelocked action, so
    /// the Curator's execution delay does not apply. Reverts with Keeper__NotCurator for any other caller
    /// @param id The currency to terminate
    /// @param lockedD The rate to lock, fiat per redemption token, WAD
    /// @return vaultTake The amount the Vault's share was paid to the float, in USDC 6 dp
    function terminateAt(bytes32 id, uint256 lockedD) external returns (uint256 vaultTake);

    /// @notice Runs the termination rule for id
    /// @dev Permissionless. It opens a fresh lock for the one call, and PoolManager.unlock refuses to open inside
    /// another lock, so nothing can swap the vpAMM ahead of the rate a close locks in the same lock
    /// @param id The currency to check
    /// @return outcome What the call did
    /// @return vaultTake The amount the Vault's share was paid to the float when it terminates, else zero, in
    /// USDC 6 dp
    function enforceTermination(bytes32 id) external returns (DataTypes.ThetaOutcome outcome, uint256 vaultTake);

    /// @notice Deposits both legs into id's ssAMM for shares owned by the caller
    /// @dev Permissionless. Pulls both legs from the caller onto the core, then makes the deposit inside one lock.
    /// The caller approves this contract for ftAmount FT and fiatAmount rwaFiat beforehand. The legs go straight
    /// to the core before the lock opens, so this contract never holds them. Reverts ssAMM__ProtocolPaused or
    /// ssAMM__CurrencyPaused while the protocol or id is paused, before any leg moves. The genesis deposit of
    /// createCurrency does not come through here, so a pause does not stop it
    /// @param id The currency whose ssAMM receives the deposit
    /// @param ftAmount The FT leg, WAD
    /// @param fiatAmount The rwaFiat leg, in the token's own decimals
    /// @param minShares The fewest shares the deposit may mint
    /// @return shares The shares minted to the caller
    function addLiquidity(bytes32 id, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        external
        returns (uint256 shares);

    /// @notice Starts the caller's exit: settles their rent and moves shares to pending, which starts the cooldown
    /// @dev Permissionless. Reverts while the protocol or id is paused, as addLiquidity does
    /// @param id The currency whose ssAMM the shares are in
    /// @param shares The active shares to move to pending
    /// @return unlockAt When removeLiquidity can pay the caller's pending shares, in Unix seconds
    function requestRemoveLiquidity(bytes32 id, uint256 shares) external returns (uint256 unlockAt);

    /// @notice Pays the caller their pro-rata share of both ssAMM reserves for their pending shares, once the
    /// cooldown has run
    /// @dev Permissionless. The hook pays the caller directly. Reverts while the protocol or id is paused. A
    /// request made before the pause keeps its unlock time: the pause does not move it, and the caller is paid
    /// once the pause has ended and the cooldown has run. A leg whose token refuses the transfer is held for the
    /// caller, and claimEscrow pays it later
    /// @param id The currency whose ssAMM the shares are in
    /// @param minFt The least FT the payout may carry, WAD
    /// @param minFiat The least rwaFiat the payout may carry, in the token's own decimals
    /// @return ftOut The FT paid now, WAD; zero if it was held back
    /// @return fiatOut The rwaFiat paid now, in the token's own decimals; zero if it was held back
    function removeLiquidity(bytes32 id, uint256 minFt, uint256 minFiat)
        external
        returns (uint256 ftOut, uint256 fiatOut);

    /// @notice Pays the caller their pro-rata share of a terminated currency's ssAMM reserves, for all their
    /// shares, active and pending, with no cooldown
    /// @dev Permissionless. Reverts while the protocol or id is paused. The pause itself does not change the
    /// claim. A leg whose token refuses the transfer is held for the caller, and claimEscrow pays it later
    /// @param id The terminated currency
    /// @return ftOut The FT paid now, WAD; zero if it was held back
    /// @return fiatOut The rwaFiat paid now, in the token's own decimals; zero if it was held back
    function claimBook(bytes32 id) external returns (uint256 ftOut, uint256 fiatOut);

    /// @notice Pays the caller each leg an exit could not pay because its token refused the transfer: a frozen or
    /// blocklisted rwaFiat, for instance. A leg the token still refuses stays held for a later claim
    /// @dev Permissionless. Reverts while the protocol or id is paused, with ssAMM__NothingEscrowed when nothing
    /// is held for the caller, and with ssAMM__EscrowRefused, changing nothing, when no leg could be paid. The
    /// hook forwards all the gas it is given to the token
    /// @param id The currency whose ssAMM holds the legs
    /// @return ftOut The FT paid, WAD; zero if held or not owed
    /// @return fiatOut The rwaFiat paid, in the token's own decimals; zero if held or not owed
    function claimEscrow(bytes32 id) external returns (uint256 ftOut, uint256 fiatOut);

    /// @notice Sweeps a currency's ssAMM of the value no Guarantor share owns: the FT into the core's parked FT
    /// book, the rwaFiat to the Issuer
    /// @dev Permissionless. Reverts while the protocol or id is paused
    /// @param id The currency whose ssAMM is swept
    /// @return ftToZF The FT credited to the parked FT book, WAD
    /// @return fiatToIssuer The rwaFiat paid to the Issuer, in the token's own decimals
    function sweepssAMM(bytes32 id) external returns (uint256 ftToZF, uint256 fiatToIssuer);

    /// @notice The PoolManager's callback: makes the one call the entry asked for, inside the lock
    /// @dev Only the PoolManager may call it, and it calls back only the address that called unlock, so the
    /// payload is always one this contract encoded. Reverts with Keeper__NotPoolManager for any other caller
    /// @param data The payload this contract encoded for the entry
    /// @return The ABI-encoded result of the call the entry asked for
    function unlockCallback(bytes calldata data) external override returns (bytes memory);

    /// @notice Returns the PoolManager whose locks this contract opens
    /// @return The PoolManager
    function poolManager() external view returns (IPoolManager);

    /// @notice Returns the core this contract drives
    /// @return The core
    function metaVifi() external view returns (MetaVifi);

    /// @notice Returns the factory createCurrency registers through
    /// @return The factory
    function factory() external view returns (ViFiFactory);

    /// @notice Returns Uniswap's canonical Permit2, through which the Issuer's stake and seed are pulled
    /// @return The Permit2 contract
    function permit2() external view returns (ISignatureTransfer);

    /// @notice Returns the core's USDC, the Issuer's genesis stake
    /// @return The USDC token address
    function usdc() external view returns (address);
}
