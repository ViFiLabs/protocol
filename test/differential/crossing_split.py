#!/usr/bin/env python3
# High-precision reference for VARQ._issuance under Def. 6 I2-I3 (the
# equilibrium-crossing split), consumed over FFI by test/ViFiCoreExpansion.t.sol.
# Args: sF sR oR cU dU as 18d integers (decimal strings). Computes the GENERAL
# Delta^eq = (S_F - O_R S_R) / (O_R (lambda - 1)) - not the n = 1 collapse - so
# the run also validates the collapse the contract binds. Prints floor(total
# Delta_R blend) as a 32-byte hex word (abi uint256).
import sys

from mpmath import mp, mpf

mp.dps = 60
sF_i, sR_i, oR_i, cU_i, dU_i = (int(a) for a in sys.argv[1:6])
sF, sR, oR, cU, dU = (mpf(a) for a in (sF_i, sR_i, oR_i, cU_i, dU_i))
WAD = mpf(10) ** 18
oRw = oR / WAD  # the oracle rate as a real number; supplies stay 18d

if sR_i == 0:
    dR = dU
else:
    lam = (sF / sR) / oRw  # dimensionless FR^n at n = 1
    if lam == 1:
        dR = dU
    elif lam > 1:
        if cU_i <= sR_i // 10**9:  # the epsilon pause, exact integer mirror
            dR = dU
        else:
            dEq = (sF - oRw * sR) / (oRw * (lam - 1))  # general form, 18d out
            cap = cU / (lam - 1)
            split = min(dEq, cap)
            dR = min(dU, split) * lam + max(dU - split, mpf(0))
    else:
        dEq = (sF - oRw * sR) / (oRw * (lam - 1))  # both factors negative
        dR = min(dU, dEq) * lam + max(dU - dEq, mpf(0))

print("0x" + hex(int(dR))[2:].zfill(64))
