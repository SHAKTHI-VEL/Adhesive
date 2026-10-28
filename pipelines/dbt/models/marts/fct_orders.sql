-- One row per order with its customer, payment and shipment state.
-- Orders, payments and shipments share the order id, so the joins are one to one.
select
    o.order_id,
    o.customer_id,
    c.name as customer_name,
    c.country as customer_country,
    o.product_id,
    p.name as product_name,
    o.quantity,
    o.amount,
    o.order_status,
    pay.payment_status,
    ship.shipment_status,
    greatest(
        o.updated_at,
        coalesce(pay.updated_at, o.updated_at),
        coalesce(ship.updated_at, o.updated_at)
    ) as updated_at
from {{ ref('stg_orders') }} as o
left join {{ ref('stg_customers') }} as c on o.customer_id = c.customer_id
left join {{ ref('stg_products') }} as p on o.product_id = p.product_id
left join {{ ref('stg_payments') }} as pay on o.order_id = pay.order_id
left join {{ ref('stg_shipments') }} as ship on o.order_id = ship.order_id
