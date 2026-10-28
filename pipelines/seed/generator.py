"""Continuously create orders (plus payment and shipment) and advance a shipment, to drive CDC."""
import os
import random
import time

import pymysql
import psycopg

INTERVAL_SECONDS = 2

mysql_conn = pymysql.connect(
    host=os.environ["MYSQL_HOST"], user=os.environ["MYSQL_USER"],
    password=os.environ["MYSQL_PASSWORD"], database="shop", autocommit=True,
)
pg_conn = psycopg.connect(
    host=os.environ["PG_HOST"], user=os.environ["PG_USER"],
    password=os.environ["PG_PASSWORD"], dbname="ops", autocommit=True,
)

while True:
    with mysql_conn.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM customers")
        customer_count = cur.fetchone()[0]
        cur.execute("SELECT id, price FROM products ORDER BY RAND() LIMIT 1")
        product_id, price = cur.fetchone()
        quantity = random.randint(1, 5)
        amount = round(float(price) * quantity, 2)
        cur.execute(
            "INSERT INTO orders (customer_id, product_id, quantity, amount, status) VALUES (%s, %s, %s, %s, 'placed')",
            (random.randint(1, customer_count), product_id, quantity, amount),
        )
        order_id = cur.lastrowid

    with pg_conn.cursor() as cur:
        cur.execute(
            "INSERT INTO payments (order_id, method, amount, status) VALUES (%s, %s, %s, 'pending')",
            (order_id, random.choice(["card", "upi", "netbanking", "wallet"]), amount),
        )
        cur.execute(
            "INSERT INTO shipments (order_id, carrier, status) VALUES (%s, %s, 'pending')",
            (order_id, random.choice(["bluedart", "delhivery", "ecom", "dtdc"])),
        )
        cur.execute(
            "UPDATE shipments SET status = %s WHERE id = (SELECT id FROM shipments ORDER BY random() LIMIT 1)",
            (random.choice(["in_transit", "delivered"]),),
        )
    print(f"order {order_id} created", flush=True)
    time.sleep(INTERVAL_SECONDS)
