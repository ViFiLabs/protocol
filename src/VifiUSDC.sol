// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {IERC7540Operator, IERC7540Redeem} from "src/interfaces/erc7540/IERC7540.sol";
import {VifiUSDCStorage, USDC_TO_WAD, SHARE_PRICE_TO_USDC} from "src/VifiUSDCStorage.sol";

/// @notice The whole of `MetaVifi`'s surface that `vifiUSDC` reaches, and the whole of the
/// coupling between the two contracts. Declared inline rather than imported from `MetaVifi`, which
/// would drag the entire v4 stack into a contract that touches none of it.
/// @dev NAMED FOR THE SURFACE, NOT THE CONTRACT. `src/interfaces/IMetaVifi.sol` already exists and
/// is `MetaVifi`'s event declaration site; this is the float-facing slice the vault consumes, which
/// is a different and much smaller thing. Calling it `IVifiCore` was wrong twice over -- the core
/// is `MetaVifi`, and this was never the whole of it.
/// @dev THIS LIST IS THE ACCESS INVARIANT, ENFORCED BY TOPOLOGY RATHER THAN BY DISCIPLINE. Canon
/// requires that the share ledger reach no VFE bucket, no AYC position and no Guarantor book
/// (`core-maths.md` section 5.4). Here that is not a rule anyone has to remember: `drawFloat` is
/// the only asset-moving function on the far side of this boundary, it reaches `A_U` and nothing
/// else, and no other function that moves value is declared. A path that does not exist cannot be
/// taken by mistake.
interface IMetaVifiFloat {
    /// @dev Canon's `N = A_U + Sum_i NAV_LP(i)` (Definition 11), 18 dp WAD, unfloored. The ONE
    /// NAV read: every share operation in this contract prices against it.
    function nav() external view returns (uint256);

    /// @dev The protocol-wide Guardian pause, as its deadline: the protocol is stopped while
    /// `block.timestamp < pausedUntil()` and live from that instant on, the same exclusive reading
    /// `MetaVifi` gates its own doors with. Per-VFE pauses deliberately do NOT gate this contract:
    /// one impaired VFE is a sourcing problem for the keeper, not a reason to freeze a share
    /// ledger that spans all of them.
    function pausedUntil() external view returns (uint256);

    /// @dev Reserve up to `ceiling` of the unreserved float against this vault's fulfilled
    /// obligations, returning what was actually held back. Ceiling-shaped, so a short float
    /// answers with less rather than reverting -- which is the delay rule, not a failure.
    function reserveFloat(uint256 ceiling) external returns (uint256 reserved);

    /// @dev Deposited USDC into `A_U`. MetaVifi PULLS, so the caller approves first.
    function putFloat(uint256 amount) external;

    /// @dev USDC out of `A_U`, to pay a claim. The one privileged asset-moving call on this
    /// boundary, and the reason the boundary is auditable at all.
    function drawFloat(uint256 amount) external;

    /// @dev Books a fee as an `A_U -> psi_U` reclassification. Never called while every fee is
    /// zero, which is how this contract ships.
    function accrueManagerFee(uint256 amount) external;

    /// @dev Canon Remark 8a's observation gate over every term `nav()` sums: true only when every
    /// contributing mark is behind the vpAMM door AND unmoved by a user-routed leg this block
    /// (ruled 2026-09-22). The seventh boundary crossing, and a read rather than a move: the
    /// synchronous deposit reverts on it, and `requestDeposit` is the way in while it is false.
    function marksClean() external view returns (bool);
}

/// @notice `vifiUSDC`: the assetless ERC-7540 share ledger over `MetaVifi`'s float.
/// @dev DEPOSITS ARE SYNCHRONOUS AND REDEMPTIONS ARE NOT, and the asymmetry is structural rather
/// than incidental: an inflow needs no sourcing and an outflow does. A deposit mints at the live
/// price; a redemption joins an epoch, waits out a cooldown sized to the slowest admitted AYC's
/// redemption latency, and is priced when it is paid.
/// @dev THE CUTOFF FIXES QUANTITY AND NEVER PRICE. That one rule is what the epoch machine exists
/// for. A request-time price is precisely the bank-run subsidy -- it pays the first mover out at a
/// stale-high mark and leaves the loss with whoever stayed -- so a request here stores a share
/// count, and the price is discovered at payment from the corrected marks.
/// @dev NOTHING IS LOCKED AND THERE IS NO EXITER-SPECIFIC HAIRCUT. A pending redeemer bears the
/// same NAV movement as a holder who stayed, from request until the price is struck. Note what
/// that does and does not forbid: canon rules out a PRICE that differs for the person leaving,
/// not a disclosed, symmetric, capped fee, which Definition 14 provides for and which ships here
/// at zero.
/// @dev IT EXTENDS OZ's `ERC4626` RATHER THAN RESTATING IT. The synchronous half of this vault is
/// an ordinary 4626 vault whose assets happen to live on another contract, and `ERC4626` is
/// already vendored and audited. Inheriting it takes the `asset`/`decimals` plumbing, the
/// deposit/mint entry points, the max/preview surface and the `IERC4626` events off this file, and
/// -- the reason that matters -- it takes the virtual-offset conversion SHAPE off it too. The
/// hand-rolled version of that arithmetic opened this vault at a thousand shares per dollar until
/// it was caught.
/// @dev THE ASYNC HALF IS OURS AND OVERRIDES CLEANLY. `withdraw` and `redeem` keep their 4626
/// selectors and take ERC-7540's `controller` semantics, the two async previews revert by design,
/// and `maxWithdraw`/`maxRedeem` answer from the claimant's head epoch instead of its balance.
/// @dev THE SHARE CARRIES ERC-2612 PERMIT, and the reason is that this contract is immutable.
/// Permit buys nothing for `vifiUSDC`'s own flows -- ERC-7540's operator model already covers
/// delegation, and covers it better -- so its value is entirely external: the vifiUSDC-USDC
/// secondary pool, routers and aggregators that want to pull shares in one transaction. That
/// makes the decision asymmetric rather than balanced. Adding it costs a few hundred bytes
/// against thirteen kilobytes of margin; omitting it is permanent for this deployment, and
/// undoing that omission means redeploying and migrating every share.
contract VifiUSDC is ERC4626, ERC20Permit, VifiUSDCStorage, IVifiUSDC, IERC165, IERC7540Operator, IERC7540Redeem {
    using SafeERC20 for IERC20;

    constructor(address _metaVifi, address _usdc, uint64 _cooldown, uint64 _epochLength)
        ERC20("ViFi USDC", "vifiUSDC")
        ERC20Permit("ViFi USDC")
        ERC4626(IERC20(_usdc))
        VifiUSDCStorage(_metaVifi, _usdc, _cooldown, _epochLength)
    {}

    /*·································· access gates ···································*/

    /// @dev Delegates to an internal check rather than inlining the comparison, which is the
    /// house pattern for a modifier used more than once: the body is emitted once instead of at
    /// every site, and against a 24 KB wall that is not a micro-optimization.
    modifier onlyDeployer() {
        _onlyDeployer();
        _;
    }

    function _onlyDeployer() internal view {
        if (msg.sender != deployer) revert NotDeployer();
    }

    /// @dev EVERY MUTATING ENTRY READS THE FLAG DIRECTLY, exits included and deliberately so
    /// (INV14). Reading it at each entry rather than caching it is what makes the completeness
    /// claim checkable: there is no path that inherited a stale answer. That exits freeze under a
    /// pause is a real cost to disclose, and the auto-expiry core-side is its counterweight.
    function _requireNotPaused() internal view {
        if (block.timestamp < IMetaVifiFloat(metaVifi).pausedUntil()) revert ProtocolPaused();
    }

    /*································ the epoch machine ································*/

    /// @inheritdoc IVifiUSDC
    function rollOpenEpoch() public returns (uint64) {
        uint64 index = epochIndex;
        uint64 length = epochLength;
        uint64 cd = cooldown;

        // `>=` rather than `>`: a request landing exactly ON the cutoff belongs to the next
        // batch. The window is half-open, so the instant that closes one opens the next and no
        // timestamp belongs to both.
        while (block.timestamp >= epochs[index].cutoffTime) {
            uint64 previousCutoff = epochs[index].cutoffTime;
            index += 1;
            // FIXED CADENCE, measured from the previous cutoff and never from `block.timestamp`.
            // Windows are therefore contiguous and drift-free, and the cost -- empty epochs
            // across an idle stretch -- is the cheap half of the trade: an empty batch fulfils
            // trivially. Measuring from `now` instead would drift with whenever someone happened
            // to call, and open an ambiguous dead zone between windows.
            uint64 cutoff = previousCutoff + length;
            uint64 eligible = cutoff + cd;
            epochs[index].cutoffTime = cutoff;
            epochs[index].eligibleTime = eligible;
            emit EpochOpened(index, cutoff, eligible);
        }

        if (index != epochIndex) epochIndex = index;
        return index;
    }

    /*·································· configuration ··································*/

    /// @inheritdoc IVifiUSDC
    function setEpochTiming(uint64 _cooldown, uint64 _epochLength) external onlyDeployer {
        _checkEpochTiming(_cooldown, _epochLength);
        // Roll first, so the change takes effect from the NEXT epoch to open rather than
        // retroactively. An epoch already open keeps the deadlines it was opened with, which is
        // what stops a retiming from moving a cutoff someone has already committed against.
        rollOpenEpoch();
        cooldown = _cooldown;
        epochLength = _epochLength;
        emit EpochTimingSet(_cooldown, _epochLength);
    }

    /// @inheritdoc IVifiUSDC
    function setFees(uint16 _entryFeeBps, uint16 _exitFeeBps, uint16 _mgmtFeeBps, uint16 _perfFeeBps)
        external
        onlyDeployer
    {
        if (_entryFeeBps > MAX_ENTRY_FEE_BPS) revert FeeAboveCap(_entryFeeBps, MAX_ENTRY_FEE_BPS);
        if (_exitFeeBps > MAX_EXIT_FEE_BPS) revert FeeAboveCap(_exitFeeBps, MAX_EXIT_FEE_BPS);
        if (_mgmtFeeBps > MAX_MGMT_FEE_BPS) revert FeeAboveCap(_mgmtFeeBps, MAX_MGMT_FEE_BPS);
        if (_perfFeeBps > MAX_PERF_FEE_BPS) revert FeeAboveCap(_perfFeeBps, MAX_PERF_FEE_BPS);

        // Settle what the OLD rates earned before the new ones take effect, or a raise would bill
        // the elapsed stretch at a rate that was not in force for it.
        _accrueTimeFees();

        entryFeeBps = _entryFeeBps;
        exitFeeBps = _exitFeeBps;
        mgmtFeeBps = _mgmtFeeBps;
        perfFeeBps = _perfFeeBps;
        emit FeesSet(_entryFeeBps, _exitFeeBps, _mgmtFeeBps, _perfFeeBps);
    }

    /*································ ERC-7540 operators ································*/

    /// @notice Grant or revoke `operator`'s authority over the caller's requests and claims.
    function setOperator(address operator, bool approved) external override returns (bool) {
        if (operator == msg.sender) revert SelfOperator();
        operators[msg.sender][operator] = approved;
        emit OperatorSet(msg.sender, operator, approved);
        return true;
    }

    /// @notice Whether `operator` may act for `controller`.
    function isOperator(address controller, address operator) external view override returns (bool) {
        return operators[controller][operator];
    }

    /// @dev The one authorization rule behind every request and every claim: you are the
    /// principal, or the principal has approved you. An ERC-20 allowance is deliberately NOT
    /// sufficient -- it authorizes moving shares, not standing in someone's place to direct where
    /// their redemption proceeds land.
    function _authorized(address controller) internal view {
        if (msg.sender != controller && !operators[controller][msg.sender]) revert NotAuthorized(controller);
    }

    /*····································· pricing ·····································*/

    /// @inheritdoc IVifiUSDC
    function liveNav() public view returns (uint256) {
        uint256 booked = IMetaVifiFloat(metaVifi).nav();
        // Two things `nav()` counts that no outstanding share is backed by: cash owed to
        // redeemers whose shares have burned, and cash deposited by requesters whose shares do
        // not exist yet. Both are netted, and for the same reason -- see `pendingDepositAssets`.
        uint256 senior = (outstandingObligation + pendingDepositAssets) * USDC_TO_WAD; // widening is exact
        // SATURATES RATHER THAN REVERTING, and the distinction matters more than it looks. An
        // obligation is struck once, at one moment's price, while `nav()` keeps moving
        // underneath it -- so `nav()` can fall below it with no write-down anywhere. An
        // unclamped subtraction would take down `totalAssets`, both conversions and the deposit
        // gate at once, which reports nothing and hides the state. At the floor the remaining
        // holders' equity genuinely is zero: the queue is owed more than the Vault claim holds.
        return booked > senior ? booked - senior : 0;
    }

    /// @inheritdoc IVifiUSDC
    /// @dev Computed in WAD directly rather than as `_convertToAssets(1 share)`, which would
    /// floor to 6 dp and then widen back -- throwing away twelve digits of a number nothing
    /// settles against and everything reads.
    function sharePrice() public view returns (uint256) {
        return Math.mulDiv(liveNav() + _virtualAssets(), 1e18, totalSupply() + 10 ** _decimalsOffset());
    }

    /*······································· fees ······································*/

    /// @dev The two time-based fees, settled lazily on touch. Both are `A_U -> psi_U`
    /// reclassifications (canon's R-2), so `N` falls with `A_U` and the holders pay them by
    /// price rather than by dilution -- no share is ever minted to a manager here.
    /// @dev IT SETTLES BEFORE ANY RATE CHANGE AND BEFORE ANY MINT OR BURN, which is what keeps it
    /// honest in both directions: a raise cannot bill the elapsed stretch at a rate that was not
    /// in force for it, and a depositor cannot arrive just before a large accrual and pay a share
    /// of a fee that was earned on someone else's capital.
    /// @dev THE HIGH-WATER MARK IS TAKEN PRE-FEE AND NEVER RESET (canon's Remark 9). Pre-fee is
    /// marginally the conservative side -- the next gain must clear the peak the fee was charged
    /// at, not the price left behind after charging it -- and never resetting is what stops a
    /// drawdown and recovery from being billed twice as a gain.
    function _accrueTimeFees() internal {
        uint64 last = lastFeeAccrual;
        uint64 present = uint64(block.timestamp);
        if (present == last) return;

        uint16 mgmt = mgmtFeeBps;
        uint16 perf = perfFeeBps;
        uint256 supply = totalSupply();
        lastFeeAccrual = present;
        if ((mgmt == 0 && perf == 0) || supply == 0) return;

        uint256 booked = liveNav();
        uint256 owed; // WAD

        if (mgmt != 0) {
            owed = Math.mulDiv(booked, uint256(mgmt) * (present - last), uint256(BPS) * 365 days);
        }
        if (perf != 0) {
            uint256 price = Math.mulDiv(booked + _virtualAssets(), 1e18, supply + 10 ** _decimalsOffset());
            if (price > highWaterMark) {
                owed += Math.mulDiv(Math.mulDiv(price - highWaterMark, supply, 1e18), perf, BPS);
                highWaterMark = price;
            }
        }

        // FLOORED, so the residue stays with the holders rather than the purse. The fee debits
        // `A_U`, the same float redemptions draw from, so this also rounds in the direction that
        // keeps the backing behind the senior claims intact.
        uint256 owedAssets = owed / USDC_TO_WAD;
        if (owedAssets != 0) IMetaVifiFloat(metaVifi).accrueManagerFee(owedAssets);
    }

    /// @dev The virtual offset of the OZ inflation mitigation. The donation half of the classic
    /// ERC-4626 attack is already dead here -- `nav()` reads MetaVifi's booked ledgers and not a
    /// token balance, so sending USDC to either contract moves nothing (INV9) -- but the
    /// share-side rounding on a tiny supply is a separate problem, and this is what closes it.
    /// @notice 18, being the 6-decimal asset plus the 12-decimal offset.
    /// @dev THE OVERRIDE IS A LINEARIZATION REQUIREMENT, NOT A BEHAVIOUR CHANGE. Adding
    /// `ERC20Permit` gives this contract a second inheritance path to `ERC20`, so solc can no
    /// longer pick `ERC4626`'s answer on its own and demands the choice be stated. The answer is
    /// `ERC4626`'s, unchanged.
    function decimals() public view override(ERC4626, ERC20) returns (uint8) {
        return ERC4626.decimals();
    }

    /// @dev Twelve, so `decimals()` answers 18 over a 6-dp asset and the virtual share side is
    /// `10**12`. Paired with `_virtualAssets()`'s `1e12` WAD, the ratio is one share per dollar,
    /// which is canon's Definition 11 opening price.
    function _decimalsOffset() internal pure override returns (uint8) {
        return 12;
    }

    /// @dev The virtual assets standing opposite the virtual shares, in WAD.
    /// @dev IT IS `1e12` AND NOT OZ's `1`, because the denominator here is WAD rather than the
    /// 6-dp `totalAssets()` OZ divides by. One 6-dp asset unit IS `1e12` WAD, so this is the same
    /// virtual asset expressed in the domain the override works in, and the pair's ratio -- which
    /// is what sets the opening price -- is unchanged.
    function _virtualAssets() internal pure returns (uint256) {
        return USDC_TO_WAD;
    }

    /// @dev Shares from assets at the live netted ratio, both terms WAD. `assets` arrives as
    /// USDC-6 and is widened exactly; the virtual offset is added to both sides so a supply of
    /// zero is not a special case in the arithmetic.
    /// @dev OZ's conversion, moved into the WAD domain. The shape is theirs -- `totalSupply()`
    /// plus the virtual shares over the assets plus the virtual assets -- and only the denominator
    /// changes: it divides by the UNFLOORED WAD nav rather than by the 6-dp `totalAssets()`.
    /// @dev THAT IS NOT A PREFERENCE, IT IS THE POLICY. vificore section 6.6 rules on it directly:
    /// "flooring `N` understates it, which on the deposit path mints more shares and so rounds
    /// toward the depositor, against the policy". `totalAssets()` must return asset units to
    /// satisfy ERC-4626, so using it as the divisor would reintroduce exactly the floor that
    /// `nav()` exists to avoid.
    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view override returns (uint256) {
        return Math.mulDiv(
            assets * USDC_TO_WAD, totalSupply() + 10 ** _decimalsOffset(), liveNav() + _virtualAssets(), rounding
        );
    }

    /// @dev Assets from shares at the same ratio, returning USDC-6.
    /// @dev The inverse, in the same domain and with the same pair.
    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view override returns (uint256) {
        return Math.mulDiv(shares, liveNav() + _virtualAssets(), totalSupply() + 10 ** _decimalsOffset(), rounding)
            / USDC_TO_WAD;
    }

    /*···································· deposit leg ··································*/

    /// @notice Mint shares for `assets` USDC at the live price.
    /// @dev PRICE-INVARIANT (canon's Proposition 10): this moves `p` only by the rounding, and
    /// the rounding goes the holders' way. That is the whole reason the deposit leg can be
    /// synchronous while the redemption leg cannot -- an inflow dilutes nobody, so it needs no
    /// batching, no cooldown and no sourcing.
    /// @dev THE ASSETS KEEP LANDING IN `A_U` THROUGHOUT AN EPOCH'S COOLDOWN, which is what makes
    /// Tier-0 netting work: stakes fund unstakes, and only the NET shortfall ever walks the
    /// sourcing ladder.
    function deposit(uint256 assets, address receiver) public override returns (uint256 shares) {
        _requireNotPaused();
        if (assets == 0) revert ZeroAssets();
        // THE OBSERVATION GATE (Definition 11, amended 2026-09-21, docs#159). It REVERTS rather
        // than degrading the call in place: a synchronous deposit returns the shares it mints
        // (ERC-4626), and a degraded call would mint none, so it would report an outcome it did
        // not produce. The deposit still has a way in -- `requestDeposit`, at the next epoch's
        // strike -- and the error names it, so the revert is a delay rather than a denial.
        // THE COST, STATED RATHER THAN HIDDEN: an unclean mark is not only an unmigrated venue.
        // A user's expansion through the permissionless router moves a pool as the core's own
        // leg, so anyone can make this revert for a block at the price of an expansion's fees,
        // and a contract depositing inside a larger transaction fails for that block.
        if (!IMetaVifiFloat(metaVifi).marksClean()) revert MarksNotClean();
        rollOpenEpoch();

        uint256 supply = totalSupply();
        // A first deposit has no price to divide by, so the floor is what stops a dust seed from
        // setting one. Afterwards a zero `N_live` means the queue is owed more than the Vault
        // claim holds and the remaining equity genuinely is zero -- there is no honest price to
        // mint against, and recovery is a governance matter rather than an arithmetic one.
        if (supply == 0) {
            if (assets < MIN_FIRST_DEPOSIT) revert FirstDepositTooSmall(assets, MIN_FIRST_DEPOSIT);
        } else if (liveNav() == 0) {
            revert PriceUndefined();
        }

        _accrueTimeFees();

        uint256 fee = Math.mulDiv(assets, entryFeeBps, BPS);
        uint256 net = assets - fee;

        // ROUNDED DOWN, which is the vault's favour: fewer shares for the same dollars leaves the
        // residue with the existing holders. A share that can trade below par has no safe
        // direction to round the other way.
        shares = _convertToShares(net, Math.Rounding.Floor);
        if (shares == 0) revert ZeroShares();

        _mint(receiver, shares);

        // THE WHOLE DEPOSIT GOES TO THE FLOAT AND THE FEE IS RECLASSIFIED OUT OF IT, rather than
        // the fee being held back here. `accrueManagerFee` is an `A_U -> psi_U` move, so the
        // dollars have to be in `A_U` before it can move them: sending only the net would credit
        // the purse against money that never arrived, and strand the fee in this contract in
        // breach of INV3. Net effect is canon's deposit row exactly -- `A_U += d - f_en*d`,
        // `psi_U += f_en*d` -- reached in two steps instead of one.
        IERC20(usdc).safeTransferFrom(msg.sender, address(this), assets);
        IERC20(usdc).forceApprove(metaVifi, assets);
        IMetaVifiFloat(metaVifi).putFloat(assets);
        if (fee != 0) IMetaVifiFloat(metaVifi).accrueManagerFee(fee);

        emit Deposit(msg.sender, receiver, net, shares);
    }

    /// @notice Mint exactly `shares`, paying whatever they cost at the live price.
    function mint(uint256 shares, address receiver) public override returns (uint256 assets) {
        // Rounded UP: the buyer covers the residue rather than the holders subsidising it.
        assets = _convertToAssets(shares, Math.Rounding.Ceil);
        if (assets == 0) revert ZeroAssets();
        // Re-entering through `deposit` keeps ONE implementation of the deposit path. The share
        // count it computes can differ from `shares` by the rounding, and it is the authority --
        // quoting one number and minting another is how 4626 wrappers drift from their own
        // previews.
        return deposit(assets, receiver) == 0 ? 0 : assets;
    }

    /*·································· redemption leg ··································*/

    /// @notice Escrow `shares` into the open epoch; the claim settles at that epoch's price.
    /// @dev IT RETURNS AN EPOCH INDEX AS THE `requestId`, which is what makes the ERC-7540
    /// fungibility rule hold: the standard discriminates a request by `(requestId, controller)`,
    /// and every request sharing an epoch becomes claimable at the same moment, at the same
    /// price, at the same pro-rata rate. Two epochs need two ids because they may settle at
    /// different times and different prices. Zero is never returned, so it stays available as the
    /// standard's "no request" sentinel.
    /// @dev THE SHARES MOVE TO ESCROW AND ARE NOT BURNED, and the difference is the no-haircut
    /// rule in code. Escrowed shares stay in `totalSupply()`, so a pending redeemer keeps bearing
    /// NAV movement exactly as a holder who stayed does, right up until the price is struck.
    /// Burning at request would freeze their claim and hand them a stale-price exit.
    function requestRedeem(uint256 shares, address controller, address owner)
        external
        override
        returns (uint256 requestId)
    {
        _requireNotPaused();
        if (shares == 0) revert ZeroShares();
        if (owner != msg.sender && !operators[owner][msg.sender]) revert NotAuthorized(owner);

        uint64 epoch = rollOpenEpoch();
        _transfer(owner, address(this), shares);

        if (!epochQueued[epoch][controller]) {
            epochQueued[epoch][controller] = true;
            controllerEpochs[controller].push(epoch);
        }
        requested[epoch][controller] += shares;
        epochs[epoch].sharesRequested += shares;

        emit RedeemRequest(controller, owner, epoch, msg.sender, shares);
        return epoch;
    }

    /// @notice ERC-7540's deposit request: take `assets` now, mint shares at the next epoch's
    /// strike. The way in while `deposit` is refusing on an unclean mark, and available always.
    /// @dev THE DOLLARS REACH THE FLOAT AT REQUEST TIME, the shares at the strike. Stakes fund
    /// unstakes, and this contract holds no USDC outside a settlement (INV3), so the cash goes
    /// to `A_U` now exactly as a synchronous deposit's does. What waits is the share count, and
    /// `pendingDepositAssets` is what keeps the gap from being a gift to existing holders.
    /// @dev THE ENTRY FEE IS BOOKED NOW, at the same rate as the synchronous path. A deposit
    /// that had to be requested pays what it would have paid had the marks been clean; the fee
    /// is not a function of which door the depositor came through.
    /// @dev NO MARKS CHECK, and that is the point. This path prices at the strike, which
    /// Definition 12 gates on its own terms; it is the entry that works when the synchronous one
    /// cannot.
    function requestDeposit(uint256 assets, address controller, address owner) external returns (uint256 requestId) {
        _requireNotPaused();
        if (assets == 0) revert ZeroAssets();
        if (owner != msg.sender && !operators[owner][msg.sender]) revert NotAuthorized(owner);
        if (totalSupply() == 0 && assets < MIN_FIRST_DEPOSIT) revert FirstDepositTooSmall(assets, MIN_FIRST_DEPOSIT);

        uint64 epoch = rollOpenEpoch();
        _accrueTimeFees();

        uint256 fee = Math.mulDiv(assets, entryFeeBps, BPS);
        uint256 net = assets - fee;

        if (!depositQueued[epoch][controller]) {
            depositQueued[epoch][controller] = true;
            depositEpochs[controller].push(epoch);
        }
        depositRequested[epoch][controller] += net;
        epochs[epoch].assetsRequested += net;
        pendingDepositAssets += net;

        IERC20(usdc).safeTransferFrom(owner, address(this), assets);
        IERC20(usdc).forceApprove(metaVifi, assets);
        IMetaVifiFloat(metaVifi).putFloat(assets);
        if (fee != 0) IMetaVifiFloat(metaVifi).accrueManagerFee(fee);

        emit DepositRequest(controller, owner, epoch, msg.sender, net);
        return epoch;
    }

    /// @inheritdoc IVifiUSDC
    function fulfillEpoch() external {
        _requireNotPaused();
        rollOpenEpoch();

        uint64 epoch = settlementEpoch;
        Epoch storage current = epochs[epoch];
        if (current.fulfilled) revert AlreadyFulfilled(epoch);
        if (block.timestamp < current.eligibleTime) revert EpochNotEligible(epoch, current.eligibleTime);

        _accrueTimeFees();

        uint256 batch = current.sharesRequested;
        uint256 supply = totalSupply();

        // PRICED BEFORE THE BURN, because canon's `p_E = N(t_f)/s(t_f)` counts the escrowed
        // shares: they are still outstanding at the instant the price is struck, which is the
        // arithmetic behind Proposition 10's invariance.
        //
        // AND AGAINST THE NETTED NAV, not the gross one. The spec's section 7.4 annotates this
        // line "strict serialization means outstandingObligation is zero here, so gross nav is
        // the right numerator", and that is not so: `settlementEpoch` advances when an epoch is
        // fully FUNDED, while `outstandingObligation` clears only as claimants actually collect,
        // so a prior epoch's undelivered cash is routinely still owed here. Section 5's rule --
        // every share-ratio read uses `N_live` -- is the one that holds, and it is also what
        // makes Proposition 10 come out: with `p = N_live/s`, burning `R` and netting `R*p`
        // leaves `(N_live - R*p)/(s - R) = p` exactly. Gross would over-price this batch by the
        // unclaimed remainder of the last one.
        // The two numbers the price is struck from, kept so the deposit batch below can mint off
        // EXACTLY them rather than off a price that was already floored once.
        uint256 navAtStrike = liveNav() + _virtualAssets();
        uint256 supplyAtStrike = supply + 10 ** _decimalsOffset();
        uint256 price = Math.mulDiv(navAtStrike, 1e18, supplyAtStrike);

        uint256 gross = Math.mulDiv(batch, price, SHARE_PRICE_TO_USDC);
        uint256 fee = Math.mulDiv(gross, exitFeeBps, BPS);

        current.pE = price;
        current.obligation = gross - fee;
        current.fulfilled = true;
        outstandingObligation += current.obligation;

        if (batch != 0) _burn(address(this), batch);

        // THE DEPOSIT BATCH STRIKES AT THE SAME MOMENT AS THE REDEMPTION BATCH, off the same two
        // numbers. `_convertToShares` at this instant is `assets * 1e12 * supplyAtStrike /
        // navAtStrike`, so this is what a synchronous deposit would have minted here -- Definition
        // 11's "a synchronous deposit and a requested one price off the same N", literally. Both
        // batches preserve `p` on their own (Proposition 10), so their order does not matter.
        // Minted into escrow and claimed out of it, like the redemption side's shares.
        // @dev IT NEVER REVERTS, deliberately: a batch that rounded to zero shares would otherwise
        // block `fulfillEpoch`, and with it every redemption, on the strength of a dust request.
        // At any realistic price the floor cannot reach zero; if it ever did, the dust accrues to
        // the holders, which is the direction every rounding here already runs.
        uint256 depositAssets = current.assetsRequested;
        if (depositAssets != 0) {
            uint256 minted = Math.mulDiv(depositAssets * USDC_TO_WAD, supplyAtStrike, navAtStrike);
            current.depositShares = minted;
            pendingDepositAssets -= depositAssets;
            if (minted != 0) _mint(address(this), minted);
            emit DepositBatchFulfilled(epoch, depositAssets, minted);
        }

        emit EpochFulfilled(epoch, price, batch, current.obligation);

        if (fee != 0) IMetaVifiFloat(metaVifi).accrueManagerFee(fee);

        _fund(epoch);
    }

    /// @inheritdoc IVifiUSDC
    function fund() external returns (uint256) {
        _requireNotPaused();
        return _fund(settlementEpoch);
    }

    /// @dev The delay rule in one function. What it deliberately does NOT do is decide or trigger
    /// sourcing: Tier-0 netting, Tier-1 AYC redemption, Tier-2 depth reallocation and the Tier-3
    /// recall are entirely core-side and keeper-driven. This contract's whole view of that
    /// machinery is one number -- what the float can currently deliver.
    /// @dev THE AMOUNT IS NEITHER SUPPLIED NOR READ. A caller-supplied amount would let anyone
    /// mark an epoch claimable against cash that is not there, turning `claimableRedeemRequest`
    /// into a promise `drawFloat` then refuses to keep. But this does not read the float either:
    /// it passes what the epoch still owes as a CEILING and takes back what the core actually
    /// held aside, so the float never crosses this boundary as a number and section 4's crossing
    /// table gains no read.
    /// @dev `epochs[E].paid` THEREFORE BINDS THE CORE, which is docs#139's ruling. A reservation
    /// is not a relocation: the dollars stay fungible in `A_U` where later deposits keep
    /// replenishing them, and what changes is only that every NON-vault consumer now queues
    /// behind cash this contract has already published as claimable.
    function _fund(uint64 epoch) internal returns (uint256 assets) {
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled) return 0;

        uint256 need = current.obligation - current.paid;
        if (need != 0) {
            assets = IMetaVifiFloat(metaVifi).reserveFloat(need);
            if (assets != 0) {
                current.paid += assets;
                emit EpochFunded(epoch, assets, current.paid);
            }
        }

        // STRICT SERIALIZATION: `E+1` neither funds nor prices until `E` is whole. Cash priority
        // is FIFO across epochs and pro-rata within one, so no redeemer's price or position ever
        // depends on when they happened to call.
        if (current.paid == current.obligation && settlementEpoch == epoch) settlementEpoch = epoch + 1;
    }

    /*····································· claim leg ····································*/

    /// @notice Claim up to `shares` of the caller's head epoch, delivering USDC to `receiver`.
    function redeem(uint256 shares, address receiver, address controller) public override returns (uint256 assets) {
        _requireNotPaused();
        _authorized(controller);

        uint64 epoch = _headEpoch(controller);
        uint256 available = _claimable(epoch, controller);
        if (shares > available) revert ExceedsClaimable(shares, available);

        assets = _settlementAssets(epoch, shares);
        _deliver(epoch, controller, receiver, shares, assets);
    }

    /// @notice Claim exactly `assets` USDC from the caller's head epoch.
    function withdraw(uint256 assets, address receiver, address controller) public override returns (uint256 shares) {
        _requireNotPaused();
        _authorized(controller);

        uint64 epoch = _headEpoch(controller);

        // A ZERO OBLIGATION IS A REAL STATE, not a defensive guard, and it is the divisor here.
        // Two paths reach it: an empty batch, and a fulfilment struck while `nav()` was zero with
        // shares still outstanding. Both owe nothing, so any `assets` above zero is unsatisfiable
        // and says so by name rather than panicking on the division.
        uint256 obligation = epochs[epoch].obligation;
        if (obligation == 0) revert ExceedsClaimable(assets, 0);

        // Rounded UP: the claimant gives up the extra share-dust rather than the epoch paying out
        // more than its funded share. This is the discharge side of the rounding, and it points
        // the opposite way to the payout side on purpose.
        shares = Math.mulDiv(assets, epochs[epoch].sharesRequested, obligation, Math.Rounding.Ceil);

        uint256 available = _claimable(epoch, controller);
        if (shares > available) revert ExceedsClaimable(shares, available);

        _deliver(epoch, controller, receiver, shares, assets);
    }

    /// @dev Shares to USDC at the epoch's NET realized rate, `obligation / R_E`, and deliberately
    /// NOT at `pE`.
    /// @dev THIS IS WHERE THE EXIT FEE WOULD OTHERWISE BE PAID TWICE. Fulfilment strikes
    /// `obligation = gross - exitFee` and books the fee to the purse, so `paid` funds the NET
    /// payable; the spec's section 7.6 then converts the claim at the GROSS `pE`, which delivers
    /// the fee a second time and breaks INV13 by exactly that amount on every epoch with a
    /// nonzero exit fee. `obligation / R_E` is the net per-share payout, and it makes the bound
    /// hold by construction rather than by a check: summing the floored claims over an epoch's
    /// controllers gives at most `(R_E * paid/obligation) * (obligation/R_E) = paid`. With the
    /// fee at zero the two rates coincide exactly, which is why this has never surfaced.
    /// @notice ERC-7540's deposit claim: take `shares` out of a fulfilled deposit batch.
    /// @dev THE THREE-ARGUMENT OVERLOADS ARE THE CLAIM, the two-argument ones are the synchronous
    /// deposit, and that split is the whole reason this contract does not advertise
    /// `IERC7540Deposit` through ERC-165. That interface says a vault's `deposit`/`mint` claim
    /// ASYNCHRONOUS requests; here the two-argument forms mint synchronously. Claiming the id
    /// would publish a surface this contract only half has -- the same reason ERC-7575's id is
    /// not claimed.
    function mint(uint256 shares, address receiver, address controller) external returns (uint256 assets) {
        _requireNotPaused();
        _authorized(controller);
        uint64 epoch = _depositHeadEpoch(controller);
        uint256 available = _depositClaimable(epoch, controller);
        if (shares == 0 || shares > available) revert ExceedsClaimable(shares, available);
        Epoch storage current = epochs[epoch];
        assets = Math.mulDiv(shares, current.assetsRequested, current.depositShares);
        _claimDeposit(epoch, controller, receiver, shares, assets);
    }

    /// @notice ERC-7540's deposit claim, denominated in the assets originally requested.
    /// @dev Rounded DOWN to shares, so a claim never takes more of the batch than the assets it
    /// names paid for.
    function deposit(uint256 assets, address receiver, address controller) external returns (uint256 shares) {
        _requireNotPaused();
        _authorized(controller);
        uint64 epoch = _depositHeadEpoch(controller);
        Epoch storage current = epochs[epoch];
        if (current.assetsRequested == 0) revert ExceedsClaimable(assets, 0);
        shares = Math.mulDiv(assets, current.depositShares, current.assetsRequested);
        uint256 available = _depositClaimable(epoch, controller);
        if (shares == 0 || shares > available) revert ExceedsClaimable(shares, available);
        _claimDeposit(epoch, controller, receiver, shares, assets);
    }

    function _claimDeposit(uint64 epoch, address controller, address receiver, uint256 shares, uint256 assets)
        internal
    {
        depositClaimed[epoch][controller] += shares;
        _transfer(address(this), receiver, shares);
        emit Deposit(msg.sender, receiver, assets, shares);
    }

    /// @dev The deposit side's `_headEpoch`: the oldest epoch this controller still has
    /// something unclaimed in, with the head advanced past everything fully claimed so a claim
    /// never re-scans settled history.
    function _depositHeadEpoch(address controller) internal returns (uint64) {
        uint64[] storage list = depositEpochs[controller];
        uint256 index = depositClaimHead[controller];
        uint256 length = list.length;
        while (index < length) {
            uint64 epoch = list[index];
            if (!epochs[epoch].fulfilled || depositClaimed[epoch][controller] < _depositShareOf(epoch, controller)) {
                if (index != depositClaimHead[controller]) depositClaimHead[controller] = index;
                return epoch;
            }
            index += 1;
        }
        depositClaimHead[controller] = index;
        revert NothingToClaim();
    }

    /// @dev A controller's slice of a fulfilled batch, pro rata to the net assets it requested.
    /// Floored, so the slices never sum past the batch.
    function _depositShareOf(uint64 epoch, address controller) internal view returns (uint256) {
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled || current.assetsRequested == 0) return 0;
        return Math.mulDiv(depositRequested[epoch][controller], current.depositShares, current.assetsRequested);
    }

    function _depositClaimable(uint64 epoch, address controller) internal view returns (uint256) {
        return _depositShareOf(epoch, controller) - depositClaimed[epoch][controller];
    }

    function _settlementAssets(uint64 epoch, uint256 shares) internal view returns (uint256) {
        Epoch storage current = epochs[epoch];
        return Math.mulDiv(shares, current.obligation, current.sharesRequested);
    }

    /// @dev Effects then interactions, with the draw last. The core's own lock guards the
    /// settlement, and by the time it is reached this contract has already written down what it
    /// owes -- a re-entrant caller sees a ledger that no longer counts the money being paid.
    function _deliver(uint64 epoch, address controller, address receiver, uint256 shares, uint256 assets) internal {
        if (shares == 0 || assets == 0) revert ZeroAssets();

        claimed[epoch][controller] += shares;
        outstandingObligation -= assets;

        IMetaVifiFloat(metaVifi).drawFloat(assets);
        IERC20(usdc).safeTransfer(receiver, assets);

        emit Withdraw(msg.sender, receiver, controller, assets, shares);
    }

    /// @dev A controller's earliest epoch that still owes it something, advancing the cursor past
    /// the ones it has emptied. O(1) amortised: the cursor only ever moves forward, so an epoch
    /// is walked past exactly once across the lifetime of the account.
    function _headEpoch(address controller) internal returns (uint64) {
        uint64[] storage list = controllerEpochs[controller];
        uint256 index = claimHead[controller];
        uint256 length = list.length;

        while (index < length) {
            uint64 epoch = list[index];
            if (!epochs[epoch].fulfilled || claimed[epoch][controller] < requested[epoch][controller]) {
                if (index != claimHead[controller]) claimHead[controller] = index;
                return epoch;
            }
            index += 1;
        }

        claimHead[controller] = index;
        revert NothingToClaim();
    }

    /// @dev What `controller` may take from `epoch` right now: its pro-rata share of whatever has
    /// been funded, less what it has already taken. Derived on demand from four numbers rather
    /// than stored, which is why fulfilment touches one epoch-level counter instead of iterating
    /// redeemers, and why a claim is O(1) however many there are.
    function _claimable(uint64 epoch, address controller) internal view returns (uint256) {
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled || current.obligation == 0) return 0;
        // FLOORED, and that floor is load-bearing: a sum of floors never exceeds the floor of the
        // sum, so an epoch can never owe out more than it was funded, by construction.
        return Math.mulDiv(requested[epoch][controller], current.paid, current.obligation) - claimed[epoch][controller];
    }

    /*································ ERC-4626 read surface ·····························*/

    /// @notice The netted NAV, in the 6-dp unit ERC-4626 expects.
    /// @dev NETTED, NOT GROSS, and this is the read most integrators actually compute with --
    /// `totalAssets() / totalSupply()` rather than `convertToAssets`. Netting is also what keeps
    /// the ERC-4626 identity true: an unpaid obligation is owed to shares that have already
    /// burned and backs no outstanding holder, so counting it would publish a price above the one
    /// every conversion here uses, in precisely the window when the protocol is least liquid.
    /// @dev IT IS FLOORED AND THE CONVERSIONS DELIBERATELY DO NOT USE IT. ERC-4626 requires this
    /// in asset units, so it cannot carry the sub-unit remainder; `_convertToShares` divides by
    /// the unfloored WAD `nav()` instead, per vificore section 6.6.
    function totalAssets() public view override returns (uint256) {
        return liveNav() / USDC_TO_WAD;
    }

    /// @notice What `deposit` would mint right now.
    function previewDeposit(uint256 assets) public view override returns (uint256) {
        return _convertToShares(assets - Math.mulDiv(assets, entryFeeBps, BPS), Math.Rounding.Floor);
    }

    /// @notice What `mint` would cost right now.
    function previewMint(uint256 shares) public view override returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Ceil);
    }

    /// @notice Unused; deposits are capped only by the degenerate-state gate.
    /// @dev ERC-4626 REQUIRES ZERO WHENEVER `deposit` WOULD REVERT, "even temporarily", and
    /// before this it answered the maximum through a pause and through an unclean mark, both of
    /// which `deposit` refuses. An integrator that sizes a deposit off this must never be told
    /// it may deposit into a call that will revert.
    function maxDeposit(address) public view override returns (uint256) {
        return _depositOpen() ? type(uint256).max : 0;
    }

    /// @notice See `maxDeposit`; `mint` re-enters `deposit`, so they close together.
    function maxMint(address) public view override returns (uint256) {
        return _depositOpen() ? type(uint256).max : 0;
    }

    /// @dev The synchronous deposit's three refusals as one predicate, in the order `deposit`
    /// checks them. `MIN_FIRST_DEPOSIT` is a per-call amount floor rather than a closure, so it
    /// is not here: `maxDeposit` answers whether ANY deposit may enter, not whether this one is
    /// large enough.
    function _depositOpen() internal view returns (bool) {
        IMetaVifiFloat core = IMetaVifiFloat(metaVifi);
        if (block.timestamp < core.pausedUntil() || !core.marksClean()) return false;
        return !(totalSupply() != 0 && liveNav() == 0);
    }

    /// @notice Always reverts, per ERC-7540 for an asynchronous flow.
    /// @dev NOT AN OVERSIGHT AND NOT A STUB. There is no meaningful pre-fulfilment quote, because
    /// the price is struck at fulfilment from marks that have not happened yet -- and that
    /// unknowability is the anti-bank-run property this design is built on, not a gap in it. An
    /// integrator who wants a number will reach for `convertToAssets`; the revert here is what
    /// tells them it is an estimate rather than a quote.
    function previewRedeem(uint256) public pure override returns (uint256) {
        revert AsyncFlowHasNoPreview();
    }

    /// @notice Always reverts, per ERC-7540 for an asynchronous flow.
    function previewWithdraw(uint256) public pure override returns (uint256) {
        revert AsyncFlowHasNoPreview();
    }

    /// @notice Shares `controller` can claim right now, from its head epoch only.
    function maxRedeem(address controller) public view override returns (uint256) {
        (uint64 epoch, bool found) = _peekHead(controller);
        return found ? _claimable(epoch, controller) : 0;
    }

    /// @notice Assets `controller` can claim right now, from its head epoch only.
    function maxWithdraw(address controller) public view override returns (uint256) {
        (uint64 epoch, bool found) = _peekHead(controller);
        return found ? _settlementAssets(epoch, _claimable(epoch, controller)) : 0;
    }

    /*································ ERC-7540 read surface ·····························*/

    /// @notice Shares of `controller`'s request in `requestId` still awaiting funding.
    /// @dev SHARE-DENOMINATED, as the standard requires. On a partial fill only the funded
    /// pro-rata slice leaves Pending, so this reaches zero only when the epoch is whole.
    function pendingRedeemRequest(uint256 requestId, address controller) external view override returns (uint256) {
        (uint64 epoch, bool valid) = _epochOf(requestId);
        if (!valid) return 0;

        Epoch storage current = epochs[epoch];
        uint256 total = requested[epoch][controller];
        if (!current.fulfilled) return total;
        if (current.obligation == 0) return 0;
        return total - Math.mulDiv(total, current.paid, current.obligation);
    }

    /// @notice Shares of `controller`'s request in `requestId` funded and not yet claimed.
    function claimableRedeemRequest(uint256 requestId, address controller) external view override returns (uint256) {
        (uint64 epoch, bool valid) = _epochOf(requestId);
        return valid ? _claimable(epoch, controller) : 0;
    }

    /// @notice ERC-7540: net USDC-6 a controller has requested in `requestId` that has not yet
    /// been struck into shares.
    function pendingDepositRequest(uint256 requestId, address controller) external view returns (uint256) {
        (uint64 epoch, bool valid) = _epochOf(requestId);
        if (!valid || epochs[epoch].fulfilled) return 0;
        return depositRequested[epoch][controller];
    }

    /// @notice ERC-7540: the assets a controller can still claim out of `requestId`'s struck
    /// batch, expressed in the USDC-6 it requested.
    function claimableDepositRequest(uint256 requestId, address controller) external view returns (uint256) {
        (uint64 epoch, bool valid) = _epochOf(requestId);
        if (!valid) return 0;
        Epoch storage current = epochs[epoch];
        if (!current.fulfilled || current.depositShares == 0) return 0;
        return Math.mulDiv(_depositClaimable(epoch, controller), current.assetsRequested, current.depositShares);
    }

    /// @dev The standard hands `requestId` in as a `uint256` and epochs are `uint64`, so the
    /// narrowing has to be CHECKED rather than taken. An unchecked cast would wrap an
    /// out-of-range id onto a real epoch and answer confidently about a batch the caller never
    /// named -- the worst kind of wrong for a view an integrator sizes a redemption against. An
    /// id that cannot name an epoch has nothing pending and nothing claimable, which is what
    /// these report.
    function _epochOf(uint256 requestId) internal pure returns (uint64 epoch, bool valid) {
        if (requestId == 0 || requestId > type(uint64).max) return (0, false);
        // forge-lint: disable-next-line(unsafe-typecast) , the line above returns for every value that would not fit
        return (uint64(requestId), true);
    }

    /// @dev The read-only half of `_headEpoch`, which cannot write the cursor.
    function _peekHead(address controller) internal view returns (uint64 epoch, bool found) {
        uint64[] storage list = controllerEpochs[controller];
        uint256 length = list.length;
        for (uint256 index = claimHead[controller]; index < length; index++) {
            uint64 candidate = list[index];
            if (!epochs[candidate].fulfilled || claimed[candidate][controller] < requested[candidate][controller]) {
                return (candidate, true);
            }
        }
        return (0, false);
    }

    /*······························· ERC-165 introspection ····························*/

    /// @notice Whether this contract implements `interfaceId`.
    /// @dev ERC-7540 requires this, and it is not decoration: an integrator BRANCHES on it,
    /// taking the asynchronous path when the redeem id answers true. A wrong id is therefore
    /// worse than a missing one -- it routes a caller down a path the vault does not implement.
    /// @dev EVERY ID IS COMPUTED FROM AN INTERFACE THIS CONTRACT INHERITS, never pasted as a
    /// 4-byte constant. `VifiUSDC` lists `IERC7540Operator` and `IERC7540Redeem` among its bases,
    /// so the compiler refuses to build if a signature here drifts from the one whose selector
    /// feeds `type(...).interfaceId`. The published id and the implemented surface cannot
    /// disagree, which a hardcoded constant cannot promise.
    /// @dev ERC-7575's id is deliberately NOT claimed. `share()` below answers the part of that
    /// standard this vault needs, but the rest of its surface is not implemented, and claiming an
    /// id for a surface that is only partly there is the same failure as publishing a wrong one.
    function supportsInterface(bytes4 interfaceId) public pure override returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IERC4626).interfaceId
            || interfaceId == type(IERC7540Operator).interfaceId || interfaceId == type(IERC7540Redeem).interfaceId;
    }

    /// @notice The share token, which for a single-asset vault is this contract.
    /// @dev ERC-7575 splits the share token from the vault so one share can front several assets.
    /// `vifiUSDC` has exactly one, USDC, so the two collapse into one address -- and answering
    /// that explicitly is cheaper for an integrator than inferring it.
    function share() external view returns (address) {
        return address(this);
    }

    /*·································· state getters ··································*/

    /// @notice The epoch requests currently join.
    function openEpochIndex() external view returns (uint64) {
        return epochIndex;
    }

    /// @notice The earliest epoch not yet fully funded.
    function settlementEpochIndex() external view returns (uint64) {
        return settlementEpoch;
    }

    /// @notice The senior claim on the float from fulfilled-but-unpaid epochs, USDC-6.
    function outstandingObligationTotal() external view returns (uint256) {
        return outstandingObligation;
    }

    /// @notice One epoch's whole record.
    function epochAt(uint64 index)
        external
        view
        returns (
            uint64 cutoffTime,
            uint64 eligibleTime,
            uint256 sharesRequested,
            uint256 pE,
            uint256 obligation,
            uint256 paid
        )
    {
        Epoch storage current = epochs[index];
        return (
            current.cutoffTime,
            current.eligibleTime,
            current.sharesRequested,
            current.pE,
            current.obligation,
            current.paid
        );
    }

    /// @notice Canon's `tau_cd` and the batch cadence, seconds.
    function epochTiming() external view returns (uint64, uint64) {
        return (cooldown, epochLength);
    }

    /// @notice The four G-50 fee rows, basis points.
    function fees() external view returns (uint16, uint16, uint16, uint16) {
        return (entryFeeBps, exitFeeBps, mgmtFeeBps, perfFeeBps);
    }

    /*······································ errors ·····································*/

    error NotDeployer();
    error ProtocolPaused();
    error NotAuthorized(address controller);
    error SelfOperator();
    error FeeAboveCap(uint16 given, uint16 cap);
    error ZeroAssets();
    error ZeroShares();
    error PriceUndefined();
    error MarksNotClean();
    error FirstDepositTooSmall(uint256 given, uint256 floor);
    error AlreadyFulfilled(uint64 epoch);
    error EpochNotEligible(uint64 epoch, uint64 eligibleTime);
    error ExceedsClaimable(uint256 requested, uint256 claimable);
    error NothingToClaim();
    error AsyncFlowHasNoPreview();
}
