#!/usr/bin/env python3
"""Cross-check of VARQ's exact-out forms against the MSML reference model (vifi-msml-v2).

Not an FFI oracle: run by hand from any directory, with MSML_PATH pointing at the MSML checkout
(default ../msml, the workspace sibling of this repo):

    MSML_PATH=/path/to/msml python3 test/differential/varq_msml.py

It inverts with the D122 closed form (a float port of VARQMath.netForFtOut) and D123's canon
Remark 4 form, then runs MSML's own P1 and P2 policies forward on the result and reports the worst
relative error over 2,000 random states with FR on both sides of par. Measured 2026-09-25:
all three I2 branches reached, P1 worst 3.99e-16, P2 worst 4.56e-16 (float precision).
"""
import os
import sys, math, random
sys.path.insert(0, os.environ.get("MSML_PATH", "../msml"))
from src.Implementations.Python import engine
from src.Implementations.Python.Policies import Core as P

def root(f, o, l, bud, x, y):
    w = x + bud
    a = o * l
    b = o * w + l * (y - f)
    c = f * w - y * bud
    D = math.sqrt(b * b + 4 * a * c)
    return 2 * c / (b + D) if b >= 0 else (D - b) / (2 * a)

def net_for_ft_out(f, o, lam, budget, x, y):
    u = root(f, o, lam, 0, x, y)
    if lam > 1 and u * (lam - 1) > budget:
        u = max(u, root(f, o, 1.0, budget, x, y))
    return u

params = {"Gamma Fee Rate": 0.003, "Alpha Fee Share": 0.5, "Beta Rent Share": 0.5,
          "Funding N": 1, "Funding Epsilon": 1e-9, "Oracle Stale Days": 10**9}
random.seed(7)
worst_e = worst_c = 0.0
branches = set()
for trial in range(2000):
    vfe = engine.genesis_state(100_000.0, 1333.0, 66.65, 0.1, 0.5)
    vfe["O_R"] = 1333.0 * random.uniform(0.4, 2.5)  # move FR off par both ways
    d = engine.derive(vfe)
    lam = engine.effective_lambda(vfe, d, params, 0)
    F = random.uniform(1e3, 5e7)
    u = net_for_ft_out(F, vfe["O_R"], lam, d["C_U"], vfe["X_R"], vfe["Y_F"])
    branches.add("B" if lam > 1 and u * (lam - 1) > d["C_U"] else ("A>1" if lam > 1 else "A<=1"))
    gross = u / (1 - params["Gamma Fee Rate"])
    state = {"VFEs": {"NGN": vfe}, "Time": 0}
    got = P.expansion_p1_policy(state, params, [{"currency": "NGN", "amount": gross, "user": "u"}])[0]["d_user_fiat"]
    worst_e = max(worst_e, abs(got - F) / F)
    # contraction, USDC-out mode (Remark 4)
    U = random.uniform(1.0, 5_000.0)
    x = U / (1 - params["Gamma Fee Rate"])
    exit_f = vfe["Y_F"] * x / (vfe["X_R"] - x) + x * d["P_R"]
    assert exit_f <= vfe["W_F"]
    got_u = P.contraction_p2_policy(state, params, [{"currency": "NGN", "amount": exit_f, "user": "u"}])[0]["payout_usd"]
    worst_c = max(worst_c, abs(got_u - U) / U)
print("branches", sorted(branches))
print("expansion exact-out vs MSML P1: worst rel err %.3e" % worst_e)
print("contraction exact-out vs MSML P2: worst rel err %.3e" % worst_c)
