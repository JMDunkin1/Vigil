# Updating Vigil

Run this from any terminal folder:

```sh
vigil update phone
```

`vigil update` does the same thing. Connect your paired iPhone by USB or make it
reachable on the local network. A changed non-removable policy requires USB.
You do not need to ask an agent or open a chat.

The command shows progress and elapsed time, keeps the complete output in
`~/Library/Logs/Vigil/updates`, and exits unsuccessfully if verification fails.
Every phone update reapplies the signed supervised settings for Private Browsing
and Clear History, then checks the installed profile against the current policy.
An already-current app can stay installed during this refresh.

Changed updates reuse Xcode's incremental build cache in
`~/Library/Caches/Vigil/phone-builds`. The first build with an empty cache takes
longer. Build-tool reuse checks the contents of both source and compiled output;
editing policy code or deleting/changing a compiled module invalidates it.
Signing renewal checks the app and every extension, and performs a clean
rebuild if Xcode has to replace stale provisioning profiles. Changed updates
validate all four protection levels and verify the exact live supervised policy.
The Mac checks for signing renewal every 15 minutes starting three days before
expiry. If your checkout has changed, renewal can use the sources saved by the
last verified update while the exact supervised policy is still installed.
Signing renewals use the same policy refresh. For an unchanged policy, a
wireless refresh requires the paired iPhone’s Wi-Fi device-management service.
USB also works when that service is unavailable.
Keep the paired phone reachable and follow any Apple verification prompts.
After migration, a routine update launches the combined Vigil app once and
checks that it stays running. The updater verifies the exact live policy and
records the build and timestamps of the last full service check on this iPhone.
App, policy, signing and iOS changes do not trigger a tour of the eight services.
The updater opens each service only during migration, when the phone lacks a
complete service verification record, or when you request `--verify-services`.
Updates keep Safari's extension identifiers, signing identity, and permission
scope stable. After updating, Vigil asks Safari whether its extensions are
enabled and reloads the enabled Shorts filter. In iPhone Settings → Apps →
Safari → Extensions → Vigil Focused Web Controls, set **Other Websites** to
**Allow** to avoid approving sites individually. Turn on **Allow in Private
Browsing** to use it in private tabs. Safari stores these grants. The Vigil
toolbar popup shows website and Private Browsing access.
If source edits land while an update is building or verifying, it retries the
verified transaction with the incremental cache, up to three attempts. Changes
detected before installation stop that attempt before it touches the phone.

### In-app browser coverage

Keep **Vigil YouTube Shorts Filter** enabled alongside **Vigil Focused Web
Controls**. The first extension also hides Reddit by default in browsers that
load Safari content blockers, including Safari View Controller. The second
reveals the selected post in Safari after checking the external search click.
The display rule alone does not prevent data downloads or audio playback.

The supervised web filter independently denies known Reddit search, discovery,
and mature-content routes across supported web views. This also limits those
routes in Vigil Social. An app that supplies its own web view may show individual
posts without Vigil's reader. The profile cannot inspect posts, distinguish
the referring app, or catch every change within an already loaded page.

After updating, check a benign Reddit link from a Kalshi market without
placing a trade. The in-app view should hide the discussion. If a post appears,
record the app, iOS version and page type as an uncovered browser. In Safari,
confirm an ordinary post opens from a supported search result and navigating
to another post stays restricted. A signed policy audit alone cannot verify
which browser an app uses.

If Apple needs app verification, the command waits up to three minutes while you
open **Settings → General → VPN & Device Management → your developer → Verify
App**. If verification fails on Wi-Fi, try cellular. The command continues
automatically once iOS accepts the app. This does not bypass Apple's checks.

Other commands:

```sh
vigil status phone             # Read-only phone status
vigil update mac               # Vigil's protected Mac updater
vigil status mac               # Read-only Mac updater status
vigil update phone --verbose   # Full build output
vigil update phone --force           # Fresh release and reinstall
vigil update phone --verify-services # Open and verify all eight services
```

Install the terminal command once on another Mac, from the repository:

```sh
npm run install:cli
```

The installer writes `~/.local/bin/vigil`. That directory must be on your PATH.
The existing `npm run agent:update:social` and service-specific update aliases
use the same streamlined app-and-policy transaction.

Measured on this Mac on November 1, 2026: a changed-app update, installation and
full verification completed in 44.6 seconds; an already-current check completed
in 6.9 seconds. Warm build/signing alone took 3.9 seconds when no Swift changes
needed recompilation. Cold caches, source edits, network access and Apple's
verification can add time. All measurements used the normal protected update.
