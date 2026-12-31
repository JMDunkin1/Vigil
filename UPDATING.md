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
and Clear History. Vigil keeps the filter identifiers and UUIDs stable so
[iOS can match the existing payloads](https://support.apple.com/guide/deployment/depd73c1b83c/web).
On an existing Personal installation with both controls allowed, the updater
checks the extensions and reloads the enabled content blocker before the
final policy refresh. If the app or policy changed, or the previous updater
rotated filter IDs, it first installs and verifies the complete policy. It
then rechecks both the live rules and installed profile before reapplying
the same rules in place. An unchanged installation needs only one write.
Vigil never removes the locked profile or toggles history retention.

The policy fingerprint covers the original rules before installation metadata
is added. Each replacement must have a new installation time, the expected
profile UUID, a unique name with the fingerprint, the removal lock and the
expected counts of every payload type. These checks confirm installation.
They cannot see Safari's tab menu or Clear History button.

An already-current app can stay installed during this refresh. If a policy
change requires USB, a foreground update waits up to two minutes for the
same paired phone to connect by cable and continues automatically.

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
Signing renewals use the same policy refresh. For an unchanged policy, the
updater checks the Wi-Fi management service and, if unavailable, tries the
paired CoreDevice tunnel before installing the app. Both use the same
supervisor keybag. Use USB if neither service is reachable.
Renewal notifications distinguish a missing build input, a signing account
problem, a failed build and an unreachable phone. Details are in
`~/Library/Logs/Vigil/phone-renewal.log`.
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

**ChatGPT on iPhone failed the in-app browser test.** The user could browse
Reddit freely with site content blocking off, even after the supervised policy
targeted SafariViewService. An enabled extension, a gray page, or a successful
update does not establish in-app enforcement. The supervised policy now
restricts the native ChatGPT and Kalshi apps directly. The Kalshi restriction
is precautionary. Safari keeps its existing one-post Reddit review flow.

The supervised web filter independently denies known Reddit search, discovery,
and mature-content routes across supported web views. This also limits those
routes in Vigil Social. An app that supplies its own web view may show individual
posts without Vigil's reader. The profile cannot inspect posts, distinguish
the referring app, or catch every change within an already loaded page.

After updating, confirm the native ChatGPT and Kalshi apps are unavailable.
Leave the protections enabled. In Safari,
confirm an ordinary post opens from a supported search result and navigating
to another post stays restricted. A signed policy audit alone cannot verify
which browser an app uses. See the [in-app browser investigation](research/2026-12-30-in-app-browser-coverage.md).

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

## Automatic adult blocklist refresh

`vigil update mac`, `vigil update phone` (Personal), their normal npm aliases,
the Mac app's install action and `npm run agent:update:safari` ask the running
Mac runtime to extend its default blocklist. The Mac terminal command checks
even when the app is already current. Status checks and unattended signing
renewals leave the list alone. Older Mac builds need the release containing
this feature before they can process these requests.

The runtime keeps every previously verified domain, including entries that
disappear upstream. It adds new hosts once and skips new subdomains already
covered by a parent. The list matches whole domains and their subdomains.
Personal rules, exceptions, priority denies and existing browser and phone
preload slots stay in place. A custom source or pending source change stays
under manual control.

The terminal report shows how many domains were added and names any skipped
feeds. A failed download never empties the list. If all feeds fail, Vigil
keeps the previous snapshot and retries on the next update. To check the
feeds alone, run `node scripts/update-adult-blocklist.mjs`. Upstream lists
can include dating, shock or other mixed-content sites. A false positive
will persist even if the publisher later removes it.

Vigil downloads the following sources directly and normalizes them locally.
It never sends your blocklist to their publishers.

| Source | Selection |
| --- | --- |
| [The Block List Project](https://github.com/blocklistproject/Lists) | Archived original adult hosts list |
| [ShadowWhisperer](https://github.com/ShadowWhisperer/BlockLists) | Adult |
| [HaGeZi](https://github.com/hagezi/dns-blocklists#nsfw) | NSFW domains |
| [StevenBlack](https://github.com/StevenBlack/hosts/tree/master/alternates/porn-only) | Adult-only hosts |
| [NetAPI](https://netapi.com/list-of-adult-websites/) | Strict adult domains, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| [OISD](https://oisd.nl/downloads) | Full NSFW domains |
| [BigDargon](https://github.com/bigdargon/hostsVN/tree/master/extensions/adult) | Vietnamese adult hosts |
| [Zach Lagden](https://github.com/zachlagden/Pi-hole-Optimized-Blocklists) | NSFW hosts |

The Personal iPhone edition still uses Apple's supervised BuiltIn filter
and bounded deny rules. The full index is verified during the update and
is only bundled with the Enhanced URL Filter. Enhanced deployments require a
separately matched filter database. A changed index changes the phone release
fingerprint, so a Mac refresh can require a verified phone update before
unattended signing renewal.

## Debugging Vigil Social without a cable

Open **Vigil Social Personal** in Xcode Device Hub with `npm run ios:sim`.
If Device Hub was already open on a different device, select **Vigil Social
Personal** in its sidebar. You can ask an agent to reproduce a bug there
by naming the service, the steps you took and what you expected.

Sign in yourself inside Vigil with capture stopped. These are real accounts.
Opening a conversation can mark it read, and posts and messages go to real
people. Each service decides when to require another login. The simulator
has its own app data. It does not import your phone's cookies or settings.

| Task | Command |
| --- | --- |
| Resume a service | `npm run ios:sim -- instagram` (or another service name) |
| Go straight to Instagram's sign-in form if the signed-out feed stalls | `npm run ios:sim -- instagram-login` |
| Return to the app picker | `npm run ios:sim -- home` |
| Rebuild the current checkout in place and recheck Safari | `npm run ios:sim -- update` |
| Check both Safari extensions and reload the filter | `npm run ios:sim -- health` |
| Save a PNG of the current display | `npm run ios:sim -- shot` |
| Preview for 60 seconds | `npm run ios:sim -- watch 60` |
| Record a 20-second H.264 clip | `npm run ios:sim -- record 20` |
| Check paired phone connectivity without taking a picture | `npm run ios:sim -- status --phone` |

Preview and recording default to 30 seconds and accept 1–300 seconds.
Preview replaces one JPEG up to twice a second. Read the printed path while
the command runs. The preview directory is removed on completion or Ctrl+C.
Use a recording for brief flashes and gesture timing. Captures include the
whole selected device display, including notifications. PNGs and MP4s stay
in the printed private directory under `~/Library/Caches/Vigil/social-simulator`
until deleted or purged. The commands do not upload anything. Sharing a
recording with a model for review can upload it.

For a phone-only issue, append `--phone` to `shot` or `record 20` to capture
the paired iPhone over Wi-Fi or USB with its screen on. Only one paired
physical iPhone may be present. Capture never changes the phone installation.
Use the verified phone updater for actual deployment and policy checks.

### Setting up on a new Mac

Use Xcode 27.3 with the iOS 27.3 Simulator runtime installed. Run
`npm run ios:sim -- setup` once. This creates an iPhone 17 simulator if
missing and builds the combined app. On a fresh simulator the health check
can report disabled extensions. In the simulated Settings → Apps → Safari →
Extensions, enable Vigil and Vigil Focused Web Controls, then run the health
check again. Website permissions are separate from extension health.

On the tested iOS 27.0 and 27.3 simulator runtimes, SafariServices could
not locate Apple's content-blocker loader. The installer stages a local
simulator-only copy of the app with the matching runtime's loader, signs
that copy for Simulator, verifies the installed helper against the original,
and checks the app's signature. Vigil still asks Safari to verify and reload
the filter. The helper stays out of the repository and phone builds.

## Browser ads, redirects and pop-ups

Vigil Companion for Chrome and Vigil Focused Web Controls for Safari use their
existing permissions. The browser blocks dedicated pop-up ad hosts and
host-specific document rules even on HTTP redirect hops. General advertising
and tracking rules apply to subresources. A document-start script also rejects
unsolicited windows, invisible overlays, swapped links and redirects that
match ad filters or hijack a recent click. A same-tab redirect or form POST
can cross origins without a recent click. This lets sign-in, payment and
meeting pages hand off to another service after a delay. Named sign-in
frames can also receive forms. All destinations remain subject to the
browser’s network rules and Vigil’s independent restrictions.

When the page script stops a top-level redirect or pop-up it shows a brief
notice with the reason. It never displays the URL, records form fields or
replays the request. Network-level blocks happen separately and may show
the browser’s own error. A new ad redirect without a matching rule or sign
of a hijacked click may get through.

Full refreshes use the [pinned uBlock Origin Lite compiler](third_party/ubol/README.md)
and the [core and Badware risks lists](https://github.com/uBlockOrigin/uAssets/tree/master/filters)
alongside EasyList, EasyPrivacy and HaGeZi. Popup filters are evaluated
separately for new windows and suspicious scripted redirects. Site-specific
cosmetics and exceptions are applied locally. See the [implementation notes](research/2026-12-26-ad-filtering.md)
for coverage and limitations.

The background worker checks EasyList, EasyPrivacy and HaGeZi for new domains
on startup or navigation when
eight hours have elapsed. Requests use fixed list URLs without credentials or
referrers. A rejected update leaves the installed rules intact and retries
after two hours of elapsed time on the next wake. Only block actions in the
reserved dynamic ID range 50000–54499 may be replaced. Chrome extension options
and the Safari toolbar panel show the last successful check or retry status.

Run `npm run ads:refresh` to replace the full offline snapshot, then
`npm run build` to generate Chrome's grouped rules and the Safari updater.
`npm run agent:update:safari` and `npm run package:extension` already refresh
the snapshot with offline fallback. Full snapshots also refresh URL paths,
cosmetic selectors, expired bundled domains and list exceptions. A list change
beyond the size or turnover limits requires review before shipping a new
snapshot. Site-specific popup, timer, navigation and refresh filters use
local implementations. No remote code, style declarations, allow actions
or redirect actions are installed. Run `node scripts/test-ad-filters-webkit.mjs`
on macOS to check the actual WebKit rules and scripts against a local server.

The rule data is adapted from [EasyList](https://easylist.to/easylist/easylist.txt)
and [EasyPrivacy](https://easylist.to/easylist/easyprivacy.txt) by The EasyList
authors under their [GPLv3 option](https://easylist.to/pages/licence.html),
and [HaGeZi Pop-Up Ads](https://github.com/hagezi/dns-blocklists#popupads)
under [GPLv3](https://github.com/hagezi/dns-blocklists/blob/main/LICENSE).
The uAssets filter data is from [uBlock Origin](https://github.com/uBlockOrigin/uAssets)
under [GPLv3](https://github.com/uBlockOrigin/uAssets/blob/master/LICENSE).
The adapter in `scripts/compile-ad-filters.mjs` selects supported rules,
narrows them for site exceptions and merges overlapping domains. These
licenses apply to the respective filter data.
