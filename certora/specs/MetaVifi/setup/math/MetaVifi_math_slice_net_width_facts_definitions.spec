// How large the products and quotients of the exact-output net get, stated once: the soundness file proves these facts,
// the light rule takes them for the figures its own call multiplies and divides.

// The bounds of the products n * m the net's divisions take, by the widths of the two.
definition MV_NET_PRODUCT_FITS(mathint n, mathint m) returns bool =
    (n <= 2^120 && m <= 2^120 => n * m <= 2^240) && (n <= 2^225 && m <= 2^66 => n * m <= 2^291);

// A quotient q of product p = n * m over d, floored or rounded up, against its product and its first factor.
definition MV_NET_QUOTIENT_FITS(mathint n, mathint m, mathint d, mathint q) returns bool =
    (d >= 1 && q * d < n * m + d => q <= n * m) && (m <= d && q * d < n * m + d => q <= n);

// The bounds of a quotient over 1e18, for the leading coefficient, the linear term's two parts, the constant term.
definition MV_NET_WAD_QUOTIENT_FITS(mathint n, mathint m, mathint q) returns bool =
    q * 10^18 < n * m + 10^18 =>
        (n <= 2^77 && m <= 2^66 => q <= 2^84)
        && (n <= 2^77 && m <= 2^102 => q <= 2^120)
        && (n <= 2^66 && m <= 2^120 => q <= 2^127)
        && (n <= 2^120 && m <= 2^102 => q <= 2^163);
