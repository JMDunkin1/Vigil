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

The line under the username linked to an Instagram location. This web post
had no audio player, music record or song control. The comment form contained
an avatar and text editor with no GIF picker button. Music attached to Direct
notes and GIF metadata for existing comments do not establish support for
playing a photo soundtrack or composing a new GIF comment.

## Paired diagnostics

Use `VIGIL_WEB_INSPECT=1 npm run agent:update:social` for a paired diagnostic
update. The active diagnostic launch disables the app idle timer while iOS
reports charging or full. Backgrounding, disconnecting power or launching
normally restores standard idle behavior. This does not unlock the phone.
The Instagram WebKit fixtures use transparent offscreen windows so checks can
run without taking desktop focus.
