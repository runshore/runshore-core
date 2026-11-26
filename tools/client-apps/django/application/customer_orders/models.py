from decimal import Decimal

from django.core.validators import MinValueValidator
from django.db import models
from django.utils import timezone


# ---------------------------------------------------------------------
# CUSTOMER
#
# Represents a customer placing orders through the assessment workload.
# Each customer has a unique email address.
# ---------------------------------------------------------------------

class Customer(models.Model):

    first_name = models.CharField(max_length=100)
    last_name = models.CharField(max_length=100)

    email = models.EmailField(unique=True)

    phone = models.CharField(max_length=30, blank=True)

    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "customers"
        ordering = ["last_name", "first_name"]

    def __str__(self):
        return f"{self.first_name} {self.last_name}"


# ---------------------------------------------------------------------
# PRODUCT
#
# Represents a product available for purchase.
# SKU is the unique product identifier.
# ---------------------------------------------------------------------

class Product(models.Model):

    sku = models.CharField(max_length=40, unique=True)

    name = models.CharField(max_length=160)

    description = models.TextField(blank=True)

    unit_price = models.DecimalField(
        max_digits=12,
        decimal_places=2,
        validators=[MinValueValidator(Decimal("0.00"))],
    )

    is_active = models.BooleanField(default=True)

    class Meta:
        db_table = "products"
        ordering = ["name"]

    def __str__(self):
        return f"{self.sku} - {self.name}"


# ---------------------------------------------------------------------
# CUSTOMER ORDER
#
# Represents an order placed by a customer for a product.
#
# Foreign keys establish the customer and product relationships.
# The order's unit_price preserves the price at the time of purchase.
# ---------------------------------------------------------------------

class CustomerOrder(models.Model):

    class OrderStatus(models.TextChoices):
        PENDING = "pending", "Pending"
        PROCESSING = "processing", "Processing"
        COMPLETED = "completed", "Completed"
        CANCELLED = "cancelled", "Cancelled"

    order_number = models.CharField(max_length=40, unique=True)

    customer = models.ForeignKey(
        Customer,
        on_delete=models.PROTECT,
        related_name="orders",
    )

    product = models.ForeignKey(
        Product,
        on_delete=models.PROTECT,
        related_name="orders",
    )

    quantity = models.PositiveIntegerField(
        validators=[MinValueValidator(1)],
    )

    unit_price = models.DecimalField(
        max_digits=12,
        decimal_places=2,
    )

    status = models.CharField(
        max_length=20,
        choices=OrderStatus.choices,
        default=OrderStatus.PENDING,
    )

    ordered_at = models.DateTimeField(default=timezone.now)

    class Meta:
        db_table = "customer_orders"
        ordering = ["-ordered_at"]

        indexes = [
            models.Index(
                fields=["status", "ordered_at"],
                name="co_status_date_idx",
            ),
        ]

    def __str__(self):
        return self.order_number

    @property
    def total(self):
        # Calculate the order value from quantity and the recorded price.
        return self.quantity * self.unit_price
