import path from "node:path";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default {
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(process.cwd(), "src") } },
  base: "./",
  build: {
    outDir: "/tmp/demo-dist",
    emptyOutDir: true,
    rollupOptions: { input: path.resolve(process.cwd(), "demo-states.html") },
  },
};
