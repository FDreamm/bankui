import { defineConfig } from "vite"
import react from "@vitejs/plugin-react"
import tailwindcss from "@tailwindcss/vite"
import { fileURLToPath, URL } from "node:url"

// FiveM NUI build. Produces a single bundled web/dist/assets/index-[hash].js +
// index-[hash].css and web/dist/index.html. `base: './'` keeps asset URLs
// relative so the CEF nui:// scheme resolves them. After this build,
// scripts/cef-compat.mjs rewrites the CSS to strip oklch/lab/color-mix (CEF
// is older than Chrome 111 and renders those as transparent).
export default defineConfig({
  base: "./",
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: {
      "@": fileURLToPath(new URL("./", import.meta.url)),
    },
  },
  build: {
    outDir: "web/dist",
    emptyOutDir: true,
    assetsDir: "assets",
    rollupOptions: {
      output: {
        // Single bundle — no code-splitting, matches the jg-handling layout.
        entryFileNames: "assets/index-[hash].js",
        chunkFileNames: "assets/index-[hash].js",
        assetFileNames: "assets/index-[hash][extname]",
        manualChunks: undefined,
      },
    },
  },
})
