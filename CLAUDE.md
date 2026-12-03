# Actifit iOS: rules for Claude

## Never mention Steem

Steem is a hard NO for Actifit. It must never appear in anything written for this app:
App Store metadata (description, promotional text, keywords, subtitle, What's New),
screenshots, release notes, announcements, user-visible strings in any language, or code
comments.

- Rewards are AFIT, HIVE and SPORTS. Accounts are Hive accounts.
- Fitbit is retired (Nov 2026): don't mention it in marketing copy. Say Apple Health / Apple Watch.
- Existing internal identifiers (for example `steemit_username`, `PostToSeemitViewModel2`) are
  stored data or file names; leave them unless a change is planned, and never add new ones.
- Before any metadata, copy or string change, and before a release, search for `steem` and
  `fitbit` (case-insensitive) and fix or flag what you find.
