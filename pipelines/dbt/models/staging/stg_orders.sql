with batch as (
    select
        id,
        customer_id,
        product_id,
        quantity,
        amount::number(12,2) as amount,
        status,
        updated_at,
        'batch' as change_source,
        'r' as change_op
    from {{ source('raw', 'mysql_orders') }}
),

changes as (
    select
        id,
        customer_id,
        product_id,
        quantity,
        try_to_number(amount, 12, 2) as amount,
        status,
        updated_at,
        'cdc' as change_source,
        __op as change_op
    from {{ source('cdc', 'mysql_orders') }}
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
    id as order_id,
    customer_id,
    product_id,
    quantity,
    amount,
    status as order_status,
    updated_at
from latest
where change_op != 'd'
