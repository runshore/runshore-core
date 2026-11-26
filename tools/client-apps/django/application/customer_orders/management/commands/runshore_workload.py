"""
RunShore Django workload -- started and stopped by tools/client-apps/django/workload.sh.

    python manage.py runshore_workload run --minutes N --pause-ms N --stop-file PATH
    python manage.py runshore_workload count    # workload orders now in PostgreSQL
    python manage.py runshore_workload clean    # delete every order (customers, products kept)

One cycle = one transaction on the Customer Orders tables in PostgreSQL:
  reads   the newest 20 orders with customer and product (the admin list),
          order count and value per status (aggregate), one customer's history
  writes  a new order (a seed customer and product, quantity 1-5, the product's
          price), read back, then moved pending -> processing;
          every 3rd cycle the transaction is rolled back on purpose and the
          order is checked to be absent;
          every 4th cycle an older workload order is completed (or cancelled);
          workload orders beyond the newest 30 are deleted.
Everything written carries order_number RSWL-DJANGO-<run>-<cycle>.
Seed customers, products and orders are only read, never changed.

Stops at the time limit, when the stop file appears, on SIGTERM/SIGINT, after
10 failing cycles in a row, or straight away if PostgreSQL goes away.
Takes the same advisory lock as run_customer_order_workload, so the two never
run at the same time. No password is read or printed (Django's settings and
application/.env supply the connection).
"""

import os
import random
import signal
import time
from datetime import datetime

from django.core.management.base import BaseCommand, CommandError
from django.db import InterfaceError, OperationalError, connection, transaction
from django.db.models import Count, F, Sum

from customer_orders.models import Customer, CustomerOrder, Product

MARKER = "RSWL-DJANGO-"
KEEP = 30           # workload orders kept; older ones are deleted each cycle
MAX_ERRS = 10       # failing cycles in a row before giving up
LOCK = (20261106, 91001)   # shared with run_customer_order_workload
S = CustomerOrder.OrderStatus


def say(message):
    print(f"{datetime.now():%Y-%m-%d %H:%M:%S} {message}", flush=True)


class Command(BaseCommand):
    help = "RunShore Customer Orders workload (see tools/client-apps/django/workload.sh)."

    def add_arguments(self, parser):
        parser.add_argument("action", choices=["run", "count", "clean"])
        parser.add_argument("--minutes", type=int, default=5)
        parser.add_argument("--pause-ms", type=int, default=1000)
        parser.add_argument("--stop-file", default="")

    def handle(self, *args, **o):
        if connection.vendor != "postgresql":
            raise CommandError("This workload requires PostgreSQL.")
        try:
            connection.ensure_connection()
        except (OperationalError, InterfaceError) as exc:
            first = str(exc).strip().splitlines()[0] if str(exc).strip() else type(exc).__name__
            say(f"STOP cannot reach PostgreSQL: {first} (is the port-forward up?)")
            raise SystemExit(1)

        workload = CustomerOrder.objects.filter(order_number__startswith=MARKER)
        if o["action"] == "count":
            print(workload.count(), flush=True)
            return
        if o["action"] == "clean":
            # dbplat-start-from-zero: every order goes (the seed's too), so a fresh start shows 0;
            # customers and products -- what the workload orders from -- are kept.
            orders = CustomerOrder.objects.all()
            n = orders.count()
            orders.delete()
            print(f"removed {n} order(s); customers and products kept", flush=True)
            print(f"orders now: {orders.count()}", flush=True)
            return
        self.run(o)

    # ------------------------------------------------------------------ run
    def run(self, o):
        minutes = max(1, min(60, o["minutes"]))
        pause = max(0, o["pause_ms"]) / 1000.0
        stop_file = o["stop_file"]
        stop = {"reason": ""}

        def on_signal(signum, _frame):
            stop["reason"] = stop["reason"] or "stop requested (signal)"
        signal.signal(signal.SIGTERM, on_signal)
        signal.signal(signal.SIGINT, on_signal)

        with connection.cursor() as cur:
            cur.execute("SELECT pg_try_advisory_lock(%s, %s)", LOCK)
            if not cur.fetchone()[0]:
                say("STOP another Customer Orders workload is running (advisory lock held) -- nothing changed")
                raise SystemExit(1)

        customers = list(Customer.objects.order_by("id"))
        products = list(Product.objects.filter(is_active=True).order_by("id"))
        if not customers or not products:
            say("STOP seed customers/products missing -- run: bash tools/client-apps/runshore_apps.sh start django")
            raise SystemExit(1)

        run_id = datetime.now().strftime("%y%m%d%H%M%S")
        c = dict(cycles=0, orders=0, rollbacks=0, updates=0, deletes=0, reads_ok=0, errors=0)
        bad_in_row = 0
        t0 = time.time()
        end = t0 + minutes * 60
        db_name = connection.settings_dict.get("NAME")
        say(f"START minutes={minutes} pause_ms={o['pause_ms']} database={db_name} "
            f"customers={len(customers)} products={len(products)} keep={KEEP} marker={MARKER}{run_id}")

        try:
            while True:
                if not stop["reason"] and stop_file and os.path.exists(stop_file):
                    stop["reason"] = "stop requested (stop file)"
                if not stop["reason"] and time.time() >= end:
                    stop["reason"] = f"time limit reached ({minutes} min)"
                if stop["reason"]:
                    break

                n = c["cycles"] = c["cycles"] + 1
                tag = f"{MARKER}{run_id}-{n:05d}"
                try:
                    self.cycle(n, tag, customers, products, c)
                    bad_in_row = 0
                except (OperationalError, InterfaceError) as exc:
                    c["errors"] += 1
                    say(f"ERROR {str(exc).strip().splitlines()[0]}")
                    stop["reason"] = "PostgreSQL connection lost (is the port-forward up?)"
                    break
                except Exception as exc:   # noqa: BLE001 -- counted, reported, loop goes on
                    c["errors"] += 1
                    bad_in_row += 1
                    say(f"ERROR {type(exc).__name__}: {str(exc).strip().splitlines()[0] if str(exc).strip() else ''}")
                    if bad_in_row >= MAX_ERRS:
                        stop["reason"] = f"{MAX_ERRS} failing cycles in a row"
                        break

                if n == 1 or n % 10 == 0:
                    rate = n / max(1.0, time.time() - t0)
                    say(f"PROGRESS cycle={n} orders+={c['orders']} rollbacks={c['rollbacks']} "
                        f"updates={c['updates']} deletes={c['deletes']} reads_ok={c['reads_ok']} "
                        f"errors={c['errors']} cycles/s={rate:.2f} left={max(0, round(end - time.time()))}s")
                # sleep in short steps so a stop is noticed quickly
                until = time.time() + pause
                while not stop["reason"] and time.time() < until:
                    time.sleep(min(0.2, until - time.time()))
        finally:
            now = "unknown"
            try:
                with connection.cursor() as cur:
                    cur.execute("SELECT pg_advisory_unlock(%s, %s)", LOCK)
                now = CustomerOrder.objects.filter(order_number__startswith=MARKER).count()
            except Exception:   # noqa: BLE001 -- database may be gone; closing frees the lock
                pass
            try:
                connection.close()
            except Exception:   # noqa: BLE001
                pass
            say(f"DONE reason=\"{stop['reason'] or 'exited unexpectedly'}\" seconds={round(time.time() - t0)} "
                f"cycles={c['cycles']} orders={c['orders']} rollbacks={c['rollbacks']} updates={c['updates']} "
                f"deletes={c['deletes']} reads_ok={c['reads_ok']} errors={c['errors']} workload_orders_now={now}")
        raise SystemExit(1 if c["errors"] and not c["orders"] else 0)

    # ---------------------------------------------------------------- cycle
    def cycle(self, n, tag, customers, products, c):
        customer = random.choice(customers)
        product = random.choice(products)
        rollback = n % 3 == 0
        with transaction.atomic():
            # reads: what the admin list and a user's browsing do
            list(CustomerOrder.objects.select_related("customer", "product").order_by("-ordered_at")[:20])
            list(CustomerOrder.objects.values("status").annotate(
                n=Count("id"), value=Sum(F("quantity") * F("unit_price"))))
            list(customer.orders.select_related("product").order_by("-ordered_at")[:10])
            c["reads_ok"] += 3

            # writes: a new order, read back, moved on one status
            order = CustomerOrder.objects.create(
                order_number=tag, customer=customer, product=product,
                quantity=random.randint(1, 5), unit_price=product.unit_price, status=S.PENDING)
            CustomerOrder.objects.get(pk=order.pk)
            order.status = S.PROCESSING
            order.save(update_fields=["status"])
            if CustomerOrder.objects.get(pk=order.pk).status != S.PROCESSING:
                raise CommandError(f"update not read back: {tag}")
            if rollback:
                transaction.set_rollback(True)

        if rollback:
            if CustomerOrder.objects.filter(order_number=tag).exists():
                raise CommandError(f"rolled-back order is still there: {tag}")
            c["rollbacks"] += 1
        else:
            c["orders"] += 1

        with transaction.atomic():
            # every 4th cycle: a workload order ~5 cycles old (inside the kept 30, so it
            # stays visible in the admin) is completed (1 in 4 cancelled)
            if n % 4 == 0:
                older = (CustomerOrder.objects.filter(order_number__startswith=MARKER, status=S.PROCESSING)
                         .order_by("-ordered_at", "-id")[5:6].first())
                if older is not None:
                    older.status = S.CANCELLED if n % 16 == 0 else S.COMPLETED
                    older.save(update_fields=["status"])
                    c["updates"] += 1
            # keep the newest KEEP workload orders
            old_ids = list(CustomerOrder.objects.filter(order_number__startswith=MARKER)
                           .order_by("-ordered_at", "-id").values_list("id", flat=True)[KEEP:])
            if old_ids:
                c["deletes"] += CustomerOrder.objects.filter(id__in=old_ids).delete()[0]
