# The split legs

SplitLeg is one leg of a split, FT or RT: an 18-decimal ERC20 that only the protocol may mint or burn. These rules run
on both legs. They state who may move a balance, the supply or an allowance, what a mint, burn or transfer moves and
by exactly how much, and when a mint, burn or transfer fails.

- `SplitLeg_properties.spec`: how balances, the supply and allowances may move and who may move them; a mint's, burn's and transfer's exact moves; 18 decimals; when a mint, burn or transfer fails.
- `SplitLeg_properties_transfer_from.spec`: when a transferFrom fails.
