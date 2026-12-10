// The definitions of the VifiUSDC high level spec, which imports this file.

// Whether the core's drawable float covers its reservation, the condition under which the vault lets claims through.
definition VU_FLOAT_COVERS_THE_RESERVATION() returns bool = MV_CVL_MAX_DRAW() >= ghostMvCvlAResU256;
