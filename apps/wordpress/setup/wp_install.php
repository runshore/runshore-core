<?php
// RunShore: complete the WordPress installation from the command line, only if it is not
// installed yet (same as the browser form at wp-admin/install.php, without the browser).
// php wp_install.php <wordpress folder> <site url> <title> <admin user> <admin email>
// The admin password comes from the environment (WP_ADMIN_PASSWORD), never the command line.
// Prints ALREADY_INSTALLED, INSTALLED or FAILED <reason>.
if ($argc < 6) { fwrite(STDERR, "usage: wp_install.php dir url title user email\n"); exit(2); }
[$self, $dir, $url, $title, $user, $email] = $argv;
$pw = getenv('WP_ADMIN_PASSWORD');
if ($pw === false || strlen($pw) < 12) { echo "FAILED admin password missing\n"; exit(1); }
$p = parse_url($url);
$_SERVER['HTTP_HOST']   = $p['host'] . (isset($p['port']) ? ':' . $p['port'] : '');
$_SERVER['REQUEST_URI'] = '/';
$_SERVER['SERVER_NAME'] = $p['host'];
define('WP_INSTALLING', true);
// No "new site" email from a local demo install.
function wp_new_blog_notification($a = '', $b = '', $c = '', $d = '', $e = '') {}
require $dir . '/wp-load.php';
require_once ABSPATH . 'wp-admin/includes/upgrade.php';
if (is_blog_installed()) { echo "ALREADY_INSTALLED\n"; exit(0); }
$r = wp_install($title, $user, $email, false, '', wp_slash($pw));
if (!is_blog_installed() || empty($r['user_id'])) { echo "FAILED wp_install did not complete\n"; exit(1); }
update_option('siteurl', rtrim($url, '/'));
update_option('home', rtrim($url, '/'));
echo "INSTALLED user=$user\n";
