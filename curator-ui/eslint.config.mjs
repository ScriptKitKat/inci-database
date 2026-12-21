import { FlatCompat } from "@eslint/eslintrc";
import { globalIgnores } from "eslint/config";

const compat = new FlatCompat({ baseDirectory: import.meta.dirname });
const config = [
  globalIgnores([".next/**", "node_modules/**", "next-env.d.ts"]),
  ...compat.extends("next/core-web-vitals", "next/typescript"),
  {
    files: ["app/**/*.tsx", "components/**/*.tsx"],
    rules: {
      "no-restricted-imports": [
        "error",
        { patterns: ["@/lib/server/*", "server-only"] },
      ],
    },
  },
  {
    files: ["app/**/page.tsx", "app/**/layout.tsx"],
    rules: { "no-restricted-imports": "off" },
  },
  {
    plugins: {
      glowly: {
        rules: {
          "no-comments": {
            create(context) {
              return {
                Program() {
                  for (const comment of context.sourceCode.getAllComments())
                    context.report({
                      loc: comment.loc,
                      message:
                        "Use names, types, and structure instead of comments.",
                    });
                },
              };
            },
          },
        },
      },
    },
    rules: { "glowly/no-comments": "error" },
  },
];
export default config;
