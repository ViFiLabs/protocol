What several scenes share: math summaries, library summaries, contract models and token models.

Folders:
- `libraries/`: summaries of the protocol's and v4's math libraries, which the scenes import in place of their code.
- `models/`: models of the contracts a scene calls but does not run: venues, PoolManager, factory, keeper, governance.
- `tokens/`: models of the tokens and of the token calls every scene makes.

Files:
- `bitops.spec`: Uniswap v4 delta packing answered by the exact relation of a word to its two int128 legs; bit layout
  not modelled.
- `constants.spec`: protocol-wide units for the library slices, which attach no target setup to hold them.
- `delta_word.spec`: Uniswap v4 delta word: the equation between one int256 word and its two int128 legs, and nothing
  else.
- `env.spec`: the call environment every scene's rules start from.
- `math.spec`: OpenZeppelin Math answered by the exact integer each function returns; every library refusal stays.
