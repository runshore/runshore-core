"""
URL configuration for core project.

The `urlpatterns` list routes URLs to views. For more information please see:
    https://docs.djangoproject.com/en/6.1/topics/http/urls/
Examples:
Function views
    1. Add an import:  from my_app import views
    2. Add a URL to urlpatterns:  path('', views.home, name='home')
Class-based views
    1. Add an import:  from other_app.views import Home
    2. Add a URL to urlpatterns:  path('', Home.as_view(), name='home')
Including another URLconf
    1. Import the include() function: from django.urls import include, path
    2. Add a URL to urlpatterns:  path('blog/', include('blog.urls'))
"""
from django.contrib import admin
from django.urls import path

from customer_orders.live_refresh import signature_view  # dbplat-live-refresh

# dbplat-live-refresh: label the browser tab and header so each RunShore app is easy to tell apart.
admin.site.site_title = 'RunShore Django · PostgreSQL'
admin.site.site_header = 'RunShore Django · Customer Orders (PostgreSQL)'
admin.site.index_title = 'Customer Orders'

urlpatterns = [
    path('admin/', admin.site.urls),
    path('runshore/live/', signature_view),  # dbplat-live-refresh
]
