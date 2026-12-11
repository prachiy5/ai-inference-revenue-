-- Every month: opening ARR + all movements must equal closing ARR, and this month's opening
-- must equal last month's closing. If not, ARR leaked somewhere in the logic.
with bridge as (
    select
        *,
        lag(closing_arr_usd) over (order by revenue_month) as prior_closing_arr_usd
    from {{ ref('fct_arr_bridge_monthly') }}
)

select *
from bridge
where abs(
        opening_arr_usd + new_arr_usd + expansion_arr_usd + reactivation_arr_usd
        + contraction_arr_usd + churned_arr_usd - closing_arr_usd
      ) > 0.05
   or abs(opening_arr_usd - coalesce(prior_closing_arr_usd, 0)) > 0.05
