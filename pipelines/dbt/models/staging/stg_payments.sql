with batch as (
    select
        id,
        order_id,
        method,
        amount::number(12,2) as amount,
        status,
        updated_at,
        'batch' as change_source,
        'r' as change_op
    from {{ source('raw', 'pg_payments') }}
),

changes as (
    select
        id,
        order_id,
        method,
        try_to_number(amount, 12, 2) as amount,
        status,
        updated_at,
        'cdc' as change_source,
        __op as change_op
    from {{ source('cdc', 'pg_payments') }}
),

combined as (
    select * from batch
    union all
    select * from changes
),

latest as (
    select *
    from combined
    qualify row_number() over (
        partition by id
        order by updated_at desc, iff(change_source = 'cdc', 1, 0) desc
    ) = 1
)

select
    id as payment_id,
    order_id,
    method as payment_method,
    amount as paid_amount,
    status as payment_status,
    updated_at
from latest
where change_op != 'd'
