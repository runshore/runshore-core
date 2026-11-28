from django.contrib import admin

from .models import Customer, Product, CustomerOrder


# Display customer records in the Django Admin interface.
@admin.register(Customer)
class CustomerAdmin(admin.ModelAdmin):

    list_display = (
        "first_name",
        "last_name",
        "email",
        "phone",
        "created_at",
    )

    search_fields = (
        "first_name",
        "last_name",
        "email",
    )


# Display the product catalogue in Django Admin.
@admin.register(Product)
class ProductAdmin(admin.ModelAdmin):

    list_display = (
        "sku",
        "name",
        "unit_price",
        "is_active",
    )

    search_fields = ("sku", "name")

    list_filter = ("is_active",)


# Display customer orders and their relationships.
@admin.register(CustomerOrder)
class CustomerOrderAdmin(admin.ModelAdmin):

    list_display = (
        "order_number",
        "customer",
        "product",
        "quantity",
        "unit_price",
        "status",
        "ordered_at",
    )

    search_fields = (
        "order_number",
        "customer__email",
        "product__sku",
    )

    list_filter = (
        "status",
        "ordered_at",
    )

    # Load customer and product details with each order.
    list_select_related = ("customer", "product")
