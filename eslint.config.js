import js from "@eslint/js";
import globals from "globals";

export default [
  {
    ignores: [
      "build/**",
      "third_party/ubol/**",
      "data/**",
      "dist/**",
      "dist.nosync/**",
      "node_modules/**"
    ]
  },
  {
    files: ["**/*.js", "**/*.mjs"],
    languageOptions: {
      ecmaVersion: "latest",
      sourceType: "module",
      globals: globals.node
    },
    rules: {
      ...js.configs.recommended.rules,
      "no-empty": ["error", { allowEmptyCatch: true }]
    }
  },
  {
    files: ["app/**/*.cjs"],
    languageOptions: {
      ecmaVersion: "latest",
      sourceType: "commonjs",
      globals: { ...globals.node, ...globals.browser }
    },
    rules: {
      ...js.configs.recommended.rules,
      "no-empty": ["error", { allowEmptyCatch: true }]
    }
  },
  {
    files: [
      "ios/VigilBrowser/VigilSafariExtension/Resources/*.js",
      "ios/VigilSocial/VigilYouTubeInteractionExtension/Resources/*.js",
      "macos/Vigil Safari/Vigil Safari Extension/Resources/*.js"
    ],
    languageOptions: {
      globals: { ...globals.browser, ...globals.webextensions }
    }
  },
  {
    files: ["macos/Vigil Safari/Vigil Safari/Resources/Script.js"],
    languageOptions: {
      sourceType: "script",
      globals: { ...globals.browser, webkit: "readonly" }
    }
  }
];
