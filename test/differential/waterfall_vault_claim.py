#!/usr/bin/env python3
"""Differential reference for the loss branch's Vault claim (WaterfallLib._vaultClaim).

Mirrors the whole of stage 2, on exact integer arithmetic: the float absorbed
first and alone (a singleton, no per-VFE spread, canon's own rule -- "a float
write-down outside E_U"), then three stages in canon's order
A_U -> H_U -> Q_U -> C_U with C_U last, each stage spread `_absorbStage`'s
way -- a proportional pass (`floor(need * E_U(i) / eTotal)`, capped at what
that bucket holds), then a SECOND pass that sweeps whatever the proportional
pass's per-currency caps left behind, in registration order, out of whatever
capacity remains.

THE ESCROW IS NOT FROZEN ACROSS STAGES. `E_U(i) = S_U(i) + H_U(i) + Q_U(i) +
B_U(i)` is re-summed at the start of every stage, off whatever the PRIOR
stage already debited -- `WaterfallLib.sol`'s own comment: "E_U is read live
rather than frozen across the waterfall, because canon books Delta E_U = -y
on every stage." This reference carries each currency's four buckets forward
through the whole chain for that reason, not just through one stage.

THE PURSE STAGE'S CAP IS NOT `S_U`. It debits `S_U` ("C_U is derived, so the
purse falls with the supply"), but the capacity that bounds it is
`CoreLib.headroom(c) = S_U - S_R` (`S_R` the RT supply, 6dp) -- caught by a
failing first draft that used raw `S_U` as the cap and overshot the real
contract's purse debit by the `S_R` the contract correctly held back.

Usage:
    waterfall_vault_claim.py <residual> <aU> \
        <sU_1> <hU_1> <qU_1> <bU_1> <sR_1> [<sU_2> <hU_2> <qU_2> <bU_2> <sR_2> ...]

Prints ABI-encoded (uint256[2 + 3*N]):
    [newAU, shortfall, hUDelta_1..N, qUDelta_1..N, sUDelta_1..N]
"""
import sys

USDC_TO_WAD = 10**12


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def _escrow(book):
    s_u, h_u, q_u, b_u, _s_r = book
    return s_u + h_u + q_u + b_u


def _have(book, bucket_index):
    s_u, h_u, q_u, _b_u, s_r = book
    if bucket_index == 1:
        return h_u
    if bucket_index == 2:
        return q_u
    return s_u - s_r  # the Purse stage's cap is headroom, not raw S_U


def _absorb_stage(need, books, bucket_index):
    """One stage of the Vault claim: `bucket_index` selects hU (1), qU (2) or sU (0, the
    Purse, where C_U falls with the supply but headroom is the cap). Returns
    (taken_per_currency, total_taken)."""
    n = len(books)
    if need == 0 or n == 0:
        return ([0] * n, 0)
    e_total = sum(_escrow(b) for b in books)
    if e_total == 0:
        return ([0] * n, 0)

    taken = [0] * n
    remaining = need
    for pass_ in range(2):
        for i in range(n):
            if remaining == 0:
                break
            # `_have` is read LIVE: pass 0's debit already landed in `books[i]` by the time
            # pass 1 reads it again, exactly as re-reading `c.hU`/headroom after the debit does.
            have = _have(books[i], bucket_index)
            want = _floor(need * _escrow(books[i]), e_total) if pass_ == 0 else remaining
            if want > have:
                want = have
            if want > remaining:
                want = remaining
            taken[i] += want
            s_u, h_u, q_u, b_u, s_r = books[i]
            if bucket_index == 1:
                h_u -= want
            elif bucket_index == 2:
                q_u -= want
            else:
                s_u -= want
            books[i] = (s_u, h_u, q_u, b_u, s_r)
            remaining -= want
    return (taken, need - remaining)


def vault_claim(residual, a_u, books):
    books = [tuple(b) for b in books]  # mutated stage by stage, carried forward
    n = len(books)

    need = residual
    from_float = need if need < a_u else a_u
    new_a_u = a_u - from_float
    need -= from_float

    hu_taken, _ = _absorb_stage(need, books, 1)
    need -= sum(hu_taken)
    qu_taken, _ = _absorb_stage(need, books, 2)
    need -= sum(qu_taken)
    su_taken, _ = _absorb_stage(need, books, 0)
    need -= sum(su_taken)

    shortfall = need
    return (new_a_u, shortfall, hu_taken, qu_taken, su_taken)


def main():
    args = [int(a) for a in sys.argv[1:]]
    residual, a_u = args[0], args[1]
    rest = args[2:]
    books = [tuple(rest[i : i + 5]) for i in range(0, len(rest), 5)]

    new_a_u, shortfall, hu_taken, qu_taken, su_taken = vault_claim(residual, a_u, books)
    words = [new_a_u, shortfall] + hu_taken + qu_taken + su_taken
    sys.stdout.write("0x" + "".join(format(word, "064x") for word in words))


if __name__ == "__main__":
    main()
