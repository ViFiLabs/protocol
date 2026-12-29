// What the exit root's shift does to one term, stated once: the soundness file proves it, the light rule takes it.

// top is the largest term over 2^120, half the greatest power of two not above it, and 2 * half the power the terms are
// divided by (ExitMath._shiftedDenominator). A term that is not above the largest one then rounds up to 2^120 at most.
definition MV_SHIFTED_TERM_FITS(mathint value, mathint top, mathint half, mathint up) returns bool =
    half <= top && top < 2 * half && value < (top + 1) * 2^120 && (up - 1) * (2 * half) < value
        => up <= 2^120;
