#!/usr/bin/env python3
# High-precision reference for VARQ.optimalR (CM Def. 7), consumed over FFI by
# test/libraries/VARQ.t.sol. Args: xR yF pR exitF as 18d integers (decimal
# strings). Prints floor(true root) as a 32-byte hex word (abi uint256).
import sys
from mpmath import mp, mpf, sqrt

mp.dps = 60
xR, yF, pR, exitF = (mpf(a) for a in sys.argv[1:5])
WAD = mpf(10) ** 18

m = pR * xR / WAD
a = exitF + yF + m
# cancellation-free identity: disc = (yF + m - exitF)^2 + 4*yF*exitF
disc = (yF + m - exitF) ** 2 + 4 * yF * exitF
root = (a - sqrt(disc)) * WAD / (2 * pR)
print("0x" + hex(int(root))[2:].zfill(64))
