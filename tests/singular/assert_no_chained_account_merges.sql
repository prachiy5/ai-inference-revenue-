-- A merged account must point at a surviving account, not at another merged one.
-- Chains (A -> B -> C) would leave usage on a dead account id.
select child.account_id, child.merged_into_account_id, parent.merged_into_account_id as parent_merged_into
from {{ ref('stg_crm__accounts') }} as child
join {{ ref('stg_crm__accounts') }} as parent
    on child.merged_into_account_id = parent.account_id
where parent.merged_into_account_id is not null
