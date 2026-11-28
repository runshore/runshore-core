<?php
// php remove_defaults.php <wordpress folder>          (dbplat-wp-no-defaults)
// Removes the sample content every new WordPress install creates -- the "Sample Page" (shown in
// the theme's menu) and the "Hello world!" post with its sample comment -- so the RunShore demo
// site starts empty and shows only what the workload writes. Only the untouched originals are
// removed (matched by slug AND title); anything renamed or added by a person is left alone.
// Called by setup-wordpress.sh on every run; safe to run again. Prints one line:
//   DEFAULTS_REMOVED <n>
if ($argc < 2) { fwrite(STDERR, "usage: remove_defaults.php <wordpress folder>\n"); exit(2); }
define('WP_USE_THEMES', false);
require $argv[1] . '/wp-load.php';

$removed = 0;
$defaults = array(
    array('sample-page', 'page', 'Sample Page'),
    array('hello-world', 'post', 'Hello world!'),
);
foreach ($defaults as $d) {
    list($slug, $type, $title) = $d;
    $p = get_page_by_path($slug, OBJECT, $type);
    if ($p && $p->post_title === $title) {
        // force = true: deleted outright (not to Trash); a post's comments are deleted with it
        if (wp_delete_post($p->ID, true)) {
            $removed++;
        }
    }
}
echo "DEFAULTS_REMOVED $removed\n";
