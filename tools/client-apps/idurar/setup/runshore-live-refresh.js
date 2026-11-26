// RunShore live refresh for IDURAR (dbplat-live-refresh)
// Reloads the page by itself when IDURAR's data changes, so nobody watching the screen has
// to press refresh while a workload runs. Every 5 s it asks IDURAR's own API (with the
// logged-in user's token) for the number of customers, quotes, invoices and payments and the
// most recently updated record of each. It does nothing until someone is logged in, while the
// tab is hidden, or while a form field has focus or a dialog is open (it reloads afterwards).
// Installed by tools/client-apps/runshore_apps.sh start idurar (source: idurar/setup/).
(function () {
  var API = 'http://localhost:8888/api/';
  var ENTITIES = ['client', 'quote', 'invoice', 'payment'];
  var EVERY_MS = 5000;
  var last = null;

  function token() {
    try {
      var auth = JSON.parse(window.localStorage.getItem('auth') || 'null');
      return auth && auth.current && auth.current.token;
    } catch (e) {
      return null;
    }
  }

  function busy() {
    var el = document.activeElement;
    if (el && /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) return true;
    return !!document.querySelector('.ant-modal-wrap:not([style*="display: none"]), .ant-drawer-open');
  }

  function part(entity, t) {
    return fetch(API + entity + '/list?page=1&items=1&sortBy=updated&sortValue=-1', {
      headers: { Authorization: 'Bearer ' + t },
      credentials: 'include',
      cache: 'no-store',
    })
      .then(function (r) { return r.json(); })
      .then(function (j) {
        var count = j && j.pagination ? j.pagination.count : '?';
        var top = j && j.result && j.result[0];
        return entity + ':' + count + ':' + (top ? top._id + '@' + top.updated : '');
      });
  }

  function tick() {
    var t = token();
    if (!t || document.hidden) return;
    Promise.all(ENTITIES.map(function (e) { return part(e, t); }))
      .then(function (parts) {
        var sig = parts.join('|');
        if (last === null) { last = sig; return; }
        if (sig !== last && !busy()) window.location.reload();
      })
      .catch(function () { /* backend restarting or logged out: try again next time */ });
  }

  window.setInterval(tick, EVERY_MS);
  tick();
})();
