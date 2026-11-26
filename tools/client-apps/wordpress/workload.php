<?php
/*
 * RunShore WordPress workload (driven by workload.sh -- do not run by hand).
 *
 *   php workload.php run   <wp_dir> <base_url> <minutes> <pause_ms> <stop_file>
 *   php workload.php count <wp_dir> <base_url>
 *   php workload.php clean <wp_dir> <base_url>
 *
 * Each cycle does what a visitor and an editor would do:
 *   reads  (HTTP, through the running site): home page, search, REST post list, one order post
 *   writes (through WordPress's own functions, so its own DB connection is used):
 *          a new "customer order" post, a comment on a recent one, every 3rd cycle an edit,
 *          and deleting the oldest workload posts beyond KEEP so the database stays small.
 * Every workload post is in the "RunShore Workload" category and carries the meta key
 * _runshore_workload, so "clean" removes only workload posts and nothing else.
 * Stops by itself at the time limit, when the stop file appears, on SIGTERM, or after
 * 10 errors in a row (for example the MySQL port-forward went away).
 * No password is read or printed here: WordPress connects with its own wp-config.php.
 */

const CAT_NAME = 'RunShore Workload';
const CAT_SLUG = 'runshore-workload';
const META_KEY = '_runshore_workload';
const KEEP     = 30;      // workload posts kept; older ones are deleted each cycle
const MAX_ERRS = 10;      // consecutive failing cycles before giving up

// Only rs_-prefixed names at global scope: WordPress owns globals such as $wp, $post and $id.
$rs_mode = $argv[1] ?? '';
$rs_dir  = $argv[2] ?? '';
$rs_base = rtrim($argv[3] ?? '', '/');
if (!in_array($rs_mode, ['run', 'count', 'clean'], true) || !is_file("$rs_dir/wp-load.php") || $rs_base === '') {
    fwrite(STDERR, "usage: php workload.php run|count|clean <wp_dir> <base_url> [minutes pause_ms stop_file]\n");
    exit(2);
}

// WordPress expects a web request; give it the site's host so it does not warn or redirect.
$rs_u = parse_url($rs_base);
$_SERVER['HTTP_HOST']   = $rs_u['host'] . (isset($rs_u['port']) ? ':' . $rs_u['port'] : '');
$_SERVER['SERVER_NAME'] = $rs_u['host'];
$_SERVER['REQUEST_URI'] = '/';
define('WP_USE_THEMES', false);

function ts() { return date('Y-m-d H:i:s'); }
function say($m) { echo ts() . ' ' . $m . "\n"; }

// When WordPress cannot reach MySQL it calls wp_die(), which prints an HTML error page and
// exits. This handler (registered before WordPress loads) turns that into an exception, so
// the log gets one plain line and the run ends with a proper DONE line.
function rs_wp_die($message = '', $title = '', $args = []) {
    $m = is_wp_error($message) ? $message->get_error_message() : (string)$message;
    throw new RuntimeException('WordPress stopped: ' . trim(preg_replace('/\s+/', ' ', strip_tags($m))));
}
function rs_wp_die_handler() { return 'rs_wp_die'; }
$GLOBALS['wp_filter']['wp_die_handler'][10][] = ['function' => 'rs_wp_die_handler', 'accepted_args' => 1];

try {
    require "$rs_dir/wp-load.php";
} catch (Throwable $rs_e) {
    say('STOP ' . $rs_e->getMessage() . ' (is the MySQL port-forward up?)');
    exit(1);
}

// IDs of all workload posts, newest first.
function workload_ids() {
    return get_posts([
        'post_type' => 'post', 'post_status' => 'any', 'numberposts' => -1,
        'meta_key' => META_KEY, 'orderby' => 'ID', 'order' => 'DESC',
        'fields' => 'ids', 'suppress_filters' => true,
    ]);
}

function http_get($url, $ctx) {
    $body = @file_get_contents($url, false, $ctx);
    $code = 0;
    foreach ($http_response_header ?? [] as $h) {
        if (preg_match('#^HTTP/\S+\s+(\d{3})#', $h, $m)) $code = (int)$m[1];   // last status (after redirects)
    }
    return [$code, $body === false ? 0 : strlen($body)];
}

function rs_main($mode, $base, $argv) {
if ($mode === 'count') {
    echo count(workload_ids()) . "\n";
    exit(0);
}

if ($mode === 'clean') {
    $n = 0;
    foreach (workload_ids() as $id) { if (wp_delete_post($id, true)) $n++; }   // also removes its comments
    $t = get_term_by('slug', CAT_SLUG, 'category');
    if ($t) wp_delete_term($t->term_id, 'category');
    say("CLEAN removed $n workload post(s) and their comments" . ($t ? ', category removed' : ''));
    exit(0);
}

// ---------------------------------------------------------------- run
$minutes = max(1, (int)($argv[4] ?? 5));
$pause   = max(0, (int)($argv[5] ?? 1000));
$stopf   = $argv[6] ?? '';
$end     = time() + 60 * $minutes;

$stop_reason = '';
if (function_exists('pcntl_async_signals')) {             // graceful stop on TERM/INT
    pcntl_async_signals(true);
    $h = function () use (&$stop_reason) { $stop_reason = 'stop requested (signal)'; };
    pcntl_signal(SIGTERM, $h);
    pcntl_signal(SIGINT, $h);
}

// The category, created once.
$t = get_term_by('slug', CAT_SLUG, 'category');
if (!$t) {
    $r = wp_insert_term(CAT_NAME, 'category', ['slug' => CAT_SLUG,
        'description' => 'Posts written by the RunShore WordPress workload (removed by workload.sh clean).']);
    if (is_wp_error($r)) { say('STOP could not create the category: ' . $r->get_error_message()); exit(1); }
    $cat = (int)$r['term_id'];
} else {
    $cat = (int)$t->term_id;
}
$admins = get_users(['role' => 'administrator', 'number' => 1, 'fields' => 'ID']);
if (!$admins) { say('STOP no administrator user -- finish the WordPress install first'); exit(1); }
$author = (int)$admins[0];

$ctx = stream_context_create(['http' => ['timeout' => 10, 'ignore_errors' => true,
    'header' => "User-Agent: RunShore-workload\r\n"]]);

$products = ['Laptop stand', 'USB-C hub', 'Desk lamp', 'Office chair', 'Monitor arm',
             'Keyboard', 'Webcam', 'Headset', 'Notebook pack', 'Cable kit'];
$names    = ['Ada', 'Grace', 'Alan', 'Linus', 'Margaret', 'Dennis', 'Barbara', 'Ken', 'Radia', 'Edsger'];
$c = ['cycles' => 0, 'reads_ok' => 0, 'reads_err' => 0, 'posts' => 0, 'comments' => 0,
      'updates' => 0, 'deletes' => 0, 'errors' => 0];
$bad_in_row = 0;
$t0 = microtime(true);
$GLOBALS['rs_done'] = false;
$GLOBALS['rs_c'] = &$c;
register_shutdown_function(function () {
    if (!empty($GLOBALS['rs_done'])) return;
    $c = $GLOBALS['rs_c']; $err = error_get_last();
    say('DONE reason="exited unexpectedly' . ($err ? ': ' . $err['message'] : '') . "\" cycles={$c['cycles']}"
        . " reads_ok={$c['reads_ok']} posts={$c['posts']} comments={$c['comments']} updates={$c['updates']}"
        . " deletes={$c['deletes']} errors={$c['errors']}");
});

say("START minutes=$minutes pause_ms=$pause site=$base category=" . CAT_NAME . " keep=" . KEEP);

while (true) {
    if ($stop_reason === '' && $stopf !== '' && is_file($stopf)) $stop_reason = 'stop requested (stop file)';
    if ($stop_reason === '' && time() >= $end) $stop_reason = "time limit reached ($minutes min)";
    if ($stop_reason !== '') break;

    $c['cycles']++;
    $n = $c['cycles'];
    $cycle_err = 0;
    try {
        // ---- writes: one new order post
        $qty  = random_int(1, 5);
        $prod = $products[array_rand($products)];
        $who  = $names[array_rand($names)];
        $id = wp_insert_post([
            'post_title'    => sprintf('Order %s-%04d: %d x %s for %s', date('His'), $n, $qty, $prod, $who),
            'post_content'  => sprintf('<p>Customer %s ordered %d x %s at %s (RunShore workload cycle %d).</p>',
                                       $who, $qty, $prod, ts(), $n),
            'post_status'   => 'publish', 'post_author' => $author,
            'post_category' => [$cat], 'meta_input' => [META_KEY => 1],
        ], true);
        if (is_wp_error($id)) { $cycle_err++; say('ERROR insert post: ' . $id->get_error_message()); }
        else $c['posts']++;

        $recent = get_posts(['post_type' => 'post', 'numberposts' => 10, 'meta_key' => META_KEY,
                             'orderby' => 'ID', 'order' => 'DESC', 'fields' => 'ids', 'suppress_filters' => true]);

        // ---- writes: a comment on a recent order
        if ($recent) {
            $pid = $recent[array_rand($recent)];
            $cid = wp_insert_comment(['comment_post_ID' => $pid, 'comment_author' => 'RunShore workload',
                'comment_content' => 'Delivery update at ' . ts() . ': ' .
                    ['packed', 'dispatched', 'out for delivery', 'delivered'][random_int(0, 3)],
                'comment_approved' => 1]);
            if ($cid) $c['comments']++; else { $cycle_err++; say('ERROR insert comment'); }
        }

        // ---- writes: every 3rd cycle, edit a recent order
        if ($n % 3 === 0 && $recent) {
            $pid = $recent[array_rand($recent)];
            $p = get_post($pid);
            if ($p) {
                $r = wp_update_post(['ID' => $pid,
                    'post_content' => $p->post_content . '<p>Updated ' . ts() . '.</p>'], true);
                if (is_wp_error($r)) { $cycle_err++; say('ERROR update post: ' . $r->get_error_message()); }
                else $c['updates']++;
            }
        }

        // ---- writes: keep the newest KEEP workload posts, delete the rest
        $ids = workload_ids();
        foreach (array_slice($ids, KEEP) as $old) {
            if (wp_delete_post($old, true)) $c['deletes']++; else $cycle_err++;
        }

        // ---- reads: what a visitor does
        $urls = [$base . '/', $base . '/?s=order', $base . '/?rest_route=/wp/v2/posts&per_page=5'];
        if ($recent) $urls[] = $base . '/?p=' . $recent[array_rand($recent)];
        foreach ($urls as $url) {
            [$code] = http_get($url, $ctx);
            if ($code >= 200 && $code < 400) $c['reads_ok']++;
            else { $c['reads_err']++; $cycle_err++; if ($c['reads_err'] <= 5) say("ERROR read $url -> HTTP $code"); }
        }
    } catch (Throwable $e) {
        $cycle_err++;
        say('ERROR ' . get_class($e) . ': ' . $e->getMessage());
        if (stripos($e->getMessage(), 'database connection') !== false) {
            $c['errors'] += $cycle_err;
            $stop_reason = 'MySQL connection lost (is the port-forward up?)';
            break;
        }
    }

    global $wpdb;
    if (!empty($wpdb->last_error)) { $cycle_err++; say('ERROR database: ' . $wpdb->last_error); $wpdb->last_error = ''; }

    $c['errors'] += $cycle_err;
    $bad_in_row = $cycle_err ? $bad_in_row + 1 : 0;
    if ($bad_in_row >= MAX_ERRS) { $stop_reason = MAX_ERRS . ' failing cycles in a row (is the site / MySQL port-forward up?)'; break; }

    if ($n % 50 === 0) wp_cache_flush();          // keep this long-running process small
    if ($n === 1 || $n % 10 === 0) {
        $rate = round($n / max(1, microtime(true) - $t0), 2);
        say("PROGRESS cycle=$n reads_ok={$c['reads_ok']} posts+={$c['posts']} comments+={$c['comments']}"
            . " updates={$c['updates']} deletes={$c['deletes']} errors={$c['errors']} cycles/s=$rate left=" . max(0, $end - time()) . 's');
    }
    if ($pause > 0) usleep($pause * 1000);
}

$secs = round(microtime(true) - $t0);
try { $now = count(workload_ids()); } catch (Throwable $e) { $now = 'unknown'; }
say("DONE reason=\"$stop_reason\" seconds=$secs cycles={$c['cycles']} reads_ok={$c['reads_ok']} reads_err={$c['reads_err']}"
    . " posts={$c['posts']} comments={$c['comments']} updates={$c['updates']} deletes={$c['deletes']} errors={$c['errors']}"
    . " workload_posts_now=$now");
$GLOBALS['rs_done'] = true;
exit($c['errors'] > 0 && $c['posts'] === 0 ? 1 : 0);
}

rs_main($rs_mode, $rs_base, $argv);
