# FMHY video catalog filtering

The Safari favorite points to [Movies / TV / Anime](https://fmhy.net/video).
The December 19 snapshot contains 1,125 distinct hostnames, including mirrors
and the directory itself. The parser reads the video page from Streaming Sites
through the end of the main section. It skips common support destinations
such as source repositories, app stores, invite links and shared hosting
roots. Subdomains match on label boundaries. Other sections of the wiki
do not automatically turn unrelated websites into movie catalogs.

## Reviewed films

Public catalog metadata on ArrowTV, Cinezo, Cno, 1Waves, Plex and JustWatch
showed how these titles appear. ArrowTV and Cinezo use numeric movie paths.
Cno and 1Waves also put a title slug in the path. The following links document
the classification basis for the name rules. No playback was needed.

| Film and BBFC classification | IMDb ID | TMDB movie ID |
| --- | --- | --- |
| [9 Songs](https://www.bbfc.co.uk/case-studies/9-songs-2004) | tt0411705 | 27 |
| [Shortbus](https://www.bbfc.co.uk/release/shortbus-q29sbgvjdglvbjpwwc0znzq3otm) | tt0367027 | 1378 |
| [In the Realm of the Senses](https://www.bbfc.co.uk/case-studies/lempire-des-sens-in-the-realm-of-the-senses) | tt0074102 | 5879 |
| [Nymphomaniac Vol. I](https://www.bbfc.co.uk/release/nymphomaniac-vol-i-q29sbgvjdglvbjpwwc0znzcxody) | tt1937390 | 258216 |
| [Nymphomaniac Vol. II](https://www.bbfc.co.uk/release/nymphomaniac-vol-ii-q29sbgvjdglvbjpwwc0zodk4mdc) | tt2382009 | 249397 |

The guard applies the media-discovery vocabulary to searches, category
links, catalog labels and detail metadata. The reviewed names are bounded
by word breaks. Bare numeric keys are limited to recognized movie routes on
verified catalogs and explicitly labeled TMDB fields. The tests cover
ordinary searches, TV IDs, unrelated domains and neighboring cards.

## Maintenance

Run `npm run fmhy:refresh` to update the checked-in snapshot. The signed
Mac Safari command `npm run agent:update:safari` does this before building.
Regular builds and tests can run offline. The shared Safari extension also
checks on installation or update and when the weekly deadline passes while
Safari is active. It fetches only the public directory with credentials and
referrer omitted. It stores additions locally and rechecks matching pages.
A partial response or large unexplained change preserves the previous list
and schedules another attempt after six hours. A successful rebuild replaces
the bundled list. The film list is manually reviewed separately.

Run `npm run build`, `node dist/runtime/tests/fmhy-catalog.test.mjs` and
`node scripts/test-fmhy-webkit.mjs` to check directory validation, refresh
behavior, search decisions and WebKit enforcement on synthetic cards.
These rules inspect text and metadata. They cannot identify every unlabeled
image, video, embed or title represented solely by an unknown local ID.
