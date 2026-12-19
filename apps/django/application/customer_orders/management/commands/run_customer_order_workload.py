"""
Run a controlled Customer Order workload against PostgreSQL.

Default mode:
    Execute database operations and roll back each workload cycle.

Commit mode:
    Permanently save each generated order for inspection in Django Admin
    and PostgreSQL monitoring tools such as PMM.
"""

import time
from functools import wraps

from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction
from django.db.models import F, Sum
from django.utils import timezone

from customer_orders.models import Customer, Product, CustomerOrder




def workload_advisory_lock(command_method):
    """Prevent concurrent Customer Order workload executions."""

    @wraps(command_method)
    def locked_command(self, *args, **options):
        if connection.vendor != "postgresql":
            raise CommandError("This workload requires PostgreSQL.")

        connection.ensure_connection()

        with connection.cursor() as cursor:
            cursor.execute(
                "SELECT pg_try_advisory_lock(%s, %s)",
                (20261106, 91001),
            )
            acquired = cursor.fetchone()[0]

        if not acquired:
            raise CommandError(
                "WORKLOAD ALREADY RUNNING. No data was changed. "
                "Retry after the other workload finishes."
            )

        try:
            return command_method(self, *args, **options)
        finally:
            try:
                if connection.connection is not None:
                    with connection.cursor() as cursor:
                        cursor.execute(
                            "SELECT pg_advisory_unlock(%s, %s)",
                            (20261106, 91001),
                        )
                        released = cursor.fetchone()[0]

                    if not released:
                        self.stderr.write(
                            "WARNING: Advisory lock release not confirmed."
                        )
            except Exception as exc:
                self.stderr.write(
                    f"WARNING: Lock release could not be confirmed: {exc}"
                )
                # Closing the session releases any remaining session lock.
                connection.close()

    return locked_command


class Command(BaseCommand):
    help = "Run the Customer Order assessment workload."

    def add_arguments(self, parser):
        # Number of workload cycles to execute.
        parser.add_argument("--cycles", type=int, default=60)

        # Delay between workload cycles, in seconds.
        parser.add_argument("--pause", type=float, default=0.25)

        # Persist generated orders when this option is supplied.
        parser.add_argument(
            "--commit",
            action="store_true",
            help="Commit generated orders instead of rolling them back.",
        )

    @workload_advisory_lock
    def handle(self, *args, **options):
        cycles = options["cycles"]
        pause = options["pause"]
        commit = options["commit"]

        # Validate the requested workload parameters.
        if cycles < 1:
            raise CommandError("Cycles must be greater than zero.")

        if pause < 0:
            raise CommandError("Pause cannot be negative.")

        # Prevent accidental execution against a non-PostgreSQL database.
        if connection.vendor != "postgresql":
            raise CommandError("This workload requires PostgreSQL.")

        # Retrieve the deterministic seed customer and product.
        try:
            customer = Customer.objects.get(email="alice.williams@example.test")
            product = Product.objects.get(sku="RS-KEY-001")
        except (Customer.DoesNotExist, Product.DoesNotExist) as exc:
            raise CommandError(
                "Required seed customer or product not found. "
                "Run seed_customer_orders first."
            ) from exc

        # In commit mode, remove only orders from previous workload runs.
        # Original seeded orders and ordinary customer orders are preserved.
        if commit:
            previous_workload_orders = CustomerOrder.objects.filter(
                order_number__startswith="RS-WORKLOAD-"
            )
            removed_orders = previous_workload_orders.count()
            previous_workload_orders.delete()

            self.stdout.write(
                f"Removed {removed_orders} previous workload order(s)."
            )
        else:
            self.stdout.write(
                "Rollback mode: existing committed workload orders preserved."
            )

        # Capture baseline counts after the optional cleanup.
        initial_customers = Customer.objects.count()
        initial_products = Product.objects.count()
        initial_orders = CustomerOrder.objects.count()

        # Find the next available workload number.
        # Commit mode starts at 1 after cleanup; rollback mode avoids
        # collisions with previously committed workload orders.
        existing_numbers = CustomerOrder.objects.filter(
            order_number__startswith="RS-WORKLOAD-"
        ).values_list("order_number", flat=True)

        next_sequence = max(
            (
                int(number.rsplit("-", 1)[1])
                for number in existing_numbers
                if number.rsplit("-", 1)[-1].isdigit()
            ),
            default=0,
        ) + 1

        self.stdout.write(
            f"Next workload order: RS-WORKLOAD-{next_sequence:06d}"
        )

        mode = "COMMIT" if commit else "ROLLBACK"

        self.stdout.write(
            self.style.NOTICE(
                f"Starting {mode} workload: {cycles} cycles; pause {pause}s."
            )
        )

        for cycle in range(1, cycles + 1):
            # Isolate each workload cycle in its own transaction.
            with transaction.atomic():
                # Read existing orders and related customer/product records.
                list(
                    CustomerOrder.objects.select_related(
                        "customer", "product"
                    ).all()
                )

                # Exercise an aggregate calculation against PostgreSQL.
                CustomerOrder.objects.aggregate(
                    total_value=Sum(F("quantity") * F("unit_price"))
                )

                # Generate a unique order number for this workload cycle.
                order_number = (
                    f"RS-WORKLOAD-{next_sequence + cycle - 1:06d}"
                )

                # Insert a new customer order.
                order = CustomerOrder.objects.create(
                    order_number=order_number,
                    customer=customer,
                    product=product,
                    quantity=1,
                    unit_price=product.unit_price,
                    status="PENDING",
                    ordered_at=timezone.now(),
                )

                # Read the inserted order back from PostgreSQL.
                CustomerOrder.objects.get(pk=order.pk)

                # Update the order and verify its updated status.
                order.status = "PROCESSING"
                order.save(update_fields=["status"])

                updated_order = CustomerOrder.objects.get(pk=order.pk)

                if updated_order.status != "PROCESSING":
                    raise CommandError(
                        f"Order update verification failed: {order_number}"
                    )

                # Roll back test data in default mode.
                # Commit mode allows the transaction to complete normally.
                if not commit:
                    transaction.set_rollback(True)

            # Report progress every ten cycles and at completion.
            if cycle % 10 == 0 or cycle == cycles:
                self.stdout.write(f"Completed {cycle}/{cycles} cycles")

            # Pause between cycles to sustain the database workload.
            if pause and cycle < cycles:
                time.sleep(pause)

        # Check final database record counts.
        final_customers = Customer.objects.count()
        final_products = Product.objects.count()
        final_orders = CustomerOrder.objects.count()

        expected_orders = (
            initial_orders + cycles if commit else initial_orders
        )

        # Fail if the database counts do not match the expected outcome.
        if (
            final_customers != initial_customers
            or final_products != initial_products
            or final_orders != expected_orders
        ):
            raise CommandError(
                "Final record-count verification failed. "
                f"Orders before={initial_orders}, after={final_orders}, "
                f"expected={expected_orders}."
            )

        self.stdout.write(
            self.style.SUCCESS(
                f"PASS: {cycles} workload cycles completed in {mode} mode."
            )
        )
        self.stdout.write(f"Customers: {final_customers}")
        self.stdout.write(f"Products: {final_products}")
        self.stdout.write(f"Orders: {final_orders}")
