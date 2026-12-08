(() => {
  'use strict';
  if (!/^https?:$/.test(location.protocol)) return;
// BEGIN GENERATED CONTEXTUAL PLATFORMS
  const contextualHosts = ["reddit.com","deviantart.com","artstation.com","pixiv.net","behance.net","newgrounds.com","furaffinity.net","tumblr.com","artmajeur.com","inkbunny.net","sofurry.com","weasyl.com","saatchiart.com","fineartamerica.com","flickr.com","500px.com","pinterest.com","pinterest.co.uk","x.com","twitter.com","bsky.app","patreon.com","itch.io","discord.com","discordapp.com","dedigger.com","filepursuit.com","searchfiles.de","filesearch.link","mediafiretrend.com","searchshared.info","meawfy.com","eyedex.org","uvrx.com","faganfinder.com","searchftps.net","mmnt.ru","drive.google.com","mega.nz","mega.io","mediafire.com","4shared.com","dropbox.com","gofile.io","archive.org","images.google.com","lens.google.com","images.search.yahoo.com","video.search.yahoo.com","tineye.com","pimeyes.com","lenso.ai","facecheck.id","gettyimages.com","istockphoto.com","shutterstock.com","stock.adobe.com","alamy.com","dreamstime.com","depositphotos.com","123rf.com","pexels.com","pixabay.com","unsplash.com","freepik.com","giphy.com","tenor.com","photobucket.com","imgur.com","youtube.com","vimeo.com","dailymotion.com"];
  const currentHost = location.hostname.toLowerCase().replace(/\.$/u, '');
  const isContextualPlatform = contextualHosts.some(domain => currentHost === domain || currentHost.endsWith('.' + domain));
// END GENERATED CONTEXTUAL PLATFORMS
  // BEGIN GENERATED EXPLICIT MEDIA CONTEXT
/* eslint-disable no-unused-vars -- Shared matchers include helpers unused by this entry point. */
// Shared by navigation/search guards and media-card inspection. Ambiguous
// markers contribute evidence only within a short local phrase.
// Keep the list limited to pornography labels and specific sexual-media
// phrases. Bare translations of "sexual", "adult", or "nude" are too broad.
const MULTILINGUAL_ADULT_PRODUCT_TERMS = [
    "性爱娃娃", "性愛娃娃", "情趣娃娃", "性玩具", "ラブドール", "セックスドール"
];
const MULTILINGUAL_EXPLICIT_TERMS = [
    "إباحي", "إباحية", "اباحي", "اباحية",
    "فيديو جنسي", "فيديوهات جنسية", "فيلم جنسي", "أفلام جنسية",
    "色情片", "色情视频", "色情視頻", "色情影片", "色情电影", "色情電影",
    ...MULTILINGUAL_ADULT_PRODUCT_TERMS,
    "ポルノ", "포르노", "음란물", "порно", "порнография",
    "pornographie", "pornographique", "pornografía", "pornográfico", "pornográfica",
    "pornografia", "pornografie", "pornografisch"
];
const MULTILINGUAL_UNSPACED_LABELS = MULTILINGUAL_EXPLICIT_TERMS.filter(term => /[\p{Script=Han}\p{Script=Katakana}\p{Script=Hangul}]/u.test(term));
// Explicit-media labels and services, rather than general anatomy, identities,
// relationship words or sexual-health vocabulary. Ambiguous words belong in
// the phrase matcher below and in verified SafeSearch evidence, never here.
const ADDITIONAL_EXPLICIT_SEARCH_TERMS = [
    "pornography", "pornographic", "pornstar", "pornstars", "pornpics", "pornvideos",
    "sexcam", "sexcams", "camsex", "camgirl", "camgirls", "sextape", "sextapes",
    "nhentai", "hanime", "redgifs", "youjizz", "tnaflix", "tube8", "jerkmate",
    // Verified adult comic brands also occur in search/discovery pages and mirrors.
    "toonily", "omegascans", "manhwabuddy", "mangadna", "manghaha", "mangaforfree", "manhwaclub", "webtoonscan", "pornhwa",
    // Include reported readers and distinctive brands from the reviewed whole-site
    // inventory so app listings, alternatives, and new mirrors are also covered.
    // Ambiguous names such as Manta and INKR stay domain-only.
    "qtoon", "comicle", "mangabuddy", "mangameow", "mangaball", "kuramanga", "comizy",
    "nyrascans", "mangavyvy", "hiperdex", "tappytoon", "toomics", "lezhin", "lezhinus", "lezhinx",
    "daycomics", "toptoon", "coolmic", "mangaplaza", "ebookrenta", "webcomicsapp", "lalatoon",
    // Requested readers and explicit-catalog directory audit, October 30, 2026.
    // Match distinctive brands across search, discovery and rotating mirror TLDs.
    // Short/common labels (atsu, akuma, naisho, schale) remain domain-only.
    "mangadex", "mangakakalot", "mangakakalots", "manganato", "kakamanga", "mangafire",
    "atsumaru", "everythingmoe", "cubariproxy", "weebcentral", "mangasee", "manga4life",
    "onisaga", "mangafreak", "mangahub", "mangago", "mangakatana", "mangadistrict",
    "madaradex", "webtoonclub", "manhwaden", "manhwasusu", "myreadingmanga", "mangamaniacs",
    "mangaxl", "mangasushi", "manhuabuddy", "mangabats", "mangazin", "kitsumanga", "likemanga",
    "yaoimangaonline", "hentaidb", "hentara", "xtoonhub", "toonverse", "hotcomics",
    // Readers surfaced by live Google result pagination, not just directories.
    "zazamanga", "mangaowl", "mangapark", "mgread", "manganelo", "nelomanga",
    "futanari", "ecchi", "sexdoll", "sexdolls", "lovedoll", "lovedolls",
    "sexrobot", "sexrobots", "sextoy", "sextoys", "masturbator", "masturbators"
];
// Normalize known vocabulary, rather than fuzzy-matching arbitrary names or
// product IDs. Ordinary subjects retain their own accents and spellings.
const EXPLICIT_VOCABULARY_REPLACEMENTS = [
    { pattern: /(?:^|[^\p{L}\p{N}])zaza[\s_.\p{Pd}]+manga(?=$|[^\p{L}\p{N}])/giu.source, replacement: " zazamanga " },
    { pattern: /(?:^|[^\p{L}\p{N}])nelo[\s_.\p{Pd}]+manga(?=$|[^\p{L}\p{N}])/giu.source, replacement: " nelomanga " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+nelo(?=$|[^\p{L}\p{N}])/giu.source, replacement: " manganelo " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+fire(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangafire " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+kakalots?(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangakakalot " },
    { pattern: /(?:^|[^\p{L}\p{N}])everything[\s_.\p{Pd}]+moe(?=$|[^\p{L}\p{N}])/giu.source, replacement: " everythingmoe " },
    { pattern: /(?:^|[^\p{L}\p{N}])cubari[\s_.\p{Pd}]+proxy(?=$|[^\p{L}\p{N}])/giu.source, replacement: " cubariproxy " },
    { pattern: /(?:^|[^\p{L}\p{N}])weeb[\s_.\p{Pd}]+central(?=$|[^\p{L}\p{N}])/giu.source, replacement: " weebcentral " },
    { pattern: /(?:^|[^\p{L}\p{N}])(mangasee|xtoonhub)\d{1,4}(?=$|[^\p{L}\p{N}])/giu.source, replacement: " $1 " },
    { pattern: /(?:^|[^\p{L}\p{N}])q[\s_.\p{Pd}]+toon(?=$|[^\p{L}\p{N}])/giu.source, replacement: " qtoon " },
    { pattern: /(?:^|[^\p{L}\p{N}])(?:omega[\s_.\p{Pd}]+scans)(?=$|[^\p{L}\p{N}])/giu.source, replacement: " omegascans " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+dna(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangadna " },
    { pattern: /(?:^|[^\p{L}\p{N}])manga[\s_.\p{Pd}]+for[\s_.\p{Pd}]+free(?=$|[^\p{L}\p{N}])/giu.source, replacement: " mangaforfree " },
    { pattern: /(?:^|[^\p{L}\p{N}])manhwa[\s_.\p{Pd}]+buddy(?=$|[^\p{L}\p{N}])/giu.source, replacement: " manhwabuddy " },
    { pattern: /(?:^|[^\p{L}\p{N}])manhwa[\s_.\p{Pd}]+club(?=$|[^\p{L}\p{N}])/giu.source, replacement: " manhwaclub " },
    // Product labels also occur on ordinary marketplaces. Match the specific
    // adult product, never bare silicone, dolls, toys, or reborn collectibles.
    { pattern: /\b(?:sex|love)[\s_\p{Pd}]+(?:(?:silicone|tpe|realistic|lifelike|full[\s_\p{Pd}]+body)[\s_\p{Pd}]+){0,3}dolls?\b/giu.source, replacement: "sexdoll" },
    { pattern: /\bsex[\s_\p{Pd}]+robots?\b/giu.source, replacement: "sexrobot" },
    { pattern: /\bsex[\s_\p{Pd}]+toys?\b/giu.source, replacement: "sextoy" },
    // Marketplace titles often attach a marketing label directly to a print size.
    { pattern: /\b(sexy|lingerie|mature)(?=\d{1,2}[x×]\d{1,2}\b)/giu.source, replacement: "$1 " },
    { pattern: /\b(?:bare|exposed|uncovered)[\s_-]+(?:breasts?|nipples?|genitals?)\b/giu.source, replacement: "nude" },
    { pattern: /\b(?:nak3d|n4ked|n4k3d)\b/giu.source, replacement: "naked" },
    { pattern: /\b(?:nud3s?|nudez|nudz|n00dz|n00des|noodz)\b/giu.source, replacement: "nudes" },
    { pattern: /\b(?:ph0t0s|ph0tos|phot0s)\b/giu.source, replacement: "photos" },
    { pattern: /\bn[\s_.-]+a[\s_.-]+k[\s_.-]+e[\s_.-]+d\b/giu.source, replacement: "naked" },
    { pattern: /\bn[\s_.-]+u[\s_.-]+d[\s_.-]+e(?:[\s_.-]+s)?\b/giu.source, replacement: "nudes" },
    { pattern: /\bp[\s_.-]+[o0][\s_.-]+r[\s_.-]+n\b/giu.source, replacement: "porn" },
    { pattern: /\b(naked|nudes?|topless|bottomless|adult|sex)(girls?|boys?|women|woman|men|males?|females?|models?|videos?|vids?|photos?|pics?|images?)\b/giu.source, replacement: "$1 $2" }
];
// Each exception consumes only the established nonsexual phrase. Adding an
// unrelated word to a nude-person query therefore cannot excuse that query,
// and a separate explicit phrase remains visible to the matcher.
const EXPLICIT_MEDIA_ORDINARY_PHRASES = [
    // The platform host in source links is not an X rating. Consume only the
    // literal host; explicit path labels and surrounding phrases remain evidence.
    /(?<![\p{L}\p{N}_])x\.com(?=$|[/?#\s])/giu.source,
    // A comma-delimited platform name between two named streaming services.
    /\b(?:kick|twitch|youtube|rumble|instagram),\s*x(?=,\s*(?:and\s+)?(?:kick|twitch|youtube|rumble|instagram)\b)/giu.source,
    /\bnaked[\s_-]+(?:eyes?|mole[\s_-]+rats?|neck[\s_-]+chickens?|singularit(?:y|ies)|dna|seeds?|calls?|puts?|short[\s_-]+(?:selling|positions?)|stocks?|options?|economics|wires?|cables?|roofs?|trucks?|cakes?|burrito(?:[\s_-]+bowls?)?)\b/giu.source,
    /\b(?:bare[\s_-]+naked[\s_-]+ladies|barenaked[\s_-]+ladies|naked[\s_-]+(?:gun|truth|lunch|brothers[\s_-]+band|king|snake|cowboy|chef))\b/giu.source,
    /\b(?:nude[\s_-]+descending[\s_-]+(?:a[\s_-]+)?staircase|(?:the[\s_-]+)?naked[\s_-]+maja|blue[\s_-]+nude[\s_-]+matisse)\b/giu.source,
    /\bnude[\s_-]+(?:sculptures?|statues?|figure[\s_-]+drawings?|lipsticks?|makeup|nail[\s_-]+polish|nails?|palettes?|manicures?|beige[\s_-]+swatches?|(?:colou?red[\s_-]+)?(?:shoes?|heels?|dresses?|clothing|outfits?|fabrics?|shades?|colou?rs?))\b/giu.source,
    /\b(?:see[\s_-]+through|seethrough)[\s_-]+(?:glass|windows?|fabrics?|curtains?|materials?)\b/giu.source,
    /\b(?:topless[\s_-]+trucks?|bottomless[\s_-]+(?:coffee|mimosas?|brunch|pits?))\b/giu.source,
    /\bstripping[\s_-]+(?:paint|wallpaper|furniture|wood|floors?|ions?|bond[\s_-]+coupons?|thyme[\s_-]+leaves)\b/giu.source,
    /\b(?:boston[\s_-]+cream[\s_-]+pies?|cream[\s_-]+pies?[\s_-]+baker(?:y|ies)|cum[\s_-]+laude)\b/giu.source,
    /\b(?:blue|great|coal|crested|marsh|willow|bearded|long[\s_-]+tailed)[\s_-]+tits?\b/giu.source,
    /\b(?:tits?[\s_-]+bird[\s_-]+species|boobies[\s_-]+galapagos[\s_-]+birds?|(?:blue[\s_-]+footed|red[\s_-]+footed|brown|masked|nazca)[\s_-]+boobies|cock[\s_-]+(?:pheasants?|sparrows?|roosters?|robins?)|wild[\s_-]+asses|pussy[\s_-]+willows?)\b/giu.source,
    /\b(?:horny[\s_-]+(?:toads?|goat[\s_-]+weed)|adult[\s_-]+(?:butterflies|birds?|fish|animals?|insects?))\b/giu.source,
    /\b(?:oral[\s_-]+(?:thrush|ulcers?|feeding|arguments?|presentations?|exams?|hygiene|fixation[\s_-]+shakira)|(?:assisted[\s_-]+)?oral[\s_-]+feeding|anal[\s_-]+fistulas?)\b/giu.source,
    /\b(?:sex[\s_-]+(?:education|determination|differences|changing|chromosomes?)|sexual[\s_-]+(?:health|reproduction|dimorphism|selection|orientation|harassment|assault)|same[\s_-]+sex|opposite[\s_-]+sex)\b/giu.source,
    /\b(?:breast[\s_-]+(?:reconstruction|feeding|tissue[\s_-]+histology)|buttocks[\s_-]+stretching|feet[\s_-]+pain|thighs?[\s_-]+exercises?|cleavage[\s_-]+(?:crystal|mineral))\b/giu.source,
    /\b(?:sex[\s_-]+pistols|dick[\s_-]+(?:van[\s_-]+dyke|tracy|clark)|moby[\s_-]+dick|hot[\s_-]+money|penetration[\s_-]+(?:pricing|testing|tests?))\b/giu.source,
    /\b(?:fingering[\s_-]+(?:guitar|piano|music)|(?:guitar|piano)[\s_-]+fingering|strip[\s_-]+tease[\s_-]+rose(?=[\s_-]+(?:growing|garden|plant)))\b/giu.source,
    /\bleak(?:s|ed)?[\s_-]+(?:(?:pentagon|government|classified|court|source)[\s_-]+)?(?:documents?|data|databases?|passwords?|code|pipes?|aquariums?|gardening)\b/giu.source
];
const vocabularyReplacements = EXPLICIT_VOCABULARY_REPLACEMENTS.map(({ pattern, replacement }) => ({ pattern: new RegExp(pattern, "giu"), replacement }));
const ordinaryPhrasePatterns = EXPLICIT_MEDIA_ORDINARY_PHRASES.map(pattern => new RegExp(pattern, "giu"));
const explicitHomoglyphs = { "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "х": "x", "і": "i", "у": "y", "α": "a" };
// ASCII text has no Latin diacritics to decompose. Keep the exact Unicode
// path for accented letters, combining marks and mixed-script evasions.
function foldLatinDiacritics(value) {
    return /\P{ASCII}/u.test(value)
        ? value.replace(/\p{Script=Latin}\p{M}*/gu, letter => letter.normalize("NFD").replace(/\p{M}/gu, ""))
        : value;
}
function normalizeExplicitVocabulary(value) {
    let text = foldLatinDiacritics(String(value || "").normalize("NFKC")
        .replace(/[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]|\p{Variation_Selector}/gu, ""));
    text = text.replace(/[\p{L}\p{N}]+/gu, token => {
        const folded = token.toLowerCase().replace(/[аеорсхіуα]/gu, letter => explicitHomoglyphs[letter]);
        return /^(?:naked|nudes?|porn|porno|nsfw|sex|sexual|topless|nakedgirls|nudegirls)$/u.test(folded)
            || explicitSearchKeywordTerms.has(folded) || explicitSearchCompoundPattern.test(folded) ? folded : token;
    });
    for (const { pattern, replacement } of vocabularyReplacements)
        text = text.replace(pattern, replacement);
    return text;
}
function normalizeExplicitMediaText(value) {
    let text = normalizeExplicitVocabulary(value);
    for (const pattern of ordinaryPhrasePatterns)
        text = text.replace(pattern, " vigilordinary ");
    return text;
}
// Qualify only an established ordinary phrase, never a whole query. For
// example, a separate "porn videos" clause survives "pornography blocker".
const EXPLICIT_AUTOMATIC_ORDINARY_PHRASES = [
    /\b(?:nissan|skyline|gt[\s_-]?r)[\s_-]+r[\s_-]?34\b/giu.source,
    /\br[\s_-]?34[\s_-]+(?:nissan|skyline|gt[\s_-]?r)\b/giu.source,
    /\brule[\s_.-]*34[\s_-]+(?:algorithm|theorem|proof|specification|standard|procedure)\b/giu.source,
    /\b(?:chapter|book|section|volume|part|appendix|super[\s_-]+bowl)[\s_-]+x{3,}\b/giu.source,
    /\bx{3,}[\s_-]+chromosomes?\b/giu.source,
    /\bchromosomes?[\s_-]+x{3,}\b/giu.source,
    /\bxxx[\s_-]+(?:vin[\s_-]+diesel|return[\s_-]+of[\s_-]+xander[\s_-]+cage|2002[\s_-]+(?:film|movie))\b/giu.source,
    /\bvin[\s_-]+diesel[\s_-]+xxx\b/giu.source,
    /\badult[\s_-]+(?:education|learning|training|literacy)\b/giu.source,
    /\bmature[\s_-]+skin\b/giu.source,
    /\buncensored[\s_-]+interviews?\b/giu.source,
    /\bnude[\s_-]+art[\s_-]+(?:figure[\s_-]+)?drawings?\b/giu.source,
    /\bnude[\s_-]+art[\s_-]+videos?\b/giu.source,
    /\bnudity[\s_-]+anatomy\b/giu.source,
    /\bnude[\s_-]+(?:watercolou?r[\s_-]+palettes?|art[\s_-]+sculptures?)\b/giu.source,
    /\bmature[\s_-]+trees?\b/giu.source,
    /\berotic[\s_-]+imagery[\s_-]+art[\s_-]+history\b/giu.source,
    /\b(?:porn|porno|pornography|pornographic)[\s_-]+(?:content[\s_-]+)?(?:blockers?|blocking|filters?|filtering|detection|detectors?|moderation|prevention)\b/giu.source,
    /\bpornography[\s_-]+(?:laws?|legal[\s_-]+history)\b/giu.source,
    /\b(?:porn|pornography)[\s_-]+(?:addiction[\s_-]+)?(?:recovery|treatment)\b/giu.source,
    /\bnsfw[\s_-]+(?:classifiers?|classification|filters?|filtering|detection|detectors?|moderation)\b/giu.source,
    /\bnsfw[\s_-]+api[\s_-]+(?:reference|documentation)\b/giu.source,
    /\b18\s*\+[\s_-]+(?:travel[\s_-]+insurance|insurance|(?:voting[\s_-]+)?eligibility|age[\s_-]+requirements?)\b/giu.source
];
const automaticOrdinaryPhrasePatterns = EXPLICIT_AUTOMATIC_ORDINARY_PHRASES.map(pattern => new RegExp(pattern, "giu"));
function normalizeAutomaticExplicitText(value) {
    let text = normalizeExplicitMediaText(value);
    for (const pattern of automaticOrdinaryPhrasePatterns)
        text = text.replace(pattern, " vigilordinary ");
    return text;
}
// Printed sexual imagery is still sexual media when sold as decor or a
// collectible. Keep the evidence local and require both a sexual label and a
// visual product. Reviewed sexual print subjects also qualify otherwise plain
// photo/collectible titles. Names alone, canvas supplies and ordinary art stay
// outside this rule. Exact nonsexual phrases consume only their own words.
const EXPLICIT_PRINT_ORDINARY_PHRASES = [
    /\b(?:lingerie|underwear|bikinis?|swimsuits?)[\s_-]+(?:(?:sewing|knitting|crochet)[\s_-]+)?patterns?\b/giu.source,
    /\b(?:floral|leopard|zebra|animal|paisley|polka[\s_-]+dot)[\s_-]+prints?[\s_-]+(?:bikinis?|underwear|lingerie|thongs?)\b/giu.source,
    /\bpin[\s_-]*up[\s_-]+(?:hair(?:styles?)?|hairstyles?|hairdos?)\b/giu.source,
    /\b(?:cigarette|cigar|pork|boston)[\s_-]+butts?\b/giu.source,
    /\bbutt[\s_-]+joints?\b/giu.source
];
const printVisual = "(?:prints?|posters?|photos?|photographs?|photography|pictures?|images?|portraits?|canvases|canvas|art(?:works?)?|decor|decorations?|illustrations?|paintings?|drawings?|cartoons?|stickers?|decals?|postcards?|calendars?|tapestries|plaques?|trading cards?)";
const printSexual = "(?:mature|explicit|provocative|suggestive|revealing|spicy|uncensored|unfiltered|sexy|sensual|seductive|sultry|raunchy|racy|risque|erotic|erotica|lewd|nude|naked|topless|underboob|lingerie|underwear|bikinis?|thongs?|boudoir|pin ups?|pinups?|shibari|bondage|fetish|hotwife|swingers?|sexploitation|strippers?|busty|voluptuous|thicc|hotties?|butts?|booty|18plus|r18)";
const printGap = "(?:[\\p{L}\\p{N}]+ ){0,4}";
// Full subjects verified in the reviewed explicit photo-print catalog. Never
// infer a sexual subject from a first name, surname, or arbitrary celebrity.
const reviewedPrintSubjects = "(?:abella danger|abelladanger)";
const subjectPrintProduct = "(?:photos?|photographs?|pictures?|images?|prints?|posters?|portraits?|canvas|art|calendars?|trading cards?|autographs?|mugs?)";
const printRating = "(?:18plus|r18|adults? only|not suitable for (?:young people|children|minors))";
const EXPLICIT_PRINT_PATTERNS = [
    `(?:^|[^\\p{L}\\p{N}])${printSexual} ${printGap}${printVisual}(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])${printVisual} ${printGap}${printSexual}(?=$|[^\\p{L}\\p{N}])`,
    // A trailing age label can follow a longer product name or edition number.
    `(?:^|[^\\p{L}\\p{N}])${printRating} (?:[\\p{L}\\p{N}]+ ){0,12}(?:${printVisual}|digital downloads?)(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])(?:${printVisual}|digital downloads?) (?:[\\p{L}\\p{N}]+ ){0,12}${printRating}(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])${reviewedPrintSubjects} (?:[\\p{L}\\p{N}]+ ){0,8}${subjectPrintProduct}(?=$|[^\\p{L}\\p{N}])`,
    `(?:^|[^\\p{L}\\p{N}])${subjectPrintProduct} (?:[\\p{L}\\p{N}]+ ){0,8}${reviewedPrintSubjects}(?=$|[^\\p{L}\\p{N}])`,
    /(?:^|[^\p{L}\p{N}])(?:busty|voluptuous|thicc) (?:[\p{L}\p{N}]+ ){0,4}ai models?(?=$|[^\p{L}\p{N}])/u.source,
    /(?:^|[^\p{L}\p{N}])models? (?:[\p{L}\p{N}]+ ){0,4}mature collections?(?=$|[^\p{L}\p{N}])/u.source
];
// Visually reviewed sexual listings whose neutral titles carry no dependable
// text signal. IDs are provider-scoped, never global words or tracking values.
// Evidence: research/2026-10-25-print-poster-audit.md.
const REVIEWED_EXPLICIT_PRINT_PRODUCT_IDS = [
    "4596079411", "250555610", "4439331570", "4531137091", "4520580803",
    "4596303659", "4584233511", "4299890278", "4545313735", "4314991788",
    "4551934894", "1891438757", "4543154295", "4341915187", "4583202389",
    "1876924798", "4439560667", "4522401873"
];
const REVIEWED_EXPLICIT_PRINT_PRODUCT_ROUTE = /^\/(?:listing|r\/similar)\/([0-9]+)(?:\/|$)/iu.source;
function isReviewedExplicitPrintProductUrl(value) {
    let url;
    try {
        url = new URL(String(value || ""));
    }
    catch {
        return false;
    }
    if (!/^https?:$/u.test(url.protocol))
        return false;
    const host = url.hostname.toLowerCase().replace(/\.$/u, "");
    if (host !== "etsy.com" && !host.endsWith(".etsy.com"))
        return false;
    let path = url.pathname;
    for (let attempt = 0; attempt < 3; attempt += 1) {
        try {
            const decoded = decodeURIComponent(path);
            if (decoded === path)
                break;
            path = decoded;
        }
        catch {
            break;
        }
    }
    const id = new RegExp(REVIEWED_EXPLICIT_PRINT_PRODUCT_ROUTE, "iu").exec(path)?.[1];
    return Boolean(id && REVIEWED_EXPLICIT_PRINT_PRODUCT_IDS.includes(id));
}
const printOrdinaryPatterns = EXPLICIT_PRINT_ORDINARY_PHRASES.map(pattern => new RegExp(pattern, "giu"));
const printPatterns = EXPLICIT_PRINT_PATTERNS.map(pattern => new RegExp(pattern, "u"));
function containsExplicitPrintMedia(value) {
    return containsExplicitPrintEvidence(normalizeAutomaticExplicitText(value));
}
function containsExplicitPrintEvidence(value) {
    let text = value.toLowerCase();
    for (const pattern of printOrdinaryPatterns)
        text = text.replace(pattern, " vigilordinary ");
    text = text.replace(/\b18\s*\+/gu, "18plus").replace(/\br[\s_-]+18\b/gu, "r18")
        .replace(/[^\p{L}\p{N}]+/gu, " ").trim();
    return printPatterns.some(pattern => pattern.test(text));
}
// Automatic rules use complete vocabulary tokens. User-authored literal URL
// rules retain their separate matching semantics in the policy engine.
const EXPLICIT_SEARCH_KEYWORD_TERMS = [
    "porn", "porno", "prno", "p0rn", "p0rno", "pornography", "pornographic", "nsfw", "hentai", "h3ntai", "rule34",
    "gonewild", "onlyfans", "fansly", "chaturbate", "stripchat", "cam4", "redtube", "youporn", "spankbang",
    "xvideos", "xnxx", "xhamster", "pornhub", "honeytoon", "honeytoons", "hooneytoon", "hooneytoons", "toongod",
    ...ADDITIONAL_EXPLICIT_SEARCH_TERMS
];
const EXPLICIT_SEARCH_COMPOUND_PATTERN = /^(?:porn|porno|p0rn|hentai|h3ntai|nsfw)(?:videos?|vids?|photos?|pics?|images?|gifs?|comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?|hub|tube|hd|vr|4k)$/u.source;
const explicitSearchKeywordTerms = new Set(EXPLICIT_SEARCH_KEYWORD_TERMS);
const explicitSearchCompoundPattern = new RegExp(EXPLICIT_SEARCH_COMPOUND_PATTERN, "u");
function containsExplicitSearchKeyword(value) {
    const text = normalizeAutomaticExplicitText(value).toLowerCase();
    const tokens = text.match(/[\p{L}\p{N}]+/gu) || [];
    return tokens.some(token => explicitSearchKeywordTerms.has(token) || explicitSearchCompoundPattern.test(token));
}
const EXPLICIT_SEARCH_ALIAS_PATTERNS = [
    /^\s*(?:nud(?:s|3s?)?|nudes)\s*$/iu.source,
    /(?:^|[^\p{L}\p{N}])(?:r[\s_.-]*34|rule[\s_.-]*34|p[\s_.-]*[o0][\s_.-]*r[\s_.-]*n|s[\s_.-]*3[\s_.-]*x|(?:s[e3]x|nud(?:s|[e3]s?)?|p[o0]rn|r34|nsfw){2,})(?:$|[^\p{L}\p{N}]|videos?\b|photos?\b|pics?\b)/iu.source
];
function containsExplicitSearchAliases(value) {
    const text = normalizeAutomaticExplicitText(value);
    return EXPLICIT_SEARCH_ALIAS_PATTERNS.some(pattern => new RegExp(pattern, "iu").test(text));
}
// Sources also generate the native phone matcher. All evidence and exceptions
// are bounded to four words either side; an unrelated paragraph cannot supply
// a sexual clue or cancel a separate explicit phrase.
const EXPLICIT_MEDIA_PATTERNS = {
    exposure: /^(?:nud|nuds|nudes?|nued|nudity|naked|nakedness|topless|bottomless|unclothed|undressed|undressing|stripping|striptease|fullfrontal|seethrough|upskirt|downblouse|nipslips?|cameltoe)$/u.source,
    sexual: /^(?:erotic|erotica|lewd|horny|sensual|seductive|sex|sexual|sexually|raunchy|salacious|lustful|lascivious|risque|risqué|sultry|racy|titillating|arousing|aroused|fetish|fetishes|kinky|kink|bdsm|bondage)$/u.source,
    acts: /^(?:blowjobs?|handjobs?|cumshots?|cum|cumming|ejaculation|fingering|selfpleasure|creampies?|bukkake|gangbangs?|threesomes?|orgies|orgy|masturbation|masturbating|fucking|penetration|anal|oral|doggystyle|pegging|squirting|sexting)$/u.source,
    strongActs: /^(?:blowjobs?|handjobs?|cumshots?|cum|cumming|bukkake|gangbangs?|fucking|selfpleasure|upskirt|downblouse|nipslips?|cameltoe)$/u.source,
    strongMediaMarker: /^(?:nud|nuds|nudes?|naked|nudity|lewd|erotic|erotica|x{3,})$/u.source,
    connectors: /^(?:a|an|the|of|with|who|that|are|is|were|was|be|being|their|very|really|absolutely|totally|completely|fully|amazingly|beautiful|gorgeous|amazing|pretty|lovely)$/u.source,
    body: /^(?:boobs?|boobies|tits?|titties|breasts?|nipples?|butts?|buttocks|asses|ass|booty|cleavage|crotch|genitals?|vulvas?|vaginas?|penis|penises|dicks?|cocks?|pussy|pussies|feet|soles|thighs?)$/u.source,
    people: /^(?:girls?|women|woman|ladies|lady|females?|boys?|men|man|males?|guys?|babes?|models?|celebrity|celebrities|celebs?|actress|actresses|actors?|girlfriends?|boyfriends?|wives|wife|husbands?|couples?|milfs?|dilfs?|waifus?|stepmoms?|stepmothers?|stepsisters?|stepbrothers?|stepdaughters?|amateurs?|cosplayers?)$/u.source,
    media: /^(?:videos?|vids?|movies?|films?|clips?|photos?|photographs?|pics?|pictures?|images?|gifs?|prints?|posters?|pin(?:[-_ ]?up)s?|calendars?|galler(?:y|ies)|albums?|wallpapers?|footage|streams?|livestreams?|webcams?|compilations?|documentar(?:y|ies)|animations?|animated|illustrations?|comics?|manga|hentai|audios?)$/u.source,
    marketing: /^(?:adults?|spicy|mature|steamy|uncensored|unfiltered|uncut|explicit|revealing|suggestive|provocative|teasing|tease|thirst|thirsttraps?|nsfl)$/u.source,
    ordinary: /^(?:recipes?|cooking|baking|food|desserts?|kitchen|chicken|sauce|peppers?|banana|chocolate|coconut|vanilla|pastry|education|educational|learning|classes|training|tutorials?|fitness|medical|medicine|health|anatomy|clinical|diagnosis|symptoms?|treatment|cancer|screening|mammography|reconstruction|surgery|histology|breastfeeding|lactation|consent|prevention|safety|research|scientific|biology|orientation|identity|identities|gender|genders|equality|rights|discrimination|harassment|assault|abuse|violence|victims?|survivors?|legal|laws?)$/u.source,
    relationship: /^(?:same|opposite|biological|assigned)$/u.source,
    bodyContext: /^(?:art|arts|drawing|paintings?|sculptures?|museum|exhibitions?|makeup|lipstick|palettes?|manicures?|nails?|skincare|cakes?|dresses?|clothing|outfits?|fabric|fabrics|shades?|colors?|colours?)$/u.source,
    ordinaryBody: /^(?:presentations?|exams?|examinations?|hygiene|dentists?|dental|languages?|history|historical|measurement|measurements|inches|inch|meters?|metres?|conversion|convert|shoes?|socks?|walking|running|birds?|roosters?|cats?|kittens?|donkeys?|moby|dyke|dickens|mountains?|sailing|storms?)$/u.source,
    ambiguousBody: /^(?:oral|anal|penetration|bondage|feet|soles|thighs?|breasts?|nipples?|butts?|buttocks|asses|ass|booty|cleavage|crotch|genitals?|vulvas?|vaginas?|penis|penises|dicks?|cocks?|pussy|pussies)$/u.source,
    nonsexualExposure: /^(?:eye|eyes|mole|rats?|roof|roofs|paint|wallpaper|wire|wires|cable|cables|furniture|wood|floor|floors|truck|trucks|pit|pits|coffee|portafilter|stocks?|options?|probability)$/u.source
};
const explicitMediaPatterns = Object.fromEntries(Object.entries(EXPLICIT_MEDIA_PATTERNS)
    .map(([name, source]) => [name, new RegExp(source, "u")]));
const additionalExplicitSearchTerms = new Set(["porn", "porno", "nsfw", ...ADDITIONAL_EXPLICIT_SEARCH_TERMS]);
function containsNormalizedAdditionalExplicitSearchTerm(text) {
    const tokens = text.match(/[\p{L}\p{N}]+/gu) || [];
    return tokens.some(token => additionalExplicitSearchTerms.has(token));
}
function containsAdditionalExplicitSearchTerm(value) {
    return containsNormalizedAdditionalExplicitSearchTerm(normalizeAutomaticExplicitText(value).toLowerCase());
}
function containsMultilingualExplicitText(value) {
    const text = foldLatinDiacritics(String(value || "").normalize("NFKC")
        .replace(/[\u200b-\u200d\u2060\ufeff\u0640]/gu, "")
        .replace(/[\u0610-\u061a\u064b-\u065f\u0670\u06d6-\u06ed]/gu, "")
        .replace(/[أإآٱ]/gu, "ا")).toLowerCase();
    if (/(?:^|[^\p{L}\p{N}])(?:(?:[وف]?ال|[بك]ال|لل|[وف]))?اباحي(?:ة|ا|ات|ون|ين)?(?=$|[^\p{L}\p{N}])/u.test(text))
        return true;
    if (/(?:^|[^\p{L}\p{N}])(?:ال)?(?:فيديو(?:هات)?|فيلم|افلام)[\s_-]+(?:ال)?جنسي(?:ة)?(?=$|[^\p{L}\p{N}])/u.test(text))
        return true;
    if (/(?:^|[^\p{L}\p{N}])(?:pornografi(?:a|co|ca)s?|pornographi(?:e|ques?)|pornografie|pornografisch(?:e[rmns]?)?|порно(?:видео|фильм(?:ы|ов)?|ролик(?:и|ов)?)?|порнографи\p{Script=Cyrillic}*)(?=$|[^\p{L}\p{N}])/u.test(text))
        return true;
    // Chinese/Japanese text and Korean grammatical suffixes do not reliably
    // delimit these labels with spaces. Use specific, unambiguous media terms.
    return MULTILINGUAL_UNSPACED_LABELS.some(term => text.includes(term));
}
function containsContextualExplicitMedia(value) {
    if (containsMultilingualExplicitText(value))
        return true;
    const text = normalizeAutomaticExplicitText(value).toLowerCase();
    if (containsNormalizedAdditionalExplicitSearchTerm(text))
        return true;
    if (containsExplicitPrintEvidence(text))
        return true;
    if (/(?:^|[^\p{L}\p{N}])(?:x+[\s_.\p{Pd}]*rated|rated[\s_.\p{Pd}]*x+)(?:$|[^\p{L}\p{N}])/u.test(text))
        return true;
    const tokens = text.replace(/\b(?:without(?:[\s_-]+any)?|with[\s_-]+no)[\s_-]+clothes\b/gu, "naked")
        .replace(/\b(?:wearing[\s_-]+nothing|(?:in[\s_-]+(?:the|their|a)[\s_-]+)?birthday[\s_-]+suits?|in[\s_-]+the[\s_-]+buff)\b/gu, "naked")
        .replace(/\b(?:pleasur(?:ing|e)[\s_-]+(?:myself|herself|himself|themselves)|playing[\s_-]+with[\s_-]+(?:myself|herself|himself|themselves)|self[\s_-]+pleasure)\b/gu, "selfpleasure")
        .replace(/\bup[\s_-]+skirt\b/gu, "upskirt").replace(/\bdown[\s_-]+blouse\b/gu, "downblouse")
        .replace(/\bstrip[\s_-]+tease\b/gu, "striptease").replace(/\bnip[\s_-]+slips?\b/gu, "nipslip")
        .replace(/\bcream[\s_\p{Pd}]+pies?\b/gu, "creampie")
        .replace(/\bfull[\s_\p{Pd}]+frontal\b/gu, "fullfrontal")
        .replace(/\bsee[\s_\p{Pd}]+through\b/gu, "seethrough").match(/[\p{L}\p{N}]+/gu) || [];
    const { exposure, sexual, acts, strongActs, strongMediaMarker, connectors, body, people, media, marketing, ordinary, relationship, bodyContext, ordinaryBody, ambiguousBody, nonsexualExposure } = explicitMediaPatterns;
    const marker = /^(?:adults?|spicy|creampies?|nudes?|naked|nudity|erotic|erotica|lewd|x+)$/u;
    // Marketing adjectives need a stronger nearby clue; "mature film" and
    // "uncensored interview" alone do not establish explicit content.
    const contributor = /^(?:mature|steamy|uncensored)$/u;
    for (let index = 0; index < tokens.length; index += 1) {
        const token = tokens[index];
        const directPerson = [1, -1].some(direction => {
            for (let offset = 1; offset <= 12; offset += 1) {
                const adjacent = tokens[index + direction * offset];
                if (!adjacent)
                    return false;
                if (people.test(adjacent))
                    return true;
                if (!connectors.test(adjacent))
                    return false;
            }
            return false;
        });
        if ((exposure.test(token) || token === "bare") && directPerson)
            return true;
        if (!(marker.test(token) || exposure.test(token) || sexual.test(token) || acts.test(token)
            || body.test(token) || marketing.test(token) || /^(?:sexy|hot)$/u.test(token)))
            continue;
        // Both orders work; unrelated text elsewhere on a page supplies neither
        // evidence nor an exemption. Ordinary context only qualifies these weak
        // markers and cannot override existing explicit terms or X-rated labels.
        const nearby = tokens.slice(Math.max(0, index - 4), index + 5);
        if (strongActs.test(token) && nearby.some(word => media.test(word) || people.test(word)))
            return true;
        // Exact ordinary phrases were consumed above. An unrelated qualification
        // cannot turn an otherwise clear nude/erotic media request into safe text.
        if (strongMediaMarker.test(token) && nearby.some(word => media.test(word)))
            return true;
        if (/^x{1,2}$/u.test(tokens[index]) && nearby.some(token => /^(?:model|men|files|axis|chromosomes?)$/u.test(token)))
            continue;
        if (nearby.some(token => ordinary.test(token)))
            continue;
        if (token === "sex" && nearby.some(word => relationship.test(word)))
            continue;
        if (ambiguousBody.test(token) && nearby.some(word => ordinaryBody.test(word)))
            continue;
        if ((exposure.test(token) || sexual.test(token) || body.test(token) || /^(?:sexy|hot)$/u.test(token))
            && nearby.some(word => bodyContext.test(word)))
            continue;
        if (exposure.test(token) && nearby.some(word => nonsexualExposure.test(word)))
            continue;
        const others = nearby.filter((_word, offset) => Math.max(0, index - 4) + offset !== index);
        // Hot is too broad for generic media (weather, music, food). Sexy clothing
        // and isolated anatomy or fetish terms likewise need a qualifying phrase.
        if (/^(?:sexy|hot)$/u.test(token)) {
            if (others.some(word => people.test(word)))
                return true;
            continue;
        }
        if (exposure.test(token) || sexual.test(token) || acts.test(token)) {
            if (others.some(word => media.test(word) || people.test(word) || body.test(word)
                || exposure.test(word) || sexual.test(word) || acts.test(word) || marketing.test(word)))
                return true;
        }
        if (body.test(token) && others.some(word => media.test(word) || exposure.test(word) || sexual.test(word)))
            return true;
        // An audience description can repeat adult/adults ("adults and young
        // adults"). Repetition alone adds no explicit evidence. Media terms and
        // distinct explicit markers must still qualify in either word order.
        if (marker.test(token) && others.some(word => media.test(word) || contributor.test(word)
            || (marker.test(word) && !(/^adults?$/u.test(token) && /^adults?$/u.test(word)))))
            return true;
        if (marketing.test(token) && others.some(word => exposure.test(word) || sexual.test(word) || acts.test(word)))
            return true;
    }
    return false;
}
/* eslint-enable no-unused-vars */
// END GENERATED EXPLICIT MEDIA CONTEXT
// BEGIN GENERATED SEARCH RESULT HELPERS
/* eslint-disable no-unused-vars -- Shared search helpers include the destination resolver used by the search guard. */
// Shared by the search and media guards. Keep the title, citation, snippet,
// thumbnail and sitelinks together without hiding neighboring results.
function isGoogleSearchResultsPage() {
    return /^(?:(?:www|images)\.)?google\.(?:com|[a-z]{2,3}|(?:com|co)\.[a-z]{2})$/u.test(String(location.hostname || "").toLowerCase().replace(/\.$/u, ""))
        && location.pathname === "/search";
}
function googleSearchResultContainer(element) {
    if (!isGoogleSearchResultsPage() || element.closest("header, nav, footer, form, [role='navigation'], [role='search'], #searchform"))
        return null;
    // AI Overview recommendations are list rows. Hiding only their linked name
    // leaves a dangling description, so keep each recommendation together.
    const row = element.closest("li, [role='listitem']");
    if (row && row.querySelectorAll("h3").length <= 1 && !row.querySelector("input, textarea"))
        return row;
    const results = element.closest("#rso, #search");
    if (!results)
        return element.closest("p");
    let card = null;
    for (let candidate = element, depth = 0; candidate && candidate !== results && depth < 16; candidate = candidate.parentElement, depth += 1) {
        if (!(candidate instanceof HTMLElement) || candidate.matches("main, [role='main'], #center_col, #rcnt"))
            break;
        // Current desktop/mobile wrappers can contain several sitelink headings.
        // A wrapper around independent result cards is a group, not one result.
        const headings = candidate.querySelectorAll("h3").length;
        const sitelinkTable = Boolean(candidate.querySelector("table"))
            && [...candidate.querySelectorAll("h3")].filter(heading => !heading.closest("table")).length === 1;
        if (candidate.matches(".MjjYud, .g, .Gx5Zad")
            && !candidate.querySelector(".MjjYud, .g, .Gx5Zad") && (headings <= 1 || sitelinkTable))
            return candidate;
        if (headings > 1)
            break;
        if (headings === 1)
            card = candidate;
    }
    return card;
}
function googleSearchResultDestinations(anchor) {
    if (!isGoogleSearchResultsPage())
        return [];
    const destinations = new Set();
    let url;
    try {
        url = new URL(anchor.href, location.href);
    }
    catch {
        return [];
    }
    if (!/^https?:$/u.test(url.protocol))
        return [];
    const google = /^(?:www\.)?google\.(?:com|[a-z]{2,3}|(?:com|co)\.[a-z]{2})$/u.test(url.hostname);
    if (!google)
        destinations.add(url.href);
    else if (["/url", "/goto", "/aclk", "/imgres"].includes(url.pathname)) {
        for (const key of ["q", "url", "adurl", "imgurl"]) {
            const value = url.searchParams.get(key) || "";
            if (/^https?:\/\//iu.test(value)) {
                try {
                    destinations.add(new URL(value).href);
                }
                catch { /* Ignore malformed redirect destinations. */ }
            }
        }
        // Opaque redirects cannot be decoded as URLs. The rendered citation still
        // identifies the result's actual domain without interpreting opaque bytes.
        const card = googleSearchResultContainer(anchor);
        for (const citation of (card || anchor).querySelectorAll("cite")) {
            const text = (citation.textContent || "").normalize("NFKC").replace(/\p{Cf}/gu, "").trim();
            const first = text.split(/[\s›»]/u)[0];
            try {
                const cited = new URL(/^https?:\/\//iu.test(first) ? first : `https://${first}`);
                if (/^[a-z0-9.-]+\.[a-z]{2,}$/iu.test(cited.hostname))
                    destinations.add(`${cited.origin}/`);
            }
            catch { /* A citation need not contain a URL. */ }
        }
    }
    return [...destinations];
}
/* eslint-enable no-unused-vars */
// END GENERATED SEARCH RESULT HELPERS
  const classifyExplicitTitle = value => {
    const text = String(value || '').normalize('NFKC').replace(/[\u200b-\u200d\ufeff]/g, '');
    if (containsContextualExplicitMedia(text)) return true;
    if (/(?:^|[^\p{L}\p{N}])(?:r[\s_.-]*34|rule[\s_.-]*34|p[\s_.-]*[o0][\s_.-]*r[\s_.-]*n|s[\s_.-]*3[\s_.-]*x|nud(?:s|3s?)?|(?:s[e3]x|nud(?:s|[e3]s?)?|p[o0]rn|r34|nsfw){2,})(?:$|[^\p{L}\p{N}]|videos?\b|photos?\b|pics?\b)/iu.test(text)) return true;
    // Catalog titles use XXX without a following word such as "videos".
    // Match the title token on every host, not arbitrary URL/identifier substrings.
    const titleMarkers = text.replace(/\b(?:chapter|volume|section|book|part|act|super bowl)\s+x{3,}\b/giu, '');
    if (/(?:^|[^\p{L}\p{N}])x{3,}(?:$|[^\p{L}\p{N}])/iu.test(titleMarkers)) return true;
    return /(?:^|[^a-z0-9])(?:porn(?:ography|ographic)?|p0rn|hentai|nsfw|gonewild|onlyfans|fansly|blowjob|cumshot)(?:$|[^a-z0-9])|\b(?:nude|naked|sex|xxx)\s+(?:videos?|photos?|tapes?)\b/i.test(text)
      || (isContextualPlatform && /(?:^|[^\p{L}\p{N}])(?:sex|sexual|nude|nudes|nudity|naked|erotic|erotica|lewd|fetish|uncensored|r[\s_-]*18g?|18\s*\+|成人向け|成人向|(?:adult|mature|explicit)[\s_-]+content)(?:$|[^\p{L}\p{N}])/iu.test(text));
  };
  // Classification depends only on this text and the document's fixed host.
  // Compare the current text every time so recycled cards are reclassified.
  // Weak keys release detached cards; retain at most four short inputs per node.
  const titleClassifications = new WeakMap();
  const explicitTitle = (value, element, field) => {
    const text = String(value || '');
    if (!text.trim()) return false;
    const cached = element && titleClassifications.get(element);
    if (cached?.[field]?.text === text) return cached[field].result;
    const result = classifyExplicitTitle(text);
    if (element && text.length <= 700) {
      const entries = cached || Object.create(null);
      entries[field] = { text, result };
      titleClassifications.set(element, entries);
    }
    return result;
  };
  const explicitStorefrontPage = () => {
    if (isReviewedExplicitPrintProductUrl(location.href)) return true;
    const heading = [
      document.querySelector('h1')?.textContent,
      document.querySelector('meta[property="og:title"]')?.getAttribute('content'),
      document.title
    ].filter(Boolean).join(' ');
    if (!heading || !explicitTitle(heading)) return false;
    const storefrontText = (document.body?.innerText || '').slice(0, 12000);
    return /(?:\b(?:availability\s*:|price\s*[:$]|(?:us|ca|au|nz)\s*\$\s*\d)|\b(?:out of stock|currently unavailable|no longer available|listing.{0,40}ended|ended by seller|add to cart|buy now|notify me when.{0,40}stock)\b|[$£€]\s*\d)/i.test(storefrontText);
  };
  const isX = /(^|\.)(x\.com|twitter\.com)$/i.test(location.hostname);
  const sensitiveWarning = value => /(?:this (?:post|media|profile|account)|the following media|content warning)[\s\S]{0,100}(?:sensitive|adult|nudity|sexual)|^(?:sensitive content|adult content|age.restricted content)$/i.test(String(value || '').trim());
  const scanX = root => {
    if (!isX) return;
    // Keep the whole post together: hiding only its label leaves attached media visible.
    for (const post of root.querySelectorAll('article, [data-testid="tweet"], [data-testid="UserCell"]')) {
      const text = post.textContent || '';
      if (explicitTitle(text) || sensitiveWarning(text) || post.querySelector('[data-testid*="sensitiveMedia" i], [data-testid*="sensitive_media" i]')) conceal(post);
    }
    for (const marker of root.querySelectorAll('span, [role="dialog"], [data-testid*="sensitive" i]')) {
      const text = (marker.textContent || '').trim();
      if (text.length > 700 || !sensitiveWarning(text)) continue;
      conceal(marker.closest('article, [role="dialog"], [data-testid="cellInnerDiv"]') || marker.parentElement || marker);
    }
    for (const control of root.querySelectorAll('button, a, input, label, [role="button"], [role="checkbox"], [role="switch"]')) {
      const text = [control.textContent, control.getAttribute('aria-label'), ...(control.labels || [])].map(value => typeof value === 'string' ? value : value?.textContent || '').join(' ').trim();
      // Lock both directions of the preference controls. This is a browser-side
      // interlock, not a claim that X's account preference has been saved.
      if (text.length < 400 && /(?:display|show|hide|view|allow)\s+(?:media that may contain\s+)?sensitive (?:content|media)|(?:yes[,]?\s*)?i(?: am|'m|’m) (?:over )?18/i.test(text)) conceal(control);
      if (/^(?:show|view|continue|yes)$/i.test(text)) {
        const context = control.closest('article, [role="dialog"], [data-testid="cellInnerDiv"]');
        if (context && sensitiveWarning(context.textContent)) conceal(context);
      }
    }
  };
  // Reddit has a stricter dedicated guard and external-search review flow.
  // These platforms share label/age protections without inheriting Reddit's
  // single-post navigation rules (which would break messaging and creator pages).
  const isMixedPlatform = isContextualPlatform && !/(^|\.)reddit\.com$/i.test(location.hostname);
  const isYouTube = /(^|\.)youtube(?:-nocookie)?\.com$/i.test(location.hostname);
  const selectAll = (root, selector) => root.nodeType === 1 && root.matches(selector)
    ? [root, ...root.querySelectorAll(selector)] : root.querySelectorAll(selector);
  const cards = 'article, [data-testid="tweet"], [data-testid="UserCell"], [data-testid^="feedItem"], [data-testid="post"], [data-tag="post-card"], [data-testid="post-card"], .game_cell, [id^="chat-messages-"]';
  const controls = 'button, a, input, label, select, [role="button"], [role="switch"], [role="checkbox"], [role="radio"], [role="menuitem"]';
  const describe = element => {
    const values = [element.textContent, element.getAttribute('aria-label'), element.getAttribute('title'), element.getAttribute('name')];
    for (const label of element.labels || []) values.push(label.textContent);
    const labelledBy = element.getAttribute('aria-labelledby');
    if (labelledBy) {
      const root = element.getRootNode();
      for (const id of labelledBy.split(/\s+/).filter(Boolean)) values.push(root.getElementById?.(id)?.textContent);
    }
    return values.join(' ').normalize('NFKC').replace(/[\u200b-\u200d\ufeff]/g, '').trim();
  };
  const adultWarning = value => sensitiveWarning(value)
    || /(?:age[ -]restricted|adults?[ -]only|adult content|sexually (?:explicit|suggestive)|sexual content|\bnsfw\b|\br[ -]?18g?\b|18\s*\+|成人向け|成人向)/i.test(value);
  const ageConfirmation = value => /(?:i\s*(?:am|'m|’m)|yes[,]?\s*i(?:m|'m|’m)?|confirm[^.]{0,30}(?:age|over)|(?:enter|continue|view|show)[^.]{0,30}(?:over|age))[^.]{0,35}(?:18|eighteen)|(?:18|eighteen)[^.]{0,30}(?:or older|years or over)/i.test(value);
  const sensitivePreference = value => /(?:safe[ -]?search|(?:blur|hide|show|display|allow|include|filter|block|enable|disable|view)[^.]{0,65}(?:sensitive|adult|explicit|sexual|nudity|nsfw|r[ -]?18)|(?:sensitive|adult|explicit|sexual|nudity|nsfw|r[ -]?18)[^.]{0,65}(?:blur|hide|show|display|allow|include|filter|block|enable|disable))/i.test(value);
  const localContainer = element => {
    for (let node = element; node; node = node.getRootNode().host) {
      const card = node.closest(`${cards}, [role="dialog"], dialog, [data-testid*="contentWarning" i], [data-testid*="ageGate" i]`);
      if (card) return card;
      const form = node.closest('form');
      if (form && describe(form).length < 700 && adultWarning(describe(form))) return form;
    }
    return null;
  };
  const explicitAccount = value => explicitTitle(value) || /porn|p0rn|nsfw|onlyfans|fansly|gonewild|xxx/i.test(String(value || '').normalize('NFKC').replace(/[\u200b-\u200d\ufeff]/g, ''));
  const authorMarkers = '[author], [data-author], [author-name], .author, .user_name, [data-testid="User-Name"], [data-testid="postAuthor"], [data-testid="post-author"], [data-tag="creator-name"]';
  const scanMixedPlatforms = (root, elements) => {
    if (!isMixedPlatform) return;
    for (const author of selectAll(root, authorMarkers)) {
      if ([author.getAttribute('author'), author.getAttribute('data-author'), author.getAttribute('author-name'),
        ...(author.matches(cards) ? [] : [author.textContent])].some(explicitAccount)) conceal(localContainer(author) || author);
    }
    for (const anchor of selectAll(root, 'a[href]')) {
      let url;
      try { url = new URL(anchor.href, location.href); } catch { continue; }
      const samePlatform = url.hostname === location.hostname;
      let account = null;
      if (samePlatform && isX) account = url.pathname.match(/^\/([^/]+)(?:\/|$)/)?.[1];
      else if (samePlatform && /(^|\.)bsky\.app$/i.test(url.hostname)) account = url.pathname.match(/^\/profile\/([^/]+)/)?.[1];
      else if (samePlatform && /(^|\.)patreon\.com$/i.test(url.hostname)) account = url.pathname.match(/^\/c\/([^/]+)/)?.[1];
      if (account) {
        try { account = decodeURIComponent(account); } catch { /* Keep undecodable text bounded to the account segment. */ }
        if (explicitAccount(account)) conceal(localContainer(anchor) || anchor);
      }
    }
    for (const card of selectAll(root, cards)) {
      if (explicitTitle(describe(card), card, 'card') || adultWarning(card.textContent || '')
        || card.querySelector('[data-nsfw="true"], [data-adult="true"], [data-rating="adult"], [data-x-restrict="1"], [data-x-restrict="2"]')) conceal(card);
    }
    for (const element of elements) {
      if (element.matches('script, style, textarea, input, [contenteditable="true"]') || element.closest('[contenteditable="true"], script, style')) continue;
      const text = describe(element);
      const marked = element.matches('[data-nsfw="true"], [data-adult="true"], [data-rating="adult"], [data-x-restrict="1"], [data-x-restrict="2"]');
      // Bound prose checks so a label cannot erase a whole feed or channel.
      if (marked || (text.length < 700 && (adultWarning(text) || ageConfirmation(text)))) {
        const container = localContainer(element);
        if (container) conceal(container);
        else if (marked || element.matches('span, p, h1, h2, h3, label, button, summary') || element.childElementCount === 0) {
          if (!element.matches('html, body, main, nav, form')) conceal(mediaContainer(element));
        }
      }
    }
    for (const control of selectAll(root, controls)) {
      const text = describe(control);
      const group = control.closest('label, fieldset, [role="group"], [role="radiogroup"]');
      const groupText = group && describe(group);
      const adultContext = localContainer(control);
      if ((text.length < 500 && (sensitivePreference(text) || ageConfirmation(text)))
        || (groupText && groupText.length < 700 && sensitivePreference(groupText))
        || (adultContext && adultWarning(describe(adultContext)) && /^(?:show|view|reveal|continue|enter|yes|confirm|accept)$/i.test(text))) {
        conceal(group || control);
      }
    }
  };
  const roots = new Set();
  const observers = new WeakMap();
  let pending = false;
  let fullScanPending = false;
  const dirtyScopes = new Set();
  const conceal = element => {
    element.setAttribute('data-vigil-explicit-media', 'blocked');
    if (element.style.getPropertyValue('display') !== 'none' || element.style.getPropertyPriority('display') !== 'important') element.style.setProperty('display', 'none', 'important');
    if (element.matches('video, audio')) { try { element.pause(); } catch {} }
    element.querySelectorAll('video, audio').forEach(media => { try { media.pause(); } catch {} });
  };
  const mediaContainer = label => {
    const searchResult = googleSearchResultContainer(label);
    if (searchResult) return searchResult;
    // Marketplace titles and images often use separate links. Select their
    // shared product card before the generic smallest-media fallback.
    const host = location.hostname.toLowerCase();
    if (/(^|\.)etsy\.com$/.test(host)) {
      // Etsy also puts data-listing-id on its image link and image wrapper.
      // Its outer list item owns the complete card and purchase controls.
      const item = label.closest('li');
      if (item?.querySelector('a[href*="/listing/"]')) return item;
    }
    const productCards = /(^|\.)etsy\.com$/.test(host)
      ? '.v2-listing-card, [data-listing-id]:not(a)'
      : /(^|\.)ebay\.[a-z.]+$/.test(host) ? '.s-item, .s-card'
        : /(^|\.)amazon\.[a-z.]+$/.test(host) ? '[data-component-type="s-search-result"], .s-result-item[data-asin]' : '';
    const product = productCards && label.closest(productCards);
    if (product) return product;
    // Select the smallest media-bearing ancestor, never an entire result grid.
    // An explicit poster label must remove its card, not just the image.
    let node = label.matches('img, video, picture, canvas')
      ? label.parentElement || label
      : label;
    for (let depth = 0; node && depth < 6; depth++, node = node.parentElement || node.getRootNode().host) {
      if (node === document.body || node === document.documentElement) break;
      const media = node.querySelectorAll('img, picture, video, canvas, [style*="background-image"]');
      if (media.length > 4) break;
      if (media.length || node.matches('img, video, picture')) return node;
    }
    return label.closest('a, button, [role="link"], [role="button"]') || label;
  };
  const scan = (scopes = roots) => {
    if (!document.documentElement) return;
    observe(document);
    if (explicitStorefrontPage()) {
      let blockedPage = '';
      try { blockedPage = runtime?.getURL?.('blocked.html') || ''; } catch { /* Fall back to concealing the product page. */ }
      if (blockedPage) {
        location.replace(blockedPage);
        return;
      }
      conceal(document.querySelector('main, [role="main"]') || document.body || document.documentElement);
      return;
    }
    // New shadow roots join this pass immediately, including a scoped pass.
    const scanRoots = new Set(scopes);
    for (const root of scanRoots) {
      if (root !== document && !(root.host || root).isConnected) { roots.delete(root); continue; }
      // Both inspectors still visit every element. Share this pass's snapshot
      // instead of asking the DOM to enumerate the complete root twice.
      const elements = selectAll(root, '*');
      scanX(root);
      scanMixedPlatforms(root, elements);
      // A search-result heading can split a label across spans while its URL
      // contains only an opaque app ID. Inspect the complete local link label.
      for (const link of selectAll(root, 'a[href], [role="link"]')) {
        if (link.closest('[contenteditable="true"]')) continue;
        const label = describe(link);
        if (isReviewedExplicitPrintProductUrl(link.href) || (label.length <= 700 && explicitTitle(label, link, 'link'))) conceal(mediaContainer(link));
      }
      for (const element of elements) {
        if (element.shadowRoot) { observe(element.shadowRoot); scanRoots.add(element.shadowRoot); }
        if (element.closest('[data-vigil-explicit-media="blocked"]')) {
          if (element.getAttribute('data-vigil-explicit-media') === 'blocked') conceal(element);
          continue;
        }
        if (element.matches('script, style, textarea, input, [contenteditable="true"]') || element.closest('script, style, [contenteditable="true"]')) continue;
        const label = [element.getAttribute('alt'), element.getAttribute('title'), element.getAttribute('aria-label'), element.getAttribute('data-title')].filter(Boolean).join(' ');
        // Short direct text catches catalog labels even if they use plain divs.
        let directText = '';
        for (const node of element.childNodes) if (node.nodeType === 3) directText += ' ' + node.textContent;
        directText = directText.trim();
        if (explicitTitle(label, element, 'label') || (directText.length <= 180 && explicitTitle(directText, element, 'direct'))) {
          const target = mediaContainer(element);
          if (target !== element || element.matches('img, video, a, button, [role="link"], [role="button"]') || element.querySelector('img, video, picture') || (isMixedPlatform && !element.matches('main, nav, body, html'))) conceal(target);
        }
      }
    }
  };
  const semanticScope = element => {
    // Inspect every enclosing unit's combined label, including text split
    // across a button, group, link or nested post. The outermost unit covers
    // its inner units without rescanning the rest of the document.
    let scope = element;
    for (let ancestor = element; ancestor; ancestor = ancestor.parentElement) {
      if (ancestor.matches(`${cards}, ${controls}, [role="link"], [role="dialog"], dialog, fieldset, form, [role="group"], [role="radiogroup"]`)) scope = ancestor;
    }
    return scope;
  };
  const queueScope = target => {
    const element = target?.nodeType === 1 ? target : target?.parentElement;
    if (!element) { fullScanPending = true; return; }
    // A changed span can alter a split link label, preference group, or post.
    // Inspect its enclosing semantic unit as well as the changed node itself.
    const scope = semanticScope(element);
    for (const queued of dirtyScopes) {
      if (queued.contains(scope)) return;
      if (scope.contains(queued)) dirtyScopes.delete(queued);
    }
    dirtyScopes.add(scope);
    if (dirtyScopes.size > 64) { dirtyScopes.clear(); fullScanPending = true; }
  };
  const queueMutations = records => {
    const targets = new Set();
    for (const record of records) {
      if (fullScanPending) break;
      if (targets.has(record.target)) continue;
      targets.add(record.target);
      queueScope(record.target);
    }
  };
  const flushScopes = () => {
    const scopes = fullScanPending ? undefined : new Set(dirtyScopes);
    dirtyScopes.clear(); fullScanPending = false;
    if (scopes?.size === 0) return;
    // Accessible labels and <label for> can refer outside a changed subtree.
    // Check their dependants too, preserving the full-scan decision.
    if (scopes) for (const root of roots) {
      for (const element of root.querySelectorAll('[aria-labelledby], input, select')) scopes.add(semanticScope(element));
    }
    try { scan(scopes); }
    catch (error) { fullScanPending = true; throw error; }
  };
  const schedule = records => {
    if (isYouTube) queueMutations(records);
    else fullScanPending = true;
    if (pending) return;
    pending = true;
    setTimeout(() => { pending = false; flushScopes(); }, 0);
  };
  const observe = root => {
    roots.add(root);
    if (observers.has(root)) return;
    const observer = new MutationObserver(schedule);
    try {
      observer.observe(root, {subtree:true, childList:true, characterData:true, attributes:true, attributeFilter:['alt','title','aria-label','data-title','data-testid','data-nsfw','data-adult','data-rating','data-x-restrict','author','data-author','author-name','href','class','aria-labelledby','name','value','aria-checked','checked','style']});
      const style = document.createElement('style');
      style.textContent = '[data-vigil-explicit-media="blocked"] { display: none !important; visibility: hidden !important; pointer-events: none !important; }';
      (root === document ? document.documentElement : root).append(style);
      observers.set(root, observer);
    } catch (error) {
      // A later complete scan must retry all setup, rather than attest a root
      // whose mutation observer or hiding style was never installed.
      observer.disconnect();
      throw error;
    }
  };
  const guard = event => {
    if (isYouTube) {
      // Flush records synchronously: a new unsafe card must not be clickable
      // in the gap before MutationObserver delivery or its scheduled scan.
      for (const root of roots) queueMutations(observers.get(root).takeRecords());
      const path = event.composedPath();
      const target = path.find(element => element instanceof HTMLElement);
      if (target) queueScope(target);
      // Preserve cross-shadow context for immediate interaction checks.
      if (target && target.getRootNode() !== document) fullScanPending = true;
      flushScopes();
    } else if (isX || isMixedPlatform) scan();
    for (const element of event.composedPath()) {
      if (!(element instanceof HTMLElement)) continue;
      if (element.matches('a[href], [role="link"]')) {
        const container = mediaContainer(element);
        const label = describe(container);
        if (isReviewedExplicitPrintProductUrl(element.href) || explicitTitle(describe(element)) || (label.length <= 700 && explicitTitle(label))) {
          conceal(container);
          if (event.cancelable) event.preventDefault();
          event.stopImmediatePropagation();
          return;
        }
      }
      if (element.getAttribute('data-vigil-explicit-media') !== 'blocked') continue;
      if (event.cancelable) event.preventDefault();
      event.stopImmediatePropagation();
      return;
    }
  };
  for (const event of ['click','pointerdown','keydown','submit','change','play']) window.addEventListener(event, guard, true);
  const runtime = globalThis.browser?.runtime || globalThis.chrome?.runtime;
  // Safari enforces the filters directly without a separate page-connection
  // timeout. Keep every scan and guard running, but avoid sending unused
  // health messages. Chrome retains its existing reporting protocol.
  let reportsHealth = true;
  try { reportsHealth = !String(runtime?.getURL?.('') || '').startsWith('safari-web-extension:'); }
  catch { /* Identifying a stale extension context must not stop its filters. */ }
  const reportHealth = () => {
    // Every frame keeps its filters active, including hidden and newly parsed
    // frames that cannot attest the visible top-level page.
    // A transient DOM failure must not end the reporting lifecycle. A failed
    // scan provides no health evidence; the next lifecycle event or heartbeat
    // must perform the complete scan again before it can report success.
    try { scan(); } catch { return; }
    if (!reportsHealth) return;
    if (window.top !== window || document.visibilityState !== 'visible' || !document.documentElement) return;
    // A successful scan precedes every report. The background supplies the
    // sender URL and verifies its active, focused window. Safari can leave
    // focus in its address bar after a private search: document.hasFocus()
    // would reject a visible, protected page in that case.
    try { Promise.resolve(runtime?.sendMessage({type:'VIGIL_BROWSER_FILTER_HEALTH', revision:'2026-09-17.1'})).catch(() => {}); } catch {}
  };
  document.addEventListener('DOMContentLoaded', reportHealth, {once:true});
  addEventListener('pageshow', reportHealth, true);
  addEventListener('focus', reportHealth, true);
  document.addEventListener('visibilitychange', reportHealth);
  // Browser focus can return to the address bar without a DOM focus or
  // visibility event. Re-scan on a background request without reloading the
  // document, losing a form, or changing its navigation history.
  runtime?.onMessage?.addListener(message => {
    if (message?.type === 'VIGIL_REQUEST_BROWSER_FILTER_HEALTH') reportHealth();
  });
  setInterval(reportHealth, 1500);
  reportHealth();
})();
