-- An account can only have one set of contract terms in force on any day.
select a.account_id, a.change_id, b.change_id as overlapping_change_id
from {{ ref('int_contract_versions') }} as a
join {{ ref('int_contract_versions') }} as b
    on a.account_id = b.account_id
    and a.change_id < b.change_id
    and a.valid_from < coalesce(b.valid_to, '9999-12-31'::date)
    and b.valid_from < coalesce(a.valid_to, '9999-12-31'::date)
