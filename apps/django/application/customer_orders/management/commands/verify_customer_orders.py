from decimal import Decimal

from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction

from customer_orders.models import Customer, Product, CustomerOrder


class Command(BaseCommand):

    help = "Verify the Customer Order assessment against PostgreSQL."

    def handle(self, *args, **options):

        # Confirm that Django is connected to PostgreSQL.
        connection.ensure_connection()

        if connection.vendor != "postgresql":
            raise CommandError(
                "The Customer Order assessment must use PostgreSQL."
            )

        database = connection.settings_dict

        self.stdout.write("[OK] PostgreSQL connection established.")
        self.stdout.write(f"Database: {database['NAME']}")
        self.stdout.write(f"Host: {database['HOST']}")
        self.stdout.write(f"Port: {database['PORT']}")

        # Retrieve the PostgreSQL server version for the evidence report.
        with connection.cursor() as cursor:
            cursor.execute("SELECT version()")
            server_version = cursor.fetchone()[0]

        self.stdout.write(
            f"PostgreSQL server: {server_version.split(',')[0]}"
        )

        # Confirm that the deterministic assessment records exist.
        customer_count = Customer.objects.count()
        product_count = Product.objects.count()
        order_count = CustomerOrder.objects.count()

        self.stdout.write(
            f"Customers: {customer_count}"
        )
        self.stdout.write(
            f"Products: {product_count}"
        )
        self.stdout.write(
            f"Customer orders: {order_count}"
        )

        if customer_count < 3 or product_count < 4 or order_count < 4:
            raise CommandError(
                "Expected assessment records were not found. "
                "Run seed_customer_orders first."
            )

        # Read an order together with its customer and product.
        order = (
            CustomerOrder.objects
            .select_related("customer", "product")
            .get(order_number="RS-CO-1001")
        )

        self.stdout.write(
            f"[PASS] Order read: {order.order_number}"
        )

        self.stdout.write(
            f"[PASS] Customer relationship: {order.customer.email}"
        )

        self.stdout.write(
            f"[PASS] Product relationship: {order.product.sku}"
        )

        # Check the reverse customer-to-orders relationship.
        customer_orders = order.customer.orders.count()

        if customer_orders < 1:
            raise CommandError("Customer order relationship failed.")

        self.stdout.write(
            "[PASS] Customer reverse relationship verified."
        )

        # Check the reverse product-to-orders relationship.
        product_orders = order.product.orders.count()

        if product_orders < 1:
            raise CommandError("Product order relationship failed.")

        self.stdout.write(
            "[PASS] Product reverse relationship verified."
        )

        # Record the starting totals so the rollback can be confirmed.
        original_customer_count = Customer.objects.count()
        original_product_count = Product.objects.count()
        original_order_count = CustomerOrder.objects.count()

        # Use a transaction so temporary test records are never retained.
        with transaction.atomic():

            test_customer = Customer.objects.create(
                first_name="RunShore",
                last_name="Verification",
                email="verification-only@runshore.invalid",
            )

            test_product = Product.objects.create(
                sku="RS-VERIFY-ONLY",
                name="Temporary Verification Product",
                unit_price=Decimal("10.00"),
            )

            test_order = CustomerOrder.objects.create(
                order_number="RS-VERIFY-ONLY-0001",
                customer=test_customer,
                product=test_product,
                quantity=2,
                unit_price=Decimal("10.00"),
            )

            self.stdout.write(
                "[PASS] Temporary customer, product and order inserted."
            )

            # Read the new order from PostgreSQL.
            test_order = CustomerOrder.objects.get(
                order_number="RS-VERIFY-ONLY-0001"
            )

            if test_order.customer.email != "verification-only@runshore.invalid":
                raise CommandError("Inserted customer could not be read.")

            self.stdout.write(
                "[PASS] Inserted records read successfully."
            )

            # Update the order and save the changed status.
            test_order.status = CustomerOrder.OrderStatus.COMPLETED
            test_order.save(update_fields=["status"])

            # Retrieve the order again to confirm the update persisted.
            test_order.refresh_from_db()

            if test_order.status != CustomerOrder.OrderStatus.COMPLETED:
                raise CommandError("Order update verification failed.")

            self.stdout.write(
                "[PASS] Order update verified."
            )

            # Confirm the inserted order's foreign-key relationships.
            if test_order.customer_id != test_customer.pk:
                raise CommandError("Customer foreign key failed.")

            if test_order.product_id != test_product.pk:
                raise CommandError("Product foreign key failed.")

            self.stdout.write(
                "[PASS] Inserted foreign-key relationships verified."
            )

            # Mark this transaction for rollback.
            # The temporary verification records will not remain in PostgreSQL.
            transaction.set_rollback(True)

        # Confirm that rollback removed the temporary test records.
        if Customer.objects.filter(
            email="verification-only@runshore.invalid"
        ).exists():
            raise CommandError("Temporary customer was not rolled back.")

        if Product.objects.filter(sku="RS-VERIFY-ONLY").exists():
            raise CommandError("Temporary product was not rolled back.")

        if CustomerOrder.objects.filter(
            order_number="RS-VERIFY-ONLY-0001"
        ).exists():
            raise CommandError("Temporary order was not rolled back.")

        # Confirm the original assessment record totals are unchanged.
        if Customer.objects.count() != original_customer_count:
            raise CommandError("Customer count changed unexpectedly.")

        if Product.objects.count() != original_product_count:
            raise CommandError("Product count changed unexpectedly.")

        if CustomerOrder.objects.count() != original_order_count:
            raise CommandError("Order count changed unexpectedly.")

        self.stdout.write(
            "[PASS] Verification transaction rolled back successfully."
        )

        self.stdout.write(
            self.style.SUCCESS(
                "[PASS] Customer Order PostgreSQL assessment verified."
            )
        )
