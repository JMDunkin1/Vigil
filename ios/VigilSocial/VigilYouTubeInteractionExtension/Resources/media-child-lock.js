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

// Search text belongs to declared query fields and discovery routes. Do not
// turn arbitrary URL metadata or route scaffolding into apparent search words.
const SEARCH_PARAMETER_NAMES = new Set([
    "q", "query", "searchquery", "search_query", "search", "searchterm", "search_term",
    "keyword", "keywords", "term", "text", "p", "k", "s", "wd", "word", "tags", "tag", "mode", "gsc.q", "search_api_fulltext"
]);
const AMBIGUOUS_SEARCH_PARAMETER_NAMES = new Set(["p", "k", "s", "mode"]);
// Art categories and product catalogs carry discovery text in the path too;
// direct category links need the same checks as a site's search box.
const SEARCH_ROUTE_CONTEXT_PATTERN = /(?:^|\/)(advancedsearch(?:\.(?:php|json|html|aspx))?|search(?:\.(?:php|json|html|aspx))?|results?|find|browse|tags?|tagged|hashtag|r|tag-[^/?#]+|catalog|products?|items?|collections?|categories?|galler(?:y|ies)|art|all|paintings|photography|drawings|sculpture)(?=\/|$)/iu;
const STRUCTURED_SEARCH_PARAMETER_PATTERN = /^(q|query|searchquery|search_query|search|searchterm|search_term|keyword|keywords|term|text|p|k|s|wd|word|tags|tag)\[(\d*|q|query|searchquery|search_query|search|searchterm|search_term|keyword|keywords|term|text|word|tags|tag)\]$/iu;
// These marketplaces use field/route names that are otherwise ambiguous URL
// metadata. Scope them to their declared hosts and search routes.
const MARKETPLACE_SEARCH_FIELDS = [
    { name: "k", route: "^/s/?$", domains: ["amazon.com", "amazon.ca", "amazon.co.uk", "amazon.com.au", "amazon.de", "amazon.fr", "amazon.it", "amazon.es", "amazon.co.jp", "amazon.in", "amazon.com.mx", "amazon.com.br", "amazon.nl", "amazon.se", "amazon.pl", "amazon.com.be", "amazon.ie", "amazon.com.tr", "amazon.ae", "amazon.sa", "amazon.sg", "amazon.eg", "amazon.co.za"] },
    { name: "_nkw", route: "^/sch(?:/|$)", domains: ["ebay.com", "ebay.ca", "ebay.co.uk", "ebay.com.au", "ebay.de", "ebay.fr", "ebay.it", "ebay.es", "ebay.ie", "ebay.at", "ebay.be", "ebay.ch", "ebay.nl", "ebay.pl"] }
];
function isMarketplaceSearchField(name, hostname, pathname) {
    return MARKETPLACE_SEARCH_FIELDS.some(field => field.name === name
        && new RegExp(field.route, "iu").test(pathname)
        && field.domains.some(domain => hostname === domain || hostname.endsWith(`.${domain}`)));
}
function decodeSearchQueryValue(value) {
    for (let attempt = 0; attempt < 3; attempt += 1) {
        const next = value.replace(/(?:%[a-f0-9]{2})+/giu, run => {
            try {
                return decodeURIComponent(run);
            }
            catch {
                return run.replace(/%([a-f0-9]{2})/giu, (_match, hex) => String.fromCharCode(Number.parseInt(hex, 16)));
            }
        });
        if (next === value)
            break;
        value = next;
    }
    // URLSearchParams already decodes query separators. A percent-encoded plus
    // is literal content (for example 18+) and must survive nested decoding.
    return value;
}
function isProtectedSearchParameter(name, onSearchRoute = false) {
    const normalized = decodeSearchQueryValue(name).toLowerCase();
    return (SEARCH_PARAMETER_NAMES.has(normalized) && (!AMBIGUOUS_SEARCH_PARAMETER_NAMES.has(normalized) || onSearchRoute))
        || (onSearchRoute && STRUCTURED_SEARCH_PARAMETER_PATTERN.test(normalized));
}
function searchRoutePath(value) {
    return decodeSearchQueryValue(value.replace(/^#!?/u, "").split("?", 1)[0]);
}
function looksLikeSearchRoute(value) {
    return SEARCH_ROUTE_CONTEXT_PATTERN.test(searchRoutePath(value));
}
function searchRouteText(value) {
    const path = searchRoutePath(value);
    const match = SEARCH_ROUTE_CONTEXT_PATTERN.exec(path);
    if (!match)
        return null;
    // An embedded tag carries its value in the route segment itself. Keep that
    // segment so the existing platform-specific tag-adult rule retains context.
    const start = match[1].toLowerCase().startsWith("tag-")
        ? match.index + match[0].length - match[1].length
        : match.index + match[0].length;
    return path.slice(start).replace(/^\/+|\/+$/gu, "");
}
function searchQueries(value) {
    let url;
    try {
        url = new URL(String(value || ""));
    }
    catch {
        return [];
    }
    if (!["http:", "https:"].includes(url.protocol))
        return [];
    const fragment = url.hash.replace(/^#!?/u, "");
    const pathIsSearch = looksLikeSearchRoute(url.pathname);
    const fragmentIsSearch = looksLikeSearchRoute(fragment);
    const fragmentIsCustomSearch = /^(?:gsc\.(?:tab|q|page)=)/iu.test(fragment);
    const hostname = url.hostname.toLowerCase().replace(/\.$/u, "");
    const protectedParameter = (name) => {
        const normalized = decodeSearchQueryValue(name).toLowerCase();
        // These short field names are ordinary configuration/authentication data
        // elsewhere, but these providers declare their exact discovery meaning.
        const providerField = (normalized === "p" && hostname === "search.yahoo.com")
            || (normalized === "mode" && (hostname === "pixiv.net" || hostname.endsWith(".pixiv.net"))
                && /^\/ranking(?:\.php)?\/?$/u.test(decodeSearchQueryValue(url.pathname).toLowerCase()));
        return isMarketplaceSearchField(normalized, hostname, decodeSearchQueryValue(url.pathname))
            || isProtectedSearchParameter(name, pathIsSearch || fragmentIsSearch || providerField);
    };
    const queries = [...url.searchParams]
        .filter(([name]) => protectedParameter(name))
        .map(([, query]) => decodeSearchQueryValue(query));
    if (fragmentIsSearch) {
        const queryStart = fragment.indexOf("?");
        if (queryStart >= 0) {
            queries.push(...[...new URLSearchParams(fragment.slice(queryStart + 1))]
                .filter(([name]) => isProtectedSearchParameter(name, true))
                .map(([, query]) => decodeSearchQueryValue(query)));
        }
    }
    if (fragmentIsCustomSearch) {
        queries.push(...[...new URLSearchParams(fragment)]
            .filter(([name]) => name.toLowerCase() === "gsc.q")
            .map(([, query]) => decodeSearchQueryValue(query)));
    }
    for (const route of [url.pathname, fragment]) {
        const text = searchRouteText(route);
        if (text)
            queries.push(text);
    }
    return queries.map(query => ({ query, hostname: url.hostname }));
}

const fmhyHosts = ["0xdb.org","111flix.net","123moviesfree.club","123wrestling.com","1337x.to","143190.xyz","1fe84bc728af-stremio-anime-catalogs.baby-beamup.club","1flow.st","1max.top","1tube.org","1vegamovies.baby","1waves.gd","2dhive.com","2ecbbd610840-trakt.baby-beamup.club","35mm.online","3eyedraven.watch","4gray.github.io","4khdhub.one","4movie.in","720pier.ru","7movies.fyi","7movies.mn","7plus.com.au","7shows.st","90minutes.pro","9animstv.to","aaronperris.com","abibli.com","acestream.org","addic7ed.com","addon-manager.viren070.me","addonsfortheweebs.midnightignite.me","adrama.app","adultswim.com","aegisub.org","aether.cx","aether.ist","aether.st","aficatalog.afi.com","afterdusk.app","aftvnews.com","ageratingjuju.com","ahdaf-kooora.net","aiostreams.org","allecsc.github.io","allmanga.to","allmovie.com","allthebestfights.com","allwrestling24.com","aloso.vercel.app","androidtv-guide.com","ani.nz","ani.pm","ani.vg","anibase.net","anica.jp","anichan.to","anichart.net","anicine.live","aniclover.cc","anidap.lol","anidb.net","anidl.org","anidream.to","anify.to","anigato.lol","anihosts.xyz","anihq.cc","anikage.cc","anikoto.site","anikura.club","anilight.live","anilinks.neocities.org","anilist.co","animation.filmarchives.jp","anime-planet.com","anime-sharing.com","anime-skip.com","anime-stats.net","anime.ameo.dev","anime.nexus","anime.uniquestream.net","anime.way2movies.vip","anime2enjoy.com","anime7.download","animecharactersdatabase.com","animechiby.com","animecountdown.com","animedex.fun","animefillerguide.com","animefillerlist.com","animekarmalist.com","animekhor.org","animeonsen.xyz","animeout.xyz","animepahe.pw","animeparadise.moe","animesalt.cx","animeschedule.net","animesuge.bid","animesuge.cz","animetosho.net","animetoshwu5w2kapugp6y25k3qpwicxwcll6odi2ptumvnh7ybqlfqd.onion","animetvplus.xyz","animevilla.org","animex.one","animexin.dev","animey.to","animotvslash.org","anipm.pk","anipm.tv","aniraku.tech","anirena.com","anisearch.com","anisnatch.cz","anisnatch.site","anistream.one","anivault.moe","anixo.cfd","anixo.live","aniyan.to","anizone.to","anv.to","anymex.vercel.app","app-lgwebos.pluto.tv","app.asbplayer.dev","app.hashtagiptv.com","app.kosmi.io","app.trakt.tv","arc018.stream","archive.org","arrowtv.net","arrowtv.st","arte.tv","arvio.tv","asiaflix.in","asiaflix.net","asiancrush.com","at4klauncher.com","athome.fandango.com","atlantic.st","atlas.hls.lol","atlasofwonders.com","atomcentral.com","audiovault.net","aurasports.biz","aurasports.live","aurasports.xyz","aurorascreen.mov","aurorascreen.org","av1core.cyou","av1core.pages.dev","awardstreams.pages.dev","azmovies.to","azseries.org","b98.tv","backwhentv.com","baechusquad.download","bakabt.me","baked.live","banime.top","basementx.pro","basketball-video.com","basketballreplays.net","bazarr.media","bbc.co.uk","bechdeltest.com","behindthevoiceactors.com","best-moviez.ws","bestsimilar.com","beta.cno.to","beta.way2movies.live","bfi.org.uk","bikiniflix.xyz","bilibili.com","bilibili.tv","bingebang.club","bingebang.sx","bingebox.st","bingebox24.org","bingeclock.com","bingeflix.tv","bingr.st","bintv.app","bowdtv.com","boxofficemojo.com","britishpathe.com","brokensilenze.net","bstsrs.in","btorrent.xyz","byutv.org","cabernetwork.github.io","cagematch.net","candlestream.xyz","canibinge.com","catflix.mov","cclm.cl","channelstore.roku.com","channelsurfer.tv","chiaki.site","chicagofilmarchives.org","chillflix.lol","chillnight.cc","cine-nest-nine.vercel.app","cine2am.org","cinebros.net","cinebytv.com","cinefork.net","cinefy.cc","cinejoy.pk","cinelite.st","cinelove.top","cinemacity.cc","cinemaos.in","cinemaos.live","cinemaos.me","cinemaos.tech","cinemata.org","cinematheque.fr","cineruv.website","cineshine.org","cinetaro.mov","cinetimes.org","cinetrii.com","cinezo.st","classics.nascar.com","classreal.com","clipbox.mov","closet-picks.com","cmv-tv.pages.dev","cno.to","commonsensemedia.org","comvie.lol","condensedaudiocatalog.com","corporate.tubitv.com","countdown.tv","crichd.es","crimsonfansubs.com","cringemdb.com","cuebox.tv","cxtvlive.com","cyneva.space","cytu.be","d3.downloadhub.tw","daddylive.app","daddylive.li","daddylive.mov","daddylive.pk","dailycommercials.com","dailymotion.com","dailyscript.com","daoban.lol","darkroom.film","ddlbase.com","deaffestonlinecinema.eventive.org","deafmovie.org","deafvideo.tv","defenceimagery.mod.uk","developer.themoviedb.org","digitaldreamdoor.com","digitaler-lesesaal.bundesarchiv.de","digitalfilmarchive.net","diostream.cc","disneynow.com","diva.sfsu.edu","dmtalkies.com","docs.wyzie.io","docyx.github.io","donghua4k.net","donghuastream.org","donkey.to","download.duafile.com","downloads-anymovies.co","downsub.com","dpan.tv","dramacountdown.com","dramaday.me","dramafren.org","dramahood.mom","dramahq.tv","dramanice.boo","dubmorrow.com","dulo.mov","dvdeez.top","dvidshub.net","easterneuropeanmovies.com","eddvault.notion.site","ee3.me","einthusan.tv","election.run","elsubtitle.com","en.kinorium.com","en.namu.wiki","enma.lol","entertainme.fun","episodecalendar.com","episodehive.com","esp32.nontonx.com","europeanfilmgateway.eu","ev01.ws","everythingmoe.com","ext.to","extranet.torrentbay.st","eztvx.to","falconstreams.st","fameboxd.com","famelack.com","fanedit.org","fantasticsoda.com","fawanews.sc","fawesome.tv","fbstream.st","fcast.org","fctv33go.quest","ferrolho.github.io","filmdilemma.com","filmfans.org","filmgo.live","filmmuseum.at","filmo.domains","filmo.platfo.es","filmo.to","filmpolski.pl","filmportal.de","filmpreservation.org","films.waploaded.com","filmzie.com","find-movie.info","fireflix4.pages.dev","fishystream-app.pages.dev","flexget.com","fli.cx","flickchart.com","flickmetrix.com","flickystream.mov","flikhub.net","flive.st","flixer.cx","flixer.gd","flixer.su","flixfusion.cyou","flixheaven.com","flixhouse.com","flixtrz.com","flixvo.fun","flixvo.pro","flixwatch.co","flyflix.app","flystream.net","fmfau.com","fmhy.net","footballia.eu","footballia.net","footballorgin.com","foundfootagecritic.com","fprime.at","framextv.cc","framextv.fun","framextv.tech","framextv.xyz","free-movies.to","freef1.online","freegreatmovies.com","freestreams-live1k.pk","freesub.live","freetvgarden.com","freetvz.com","fsharetv.co","full90.org","fullmatchshows.com","fullraces.com","funniermoments.net","futbol-x.top","futbol-x.xyz","galaxymovies.app","ghostflix.st","ghostflix.top","globalfreetv.com","globalshakespeares.mit.edu","go.aftvnews.com","goplay.su","gotaku.ch","gotaku.li","gotaku.to","gptsubtitler.com","grand.spacedom.vip","graph.org","greyboxtv.stream","grindhousedatabase.com","guides.viren070.me","guidetv.live","gurux.sportsguru.st","hancinema.net","hayase.watch","hdclump.com","hdencode.org","hdhub4u.fr","hdplay4u.tv","hdtoday.com.tr","heartives.pages.dev","hexa.su","hi10anime.com","hianime.help","hinatatv.site","hindmoviez.cafe","historicfilms.com","hivex.stream","hkmdb.com","hollymoviehd.cc","holodex.net","homemovies100.it","hoofoot.net","hoopladigital.com","huh.xdmovies.wtf","huhu.to","huntleyarchives.com","hydrahd.app","hydrahd.com","hydrahd.info","iamscum.wordpress.com","icheckmovies.com","ifiarchiveplayer.ie","igmdb.com","igotaku.to","images.defence.gov.au","imcdb.org","imdb.com","imfdb.org","imovies.st","imsdb.com","index.fansubcar.tel","indexsubtitle.cc","indiancine.ma","instant.io","iptv-player.me","iptv-web.app","iptv.community","iptv.surf","iptvplayer.stream","isliberty.org","itasha.live","iwm.org.uk","japanesetorrents.wordpress.com","jjba.lol","jjba.site","joinpeertube.org","jubler.org","justanime.to","justindex.cc","justsubtitles.com","justwatch.com","kaa.lt","kaizoku.site","kanopy.com","kaptain.stream","kawaiianime.cc","kayoanime.com","kcnawatch.us","kdesa.app","kdesa.stream","kids-in-mind.com","kimoitv.com","kinohd.app","kinora.lol","kissasian.com.gr","kissbae.com","kisskh.club","kisskh.dk","kisskh.id","kisskh.is","kisskh.ovh","kissneo.co","kitsu.io","kitsunekko.net","kmmovies.shop","kodasusaka.com","koddo.to","kodi.tv","kofi.mov","koianime.lol","kontrast.top","kool.ws","koreandrama.org","koryo.tv","kototv.to","kuroiru.co","kuroko.cc","kyren.moe","lardbit.github.io","lecinemaclub.com","lemovie.site","letterboxd.com","levidia.ch","li-ma.nl","lightcone.org","lightflix.app","limetorrents.fun","listal.com","livechart.me","livelive24.com","livelive24.st","livepush.io","livetv.sx","livextv.hybrows.workers.dev","lmanime.com","loc.gov","locatarr.github.io","lookmovie0.to","lookmovie2.la","lookmovie2.to","lookmovie4.to","lookmovie5.to","lookmovie6.to","luciferdonghua.in","lumotv.co.uk","lunarx.to","m-zone.cc","m-zone.org","m2box.org","m3u-ip.tv","m3u4u.com","m4uhd.vip","mapple.fun","matchora.st","mdblist.com","medeberiya.net","media.tung.download","megacartoons.net","meguanime.com","meiji.filmarchives.jp","meowly.qzz.io","meowtv.ru","mgdb.himitsukichi.com","mikeyguinness.com","mikuinv.apicalshark.dedyn.io","milkbox.fyi","mirrors.futx.fs.kg","mirrors.st","miru.js.org","miruro.cx","miruro.to","mizuki.to","mkissa.to","mkvbase.site","mkvdefaulttrackchanger.pages.dev","mkvdrama.net","mlblive.net","mmareplayall.com","moanatv.lfmx.app","moanatv.live","modlist.in","moonflix.com","moonflix.website","motomundo.net","mov-cli.github.io","movi47.site","movie-censorship.com","movie-locations.com","movie-sync-app.web.app","moviebite.org","moviebox.co","movieboxonline.net","movieclip.co.uk","movielens.org","movieloci.com","moviemistakes.com","movienerds.site","movienig.ht","movieo.me","movieparadise.org","moviepire.ru","movieplex.online","moviepooper.com","moviescenemap.com","moviescountdown.com","moviesfoundonline.com","moviesnipipay.me","moviestowatch.top","movingimage.nls.uk","movy.fyi","movy.sx","mrqe.com","msearch.vercel.app","multishows.top","myanimelist.net","myasiantv.com.bz","mydramalist.com","myepisodes.com","myrunningman.com","naijavault.com","nbamonster.com","nekobt.to","nekowatch.xyz","nepu.app","nepu.io","nepu.is","netflix.com","netnaija.film","netplayz.icu","netshows.xyz","new.katmoviehd.top","nexa.mov","next-episode.net","nextpvr.com","nfb.ca","nfl-replays.com","nfl-video.com","nflixtv.cc","nfsa.gov.au","ngataonga.org.nz","nibl.co.uk","nicovideo.jp","nikse.dk","nilaoda.github.io","nls.uk","nmovies.cc","nocturne.rip","nomorflix.cc","nomorflix.com","nontonflix.com","nosmokingbandit.github.io","notebin.de","notflixtv.com","nothing-to-watch.port80.ch","notscare.me","novahd.cc","novamovie.net","noxx.gg","ntv.cx","ntv.st","ntvs.cx","ntvx.link","nukkard.com","numb3rs.stream","nuuh.lat","nuvio-plugin-library.vercel.app","nuvio.tv","nuvio.wiki","nuviohub.pages.dev","nuviosync.com","nyaa.iss.ink","nyaa.iss.one","nyaa.si","nzonscreen.com","odysee.com","officialmoviebox.com","offside.st","og.trakt.tv","oha.to","ok.ru","olamovies.dad","old.way2movies.vip","olympiclive.me","omega.gg","ondemand.st","ondemandchina.com","onhockey.tv","onionplay.ae","openculture.com","opensubtitles.com","opensubtitles.org","otcs.minuspoint.com","overtakefans.com","pahe.ink","pahenime.com","panix.com","paste.to","pawflix.foo.ng","phi-phenomenon.org","phland.org","phonofilm.cc","pikahd.co","piratexplay.cc","piratexplay.com","pitsport.st","play.history.com","play.xumo.com","play4u.org","playary.com","player.bfi.org.uk","playlists.at","pluto.tv","popcornflix.com","popcornmovies.st","powder.media","ppv.bi","ppv.ms","ppv.rw","ppv.st","ppv.tj","ppv.ug","ppvs.pk","pressplayz.top","primeshows.org","primewire.mov","primewire.nexus","primewire.pw","primewire.zip","projectjust.xyz","prowlarr.com","psarips.is","pstream.site","publicdomainmovie.net","publicdomaintorrents.info","puffer.stanford.edu","pwrestling.com","pymedusa.com","pytranscriber.github.io","qgustavor.github.io","quiz.wyzie.io","quodb.com","racinglap.net","racz.to","radarr.video","rar.to","rarbglite.github.io","raredoramas.com","rarefilmm.com","ratingraph.com","ravencentri.cc","react.tv","realfight.top","reanime.cz","reanime.wtf","redbull.tv","redflix.ac","redflix.fans","reedstreams.link","reedstreams.pk","reedstreams.st","reeflix.st","reelby.st","reelix.ac","reelscary.com","reindex.to","relatedanime.com","releases.com","replay-exc.pages.dev","replay.nontonx.com","rerace.lol","restatus.me","retroflix.org","retrostrange.com","revoldiv.com","ridomovie.to","rips.cc","rivestream.app","rivestream.cz","rivestream.pro","rivestream.st","rivo.st","rlsxtvt.icu","rmz.cr","rmzmirrors.com","rottentomatoes.com","roxiestreams.biz","roxiestreams.cc","roxiestreams.info","roxiestreams.su","rstream.app","rugby24.net","rumble.com","runpee.com","russianfilmhub.com","rutracker.org","rutube.ru","sakusaku.to","samsungtvplus.com","savesubs.com","schizoduckie.github.io","scorezonetv.cv","screenscape.me","scripts-onscreen.com","scripts.com","scriptslug.com","seadex.moe","seadex.pages.dev","seanime.app","search-ace.stream","search.extto.com","search.streamcheck.pro","serializd.com","seriesgraph.com","seriesvault.org","seriesvault.win","shanaproject.com","sharebb.me","shonen.to","shortoftheweek.com","shortverse.com","shotonwhat.com","shout-tv.com","showbox.media","showroom-live.com","showrss.info","shrooms.llc","shuttletv.me","shuttletv.pk","signonscreen.com","simkl.com","simplyscripts.com","sinya.st","siptv.eu","skystream.site","sleepy.lat","smacke.net","smarttubeapp.github.io","smashystream.xyz","snugtv.one","soccerfull.net","solidaritycinema.com","sonarr.tv","sorz.github.io","sotproxy.ext.io","sozo.azamov.me","space.olamovies.dad","spacedom.live","spacedom.vip","spaghetti-western.net","spelunkr.tv","sport-video-archive.pages.dev","sport-video.org.ua","sportarr.net","sportontv.stream","sports4u.st","sportsbite.org","sportsurges.st","sprocketschool.org","squidtv.net","srstop.link","ssrmovies.blue","stagatv.com","starringthecomputer.com","status.banime.top","status.miruro.com","status.streamea.st","stellar.rip","stiftung-imai.de","streamcorner.cloud","streamcorner.foo","streamcorner.fun","streameast.cf","streameast.ch","streameast.fi","streameast.ga","streameast.ph","streamex.hn","streamex.ws","streamfree.top","streamic.st","streaming.cineverse.com","streamingunity.day","streamsports99.is","streamsports99.website","streamtim.com","streamwatch.online","stremio-addons.net","stremio.ar0.eu","stremio.com","stremioorigin.com","strexoplayer.onrender.com","strims24.st","strmcrnr.st","strmfree.link","strmfree.pk","strmfree.st","strumyk.domains","strumyk.pk","stumfilm.dk","sub-scene.com","sub.wyzie.io","subconverter.com","subdl.com","subliminal.readthedocs.io","subs4free.info","subshifter.bitsnbites.eu","subsl.top","subslikescript.com","subsource.net","substital.com","subtitld.org","subtitlecat.com","subtitlefixer.com","subtitleone.cc","subtitletools.com","subtitlist.com","subvault.tv","suggestream.com","supercartoons.net","supernova.to","sv-archive.surge.sh","svstream.cc","sweetfox.st","syedgakbar.com","sync.coconono.org","syncler.net","taiga.moe","taizen.moe","take2tv.org","talpasearch.com","tap4sport.link","tap4sport.st","taroflix.net","taste.io","tastedive.com","tatakai.app","tatakai.me","taylor.fyi","tbeezy.github.io","teamup.com","texasarchive.org","tfpdl.se","tfpdl.to","the-classic-movies.com","the-numbers.com","thecriterioncloset.com","thedaddy.li","thedigitaltheater.com","theindex.moe","theintrodb.org","themoviedb.org","themoviespoiler.com","thenkiri.com","thepiratebay.org","therokuchannel.roku.com","theshowgrid.com","thesilentlibrary.com","thetvapp.plus","thetvdb.com","thewh1teagle.github.io","thewiki.moe","thewutangcollection.com","theyshootpictures.com","theyshootzombies.com","thugtv.cc","tiii.me","tim-streams.com","timesoccertv.com","timstreams.co.rw","titantv.com","tivimate.com","tiz-cycling.tv","tizentube.app","todaytvseries1.com","toflix.co","tokyoinsider.com","tokyotosho.info","tokyvideo.com","tom-moroney.com","tonitrus.live","tonitrus.online","tonitrus.site","tonitrus.stream","toonamiaftermath.com","toontales.net","topsrs.day","torlink.bairon.dev","torrentsurf.to","totalsport-ek.st","trace.moe","trailerpunk.com","transcripts.foreverdreaming.org","translatesubtitles.co","translatesubtitles.com","travelfilmarchive.com","troypoint.com","tsukihime.org","tsukuyomi.tv","tubitv.com","turboscribe.ai","tv.jest.one","tvark.org","tvatlas.app","tvchannellists.com","tvchart.benmiz.com","tvcharts.co","tvexplorer.live","tvids.me","tvids.net","tvids.to","tvmaze.com","tvnow.st","tvsboy.com","tvshows.ac","tvshows4mobile.org","twcclassics.com","twitch.tv","typetype.video","ubu.com","ukgameshows.com","ultimedia.com","unanimated.github.io","unogs.com","unpackerr.zip","up-next.dontwanttos.top","uptime.ibbylabs.dev","uruworks.net","v2.sportsurge.net","v2.streameast.ga","v5.gostreameast.link","vanillo.tv","vaughn.live","vaultplayer.co.uk","vavoo.to","veed.io","vegaplay.im","vflix.pages.dev","vidbox.wtf","viddsee.com","videa.hu","videodictionary.kwebpia.net","videohelp.com","vidflix.live","vidplay.to","vimeo.com","vipleague.li","vipotv.com","vivarium.cx","vivarium.st","vknext.net","vkvideo.ru","vole.wtf","vuflix.co","vumeto.live","vyla.cc","vyla.qzz.io","vysetv.cc","watch-tvseries.net","watch-wrestling.eu","watch.cinewave.qzz.io","watch.corsflix.dpdns.org","watch.corsflix.net","watch.foundtv.com","watch.plex.tv","watch.sling.com","watch.typetype.video","watch.versusmedia.com","watchanimez.me","watched.cx","watchorbit.me","watchprowrestling.store","watchreplay.net","watchseries.bar","watchseries.domains","watchseries.show","watchsports.su","watchttn.com","watchtvs.live","watchwave.pro","watchwrestling.ae","way2movies.live","way2movies.vip","wco.tv","wcoanimedub.tv","wcoanimesub.tv","wcoflix.tv","wcoforever.net","wcostatus.com","wcostream.tv","web.nxsha.app","web.stremio.com","web.watchargo.com","webosbrew.org","webtorrent.io","weebtube.cc","wetrakr.com","whatismymovie.com","whats-on-netflix.com","whatsatmovie.com","whattowatchon.tv","whenjumpscare.com","whentostream.com","wheredidtheyfilmthat.co.uk","wheresthejump.com","wheresthescares.com","whereyouwatch.com","wiki.bakabt.me","wiki.d-addicts.com","wiki.hayase.watch","wiki.servarr.com","willowmovies.com","wispydocs.pages.dev","withsubtitles.com","wiztorrent.com","wolftv.st","worldnews24.tv","worldscinema.org","wotaku.wiki","ww1.goojara.to","ww1.yesmovies.ag","www4.fusionmovies.to","xdaforums.com","xdmovies.com","xtreme-wrestling-downloads.com","yenime.net","yeshd.net","yfanefa.com","yifymovies.xyz","yifystatus.com","yifysubtitles.ch","yomi.to","youflex.top","youplex.cc","youplex.site","yourcountdown.to","youshows.org","youtube.com","yow.tv","yt.vyla.cc","ytch.tv","yts-subs.com","yts.pw","ytsproxies.com","ytsubdl.com","yukisubs.wordpress.com","yumezone.live","zangetsu.online","zanix.tr","zen-bu.cc","zenox.lol","zero1cine.com","zetmoon.live","zhangboheng.github.io","zoryva.me","zxcstream.com"];



// Search context only: these services are not whole-site bans. Inventory and
// category sources are recorded in research/2026-10-29-media-discovery-search.md.
const MEDIA_DISCOVERY_PLATFORMS = [
    "dedigger.com", "filepursuit.com", "searchfiles.de", "filesearch.link",
    "mediafiretrend.com", "searchshared.info", "meawfy.com", "eyedex.org",
    "uvrx.com", "faganfinder.com", "searchftps.net", "mmnt.ru",
    "drive.google.com", "mega.nz", "mega.io", "mediafire.com", "4shared.com",
    "dropbox.com", "gofile.io", "archive.org",
    "images.google.com", "lens.google.com", "images.search.yahoo.com", "video.search.yahoo.com",
    "tineye.com", "pimeyes.com", "lenso.ai", "facecheck.id",
    "gettyimages.com", "istockphoto.com", "shutterstock.com", "stock.adobe.com",
    "alamy.com", "dreamstime.com", "depositphotos.com", "123rf.com",
    "pexels.com", "pixabay.com", "unsplash.com", "freepik.com",
    "giphy.com", "tenor.com", "photobucket.com", "imgur.com",
    "youtube.com", "vimeo.com", "dailymotion.com"
];
const MEDIA_DISCOVERY_NAMES = /(?:^|[^\p{L}\p{N}])(?:de[\s_-]*digger|file[\s_-]*pursuit|searchfiles|filesearch|mediafire(?:trend)?|searchshared|meawfy|eyedex|uvrx|google[\s_-]*drive|gdrive|drive\.google\.com|mega\.(?:nz|io)|4shared|dropbox|gofile|archive\.org|google[\s_-]+(?:images|videos)|(?:file|media|image|video)[\s_-]+(?:search|finder)|(?:shared|public)[\s_-]+(?:files|folders)|open[\s_-]+directories)(?:$|[^\p{L}\p{N}])/iu;
// Promote suggestive/exposure contributors to independent negative signals on
// media discovery surfaces. Neutral words (photos, files, models) stay neutral.
const MEDIA_DISCOVERY_MARKERS = /(?:^|[^\p{L}\p{N}])(?:adult|adults|mature|explicit|spicy|steamy|sexy|sensual|seductive|sultry|raunchy|racy|risque|suggestive|provocative|revealing|intimate|uncensored|unfiltered|uncut|sensitive|leaks?|leaked|topless|bottomless|unclothed|undressed|undressing|stripping|striptease|lingerie|underwear|bikinis?|thongs?|boudoir|pin[\s_-]*ups?|cleavage|underboob|busty|voluptuous|thicc|thirst[\s_-]*traps?)(?:$|[^\p{L}\p{N}])/iu;
const AGE_RESTRICTED_SEARCH_MARKER = /(?:^|[^\p{L}\p{N}])(?:18\s*\+|18[\s_.-]*plus|eighteen[\s_.-]+plus)(?=$|[^\p{L}\p{N}])/iu;
function isMediaDiscoverySearchUrl(value) {
    let url;
    try {
        url = new URL(String(value || ""));
    }
    catch {
        return false;
    }
    if (!["http:", "https:"].includes(url.protocol))
        return false;
    // Explicit image/video routes also cover metasearch and self-hosted engines.
    if (/(?:^|\/)(?:images?|videos?|photos?|media)(?:\/|$)/iu.test(url.pathname))
        return true;
    return [...url.searchParams].some(([name, mode]) => /^(?:tbm|udm|ia|iax|category|categories|type|t)$/iu.test(name)
        && (/^(?:isch|vid|images?|videos?|photos?|media)$/iu.test(mode)
            || (name.toLowerCase() === "udm" && /^(?:2|7)$/u.test(mode))));
}
function containsExplicitMediaLabel(value) {
    return containsContextualExplicitMedia(value);
}
// Mixed-use platforms supply context only for search/tag/community navigation.
// Ordinary page prose, unrelated hosts, and generic searches retain their own
// policy. Existing explicit terms and permanently denied sites still apply.
const CONTEXTUAL_SEARCH_PLATFORMS = [
    "reddit.com", "deviantart.com", "artstation.com", "pixiv.net",
    "behance.net", "newgrounds.com", "furaffinity.net", "tumblr.com",
    "artmajeur.com", "inkbunny.net", "sofurry.com", "weasyl.com",
    "saatchiart.com", "fineartamerica.com", "flickr.com", "500px.com",
    "pinterest.com", "pinterest.co.uk", "x.com", "twitter.com", "bsky.app",
    "patreon.com", "itch.io", "discord.com", "discordapp.com", ...MEDIA_DISCOVERY_PLATFORMS
];
const CONTEXTUAL_SEARCH_NAMES = /(?:^|[^\p{L}\p{N}])(?:reddit|deviantart|artstation|pixiv|behance|newgrounds|fur[\s_-]*affinity|artmajeur|inkbunny|sofurry|weasyl|saatchi[\s_-]*art|fine[\s_-]*art[\s_-]*america|flickr|500px|tumblr|pinterest|twitter|x\.com|bluesky|bsky\.app|patreon|itch\.io|discord)(?:$|[^\p{L}\p{N}])/iu;
const CONTEXTUAL_SEARCH_MARKERS = /(?:^|[^\p{L}\p{N}])(?:sex|sexual|nud|nuds|nude|nudes|nudity|naked|erotic|erotica|lewd|fetish|uncensored|nsfw|r[\s_-]*18g?|成人向け|成人向|(?:adult|mature|explicit)[\s_-]+content)(?:$|[^\p{L}\p{N}])/iu;
const fmhyBaseline = new Set(fmhyHosts);
let fmhyAdditional = new Set();
function isFmhyHost(hostname) {
    let host = hostname.toLowerCase().replace(/\.$/u, "");
    while (host.includes(".")) {
        if (fmhyBaseline.has(host) || fmhyAdditional.has(host))
            return true;
        host = host.slice(host.indexOf(".") + 1);
    }
    return false;
}
// Classic content scripts execute at document start. Enforce the signed list
// synchronously and recheck the page as soon as new directory entries arrive.
function observeFmhyHosts(recheck) {
    const api = globalThis.browser;
    if (!api?.storage?.local)
        return;
    const apply = (hosts) => {
        if (!Array.isArray(hosts) || hosts.length > 4000)
            return;
        fmhyAdditional = new Set(hosts.filter(host => typeof host === "string" && /^[a-z0-9.-]+\.[a-z]+$/u.test(host)));
        if (fmhyAdditional.size && isFmhyHost(location.hostname || ""))
            recheck();
    };
    let changed = false;
    api.storage.onChanged?.addListener((changes, area) => {
        if (area !== "local" || !changes.fmhyAdditionalHosts)
            return;
        changed = true;
        apply(changes.fmhyAdditionalHosts.newValue);
    });
    const load = async () => {
        const value = await api.storage.local.get("fmhyAdditionalHosts");
        if (!changed)
            apply(value.fmhyAdditionalHosts);
    };
    void load().catch(() => { });
}
// Reviewed catalog titles and IMDb IDs. Keep names scoped to media sites.
// Numeric TMDB keys can collide with unrelated sites' local IDs or TV shows.
const reviewedMovie = /(?:^|[^\p{L}\p{N}])(?:(?:9|nine)[\s._+–—-]*songs|shortbus|nymphomaniac|in[\s._+-]+the[\s._+-]+realm[\s._+-]+of[\s._+-]+the[\s._+-]+senses|ai[\s._+-]+no[\s._+-]+korida|愛のコリーダ|tt(?:0411705|0367027|1937390|2382009|0074102))(?=$|[^\p{L}\p{N}])/iu;
const reviewedTmdb = /^(?:27|1378|258216|249397|5879)$/u;
const tmdbCatalog = /(?:^|\.)(?:arrowtv\.net|cinezo\.st|1waves\.gd|cno\.to|themoviedb\.org)$/iu;
const restrictedRating = /(?:^|[^\p{L}\p{N}])(?:nc[\s._-]*17|rated[\s._-]+x|x[\s._-]*rated|adults?[\s._-]+only)(?:$|[^\p{L}\p{N}])/iu;
function blockedCatalogLabel(value) {
    const decoded = contextualSearchDecode(value);
    if (reviewedMovie.test(decoded) || restrictedRating.test(decoded) || AGE_RESTRICTED_SEARCH_MARKER.test(decoded))
        return true;
    if (!MEDIA_DISCOVERY_MARKERS.test(decoded) && !CONTEXTUAL_SEARCH_MARKERS.test(decoded))
        return false;
    const evidence = normalizeAutomaticExplicitText(decoded);
    return MEDIA_DISCOVERY_MARKERS.test(evidence) || CONTEXTUAL_SEARCH_MARKERS.test(evidence);
}
function blockedCatalogUrl(url) {
    if (!/^https?:$/u.test(url.protocol) || !isFmhyHost(url.hostname))
        return false;
    const hash = url.hash.replace(/^#!?/u, "");
    const [route, params] = hash.split("?", 2);
    for (const path of [url.pathname, route]) {
        const decoded = contextualSearchDecode(path);
        if (reviewedMovie.test(decoded))
            return true;
        const id = /(?:^|\/)movies?\/(\d+)(?=[-/.]|$)/iu.exec(decoded)?.[1];
        if (id && tmdbCatalog.test(url.hostname.replace(/\.$/u, "")) && reviewedTmdb.test(id))
            return true;
        const text = /(?:^|\/)(?:movies?|films?|watch|title|details?|genres?|keywords?|collections?|discover|explore|videos?|search|tags?|browse|category|stream|play)[/._-]+(.+)/iu.exec(decoded)?.[1];
        if (text && blockedCatalogLabel(text))
            return true;
    }
    for (const fields of [url.searchParams, new URLSearchParams(params || (route.includes("=") ? route : ""))]) {
        for (const [key, value] of fields) {
            if (/^(?:title|name|movie|keyword|genre|category|filter|s|q|search|query|imdb(?:_?id)?)$/iu.test(key) && blockedCatalogLabel(value))
                return true;
            if (/^tmdb(?:_?id)?$/iu.test(key) && reviewedTmdb.test(value) && !/\b(?:tv|series)\b/iu.test(url.pathname + " " + fields.get("type")))
                return true;
        }
    }
    return false;
}
const comicSearchBoundary = "(?:^|[^\\p{L}\\p{N}])";
const comicSearchEnd = "(?:$|[^\\p{L}\\p{N}])";
const comicSearchGenres = "(?:comics?|manga|manhwa|manhua|mawha|webtoons?|doujin(?:shi)?)";
const comicSearchMarker = "(?:adults?|mature|uncensored|lewd|erotica?|explicit|smut|ecchi|nsfw|hentai|porn|r[\\s_-]*1[89]|1[89](?:\\s*\\+|[\\s_-]*plus))";
const ageSearchMarker = "(?:18\\s*\\+|18[\\s_-]*plus)";
const ageSearchMedia = "(?:videos?|vids?|photos?|pics?|images?|gifs?|clips?|comics?|manga|manhwa|manhua|webtoons?)";
const EXPLICIT_COMIC_OR_AGE_SEARCH_PATTERNS = [
    `${comicSearchBoundary}(?:${comicSearchMarker}[\\s_.-]*${comicSearchGenres}|${comicSearchGenres}[\\s_.-]*${comicSearchMarker})${comicSearchEnd}`,
    `${comicSearchBoundary}(?:${ageSearchMarker}[\\s_-]+${ageSearchMedia}|${ageSearchMedia}[\\s_-]+${ageSearchMarker})${comicSearchEnd}`
];
function containsExplicitComicOrAgeSearch(value) {
    return EXPLICIT_COMIC_OR_AGE_SEARCH_PATTERNS.some(pattern => new RegExp(pattern, "iu").test(value));
}
function contextualSearchDecode(value) {
    return normalizeExplicitVocabulary(decodeSearchQueryValue(value));
}
// Bounded aliases and concatenated blocked words; never fuzzy-match arbitrary
// substrings such as Middlesex, nudging, or an alphanumeric product identifier.
function containsExplicitSearchVariants(query) {
    return containsExplicitSearchAliases(normalizeAutomaticExplicitText(contextualSearchDecode(query)));
}
function containsContextualExplicitSearch(query, hostname = "", includeRedditShorthand = true, mediaDiscovery = false) {
    const decoded = contextualSearchDecode(query);
    // Search intent is deliberately stricter than URL/page prose. Check before
    // ordinary-phrase removal: even "18+ travel insurance" is a typed age query.
    if (AGE_RESTRICTED_SEARCH_MARKER.test(decoded))
        return true;
    // Consume only established ordinary phrases. Separate explicit intent in
    // the same query remains available to the media/alias checks.
    const evidence = normalizeAutomaticExplicitText(decoded);
    if (containsContextualExplicitMedia(evidence))
        return true;
    if (containsExplicitSearchVariants(evidence))
        return true;
    if (containsExplicitComicOrAgeSearch(evidence))
        return true;
    const normalized = evidence.replace(/3/gu, "e").replace(/0/gu, "o");
    const host = hostname.toLowerCase().replace(/\.$/u, "");
    const platform = CONTEXTUAL_SEARCH_PLATFORMS.some(domain => host === domain || host.endsWith(`.${domain}`));
    const catalog = isFmhyHost(host);
    if (catalog && (reviewedMovie.test(decoded) || restrictedRating.test(decoded)))
        return true;
    const discovery = catalog || mediaDiscovery || MEDIA_DISCOVERY_PLATFORMS.some(domain => host === domain || host.endsWith(`.${domain}`))
        || MEDIA_DISCOVERY_NAMES.test(decoded);
    if (discovery && (CONTEXTUAL_SEARCH_MARKERS.test(normalized) || MEDIA_DISCOVERY_MARKERS.test(normalized)))
        return true;
    if ((host === "itch.io" || host.endsWith(".itch.io"))
        && /(?:^|[/#])tag-adult(?:$|[/?.#])/iu.test(decoded))
        return true;
    // Bare x/xx are unsafe Reddit discovery queries, but not general keywords:
    // preserve Xbox, SpaceX, X-Men, ordinary post URLs, and in-progress typing.
    const reddit = host === "reddit.com" || host.endsWith(".reddit.com");
    if (reddit && ((includeRedditShorthand && /^\s*x{1,2}\s*$/iu.test(decoded))
        || /(?:^|[^\p{L}\p{N}])(?:(?:adult|unreviewed)[\s_-]+videos?|x{1,2}[\s_-]+(?:videos?|photos?|pics?))(?:$|[^\p{L}\p{N}])/iu.test(decoded)))
        return true;
    return (platform || CONTEXTUAL_SEARCH_NAMES.test(decoded)) && CONTEXTUAL_SEARCH_MARKERS.test(normalized);
}
function matchContextualExplicitSearchUrl(value) {
    if (searchQueries(value).some(({ query, hostname }) => containsContextualExplicitSearch(query, hostname, true, isMediaDiscoverySearchUrl(value))))
        return true;
    try {
        const url = new URL(String(value || ""));
        return ["http:", "https:"].includes(url.protocol)
            && (blockedCatalogUrl(url) || [url.pathname, url.hash.split("?", 1)[0]].some(path => containsMultilingualExplicitText(contextualSearchDecode(path))));
    }
    catch {
        return false;
    }
}
// XXX occurs in document IDs, tracking values and Roman numerals. It is only
// an explicit URL signal in actual search text, never an arbitrary URL substring.
function containsExplicitXxxSearchText(query) {
    return /(?:^|[^\p{L}\p{N}])x{3,}(?:$|[^\p{L}\p{N}]|videos?\b|vids?\b|photos?\b|pics?\b|porn\b)/iu.test(normalizeAutomaticExplicitText(contextualSearchDecode(query)));
}
function matchExplicitXxxSearchUrl(value) {
    return searchQueries(value).some(({ query }) => containsExplicitXxxSearchText(query));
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
  let catalog = isFmhyHost(currentHost);
  const catalogCard = 'article, li, figure, .movie-card, .film-poster, .film_list-wrap .flw-item, .swiper-slide, [data-movie-id], [data-testid="movie-card"]';
  const explicitRating = value => /^(?:x{1,3}|r18\+?)$/iu.test(String(value || '').trim());
  const catalogLink = link => {
    if (!catalog || !link.href) return false;
    try { return blockedCatalogUrl(new URL(link.href, location.href)); } catch { return false; }
  };
  const classifyExplicitTitle = value => {
    const text = String(value || '').normalize('NFKC').replace(/[\u200b-\u200d\ufeff]/g, '');
    if (catalog && reviewedMovie.test(text)) return true;
    if (containsContextualExplicitMedia(text)) return true;
    if (/(?:^|[^\p{L}\p{N}])(?:r[\s_.-]*34|rule[\s_.-]*34|p[\s_.-]*[o0][\s_.-]*r[\s_.-]*n|s[\s_.-]*3[\s_.-]*x|nud(?:s|3s?)?|(?:s[e3]x|nud(?:s|[e3]s?)?|p[o0]rn|r34|nsfw){2,})(?:$|[^\p{L}\p{N}]|videos?\b|photos?\b|pics?\b)/iu.test(text)) return true;
    // Catalog titles use XXX without a following word such as "videos".
    // Match the title token on every host, not arbitrary URL/identifier substrings.
    const titleMarkers = text.replace(/\b(?:chapter|volume|section|book|part|act|super bowl)\s+x{3,}\b/giu, '');
    if (/(?:^|[^\p{L}\p{N}])x{3,}(?:$|[^\p{L}\p{N}])/iu.test(titleMarkers)) return true;
    return /(?:^|[^a-z0-9])(?:porn(?:ography|ographic)?|p0rn|hentai|nsfw|gonewild|onlyfans|fansly|blowjob|cumshot)(?:$|[^a-z0-9])|\b(?:nude|naked|sex|xxx)\s+(?:videos?|photos?|tapes?)\b/i.test(text)
      || (isContextualPlatform && /(?:^|[^\p{L}\p{N}])(?:sex|sexual|nude|nudes|nudity|naked|erotic|erotica|lewd|fetish|uncensored|r[\s_-]*18g?|18\s*\+|成人向け|成人向|(?:adult|mature|explicit)[\s_-]+content)(?:$|[^\p{L}\p{N}])/iu.test(text));
  };
  // Compare the current text every time so recycled cards are reclassified.
  // Weak keys release detached cards; only cache short inputs.
  let titleClassifications = new WeakMap();
  const explicitTitle = (value, element, field) => {
    const text = String(value || '');
    if (!text.trim()) return false;
    if (catalog && field === 'direct' && (element.matches('h1, h2, h3, h4, a, button, [role="link"], [role="button"], [class*="title" i], [class*="genre" i], [class*="rating" i]')
      || element.closest(catalogCard))) field = 'catalogText';
    const cached = element && titleClassifications.get(element);
    if (cached?.[field]?.text === text) return cached[field].result;
    const result = classifyExplicitTitle(text) || (catalog && field !== 'direct' && text.length <= 700 && blockedCatalogLabel(text));
    if (element && text.length <= 700) {
      const entries = cached || Object.create(null);
      entries[field] = { text, result };
      titleClassifications.set(element, entries);
    }
    return result;
  };
  const explicitDetailPage = () => {
    if (isReviewedExplicitPrintProductUrl(location.href)) return true;
    if (catalogLink(location)) return true;
    const heading = [
      document.querySelector('h1')?.textContent,
      document.querySelector('meta[property="og:title"]')?.getAttribute('content'),
      document.title
    ].filter(Boolean).join(' ');
    if (catalog) {
      const rating = document.querySelector('meta[itemprop="contentRating"], meta[property="og:rating"]')?.content || '';
      if (blockedCatalogLabel(heading) || explicitRating(rating) || blockedCatalogLabel(rating)) return true;
    }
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
    if (catalog) {
      // Keep separate play/poster controls together without hiding adjacent tiles.
      const card = label.closest(catalogCard);
      if (card && card.querySelectorAll('img, video').length <= 2) return card;
      const anchor = label.closest('a, [role="link"]');
      if (anchor) return anchor;
    }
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
      if (media.length > (catalog ? 1 : 4)) break;
      if (media.length || node.matches('img, video, picture')) return node;
    }
    return label.closest('a, button, [role="link"], [role="button"]') || label;
  };
  const scan = (scopes = roots) => {
    if (!document.documentElement) return;
    observe(document);
    if (explicitDetailPage()) {
      if (catalog) conceal(document.documentElement);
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
        if (catalogLink(link) || isReviewedExplicitPrintProductUrl(link.href) || (label.length <= 700 && explicitTitle(label, link, 'link'))) conceal(mediaContainer(link));
      }
      for (const element of elements) {
        if (element.shadowRoot) { observe(element.shadowRoot); scanRoots.add(element.shadowRoot); }
        if (element.closest('[data-vigil-explicit-media="blocked"]')) {
          if (element.getAttribute('data-vigil-explicit-media') === 'blocked') conceal(element);
          continue;
        }
        if (element.matches('script, style, textarea, input, [contenteditable="true"]') || element.closest('script, style, [contenteditable="true"]')) continue;
        const label = [element.getAttribute('alt'), element.getAttribute('title'), element.getAttribute('aria-label'), element.getAttribute('data-title'),
          catalog && element.getAttribute('data-rating'), catalog && element.getAttribute('data-original-title')].filter(Boolean).join(' ');
        // Short direct text catches catalog labels even if they use plain divs.
        let directText = '';
        for (const node of element.childNodes) if (node.nodeType === 3) directText += ' ' + node.textContent;
        directText = directText.trim();
        if ((catalog && (explicitRating(element.getAttribute('data-rating')) || element.matches('[data-adult="true"], [data-nsfw="true"]')
            || (element.matches('h2, h3, h4, [class*="title" i]') && element.textContent.length <= 180 && explicitTitle(element.textContent, element, 'heading'))))
            || explicitTitle(label, element, 'label') || (directText.length <= 180 && explicitTitle(directText, element, 'direct'))) {
          const target = mediaContainer(element);
          if (target !== element || element.matches('img, video, a, button, [role="link"], [role="button"]') || element.querySelector('img, video, picture') || ((catalog || isMixedPlatform) && !element.matches('main, nav, body, html'))) conceal(target);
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
      observer.observe(root, {subtree:true, childList:true, characterData:true, attributes:true, attributeFilter:['alt','title','aria-label','data-title','data-original-title','content','data-testid','data-nsfw','data-adult','data-rating','data-x-restrict','author','data-author','author-name','href','class','aria-labelledby','name','value','aria-checked','checked','style']});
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
    } else if (catalog || isX || isMixedPlatform) scan();
    for (const element of event.composedPath()) {
      if (!(element instanceof HTMLElement)) continue;
      if (element.matches('a[href], [role="link"]')) {
        const container = mediaContainer(element);
        const label = describe(container);
        if (catalogLink(element) || isReviewedExplicitPrintProductUrl(element.href) || explicitTitle(describe(element)) || (label.length <= 700 && explicitTitle(label))) {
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
  observeFmhyHosts(() => {
    if (catalog) return;
    catalog = true;
    titleClassifications = new WeakMap();
    reportHealth();
  });
  setInterval(reportHealth, 1500);
  reportHealth();
})();
