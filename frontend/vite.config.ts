import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

const proxy = { "/api": process.env.API_URL ?? "http://localhost:8000" };

// `--mode demo` builds a self-contained site from frontend/demo (see scripts/export_demo.py).
export default defineConfig(({ mode }) => ({
  plugins: [react()],
  server: { proxy },
  preview: { proxy },
  ...(mode === "demo" ? { base: "./", publicDir: "demo", build: { outDir: "dist-demo" } } : {}),
}));
