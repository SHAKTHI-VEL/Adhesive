select
    id as inventory_id,
    product_id,
    stock,
    updated_at
from {{ source('raw', 'pg_inventory') }}
