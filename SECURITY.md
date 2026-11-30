# Security

## Reporting a vulnerability

Please report security problems privately through the **Security** tab of this repository
("Report a vulnerability"), not in a public issue.

Include the Furifox version (`furifox --version` or `dpkg -s furifox`), the device and FuriOS version,
the steps to reproduce and what an attacker could do with it.

Problems that also affect Mozilla Firefox should be reported to Mozilla as well:
https://www.mozilla.org/security/bug-bounty/

No response time is promised.

## What is in scope

- The Furifox patches to Firefox (`patches/firefox/`), in particular the hardware video decoder and
  the decoder memory that the main process allocates for the sandboxed decoder process.
- The phone interface (`mobile-ui/`) and the autoconfig loader, which run with chrome privileges.
- The Debian package and the `furifox-pwa-runtime` script.

## Supported versions

| Version | Supported |
|---|---|
| Latest release | Yes |
| Older releases | No |

Furifox follows Firefox releases. Security fixes from Mozilla reach Furifox with the next rebase on
the Firefox release that contains them.
