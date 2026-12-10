// The definitions of the BaseAYCAdapter properties spec, which imports this file.

// The most the venue may be valued at: its USDC basis plus the gain the core's admission row allows on it.
definition AY_GAIN_CEILING() returns mathint =
    ghostAyPrincipal256 + ghostAyPrincipal256 * ghostMvCvlMaxGainBps256[currentContract] / BPS_AY_CVL();
