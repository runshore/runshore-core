<?php
/**
 * Plugin Name: RunShore live refresh
 * Description: Reloads the post lists when a new post appears, so the RunShore workload's orders show up without pressing refresh. (dbplat-client-apps-live)
 *
 * A must-use plugin: WordPress loads it from wp-content/mu-plugins/ automatically
 * (nothing to activate). Installed by tools/client-apps/wordpress/setup/setup-wordpress.sh
 * on every run, from tools/client-apps/wordpress/setup/runshore-live-refresh.php.
 *
 * On the home page, archives, search results and the admin Posts list, a small script
 * asks the REST API every 5 seconds for the newest published post's id (read-only)
 * and reloads the page when it changes. It does nothing while the tab is hidden or
 * while someone is typing in a field.
 */
if (!defined('ABSPATH')) {
    exit;
}

function runshore_live_refresh_script() {
    $url = add_query_arg(
        array('per_page' => 1, '_fields' => 'id', 'status' => 'publish'),
        rest_url('wp/v2/posts')
    );
    ?>
<script id="runshore-live-refresh">
(function () {
  // dbplat-live-refresh-v2: an empty list counts as "no posts" (id 0), so the first order after a
  // clean reloads too; and the check runs at once when the tab becomes visible again.
  var url = <?php echo wp_json_encode($url); ?>, last = null;
  function check() {
    if (document.hidden) return;
    var a = document.activeElement;
    if (a && (a.tagName === "INPUT" || a.tagName === "TEXTAREA" || a.isContentEditable)) return;
    fetch(url, { cache: "no-store", credentials: "same-origin" })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (d) {
        if (!Array.isArray(d)) return;
        var id = d[0] ? d[0].id : 0;
        if (last === null) { last = id; return; }
        if (id !== last) location.reload();
      })
      .catch(function () {});
  }
  check();
  setInterval(check, 5000);
  document.addEventListener("visibilitychange", check);
})();
</script>
    <?php
}

add_action('wp_footer', function () {
    if (is_home() || is_front_page() || is_archive() || is_search()) {
        runshore_live_refresh_script();
    }
});

add_action('admin_footer-edit.php', function () {
    $screen = function_exists('get_current_screen') ? get_current_screen() : null;
    if ($screen && $screen->post_type === 'post') {
        runshore_live_refresh_script();
    }
});
