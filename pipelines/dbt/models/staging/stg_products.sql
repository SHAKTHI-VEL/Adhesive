select
    id as product_id,
    name,
    category,
    price,
    updated_at
from {{ source('raw', 'mysql_products') }}
