# Security

## Reporting a vulnerability

Please report security problems privately through the **Security** tab of this repository
("Report a vulnerability"), not in a public issue.

Include the Sorrel version (`sorrel --version` or `dpkg -s sorrel`), the device and FuriOS version,
the steps to reproduce and what an attacker could do with it.

Problems that also affect Mozilla Firefox should be reported to Mozilla as well:
https://www.mozilla.org/security/bug-bounty/

No response time is promised.

## What is in scope

- The Sorrel patches to Firefox (`patches/firefox/`), in particular the hardware video decoder and
  the decoder memory that the main process allocates for the sandboxed decoder process.
- The phone interface (`mobile-ui/`) and the autoconfig loader, which run with chrome privileges.
- The Debian package, its launcher (`/usr/bin/sorrel`, which moves a Furifox profile once) and the
  PWAsForFirefox runtime script `sorrel-pwa-runtime`.

## Supported versions

| Version | Supported |
|---|---|
| Latest release | Yes |
| Older releases | No |

Sorrel follows Firefox releases. Security fixes from Mozilla reach Sorrel with the next rebase on
the Firefox release that contains them.
