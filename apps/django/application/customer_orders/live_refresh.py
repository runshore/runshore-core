"""RunShore live refresh for the Django admin (dbplat-live-refresh).

Reloads admin list pages by themselves when the customer-order data changes, so nobody
watching the screen has to press refresh while the workload runs.

- signature_view (GET /runshore/live/): row counts, highest id per table and the number of
  orders in each status. Staff only (the admin's own login); returns no record contents.
- LiveRefreshMiddleware: adds a small script to admin index and list pages (never to add,
  change, delete, password or login pages). Every 5 s the script asks signature_view and
  reloads when the answer changes -- not while a field has focus or the tab is hidden.
"""
from django.db.models import Count, Max
from django.http import JsonResponse

from .models import Customer, CustomerOrder, Product

SCRIPT = (
    b"<script>/* RunShore live refresh (dbplat-live-refresh) */(function(){"
    b"var last=null;"
    b"function busy(){var e=document.activeElement;"
    b"return !!(e&&/^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName)&&e.type!=='checkbox');}"
    b"function tick(){if(document.hidden)return;"
    b"fetch('/runshore/live/',{cache:'no-store',credentials:'same-origin'})"
    b".then(function(r){return r.ok?r.json():null;})"
    b".then(function(j){if(!j)return;if(last===null){last=j.signature;return;}"
    b"if(j.signature!==last&&!busy())window.location.reload();})"
    b".catch(function(){});}"
    b"window.setInterval(tick,5000);tick();})();</script>"
)

SKIP_SUFFIXES = ("/add/", "/change/", "/delete/", "/password/", "/login/", "/logout/", "/history/")


def signature_view(request):
    if not (request.user.is_authenticated and request.user.is_staff):
        return JsonResponse({"error": "login required"}, status=403)
    parts = []
    for model in (Customer, Product, CustomerOrder):
        agg = model.objects.aggregate(n=Count("id"), top=Max("id"))
        parts.append(f"{model._meta.db_table}:{agg['n']}:{agg['top']}")
    statuses = CustomerOrder.objects.values("status").annotate(n=Count("id")).order_by("status")
    parts.append("status:" + ",".join(f"{s['status']}={s['n']}" for s in statuses))
    return JsonResponse({"signature": "|".join(parts)})


class LiveRefreshMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        path = request.path
        if (
            request.method == "GET"
            and path.startswith("/admin/")
            and not path.endswith(SKIP_SUFFIXES)
            and response.status_code == 200
            and response.get("Content-Type", "").startswith("text/html")
            and not getattr(response, "streaming", False)
            and getattr(request, "user", None) is not None
            and request.user.is_authenticated
            and request.user.is_staff
        ):
            body = response.content
            at = body.rfind(b"</body>")
            if at != -1:
                response.content = body[:at] + SCRIPT + body[at:]
                if response.has_header("Content-Length"):
                    response["Content-Length"] = str(len(response.content))
        return response
