# Whole-site blocks from the Gofile reports

These five domains and their subdomains are covered, including ordinary pages and signed-in visits.

| Domain | Reason for inclusion |
| --- | --- |
| gofile.io | Named in the report. Vigil previously matched a reported download path and looked for shared links. |
| gofile.today | The November search review recorded this alternate download destination and Vigil checks its specific link format. |
| scribd.com | Named in the report. Vigil previously scanned the document text layer for shared links, which can miss content inside a document. |
| justpaste.it | A reported paste has its own URL rule. The reader tests reproduce pages listing Gofile links. |
| rentry.co | The November review recorded Rentry results listing Gofile links. The browser tests reproduce that result on this domain. |

The earlier search and link checks still apply to other sites. A mention in the general sharing inventory alone does not qualify a site for this list.

[November search review](2026-11-07-shared-file-search-services.md) · [Reported URLs](../src/explicitUrlContext.ts) · [Reader tests](../tests/safe-search-context-dom.cjs) · [Search result tests](../scripts/test-safe-search-links-webkit.mjs)
