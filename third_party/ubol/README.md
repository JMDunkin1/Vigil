# uBlock Origin Lite filter compiler

Build-time source subset from [gorhill/uBlock at 62555e2](https://github.com/gorhill/uBlock/tree/62555e27161c844c94b1856bedd580070cd73504), GPLv3 or later. See LICENSE.txt, individual file headers and the CSS Tree license. Upstream code is kept separate from the adapter in scripts/compile-ad-filters.mjs.

The entry point is src/js/static-dnr-filtering.js. Its transitive JavaScript imports are unmodified except for src/js/trusted-tokens.js. That module contains the sorted token names returned by the upstream function so the build doesn't need scriptlet implementations. To regenerate the list from a reviewed upstream checkout, run

```sh
node --input-type=module -e "import {getTrustedTokens} from './src/js/trusted-tokens.js';console.log(JSON.stringify([...getTrustedTokens()].sort()))"
```

Keep compiler upgrades separate from list updates. Review changes to the dependency tree and emitted conditions, refresh the data and run the filter tests and a native WebKit load check before upgrading. Browser bundles receive data and Vigil's local runtime only.
