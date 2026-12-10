# The OTC desk

The desk fills forward, USDC in and FT out, and in reverse, FT in and USDC out. These rules state what each fill books,
the fee each fee book gets, and when a fill fills nothing.

- `MetaVifi_otc_slice.spec`: each fill's exact books, fee and rent index gain; on a stale rate no fill fills anything.
- `MetaVifi_otc_slice_doors_shut.spec`: no fill fills through an external function with no price, on a pending print, past the street price band or with the mint price over the live price.
- `MetaVifi_otc_slice_door_mint.spec`: with one listed currency, a forward fill can clear under the mint price.
- `MetaVifi_otc_slice_door_mint_lowest_fee_run.spec`: the same reach, its witness looked for at the lowest desk fee creation admits.
- `MetaVifi_otc_slice_exact_out_bounds.spec`: an exact-out reverse fill's intake and payout at the fill rate; a forward fill's fee shares.
- `MetaVifi_otc_slice_forward_door_price.spec`: a forward fill delivers its net dollars' worth of fiat at its clearing price, rounded down, and can leave the floor a remainder.
- `MetaVifi_otc_slice_fill_ft_per_dollar.spec`: a forward fill gives no more FT per net dollar than the mint price or the exit mark, and at most one band under the mint price.
- `MetaVifi_otc_slice_rent_index.spec`: none of the desk's four fills lowers the currency's rent index.
- `MetaVifi_otc_reverse_clip.spec`: a reverse fill that would leave the desk's effect above the band's top is cut back into the band.
- `MetaVifi_otc_reverse_clip_free_quotients_run.spec`: the same with mulDiv's quotients answered freely, alike for alike inputs, which can add a failure, never hide one.
