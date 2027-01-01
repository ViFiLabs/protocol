Patched copies of four client files, compiled in their place where a run needs the change.

What a patched copy is:
- A copy repeats a client file with a few lines changed, each marked `// FV:`.
- The script beside it rebuilds the copy from its source and fails when either file moves.

Folders:
- `lib/`: the patched copies of two of the protocol's libraries.
- `math/`: the patched copy of the exit math.
- `oracle/`: the patched copy of the proof store.

Files:
- `check_exit_math.py`: checks the copy of ExitMath against its source.
- `check_oracle_zk.py`: checks the copy of OracleZk against its source.
- `check_otc_lib.py`: checks the copy of OtcLib against its source.
- `check_ramp_copy.py`: checks the ramp check and write that the core harness repeats from `AycLib.initRamp`.
- `check_reclaim_proof_utils.py`: checks the copy of ReclaimProofUtils against its source.
