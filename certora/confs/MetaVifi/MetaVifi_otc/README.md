Run settings: the OTC desk: what each fill books, the fee it pays, and when it fills nothing.

Files:
- `otc_reverse_clip.conf`: a reverse fill past the band's top is cut into the band.
- `otc_reverse_clip_free_quotients.conf`: a reverse fill past the band's top is cut into the band, mulDiv's quotients
  free.
- `otc_slice_books_free_clip.conf`: three book rules with the band clips answered free.
- `otc_slice_door_mint.conf`: a forward fill against the mint price, at most one band under it.
- `otc_slice_door_mint_bound_one.conf`: a forward fill against the mint price, loops run once.
- `otc_slice_door_mint_lowest_fee.conf`: a forward fill against the mint price, at most one band under it, at the lowest
  desk fee.
- `otc_slice_exact_out_bounds.conf`: the exact-out fills' floor, hub and price bounds and the forward fee split.
- `otc_slice_exact_out_bounds_bracket.conf`: the exact-out fills' hub and price bounds and the forward fee split, the
  band clips free and mulDiv bracketed.
- `otc_slice_exact_out_bounds_bracket_forward.conf`: the forward fill's fee split at tryForward, the band clips free and
  mulDiv bracketed.
- `otc_slice_exact_out_bounds_bracket_forward_exact_out.conf`: the forward fill's fee split at tryForwardExactOut, the
  band clips free and mulDiv bracketed.
- `otc_slice_exact_out_bounds_free_clip.conf`: the exact-out fills' hub and price bounds and the forward fee split, the
  band clips answered free.
- `otc_slice_fill_exit_mark_bracket.conf`: a forward fill's FT per net dollar against the exit mark, clip free, mulDiv
  bracketed.
- `otc_slice_fill_ft_per_dollar.conf`: a forward fill's FT per net dollar against the mint price and the exit mark, one
  pass.
- `otc_slice_fill_never_reverts.conf`: a fill inside the deployment bounds never reverts, one at an unregistered id
  does.
- `otc_slice_fill_rate_bracket.conf`: a forward fill's FT per net dollar against the mint, clip free, mulDiv bracketed.
- `otc_slice_fill_rate_bracket_reach.conf`: a forward fill can fill, clip free, mulDiv bracketed.
- `otc_slice_fills_free_clip.conf`: six fills, split into fourteen rules, with the band clips answered free.
- `otc_slice_forward_books.conf`: a forward fill books exactly its fill, keeps both supplies, lowers the parked fiat.
- `otc_slice_forward_door_price.conf`: a forward fill's delivery at its clearing price, rounded down, and its reach.
- `otc_slice_forward_exact_out.conf`: an exact-out forward fill returns its excess, keeps both supplies, books its fill.
- `otc_slice_forward_floor.conf`: a forward fill keeps the parked fiat over its floor.
- `otc_slice_forward_rent.conf`: a forward fill's rent accrual, its reach and its exact amount.
- `otc_slice_rent_index.conf`: no fill lowers the rent index.
- `otc_slice_reverse_books.conf`: a reverse fill books exactly its fill, keeps both supplies, raises the parked fiat.
- `otc_slice_reverse_bounds.conf`: a reverse fill's price bound, hub cap and hub, and every fill's fee books.
- `otc_slice_reverse_exact_out.conf`: an exact-out reverse fill returns its excess, keeps supplies, raises the parked
  fiat.
- `otc_slice_shut_fills.conf`: the desk's checks that shut every fill, and the reach of the street price band's premise.
