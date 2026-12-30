<?php
// Read only: articles, pages, themes, keywords and approved comments of a WordPress blog, as JSON.
// Usage, as the user that runs PHP:  php export-posts.php /var/www/wordpress www.example.com > posts.json
// No e-mail and no IP address is exported. Drafts and scheduled articles are: keep the file private.
if ($argc < 3) { fwrite(STDERR, "usage: php export-posts.php WORDPRESS_DIR HOST > posts.json\n"); exit(2); }
define('DISABLE_WP_CRON', true);
$_SERVER['HTTP_HOST'] = $argv[2]; $_SERVER['REQUEST_METHOD'] = 'GET'; $_SERVER['HTTPS'] = 'on';
ini_set('memory_limit', '1G');
ob_start();   // plugins sometimes print notices
require rtrim($argv[1], '/') . '/wp-load.php';
global $wpdb, $post;

$out = ['posts' => [], 'cats' => [], 'tags' => []];
foreach (['cats' => 'category', 'tags' => 'post_tag'] as $key => $taxonomy)
    foreach (get_terms(['taxonomy' => $taxonomy, 'hide_empty' => false]) as $t)
        $out[$key][$t->slug] = ['name' => html_entity_decode($t->name), 'path' => wp_parse_url(get_term_link($t), PHP_URL_PATH),
                                'description' => $t->description, 'count' => $t->count];

$allowed = ['a' => ['href' => 1]] + array_fill_keys(['b','strong','i','em','code','pre','blockquote','br','p','ul','ol','li'], []);
$rows = $wpdb->get_results("select * from {$wpdb->posts} where post_type in ('post','page') and post_status in ('publish','future','draft') order by post_date");
foreach ($rows as $row) {
    $post = get_post($row->ID); setup_postdata($post);
    // same steps as the theme: blocks or automatic paragraphs, then shortcodes
    $html = has_blocks($row->post_content) ? do_blocks($row->post_content) : wpautop($row->post_content);
    $html = do_shortcode(shortcode_unautop($html));
    $comments = [];
    foreach (get_comments(['post_id' => $row->ID, 'status' => 'approve', 'order' => 'ASC', 'type' => 'comment']) as $c)
        $comments[] = ['id' => (int) $c->comment_ID, 'parent' => (int) $c->comment_parent, 'author' => html_entity_decode($c->comment_author, ENT_QUOTES),
                       'mine' => $c->user_id > 0, 'date' => mysql2date('c', $c->comment_date_gmt . '+00:00'),
                       'html' => wpautop(wp_kses($c->comment_content, $allowed))];
    $gmt = $row->post_date_gmt != '0000-00-00 00:00:00' ? $row->post_date_gmt : get_gmt_from_date($row->post_date);
    $thumb = get_post_thumbnail_id($row->ID);
    $out['posts'][] = [
        'id' => (int) $row->ID, 'type' => $row->post_type, 'status' => $row->post_status, 'slug' => $row->post_name,
        'title' => html_entity_decode($row->post_title, ENT_QUOTES),
        'date' => get_date_from_gmt($gmt, 'c'), 'modified' => get_date_from_gmt($row->post_modified_gmt, 'c'),
        'path' => $row->post_status == 'publish' ? wp_parse_url(get_permalink($row->ID), PHP_URL_PATH) : null,
        'author' => get_the_author_meta('display_name', $row->post_author), 'excerpt' => $row->post_excerpt,
        'description' => get_post_meta($row->ID, '_yoast_wpseo_metadesc', true),   // Yoast SEO, empty without it
        'cats' => wp_get_post_terms($row->ID, 'category', ['fields' => 'slugs']), 'tags' => wp_get_post_terms($row->ID, 'post_tag', ['fields' => 'slugs']),
        'image' => $thumb ? wp_get_attachment_url($thumb) : null, 'html' => $html, 'comments' => $comments,
    ];
}
while (ob_get_level()) ob_end_clean();
echo json_encode($out, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
