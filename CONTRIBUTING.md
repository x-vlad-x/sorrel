# Contributing to Sorrel

Bug reports and fixes are always welcome. For a new feature or a new patch against Firefox, open an
issue first and describe the problem and how you would measure the improvement. Report security
problems as described in [SECURITY.md](SECURITY.md), not in a public issue.

## Principles

- **Measure, then claim.** A change that is meant to make Sorrel faster or lighter comes with
  measurements on the phone, before and after, made with the scripts in `bench/` or `tests/`.
  Results go to [docs/MEASUREMENTS.md](docs/MEASUREMENTS.md).
- **Security is not traded for speed.** No change may weaken Fission, the content or decoder sandboxes,
  JIT hardening, timer precision or TLS checks in a release build.
- **Fix the engine, not the site.** No site-specific workarounds when the cause is in Firefox.
- **Small patches.** Each Firefox patch does one thing, explains why, and records its upstream status
  and rebase risk, so that it can be carried to the next Firefox version or sent upstream.
- **Everything is a script.** A build step, a test or a measurement that cannot be repeated from a
  script in this repository does not count.

## Building and testing

See [docs/BUILDING.md](docs/BUILDING.md). `ci/lint.sh` runs the static checks that need neither the
Firefox source nor a phone (script syntax, the launcher's migration tests, the package metadata);
the same checks run on every push. Before sending a change, also run the tests that cover it on a
phone, at least:

```bash
SMOKE_MOBILE=1 tests/smoke/smoke_phone.sh /usr/lib/sorrel/sorrel
tests/video/run_scenarios.sh /usr/lib/sorrel/sorrel
```

The tests use throw-away profiles below `/tmp/sorrel-test` and never touch your own profiles.

## Changes to Firefox

Firefox patches live in [`patches/firefox/`](patches/firefox) and are generated from commits on the
`sorrel-161` branch of a Firefox checkout by `build/scripts/export-patches.sh`; do not edit the
`.patch` files by hand. A commit on that branch has the subject
`Bug sorrel-<area>-<n> - <summary>. r?` and a body with these parts:

- **Why**: the problem, with numbers when there are any.
- **What**: what the patch changes.
- **Measured**: device, method, before and after.
- **Upstream status** and **Rebase risk**.

Areas: `build`, `gfx`, `media`, `ui`, `furios`, `branding`.

## Commits

Write the subject as a short sentence in the imperative, in English, with a capital letter and no
full stop or prefix. Describe the effect, not the file:

```
Decode H.264 and HEVC on the MediaTek hardware decoder
Keep Firefox's panels on screen above the bottom toolbar
```

If the change needs explaining, add a body wrapped at 72 columns: what was wrong, why, what changed
and how it was checked. Keep each commit to one change. Add user-visible changes to the
`Unreleased` section of [CHANGELOG.md](CHANGELOG.md).

## Licence

Sorrel is licensed under the Mozilla Public License 2.0, like Firefox. By contributing you agree
that your contribution is licensed under the same terms. Artwork in `branding/` is CC BY-SA 4.0;
see [docs/BRANDING.md](docs/BRANDING.md) for how the name and the artwork may be used.
