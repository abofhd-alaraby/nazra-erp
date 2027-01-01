import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const SRC = path.resolve(HERE, "../../src");

/**
 * Preview build of a real screen: the actual page components, the actual stylesheet,
 * the actual Cairo font. Only the data source is replaced, because the published
 * database is frozen and must not be touched.
 */
export default defineConfig({
  root: HERE,
  publicDir: path.resolve(HERE, "../../public"),
  plugins: [
    react(),
    tailwindcss(),
    {
      // the app imports useAuth both as "@/hooks/useAuth" and relatively; rewrite both to the stub
      name: "stub-useauth",
      enforce: "pre",
      resolveId(source) {
        if (/(^|\/)useAuth(\.tsx?)?$/.test(source))
          return path.join(HERE, "stubs/useAuth.tsx");
        return null;
      },
    },
  ],
  resolve: {
    alias: [
      {
        find: /^@\/hooks\/useAuth$/,
        replacement: path.join(HERE, "stubs/useAuth.tsx"),
      },
      {
        find: /^@\/integrations\/supabase\/client$/,
        replacement: path.join(HERE, "stubs/supabase.ts"),
      },
      {
        find: /^@\/lib\/router-compat$/,
        replacement: path.join(HERE, "stubs/router-compat.tsx"),
      },
      { find: /^@\//, replacement: SRC + "/" },
    ],
  },
  build: {
    outDir: path.resolve(HERE, "dist"),
    emptyOutDir: true,
    target: "esnext",
    rollupOptions: {
      input: {
        invoices: path.resolve(HERE, "index.html"),
        details: path.resolve(HERE, "mockup-details.html"),
      },
    },
  },
});
