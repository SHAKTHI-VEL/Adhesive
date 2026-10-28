"""Load the sample e-commerce dataset into MySQL (shop) and Postgres (ops).

orders.id equals payments.order_id and shipments.order_id so downstream joins line up.
Safe to re-run: it exits early when the data is already there.
"""
import os
import random

import pymysql
import psycopg
from faker import Faker

CUSTOMERS = 5_000
PRODUCTS = 500
ORDERS = 20_000
BATCH = 1_000
ORDER_STATUSES = ["placed", "paid", "shipped", "delivered", "cancelled"]
PAYMENT_METHODS = ["card", "upi", "netbanking", "wallet"]
CARRIERS = ["bluedart", "delhivery", "ecom", "dtdc"]
SHIPMENT_STATUSES = ["pending", "in_transit", "delivered", "returned"]

fake = Faker()
Faker.seed(42)
random.seed(42)


def chunks(rows):
    for start in range(0, len(rows), BATCH):
        yield rows[start:start + BATCH]


def seed_mysql():
    conn = pymysql.connect(
        host=os.environ["MYSQL_HOST"], user=os.environ["MYSQL_USER"],
        password=os.environ["MYSQL_PASSWORD"], database="shop", autocommit=True,
    )
    cur = conn.cursor()
    cur.execute("SELECT COUNT(*) FROM customers")
    if cur.fetchone()[0] > 0:
        print("mysql: already seeded, skipping")
        # Postgres rows are derived from the orders, so reload them for a partial earlier run.
        cur.execute("SELECT customer_id, product_id, quantity, amount, status FROM orders ORDER BY id")
        return list(cur.fetchall())

    customers = [(fake.name(), fake.unique.email(), fake.country_code()) for _ in range(CUSTOMERS)]
    for batch in chunks(customers):
        cur.executemany("INSERT INTO customers (name, email, country) VALUES (%s, %s, %s)", batch)

    categories = ["books", "electronics", "home", "toys", "fashion", "grocery"]
    products = [(fake.catch_phrase()[:200], random.choice(categories), round(random.uniform(50, 5000), 2))
                for _ in range(PRODUCTS)]
    cur.executemany("INSERT INTO products (name, category, price) VALUES (%s, %s, %s)", products)

    prices = {i + 1: p[2] for i, p in enumerate(products)}
    orders = []
    for _ in range(ORDERS):
        product_id = random.randint(1, PRODUCTS)
        quantity = random.randint(1, 5)
        orders.append((random.randint(1, CUSTOMERS), product_id, quantity,
                       round(prices[product_id] * quantity, 2), random.choice(ORDER_STATUSES)))
    for batch in chunks(orders):
        cur.executemany(
            "INSERT INTO orders (customer_id, product_id, quantity, amount, status) VALUES (%s, %s, %s, %s, %s)",
            batch,
        )
    print(f"mysql: {CUSTOMERS} customers, {PRODUCTS} products, {ORDERS} orders")
    return orders


def seed_postgres(orders):
    conn = psycopg.connect(
        host=os.environ["PG_HOST"], user=os.environ["PG_USER"],
        password=os.environ["PG_PASSWORD"], dbname="ops", autocommit=True,
    )
    cur = conn.cursor()
    cur.execute("SELECT COUNT(*) FROM payments")
    if cur.fetchone()[0] > 0:
        print("postgres: already seeded, skipping")
        return

    payments = [(i + 1, random.choice(PAYMENT_METHODS), o[3], "settled" if o[4] != "placed" else "pending")
                for i, o in enumerate(orders)]
    shipments = [(i + 1, random.choice(CARRIERS), random.choice(SHIPMENT_STATUSES)) for i in range(len(orders))]
    inventory = [(product_id, random.randint(0, 500)) for product_id in range(1, PRODUCTS + 1)]
    for batch in chunks(payments):
        cur.executemany("INSERT INTO payments (order_id, method, amount, status) VALUES (%s, %s, %s, %s)", batch)
    for batch in chunks(shipments):
        cur.executemany("INSERT INTO shipments (order_id, carrier, status) VALUES (%s, %s, %s)", batch)
    cur.executemany("INSERT INTO inventory (product_id, stock) VALUES (%s, %s)", inventory)
    print(f"postgres: {len(payments)} payments, {len(shipments)} shipments, {len(inventory)} inventory rows")


if __name__ == "__main__":
    seed_postgres(seed_mysql())
