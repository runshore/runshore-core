# Create the Django project named core inside application/.
application/venv/bin/django-admin startproject core application

# Confirm that the project files were created.
ls -l application/manage.py application/core/settings.py

# Check the Django project configuration.
application/venv/bin/python application/manage.py check
