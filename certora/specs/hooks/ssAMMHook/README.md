The hook that runs the Guarantors' stable pool on the StableSwap curve.

Bounds:
- Loops run at most 3 times; some runs set 4 or 5 instead.

Folders:
- `setup/`: the setup of the stable pool hook's scene: its storage, its curve and its starting points.
- `ssAMMHook_calls/`: what each call of the stable pool books, when it is refused, and the curve's math.
- `ssAMMHook_invariants/`: what always holds in the stable pool's books, and which calls move each of them.
