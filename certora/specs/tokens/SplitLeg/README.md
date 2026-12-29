One leg of a split, FT or RT: a token that only the protocol may mint or burn, checked on both legs.

Bounds:
- Loops run at most 3 times.

Folders:
- `setup/`: the setup of the split leg's scene.

Files:
- `SplitLeg_properties.spec`: how each split leg token call moves balances, supply and allowances, and when it's
  refused.
