import { builtinEnvironments, type Environment } from "vitest/environments";

const storageKeys = ["localStorage", "sessionStorage"] as const;

export default {
  ...builtinEnvironments.jsdom,
  async setup(global, options) {
    const originals = storageKeys.map(
      (key) => [key, Object.getOwnPropertyDescriptor(global, key)] as const,
    );
    const environment = await builtinEnvironments.jsdom.setup(global, options);
    for (const key of storageKeys) {
      Object.defineProperty(global, key, {
        configurable: true,
        get: () => global.jsdom.window[key],
      });
    }
    return {
      async teardown(global) {
        await environment.teardown(global);
        for (const [key, descriptor] of originals) {
          delete global[key];
          if (descriptor) Object.defineProperty(global, key, descriptor);
        }
      },
    };
  },
} satisfies Environment;
