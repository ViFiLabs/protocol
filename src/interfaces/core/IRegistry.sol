// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";

/// @notice Interface for the core's registry of currencies
interface IRegistry {
    /// @notice Writes one currency into the registry and executes its genesis ledger:
    /// draws `U_vifi` from the float, mints `F_0` and `X_R`, puts `(X_R, Y_F)` into the vpAMM
    /// as a position this contract owns, keeps `W_F` here for the Issuer's genesis seed and parks
    /// `Z_F` here.
    /// @dev `W_F` STAYS ON THIS CONTRACT (D116). `VifiKeeper.createCurrency` deposits it into the
    /// ssAMM, paired with the Issuer's rwaFiat, through `addLiquidity` in the same lock, so the
    /// Issuer holds genesis Guarantor shares rather than loose fiat and `S_G > 0` from birth
    /// (`core-maths.md:534`). It is neither `Y_F` nor `Z_F`, so the books below are unchanged.
    /// @dev Gated on the bound `ViFiFactory` alone. Construction is the factory's;
    /// custody, the float and the registry are this contract's, and this is the seam
    /// between them — which is why the money moves here and nowhere else.
    /// @dev `g` arrives already constructed rather than being recomputed: `GenesisMath`
    /// reverts before anything is deployed (its own `ZeroPremium` / `Infeasible` refusals), so
    /// by the time this runs the construction is known feasible.
    /// @dev THE ENTRY BOOKS THE WHOLE PROVISION, `g.xR + g.cU = Delta^gen_U`, in TWO buckets,
    /// but the float pays only `U_vifi = (1-iota)*Delta^gen_U` of it. The Issuer pays
    /// `U_issuer = iota*Delta^gen_U` (`GenesisMath.issuerUsdc`), which `VifiKeeper.createCurrency`
    /// pulls onto this contract in the same lock. `g.xR`, i.e.
    /// `(1-zeta)*Delta^gen_U`, funds the mint and reappears across this entry's marks:
    /// `V_R(X_R) + V_F(Y_F)` in the position and `V_F(Z_F) + V_R(Z_R)` in the parked books, which
    /// exhaust `X_R` less the `V_F(W_F)` seeded for the Issuer. That `V_F(W_F)` is the Issuer's
    /// stake, so `navL()` does not fall here. `g.cU`, the buffer `zeta*Delta^gen_U`, funds nothing
    /// and is booked straight to `c.hU`.
    /// @dev THE BUFFER USED TO STAY IN `aU` AND THAT WAS THE DEFECT THIS CLOSES. `maxDraw()`
    /// returns `aU`, so a buffer left in the float was indistinguishable from free float
    /// inside it and the vifiUSDC vault could withdraw it — measured on the pinned fork at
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
    /// unit — which is only true because the two share one floor (`CoreLib.headroom`).
    /// @dev THE `USDC_TO_WAD` FLOOR IS TAKEN ON EACH LEG SEPARATELY, not on the sum, so the
    /// two are booked at the same granularity every other 6-dp bucket in this contract uses.
    /// Both residues stay in `aU`, which is where the `g.xR` residue already went.
    function registerCurrency(bytes32 id, DataTypes.Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin)
        external;

    /// @notice The full registry entry for `id`.
    function currency(bytes32 id) external view returns (DataTypes.Currency memory);

    /// @notice Every registered currency id, in registration order. What navL() enumerates.
    function currencyIds(uint256 index) external view returns (bytes32);
}
