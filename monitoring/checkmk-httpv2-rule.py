# Value of one CheckMK rule "Check HTTP web service" (ruleset active_checks:httpv2), taken from a working 3.1.0 beta.
# Five services from one rule: expected content and not only "200 OK", redirect of the old wiki, certificate (20 / 10 days).
# Use it as a model in the web interface. Do not paste it into rules.mk by hand.
{
    'endpoints': [
        {'service_name': {'prefix': 'auto', 'name': 'Blog'},
         'url': 'https://www.example.com/',
         'individual_settings': {'content': {'body': ('string', 'Name of the blog')}}},
        {'service_name': {'prefix': 'auto', 'name': 'Wiki'},
         'url': 'https://www.example.com/wiki/',
         'individual_settings': {'content': {'body': ('string', 'Title of the wiki')}}},
        # served by Isso itself: the container answers, through the reverse proxy
        {'service_name': {'prefix': 'auto', 'name': 'Comments'},
         'url': 'https://www.example.com/isso/js/embed.min.js',
         'individual_settings': {'content': {'body': ('string', 'isso')}}},
        # the review site shows drafts: alert if it stops asking search engines to stay away
        {'service_name': {'prefix': 'auto', 'name': 'Review site'},
         'url': 'https://review.example.com/',
         'individual_settings': {'content': {'body': ('string', 'noindex')}}},
        # check the redirect itself, do not follow it
        {'service_name': {'prefix': 'auto', 'name': 'Old wiki redirect'},
         'url': 'https://wiki.example.com/',
         'individual_settings': {
             'connection': {'method': ('get', None), 'redirects': 'ok'},
             'server_response': {'expected': [301]},
             'content': {'header': ('string', {'header_name': 'Location', 'header_value': 'https://www.example.com/wiki/'})}}},
    ],
    'standard_settings': {   # certificate: seconds, 20 and 10 days
        'server_response': {'expected': [200]},
        'cert': ('validate', ('fixed', (1728000.0, 864000.0))),
    },
}
