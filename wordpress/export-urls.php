<?php
// Read only: every address WordPress knows (articles, pages, attachments, themes, keywords, old names, authors), as JSON.
// Usage, as the user that runs PHP:  php export-urls.php /var/www/wordpress www.example.com > urls.json
if ($argc < 3) { fwrite(STDERR, "usage: php export-urls.php WORDPRESS_DIR HOST > urls.json\n"); exit(2); }
define('DISABLE_WP_CRON', true);
$_SERVER['HTTP_HOST'] = $argv[2]; $_SERVER['REQUEST_METHOD'] = 'GET'; $_SERVER['HTTPS'] = 'on';
ini_set('memory_limit', '1G');
ob_start();
require rtrim($argv[1], '/') . '/wp-load.php';
global $wpdb;

$out = ['posts' => [], 'terms' => [], 'old' => [], 'authors' => []];
foreach (get_posts(['numberposts' => -1, 'post_status' => ['publish', 'inherit'], 'post_type' => ['post', 'page', 'attachment']]) as $p)
    $out['posts'][] = ['id' => $p->ID, 'type' => $p->post_type, 'url' => get_permalink($p->ID),
                       'file' => $p->post_type == 'attachment' ? wp_get_attachment_url($p->ID) : null];
foreach (get_terms(['taxonomy' => ['category', 'post_tag'], 'hide_empty' => false]) as $t)
    $out['terms'][] = ['id' => $t->term_id, 'type' => $t->taxonomy, 'url' => get_term_link($t), 'slug' => $t->slug, 'count' => $t->count];
foreach ($wpdb->get_results("select post_id, meta_value from {$wpdb->postmeta} where meta_key = '_wp_old_slug'") as $r)
    $out['old'][] = ['id' => (int) $r->post_id, 'slug' => $r->meta_value];
foreach (get_users() as $u) $out['authors'][] = get_author_posts_url($u->ID);
while (ob_get_level()) ob_end_clean();
echo json_encode($out, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
