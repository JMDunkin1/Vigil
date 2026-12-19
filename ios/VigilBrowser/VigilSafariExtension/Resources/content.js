(() => {
  "use strict";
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


// Exact reported destinations and the outbound links visible in the results.
const reportedLinkRoutes = [
    ["reddit.com", /^\/(?:r\/motorsportsreplays\/)?comments\/1kh7n1g(?:\/|$)/iu],
    ["redd.it", /^\/1kh7n1g(?:\/|$)/iu],
    ["justpaste.it", /^\/jarvisx(?:\/|$)/iu],
    ["gofile.io", /^\/d\/fvWOq3(?:\/|$)/u],
    ["link-center.net", /^\/196350\/adx(?:\/|$)/iu],
    ["direct-link.net", /^\/196350\/arx(?:\/|$)/iu]
];
/** Shared by the native policy and the generated browser guards. */
function matchSemanticExplicitUrl(value) {
    let url;
    try {
        url = value instanceof URL ? value : new URL(String(value || ""));
    }
    catch {
        return null;
    }
    if (!/^https?:$/u.test(url.protocol))
        return null;
    if (isReviewedExplicitPrintProductUrl(url.href))
        return { component: "path", term: "reviewed-explicit-print", normalizedText: url.pathname };
    const strong = new Set([
        ...EXPLICIT_SEARCH_KEYWORD_TERMS,
        "porn", "porno", "pornography", "pornographic", "p0rn", "p0rno", "p0rnography", "hentai", "h3ntai", "nhentai", "nsfw",
        "rule34", "sexcam", "sexcams", "camsex", "sextape", "sextapes",
        "futanari", "erotica", "pornhub", "xvideos", "xnxx", "redgifs"
    ]);
    const media = new Set([
        "video", "videos", "vid", "vids", "photo", "photos", "photograph", "photographs", "pic", "pics", "image", "images",
        "gif", "gifs", "print", "prints", "poster", "posters", "pinup", "pinups", "calendar", "calendars", "cam", "cams", "comic", "comics", "manga", "manhwa", "manhua",
        "webtoon", "webtoons", "doujin", "doujinshi", "novel", "novels", "art", "gallery", "galleries"
    ]);
    const weak = new Set(["adult", "adults", "mature", "uncensored", "lewd", "erotic", "nude", "nudes", "naked", "sex", "sexual", "xxx", "r18", "18plus"]);
    const comics = new Set(["comic", "comics", "manga", "manhwa", "manhua", "webtoon", "webtoons", "doujin", "doujinshi"]);
    const catalog = new Set(["genre", "genres", "category", "categories", "tag", "tags", "catalog", "browse"]);
    function decode(text) {
        let output = text;
        for (let attempt = 0; attempt < 3; attempt += 1) {
            try {
                const next = decodeURIComponent(output);
                if (next === output)
                    break;
                output = next;
            }
            catch {
                // An unrelated malformed escape must not hide valid encoded words.
                const next = output.replace(/(?:%[0-9a-f]{2})+/giu, run => {
                    try {
                        return decodeURIComponent(run);
                    }
                    catch {
                        return run.replace(/%([0-9a-f]{2})/giu, (_match, hex) => String.fromCharCode(Number.parseInt(hex, 16)));
                    }
                });
                if (next === output)
                    break;
                output = next;
            }
        }
        return output;
    }
    const host = url.hostname.toLowerCase().replace(/\.$/u, "");
    const path = decode(url.pathname);
    if (reportedLinkRoutes.some(([domain, route]) => (host === domain || host.endsWith(`.${domain}`)) && route.test(path))) {
        return { component: "path", term: "reported-link", normalizedText: path };
    }
    // Browser URL objects expose IDNs as punycode. Decode one bounded DNS label
    // before evaluating words; never scan the arbitrary xn-- payload as prose.
    function unicodeLabel(label) {
        if (!label.startsWith("xn--"))
            return label;
        const input = label.slice(4);
        if (input.length > 63)
            return label;
        const delimiter = input.lastIndexOf("-");
        const output = delimiter < 0 ? [] : [...input.slice(0, delimiter)].map(c => c.codePointAt(0));
        let position = delimiter < 0 ? 0 : delimiter + 1;
        let n = 128;
        let index = 0;
        let bias = 72;
        while (position < input.length && output.length < 128) {
            const previous = index;
            let weight = 1;
            for (let k = 36;; k += 36) {
                if (position >= input.length)
                    return label;
                const code = input.charCodeAt(position++);
                const digit = code >= 48 && code <= 57 ? code - 22
                    : code >= 65 && code <= 90 ? code - 65 : code >= 97 && code <= 122 ? code - 97 : 36;
                if (digit >= 36 || index + digit * weight > Number.MAX_SAFE_INTEGER)
                    return label;
                index += digit * weight;
                const threshold = k <= bias ? 1 : k >= bias + 26 ? 26 : k - bias;
                if (digit < threshold)
                    break;
                weight *= 36 - threshold;
                if (!Number.isSafeInteger(weight))
                    return label;
            }
            const count = output.length + 1;
            let delta = Math.floor((index - previous) / (previous === 0 ? 700 : 2));
            delta += Math.floor(delta / count);
            let k = 0;
            while (delta > 455) {
                delta = Math.floor(delta / 35);
                k += 36;
            }
            bias = k + Math.floor(36 * delta / (delta + 38));
            n += Math.floor(index / count);
            index %= count;
            if (n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff))
                return label;
            output.splice(index++, 0, n);
        }
        try {
            return String.fromCodePoint(...output);
        }
        catch {
            return label;
        }
    }
    function normalize(text) {
        // Fold known lookalike vocabulary without partially transliterating real
        // Cyrillic words before the multilingual matcher can recognize them.
        return normalizeExplicitVocabulary(decode(text)).toLowerCase();
    }
    function words(text) {
        // Long undelimited identifiers are metadata, not natural-language slugs.
        if (/^[a-z\d_-]{24,}$/iu.test(text) && !/[-_]/u.test(text) && /\d/u.test(text))
            return [];
        if (/^[a-f\d]{16,}$/iu.test(text) || /^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/iu.test(text))
            return [];
        return normalizeAutomaticExplicitText(normalize(text)).toLowerCase().match(/[\p{L}\p{N}]+/gu) || [];
    }
    function classify(text, previousRoute = "", hostname = false) {
        if (containsMultilingualExplicitText(normalizeAutomaticExplicitText(normalize(text))))
            return "explicit-media";
        const tokens = words(/^(?:chapter|book|section|volume|part|appendix)$/u.test(previousRoute) ? `${previousRoute} ${text}` : text);
        if (!tokens.length)
            return "";
        const explicit = tokens.find(token => strong.has(token));
        if (explicit)
            return explicit;
        const compact = tokens.join("");
        if (/^(?!rule34\d)(?:p[o0]rn|h[e3]ntai|nsfw|rule34)(?:hub|tube|world|land|zone|site|sites|read|reader|live|free|hd|vr|4k|\d{1,3}|videos?|photos?|pics?|gifs?|comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?)?$/u.test(compact))
            return compact;
        if (/^(?:free|best|my|the|all|hd|new|daily|live|watch|read|anime|manga|comic|comics|webtoon|3d|vr|4k)(?:porn|hentai|nsfw)$/u.test(compact))
            return compact;
        // X runs only mean explicit content as a deliberate domain label or with
        // media/catalog context. Embedded axxxb IDs and Chapter XXX are untouched.
        if (hostname && /^x{3,}$/u.test(compact))
            return "xxx";
        const mediaAlternatives = "(?:videos?|vids?|photos?|photographs?|pics?|images?|gifs?|prints?|posters?|pin[\\s_-]?ups?|calendars?|cams?|comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?|novels?|art|galler(?:y|ies))";
        const markerAlternatives = "(?:adults?|mature|uncensored|lewd|erotic|nudes?|naked|sex(?:ual)?|x{3,}|r18|18plus)";
        const compound = new RegExp(`^(?:${markerAlternatives}${mediaAlternatives}|${mediaAlternatives}${markerAlternatives})$`, "u");
        const compoundToken = tokens.find(token => compound.test(token));
        if (compoundToken)
            return compoundToken;
        // R34 also names an ordinary Nissan chassis. Only comic/catalog context
        // supplies an explicit meaning; car photos and videos remain ordinary.
        if (tokens.some(token => /^r34(?:comics?|manga|manhwa|manhua|webtoons?|doujin(?:shi)?)$/u.test(token))
            || (tokens.includes("r34") && (tokens.some(token => comics.has(token)) || catalog.has(previousRoute))))
            return "r34";
        // A Roman chapter label remains ordinary even when its next route is a
        // gallery. An unrelated medical/research word cannot excuse nude media.
        if (/^(?:chapter|book|section|volume|part|appendix)$/u.test(previousRoute) && /^x{3,}$/u.test(text))
            return "";
        const marker = tokens.find((token, index) => (weak.has(token) || /^x{3,}$/u.test(token))
            && !(token === "uncensored" && tokens[index + 1] === "interview"))
            || (/(?:^|[^\p{L}\p{N}])18\+(?=$|[^\p{L}\p{N}])/u.test(text) ? "18plus" : "");
        return marker && (tokens.some(token => media.has(token)) || catalog.has(previousRoute)) ? marker : "";
    }
    const labels = url.hostname.toLowerCase().replace(/\.$/u, "").split(".");
    if (["xxx", "porn"].includes(labels.at(-1) || "")) {
        return { component: "hostname", term: labels.at(-1), normalizedText: url.hostname };
    }
    const hostLabels = labels.slice(0, -1).map(label => normalize(unicodeLabel(label)));
    for (const [index, normalizedText] of hostLabels.entries()) {
        const term = classify(normalizedText, "", true);
        if (term)
            return { component: "hostname", term, normalizedText };
        if (weak.has(normalizedText) && media.has(hostLabels[index + 1] || "")) {
            return { component: "hostname", term: normalizedText, normalizedText: `${normalizedText}.${hostLabels[index + 1]}` };
        }
    }
    // Query values, fragments, credentials, ports and deep path identifiers are
    // deliberately excluded. Existing explicit search/custom rules handle them.
    const segments = url.pathname.split(/\/+/u, 6).filter(Boolean).slice(0, 4);
    // Directory separators can delimit the same established ordinary phrase as
    // hyphens. Qualify only that phrase and retain any separate explicit words.
    const routeText = segments.map(segment => normalizeAutomaticExplicitText(normalize(segment.slice(0, 512)))).join(" ");
    const qualifiedRouteText = normalizeAutomaticExplicitText(routeText);
    if (containsExplicitPrintMedia(routeText))
        return { component: "path", term: "explicit-print", normalizedText: routeText };
    if (qualifiedRouteText !== routeText) {
        const catalogRoute = segments.map(segment => normalize(segment)).find(segment => catalog.has(segment)) || "";
        const term = classify(qualifiedRouteText, catalogRoute);
        return term ? { component: "path", term, normalizedText: qualifiedRouteText } : null;
    }
    for (let i = 0; i < segments.length; i += 1) {
        const normalizedText = normalize(segments[i].slice(0, 512));
        const previousRoute = i ? normalize(segments[i - 1]) : "";
        const term = classify(normalizedText, previousRoute);
        if (term)
            return { component: "path", term, normalizedText };
        const romanChapter = /^x{3,}$/u.test(normalizedText) && /^(?:chapter|book|section|volume|part|appendix)$/u.test(previousRoute);
        if (!romanChapter && (weak.has(normalizedText) || /^x{3,}$/u.test(normalizedText) || /^18\+$/u.test(normalizedText)
            || (normalizedText === "r34" && comics.has(normalize(segments[i + 1] || ""))))
            && i + 1 < segments.length && words(segments[i + 1]).some(token => media.has(token))) {
            return { component: "path", term: normalizedText, normalizedText };
        }
    }
    return null;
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
// BEGIN GENERATED BLOCK DIAGNOSTICS
const BLOCK_REFERENCE_KINDS = {
    "adult-blocklist": "ADULT", allowlist: "ALLOW", "app-lock": "APP",
    baseline: "BASE", "browser-control": "BROWSER", "browser-protection": "CONNECTION",
    "content-filter": "FILTER", "explicit-content": "CONTENT", integrity: "INTEGRITY",
    limit: "LIMIT", "url-pattern": "URL", focus: "FOCUS", lock: "LOCK",
    "search-break": "BREAK", https: "HTTPS", "filter-unavailable": "UNAVAILABLE"
};
// A readable screenshot reference, never an authorization token. Full context
// remains in the page's diagnostic metadata rather than its visible message.
function blockPageDiagnostic(input) {
    const source = input.source.toUpperCase().replace(/[^A-Z0-9]/gu, "").slice(0, 12) || "UNKNOWN";
    const kind = input.kind.toLowerCase().trim().slice(0, 80) || "rule";
    const diagnostic = {
        schema: 1,
        source,
        kind,
        target: String(input.target || "").slice(0, 2048),
        policyId: String(input.policyId || "").slice(0, 240),
        until: String(input.until || "").slice(0, 80),
        detail: String(input.detail || "").slice(0, 2048)
    };
    const identity = JSON.stringify([source, kind, diagnostic.target, diagnostic.policyId, diagnostic.until]);
    let hash = 0x811c9dc5;
    for (let index = 0; index < identity.length; index++) {
        hash = Math.imul(hash ^ identity.charCodeAt(index), 0x01000193) >>> 0;
    }
    return {
        ...diagnostic,
        reference: `V1-${source}-${BLOCK_REFERENCE_KINDS[kind] || "RULE"}-${hash.toString(16).padStart(8, "0").toUpperCase()}`
    };
}
// END GENERATED BLOCK DIAGNOSTICS
  const nativeApplication = "tech.caseline.vigil.browser";
  const rulesSchemaVersion = 2;
  const normalizedHost = value => String(value || "").toLowerCase().replace(/\.+$/, "");
  const decodePercentRuns = value => String(value || "").replace(/(?:%[0-9a-f]{2})+/gi, run => {
    try { return decodeURIComponent(run); }
    catch {
      return run.replace(/%([0-9a-f]{2})/gi, (_match, hex) => String.fromCharCode(Number.parseInt(hex, 16)));
    }
  });
  const decodedCandidates = value => {
    const candidates = [String(value || "").toLowerCase()];
    let decoded = candidates[0];
    for (let attempt = 0; attempt < 3; attempt += 1) {
      const next = decodePercentRuns(decoded);
      if (next === decoded) break;
      decoded = next.toLowerCase();
      candidates.push(decoded);
    }
    return [...new Set(candidates)];
  };
  const rulesCacheKey = `lastKnownRules:${normalizedHost(location.hostname)}`;
  const bootstrapRules = {
    schemaVersion: rulesSchemaVersion,
    blockedHosts: [],
    blockedURLFragments: [],
    blockedSearchTerms: [
      "porn", "porno", "prno", "p0rn", "xxx", "nsfw", "hentai", "rule34", "gonewild",
      "onlyfans", "fansly", "chaturbate", "stripchat", "cam4", "redtube",
      "youporn", "spankbang", "xvideos", "xnxx", "xhamster", "18+",
      "18%2b", "18plus", "18-plus"
    ],
    safeSearchEnabled: true,
    blockedDomain: "",
    filterUnavailable: false
  };
  let rules = null;
  let rulesSettled = false;
  let preflightHandled = false;
  let blockSurfaceActive = false;
  let blockGuard = null;
  let renderBlockSurface = null;
  const blankEscapeURL = "about:blank";
  const historyBridgeVersion = "main-v1";
  const historyBridgeNavigationEvent = "vigil-history-navigation";
  const historyBridgeReadyEvent = "vigil-history-bridge-ready";
  const NavigationConstructor = globalThis.Navigation;
  const navigationEvents = (
    typeof NavigationConstructor === "function"
    && globalThis.navigation instanceof NavigationConstructor
    && typeof globalThis.navigation.addEventListener === "function"
  ) ? globalThis.navigation : null;
  let historyBridgeReady = Boolean(navigationEvents);
  let restoringURL = "";
  let lastKnownAllowedURL = blankEscapeURL;
  let observedLocation = location.href;
  const automaticSearchTerms = new Set([...bootstrapRules.blockedSearchTerms, ...ADDITIONAL_EXPLICIT_SEARCH_TERMS]);
  const searchRoutePattern = SEARCH_ROUTE_CONTEXT_PATTERN;
  const protectedSearchParameter = isProtectedSearchParameter;
  const searchDescriptorPattern = /(?:^|[-_\s])(?:search|query|keyword)(?:$|[-_\s])/i;
  const personExposureMarkers = new Set([
    "leak", "leaks", "leaked", "leakd", "lek", "leks",
    "nud", "nuds", "nude", "nudes", "nued", "naked", "topless"
  ]);
  const personIntimateContext = new Set([
    "explicit", "fansly", "intimate", "nsfw", "nude", "nudes", "naked",
    "onlyfans", "porn", "porno", "sex", "sextape", "topless", "xxx"
  ]);
  const personLeakContext = new Set([
    "air", "api", "app", "apps", "classified", "code", "command", "court",
    "data", "database", "document", "documents", "email", "emails", "episode",
    "episodes", "fc", "film", "films", "game", "games", "gas", "government",
    "guide", "iphone", "javascript", "memory", "movie", "movies", "news", "oil",
    "papers", "password", "passwords", "phone", "pipeline", "pixel", "product",
    "products", "release", "releases", "report", "reports", "roof", "roster",
    "rumor", "rumors", "samsung", "security", "software", "source", "sources",
    "spec", "specs", "team", "transfer", "transfers", "tutorial", "tv", "water"
  ]);
  const personNudeContext = new Set([
    "eye", "eyes", "cake", "cakes",
    "truck", "trucks", "coffee", "paint", "roof", "roofs", "wire", "wires", "cable", "cables",
    "stock", "stocks", "option", "options", "selling", "finance", "financial", "health", "education",
    "anatomy", "animal", "animals", "art", "arts", "artwork", "artworks", "beach", "beaches",
    "beige", "color", "colors", "colour", "colours", "drawing", "drawings", "fabric", "fashion",
    "figure", "figures", "lipstick", "makeup", "medical", "mice", "model", "models", "mole",
    "mouse", "museum", "museums", "painting", "paintings", "palette", "photography", "rat", "rats",
    "reference", "references", "sculpture", "sculptures", "shade", "shades", "statue", "statues",
    "studies", "study"
  ]);
  const personNameFillerWords = new Set([
    "a", "an", "and", "at", "for", "from", "in", "of", "on", "or", "the", "to", "with"
  ]);

  const hostMatches = (host, blocked) => {
    const normalizedBlocked = normalizedHost(blocked);
    return Boolean(normalizedBlocked && (host === normalizedBlocked || host.endsWith(`.${normalizedBlocked}`)));
  };
  const searchText = url => searchQueries(url.href).map(({ query }) => query);
  const explicitPersonSearchText = value => {
    const tokens = normalizeAutomaticExplicitText(decodedCandidates(value).at(-1)?.replace(/\+/g, " ") || "")
      .match(/[\p{L}\p{M}][\p{L}\p{M}'’.-]*/gu)
      ?.map(token => token.replace(/^[^\p{L}\p{M}]+|[^\p{L}\p{M}]+$/gu, "").toLowerCase())
      .filter(Boolean) || [];
    if (tokens.length < 2) return false;
    const markerIndex = tokens.findIndex(token => personExposureMarkers.has(token));
    if (markerIndex < 0) return false;
    const marker = tokens[markerIndex];
    const ordinaryContext = ["leak", "leaks", "leaked", "leakd", "lek", "leks"].includes(marker)
      ? personLeakContext
      : personNudeContext;
    if (tokens.some((token, index) => index !== markerIndex && personIntimateContext.has(token))) return true;
    if (tokens.some(token => ordinaryContext.has(token))) return false;
    const structuralName = tokens.filter((token, index) => (
      index !== markerIndex && !personNameFillerWords.has(token)
    ));
    return structuralName.length >= 2 && structuralName.length <= 4
      && structuralName.every(token => token.length >= 2);
  };
  const blockedSearchText = (value, activeRules = rules, hostname = location.hostname, mediaDiscovery = isMediaDiscoverySearchUrl(location.href)) => Boolean(activeRules
    && ((activeRules.blockedSearchTerms || []).some(term => (
      !automaticSearchTerms.has(String(term).toLowerCase())
        && decodedCandidates(value).join(" ").includes(String(term).toLowerCase())
    )) || containsExplicitSearchKeyword(value) || containsExplicitXxxSearchText(value)
      || explicitPersonSearchText(value) || containsContextualExplicitSearch(value, hostname, true, mediaDiscovery)
      || containsExplicitSearchAliases(value) || containsContextualExplicitMedia(value)));
  const decision = (raw, activeRules = rules) => {
    if (!activeRules) return { allowed: false, reason: "Vigil filter rules are unavailable" };
    if (activeRules.filterUnavailable) return { allowed: false, reason: "Vigil's content filter failed its integrity check" };
    let url;
    try { url = new URL(raw, location.href); } catch { return { allowed: false, reason: "Invalid address" }; }
    if (url.protocol !== "https:") return { allowed: false, reason: "Vigil requires HTTPS" };
    const host = normalizedHost(url.hostname);
    if (activeRules.blockedDomain && hostMatches(host, activeRules.blockedDomain)) return { allowed: false, reason: "Website blocked by Vigil" };
    if ((activeRules.blockedHosts || []).some(value => hostMatches(host, value))) return { allowed: false, reason: "Website blocked by Vigil" };
    const absoluteCandidates = decodedCandidates(url.href);
    if ((activeRules.blockedURLFragments || []).some(value => (
      absoluteCandidates.some(candidate => candidate.includes(String(value).toLowerCase()))
    ))) return { allowed: false, reason: "Page blocked by Vigil" };
    if (matchSemanticExplicitUrl(url)) return { allowed: false, reason: "Page blocked by Vigil" };
    const terms = searchText(url);
    if (terms.some(value => blockedSearchText(value, activeRules, host, isMediaDiscoverySearchUrl(url.href)))) return { allowed: false, reason: "Search blocked by Vigil" };
    if (activeRules.safeSearchEnabled) {
      let key = null, value = null;
      if (host === "google.com" || host.endsWith(".google.com")) { key = "safe"; value = "active"; }
      else if (host === "bing.com" || host.endsWith(".bing.com")) { key = "adlt"; value = "strict"; }
      else if (host === "duckduckgo.com" || host.endsWith(".duckduckgo.com")) { key = "kp"; value = "1"; }
      const matchingSafeSearchEntries = key
        ? [...url.searchParams].filter(([name]) => name.toLowerCase() === key)
        : [];
      if (key && (
        matchingSafeSearchEntries.length !== 1
        || matchingSafeSearchEntries[0][0] !== key
        || matchingSafeSearchEntries[0][1] !== value
      )) {
        for (const name of new Set(matchingSafeSearchEntries.map(([entryName]) => entryName))) {
          url.searchParams.delete(name);
        }
        url.searchParams.append(key, value);
        return { allowed: true, redirect: url.href };
      }
    }
    return { allowed: true, redirect: null };
  };

  const allowedEscapeURL = raw => {
    const result = decision(raw);
    if (!result.allowed) return blankEscapeURL;
    return result.redirect || new URL(raw, location.href).href;
  };
  const currentAllowedEscapeURL = () => {
    const current = allowedEscapeURL(location.href);
    return current === blankEscapeURL ? lastKnownAllowedURL : current;
  };

  const restoreAllowedPage = raw => {
    let target;
    try { target = new URL(raw, location.href); }
    catch {
      restoringURL = blankEscapeURL;
      location.replace(blankEscapeURL);
      return;
    }
    restoringURL = target.href;
    try {
      const current = new URL(location.href);
      if (target.origin === current.origin && typeof location.reload === "function") {
        history.replaceState(history.state, "", target.href);
        location.reload();
        return;
      }
    } catch {}
    location.replace(target.href);
  };

  const ensureDocumentRoot = () => {
    if (document.documentElement) return document.documentElement;
    try {
      const replacement = document.createElement("html");
      if (typeof document.append === "function") document.append(replacement);
      if (document.documentElement !== replacement && typeof document.replaceChildren === "function") {
        document.replaceChildren(replacement);
      }
      return document.documentElement === replacement ? replacement : null;
    } catch {
      return null;
    }
  };

  const concealPendingPage = () => {
    const root = ensureDocumentRoot();
    root?.style?.setProperty?.("display", "none", "important");
  };

  const armBlockGuard = () => {
    blockGuard?.disconnect?.();
    blockGuard = null;
    const Observer = globalThis.MutationObserver;
    if ((rulesSettled && !blockSurfaceActive) || typeof Observer !== "function") return;
    blockGuard = new Observer(() => {
      blockGuard?.disconnect?.();
      blockGuard = null;
      try {
        if (blockSurfaceActive) renderBlockSurface?.();
        else if (!rulesSettled) concealPendingPage();
      } catch {
        document.documentElement?.style?.setProperty?.("display", "none", "important");
      } finally {
        if (!blockGuard && (!rulesSettled || blockSurfaceActive)) armBlockGuard();
      }
    });
    try {
      blockGuard.observe(document, {
        attributes: true,
        characterData: true,
        childList: true,
        subtree: true
      });
    } catch {
      blockGuard = null;
    }
  };

  const cover = (reason, escapeURL = blankEscapeURL) => {
    const escapeTarget = escapeURL === blankEscapeURL ? blankEscapeURL : allowedEscapeURL(escapeURL);
    document.documentElement?.style?.setProperty?.("display", "none", "important");
    const diagnostic = blockPageDiagnostic({
      source: "IOS", kind: /HTTPS/u.test(reason) ? "https"
        : /unavailable|integrity/u.test(reason) ? "filter-unavailable"
        : /Search/u.test(reason) ? "explicit-content" : "content-filter",
      target: location.href, detail: reason
    });
    renderBlockSurface = () => {
      blockSurfaceActive = true;
      const root = ensureDocumentRoot();
      if (!root) {
        armBlockGuard();
        return;
      }
      for (const attribute of Array.from(root.attributes || [])) root.removeAttribute?.(attribute.name);
      root.removeAttribute?.("style");
      root.hidden = false;
      root.inert = false;
      root.style?.removeProperty?.("visibility");
      root.style?.removeProperty?.("display");
      root.replaceChildren();
      root.dataset.vigilBlockPage = "1";
      const style = document.createElement("style");
      style.textContent = `
/* BEGIN GENERATED PROTECTION APPEARANCE */

/* Vigil's protection palette matches the main app's dark appearance. */
:root, :host {
  color-scheme: dark;
  --paper: #181a1c;
  --paper-2: #141618;
  --surface: #202225;
  --surface-strong: #292b2e;
  --ink: #e7e8ea;
  --muted: #9c9fa5;
  --line: #303236;
  --line-strong: #484b51;
  --primary: #365b41;
  --primary-strong: #2c4d35;
  --accent: #8db39a;
  --accent-soft: rgba(141, 179, 154, .12);
  --focus: rgba(141, 179, 154, .28);
  --font-body: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
  --font-display: var(--font-body);
  -webkit-text-size-adjust: 100%;
  background: var(--paper);
  color: var(--ink);
  font-family: var(--font-body);
}

* { box-sizing: border-box; }
[hidden] { display: none !important; }
body {
  margin: 0;
  min-height: 100vh;
  min-height: 100svh;
  display: grid;
  place-items: center;
  padding: max(40px, env(safe-area-inset-top)) max(24px, env(safe-area-inset-right)) max(40px, env(safe-area-inset-bottom)) max(24px, env(safe-area-inset-left));
  background:
    radial-gradient(circle at 78% -8%, rgba(141, 179, 154, .06), transparent 34rem),
    linear-gradient(180deg, var(--paper), var(--paper-2));
}
main { width: min(560px, 100%); }
.brand-lockup { display: flex; align-items: center; gap: 12px; margin-bottom: 36px; }
.brand-mark { display: block; width: 44px; height: 44px; flex: 0 0 auto; background: url("icons/icon-128.png") center / contain no-repeat; }
.eyebrow { margin: 0; color: var(--accent); font-size: .72rem; font-weight: 750; letter-spacing: .13em; text-transform: uppercase; }
h1 {
  max-width: 16ch;
  margin: 0;
  font-family: var(--font-display);
  font-size: clamp(2.5rem, 5vw, 3.75rem);
  font-weight: 500;
  line-height: 1.12;
  letter-spacing: -.025em;
  overflow-wrap: anywhere;
  text-wrap: balance;
}
.message, .reason {
  max-width: 46ch;
  margin: 22px 0 0;
  color: var(--muted);
  font-size: 1rem;
  line-height: 1.65;
  overflow-wrap: anywhere;
}
.escape-actions { margin-top: 32px; padding-top: 24px; border-top: 1px solid var(--line); }
.escape-actions a, .escape-actions button {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 24px;
  min-height: 48px;
  padding: 12px 20px;
  border: 1px solid transparent;
  border-radius: 9px;
  background: var(--primary);
  color: #ffffff;
  font-family: var(--font-body);
  cursor: pointer;
  font-size: .94rem;
  font-weight: 700;
  line-height: 1.4;
  text-decoration: none;
  transition: background .15s ease, transform .15s ease;
}
.escape-actions a:hover, .escape-actions button:hover { background: var(--primary-strong); }
.escape-actions a:active, .escape-actions button:active { transform: translateY(1px); }
.escape-actions a:focus-visible, .escape-actions button:focus-visible { outline: 2px solid var(--accent); outline-offset: 4px; }
strong { color: var(--ink); }
@media (max-width: 520px) {
  .brand-lockup { margin-bottom: 28px; }
  .escape-actions a, .escape-actions button { width: 100%; justify-content: space-between; }
}
@media (prefers-reduced-motion: reduce) {
  .escape-actions a, .escape-actions button { transition: none; }
}

/* Quiet rejection pages. The diagnostic reference stays readable in screenshots. */
body[data-vigil-block-page="1"] {
  background: var(--paper);
  text-align: center;
}
body[data-vigil-block-page="1"] main { width: min(400px, 100%); }
body[data-vigil-block-page="1"] h1 {
  max-width: none;
  color: #c1c4c8;
  font-size: clamp(1.5rem, 3vw, 2rem);
  font-weight: 400;
  line-height: 1.25;
  letter-spacing: -.025em;
}
body[data-vigil-block-page="1"] .escape-actions { margin-top: 8px; padding: 0; border: 0; }
body[data-vigil-block-page="1"] .escape-actions :is(a, button) {
  min-width: 44px;
  min-height: 44px;
  width: auto;
  padding: 8px 12px;
  border: 0;
  border-radius: 4px;
  background: transparent;
  color: var(--accent);
  font-size: .75rem;
  font-weight: 400;
  line-height: 1.4;
  justify-content: center;
}
body[data-vigil-block-page="1"] .escape-actions :is(a, button):hover { background: transparent; text-decoration: underline; }
body[data-vigil-block-page="1"] .message { margin: 16px auto 0; font-size: .75rem; line-height: 1.5; }
.block-reference {
  position: fixed;
  right: max(16px, env(safe-area-inset-right));
  bottom: max(12px, env(safe-area-inset-bottom));
  max-width: calc(100vw - 32px);
  margin: 0;
  color: #737980;
  font: 10px/1.4 "SFMono-Regular", Menlo, monospace;
  letter-spacing: .02em;
  overflow-wrap: anywhere;
  text-align: right;
}

@supports (-webkit-touch-callout: none) {
  :root:has(body[data-vigil-block-page="1"]) {
    color-scheme: light dark;
    --block-paper: light-dark(#f2f2f7, #3a3a3c);
    --block-ink: light-dark(#343438, #fafafa);
    --block-secondary: light-dark(#52525b, #dadadd);
    background: var(--block-paper);
    color: var(--block-ink);
  }
  body[data-vigil-block-page="1"] {
    background: var(--block-paper);
    color: var(--block-ink);
  }
  body[data-vigil-block-page="1"] h1 {
    color: inherit;
    font-size: 1.5rem;
    font-weight: 300;
    letter-spacing: -.01em;
  }
  body[data-vigil-block-page="1"] .escape-actions :is(a, button) {
    color: var(--block-secondary);
    font-size: .9375rem;
    font-weight: 500;
  }
  body[data-vigil-block-page="1"] .escape-actions :is(a, button):focus-visible { outline-color: var(--block-secondary); }
  body[data-vigil-block-page="1"] .block-reference { color: var(--block-secondary); }
  @media (prefers-contrast: more) {
    body[data-vigil-block-page="1"] h1 { font-weight: 400; }
  }
}

.brand-mark { background-image: url("data:image/png;base64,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"); }
/* END GENERATED PROTECTION APPEARANCE */
      `;
      const body = document.createElement("body");
      body.dataset.vigilBlockPage = "1";
      const main = document.createElement("main");
      const title = document.createElement("h1"); title.textContent = "Blocked";
      const detail = document.createElement("p"); detail.className = "reason"; detail.textContent = reason; detail.hidden = true;
      const reference = document.createElement("p"); reference.id = "vigilBlockDiagnostic"; reference.className = "block-reference"; reference.textContent = diagnostic.reference; reference.title = reason;
      const details = document.createElement("script"); details.id = "vigilBlockDetails"; details.type = "application/json"; details.textContent = JSON.stringify(diagnostic);
      const actions = document.createElement("div"); actions.className = "escape-actions";
      const back = document.createElement("button"); back.type = "button"; back.textContent = "Back";
      back.addEventListener("click", () => restoreAllowedPage(escapeTarget));
      actions.append(back); main.append(title, detail, actions); body.append(main, reference, details);
      root.append(style, body);
      window.stop();
      armBlockGuard();
    };
    renderBlockSurface();
  };

  const installHistoryBridge = () => {
    if (navigationEvents) return Promise.resolve(true);
    if (document.readyState !== "loading" || typeof document.write !== "function") {
      return Promise.resolve(false);
    }
    let bridgeURL;
    try {
      bridgeURL = browser.runtime.getURL("history-bridge.js");
      if (!new URL(bridgeURL).protocol.endsWith("-extension:")) return Promise.resolve(false);
      if (document.documentElement?.dataset) delete document.documentElement.dataset.vigilHistoryBridge;
    } catch {
      return Promise.resolve(false);
    }
    return new Promise(resolve => {
      let settled = false;
      const finish = ready => {
        if (settled) return;
        settled = true;
        historyBridgeReady = ready;
        globalThis.removeEventListener?.(historyBridgeReadyEvent, onReady, true);
        globalThis.removeEventListener?.("error", onError, true);
        resolve(ready);
      };
      const onReady = () => finish(
        document.documentElement?.dataset?.vigilHistoryBridge === historyBridgeVersion
      );
      const onError = event => {
        if (event?.target?.src === bridgeURL) finish(false);
      };
      addEventListener(historyBridgeReadyEvent, onReady, true);
      addEventListener("error", onError, true);
      globalThis.setTimeout?.(() => finish(false), 1500);
      try {
        const escapedURL = bridgeURL.replace(/&/g, "&amp;").replace(/"/g, "&quot;");
        document.write(`<script src="${escapedURL}" data-vigil-history-bridge-loader="1"></script>`);
      } catch {
        finish(false);
      }
    });
  };

  const checkCurrent = (escapeURL = blankEscapeURL) => {
    if (!rules) {
      if (!rulesSettled) return false;
      cover("Vigil could not load its filter rules.");
      return false;
    }
    if (!navigationEvents && !historyBridgeReady) {
      cover("Vigil could not secure this page's navigation.");
      return false;
    }
    const result = decision(location.href);
    if (!result.allowed) { cover(result.reason, escapeURL); return false; }
    const allowedURL = result.redirect || location.href;
    if (blockSurfaceActive) { restoreAllowedPage(allowedURL); return false; }
    if (result.redirect && result.redirect !== location.href) { location.replace(result.redirect); return false; }
    lastKnownAllowedURL = location.href;
    return true;
  };
  concealPendingPage();
  armBlockGuard();
  const preflight = decision(location.href, bootstrapRules);
  if (!preflight.allowed) {
    preflightHandled = true;
    cover(preflight.reason);
  } else if (preflight.redirect && preflight.redirect !== location.href) {
    preflightHandled = true;
    location.replace(preflight.redirect);
  }
  const historyBridgeRequest = preflight.allowed ? installHistoryBridge() : Promise.resolve(true);
  const rulesRequest = Promise.race([
    browser.runtime.sendNativeMessage(nativeApplication, { type: "rules", hostname: location.hostname }),
    new Promise((_, reject) => setTimeout(() => reject(new Error("native-timeout")), 1500))
  ])
    .then(value => { if (value && value.schemaVersion === rulesSchemaVersion) rules = value; })
    .catch(() => browser.storage.local.get(rulesCacheKey).then(value => {
      const cached = value[rulesCacheKey];
      if (cached && cached.schemaVersion === rulesSchemaVersion) rules = cached;
    }));
  Promise.allSettled([rulesRequest, historyBridgeRequest])
    .finally(() => {
      rulesSettled = true;
      if (!blockSurfaceActive) {
        blockGuard?.disconnect?.();
        blockGuard = null;
      }
      if (rules) browser.storage.local.set({ [rulesCacheKey]: rules });
      if (preflightHandled) {
        if (!blockSurfaceActive && !navigationEvents && !historyBridgeReady) {
          cover("Vigil could not secure this page's navigation.");
        }
        return;
      }
      if (checkCurrent()) document.documentElement?.style?.removeProperty?.("display");
    });

  const checkLocationChange = () => {
    if (location.href === observedLocation) return;
    const escapeURL = lastKnownAllowedURL;
    observedLocation = location.href;
    if (!rulesSettled) return;
    checkCurrent(escapeURL);
  };
  addEventListener("popstate", checkLocationChange, true);
  addEventListener("hashchange", checkLocationChange, true);

  const inspectNavigation = (destination, cancel = () => {}) => {
    let canonical;
    try { canonical = new URL(destination, location.href).href; }
    catch { canonical = String(destination || ""); }
    if (restoringURL && canonical === restoringURL) return true;
    const result = decision(canonical);
    if (!result.allowed) {
      cancel();
      cover(result.reason, currentAllowedEscapeURL());
      return false;
    }
    const allowedDestination = result.redirect || canonical;
    if (blockSurfaceActive) {
      cancel();
      restoreAllowedPage(allowedDestination);
      return false;
    }
    if (result.redirect && result.redirect !== canonical) {
      cancel();
      location.assign(result.redirect);
      return false;
    }
    return true;
  };

  if (navigationEvents?.addEventListener) {
    navigationEvents.addEventListener("navigate", event => {
      const destination = event?.destination?.url;
      if (!destination) return;
      if (!rulesSettled || !rules) {
        if (event.cancelable) event.preventDefault();
        return;
      }
      inspectNavigation(destination, () => { if (event.cancelable) event.preventDefault(); });
    });
  } else {
    addEventListener(historyBridgeNavigationEvent, event => {
      const destination = String(event?.detail || "");
      if (!rulesSettled || !rules || !destination) {
        event.preventDefault();
        return;
      }
      inspectNavigation(destination, () => event.preventDefault());
    }, true);
    const frameGuard = () => {
      checkLocationChange();
      globalThis.requestAnimationFrame?.(frameGuard);
    };
    globalThis.requestAnimationFrame?.(frameGuard);
    globalThis.setInterval?.(checkLocationChange, 500);
  }

  addEventListener("click", event => {
    const anchor = event.target.closest?.("a[href]");
    if (!anchor) return;
    if (!rulesSettled || !rules) { event.preventDefault(); event.stopImmediatePropagation(); return; }
    const result = decision(anchor.href);
    if (!result.allowed) { event.preventDefault(); event.stopImmediatePropagation(); cover(result.reason, currentAllowedEscapeURL()); }
    else if (result.redirect && result.redirect !== anchor.href) { event.preventDefault(); location.assign(result.redirect); }
  }, true);
  addEventListener("submit", event => {
    const form = event.target;
    if (!(form instanceof HTMLFormElement)) return;
    if (!rulesSettled || !rules) { event.preventDefault(); event.stopImmediatePropagation(); return; }
    const submitter = event.submitter;
    const target = new URL(submitter?.formAction || form.action || location.href, location.href);
    const method = (submitter?.formMethod || form.method || "get").toLowerCase();
    const fields = submitter ? new FormData(form, submitter) : new FormData(form);
    const formDescriptor = [form.getAttribute("role"), form.getAttribute("aria-label"), form.id, form.className, form.action]
      .filter(value => typeof value === "string").join(" ");
    const formIsSearch = searchDescriptorPattern.test(formDescriptor) || searchRoutePattern.test(form.action || "");
    const explicitFormSearch = [...fields].some(([name, value]) => (
      protectedSearchParameter(name, formIsSearch)
      && blockedSearchText(typeof value === "string" ? value : value.name)
    )) || Array.from(form.elements || []).some(control => (
      isSearchControl(control) && blockedSearchText(searchControlValue(control))
    ));
    if (explicitFormSearch) {
      event.preventDefault(); event.stopImmediatePropagation();
      cover("Search blocked by Vigil", currentAllowedEscapeURL());
      return;
    }
    if (method === "get") {
      target.search = "";
      for (const [name, value] of fields) target.searchParams.append(name, typeof value === "string" ? value : value.name);
    }
    const result = decision(target.href);
    if (!result.allowed) { event.preventDefault(); event.stopImmediatePropagation(); cover(result.reason, currentAllowedEscapeURL()); }
    else if (result.redirect) { event.preventDefault(); location.assign(result.redirect); }
  }, true);

  const eventTargetElement = event => {
    const path = typeof event.composedPath === "function" ? event.composedPath() : [];
    return path.find(item => item instanceof Element)
      || (event.target instanceof Element ? event.target : null);
  };
  const isSearchControl = value => {
    if (!(value instanceof Element)) return false;
    const tag = String(value.tagName || "").toLowerCase();
    if (!value.isContentEditable && tag !== "input" && tag !== "textarea") return false;
    const type = (value.getAttribute("type") || "").toLowerCase();
    if (tag === "input" && !["", "text", "search"].includes(type)) return false;
    if (value.closest("[hidden], [aria-hidden='true']") || value.getAttribute("disabled") !== null) return false;
    if (typeof getComputedStyle === "function") {
      const style = getComputedStyle(value);
      if (style.display === "none" || style.visibility === "hidden") return false;
    }
    const descriptor = [
      value.getAttribute("name"), value.getAttribute("id"), value.getAttribute("aria-label"),
      value.getAttribute("placeholder"), value.getAttribute("data-testid")
    ].filter(Boolean).join(" ");
    return (value.getAttribute("type") || "").toLowerCase() === "search"
      || (value.getAttribute("role") || "").toLowerCase() === "searchbox"
      || protectedSearchParameter(value.getAttribute("name") || "")
      || searchDescriptorPattern.test(descriptor)
      || Boolean(value.closest("[role='search'], form[action*='search' i], form[action*='find' i]"));
  };
  const searchControlValue = value => typeof value?.value === "string"
    ? value.value : String(value?.textContent || "");
  const guardSearchControl = event => {
    if (event.type === "keydown" && event.key !== "Enter") return;
    const control = eventTargetElement(event);
    if (!isSearchControl(control) || !blockedSearchText(searchControlValue(control))) return;
    if (event.cancelable) event.preventDefault();
    event.stopImmediatePropagation();
    cover("Search blocked by Vigil", currentAllowedEscapeURL());
  };
  addEventListener("input", guardSearchControl, true);
  addEventListener("change", guardSearchControl, true);
  addEventListener("keydown", guardSearchControl, true);
})();
