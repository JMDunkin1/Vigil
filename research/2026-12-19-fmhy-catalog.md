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

## Anime catalog review, December 23

The [Anime Streaming section](https://fmhy.net/video#anime-streaming) yielded
100 non-auxiliary hosts, including indexes, status sites and mirrors. The
review used public HTML from listed destinations and linked search, genre
and filter pages. No accounts, video playback or third-party page scripts
were needed. Access challenges and empty client-rendered pages limited what
could be inspected. The 36 current streaming hosts without usable listings
and one retired mirror are listed in `opaqueAnimeHosts`. Keep these decisions
under code review. Weekly directory changes cannot add a whole-site ban.

| Observed markup | Enforcement |
| --- | --- |
| AnimeSuge checkboxes with separate labels and numeric genre values | Hide and disable the individual choice. Match 214, 215, 2319 and 2366 only on that provider. |
| 2DHive genre cards with an ID and a text label | Match 10 and 12 only in genre navigation on that provider. |
| 9Anime and Lucifer Donghua checkbox arrays, AnimeTVSlash genre links | Check repeated and indexed parameters, paths and visible labels. |
| AniChan buttons, AniDex chips, Anify native options, Yenime buttons | Check the local control and accessible labels, including labels split across spans. |
| AnimeSuge, AniYan, Anify and AniHosts listings | Match complete titles, image labels and slugs. Remove the enclosing card with its play control. |

The title index is derived from the [Anime Offline Database](https://github.com/ipkpjersi/anime-offline-database)
by manami-project and ipkpjersi. The derived database in `src/animeIndex.json`
is available under the [Open Database License 1.0 and Database Contents License 1.0](https://github.com/ipkpjersi/anime-offline-database/blob/master/LICENSE).
The release dated December 20 supplied 41,902 records. The transformation
in `src/animeCatalog.ts` collects normalized title and alias keys and
namespaced AniList and MyAnimeList identifiers from records tagged with
erotica, hentai, ecchi, smut or a harem category. It skips aliases that
collide with an ordinary canonical title and retains restricted canonical
titles. Tags can be incomplete or inaccurate. The title lookup is scoped
to anime catalogs and anime routes. A fan service label can block a card,
but a fan service tag alone in the aggregated database does not decide the
classification of a whole series.

## Maintenance

Run `npm run fmhy:refresh` to update the checked-in snapshots. The signed
Mac Safari command `npm run agent:update:safari` does this before building.
Regular builds and tests work offline. Safari and Chrome check the public
directory and the database independently on the weekly deadline when
active. They omit credentials and referrers and never fetch a catalog's
destinations or send a viewed title. The database reader stops at the
release header for an unchanged version. A changed release streams roughly
62 MB, bounded at 100 MB, and only additional lookup keys go to local
storage. Failed checks retain the previous data and retry after six hours.
The film list and provider-specific numeric controls remain manually reviewed.

Run `npm run build`, `node dist/runtime/tests/fmhy-catalog.test.mjs` and
`node scripts/test-fmhy-webkit.mjs` to check directory validation, refresh
behavior, search decisions and WebKit enforcement on synthetic cards.
These rules inspect text and metadata. They cannot identify every unlabeled
image, video, embed or title represented solely by an unknown local ID.
