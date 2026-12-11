-- Maps every account id ever used (including duplicate CRM records that were merged)
-- to the surviving account id. Usage sent under an old id still lands on the right customer.
select
    account_id                                          as source_account_id,
    coalesce(merged_into_account_id, account_id)        as account_id,
    merged_into_account_id is not null                  as is_merged_record
from {{ ref('stg_crm__accounts') }}
