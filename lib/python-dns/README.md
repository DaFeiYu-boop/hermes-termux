# Hermes Python DNS adapter

`hermes_termux_dns.py` is the opt-in resolver adapter copied into Hermes' venv
by `hermes-t dns-fix on`. `dns/` is an unmodified copy of dnspython 2.9.2 from
its `py3-none-any` wheel; its ISC license is in `LICENSE.dnspython`.

The module is copied to Hermes' `site-packages`, alongside a `.pth` file. The
dnspython package itself is copied under the private directory
`hermes_termux_dns_vendor`, so it does not replace a user-installed or
future upstream `dns` package.

The adapter stays dormant unless `$HERMES_TERMUX_ROOT/python-dns.enabled` exists.
