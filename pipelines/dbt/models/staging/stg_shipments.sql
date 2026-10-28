with batch as (
    select
        id,
        order_id,
        carrier,
        status,
        updated_at,
        'batch' as change_source,
        'r' as change_op
    from {{ source('raw', 'pg_shipments') }}
),

changes as (
    select
        id,
        order_id,
        carrier,
        status,
        updated_at,
        'cdc' as change_source,
        __op as change_op
    from {{ source('cdc', 'pg_shipments') }}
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
    id as shipment_id,
    order_id,
    carrier,
    status as shipment_status,
    updated_at
from latest
where change_op != 'd'
