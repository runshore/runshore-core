from datetime import datetime, timezone
from decimal import Decimal

from django.core.management.base import BaseCommand

from customer_orders.models import Customer, Product, CustomerOrder


# Sample customers use reserved .test email addresses.
CUSTOMERS = [
    {
        "email": "alice.williams@example.test",
        "first_name": "Alice",
        "last_name": "Williams",
        "phone": "02070001001",
    },
    {
        "email": "david.chen@example.test",
        "first_name": "David",
        "last_name": "Chen",
        "phone": "02070001002",
    },
    {
        "email": "priya.patel@example.test",
        "first_name": "Priya",
        "last_name": "Patel",
        "phone": "02070001003",
    },
]


# Sample products have stable SKU identifiers.
PRODUCTS = [
    {
        "sku": "RS-KEY-001",
        "name": "Wireless Keyboard",
        "description": "Wireless desktop keyboard.",
        "unit_price": Decimal("59.99"),
        "is_active": True,
    },
    {
        "sku": "RS-MOU-001",
        "name": "Optical Mouse",
        "description": "Optical desktop mouse.",
        "unit_price": Decimal("24.50"),
        "is_active": True,
    },
    {
        "sku": "RS-MON-001",
        "name": "27-inch Monitor",
        "description": "27-inch desktop monitor.",
        "unit_price": Decimal("249.00"),
        "is_active": True,
    },
    {
        "sku": "RS-DOC-001",
        "name": "USB-C Dock",
        "description": "USB-C docking station.",
        "unit_price": Decimal("129.00"),
        "is_active": True,
    },
]


# Each order is tied to an existing customer and product.
# Fixed UTC timestamps make the sample workload reproducible.
ORDERS = [
    {
        "order_number": "RS-CO-1001",
        "customer_email": "alice.williams@example.test",
        "product_sku": "RS-KEY-001",
        "quantity": 1,
        "unit_price": Decimal("59.99"),
        "status": CustomerOrder.OrderStatus.COMPLETED,
        "ordered_at": datetime(2026, 10, 20, 10, 0, tzinfo=timezone.utc),
    },
    {
        "order_number": "RS-CO-1002",
        "customer_email": "alice.williams@example.test",
        "product_sku": "RS-MON-001",
        "quantity": 1,
        "unit_price": Decimal("249.00"),
        "status": CustomerOrder.OrderStatus.PENDING,
        "ordered_at": datetime(2026, 10, 22, 11, 30, tzinfo=timezone.utc),
    },
    {
        "order_number": "RS-CO-1003",
        "customer_email": "david.chen@example.test",
        "product_sku": "RS-MOU-001",
        "quantity": 2,
        "unit_price": Decimal("24.50"),
        "status": CustomerOrder.OrderStatus.COMPLETED,
        "ordered_at": datetime(2026, 10, 23, 14, 15, tzinfo=timezone.utc),
    },
    {
        "order_number": "RS-CO-1004",
        "customer_email": "priya.patel@example.test",
        "product_sku": "RS-DOC-001",
        "quantity": 1,
        "unit_price": Decimal("129.00"),
        "status": CustomerOrder.OrderStatus.PROCESSING,
        "ordered_at": datetime(2026, 10, 24, 9, 45, tzinfo=timezone.utc),
    },
]


class Command(BaseCommand):

    help = "Create or update the RunShore Customer Order assessment data."

    def handle(self, *args, **options):

        # Create or update the three assessment customers.
        for customer_data in CUSTOMERS:
            email = customer_data["email"]

            defaults = {
                key: value
                for key, value in customer_data.items()
                if key != "email"
            }

            Customer.objects.update_or_create(
                email=email,
                defaults=defaults,
            )

        # Create or update the four assessment products.
        for product_data in PRODUCTS:
            sku = product_data["sku"]

            defaults = {
                key: value
                for key, value in product_data.items()
                if key != "sku"
            }

            Product.objects.update_or_create(
                sku=sku,
                defaults=defaults,
            )

        # Create or update the orders after their related records exist.
        for order_data in ORDERS:

            customer = Customer.objects.get(
                email=order_data["customer_email"]
            )

            product = Product.objects.get(
                sku=order_data["product_sku"]
            )

            CustomerOrder.objects.update_or_create(
                order_number=order_data["order_number"],
                defaults={
                    "customer": customer,
                    "product": product,
                    "quantity": order_data["quantity"],
                    "unit_price": order_data["unit_price"],
                    "status": order_data["status"],
                    "ordered_at": order_data["ordered_at"],
                },
            )

        self.stdout.write(
            self.style.SUCCESS("[PASS] Assessment data loaded.")
        )

        self.stdout.write(
            f"Customers: {Customer.objects.count()}"
        )

        self.stdout.write(
            f"Products: {Product.objects.count()}"
        )

        self.stdout.write(
            f"Customer orders: {CustomerOrder.objects.count()}"
        )
