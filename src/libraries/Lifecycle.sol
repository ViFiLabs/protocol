// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Airlock} from "src/libraries/Airlock.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat, MoneyLibrary} from "src/utils/Money.sol";

/// @notice Lifecycle - genesis and termination (spec 7); recall and the
/// shortfall waterfall defer to their own specs (spec 7.3, 11).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using Lifecycle for CoreStorage` - never `using ... for *`. Genesis lands
/// with #36; termination doors and the rate lock remain #54's.
library Lifecycle {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Constant Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    uint256 internal constant WAD = 1e18;
    uint256 internal constant TOTAL_BPS = 10_000;
    uint256 internal constant GAMMA_MAX = 500;
    uint256 internal constant F_SS_MAX = 100;
    uint256 internal constant A_SS_MIN = 1;
    uint256 internal constant A_SS_MAX = 1_000_000;
    uint64 internal constant TAU_MIN = 1 days;
    /// @dev A cooldown, not a lock. `BookConfig` is immutable after listing, so
    /// a tau no Guarantor outlives never releases the shares it holds; a year
    /// is the point past which the field stops describing a cooldown at all.
    /// The band inside it is #48's, as the two bounds above are.
    uint64 internal constant TAU_MAX = 365 days;
    /// @dev The only funding exponent `VARQ.issuance` serves: it binds
    /// `lambda = FR` and `Delta^eq = S_R`, both exact at `n = 1` alone. Genesis
    /// pins it so the stored parameter cannot claim a curve the engine does not
    /// run; #49 relaxes this when the general form lands.
    uint256 internal constant FUNDING_N = 1;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Book creation                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Writes the complete registration row and creates both empty books.
    /// The volatile branch has no storage row: its zero state is represented by
    /// absence, while the event makes that birth observable to indexers.
    /// @return vfe The row just written, so the caller reuses this lookup
    /// rather than repeating the mapping hash for each remaining stage.
    function register(DataTypes.CoreStorage storage s, DataTypes.RegistrationParams calldata p, uint256 rwaScale)
        internal
        returns (DataTypes.VFE storage vfe)
    {
        vfe = s.vfes[p.ccy];
        vfe.config = DataTypes.RegistrationConfig({
            issuer: p.issuer,
            iR: p.iR,
            oracleGate: p.oracleGate,
            gateConfig: p.gateConfig,
            fiatProxy: p.fiatProxy,
            gamma: p.gamma,
            alphaShare: p.alphaShare
        });
        vfe.params = p.params;
        s.currencyIds.push(p.ccy);

        createPool(vfe, p.ccy, bytes32(0), false, 0, 0, 0, 0);
        createPool(vfe, p.ccy, p.wrapper, true, p.aSS, p.fSS, p.tau, rwaScale);
        vfe.status = DataTypes.Status.Active;
    }

    /// @dev Creates one born book. Stable books store their registration-fixed
    /// config; the sole vpAMM is born as the VFE's existing zero state.
    function createPool(
        DataTypes.VFE storage vfe,
        bytes32 ccy,
        bytes32 wrapper,
        bool stable,
        uint256 aSS,
        uint256 fSS,
        uint64 tau,
        uint256 rwaScale
    ) internal {
        if (stable) createBook(vfe, wrapper, aSS, fSS, tau, rwaScale);
        emit IViFiCore.PoolCreated(ccy, wrapper, stable);
    }

    /// @dev Lists the one stable book empty; #50 supplies its opening reserves.
    function createBook(
        DataTypes.VFE storage vfe,
        bytes32 wrapper,
        uint256 aSS,
        uint256 fSS,
        uint64 tau,
        uint256 rwaScale
    ) internal {
        DataTypes.WrapperBook storage book = vfe.books[wrapper];
        book.cfg = DataTypes.BookConfig({aSS: aSS, fSS: fSS, tau: tau});
        book.rwaScale = rwaScale;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      VpAmm Pool genesis                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Transcribes CM 5.8 Definition 10, v1's deployed genesis, and the
    /// MSML `genesis_state`: all R enters X_R; fiat mints at O_R against that R
    /// count; Y_F opens at I_R; and the protocol-favouring residual stays Z_F.
    /// `u` is the hub remainder `D - floor(D*zeta/WAD)`, not a second mulDiv.
    function _seedPool(DataTypes.VFE storage vfe, bytes32 ccy, uint256 u) internal {
        uint256 hub = Dollars.unwrap(vfe.hU);
        require(hub >= u, Errors.AIRLOCK__InsufficientHub(ccy, u, hub));

        uint256 xR = VARQ.issuance(vfe, u);
        uint256 f0 = Math.mulDiv(u, vfe.oR, WAD);
        uint256 yF = Math.mulDiv(xR, vfe.config.iR, WAD);
        // CM erratum E-10 in its integer form. `iR != 0` guards the real-valued
        // condition; the product still floors to nothing for a sub-unit premium
        // against a dust provision, and a book born at `Y_F = 0` has `k = 0`,
        // quotes nothing, and cannot be reseeded because registration is
        require(yF != 0, Errors.LIFECYCLE__PremiumFlooredToZero(xR, vfe.config.iR));
        require(f0 >= yF, Errors.LIFECYCLE__InfeasibleGenesis(f0, yF));

        vfe.hU = Dollars.wrap(hub - u);
        vfe.sU = vfe.sU + Dollars.wrap(u);
        vfe.sR += xR;
        vfe.xR = xR;
        vfe.sF = vfe.sF + Fiat.wrap(f0);
        vfe.yF = Fiat.wrap(yF);
        vfe.zF = vfe.zF + Fiat.wrap(f0 - yF);
    }

    /// @dev Opens the L book at a one-to-one share price after the pool seed.
    /// Airlock-flow mint and burn maintenance remains a separate follow-up.
    function _initializeLBook(DataTypes.VFE storage vfe) internal {
        vfe.sL = Dollars.unwrap(Valuations.navLP(vfe));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Registration validation                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Validates every free admission input before genesis writes state.
    /// The outer bounds are representability limits; governance bands remain #48's.
    /// @param usdc The settlement asset, passed from the core's immutable: a
    /// wrapper is compared against it, and this library cannot read it.
    function _validateRegistration(
        DataTypes.CoreStorage storage s,
        DataTypes.RegistrationParams calldata p,
        address usdc
    ) internal view returns (uint256 rwaScale) {
        require(s.vfes[p.ccy].config.fiatProxy == address(0), Errors.LIFECYCLE__AlreadyRegistered(p.ccy));
        require(uint256(p.ccy) >> 160 != 0, Errors.LIFECYCLE__CurrencyIdAddressShaped(p.ccy));
        require(uint256(p.wrapper) >> 160 == 0, Errors.LIFECYCLE__WrapperKeyNotAddressShaped(p.wrapper));
        // The zero address holds no code, so the code test covers it too.
        require(p.fiatProxy.code.length != 0, Errors.LIFECYCLE__InvalidFiatProxy(p.fiatProxy));
        require(p.issuer != address(0), Errors.LIFECYCLE__ZeroIssuer());
        require(p.oracleGate.code.length != 0, Errors.LIFECYCLE__InvalidOracleGate(p.oracleGate));
        require(p.iR != 0, Errors.LIFECYCLE__ZeroPremium());
        require(p.gateConfig.tauStale != 0, Errors.LIFECYCLE__ZeroStalenessThreshold());
        require(p.gamma <= GAMMA_MAX, Errors.LIFECYCLE__GammaAboveRange(p.gamma, GAMMA_MAX));
        require(p.alphaShare <= TOTAL_BPS, Errors.LIFECYCLE__AlphaShareAboveRange(p.alphaShare, TOTAL_BPS));
        require(
            p.aSS >= A_SS_MIN && p.aSS <= A_SS_MAX, Errors.LIFECYCLE__AmplificationOutOfRange(p.aSS, A_SS_MIN, A_SS_MAX)
        );
        require(p.fSS <= F_SS_MAX, Errors.LIFECYCLE__StableFeeAboveRange(p.fSS, F_SS_MAX));
        require(p.tau >= TAU_MIN && p.tau <= TAU_MAX, Errors.LIFECYCLE__CooldownOutOfRange(p.tau, TAU_MIN, TAU_MAX));
        require(p.zeta < WAD, Errors.LIFECYCLE__BufferOutOfRange(p.zeta));
        require(
            p.params.rrMax >= WAD && p.params.rrMax <= Airlock.MAX_RR_MAX,
            Errors.LIFECYCLE__ReserveRatioOutOfRange(p.params.rrMax, WAD, Airlock.MAX_RR_MAX)
        );
        require(
            p.params.fundingN == FUNDING_N, Errors.LIFECYCLE__UnsupportedFundingExponent(p.params.fundingN, FUNDING_N)
        );
        // Issue #50 enables the issuer leg and must enforce uUser <= uVifi.
        require(p.uUser == 0, Errors.LIFECYCLE__IssuerLegDeferred(p.uUser));
        require(p.uVifi != 0, Errors.LIFECYCLE__ZeroVaultProvision());

        uint256 float = Dollars.unwrap(s.aU);
        require(float >= p.uVifi, Errors.AIRLOCK__InsufficientFloat(p.uVifi, float));

        // The shape guard above admits `bytes32(0)`, which is also the volatile
        // branch's sentinel key, and any other address that holds no code. Both
        // reach `decimals()` and revert on the empty return, so this names the
        // failing input the way the proxy and gate guards already do.
        address wrapperToken = address(uint160(uint256(p.wrapper)));
        require(wrapperToken.code.length != 0, Errors.LIFECYCLE__InvalidWrapperToken(wrapperToken));

        // A wrapper the protocol already has a role for is counted twice. USDC:
        // the `Y^rwa_F` leg is user property (I8), but `mark` reads the core's
        // whole USDC balance as custody. The currency's own proxy: the book
        // would trade one side of I9's `W_F` split against the other. The book
        // config is immutable, so admission is the only place to refuse either.
        require(wrapperToken != usdc, Errors.LIFECYCLE__WrapperNotDistinct(wrapperToken, usdc));
        require(wrapperToken != p.fiatProxy, Errors.LIFECYCLE__WrapperNotDistinct(wrapperToken, p.fiatProxy));

        rwaScale = MoneyLibrary.scaleFactor(IERC20Metadata(wrapperToken).decimals());
    }
}
