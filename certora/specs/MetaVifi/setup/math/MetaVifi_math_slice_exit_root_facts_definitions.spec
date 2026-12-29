// The two facts of plain arithmetic the exit root's exact-answers run rests on, each as its premise and its result.
// Names: fiat, pooled and burned are the three terms of the exit's equation at 1e18 scale (exitF, yF and pR * xR).

// Fact 1's premise: each term is at most its rounded-up part times the common unit, and the root is no less than the
// square root of the same expression over the parts.
definition EXIT_PARTS_ROUND_UP(mathint fiat, mathint pooled, mathint burned, mathint fiatUp, mathint pooledUp,
    mathint burnedUp, mathint root, mathint unit) returns bool =
    fiat >= 0 && pooled >= 0 && burned >= 0 && fiatUp >= 0 && pooledUp >= 0 && burnedUp >= 0 && root >= 0 && unit >= 0
    && fiatUp * unit >= fiat && pooledUp * unit >= pooled && burnedUp * unit >= burned
    && root * root >= (fiatUp - burnedUp) * (fiatUp - burnedUp)
        + pooledUp * (pooledUp + 2 * fiatUp + 2 * burnedUp);

// Fact 1's result, and part of fact 2's premise: the denominator is no less than the sum of the three terms plus the
// exact square root, said without a root.
definition EXIT_DENOMINATOR_PAST_THE_EXACT(mathint fiat, mathint pooled, mathint burned, mathint denominator)
    returns bool =
    denominator >= fiat + pooled + burned
    && denominator * denominator - 2 * (fiat + pooled + burned) * denominator + 4 * fiat * burned >= 0;

// Fact 2's premise: a size no larger than a quotient over such a denominator.
definition EXIT_SIZE_OVER_THAT_DENOMINATOR(mathint fiat, mathint pooled, mathint burned, mathint denominator,
    mathint reserve, mathint quotient, mathint size) returns bool =
    fiat >= 0 && pooled >= 0 && burned >= 0 && reserve >= 0 && denominator > 0 && 0 <= size && size <= quotient
    && EXIT_DENOMINATOR_PAST_THE_EXACT(fiat, pooled, burned, denominator)
    && quotient * denominator <= 2 * fiat * reserve;

// Fact 2's result: the exit's equation at that size, times the reserve, and the side of its vertex.
definition EXIT_SIZE_UNDER_THE_ROOT(mathint fiat, mathint pooled, mathint burned, mathint reserve, mathint size)
    returns bool =
    burned * size * size - (fiat + pooled + burned) * reserve * size + fiat * reserve * reserve >= 0
    && 2 * burned * size <= (fiat + pooled + burned) * reserve;
