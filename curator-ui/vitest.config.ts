import { configDefaults, defineConfig } from "vitest/config";
import path from "node:path";

export default defineConfig({
  esbuild: { jsx: "automatic" },
  resolve: { alias: { "@": path.resolve(__dirname) } },
  test: {
    globals: true,
    projects: [
      {
        extends: true,
        test: {
          name: "ui",
          environment: "./test/jsdom.ts",
          exclude: [...configDefaults.exclude, "middleware.test.ts"],
        },
      },
      {
        extends: true,
        test: {
          name: "middleware",
          environment: "node",
          include: ["middleware.test.ts"],
        },
      },
    ],
  },
});
