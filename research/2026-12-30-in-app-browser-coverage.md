# Preserving Reddit reviews in Safari

An approved external search click in Safari and an unapproved link in another
app can lead to exactly the same post URL. Keep the existing Safari review
guard, including its one-post permission and mature-content checks. A blanket
Reddit deny would also block the approved click.

## Evidence

- **Hardware result after deployment.** The user reported unrestricted Reddit
  browsing inside ChatGPT with site content blocking off. The last verified
  deployment, Vigil Personal 0.3.324 (327), included `com.apple.SafariViewService`
  in its signed app restrictions. The phone was unreachable for a fresh read.
  The result rules out relying on that restriction in ChatGPT. It does not
  identify the browser implementation or establish coverage in Kalshi.
- The user reported that ChatGPT's in-app browser initially hid Reddit but
  exposed the page when site content blocking was off. Kalshi remains unverified.
- The signed profile matched the deployment receipt. Its seven built-in filters
  restrict discovery and age-check routes. A benign example thread did not
  match a literal deny. This check does not measure Apple's automatic classifier.
- The [WebKit fixture](../tests/fixtures/ios-in-app-browser.swift) passed with the
  bundled content rule list. In a separate offline WebKit control with only a
  synthetic gardening article, the article was visible with neither guard.
  The review script alone hid it during a pending check, showed it after a
  simulated grant, and hid it on page exit. Neither test establishes which
  scripts another app loads. No real Reddit page was requested.
- The iOS 27 runtime identifies Safari as `com.apple.mobilesafari` and the
  hidden Safari sheet service as `com.apple.SafariViewService`. The paired phone
  reported a running SafariViewService process. That does not identify its
  caller. [Microsoft also documents the separate identities for SSO](https://learn.microsoft.com/en-us/entra/identity-platform/apple-sso-plugin).
- Xcode's local profile validator accepted three temporarily signed test copies
  of the policy. These contained the baseline, the baseline with the service
  added to the restricted apps, and a control with a nonexistent identifier.
  It checks syntax without establishing whether iOS enforces the entry.
  The test copies were discarded. No phone policy was changed.

## Decision after the hardware test

The service identifier in the signed restrictions matched the iOS runtime
exactly. The profile contained a single app restrictions payload with the
service in its deny list. The deployment receipt matched the signed content.
The service entry did not provide the required protection in ChatGPT.
Vigil now also restricts the native apps directly using `com.openai.chat` and
`com.kalshi.mobile`. The latter is a precaution requested by the user.
This leaves the Safari browser and Reddit review guard unchanged.

## Options and limits

1. **Restrict the Safari sheet service.** This failed to protect the ChatGPT path.
   [Apple warns that restricting system apps can affect other functions](https://github.com/apple/device-management/blob/release/mdm/profiles/com.apple.applicationaccess.yaml).
   The effect could extend to unrelated links and sign-in flows. Apps with their
   own web views would still need independent testing.
2. **Manage extensions.** Apple's [AlwaysOn setting](https://developer.apple.com/documentation/devicemanagement/safariextensionsettingsextensiondictionaryobject)
   controls extension state through [declarative management](https://developer.apple.com/documentation/devicemanagement/safariextensionsettings).
   I found no documented guarantee that this removes the sheet's site control.
   I found no enforceable external-browser setting for either consumer app.
3. **Filter by source app.** An [on-device filter](https://developer.apple.com/documentation/networkextension/nefilterflow)
   can receive source app information, but attribution for these sheets needs
   hardware evidence. [Network Extensions](https://developer.apple.com/help/account/reference/supported-capabilities-ios)
   are unavailable under Personal Team signing. Apple's
   [per-app filter identifier](https://github.com/apple/device-management/blob/release/mdm/profiles/com.apple.webcontent-filter.yaml)
   applies to plug-ins for managed apps. The built-in filter cannot use it to
   distinguish an approved Safari click.

## Criteria for future hardware tests

Retain all existing protections and the verified app and policy update process.
Use benign links and leave content blockers enabled. A profile receipt alone
cannot establish enforcement in an in-app browser.

- Confirm the same ChatGPT and Kalshi links cannot display unguarded content.
  If either app falls back to another uncontrolled view, the test fails.
- Confirm an external search in Safari can open one approved thread and the
  guard still rejects unrelated navigation.
- Confirm ordinary app links, account sign-in, and any required verification
  pages remain usable. Do not submit trades or account changes.
- If an app cannot meet these conditions, consider restricting only that app
  and using its website in ordinary Safari. Verify essential features first.
