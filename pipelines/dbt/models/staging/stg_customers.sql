select
    id as customer_id,
    name,
    email,
    country,
    updated_at
from {{ source('raw', 'mysql_customers') }}
