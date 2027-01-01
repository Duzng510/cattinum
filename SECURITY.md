# Security

## Reporting a vulnerability

Report security issues privately with GitHub's private vulnerability reporting: open the repository's **Security** tab and choose **Report a vulnerability** (Security Advisories). Do not open a public issue for a vulnerability.

Include the affected file or script, reproduction steps and impact. This is a personal project maintained on a best-effort basis; there is no bug bounty.

## Secret leaks

A leaked secret is treated as burned: rotate it first, then remove it from history (L17). The gate scans tracked files for secret patterns on every run; a missing scanner is a `FAIL`, never a skip.
