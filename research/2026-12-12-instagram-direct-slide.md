# Instagram Direct slide selection and photo audio

On the paired iPhone, Instagram's Direct attachment used a
`SlideMessageStandardXMA.target_url` containing
`carousel_share_child_media_id=<media ID>_<owner ID>`. The post URL had no
query by the time the viewer appeared. The media ID matched the fourth
`carousel_media[].pk` on the selected eight-photo post. Keep these IDs as
strings. The visible slide was at 1206 CSS pixels on a 402-pixel rail.
Only a subset of the list items were mounted.

Prefer the clicked item's own target. If Instagram drops the query, use a
unique matching Direct attachment in the loaded Relay store during a Direct
activation. Conflicting targets must not decide a slide. Keep the carousel's
existing post and media checks. Apply the initial position once and yield to
manual input. The desktop regression is `node scripts/test-instagram-carousel-webkit.mjs`.

The live Direct reopen landed on slide four after the update. The selected
rail offset was three times its width.

## Photo playback and GIF comments

The line under the username linked to a location. The page's Relay post record
and DOM had no soundtrack. A same-origin media detail lookup for the exact
selected post returned licensed music, a start offset, an overlap duration and
a playable Instagram CDN source. The paired phone played the selected portion
and the user confirmed hearing it. Respect the media identity, mute decision,
post visibility and app suspension. Avoid storing signed URLs on disk.
Run `node scripts/test-instagram-comments-webkit.mjs` for the playback cases.

On that same post, the detail response enabled the GIF composer. The actual
web composer exposed a text area and no GIF action. Reading GIF attachments
and publishing one are separate capabilities. Meta's documented Instagram
API covers professional accounts managing comments on their own media.
There is no documented personal-account GIF publishing operation there.
No comment was posted during testing.

## Paired diagnostics

Use `VIGIL_WEB_INSPECT=1 npm run agent:update:social` for a paired diagnostic
update. The active diagnostic launch disables the app idle timer while iOS
reports charging or full. Backgrounding, disconnecting power or launching
normally restores standard idle behavior. This does not unlock the phone.
The Instagram WebKit fixtures use transparent offscreen windows so checks can
run without taking desktop focus.
