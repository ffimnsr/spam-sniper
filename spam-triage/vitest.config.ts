import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    environment: "node",
    include: ["worker/**/*.test.ts"],
    server: {
      deps: {
        // Bun can resolve Zod's CJS entry without named exports; inline the
        // package so Vite always transforms the ESM build.
        inline: ["zod"],
      },
    },
  },
});
