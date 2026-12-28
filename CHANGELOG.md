# Changelog

## Unreleased

- Filter OTP's defaults to require ECDHE and authenticated encryption for TLS 1.2. Exclude CCM suites with short tags for TLS 1.2 and 1.3. If no suites match, Mua raises `ArgumentError` before sending `STARTTLS`. You can still set `:ciphers` explicitly. https://github.com/ruslandoga/mua/pull/62
- Let OTP validate certificate chains and cache CA files. If you trust only an intermediate CA, supply its root or a `:partial_chain` callback. Mua now ignores the `:persistent_term` setting. https://github.com/ruslandoga/mua/pull/62

## v0.2.7 (2026-12-28)

- fix SMTP command injection through envelope addresses (CVE-2026-151200) https://github.com/ruslandoga/mua/security/advisories/GHSA-59qv-mg23-vqxc
- fix unbounded memory use when reading multiline SMTP replies https://github.com/ruslandoga/mua/security/advisories/GHSA-gv95-975c-m752

## v0.2.6 (2025-12-07)

- fix some type specs, add dialyzer to ci https://github.com/ruslandoga/mua/pull/80

## v0.2.5 (2025-08-25)

- stop sending double `EHLO` on SSL connections https://github.com/ruslandoga/mua/pull/77

## v0.2.4 (2024-11-09)

- implement dot stuffing https://github.com/ruslandoga/mua/pull/66

## v0.2.3 (2024-07-12)

- remove unused `guess_sender_hostname/0` https://github.com/ruslandoga/mua/pull/48
- allow skipping MX lookup (useful when using relays) https://github.com/ruslandoga/mua/pull/55

## v0.2.2 (2024-06-10)

- default to `:public_key.cacerts_get/0` instead of `CAStore`

## v0.2.1 (2024-05-30)

- improve docs

## v0.2.0 (2024-05-29)

- split transport opts by protocol (tcp/ssl) https://github.com/ruslandoga/mua/pull/44

## v0.1.6 (2024-02-27)

- support Elixir v1.13 for Swoosh integration

## v0.1.5 (2023-12-26)

- cleanup API and update docs

## v0.1.4 (2023-09-09)

- do `EHLO` or `HELO` after `STARTTLS` https://github.com/ruslandoga/mua/pull/7

## v0.1.3 (2023-07-14)

- add `Mua.TransportError` like in [Mint](https://github.com/elixir-mint/mint/blob/main/lib/mint/transport_error.ex) https://github.com/ruslandoga/mua/pull/6

## v0.1.2 (2023-07-14)

- refactor `AUTH` https://github.com/ruslandoga/mua/pull/5

## v0.1.1 (2023-07-14)

- add `AUTH` https://github.com/ruslandoga/mua/pull/4
