from django.apps import AppConfig


# Register the Customer Order assessment as a Django application.
class CustomerOrdersConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "customer_orders"
